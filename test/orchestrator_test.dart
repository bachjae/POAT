/// Full session loop: fixture pose stream → engine → cues → persistence, with every hardware seam faked.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rallycoach/core/brain/cue_validator.dart';
import 'package:rallycoach/core/brain/llm_runner.dart';
import 'package:rallycoach/core/brain/prompt_builder.dart';
import 'package:rallycoach/core/coach/coaching_knowledge.dart';
import 'package:rallycoach/core/coach/personality.dart';
import 'package:rallycoach/core/coach/tts_coach.dart';
import 'package:rallycoach/core/engine/engine_types.dart';
import 'package:rallycoach/core/engine/reference_library.dart';
import 'package:rallycoach/core/pose/pose_source.dart';
import 'package:rallycoach/core/session/orchestrator.dart';
import 'package:rallycoach/core/session/summary_generator.dart';
import 'package:rallycoach/core/storage/database.dart';
import 'package:rallycoach/core/storage/session_repository.dart';

class RecordingSpeechEngine implements SpeechEngine {
  final List<String> spoken = [];

  @override
  Future<void> configure({required double pitch, required double rate}) async {}

  @override
  Future<void> speak(String text) async => spoken.add(text);

  @override
  Future<void> stop() async {}
}

List<PoseFrame> _vectorFrames(String name) {
  final vectors = jsonDecode(
          File('test/fixtures/engine_vectors.json').readAsStringSync())
      as Map<String, dynamic>;
  final c = (vectors['pipeline'] as List)
      .cast<Map<String, dynamic>>()
      .firstWhere((v) => v['name'] == name);
  return [
    for (final f in c['input_frames'] as List)
      PoseFrame(
        timestampMs: f['t'] as int,
        keypoints: [
          for (final p in f['kp'] as List)
            [for (final v in p as List) (v as num).toDouble()],
        ],
      ),
  ];
}

