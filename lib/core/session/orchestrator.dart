/// Session state machine + the live coaching loop (SPEC §12).
///
/// idle → setup(detecting player) → calibrating? → live ⇄ paused →
/// ending(flush) → summary(compute + persist) → idle.
///
/// Per shot: a two-to-four-word cue right after contact, from the rule engine
/// (always available, no model in the loop). When the player pauses, one
/// longer explanation of the same point; the Coach Brain words it if it is
/// loaded, otherwise the bundled coaching notes do.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../brain/cue_validator.dart';
import '../brain/llm_runner.dart';
import '../brain/prompt_builder.dart';
import '../coach/coaching_knowledge.dart';
import '../coach/personality.dart';
import '../coach/shot_coach.dart';
import '../coach/tts_coach.dart';
import '../engine/engine_types.dart';
import '../engine/reference_library.dart';
import '../pose/pose_source.dart';
import '../pose/racquet_detector.dart';
import '../storage/session_repository.dart';
import 'calibration.dart';
import 'session_insights.dart';
import 'shot_processor.dart';
import 'summary_generator.dart';

enum SessionPhase { idle, setup, calibrating, live, paused, ending, summary }

class SessionConfig {
  const SessionConfig({
    required this.type,
    required this.coachId,
    this.skillTier,
    this.leftHanded = false,
    this.strokeSequence = const [],
    this.goalMetricId,
  });

  /// Primary stroke id or 'full'. For single-stroke sessions this is the
  /// only stroke; for multi-stroke sessions it matches [strokeSequence.first].
  final String type;
  final String coachId;

  /// Null on the very first session — triggers the 10-shot calibration.
  final String? skillTier;
  final bool leftHanded;

  /// Ordered list of stroke ids for multi-stroke sequencing (max 3). When
  /// empty, [type] is used as a single-element sequence.
  final List<String> strokeSequence;

  /// When set, the orchestrator favours this metric when picking what to coach.
  final String? goalMetricId;

  /// The effective ordered stroke list; never empty.
  List<String> get effectiveSequence =>
      strokeSequence.isNotEmpty ? strokeSequence : [type];
}

class LiveStats {
  const LiveStats({
    required this.shots,
    required this.lastScore,
    required this.avgScore,
    this.cleanStreak = 0,
    this.isSessionBest = false,
    this.recentScores = const [],
    this.strokeCounts = const {},
    this.focusMetricId,
  });

  final int shots;
  final int lastScore;
  final int avgScore;

  /// Consecutive deviation-free shots ending at the latest one.
  final int cleanStreak;

  /// True when the latest shot set a new session-best score (after shot 5).
  final bool isSessionBest;

  /// Last up-to-12 shot scores, oldest first — drives the live sparkline.
  final List<int> recentScores;

  /// Stroke id → shots so far (multi-stroke sessions show a tally).
  final Map<String, int> strokeCounts;

  /// The metric the coach is currently focusing on, when any.
  final String? focusMetricId;

  static const zero = LiveStats(shots: 0, lastScore: 0, avgScore: 0);
}

class SessionResult {
  const SessionResult({required this.sessionId, required this.summary});

  final int sessionId;
  final SessionSummaryData summary;
}

class SessionOrchestrator {
  SessionOrchestrator({
    required this.poseSource,
    required this.coach,
    required this.bank,
    required this.references,
    required this.repository,
    required this.catalog,
    required this.knowledge,
    required this.config,
    this.brain,
    this.prompts,
    this.validator,
    DateTime Function()? clock,
    math.Random? rng,
  })  : _clock = clock ?? DateTime.now,
        _rng = rng ?? math.Random() {
    _tier = config.skillTier ?? 'intermediate';
    _calibrating = config.skillTier == null;
    processor = ShotStreamProcessor(
      referenceFor: (stroke) => references.referenceFor(stroke, _tier),
      leftHanded: config.leftHanded,
      footworkMode: config.effectiveSequence.first == Stroke.footwork.id,
      allowedStrokes: _strokesFor(config.effectiveSequence.first),
      racquetDetector:
          poseSource is RacquetDetector ? poseSource as RacquetDetector : null,
    );
    _shotCoach = ShotCoach(
      bank: bank,
      knowledge: knowledge,
      goalMetricId: config.goalMetricId,
      rng: _rng,
    );
  }

  /// 'full' means anything goes; otherwise the player told us.
  static Set<Stroke> _strokesFor(String type) => {
        for (final s in Stroke.values)
          if (s.id == type) s,
      };

