/// Long-lived pose inference isolate (SPEC §4).
///
/// Owns the entire per-frame hot path off the UI isolate: camera bytes →
/// upright letterboxed RGB → MoveNet invoke → keypoints in upright source
/// coordinates. Messages in both directions are flat typed-data buffers,
/// which copy across isolates in microseconds.
///
/// The interpreter is created INSIDE the worker from the model bytes passed
/// at spawn time, with plain multi-threaded options. Never add
/// [XNNPackDelegate] from Dart: tflite_flutter 0.12.1 bundles LiteRT 1.4.0
/// natives, but its generated TfLiteXNNPackDelegateOptions FFI struct is the
/// old 4-field TFLite ~2.12 layout. The native side copies sizeof(its own,
/// larger struct), reads past the Dart allocation into garbage (e.g. a bogus
/// weight-cache path pointer) and SIGSEGVs — a hard process kill no Dart
/// try/catch can intercept. LiteRT applies its internal XNNPACK delegate by
/// default with correctly-sized options, so the speed is kept regardless.
///
/// Device-only by design — excluded from unit tests.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:tflite_flutter/tflite_flutter.dart';

import '../camera/frame_converter.dart';
import 'racquet_decoder.dart';

/// One camera frame's bytes + geometry, ready to cross the isolate boundary.
class PoseFrameRequest {
  PoseFrameRequest.yuv420({
    required int width,
    required int height,
    required Uint8List yPlane,
    required Uint8List uPlane,
    required Uint8List vPlane,
    required int yRowStride,
    required int uvRowStride,
    required int uvPixelStride,
    required int rotationDegrees,
    CropRegion? crop,
    bool racquetInLeftHand = false,
  }) : _message = <Object>[
          _kYuv,
          width,
          height,
          rotationDegrees,
          _cropMessage(crop),
          racquetInLeftHand,
          yPlane,
          uPlane,
          vPlane,
          yRowStride,
          uvRowStride,
          uvPixelStride,
        ];

  PoseFrameRequest.bgra8888({
    required int width,
    required int height,
    required Uint8List bgra,
    required int rowStride,
    required int rotationDegrees,
    CropRegion? crop,
    bool racquetInLeftHand = false,
  }) : _message = <Object>[
          _kBgra,
          width,
          height,
          rotationDegrees,
          _cropMessage(crop),
          racquetInLeftHand,
          bgra,
          rowStride,
        ];

  final List<Object> _message;

  /// Empty = whole frame.
  static List<double> _cropMessage(CropRegion? c) =>
      c == null ? const [] : [c.x, c.y, c.size];

  static const _kYuv = 0;
  static const _kBgra = 1;
}

/// One frame's result: the pose plus a close-up of the racquet hand.
class PoseResult {
  const PoseResult({required this.keypoints, this.handCrop, this.handImage});

  /// 17 × (x, y, score) flattened, in UPRIGHT source coordinates.
  final Float32List keypoints;

  /// Where [handImage] sits in the upright frame; null when the racquet hand
  /// or trunk wasn't visible.
  final CropRegion? handCrop;

  /// [kRacquetInputSize]² packed RGB, ready for the racquet detector.
  final Uint8List? handImage;
}

/// Spawns and talks to the worker. One request in flight at a time (the
/// camera source already drops frames while inference runs).
class PoseIsolate {
  PoseIsolate._(this._isolate, this._commands, this._responses);

  final Isolate _isolate;
  final SendPort _commands;
  final ReceivePort _responses;
  Completer<PoseResult>? _pending;
  bool _disposed = false;

  /// [modelBytes] is the raw TFLite flatbuffer; the worker creates its own
  /// [Interpreter] from it so the UI isolate never touches native TFLite.
  static Future<PoseIsolate> spawn({
    required Uint8List modelBytes,
    required int inputSize,
  }) async {
    final responses = ReceivePort();
    final isolate = await Isolate.spawn(
      _workerMain,
      [responses.sendPort, modelBytes, inputSize],
      debugName: 'pose-inference',
    );
    final ready = Completer<SendPort>();
    late final PoseIsolate worker;
    responses.listen((Object? message) {
      if (!ready.isCompleted) {
        if (message is SendPort) {
          ready.complete(message);
        } else {
          // Worker sent an error string instead of its SendPort.
          ready.completeError(
              StateError('pose isolate failed to initialise: $message'));
        }
        return;
      }
      final pending = worker._pending;
      worker._pending = null;
      if (pending == null) return;
      if (message is List<Object?>) {
        final region = message[1] as List<double>?;
        pending.complete(PoseResult(
          keypoints: message[0]! as Float32List,
          handCrop: region == null
              ? null
              : CropRegion(x: region[0], y: region[1], size: region[2]),
          handImage: message[2] as Uint8List?,
        ));
      } else {
        pending.completeError(StateError('pose isolate: $message'));
      }
    });
    final commands = await ready.future;
    return worker = PoseIsolate._(isolate, commands, responses);
  }

