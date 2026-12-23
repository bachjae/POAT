/// Spoken coaching (SPEC §8).
///
/// A shot cue is only useful while the player still feels the swing, so it
/// is spoken at once or not at all: a new cue cuts off whatever is playing,
/// and one that had to wait past [cueLifetime] is dropped. Longer
/// explanations play only when nothing else is, and stop as soon as the
/// player swings again. System messages ("I lost you") always finish first.
///
/// Every utterance is mirrored to [captions] BEFORE speech starts, so the
/// coach is fully usable without sound.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

enum CoachUtteranceKind {
  /// What to change on the next ball.
  cue,

  /// The last ball was right.
  praise,

  /// The longer "why and how", for pauses.
  explanation,

  /// Session state: started, paused, player lost.
  system,
}

class CaptionEvent {
  const CaptionEvent({required this.text, required this.kind, required this.at});

  final String text;
  final CoachUtteranceKind kind;
  final DateTime at;
}

/// Thin platform seam so the queue logic is unit-testable.
abstract class SpeechEngine {
  Future<void> configure({required double pitch, required double rate});

  /// Completes when the text has been spoken or cut off.
  Future<void> speak(String text);

  Future<void> stop();
}

/// flutter_tts wiring — device-only by design (OS offline voices).
class FlutterTtsEngine implements SpeechEngine {
  final FlutterTts _tts = FlutterTts();

  @override
  Future<void> configure({required double pitch, required double rate}) async {
    await _tts.awaitSpeakCompletion(true);
    await _tts.setPitch(pitch);
    await _tts.setSpeechRate(rate * 0.5); // flutter_tts normal speed ~0.5.
    // The first utterance pays for loading the voice (up to a second on
    // Android). Pay it here, silently, instead of on the first cue.
    await _tts.setVolume(0);
    await _tts.speak('ready');
    await _tts.setVolume(1);
  }

  @override
  Future<void> speak(String text) => _tts.speak(text);

  @override
  Future<void> stop() => _tts.stop();
}

class TtsCoach {
  TtsCoach(this._engine, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final SpeechEngine _engine;
  final DateTime Function() _clock;

  /// How long a cue stays worth saying.
  static const Duration cueLifetime = Duration(milliseconds: 1200);

  final _captions = StreamController<CaptionEvent>.broadcast();
  CoachUtteranceKind? _playing;

  /// Bumped per utterance so a cut-off one can't clear its successor's state.
  int _utterance = 0;
  ({String text, CoachUtteranceKind kind, DateTime at})? _waiting;
  bool _disposed = false;

  /// Every spoken utterance, mirrored before speech starts.
  Stream<CaptionEvent> get captions => _captions.stream;

  bool get isIdle => _playing == null;

  void submit(String text, CoachUtteranceKind kind) {
    if (_disposed || text.isEmpty) return;
    switch (kind) {
      case CoachUtteranceKind.system:
        _waiting = null;
        unawaited(_play(text, kind));
      case CoachUtteranceKind.cue:
      case CoachUtteranceKind.praise:
        if (_playing == CoachUtteranceKind.system) {
          _waiting = (text: text, kind: kind, at: _clock());
        } else {
          unawaited(_play(text, kind));
        }
      case CoachUtteranceKind.explanation:
        if (_playing == null) unawaited(_play(text, kind));
    }
  }

  /// The player is hitting again: an explanation would now talk over play.
  void onSwingStart() {
    if (_playing != CoachUtteranceKind.explanation) return;
    _utterance++;
    _playing = null;
    unawaited(_engine.stop());
  }

  Future<void> _play(String text, CoachUtteranceKind kind) async {
    final id = ++_utterance;
    final interrupting = _playing != null;
    _playing = kind;
    if (!_captions.isClosed) {
      _captions.add(CaptionEvent(text: text, kind: kind, at: _clock()));
    }
    if (kind == CoachUtteranceKind.system) {
      _haptic(HapticFeedback.mediumImpact);
    }
    try {
      if (interrupting) {
        await _engine.stop();
        if (id != _utterance || _disposed) return;
      }
      await _engine.speak(text);
    } catch (_) {
      // Speech failed; the caption has already carried the message.
    }
    if (id != _utterance || _disposed) return;
    _playing = null;
    final next = _waiting;
    _waiting = null;
    if (next != null && _clock().difference(next.at) <= cueLifetime) {
      unawaited(_play(next.text, next.kind));
    }
  }

  /// Best-effort haptic tap; speech must never depend on the services
  /// binding being up (plain unit tests construct TtsCoach directly).
  static void _haptic(Future<void> Function() impact) {
    try {
      unawaited(impact().catchError((Object _) {}));
    } catch (_) {
      // No binding / no vibrator — the voice still works.
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _waiting = null;
    await _engine.stop();
    await _captions.close();
  }
}