  final PoseSource poseSource;
  final TtsCoach coach;
  final PhraseBank bank;
  final ReferenceLibrary references;
  final SessionRepository repository;
  final DrillCatalog catalog;
  final CoachingKnowledge knowledge;
  final SessionConfig config;

  /// Lite mode when null — the rule engine carries every cue.
  final LlmRunner? brain;
  final PromptBuilder? prompts;
  final CueValidator? validator;

  late final ShotStreamProcessor processor;
  late final ShotCoach _shotCoach;
  final DateTime Function() _clock;
  final math.Random _rng;

  final _phase = StreamController<SessionPhase>.broadcast();
  final _stats = StreamController<LiveStats>.broadcast();

  Stream<SessionPhase> get phase => _phase.stream;
  Stream<LiveStats> get stats => _stats.stream;

  SessionPhase _current = SessionPhase.idle;
  SessionPhase get currentPhase => _current;
  LiveStats _liveStats = LiveStats.zero;
  LiveStats get currentStats => _liveStats;

  late String _tier;
  late bool _calibrating;
  String get skillTier => _tier;
  bool get isCalibrating => _calibrating;

  final List<SummaryShot> _shots = [];
  final List<double> _recentScores = [];
  final List<String> _recentCueTexts = [];
  final List<int> _sparkline = [];
  final Map<String, int> _strokeCounts = {};
  int _cleanStreak = 0;
  double _bestScore = -1;
  DateTime? _startedAt;
  DateTime? _lostSince;
  bool _userPaused = false;

  /// Contact time of a swing whose verdict is waiting for its follow-through.
  int? _undecidedTs;
  int _lastContactTs = -1 << 30;
  ShotEvent? _lastShot;
  DateTime? _lastHitAt;
  int _shotsSinceTalk = 0;
  int _shotsAtCheckin = 0;
  ({int shots, Future<String?> text})? _brainNote;

  /// Break in play that invites a longer explanation, and how many shots it
  /// takes before there is something to explain.
  static const Duration _pauseToTalk = Duration(seconds: 6);
  static const Duration _pauseToThink = Duration(seconds: 2);
  static const int _shotsBeforeTalk = 3;

  int _currentStrokeIndex = 0;
  int _shotsInCurrentPhase = 0;
  static const int _strokeBudget = 20;

  final List<StreamSubscription<Object?>> _subs = [];

  void _setPhase(SessionPhase p) {
    if (p == _current) return;
    _current = p;
    if (!_phase.isClosed) _phase.add(p);
  }

  /// Camera-setup screen entered; pose source starts and we wait for lock.
  Future<void> beginSetup() async {
    _setPhase(SessionPhase.setup);
    _subs.add(processor.visibility.listen(_onVisibility));
    _subs.add(processor.swinging.listen((active) {
      if (active) coach.onSwingStart();
    }));
    _subs.add(processor.contacts.listen(_onContact));
    _subs.add(processor.shots.listen(_onShot));
    _subs.add(processor.footworkWindows.listen(_onFootworkWindow));
    _subs.add(poseSource.frames.listen(processor.feed));
    // Load the model during setup so the first shot isn't cold (SPEC §9.1).
    final b = brain;
    if (b != null) {
      unawaited(() async {
        try {
          if (await b.isAvailable()) await b.warmUp();
        } catch (_) {
          // Brain stays cold; Lite cues carry the session.
        }
      }());
    }
    await poseSource.start();
  }

  /// User tapped BEGIN on the setup screen.
  void beginLive() {
    _startedAt = _clock();
    _setPhase(_calibrating ? SessionPhase.calibrating : SessionPhase.live);
    coach.submit(bank.pick('system:session_start', _rng),
        CoachUtteranceKind.system);
  }

  void pause() {
    _userPaused = true;
    _setPhase(SessionPhase.paused);
    coach.submit(bank.pick('system:paused', _rng), CoachUtteranceKind.system);
  }

  void resume() {
    _userPaused = false;
    _setPhase(_calibrating ? SessionPhase.calibrating : SessionPhase.live);
  }

  void _onVisibility(PlayerVisibility v) {
    switch (v) {
      case PlayerVisibility.locked:
        if (_current == SessionPhase.setup) {
          coach.submit(
              bank.pick('system:see_you', _rng), CoachUtteranceKind.system);
        } else if (_current == SessionPhase.paused && !_userPaused) {
          resume();
        }
        _lostSince = null;
      case PlayerVisibility.lost:
        if (_current == SessionPhase.live ||
            _current == SessionPhase.calibrating) {
          coach.submit(
              bank.pick('system:lost_you', _rng), CoachUtteranceKind.system);
          _lostSince = _clock();
        }
      case PlayerVisibility.searching:
        break;
    }
  }