  /// Coordinates come back with the crop/letterbox already undone.
  Future<PoseResult> infer(PoseFrameRequest request) {
    assert(_pending == null, 'one frame in flight at a time');
    if (_disposed) return Future.error(StateError('pose isolate disposed'));
    final completer = Completer<PoseResult>();
    _pending = completer;
    _commands.send(request._message);
    return completer.future;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _pending?.completeError(StateError('pose isolate disposed'));
    _pending = null;
    _commands.send(null);
    _responses.close();
    _isolate.kill(priority: Isolate.beforeNextEvent);
  }
}

Future<void> _workerMain(List<Object> init) async {
  final replies = init[0] as SendPort;
  final modelBytes = init[1] as Uint8List;
  final inputSize = init[2] as int;

  // Plain multi-threaded options only — see the library doc above for why
  // XNNPackDelegate must never be constructed from Dart with this package.
  late final Interpreter interpreter;
  late final bool inputIsFloat;
  try {
    interpreter = Interpreter.fromBuffer(
      modelBytes,
      options: InterpreterOptions()..threads = 4,
    );
    inputIsFloat = interpreter.getInputTensor(0).type == TensorType.float32;
  } catch (e) {
    replies.send('$e');
    return;
  }

  final commands = ReceivePort();
  replies.send(commands.sendPort);

  // Reused across frames so the float path allocates once, not per frame.
  final floatInput =
      inputIsFloat ? Float32List(inputSize * inputSize * 3) : null;

  await for (final Object? message in commands) {
    if (message == null) break;
    try {
      final msg = message as List<Object>;
      final kind = msg[0] as int;
      final width = msg[1] as int;
      final height = msg[2] as int;
      final rotation = msg[3] as int;
      final region = msg[4] as List<double>;
      final leftHand = msg[5] as bool;

      ConvertedFrame convert(int outSize, CropRegion? crop) =>
          kind == PoseFrameRequest._kYuv
              ? yuv420ToRgb(
                  width: width,
                  height: height,
                  yPlane: msg[6] as Uint8List,
                  uPlane: msg[7] as Uint8List,
                  vPlane: msg[8] as Uint8List,
                  yRowStride: msg[9] as int,
                  uvRowStride: msg[10] as int,
                  uvPixelStride: msg[11] as int,
                  outSize: outSize,
                  rotationDegrees: rotation,
                  crop: crop,
                )
              : bgraToRgb(
                  width: width,
                  height: height,
                  bgra: msg[6] as Uint8List,
                  rowStride: msg[7] as int,
                  outSize: outSize,
                  rotationDegrees: rotation,
                  crop: crop,
                );

      final converted = convert(
          inputSize,
          region.isEmpty
              ? null
              : CropRegion(x: region[0], y: region[1], size: region[2]));

      final rgb = converted.image.bytes;
      final Uint8List tensorBytes;
      if (floatInput != null) {
        // f16 variants take float32 input in the 0–255 range.
        for (var i = 0; i < floatInput.length; i++) {
          floatInput[i] = rgb[i].toDouble();
        }
        tensorBytes = floatInput.buffer.asUint8List();
      } else {
        tensorBytes = rgb;
      }
      interpreter.getInputTensor(0).data = tensorBytes;
      interpreter.invoke();
      final outBytes = interpreter.getOutputTensor(0).data;
      // Output: [1, 1, 17, 3] float32 as (y, x, score), normalized 0..1.
      final raw =
          outBytes.buffer.asFloat32List(outBytes.offsetInBytes, 17 * 3);
      final kp = Float32List(17 * 3);
      for (var i = 0; i < 17; i++) {
        kp[i * 3] =
            ((raw[i * 3 + 1] * inputSize) - converted.padX) / converted.scale;
        kp[i * 3 + 1] =
            ((raw[i * 3] * inputSize) - converted.padY) / converted.scale;
        kp[i * 3 + 2] = raw[i * 3 + 2];
      }
      final hand = racquetHandCrop(kp, leftHand: leftHand);
      replies.send(<Object?>[
        kp,
        hand == null ? null : <double>[hand.x, hand.y, hand.size],
        hand == null
            ? null
            : convert(kRacquetInputSize, hand).image.bytes,
      ]);
    } catch (e) {
      replies.send('$e');
    }
  }
  interpreter.close();
  commands.close();
}

