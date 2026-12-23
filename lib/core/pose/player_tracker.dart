/// Keeps the pose model zoomed in on the player.
///
/// MoveNet sees a 256×256 image. Letterboxing the whole 720p frame into it
/// leaves a player at the baseline about 60 pixels tall and the arm joints
/// land in the wrong place. Cropping around where the player was in the
/// previous frame fixes that: on 151 labelled COCO tennis photos (player at
/// 45% of the frame height) correctly placed arm joints rose from 39% to 88%
/// (python_lab/vision/coco_eval.py).
///
/// Pure Dart, mirrors `next_crop` in python_lab/vision/pipe.py.
library;

import 'dart:math' as math;

import '../camera/frame_converter.dart';
import '../engine/engine_types.dart';

class PlayerTracker {
  PlayerTracker({this.lostAfterFrames = 4});

  /// Consecutive frames without a visible trunk before searching the whole
  /// frame again.
  final int lostAfterFrames;

  static const double _minConf = 0.2;

  /// Below this the crop would be upscaled noise rather than a person.
  static const double _minHalf = 24;

  CropRegion? _crop;
  int _missed = 0;

  /// Region to feed the pose model next; null means the whole frame.
  CropRegion? get crop => _crop;

  /// Feeds back the pose found in the frame that was cropped with [crop].
  /// [keypoints] are 17 × [x, y, conf] in upright source pixels.
  void update(List<List<double>> keypoints,
      {required int width, required int height}) {
    final next = cropFor(keypoints, width: width, height: height);
    if (next != null) {
      _crop = next;
      _missed = 0;
      return;
    }
    if (++_missed >= lostAfterFrames) reset();
  }

  void reset() {
    _crop = null;
    _missed = 0;
  }

  /// Square around the hips sized to the body, or null when the trunk isn't
  /// visible enough to trust.
  static CropRegion? cropFor(List<List<double>> kp,
      {required int width, required int height}) {
    bool seen(int i) => kp[i][2] > _minConf;
    final hips = [
      for (final i in const [Kp.leftHip, Kp.rightHip])
        if (seen(i)) kp[i],
    ];
    if (hips.isEmpty || !(seen(Kp.leftShoulder) || seen(Kp.rightShoulder))) {
      return null;
    }
    final cx = hips.map((p) => p[0]).reduce((a, b) => a + b) / hips.length;
    final cy = hips.map((p) => p[1]).reduce((a, b) => a + b) / hips.length;
    double reach(List<double> p) =>
        math.max((p[0] - cx).abs(), (p[1] - cy).abs());

    var trunk = 0.0;
    var body = 0.0;
    for (var i = 0; i < Kp.count; i++) {
      if (!seen(i)) continue;
      final r = reach(kp[i]);
      if (r > body) body = r;
      final isTrunk = i == Kp.leftShoulder ||
          i == Kp.rightShoulder ||
          i == Kp.leftHip ||
          i == Kp.rightHip;
      if (isTrunk && r > trunk) trunk = r;
    }
    final half = math.max(
        _minHalf,
        math.min(math.max(trunk * 1.9, body * 1.25),
            math.max(width, height) / 2));
    return CropRegion(x: cx - half, y: cy - half, size: half * 2);
  }
}