  /// Once a second from the UI: auto-pause when the player has been out of
  /// frame >10s (SPEC §12), and talk when play has stopped.
  void tick() {
    unawaited(_talkInPause());
    final lost = _lostSince;
    if (lost != null &&
        !_userPaused &&
        (_current == SessionPhase.live ||
            _current == SessionPhase.calibrating) &&
        _clock().difference(lost).inSeconds > 10) {
      _setPhase(SessionPhase.paused);
    }
  }

  bool get _isLive =>
      _current == SessionPhase.live || _current == SessionPhase.calibrating;

  /// The live call: spoken while the player still feels the swing.
  void _onContact(ShotEvent event) {
    if (!_isLive) return;
    _lastContactTs = event.peakTimestampMs;
    _undecidedTs = null;
    if (!_speak(event, complete: false)) _undecidedTs = event.peakTimestampMs;
  }

  bool _speak(ShotEvent event, {required bool complete}) {
    _lastHitAt = _clock();
    _brainNote = null;
    final call = _shotCoach.judge(event, processor.recurrenceCounts(),
        complete: complete);
    if (call == null) return false;
    coach.submit(call.text, call.kind);
    _rememberCue(call.text);
    return true;
  }

  void _onShot(ShotEvent event) {
    if (!_isLive) return;
    // Same swing as the last contact, unless that one was never reported.
    final alreadyCalled =
        (event.peakTimestampMs - _lastContactTs).abs() < processor.minGapMs &&
            _undecidedTs == null;
    _undecidedTs = null;
    if (!alreadyCalled) _speak(event, complete: true);
    _lastShot = event;
    _shotsSinceTalk++;
    _recordShot(event.stroke, event.score);

    if (_calibrating && _shots.length >= 10) {
      _tier = skillTierForScores([for (final s in _shots) s.score.score]);
      _calibrating = false;
      unawaited(repository.setSetting('skill_tier', _tier));
      _setPhase(SessionPhase.live);
    }

    if (config.effectiveSequence.length > 1) {
      _shotsInCurrentPhase++;
      if (_shotsInCurrentPhase >= _strokeBudget) {
        _transitionToNextStroke();
      }
    }
  }

  /// Appends the shot, updates streak/best/sparkline state, and publishes
  /// new [LiveStats].
  void _recordShot(Stroke stroke, ShotScore score) {
    final startedAt = _startedAt ?? _clock();
    final isBest = _shots.length >= 5 && score.score > _bestScore;
    if (score.score > _bestScore) _bestScore = score.score;
    _cleanStreak = score.deviations.isEmpty ? _cleanStreak + 1 : 0;

    _shots.add((
      stroke: stroke,
      score: score,
      tOffsetMs: _clock().difference(startedAt).inMilliseconds,
    ));
    processor.recordShotDeviations(score.deviations);
    _recentScores.add(score.score);
    if (_recentScores.length > 10) _recentScores.removeAt(0);
    _sparkline.add(score.score.round());
    if (_sparkline.length > 12) _sparkline.removeAt(0);
    _strokeCounts[stroke.id] = (_strokeCounts[stroke.id] ?? 0) + 1;

    final scores = [for (final s in _shots) s.score.score];
    _liveStats = LiveStats(
      shots: _shots.length,
      lastScore: score.score.round(),
      avgScore: (scores.reduce((a, b) => a + b) / scores.length).round(),
      cleanStreak: _cleanStreak,
      isSessionBest: isBest,
      recentScores: List.unmodifiable(_sparkline),
      strokeCounts: Map.unmodifiable(Map.of(_strokeCounts)),
      focusMetricId: _shotCoach.focus?.metricId,
    );
    if (!_stats.isClosed) _stats.add(_liveStats);
  }

  void _transitionToNextStroke() {
    final seq = config.effectiveSequence;
    if (_currentStrokeIndex >= seq.length - 1) return;
    _currentStrokeIndex++;
    _shotsInCurrentPhase = 0;
    _shotCoach.reset();
    _recentCueTexts.clear();
    final nextStroke = seq[_currentStrokeIndex];
    processor.allowedStrokes = _strokesFor(nextStroke);
    final raw = bank.pick('system:stroke_transition', _rng);
    coach.submit(
      raw.replaceAll('{stroke}', nextStroke),
      CoachUtteranceKind.system,
    );
  }

