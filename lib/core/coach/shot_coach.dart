/// Decides what to say after each shot.
///
/// Works the way a coach feeding balls does: pick ONE thing, repeat it until
/// it changes, say so when it does, then move on. Each stroke keeps its own
/// focus so a serve doesn't reset the forehand work.
library;

import 'dart:math' as math;

import '../engine/cue_prioritizer.dart';
import '../engine/engine_types.dart';
import '../session/shot_processor.dart';
import 'coaching_knowledge.dart';
import 'personality.dart';
import 'tts_coach.dart';

typedef ShotCall = ({String text, CoachUtteranceKind kind});

/// The fault being worked on for one stroke.
class ShotFocus {
  ShotFocus({
    required this.metricId,
    required this.phase,
    required this.direction,
    required this.cue,
  });

  final String metricId;
  final String phase;

  /// Which side of the target range the player misses on: `low` or `high`.
  final String direction;

  /// Current wording; reworded when it isn't landing.
  String cue;

  final List<bool> _results = [];
  int _missesInARow = 0;
  int _unseenInARow = 0;
  int _hitsInARow = 0;
  double _lastSeverity = 1;
  int _timesExplained = 0;

  int get attempts => _results.length;
  int get hits => _results.where((r) => r).length;
}

class ShotCoach {
  ShotCoach({
    required this.bank,
    required this.knowledge,
    required math.Random rng,
    this.goalMetricId,
  }) : _rng = rng;

  final PhraseBank bank;
  final CoachingKnowledge knowledge;

  /// The player's chosen goal; wins over other faults of similar size.
  final String? goalMetricId;
  final math.Random _rng;

  /// Misses smaller than this are within what a phone camera can't tell
  /// apart from a good swing.
  static const double minSeverity = 0.3;

  /// A drop in severity worth calling "better".
  static const double _improvement = 0.25;
  static const int _missesBeforeRewording = 3;
  static const int _missesBeforeMovingOn = 8;
  static const int _hitsToFix = 3;
  static const double _minRacquetConfidence = 0.3;
  static const double _minStrokeConfidence = 0.3;
  static const double _minArmConfidence = 0.3;

  /// Measured, but too rough from one camera to correct someone on live.
  static const _notLive = {'hip_shoulder_sep', 'racquet_drop'};

  final Map<Stroke, ShotFocus> _focus = {};
  final Set<String> _parked = {};
  Stroke? _lastStroke;

  ShotFocus? get focus => _focus[_lastStroke];

  /// What to say about [event], or null to stay quiet.
  ///
  /// Called right after contact with [complete] false. If the answer depends
  /// on the follow-through this returns null, and the caller asks again with
  /// the finished swing.
  ShotCall? judge(ShotEvent event, Map<String, int> recurrence,
      {required bool complete}) {
    // Not sure it was a swing, or which one, or the arm was hidden: say
    // nothing rather than something wrong.
    if (event.classificationConf < _minStrokeConfidence ||
        event.racquetConfidence < _minRacquetConfidence ||
        event.armConfidence < _minArmConfidence) {
      return null;
    }
    _lastStroke = event.stroke;
    final deviations = [
      for (final d in event.score.deviations)
        if (d.severity >= minSeverity &&
            !_notLive.contains(d.id) &&
            (complete || d.phase != 'follow_through'))
          d,
    ];
    final focus = _focus[event.stroke];
    if (focus != null) {
      if (!complete && focus.phase == 'follow_through') return null;
      if (!_wasMeasured(event, focus)) {
        // Can't tell if they fixed it. Stay on topic for a couple of balls,
        // then find something this camera can see.
        if (!complete || ++focus._unseenInARow < 3) return null;
        _focus.remove(event.stroke);
        return _newFocus(event, deviations, recurrence, complete: complete);
      }
      focus._unseenInARow = 0;
      final call = _followUp(event, focus, deviations);
      if (call != null) return call;
    }
    return _newFocus(event, deviations, recurrence, complete: complete);
  }

  static bool _wasMeasured(ShotEvent event, ShotFocus focus) =>
      event.stroke == Stroke.footwork ||
      (event.measured[focus.phase]?.containsKey(focus.metricId) ?? false);

  /// Feedback on the current focus. Null when it is time to pick another.
  ShotCall? _followUp(
      ShotEvent event, ShotFocus focus, List<MetricDeviation> deviations) {
    final miss = deviations
        .where((d) => d.id == focus.metricId && d.phase == focus.phase)
        .firstOrNull;
    focus._results.add(miss == null);
    if (focus._results.length > 10) focus._results.removeAt(0);

    if (miss == null) {
      focus._missesInARow = 0;
      focus._lastSeverity = 0;
      if (++focus._hitsInARow < _hitsToFix) return _say('good');
      _focus.remove(event.stroke);
      return _say('fixed');
    }
    focus._hitsInARow = 0;
    focus._missesInARow++;
    final before = focus._lastSeverity;
    focus._lastSeverity = miss.severity;
    if (focus._missesInARow >= _missesBeforeMovingOn) {
      // Repeating it a ninth time won't help; come back another day.
      _parked.add('${event.stroke.id}:${focus.metricId}');
      _focus.remove(event.stroke);
      return null;
    }
    if (focus._missesInARow > 1 && before - miss.severity >= _improvement) {
      return _say('better');
    }
    if (focus._missesInARow % _missesBeforeRewording == 0) {
      focus.cue = _cueFor(miss);
    }
    return (text: focus.cue, kind: CoachUtteranceKind.cue);
  }

  ShotCall? _newFocus(ShotEvent event, List<MetricDeviation> deviations,
      Map<String, int> recurrence,
      {required bool complete}) {
    final picked = pickCue(
      [
        for (final d in deviations)
          if (!_parked.contains('${event.stroke.id}:${d.id}')) d,
      ],
      const {},
      recurrence,
      focusId: goalMetricId,
    );
    if (picked != null) {
      final focus = _focus[event.stroke] = ShotFocus(
        metricId: picked.id,
        phase: picked.phase,
        direction: picked.direction,
        cue: _cueFor(picked),
      );
      focus._results.add(false);
      focus._missesInARow = 1;
      focus._lastSeverity = picked.severity;
      return (text: focus.cue, kind: CoachUtteranceKind.cue);
    }
    return complete ? _say('good') : null;
  }

  /// One explanation for a break in play, or null when there is nothing new
  /// to add.
  String? explain() {
    final f = focus;
    if (f == null) return null;
    final fault = knowledge.faultFor(f.metricId, f.direction);
    if (fault == null || f._timesExplained >= 2) return null;
    final how = f._timesExplained++ == 0 ? fault.fix : fault.feel;
    if (f.attempts < 4) return how;
    return f.hits == 0
        ? 'Same thing on the last ${f.attempts}. $how'
        : '${f.hits} of your last ${f.attempts} were right. $how';
  }

  void reset() {
    _focus.clear();
    _parked.clear();
    _lastStroke = null;
  }

  String _cueFor(MetricDeviation d) =>
      bank.cueFor(d.id, d.direction, _rng, fallback: d.cue);

  ShotCall _say(String slot) =>
      (text: bank.pick(slot, _rng), kind: CoachUtteranceKind.praise);
}
