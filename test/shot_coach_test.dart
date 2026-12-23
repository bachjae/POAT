/// What the coach says after each ball.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:rallycoach/core/coach/coaching_knowledge.dart';
import 'package:rallycoach/core/coach/personality.dart';
import 'package:rallycoach/core/coach/shot_coach.dart';
import 'package:rallycoach/core/coach/tts_coach.dart';
import 'package:rallycoach/core/engine/engine_types.dart';
import 'package:rallycoach/core/session/shot_processor.dart';

MetricDeviation fault(String id, String direction, double severity,
        {String phase = 'contact', double weight = 0.3}) =>
    MetricDeviation(
      phase: phase,
      id: id,
      value: 0,
      ideal: const [0, 1],
      direction: direction,
      severity: severity,
      weight: weight,
      cue: 'fallback',
    );

ShotEvent shot(
  List<MetricDeviation> faults, {
  double armConfidence = 1,
  double classificationConf = 1,
  Stroke stroke = Stroke.forehand,
  bool racquetSeen = true,
}) =>
    ShotEvent(
      stroke: stroke,
      score: ShotScore(score: 70, phaseScores: const {}, deviations: faults),
      view: ViewBucket.sideRight,
      peakTimestampMs: 0,
      measured: {
        'preparation': {'shoulder_turn': 0},
        'contact': {
          'contact_in_front': 0,
          'elbow_angle': 0,
          if (racquetSeen) 'racquet_angle': 0,
        },
        'follow_through': {'wrist_finish_height': 0},
      },
      wristTrail: const [],
      armConfidence: armConfidence,
      classificationConf: classificationConf,
    );

void main() {
  final bank = PhraseBank.fromJsonString(
      File('assets/phrases/maya.json').readAsStringSync());
  final knowledge = CoachingKnowledge.fromJsonString(
      File('assets/reference/coaching_knowledge.json').readAsStringSync());
  late ShotCoach coach;

  setUp(() => coach =
      ShotCoach(bank: bank, knowledge: knowledge, rng: math.Random(1)));

  ShotCall? call(List<MetricDeviation> faults, {bool complete = false}) =>
      coach.judge(shot(faults), const {}, complete: complete);
  final late_ = fault('contact_in_front', 'low', 0.6);
  final cramped = fault('elbow_angle', 'low', 0.9);

  test('sticks to one fault until it is fixed, then moves on', () {
    final first = call([late_])!;
    expect(first.kind, CoachUtteranceKind.cue);
    expect(bank.variantsFor('cue:contact_in_front:low'), contains(first.text));

    expect(call([cramped, late_])!.text, first.text,
        reason: 'a bigger fault on the next ball does not change the topic');

    expect(bank.variantsFor('good'), contains(call([cramped])!.text));
    expect(bank.variantsFor('good'), contains(call([cramped])!.text));
    expect(bank.variantsFor('fixed'), contains(call([cramped])!.text));
    expect(bank.variantsFor('cue:elbow_angle:low'),
        contains(call([cramped])!.text));
  });

  test('notices a clear improvement that is not there yet', () {
    call([late_]);
    final better = call([fault('contact_in_front', 'low', 0.32)])!;
    expect(better.kind, CoachUtteranceKind.praise);
    expect(bank.variantsFor('better'), contains(better.text));
  });

  test('gives up on a cue that is not landing', () {
    for (var i = 0; i < 7; i++) {
      expect(call([late_])!.kind, CoachUtteranceKind.cue);
    }
    expect(bank.variantsFor('cue:elbow_angle:low'),
        contains(call([late_, cramped])!.text));
    expect(coach.focus!.metricId, 'elbow_angle');
  });

  test('small misses are not worth a correction', () {
    expect(call([fault('elbow_angle', 'low', 0.2)]), isNull);
    expect(call([fault('elbow_angle', 'low', 0.2)], complete: true)!.kind,
        CoachUtteranceKind.praise);
  });

  test('says nothing when it could not see', () {
    expect(coach.judge(shot([late_], armConfidence: 0.1), const {},
        complete: true), isNull);
    expect(coach.judge(shot([late_], classificationConf: 0.1), const {},
        complete: true), isNull);
  });

  test('follow-through faults wait for the follow-through', () {
    final low =
        fault('wrist_finish_height', 'low', 0.8, phase: 'follow_through');
    expect(call([low]), isNull);
    expect(call([low], complete: true)!.kind, CoachUtteranceKind.cue);
    expect(call([]), isNull, reason: 'too early to tell if the finish is fixed');
    expect(call([], complete: true)!.kind, CoachUtteranceKind.praise);
  });

  test('never praises a fix it could not measure', () {
    coach.judge(shot([fault('racquet_angle', 'high', 0.8)]), const {},
        complete: false);
    final unseen = shot([], racquetSeen: false);
    expect(coach.judge(unseen, const {}, complete: false), isNull);
    expect(coach.judge(unseen, const {}, complete: true), isNull);
    expect(coach.judge(unseen, const {}, complete: true), isNull);
    expect(coach.focus!.metricId, 'racquet_angle');
    coach.judge(unseen, const {}, complete: true);
    expect(coach.focus, isNull, reason: 'moves to something it can see');
  });

  test('each stroke keeps its own focus', () {
    call([late_]);
    coach.judge(shot([cramped], stroke: Stroke.backhand), const {},
        complete: false);
    expect(coach.focus!.metricId, 'elbow_angle');
    call([late_]);
    expect(coach.focus!.metricId, 'contact_in_front');
  });

  test('explains with the fix first, then the feel, then stays quiet', () {
    for (var i = 0; i < 5; i++) {
      call([late_]);
    }
    final notes = knowledge.faultFor('contact_in_front', 'low')!;
    expect(coach.explain(), allOf(contains('last 5'), endsWith(notes.fix)));
    expect(coach.explain(), endsWith(notes.feel));
    expect(coach.explain(), isNull);
  });

  test('straight legs are told to bend, not to stand taller', () {
    final cue = bank.variantsFor('cue:knee_flexion:high');
    expect(cue, contains('Bend your knees'));
    expect(knowledge.faultFor('knee_flexion', 'high')!.name,
        contains('stiff legs'));
  });
}