  void _onFootworkWindow(FootworkEvent event) {
    if (!_isLive) return;
    _recordShot(Stroke.footwork, event.score);
    _speak(
      ShotEvent(
        stroke: Stroke.footwork,
        score: event.score,
        view: processor.majorityView,
        peakTimestampMs: 0,
        measured: const {},
        wristTrail: const [],
      ),
      complete: true,
    );
  }

  /// When play stops, says why the last cue matters and how to fix it.
  Future<void> _talkInPause() async {
    final since = _lastHitAt;
    if (since == null || !_isLive || _shotsSinceTalk < _shotsBeforeTalk) return;
    final idle = _clock().difference(since);
    if (idle < _pauseToThink) return;
    // Start early so the wording is ready when the pause is long enough.
    if (_brainNote?.shots != _shots.length) {
      _brainNote = (shots: _shots.length, text: _askBrain());
    }
    if (idle < _pauseToTalk || !coach.isIdle) return;
    _shotsSinceTalk = 0;
    final shotsThen = _shots.length;
    final fromBrain = await _brainNote?.text;
    // The player may have started again while the model was answering.
    if (_shots.length != shotsThen || !_isLive || _lastHitAt != since) return;
    final text = _shotCoach.explain() ?? _checkin();
    if (text == null) return;
    coach.submit(fromBrain ?? text, CoachUtteranceKind.explanation);
  }

  /// Running average, at most once per ten shots.
  String? _checkin() {
    if (_shots.length - _shotsAtCheckin < 10) return null;
    _shotsAtCheckin = _shots.length;
    final trend = _scoreTrend();
    final slot = trend > 2
        ? 'checkin:up'
        : trend < -2
            ? 'checkin:down'
            : 'checkin:steady';
    return bank.pick(slot, _rng).replaceAll('{avg}', '${_liveStats.avgScore}');
  }

  /// The Coach Brain's wording for the current focus, or null to use the
  /// bundled notes (no model, too slow, or an answer that isn't grounded in
  /// what was measured).
  Future<String?> _askBrain() async {
    final b = brain, shot = _lastShot, focus = _shotCoach.focus;
    if (b == null || prompts == null || validator == null) return null;
    if (shot == null || focus == null) return null;
    final about = [
      for (final d in shot.score.deviations)
        if (d.id == focus.metricId) d,
    ];
    if (about.isEmpty) return null;
    try {
      if (!await b.isAvailable()) return null;
      final reply = await b.generate(
        prompts!.shotCue(
          personalityName: bank.personality.name,
          personalityStyle: bank.personality.style,
          skillTier: _tier,
          handedness: config.leftHanded ? 'left' : 'right',
          sessionType: config.effectiveSequence[_currentStrokeIndex],
          stroke: shot.stroke.id,
          score: shot.score.score.round(),
          deviations: about,
          recurrence: processor.recurrenceCounts(),
          shotNumber: _shots.length,
          trend: _scoreTrend(),
          recentCues: List.of(_recentCueTexts),
          classificationConf: shot.classificationConf,
          viewConfidence: shot.viewConfidence,
          racquetConfidence: shot.racquetConfidence,
          sessionFocus: focus.metricId,
          goalMetric: config.goalMetricId,
        ),
        maxTokens: 60,
        deadline: const Duration(seconds: 5),
      );
      final verdict = validator!.validate(
        reply,
        deviatedMetricIds: {focus.metricId},
        recentCues: _recentCueTexts,
      );
      return verdict.accepted ? verdict.acceptedCue : null;
    } catch (_) {
      return null; // Brain errors never disturb the session.
    }
  }

  void _rememberCue(String text) {
    _recentCueTexts.add(text);
    if (_recentCueTexts.length > 3) _recentCueTexts.removeAt(0);
  }

  double _scoreTrend() {
    if (_recentScores.length < 4) return 0;
    final half = _recentScores.length ~/ 2;
    final early = _recentScores.take(half);
    final late_ = _recentScores.skip(half);
    return late_.reduce((a, b) => a + b) / late_.length -
        early.reduce((a, b) => a + b) / early.length;
  }

