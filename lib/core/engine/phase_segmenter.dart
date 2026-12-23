/// Phase segmentation by kinematic events (SPEC §7).
///
/// Port of `python_lab/engine_math.py` — keep in lockstep.
library;

import 'body_turn.dart';
import 'engine_types.dart';
import 'shot_detector.dart';

/// Serve: racket-drop = lowest wrist point AFTER the trophy and before
/// contact. Trophy = first frame the dominant wrist rises above shoulder
/// height. (The generic rearmost-projection rule picks the address stance
/// for serves, so this overrides it.)
int serveBackswingFrame(List<TimedKeypoints> frames, int start, int peak) {
  if (peak - start < 2) return start;
  var trophyI = start;
  for (var i = start; i <= peak; i++) {
    final kp = frames[i].keypoints;
    final shoMidY = (kp[Kp.leftShoulder][1] + kp[Kp.rightShoulder][1]) / 2.0;
    if (kp[Kp.rightWrist][1] >= shoMidY) {
      trophyI = i;
      break;
    }
  }
  var bestI = trophyI;
  var bestY = double.infinity;
  for (var i = trophyI; i <= peak; i++) {
    final y = frames[i].keypoints[Kp.rightWrist][1];
    if (y < bestY) {
      bestY = y;
      bestI = i;
    }
  }
  return bestI;
}

/// Below this the shoulders did not really turn, so "when did the turn
/// start" has no answer.
const double kMinTurnDeg = 20.0;

/// Frame where the shoulders start turning towards the backswing: the last
/// one still within a fifth of the final turn. Null without a clear turn.
int? turnOnset(List<TimedKeypoints> frames, int start, int backswing) {
  final total = bodyTurn(frames, start, backswing).abs();
  if (total < kMinTurnDeg) return null;
  for (var i = backswing; i > start; i--) {
    if (bodyTurn(frames, start, i).abs() < 0.2 * total) return i;
  }
  return start;
}

/// Boundary events per SPEC §7.
ShotPhases segmentPhases(
  List<TimedKeypoints> frames,
  ShotWindow shot,
  Stroke stroke,
) {
  final s = shot.start, p = shot.peak, e = shot.end;
  final bw = stroke == Stroke.serve
      ? serveBackswingFrame(frames, s, p)
      : backswingFrame(frames, s, p);
  // Servers start side-on, so a serve has no turn to time.
  final prep = stroke == Stroke.serve ? null : turnOnset(frames, s, bw);
  final speeds = wristSpeeds(frames);
  final peakSpeed = speeds[p];
  var followEnd = e;
  for (var i = p + 1; i <= e; i++) {
    if (speeds[i] < 0.2 * peakSpeed) {
      followEnd = i;
      break;
    }
  }
  // Serve: find the toss frame — the buffer index where the tossing arm
  // (left wrist) is highest relative to the racket arm (right wrist).
  // Scanned from shot start to the trophy position.
  int? tossFrame;
  if (stroke == Stroke.serve) {
    var trophyI = s;
    for (var i = s; i <= p; i++) {
      final kp = frames[i].keypoints;
      final shoMidY =
          (kp[Kp.leftShoulder][1] + kp[Kp.rightShoulder][1]) / 2.0;
      if (kp[Kp.rightWrist][1] >= shoMidY) {
        trophyI = i;
        break;
      }
    }
    var maxDiv = double.negativeInfinity;
    for (var i = s; i <= trophyI; i++) {
      final kp = frames[i].keypoints;
      final div = kp[Kp.leftWrist][1] - kp[Kp.rightWrist][1];
      if (div > maxDiv) {
        maxDiv = div;
        tossFrame = i;
      }
    }
  }

  return ShotPhases(
    address: s,
    prep: prep,
    backswing: bw,
    contact: p,
    followEnd: followEnd,
    tossFrame: tossFrame,
  );
}
