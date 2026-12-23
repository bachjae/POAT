/// Swing segmentation + classification (SPEC §6).
///
/// Port of `python_lab/engine_math.py` — keep in lockstep.
library;

import 'dart:math' as math;

import 'body_turn.dart';
import 'engine_types.dart';

class TimedKeypoints {
  const TimedKeypoints({required this.timestampMs, required this.keypoints});

  final int timestampMs;

  /// Normalized (and handedness-mirrored) 17 × [x, y].
  final List<List<double>> keypoints;
}

double _dist(List<double> a, List<double> b) {
  final dx = a[0] - b[0];
  final dy = a[1] - b[1];
  return math.sqrt(dx * dx + dy * dy);
}

/// Dominant-wrist speed in torso-units/second; speeds[0] = 0.
List<double> wristSpeeds(List<TimedKeypoints> frames) {
  final speeds = <double>[0.0];
  for (var i = 1; i < frames.length; i++) {
    final a = frames[i - 1];
    final b = frames[i];
    final dt = (b.timestampMs - a.timestampMs) / 1000.0;
    if (dt <= 0) {
      speeds.add(0.0);
      continue;
    }
    speeds.add(
        _dist(a.keypoints[Kp.rightWrist], b.keypoints[Kp.rightWrist]) / dt);
  }
  return speeds;
}

/// Validates a candidate swing window against kinematic sanity checks
/// (1:1 mirror of `validate_shot_window` in python_lab/engine_math.py).
///
/// Rejects tracking glitches without rejecting real swings. The window span
/// is parameter-determined (peak ± `window` frames ≈ 3 s at 30 fps), so the
/// duration gate only catches dropped-frame blowups, and the post/pre speed
/// ratio only catches one-sided windows (post-peak tracking loss) — real
/// follow-throughs are routinely FASTER than the windup (ratio > 1).
/// 1. Wall-clock span must be 400–4000 ms.
/// 2. Speed at peak±3 frames must be < 85% of peak speed (apex shape).
/// 3. Post-peak mean / pre-peak mean must be in [0.05, 5.0] (only once the
///    follow-through is in the buffer).
bool _validateShotWindow(
  List<TimedKeypoints> frames,
  ShotWindow shot,
  List<double> speeds, {
  bool needsFollowThrough = true,
}) {
  final s = shot.start, p = shot.peak, e = shot.end;

  // Rule 1: duration gate (dropped-frame blowups only).
  final durationMs = frames[e].timestampMs - frames[s].timestampMs;
  if (durationMs < 400 || durationMs > 4000) return false;

  // Rule 2: apex shape — neighbors at ±3 frames must drop below 85% of peak.
  final peakSpeed = speeds[p];
  if (peakSpeed <= 0) return false;
  final leftIdx = math.max(s, p - 3);
  final rightIdx = math.min(e, p + 3);
  if (speeds[leftIdx] >= 0.85 * peakSpeed) return false;
  if (speeds[rightIdx] >= 0.85 * peakSpeed) return false;

  if (!needsFollowThrough) return true;

  // Rule 3: one-sided window gate.
  var preSum = 0.0, preCount = 0;
  for (var i = s; i < p; i++) {
    preSum += speeds[i];
    preCount++;
  }
  var postSum = 0.0, postCount = 0;
  for (var i = p + 1; i <= e; i++) {
    postSum += speeds[i];
    postCount++;
  }
  if (preCount > 0 && postCount > 0 && preSum > 0) {
    final ratio = (postSum / postCount) / (preSum / preCount);
    if (ratio < 0.05 || ratio > 5.0) return false;
  }

  return true;
}

/// Wrist-speed peaks above an adaptive threshold → candidate swing windows.
List<ShotWindow> detectShots(
  List<TimedKeypoints> frames, {
  double baseThreshold = 6.0,
  int window = 45,
  int minGap = 30,
  bool needsFollowThrough = true,
}) {
  final speeds = wristSpeeds(frames);
  final n = speeds.length;
  if (n < 10) return [];
  var mean = 0.0;
  for (final s in speeds) {
    mean += s;
  }
  mean /= n;
  var variance = 0.0;
  for (final s in speeds) {
    variance += (s - mean) * (s - mean);
  }
  variance /= n;
  final threshold = math.max(baseThreshold, mean + 2.5 * math.sqrt(variance));
  final shots = <ShotWindow>[];
  var i = 1;
  while (i < n - 1) {
    if (speeds[i] >= threshold &&
        speeds[i] >= speeds[i - 1] &&
        speeds[i] >= speeds[i + 1]) {
      if (shots.isNotEmpty && i - shots.last.peak < minGap) {
        if (speeds[i] > shots.last.peakSpeed) {
          shots[shots.length - 1] = ShotWindow(
            peak: i,
            start: math.max(0, i - window),
            end: math.min(n - 1, i + window),
            peakSpeed: speeds[i],
          );
        }
        i++;
        continue;
      }
      shots.add(ShotWindow(
        peak: i,
        start: math.max(0, i - window),
        end: math.min(n - 1, i + window),
        peakSpeed: speeds[i],
      ));
    }
    i++;
  }
  shots.removeWhere((shot) => !_validateShotWindow(frames, shot, speeds,
      needsFollowThrough: needsFollowThrough));
  return shots;
}