  /// Ends the session: flush, summarize, persist. Returns the stored id.
  /// [highlights] is the list of bookmarked moments from the live screen.
  Future<SessionResult> end({List<Map<String, dynamic>>? highlights}) async {
    _setPhase(SessionPhase.ending);
    coach.submit(
        bank.pick('system:session_end', _rng), CoachUtteranceKind.system);
    await poseSource.stop();

    final startedAt = _startedAt ?? _clock();
    final durationS = _clock().difference(startedAt).inSeconds;
    final summary = generateSessionSummary(
      shots: _shots,
      type: config.type,
      durationS: durationS,
      catalog: catalog,
    );
    final insights = computeSessionInsights(
      shots: _shots,
      goalMetricId: config.goalMetricId,
    );

    var headline = '';
    var encouragement = '';
    var brainGood = <String>[];
    var brainWorkOn = <String>[];
    final b = brain;
    if (b != null && prompts != null && _shots.isNotEmpty) {
      (headline, encouragement, brainGood, brainWorkOn) =
          await _brainSummary(summary, durationS);
    }

    final sessionId = await repository.insertSession(
      startedAt: startedAt,
      durationS: durationS,
      type: config.type,
      coachId: config.coachId,
      skillTier: _tier,
      overallScore: summary.overallScore,
      summaryGood:
          jsonEncode(brainGood.isNotEmpty ? brainGood : summary.strengths),
      summaryImprove: jsonEncode([
        for (var idx = 0; idx < summary.improvements.length; idx++)
          {
            'title': summary.improvements[idx].title,
            'detail': idx < brainWorkOn.length
                ? brainWorkOn[idx]
                : summary.improvements[idx].detail,
            'deviationId': summary.improvements[idx].deviationId,
          },
      ]),
      drills: jsonEncode(summary.drillIds),
      headline: headline,
      encouragement: encouragement,
      highlights: jsonEncode(highlights ?? []),
      strokeSequence: jsonEncode(config.strokeSequence),
      insights: jsonEncode(insights.toJson()),
      shots: [
        for (final s in _shots)
          (
            stroke: s.stroke.id,
            score: s.score.score,
            phaseScores: jsonEncode(s.score.phaseScores),
            topDeviationId: s.score.deviations.isEmpty
                ? null
                : s.score.deviations.first.id,
            deviations: jsonEncode([
              for (final d in s.score.deviations)
                {
                  'id': d.id,
                  'phase': d.phase,
                  'direction': d.direction,
                  'severity': (d.severity * 1000).round() / 1000,
                },
            ]),
            tOffsetMs: s.tOffsetMs,
          ),
      ],
    );
    _setPhase(SessionPhase.summary);
    return SessionResult(sessionId: sessionId, summary: summary);
  }

  Future<(String, String, List<String>, List<String>)> _brainSummary(
      SessionSummaryData summary, int durationS) async {
    try {
      if (!await brain!.isAvailable()) return ('', '', <String>[], <String>[]);
      final strokeAverages = <String, List<double>>{};
      for (final s in _shots) {
        strokeAverages.putIfAbsent(s.stroke.id, () => []).add(s.score.score);
      }
      final prompt = prompts!.sessionSummary(
        personalityName: bank.personality.name,
        personalityStyle: bank.personality.style,
        sessionType: config.type,
        durationMin: (durationS / 60).round(),
        shotsTotal: _shots.length,
        score: summary.overallScore.round(),
        scoreDelta: 0,
        strokeAverages: strokeAverages.map((k, v) =>
            MapEntry(k, v.reduce((a, b) => a + b) / v.length)),
        strengths: summary.strengths,
        recurringDeviations: [
          for (final i in summary.improvements)
            (
              id: i.deviationId,
              occurrences: int.tryParse(
                      RegExp(r'\d+').firstMatch(i.detail)?.group(0) ?? '') ??
                  0,
              phase: '',
            ),
        ],
        trendDescription: summary.scoreTrendDescription,
      );
      final reply = await brain!.generate(prompt,
          maxTokens: 700, deadline: const Duration(seconds: 20));
      final json = jsonDecode(
          reply.substring(reply.indexOf('{'), reply.lastIndexOf('}') + 1));
      if (json is! Map<String, dynamic>) return ('', '', <String>[], <String>[]);
      final brainGood =
          (json['what_worked'] as List?)?.cast<String>() ?? <String>[];
      final brainWorkOn =
          (json['work_on'] as List?)?.cast<String>() ?? <String>[];
      return (
        (json['headline'] as String?) ?? '',
        (json['encouragement'] as String?) ?? '',
        brainGood,
        brainWorkOn,
      );
    } catch (_) {
      return ('', '', <String>[], <String>[]); // Rule-based summary stands on its own.
    }
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await processor.dispose();
    await _phase.close();
    await _stats.close();
  }
}