Future<void> settle([int turns = 20]) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late AppDatabase db;
  late SessionRepository repository;
  late RecordingSpeechEngine engine;
  late TtsCoach coach;
  late DateTime now;
  late ReferenceLibrary references;
  late PhraseBank bank;
  late PromptBuilder prompts;
  late CueValidator validator;
  late DrillCatalog catalog;
  late CoachingKnowledge knowledge;

  setUpAll(() async {
    references =
        await ReferenceLibrary.load((p) async => File(p).readAsString());
    bank = PhraseBank.fromJsonString(
        File('assets/phrases/coach_k.json').readAsStringSync());
    prompts =
        await PromptBuilder.load((p) async => File(p).readAsString());
    validator = CueValidator.fromJsonString(
        File('assets/prompts/cue_lexicon.json').readAsStringSync());
    catalog = DrillCatalog.fromJsonString(
        File('assets/drills.json').readAsStringSync());
    knowledge =
        await CoachingKnowledge.load((p) async => File(p).readAsString());
  });

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repository = SessionRepository(db);
    engine = RecordingSpeechEngine();
    now = DateTime(2026, 6, 11, 9, 0);
    coach = TtsCoach(engine, clock: () => now);
  });

  tearDown(() async {
    await db.close();
  });

  SessionOrchestrator orchestrator({LlmRunner? brain, bool loop = false}) =>
      SessionOrchestrator(
        poseSource: FixturePoseSource(
            _vectorFrames('forehand_side_left_q0.4_s19'),
            loop: loop),
        coach: coach,
        bank: bank,
        references: references,
        repository: repository,
        catalog: catalog,
        knowledge: knowledge,
        config: const SessionConfig(
          type: 'forehand',
          coachId: 'coach_k',
          skillTier: 'intermediate',
        ),
        brain: brain,
        prompts: prompts,
        validator: validator,
        clock: () => now,
        rng: math.Random(3),
      );

  test('lite-mode session end to end: setup, lock, cue, persist', () async {
    final o = orchestrator();
    final phases = <SessionPhase>[];
    o.phase.listen(phases.add);

    await o.beginSetup();
    await settle();
    expect(engine.spoken, isNotEmpty,
        reason: 'player lock announces "I can see you"');
    expect(bank.variantsFor('system:see_you'), contains(engine.spoken.first));

    o.beginLive();
    await settle(250);

    expect(o.currentStats.shots, 1);
    expect(o.currentStats.lastScore, greaterThan(0));
    // The deviated swing produced a spoken technique cue.
    final cueTexts = engine.spoken.skip(2);
    expect(cueTexts, isNotEmpty);

    now = now.add(const Duration(minutes: 12));
    final result = await o.end();
    expect(o.currentPhase, SessionPhase.summary);
    expect(result.summary.overallScore, greaterThan(0));
    expect(result.summary.improvements, isNotEmpty);

    final stored = await repository.lastSession();
    expect(stored, isNotNull);
    expect(stored!.type, 'forehand');
    expect(stored.shotsTotal, 1);
    expect(stored.durationS, 12 * 60);
    final shots = await repository.shotsForSession(result.sessionId);
    expect(shots.single.stroke, 'forehand');

    // Deep tracking: the full deviation list rides along with each shot…
    final deviations = jsonDecode(shots.single.deviations) as List;
    expect(deviations, isNotEmpty,
        reason: 'the deviated fixture swing stores every deviation');
    expect((deviations.first as Map)['id'], shots.single.topDeviationId);
    expect((deviations.first as Map).keys,
        containsAll(['id', 'phase', 'direction', 'severity']));
    // …and the computed insights blob persists with the session.
    final insights =
        jsonDecode(stored.insights) as Map<String, dynamic>;
    expect((insights['strokes'] as Map).keys, contains('forehand'));
    expect(insights['timeline'], hasLength(1));
    expect(insights['best_shot_index'], 0);
    await o.dispose();
  });

  /// [copies] back-to-back repeats of a fixture swing.
  List<PoseFrame> repeated(String name, int copies) {
    final base = _vectorFrames(name);
    final span = base.last.timestampMs + 500;
    return [
      for (var copy = 0; copy < copies; copy++)
        for (final f in base)
          PoseFrame(
              timestampMs: f.timestampMs + span * copy, keypoints: f.keypoints),
    ];
  }

  SessionOrchestrator session(List<PoseFrame> frames,
          {LlmRunner? brain, String? goal}) =>
      SessionOrchestrator(
        poseSource: FixturePoseSource(frames),
        coach: coach,
        bank: bank,
        references: references,
        repository: repository,
        catalog: catalog,
        knowledge: knowledge,
        config: SessionConfig(
          type: 'forehand',
          coachId: 'coach_k',
          skillTier: 'intermediate',
          goalMetricId: goal,
        ),
        brain: brain,
        prompts: prompts,
        validator: validator,
        clock: () => now,
        rng: math.Random(3),
      );

  test('every shot gets one short call', () async {
    final calls = <CaptionEvent>[];
    coach.captions.listen((c) {
      if (c.kind == CoachUtteranceKind.cue ||
          c.kind == CoachUtteranceKind.praise) {
        calls.add(c);
      }
    });
    final o = session(repeated('forehand_side_left_q0.4_s19', 4));
    await o.beginSetup();
    await settle();
    o.beginLive();
    await settle(900);
    expect(o.currentStats.shots, 4);
    expect(calls, hasLength(4));
    for (final c in calls) {
      expect(c.text.split(' ').length, lessThanOrEqualTo(4), reason: c.text);
    }
    expect(calls.map((c) => c.kind), everyElement(CoachUtteranceKind.cue));
    expect(calls.take(2).map((c) => c.text).toSet(), hasLength(1),
        reason: 'the same fault is worked on, not a new one each ball');
    await o.end();
    await o.dispose();
  });

  test('a pause gets one explanation from the bundled notes', () async {
    final o = session(repeated('forehand_side_left_q0.4_s19', 4));
    await o.beginSetup();
    await settle();
    o.beginLive();
    await settle(900);
    final before = engine.spoken.length;
    now = now.add(const Duration(seconds: 3));
    o.tick();
    await settle();
    expect(engine.spoken, hasLength(before), reason: 'too soon to talk');

    now = now.add(const Duration(seconds: 4));
    o.tick();
    await settle();
    expect(engine.spoken, hasLength(before + 1));
    final focus = o.currentStats.focusMetricId!;
    expect(
        engine.spoken.last,
        anyOf([
          for (final d in ['low', 'high'])
            if (knowledge.faultFor(focus, d) case final fault?)
              contains(fault.fix),
        ]));

    now = now.add(const Duration(seconds: 30));
    o.tick();
    await settle();
    expect(engine.spoken, hasLength(before + 1), reason: 'said once per pause');
    await o.end();
    await o.dispose();
  });

  test('the brain words the pause explanation, never the live cue', () async {
    final brain = FakeLlmRunner(
        fallbackResponse: 'Turn sooner and meet it in front with a longer arm');
    final o = session(repeated('forehand_side_left_q0.4_s19', 4),
        brain: brain, goal: 'contact_in_front');
    await o.beginSetup();
    await settle();
    o.beginLive();
    await settle(900);
    expect(brain.prompts, isEmpty);

    now = now.add(const Duration(seconds: 3));
    o.tick();
    await settle();
    expect(brain.prompts, hasLength(1));
    expect(brain.prompts.single, contains('Goal: contact_in_front'));
    now = now.add(const Duration(seconds: 4));
    o.tick();
    await settle();
    expect(engine.spoken.last,
        'Turn sooner and meet it in front with a longer arm');
    await o.end();
    await o.dispose();
  });

  test('brain summary headline lands in the stored session', () async {
    final brain = FakeLlmRunner(responses: [
      '{"headline": "Strong base, late shoulders", '
          '"what_worked": ["Contact"], "work_on": ["Turn"], '
          '"encouragement": "Your contact held up all session."}',
    ]);
    final o = orchestrator(brain: brain);
    await o.beginSetup();
    await settle();
    o.beginLive();
    await settle(250);
    expect(o.currentStats.shots, 1, reason: 'shot must land before end()');
    final result = await o.end();
    final stored = await repository.lastSession();
    expect(stored!.headline, 'Strong base, late shoulders');
    expect(stored.encouragement, 'Your contact held up all session.');
    expect(result.sessionId, stored.id);
    await o.dispose();
  });

  test('calibration: tier resolves after ten shots', () async {
    final o = SessionOrchestrator(
      poseSource: FixturePoseSource(
          _vectorFrames('forehand_side_left_q0.4_s19'),
          loop: true),
      coach: coach,
      bank: bank,
      references: references,
      repository: repository,
      catalog: catalog,
      knowledge: knowledge,
      config: const SessionConfig(
          type: 'forehand', coachId: 'maya', skillTier: null),
      clock: () => now,
      rng: math.Random(5),
    );
    expect(o.isCalibrating, isTrue);
    await o.beginSetup();
    await settle();
    o.beginLive();
    expect(o.currentPhase, SessionPhase.calibrating);

    while (o.currentStats.shots < 10) {
      now = now.add(const Duration(seconds: 1));
      await settle(50);
    }
    expect(o.isCalibrating, isFalse);
    expect(o.currentPhase, SessionPhase.live);
    expect(ReferenceLibrary.tiers, contains(o.skillTier));
    expect(await repository.getSetting('skill_tier'), o.skillTier);
    await o.end();
    await o.dispose();
  });

  test('two-stroke sequence transitions after 20 shots and announces', () async {
    final twoShots = _vectorFrames('forehand_side_left_q0.4_s19');
    final o = SessionOrchestrator(
      poseSource: FixturePoseSource(twoShots, loop: true),
      coach: coach,
      bank: bank,
      references: references,
      repository: repository,
      catalog: catalog,
      knowledge: knowledge,
      config: const SessionConfig(
        type: 'forehand',
        coachId: 'coach_k',
        skillTier: 'intermediate',
        strokeSequence: ['forehand', 'backhand'],
      ),
      clock: () => now,
      rng: math.Random(11),
    );
    await o.beginSetup();
    await settle();
    o.beginLive();

    // Drive shots until the transition fires (budget = 20).
    while (o.currentStats.shots < 20) {
      now = now.add(const Duration(seconds: 2));
      await settle(50);
    }
    // One more settle to let the transition announcement queue.
    await settle(20);

    final spokenJoined = engine.spoken.join(' ');
    expect(
      spokenJoined,
      anyOf(
        contains('backhand'),
        contains('Backhand'),
      ),
      reason: 'stroke_transition phrase announced with next stroke name',
    );

    final result = await o.end();
    final stored = await repository.lastSession();
    expect(jsonDecode(stored!.strokeSequence),
        equals(['forehand', 'backhand']),
        reason: 'sequence persisted in session row');
    expect(result.sessionId, stored.id);
    await o.dispose();
  });
}
