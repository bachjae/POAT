/// Racquet metrics (SPEC §5a).
///
/// Scored only from a racquet the camera actually saw: on labelled tennis
/// photos the detector's shaft direction was within ~3°, while assuming the
/// racquet continues the forearm was ~40° out. [racquetPose] (that forearm
/// assumption) only helps judge whether a motion was a swing at all.
///
/// 1:1 port of the racquet section of `python_lab/engine_math.py` — keep in
/// lockstep; the shared vectors assert parity.
library;

import 'dart:math' as math;

import 'engine_types.dart';
import 'normalizer.dart';
import 'shot_detector.dart';

/// Frame tip sits ~1.35 torso units beyond the hand: an adult torso
/// (hip-mid→shoulder-mid) is ~0.5 m and an adult racquet ~0.685 m.
const double kRacquetLen = 1.35;
const double kRacquetThroatFrac = 0.32;

double _dist(List<double> a, List<double> b) {
  final dx = a[0] - b[0];
  final dy = a[1] - b[1];
  return math.sqrt(dx * dx + dy * dy);
}

/// Forearm-extension guess at `[handle, throat, tip]` in normalized units
/// (dominant = right wrist after handedness mirroring).
List<List<double>> racquetPose(List<List<double>> nkp) {
  final wrist = nkp[Kp.rightWrist];
  final elbow = nkp[Kp.rightElbow];
  final dx = wrist[0] - elbow[0], dy = wrist[1] - elbow[1];
  final norm = math.sqrt(dx * dx + dy * dy);
  double ux, uy;
  if (norm < 1e-9) {
    ux = 0.0;
    uy = 1.0; // degenerate forearm → assume racquet points up
  } else {
    ux = dx / norm;
    uy = dy / norm;
  }
  final handle = [wrist[0], wrist[1]];
  final throat = [
    wrist[0] + ux * kRacquetLen * kRacquetThroatFrac,
    wrist[1] + uy * kRacquetLen * kRacquetThroatFrac,
  ];
  final tip = [wrist[0] + ux * kRacquetLen, wrist[1] + uy * kRacquetLen];
  return [handle, throat, tip];
}

/// Shaft angle from vertical (court-up), 0..180°. 0 = tip points straight up,
/// 90 = shaft horizontal, 180 = tip points down. The racquet's orientation
/// relative to the body's vertical axis — what the coach means by "where the
/// racquet is pointing" (the open/closed face twist itself needs a real
/// detector and is documented as not pose-sensible).
double racquetAngleDeg(List<List<double>> pose) {
  final handle = pose[0], tip = pose[2];
  final sx = tip[0] - handle[0], sy = tip[1] - handle[1];
  return (math.atan2(sx, sy) * 180.0 / math.pi).abs();
}

/// A racquet pointing at the camera projects to a stub whose angle is noise.
const double kMinVisibleShaft = 0.6;

/// Copy of [measured] with contact metrics from a detected racquet.
Map<String, Map<String, double>> withRacquet(
    Map<String, Map<String, double>> measured, List<List<double>> racquet) {
  return {
    ...measured,
    'contact': {
      ...?measured['contact'],
      if (_dist(racquet[0], racquet[2]) >= kMinVisibleShaft)
        'racquet_angle': racquetAngleDeg(racquet),
      'racquet_height': racquet[2][1],
    },
  };
}

/// How plausible it is, from the arm alone, that this was a racquet swing
/// (0–1). A stroke sweeps the hand through a long arc with an extending arm;
/// a gesture keeps the hand near the body.
double racquetConfidence(List<TimedKeypoints> frames, ShotWindow shot) {
  final s = shot.start, e = shot.end, p = shot.peak;
  var tipPath = 0.0;
  var prev = racquetPose(frames[s].keypoints)[2];
  for (var i = s + 1; i <= e; i++) {
    final cur = racquetPose(frames[i].keypoints)[2];
    tipPath += _dist(prev, cur);
    prev = cur;
  }
  // A full stroke sweeps the head several torso lengths; ~3.5 units saturates.
  final sweepTerm = (tipPath / 3.5).clamp(0.0, 1.0);
  final contactElbow = jointAngles(frames[p].keypoints).elbowAngle;
  final extTerm = ((contactElbow - 70.0) / 80.0).clamp(0.0, 1.0);
  return (0.65 * sweepTerm + 0.35 * extTerm).clamp(0.0, 1.0);
}
