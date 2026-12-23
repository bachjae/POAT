/// Live camera → MoveNet pose stream (SPEC §3).
///
/// Frames flow camera → pose isolate (rotate/crop/convert + MoveNet) → smooth
/// → PoseFrame. [PlayerTracker] keeps the crop on the player so a distant
/// figure still fills the model input. A close-up of the racquet hand from
/// the last second is held in memory for the racquet detector, then dropped; no `File` writes exist anywhere
/// in this path (PRD privacy requirement). Frames are rotated upright before
/// inference (MoveNet is trained on upright people — feeding raw sensor
/// orientation is why detection used to fail on mounted phones) and
/// letterboxed so the player is never stretched. Output keypoints are
/// One-Euro smoothed to kill estimator jitter without lagging real swings.
///
/// Supports the back camera (default, court-mount) and the front/selfie
/// camera (so the player can watch what the app detects); [switchCamera]
/// flips live during setup.
///
/// Targets 30 fps (a swing's contact lasts one or two frames), sheds to 20
/// when the phone warms up and to Lightning@15 when it is hot, and recovers
/// once it has cooled. Device-only by design — excluded from unit tests.
library;

import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:thermal/thermal.dart';

import '../engine/engine_types.dart';
import '../pose/movenet_runner.dart';
import '../pose/player_tracker.dart';
import '../pose/pose_isolate.dart';
import '../pose/pose_smoother.dart';
import '../pose/pose_source.dart';
import '../pose/racquet_detector.dart';
import '../pose/racquet_runner.dart';

const _orientationDegrees = {
  DeviceOrientation.portraitUp: 0,
  DeviceOrientation.landscapeLeft: 90,
  DeviceOrientation.portraitDown: 180,
  DeviceOrientation.landscapeRight: 270,
};

class CameraPoseSource implements PoseSource, RacquetDetector {
  CameraPoseSource({bool preferFrontCamera = false, this.leftHanded = false})
      : _preferFront = preferFrontCamera;

  /// Which hand holds the racquet; decides where the racquet close-up looks.
  final bool leftHanded;

  static const int _coolFps = 30;
  static const int _warmFps = 20;
  static const int _hotFps = 15;
  int _targetFps = _coolFps;

  /// Camera frames arrive a few ms early or late. Without slack a 33 ms frame
  /// misses a 33 ms gate and every second frame is lost.
  static const int _pacingSlackMs = 8;

  final _frames = StreamController<PoseFrame>.broadcast();
  final _smoother = PoseSmoother();
  final _tracker = PlayerTracker();
  RacquetRunner? _racquet;
  List<CameraDescription>? _cameras;
  CameraController? _controller;
  CameraDescription? _camera;
  MoveNetRunner? _runner;
  StreamSubscription<ThermalStatus>? _thermalSub;
  int _lastFrameMs = 0;
  bool _inferring = false;
  Future<void>? _inFlight;
  bool _thermalFallback = false;
  bool _preferFront;
  bool _switching = false;

  @override
  Stream<PoseFrame> get frames => _frames.stream;

  @override
  Future<RacquetObservation?> racquetAt(int timestampMs) async =>
      _racquet?.racquetAt(timestampMs);

  /// Exposed for the camera-preview widget.
  CameraController? get controller => _controller;

  /// Dimensions of the UPRIGHT frame the keypoints are expressed in (set
  /// after the first streamed image) — the skeleton overlay maps through
  /// these.
  ({int width, int height})? lastSourceSize;

  bool get thermalFallbackActive => _thermalFallback;

  /// True when the selfie camera is active — the preview is mirrored, so
  /// overlays must mirror to match.
  bool get isFrontCamera =>
      _camera?.lensDirection == CameraLensDirection.front;

  /// True when the device has both a front and a back camera.
  bool get canSwitchCamera {
    final cams = _cameras;
    if (cams == null) return false;
    return cams.any((c) => c.lensDirection == CameraLensDirection.front) &&
        cams.any((c) => c.lensDirection == CameraLensDirection.back);
  }

  @override
  Future<void> start() async {
    _cameras = await availableCameras();
    _runner = await MoveNetRunner.load(MoveNetVariant.thunder);
    try {
      _racquet = await RacquetRunner.load();
    } catch (_) {
      // No racquet readings on this device; body coaching still works.
    }
    try {
      _thermalSub = Thermal().onThermalStatusChanged.listen(_onThermal);
    } catch (_) {
      // Thermal API unavailable on Android < 10. Run at fixed FPS.
    }
    await _startController();
  }

  CameraDescription _pickCamera() {
    final cams = _cameras!;
    final wanted = _preferFront
        ? CameraLensDirection.front
        : CameraLensDirection.back;
    return cams.firstWhere((c) => c.lensDirection == wanted,
        orElse: () => cams.first);
  }

  Future<void> _startController() async {
    final camera = _pickCamera();
    _camera = camera;
    final controller = CameraController(
      camera,
      // 720p: enough pixel density that the player still spans a useful
      // share of the MoveNet crop from fence-mount distance.
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: Platform.isIOS
          ? ImageFormatGroup.bgra8888
          : ImageFormatGroup.yuv420,
    );
    _controller = controller;
    await controller.initialize();
    await controller.startImageStream(_onImage);
  }

