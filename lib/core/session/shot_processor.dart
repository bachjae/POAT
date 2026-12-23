/// Incremental, live version of the batch engine pipeline.
///
/// Consumes raw [PoseFrame]s one at a time, maintains a rolling normalized
/// window, and reports each swing twice:
///
///  * [contacts], about 0.1 s after the racquet meets the ball, with
///    everything up to and including contact. This is what gets coached live.
///  * [shots], once the follow-through has finished, with the full score.
///    This is what gets counted and stored.
///
/// Swing windows are specified in MILLISECONDS and converted to frame counts from the observed frame
/// cadence, so detection behaves identically at 10, 15, 24 or 30 fps (the
/// camera throttles fps thermally; frame-count windows silently doubled in
/// duration at low fps). Also tracks player visibility and the rolling
/// majority view bucket, and runs 10-second footwork windows for footwork
/// sessions.
library;

import 'dart:async';
import 'dart:math' as math;

import '../engine/cue_prioritizer.dart';
import '../engine/engine_types.dart';
import '../engine/footwork.dart';
import '../engine/normalizer.dart';
import '../engine/phase_segmenter.dart';
import '../engine/racquet.dart';
import '../engine/shot_detector.dart';
import '../engine/technique_scorer.dart';
import '../pose/racquet_detector.dart';

class ShotEvent {
  const ShotEvent({
    required this.stroke,
    required this.score,
    required this.view,
    required this.peakTimestampMs,
    required this.measured,
    required this.wristTrail,
    this.classificationConf = 1.0,
    this.viewConfidence = 1.0,
    this.racquetConfidence = 1.0,
    this.armConfidence = 1.0,
    this.racquet,
  });

  final Stroke stroke;
  final ShotScore score;
  final ViewBucket view;
  final int peakTimestampMs;
  final Map<String, Map<String, double>> measured;

  /// Normalized wrist positions across the swing window, for the live
  /// Rally Arc trail overlay ([x, y] in torso units).
  final List<List<double>> wristTrail;

  /// How confidently the stroke label was assigned (0–1). Values below 0.45
  /// caused a forehand/backhand to be downgraded to footwork cues.
  final double classificationConf;

  /// How reliable the camera angle is for biomechanics metrics (0–1).
  /// Derived from the mean shoulder-width ratio across the shot window.
  final double viewConfidence;

  /// How plausible it is that this was a racquet swing at all (0–1). A
  /// racquet seen by the camera settles it; otherwise it is judged from the
  /// arm's motion.
  final double racquetConfidence;

  /// How clearly the hitting arm was visible at contact (0–1).
  final double armConfidence;

  /// Racquet at contact as `[handle, throat, tip]` in torso units, when the
  /// camera could see it.
  final List<List<double>>? racquet;
}

class FootworkEvent {
  const FootworkEvent({required this.score, required this.window});

  final ShotScore score;
  final FootworkWindow window;
}

/// Player-visibility transitions (lost after [lostAfterFrames] consecutive
/// low-confidence frames; re-acquired on the next good frame).
enum PlayerVisibility { searching, locked, lost }

class ShotStreamProcessor {
  ShotStreamProcessor({
    required this.referenceFor,
    this.leftHanded = false,
    this.footworkMode = false,
    this.allowedStrokes = const {},
    this.bufferFrames = 200,
    this.lostAfterFrames = 15,
    this.shotWindowMs = 1500,
    this.postWindowMs = 1000,
    this.minGapMs = 1000,
    this.footworkWindowMs = 10000,
    this.racquetDetector,
    this.contactConfirmMs = 90,
  });

  /// Resolves the scoring reference for a detected stroke (skill tier is the
  /// caller's concern).
  final StrokeReference? Function(Stroke stroke) referenceFor;
  final bool leftHanded;
  final bool footworkMode;

  /// Strokes the player said they are practising; empty means any. Telling a
  /// forehand from a volley from one camera is a guess, so don't when the
  /// player already chose.
  Set<Stroke> allowedStrokes;

  /// Reads the racquet off the camera frames around contact; null when no
  /// camera is attached (replays, tests).
  final RacquetDetector? racquetDetector;

  /// Wait after the wrist-speed peak before it is accepted as contact.
  final int contactConfirmMs;
  final int bufferFrames;
  final int lostAfterFrames;

  /// Half-width of the swing window around the wrist-speed peak.
  final int shotWindowMs;

  /// Longest wait after contact for the follow-through to finish.
  final int postWindowMs;

  /// Minimum separation between two detected peaks.
  final int minGapMs;
  final int footworkWindowMs;

  /// EMA of the inter-frame interval; 33ms (30fps) until measured. Single
  /// outliers are clamped so a dropped frame doesn't stretch the windows.
  double _dtEmaMs = 33.0;

