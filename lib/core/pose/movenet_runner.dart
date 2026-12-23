/// MoveNet SinglePose inference via tflite_flutter (SPEC §4).
///
/// Thunder (256², default) or Lightning (192², thermal fallback). The
/// interpreter runs with 4 threads (LiteRT applies its built-in XNNPACK
/// delegate by default) inside a dedicated [PoseIsolate]: camera bytes go
/// in as flat typed data, keypoints and a racquet-hand close-up come back, and neither
/// pixel conversion nor inference ever touches the UI thread.
/// Device-only by design — excluded from unit tests.
library;


import 'package:flutter/services.dart';

import '../camera/frame_converter.dart';
import 'pose_isolate.dart';

enum MoveNetVariant {
  thunder('assets/models/movenet_thunder.tflite', 256),
  lightning('assets/models/movenet_lightning.tflite', 192);

  const MoveNetVariant(this.assetPath, this.inputSize);

  final String assetPath;
  final int inputSize;
}

class MoveNetRunner {
  MoveNetRunner._(this.variant, this._worker);

  final MoveNetVariant variant;
  final PoseIsolate _worker;

  static Future<MoveNetRunner> load(MoveNetVariant variant) async {
    // Load model bytes in the main isolate — rootBundle is platform-channel-
    // backed and can only be called here. The bytes are passed to the worker,
    // which creates the one and only Interpreter; no interpreter is ever
    // created on the UI isolate (the worker probes the input tensor type
    // itself).
    final modelData = await rootBundle.load(variant.assetPath);
    final modelBytes = modelData.buffer.asUint8List();

    final worker = await PoseIsolate.spawn(
      modelBytes: modelBytes,
      inputSize: variant.inputSize,
    );
    return MoveNetRunner._(variant, worker);
  }

  /// Android YUV420 camera frame → keypoints in UPRIGHT source coordinates
  /// (rotation + letterbox undone), so they overlay the preview and feed the
  /// engine in the player's real geometry.
  Future<PoseResult> estimateYuv420({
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
  }) {
    return _worker.infer(PoseFrameRequest.yuv420(
      width: width,
      height: height,
      yPlane: yPlane,
      uPlane: uPlane,
      vPlane: vPlane,
      yRowStride: yRowStride,
      uvRowStride: uvRowStride,
      uvPixelStride: uvPixelStride,
      rotationDegrees: rotationDegrees,
      crop: crop,
      racquetInLeftHand: racquetInLeftHand,
    ));
  }

  /// iOS BGRA8888 camera frame → keypoints in UPRIGHT source coordinates.
  Future<PoseResult> estimateBgra8888({
    required int width,
    required int height,
    required Uint8List bgra,
    required int rowStride,
    required int rotationDegrees,
    CropRegion? crop,
    bool racquetInLeftHand = false,
  }) {
    return _worker.infer(PoseFrameRequest.bgra8888(
      width: width,
      height: height,
      bgra: bgra,
      rowStride: rowStride,
      rotationDegrees: rotationDegrees,
      crop: crop,
      racquetInLeftHand: racquetInLeftHand,
    ));
  }

  Future<void> dispose() async {
    await _worker.dispose();
  }
}
