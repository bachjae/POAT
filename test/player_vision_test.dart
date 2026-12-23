/// Player crop, hand close-up and racquet decoding.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rallycoach/core/camera/frame_converter.dart';
import 'package:rallycoach/core/engine/engine_types.dart';
import 'package:rallycoach/core/pose/player_tracker.dart';
import 'package:rallycoach/core/pose/racquet_decoder.dart';

/// Standing player, torso 60 px, hips at (400, 300).
List<List<double>> player({double conf = 0.9}) {
  final kp = [
    for (var i = 0; i < Kp.count; i++) [400.0, 300.0, conf],
  ];
  void put(int i, double x, double y) => kp[i] = [x, y, conf];
  put(Kp.nose, 400, 215);
  put(Kp.leftShoulder, 380, 240);
  put(Kp.rightShoulder, 420, 240);
  put(Kp.rightWrist, 470, 280);
  put(Kp.leftHip, 388, 300);
  put(Kp.rightHip, 412, 300);
  put(Kp.leftAnkle, 390, 410);
  put(Kp.rightAnkle, 410, 410);
  return kp;
}

Float32List flat(List<List<double>> kp) =>
    Float32List.fromList([for (final p in kp) ...p]);

void main() {
  group('PlayerTracker', () {
    test('zooms in on the player and keeps every joint in view', () {
      final t = PlayerTracker()..update(player(), width: 1280, height: 720);
      final crop = t.crop!;
      expect(crop.size, lessThan(400));
      for (final p in player()) {
        expect(p[0], inInclusiveRange(crop.x, crop.x + crop.size));
        expect(p[1], inInclusiveRange(crop.y, crop.y + crop.size));
      }
    });

    test('rides out a few blurred frames, then searches the whole frame', () {
      final t = PlayerTracker(lostAfterFrames: 3)
        ..update(player(), width: 1280, height: 720);
      final blurred = player(conf: 0.05);
      t.update(blurred, width: 1280, height: 720);
      t.update(blurred, width: 1280, height: 720);
      expect(t.crop, isNotNull);
      t.update(blurred, width: 1280, height: 720);
      expect(t.crop, isNull);
    });
  });

  test('a cropped conversion maps back to full-frame coordinates', () {
    // 8×8 BGRA, one red pixel at (5, 2).
    final bytes = Uint8List(8 * 8 * 4);
    bytes[(2 * 8 + 5) * 4 + 2] = 255;
    final f = bgraToRgb(
      width: 8,
      height: 8,
      bgra: bytes,
      rowStride: 32,
      outSize: 4,
      crop: const CropRegion(x: 4, y: 0, size: 4),
    );
    final red = [
      for (var i = 0; i < 16; i++)
        if (f.image.bytes[i * 3] == 255) i,
    ];
    expect(red, [2 * 4 + 1]);
    expect(((1 + 0.5) - f.padX) / f.scale, closeTo(5.5, 0.01));
    expect(((2 + 0.5) - f.padY) / f.scale, closeTo(2.5, 0.01));
  });

  group('hand close-up', () {
    test('is centred on the racquet hand and scaled to the body', () {
      final crop = racquetHandCrop(flat(player()), leftHand: false)!;
      expect(crop.x + crop.size / 2, closeTo(470, 0.01));
      expect(crop.y + crop.size / 2, closeTo(280, 0.01));
      expect(crop.size, closeTo(60 * 2 * kHandCropTorsos, 0.01));
    });

    test('is skipped when the hand is hidden', () {
      final kp = player()..[Kp.rightWrist][2] = 0.05;
      expect(racquetHandCrop(flat(kp), leftHand: false), isNull);
    });
  });

  group('RacquetDecoder', () {
    final decoder = RacquetDecoder();
    late Float32List boxes, scores;
    setUp(() {
      boxes = Float32List(decoder.anchorCount * 4);
      scores = Float32List(decoder.anchorCount * 90);
    });

    test('covers the anchors the model emits', () {
      expect(decoder.anchorCount, 19206);
    });

    test('takes the best racquet near the hand, not the best overall', () {
      // First anchor of the grid sits top-left; one in the middle row is near
      // the hand. The far one scores higher.
      const nearHand = (20 * 40 + 20) * 9;
      scores[0 * 90 + 42] = 0.9;
      scores[nearHand * 90 + 42] = 0.5;
      final box = decoder.decode(boxes, scores,
          handX: 160, handY: 160, maxHandGap: 40)!;
      expect(box.score, closeTo(0.5, 1e-6));
      expect((box.left + box.right) / 2, closeTo(164, 0.5));
    });

    test('ignores other objects', () {
      scores[5 * 90 + 41] = 0.99;
      expect(
          decoder.decode(boxes, scores,
              handX: 4, handY: 4, maxHandGap: 400),
          isNull);
    });
  });

  test('the shaft runs from the hand through the box', () {
    final r = racquetFromBox(const RacquetBox(100, 90, 200, 110, 0.8),
        handX: 100, handY: 100)!;
    expect(r.handle, [100, 100]);
    expect(r.tip[0], closeTo(200, 0.01));
    expect(r.tip[1], closeTo(100, 0.01));
    expect(
        racquetFromBox(const RacquetBox(0, 0, 100, 100, 0.8),
            handX: 50, handY: 50),
        isNull);
  });
}