  /// Flips between the back and selfie cameras without tearing down the
  /// runner or the frames stream (subscribers keep flowing).
  Future<void> switchCamera() async {
    if (_switching || !canSwitchCamera) return;
    _switching = true;
    try {
      _preferFront = !_preferFront;
      final old = _controller;
      _controller = null;
      if (old != null) {
        if (old.value.isStreamingImages) await old.stopImageStream();
        await old.dispose();
      }
      try {
        await _inFlight;
      } catch (_) {}
      _smoother.reset();
      _tracker.reset();
      _racquet?.clear();
      await _startController();
    } finally {
      _switching = false;
    }
  }

  /// Degrees the sensor image must be rotated clockwise to be upright in
  /// the current device orientation (google_mlkit reference math).
  int _rotationDegrees() {
    final camera = _camera;
    final controller = _controller;
    if (camera == null || controller == null) return 0;
    final sensor = camera.sensorOrientation;
    if (Platform.isIOS) return sensor;
    final device =
        _orientationDegrees[controller.value.deviceOrientation] ?? 0;
    return camera.lensDirection == CameraLensDirection.front
        ? (sensor + device) % 360
        : (sensor - device + 360) % 360;
  }

  Future<void> _onThermal(ThermalStatus status) async {
    if (status.index >= ThermalStatus.severe.index) {
      _targetFps = _hotFps;
      await _useModel(MoveNetVariant.lightning, fallback: true);
    } else if (status.index >= ThermalStatus.moderate.index) {
      _targetFps = _warmFps;
    } else {
      _targetFps = _coolFps;
      await _useModel(MoveNetVariant.thunder, fallback: false);
    }
  }

  Future<void> _useModel(MoveNetVariant variant,
      {required bool fallback}) async {
    if (_thermalFallback == fallback || _runner == null) return;
    _thermalFallback = fallback;
    final next = await MoveNetRunner.load(variant);
    final old = _runner;
    if (old == null) {
      await next.dispose(); // stopped while loading
      return;
    }
    _runner = next;
    // The in-flight estimate may still hold the old interpreter.
    try {
      await _inFlight;
    } catch (_) {}
    await old.dispose();
  }

  Future<void> _onImage(CameraImage image) async {
    final runner = _runner;
    if (runner == null || _inferring || _switching) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - _lastFrameMs < 1000 ~/ _targetFps - _pacingSlackMs) return;
    _lastFrameMs = nowMs;
    _inferring = true;
    final work = _processImage(image, runner, nowMs);
    _inFlight = work;
    try {
      await work;
    } catch (_) {
      // A failed frame (e.g. mid camera-switch or runner teardown) is
      // dropped; the stream keeps flowing.
    } finally {
      _inferring = false;
    }
  }

  Future<void> _processImage(
      CameraImage image, MoveNetRunner runner, int nowMs) async {
    final rotation = _rotationDegrees();
    final upright = rotation % 180 == 0
        ? (width: image.width, height: image.height)
        : (width: image.height, height: image.width);
    lastSourceSize = upright;

    final crop = _tracker.crop;
    final PoseResult result;
    if (image.format.group == ImageFormatGroup.bgra8888) {
      result = await runner.estimateBgra8888(
        width: image.width,
        height: image.height,
        bgra: image.planes[0].bytes,
        rowStride: image.planes[0].bytesPerRow,
        rotationDegrees: rotation,
        crop: crop,
        racquetInLeftHand: leftHanded,
      );
    } else {
      result = await runner.estimateYuv420(
        width: image.width,
        height: image.height,
        yPlane: image.planes[0].bytes,
        uPlane: image.planes[1].bytes,
        vPlane: image.planes[2].bytes,
        yRowStride: image.planes[0].bytesPerRow,
        uvRowStride: image.planes[1].bytesPerRow,
        uvPixelStride: image.planes[1].bytesPerPixel ?? 1,
        rotationDegrees: rotation,
        crop: crop,
        racquetInLeftHand: leftHanded,
      );
    }
    final kp = result.keypoints;
    final pose = PoseFrame(
      timestampMs: nowMs,
      keypoints: [
        for (var i = 0; i < Kp.count; i++)
          [kp[i * 3], kp[i * 3 + 1], kp[i * 3 + 2]],
      ],
    );
    _tracker.update(pose.keypoints,
        width: upright.width, height: upright.height);
    final handCrop = result.handCrop, handImage = result.handImage;
    if (handCrop != null && handImage != null) {
      _racquet?.remember(nowMs, handCrop, handImage);
    }
    final smoothed = _smoother.smooth(
      pose,
      width: upright.width,
      height: upright.height,
    );
    if (!_frames.isClosed) _frames.add(smoothed);
  }

  @override
  Future<void> stop() async {
    await _thermalSub?.cancel();
    final c = _controller;
    _controller = null;
    if (c != null) {
      if (c.value.isStreamingImages) await c.stopImageStream();
      await c.dispose();
    }
    final runner = _runner;
    _runner = null;
    try {
      await _inFlight;
    } catch (_) {}
    await runner?.dispose();
    await _racquet?.dispose();
    _racquet = null;
    _smoother.reset();
    _tracker.reset();
  }
}
