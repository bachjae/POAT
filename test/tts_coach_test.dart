/// TtsCoach: cues are immediate or dropped, explanations yield to play,
/// system messages finish.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rallycoach/core/coach/tts_coach.dart';

/// Speaks until [finish] or [stop], like a real voice.
class FakeSpeechEngine implements SpeechEngine {
  final List<String> spoken = [];
  int stops = 0;
  Completer<void>? _current;

  @override
  Future<void> configure({required double pitch, required double rate}) async {}

  @override
  Future<void> speak(String text) {
    spoken.add(text);
    return (_current = Completer<void>()).future;
  }

  void finish() {
    if (_current?.isCompleted == false) _current!.complete();
  }

  @override
  Future<void> stop() async {
    stops++;
    finish();
  }
}

void main() {
  late FakeSpeechEngine engine;
  late DateTime now;
  late TtsCoach coach;

  setUp(() {
    engine = FakeSpeechEngine();
    now = DateTime(2026, 6, 11, 12, 0, 0);
    coach = TtsCoach(engine, clock: () => now);
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('speaks a cue at once and mirrors it to captions', () async {
    final captions = <CaptionEvent>[];
    coach.captions.listen(captions.add);
    coach.submit('Turn earlier', CoachUtteranceKind.cue);
    await settle();
    expect(engine.spoken, ['Turn earlier']);
    expect(captions.single.text, 'Turn earlier');
    expect(captions.single.kind, CoachUtteranceKind.cue);
  });

  test('every shot gets its cue: no cooldown between them', () async {
    for (final text in ['one', 'two', 'three']) {
      coach.submit(text, CoachUtteranceKind.cue);
      await settle();
      engine.finish();
      await settle();
    }
    expect(engine.spoken, ['one', 'two', 'three']);
  });

  test('a new cue cuts off the old one', () async {
    coach.submit('old', CoachUtteranceKind.cue);
    await settle();
    coach.submit('new', CoachUtteranceKind.praise);
    await settle();
    expect(engine.stops, 1);
    expect(engine.spoken, ['old', 'new']);
    expect(coach.isIdle, isFalse, reason: 'the new one is still playing');
    engine.finish();
    await settle();
    expect(coach.isIdle, isTrue);
  });

  test('a cue waits for a system message, but not for long', () async {
    coach.submit('I lost you', CoachUtteranceKind.system);
    await settle();
    coach.submit('fresh', CoachUtteranceKind.cue);
    now = now.add(const Duration(milliseconds: 800));
    engine.finish();
    await settle();
    expect(engine.spoken, ['I lost you', 'fresh']);

    engine.finish();
    await settle();
    coach.submit('Paused', CoachUtteranceKind.system);
    await settle();
    coach.submit('stale', CoachUtteranceKind.cue);
    now = now.add(const Duration(seconds: 2));
    engine.finish();
    await settle();
    expect(engine.spoken, ['I lost you', 'fresh', 'Paused']);
  });

  test('an explanation never interrupts and stops when play resumes',
      () async {
    coach.submit('cue', CoachUtteranceKind.cue);
    await settle();
    coach.submit('long story', CoachUtteranceKind.explanation);
    await settle();
    expect(engine.spoken, ['cue']);

    engine.finish();
    await settle();
    coach.submit('long story', CoachUtteranceKind.explanation);
    await settle();
    coach.onSwingStart();
    await settle();
    expect(engine.stops, 1);
    expect(coach.isIdle, isTrue);
  });

  test('a swing does not cut off a cue', () async {
    coach.submit('cue', CoachUtteranceKind.cue);
    await settle();
    coach.onSwingStart();
    expect(engine.stops, 0);
  });
}