  int _msToFrames(int ms, int lo, int hi) =>
      (ms / _dtEmaMs).round().clamp(lo, hi);

  int get _shotWindowFrames => _msToFrames(shotWindowMs, 8, 120);
  int get _postWindowFrames => _msToFrames(postWindowMs, 5, 90);
  int get _minGapFrames => _msToFrames(minGapMs, 5, 90);

  final _contacts = StreamController<ShotEvent>.broadcast();
  final _shots = StreamController<ShotEvent>.broadcast();
  final _footwork = StreamController<FootworkEvent>.broadcast();
  final _visibility = StreamController<PlayerVisibility>.broadcast();
  final _swinging = StreamController<bool>.broadcast();

  /// Each swing just after contact, without its follow-through.
  Stream<ShotEvent> get contacts => _contacts.stream;

  /// Each swing once finished.
  Stream<ShotEvent> get shots => _shots.stream;
  Stream<FootworkEvent> get footworkWindows => _footwork.stream;
  Stream<PlayerVisibility> get visibility => _visibility.stream;

  /// True while the wrist is moving at swing speed; false once it has been
  /// calm again for a few frames. Cuts off long explanations when play
  /// resumes (SPEC §8).
  Stream<bool> get swinging => _swinging.stream;

  final List<TimedKeypoints> _buffer = [];

  /// Where the body sat in the image, per buffered frame.
  final List<({double hipX, double hipY, double torso})> _anchors = [];
  final List<double> _armConfs = [];
  final List<double> _shoulderWidthRatios = [];
  final Map<String, int> _viewCounts = {};
  final List<String> _viewWindow = [];

  int _lowConfStreak = 0;
  int _lastEmittedPeakTs = -1;
  int _lastContactPeakTs = -1 << 30;
  final Map<int, List<List<double>>> _racquetByPeak = {};
  int _footworkWindowStartTs = -1;
  int _footworkStartIndex = 0;
  PlayerVisibility _currentVisibility = PlayerVisibility.searching;

  /// Swing-mute hysteresis: enter at shot-detector speed, leave after the
  /// wrist stays calm for [_swingCalmFramesNeeded] consecutive frames.
  static const double _swingStartSpeed = 6.0;
  static const double _swingEndSpeed = 2.0;
  static const int _swingCalmFramesNeeded = 6;
  bool _swingActive = false;
  int _swingCalmFrames = 0;

  ViewBucket get majorityView {
    String? best;
    var bestCount = -1;
    _viewCounts.forEach((k, v) {
      if (v > bestCount) {
        bestCount = v;
        best = k;
      }
    });
    return best == null ? ViewBucket.sideRight : ViewBucket.fromId(best!);
  }

  PlayerVisibility get currentVisibility => _currentVisibility;

  void _setVisibility(PlayerVisibility v) {
    if (v == _currentVisibility) return;
    _currentVisibility = v;
    _visibility.add(v);
  }

  void feed(PoseFrame frame) {
    final n = normalizeFrame(frame.timestampMs, frame.keypoints);
    if (n == null) {
      _lowConfStreak++;
      if (_lowConfStreak >= lostAfterFrames &&
          _currentVisibility == PlayerVisibility.locked) {
        _setVisibility(PlayerVisibility.lost);
      }
      return;
    }
    _lowConfStreak = 0;
    _setVisibility(PlayerVisibility.locked);

    final kp = leftHanded ? mirrorNormalized(n.keypoints) : n.keypoints;
    if (_buffer.isNotEmpty) {
      final dt = (n.timestampMs - _buffer.last.timestampMs)
          .clamp(10, 200)
          .toDouble();
      _dtEmaMs += 0.1 * (dt - _dtEmaMs);
      _trackSwing(_buffer.last, n.timestampMs, kp);
    }
    _buffer.add(TimedKeypoints(timestampMs: n.timestampMs, keypoints: kp));
    final raw = frame.keypoints;
    _anchors.add((
      hipX: (raw[Kp.leftHip][0] + raw[Kp.rightHip][0]) / 2.0,
      hipY: (raw[Kp.leftHip][1] + raw[Kp.rightHip][1]) / 2.0,
      torso: n.torso,
    ));
    _armConfs.add(leftHanded
        ? math.min(raw[Kp.leftElbow][2], raw[Kp.leftWrist][2])
        : math.min(raw[Kp.rightElbow][2], raw[Kp.rightWrist][2]));
    _shoulderWidthRatios.add(n.shoulderWidthRatio);
    _viewWindow.add(n.view.id);
    _viewCounts[n.view.id] = (_viewCounts[n.view.id] ?? 0) + 1;
    if (_viewWindow.length > 90) {
      final old = _viewWindow.removeAt(0);
      final c = _viewCounts[old]! - 1;
      if (c == 0) {
        _viewCounts.remove(old);
      } else {
        _viewCounts[old] = c;
      }
    }
    if (_buffer.length > bufferFrames) {
      _buffer.removeAt(0);
      _anchors.removeAt(0);
      _armConfs.removeAt(0);
      _shoulderWidthRatios.removeAt(0);
      if (_footworkStartIndex > 0) _footworkStartIndex--;
    }

    if (footworkMode) {
      _maybeEmitFootworkWindow();
      return;
    }

    _detectContact();
    _detectFinished();
  }