/// Stroke label and confidence (0–1). Frames normalized, dominant = right.
///
/// [allowed]: strokes the player said they are practising (empty = any). With
/// one entry there is nothing to decide.
///
///  * Serve: both wrists above the shoulders before contact, hit overhead.
///  * Volley: short hand path and little body turn.
///  * Forehand/backhand, from three signs that fail in different views:
///    the coil direction (blind from straight behind or in front), the side of
///    the body the hand loads on (blind from the side), and whether the free
///    hand stays on the racquet (backhand).
(Stroke, double) classifyShot(
  List<TimedKeypoints> frames,
  ShotWindow shot, {
  Set<Stroke> allowed = const {},
}) {
  if (allowed.length == 1) return (allowed.first, 1.0);
  bool ok(Stroke s) => allowed.isEmpty || allowed.contains(s);

  final s = shot.start, p = shot.peak;
  final peakKp = frames[p].keypoints;
  var bothUp = 0;
  for (var i = s; i <= p; i++) {
    final kp = frames[i].keypoints;
    if (kp[Kp.leftWrist][1] > kp[Kp.leftShoulder][1] &&
        kp[Kp.rightWrist][1] > kp[Kp.rightShoulder][1]) {
      bothUp++;
    }
  }
  if (ok(Stroke.serve) &&
      bothUp > 0 &&
      peakKp[Kp.rightWrist][1] > peakKp[Kp.nose][1]) {
    return (Stroke.serve, math.min(1.0, 0.4 + bothUp / 10.0));
  }

  final bw = backswingFrame(frames, s, p);
  final turn = bodyTurn(frames, s, bw);
  if (ok(Stroke.volley)) {
    var minX = double.infinity, maxX = double.negativeInfinity;
    var minY = double.infinity, maxY = double.negativeInfinity;
    for (var i = s; i <= p; i++) {
      final w = frames[i].keypoints[Kp.rightWrist];
      minX = math.min(minX, w[0]);
      maxX = math.max(maxX, w[0]);
      minY = math.min(minY, w[1]);
      maxY = math.max(maxY, w[1]);
    }
    final reach = _dist([minX, minY], [maxX, maxY]);
    if ((reach < 1.0 && turn.abs() < 55.0) ||
        !(ok(Stroke.forehand) || ok(Stroke.backhand))) {
      return (Stroke.volley, ((0.85 - reach) / 0.35).clamp(0.1, 1.0));
    }
  }
  if (!ok(Stroke.backhand)) return (Stroke.forehand, 0.6);
  if (!ok(Stroke.forehand)) return (Stroke.backhand, 0.6);

  final startYaw = bodyYaw(frames, s) * math.pi / 180.0;
  var facing = 0.0;
  for (var i = s; i <= math.min(p, s + 4); i++) {
    final kp = frames[i].keypoints;
    facing += kp[Kp.nose][0] -
        (kp[Kp.leftShoulder][0] + kp[Kp.rightShoulder][0]) / 2.0;
  }
  final turnSign = facing >= 0.0 ? 1.0 : -1.0;
  final square = math.cos(startYaw);
  final sideSign = square >= 0.0 ? 1.0 : -1.0;
  final kp = frames[bw].keypoints;
  final turnEv =
      (turn * turnSign / 45.0).clamp(-1.0, 1.0) * math.sin(startYaw);
  final sideEv =
      (kp[Kp.rightWrist][0] * sideSign / 0.6).clamp(-1.0, 1.0) * square.abs();
  final handsEv = ((_dist(kp[Kp.leftWrist], kp[Kp.rightWrist]) - 0.45) / 0.45)
      .clamp(-1.0, 1.0);
  final score = turnEv + sideEv + 0.6 * handsEv;
  return (
    score >= 0.0 ? Stroke.forehand : Stroke.backhand,
    math.min(1.0, score.abs()),
  );
}

/// Wrist rearmost point: min projection onto the swing direction at peak.
int backswingFrame(List<TimedKeypoints> frames, int start, int peak) {
  if (peak - start < 2) return start;
  final a = frames[math.max(start, peak - 3)].keypoints[Kp.rightWrist];
  final b = frames[peak].keypoints[Kp.rightWrist];
  var dx = b[0] - a[0], dy = b[1] - a[1];
  final norm = math.sqrt(dx * dx + dy * dy);
  if (norm < 1e-9) return start;
  dx /= norm;
  dy /= norm;
  var bestI = start;
  var bestV = double.infinity;
  for (var i = start; i <= peak; i++) {
    final w = frames[i].keypoints[Kp.rightWrist];
    final v = w[0] * dx + w[1] * dy;
    if (v < bestV) {
      bestV = v;
      bestI = i;
    }
  }
  return bestI;
}
