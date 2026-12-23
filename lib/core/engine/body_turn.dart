/// How far the body has turned about its vertical axis.
///
/// Read from how narrow the shoulders look. The shoulder line is
/// [kShoulderWidth] torso lengths long: seen from behind it spans
/// +[kShoulderWidth] in x, side-on it collapses to 0 and facing the camera it
/// spans -[kShoulderWidth], so
///
///     yaw = acos((rightX - leftX) / width)    0 behind, 90 side-on, 180 front
///
/// Port of `python_lab/engine_math.py` — keep in lockstep.
library;

import 'dart:math' as math;

import 'engine_types.dart';
import 'shot_detector.dart';

/// ~80th percentile over 319 hand-labelled tennis players in COCO.
const double kShoulderWidth = 0.80;
const double kHipWidth = 0.55;

/// Yaw in degrees at frame [i], averaged over ±[half] frames.
double bodyYaw(List<TimedKeypoints> frames, int i,
    {bool hips = false, int half = 2}) {
  final left = hips ? Kp.leftHip : Kp.leftShoulder;
  final right = hips ? Kp.rightHip : Kp.rightShoulder;
  final lo = math.max(0, i - half);
  final hi = math.min(frames.length - 1, i + half);
  var total = 0.0;
  for (var j = lo; j <= hi; j++) {
    final kp = frames[j].keypoints;
    total += kp[right][0] - kp[left][0];
  }
  final c = total / (hi - lo + 1) / (hips ? kHipWidth : kShoulderWidth);
  return math.acos(c.clamp(-1.0, 1.0)) * 180.0 / math.pi;
}

/// Signed turn in degrees from frame [a] to frame [i]; positive when yaw grew.
///
/// acos folds at 0 and 180, so a turn that runs through "square to the
/// camera" and out the other side is unfolded.
double bodyTurn(List<TimedKeypoints> frames, int a, int i,
    {bool hips = false}) {
  final start = bodyYaw(frames, a, hips: hips);
  final end = bodyYaw(frames, i, hips: hips);
  var lo = math.min(start, end), hi = math.max(start, end);
  for (var j = a; j <= i; j++) {
    final y = bodyYaw(frames, j, hips: hips);
    lo = math.min(lo, y);
    hi = math.max(hi, y);
  }
  if (lo < 25.0 && start - lo > 15.0 && end - lo > 15.0) {
    return -(start + end);
  }
  if (hi > 155.0 && hi - start > 15.0 && hi - end > 15.0) {
    return 360.0 - start - end;
  }
  return end - start;
}