  void _trackSwing(
      TimedKeypoints prev, int timestampMs, List<List<double>> kp) {
    final dtS = (timestampMs - prev.timestampMs) / 1000.0;
    if (dtS <= 0) return;
    final a = prev.keypoints[Kp.rightWrist];
    final b = kp[Kp.rightWrist];
    final dx = b[0] - a[0], dy = b[1] - a[1];
    final speed = math.sqrt(dx * dx + dy * dy) / dtS;
    if (!_swingActive) {
      if (speed >= _swingStartSpeed) {
        _swingActive = true;
        _swingCalmFrames = 0;
        if (!_swinging.isClosed) _swinging.add(true);
      }
      return;
    }
    if (speed < _swingEndSpeed) {
      _swingCalmFrames++;
      if (_swingCalmFrames >= _swingCalmFramesNeeded) {
        _swingActive = false;
        if (!_swinging.isClosed) _swinging.add(false);
      }
    } else {
      _swingCalmFrames = 0;
    }
  }

  /// Reports a swing as soon as its wrist-speed peak is confirmed.
  void _detectContact() {
    final confirm = _msToFrames(contactConfirmMs, 2, 4);
    final last = _buffer.length - 1;
    final candidates = detectShots(_buffer,
        baseThreshold: _baseThreshold,
        window: _shotWindowFrames,
        minGap: _minGapFrames,
        needsFollowThrough: false);
    if (candidates.isEmpty) return;
    final shot = candidates.last;
    if (shot.peak + confirm != last && shot.peak + confirm + 1 != last) return;
    final peakTs = _buffer[shot.peak].timestampMs;
    // A swing gets one live call, even if its follow-through is faster still.
    if (peakTs - _lastContactPeakTs < minGapMs) return;
    _lastContactPeakTs = peakTs;

    final event = _measure(shot, peakTs);
    final detector = racquetDetector;
    if (detector == null) {
      if (!_contacts.isClosed) _contacts.add(event.build(null));
      return;
    }
    final anchor = _anchors[shot.peak];
    unawaited(() async {
      RacquetObservation? seen;
      try {
        seen = await detector
            .racquetAt(peakTs)
            .timeout(const Duration(milliseconds: 200));
      } catch (_) {
        // Coach the body without the racquet rather than late.
      }
      final racquet = seen == null ? null : _toBodyUnits(seen, anchor);
      if (racquet != null) {
        _racquetByPeak[peakTs] = racquet;
        if (_racquetByPeak.length > 4) {
          _racquetByPeak.remove(_racquetByPeak.keys.first);
        }
      }
      if (!_contacts.isClosed) _contacts.add(event.build(racquet));
    }());
  }

  /// A volley's hand moves slower than a full swing's, so listen harder when
  /// volleys are all that's coming.
  double get _baseThreshold =>
      allowedStrokes.length == 1 && allowedStrokes.first == Stroke.volley
          ? 3.5
          : 6.0;

  bool _followThroughDone(ShotWindow shot) {
    final last = _buffer.length - 1;
    if (shot.peak + _postWindowFrames <= last) return true;
    if (_buffer[last].timestampMs - _buffer[shot.peak].timestampMs < 350) {
      return false;
    }
    final speeds = wristSpeeds(_buffer.sublist(shot.peak));
    return speeds.skip(1).any((v) => v < 0.2 * shot.peakSpeed);
  }

  void _detectFinished() {
    final shots = detectShots(_buffer,
        baseThreshold: _baseThreshold,
        window: _shotWindowFrames,
        minGap: _minGapFrames);
    for (final shot in shots) {
      final peakTs = _buffer[shot.peak].timestampMs;
      if (peakTs <= _lastEmittedPeakTs) continue;
      // Same swing re-peaking after it was already counted.
      if (_lastEmittedPeakTs >= 0 && peakTs - _lastEmittedPeakTs < minGapMs) {
        continue;
      }
      if (!_followThroughDone(shot)) continue;
      _lastEmittedPeakTs = peakTs;
      _shots.add(_measure(shot, peakTs).build(_racquetByPeak.remove(peakTs)));
    }
  }

