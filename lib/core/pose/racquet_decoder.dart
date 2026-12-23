/// Decodes EfficientDet-Lite0 output into racquet boxes, and boxes into the
/// handle → throat → tip skeleton the engine scores.
///
/// The bundled model (assets/models/racquet_efficientdet_lite0.tflite,
/// Apache-2.0) has no post-processing op: it emits raw box offsets for 19,206
/// anchors plus 90 class scores each. Only the "tennis racket" class is read.
/// Pure Dart, mirrors `Det` in python_lab/vision/pipe.py.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../camera/frame_converter.dart';
import '../engine/engine_types.dart';
import 'racquet_detector.dart';

const int kRacquetInputSize = 320;
const int _kClasses = 90;
const int _kRacquetClass = 42;
const double _kAnchorScale = 3.0;

/// Square around the racquet hand, wide enough for the racquet at any angle
/// (1.9 torso lengths each way). [kp] is 17 × (x, y, score) flattened.
/// Null when the hand or trunk isn't visible.
CropRegion? racquetHandCrop(Float32List kp, {required bool leftHand}) {
  double x(int i) => kp[i * 3];
  double y(int i) => kp[i * 3 + 1];
  bool seen(int i) => kp[i * 3 + 2] >= 0.2;
  final wrist = leftHand ? Kp.leftWrist : Kp.rightWrist;
  if (!seen(wrist) ||
      !seen(Kp.leftShoulder) ||
      !seen(Kp.rightShoulder) ||
      !seen(Kp.leftHip) ||
      !seen(Kp.rightHip)) {
    return null;
  }
  final dx = (x(Kp.leftShoulder) + x(Kp.rightShoulder) - x(Kp.leftHip) -
          x(Kp.rightHip)) /
      2;
  final dy = (y(Kp.leftShoulder) + y(Kp.rightShoulder) - y(Kp.leftHip) -
          y(Kp.rightHip)) /
      2;
  final torso = math.sqrt(dx * dx + dy * dy);
  if (torso < 8) return null;
  final half = torso * kHandCropTorsos;
  return CropRegion(x: x(wrist) - half, y: y(wrist) - half, size: half * 2);
}

/// Half-width of the hand close-up in torso lengths.
const double kHandCropTorsos = 1.9;

/// A racquet box in model-input pixels.
class RacquetBox {
  const RacquetBox(this.left, this.top, this.right, this.bottom, this.score);

  final double left;
  final double top;
  final double right;
  final double bottom;
  final double score;
}

class RacquetDecoder {
  RacquetDecoder() : _anchors = _buildAnchors();

  /// cy, cx, h, w per anchor.
  final Float32List _anchors;

  int get anchorCount => _anchors.length ~/ 4;

  static Float32List _buildAnchors() {
    final out = <double>[];
    for (var level = 3; level <= 7; level++) {
      final stride = 1 << level;
      final cells = (kRacquetInputSize / stride).ceil();
      for (var y = 0; y < cells; y++) {
        for (var x = 0; x < cells; x++) {
          for (var octave = 0; octave < 3; octave++) {
            for (final aspect in const [1.0, 2.0, 0.5]) {
              final base =
                  _kAnchorScale * stride * math.pow(2.0, octave / 3.0);
              final q = math.sqrt(aspect);
              out
                ..add((y + 0.5) * stride)
                ..add((x + 0.5) * stride)
                ..add(base / q)
                ..add(base * q);
            }
          }
        }
      }
    }
    return Float32List.fromList(out);
  }

  /// Best racquet whose box reaches within [maxHandGap] of the hand at
  /// ([handX], [handY]) — a racquet lying on the bench or in the other
  /// player's hand is not this player's racquet.
  RacquetBox? decode(
    Float32List boxes,
    Float32List scores, {
    required double handX,
    required double handY,
    required double maxHandGap,
    double minScore = 0.2,
  }) {
    RacquetBox? best;
    final n = anchorCount;
    for (var i = 0; i < n; i++) {
      final score = scores[i * _kClasses + _kRacquetClass];
      if (score < minScore || (best != null && score <= best.score)) continue;
      final a = i * 4;
      final ah = _anchors[a + 2], aw = _anchors[a + 3];
      final cy = boxes[a] * ah + _anchors[a];
      final cx = boxes[a + 1] * aw + _anchors[a + 1];
      final h = math.exp(math.min(boxes[a + 2], 5.0)) * ah;
      final w = math.exp(math.min(boxes[a + 3], 5.0)) * aw;
      final box =
          RacquetBox(cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2, score);
      final gapX = math.max(
          0.0, math.max(box.left - handX, handX - box.right));
      final gapY = math.max(
          0.0, math.max(box.top - handY, handY - box.bottom));
      if (math.sqrt(gapX * gapX + gapY * gapY) > maxHandGap) continue;
      best = box;
    }
    return best;
  }
}

/// Box + hand → racquet skeleton. The shaft runs from the hand through the
/// middle of the box and ends where it leaves the box on the far side.
/// Null when the hand sits at the box centre and no direction exists.
RacquetObservation? racquetFromBox(
  RacquetBox box, {
  required double handX,
  required double handY,
}) {
  final cx = (box.left + box.right) / 2, cy = (box.top + box.bottom) / 2;
  final dx = cx - handX, dy = cy - handY;
  final norm = math.sqrt(dx * dx + dy * dy);
  final diag = math.sqrt(math.pow(box.right - box.left, 2) +
      math.pow(box.bottom - box.top, 2));
  if (norm < 0.1 * diag) return null;
  final ux = dx / norm, uy = dy / norm;
  final tx = ux.abs() < 1e-6
      ? double.infinity
      : (box.right - box.left) / 2 / ux.abs();
  final ty = uy.abs() < 1e-6
      ? double.infinity
      : (box.bottom - box.top) / 2 / uy.abs();
  final length = norm + math.min(tx, ty);
  return RacquetObservation(
    handle: [handX, handY],
    throat: [handX + ux * length * 0.32, handY + uy * length * 0.32],
    tip: [handX + ux * length, handY + uy * length],
    presence: box.score,
  );
}
