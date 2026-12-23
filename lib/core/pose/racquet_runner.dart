/// Optical racquet detection on demand (SPEC §5a).
///
/// Running a second model on every frame would halve the pose frame rate, so
/// nothing runs here until a swing is found. The camera source keeps the last
/// second of racquet-hand close-ups; when the shot processor wants the racquet
/// at contact, [racquetAt] runs the detector on the few frames around it.
///
/// Same rule as the pose isolate: the interpreter lives inside the worker and
/// XNNPACK is never configured from Dart (see pose_isolate.dart).
/// Device-only by design — excluded from unit tests.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

import '../camera/frame_converter.dart';
import 'racquet_decoder.dart';
import 'racquet_detector.dart';

const _kModelAsset = 'assets/models/racquet_efficientdet_lite0.tflite';

class _HandShot {
  const _HandShot(this.timestampMs, this.region, this.rgb);

  final int timestampMs;
  final CropRegion region;
  final Uint8List rgb;
}

class RacquetRunner implements RacquetDetector {
  RacquetRunner._(this._isolate, this._commands, this._responses);

  final Isolate _isolate;
  final SendPort _commands;
  final ReceivePort _responses;
  final Map<int, Completer<List<double>?>> _pending = {};
  int _nextId = 0;
  bool _disposed = false;

  /// About a second at 30 fps, ~9 MB.
  static const int _capacity = 30;
  final List<_HandShot> _recent = [];

  static Future<RacquetRunner> load() async {
    final data = await rootBundle.load(_kModelAsset);
    final responses = ReceivePort();
    final isolate = await Isolate.spawn(
      _workerMain,
      [
        responses.sendPort,
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      ],
      debugName: 'racquet-inference',
    );
    final ready = Completer<SendPort>();
    late final RacquetRunner runner;
    responses.listen((Object? message) {
      if (!ready.isCompleted) {
        message is SendPort
            ? ready.complete(message)
            : ready.completeError(
                StateError('racquet isolate failed to initialise: $message'));
        return;
      }
      final reply = message! as List<Object?>;
      runner._pending
          .remove(reply[0]! as int)
          ?.complete(reply[1] as List<double>?);
    });
    try {
      final commands = await ready.future;
      return runner = RacquetRunner._(isolate, commands, responses);
    } catch (_) {
      responses.close();
      rethrow;
    }
  }

  /// Remembers a frame's racquet-hand close-up.
  void remember(int timestampMs, CropRegion region, Uint8List rgb) {
    _recent.add(_HandShot(timestampMs, region, rgb));
    if (_recent.length > _capacity) _recent.removeAt(0);
  }

  void clear() => _recent.clear();

  @override
  Future<RacquetObservation?> racquetAt(int timestampMs) async {
    if (_disposed || _recent.isEmpty) return null;
    final byDistance = [
      for (final s in _recent)
        if ((s.timestampMs - timestampMs).abs() <= 80) s,
    ]..sort((a, b) => (a.timestampMs - timestampMs)
        .abs()
        .compareTo((b.timestampMs - timestampMs).abs()));
    // The strings blur at contact; a neighbouring frame often reads cleaner.
    for (final shot in byDistance.take(3)) {
      final seen = await _detect(shot);
      if (seen != null) return seen;
    }
    return null;
  }

  Future<RacquetObservation?> _detect(_HandShot shot) async {
    if (_disposed) return null;
    final id = _nextId++;
    final completer = Completer<List<double>?>();
    _pending[id] = completer;
    _commands.send(<Object>[id, shot.rgb]);
    final box = await completer.future;
    if (box == null) return null;
    const hand = kRacquetInputSize / 2;
    final local = racquetFromBox(
      RacquetBox(box[0], box[1], box[2], box[3], box[4]),
      handX: hand,
      handY: hand,
    );
    if (local == null) return null;
    final scale = shot.region.size / kRacquetInputSize;
    List<double> toFrame(List<double> p) =>
        [shot.region.x + p[0] * scale, shot.region.y + p[1] * scale];
    return RacquetObservation(
      handle: toFrame(local.handle),
      throat: toFrame(local.throat),
      tip: toFrame(local.tip),
      presence: local.presence,
    );
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final c in _pending.values) {
      c.complete(null);
    }
    _pending.clear();
    _recent.clear();
    _commands.send(null);
    _responses.close();
    _isolate.kill(priority: Isolate.beforeNextEvent);
  }
}

Future<void> _workerMain(List<Object> init) async {
  final replies = init[0] as SendPort;
  final Interpreter interpreter;
  try {
    interpreter = Interpreter.fromBuffer(
      init[1] as Uint8List,
      options: InterpreterOptions()..threads = 2,
    );
  } catch (e) {
    replies.send('$e');
    return;
  }
  final decoder = RacquetDecoder();
  // Output order isn't guaranteed; boxes are the tensor ending in 4.
  final boxesFirst = interpreter.getOutputTensor(0).shape.last == 4;
  Float32List floats(Tensor t) {
    final d = t.data;
    return d.buffer.asFloat32List(d.offsetInBytes, d.lengthInBytes ~/ 4);
  }

  final commands = ReceivePort();
  replies.send(commands.sendPort);
  await for (final Object? message in commands) {
    if (message == null) break;
    final msg = message as List<Object>;
    List<double>? result;
    try {
      interpreter.getInputTensor(0).data = msg[1] as Uint8List;
      interpreter.invoke();
      final box = decoder.decode(
        floats(interpreter.getOutputTensor(boxesFirst ? 0 : 1)),
        floats(interpreter.getOutputTensor(boxesFirst ? 1 : 0)),
        handX: kRacquetInputSize / 2,
        handY: kRacquetInputSize / 2,
        // 0.6 torso lengths, the gate the accuracy test used.
        maxHandGap: kRacquetInputSize / (2 * kHandCropTorsos) * 0.6,
      );
      if (box != null) {
        result = [box.left, box.top, box.right, box.bottom, box.score];
      }
    } catch (_) {
      // A failed frame reads as "no racquet seen".
    }
    replies.send(<Object?>[msg[0], result]);
  }
  interpreter.close();
  commands.close();
}