  List<List<double>> _toBodyUnits(RacquetObservation seen,
      ({double hipX, double hipY, double torso}) anchor) {
    final flip = leftHanded ? -1.0 : 1.0;
    return [
      for (final p in [seen.handle, seen.throat, seen.tip])
        [
          flip * (p[0] - anchor.hipX) / anchor.torso,
          -(p[1] - anchor.hipY) / anchor.torso,
        ],
    ];
  }

  /// Measures everything that depends on the frame buffer now; the racquet
  /// reading can be added later, once the buffer has moved on.
  ({ShotEvent Function(List<List<double>>? racquet) build}) _measure(
      ShotWindow shot, int peakTs) {
    final (stroke, classificationConf) =
        classifyShot(_buffer, shot, allowed: allowedStrokes);
    final reference = referenceFor(stroke);
    final phases = segmentPhases(_buffer, shot, stroke);
    final body = measureMetrics(_buffer, phases);
    final view = majorityView;
    final viewConfidence = _computeViewConfidence(shot.start, shot.end);
    final plausibility = racquetConfidence(_buffer, shot);
    final armConfidence = _armConfs[shot.peak];
    final wristTrail = [
      for (var i = shot.start; i <= shot.end; i++)
        _buffer[i].keypoints[Kp.rightWrist],
    ];
    return (
      build: (racquet) {
        final measured = racquet == null ? body : withRacquet(body, racquet);
        return ShotEvent(
          stroke: stroke,
          score: reference == null
              ? const ShotScore(score: 0, phaseScores: {}, deviations: [])
              : scoreShot(measured, reference, view),
          view: view,
          peakTimestampMs: peakTs,
          measured: measured,
          classificationConf: classificationConf,
          viewConfidence: viewConfidence,
          racquetConfidence: racquet == null ? plausibility : 1.0,
          armConfidence: armConfidence,
          racquet: racquet,
          wristTrail: wristTrail,
        );
      }
    );
  }

  double _computeViewConfidence(int start, int end) {
    if (_shoulderWidthRatios.isEmpty) return 0.75;
    final s = start.clamp(0, _shoulderWidthRatios.length - 1);
    final e = end.clamp(0, _shoulderWidthRatios.length - 1);
    if (s > e) return 0.75;
    var sum = 0.0;
    for (var i = s; i <= e; i++) {
      sum += _shoulderWidthRatios[i];
    }
    final mean = sum / (e - s + 1);
    if (mean >= 0.75) return 0.9;
    if (mean <= 0.45) return 0.85;
    if (mean <= 0.60) return 0.6;
    // 0.60–0.75: interpolate between 0.6 and 0.9
    return 0.6 + (mean - 0.60) / (0.75 - 0.60) * 0.3;
  }

  void _maybeEmitFootworkWindow() {
    final nowTs = _buffer.last.timestampMs;
    if (_footworkWindowStartTs < 0) {
      _footworkWindowStartTs = nowTs;
      _footworkStartIndex = _buffer.length - 1;
      return;
    }
    if (nowTs - _footworkWindowStartTs < footworkWindowMs) return;
    final frames = _buffer.sublist(_footworkStartIndex);
    final rawX = [for (final a in _anchors.skip(_footworkStartIndex)) a.hipX];
    final torso = _anchors.last.torso;
    final window = analyzeFootworkWindow(frames, rawX, torso);
    final reference = referenceFor(Stroke.footwork);
    final score = reference == null
        ? const ShotScore(score: 0, phaseScores: {}, deviations: [])
        : scoreShot({'window': window.toMetricMap()}, reference,
            majorityView);
    _footwork.add(FootworkEvent(score: score, window: window));
    _footworkWindowStartTs = nowTs;
    _footworkStartIndex = _buffer.length - 1;
  }

  /// Recurrence of each deviated metric over the last [n] emitted shots —
  /// feeds [pickCue] and the Brain prompt context.
  final List<List<String>> _recentShotDeviations = [];

  void recordShotDeviations(List<MetricDeviation> deviations) {
    _recentShotDeviations.add([for (final d in deviations) d.id]);
    if (_recentShotDeviations.length > 10) _recentShotDeviations.removeAt(0);
  }

  Map<String, int> recurrenceCounts() {
    final counts = <String, int>{};
    for (final shot in _recentShotDeviations) {
      for (final id in shot.toSet()) {
        counts[id] = (counts[id] ?? 0) + 1;
      }
    }
    return counts;
  }

  Future<void> dispose() async {
    await _contacts.close();
    await _shots.close();
    await _footwork.close();
    await _visibility.close();
    await _swinging.close();
  }
}
