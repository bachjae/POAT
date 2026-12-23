/// Live session (DESIGN 2.4, landscape): feeds the running session into
/// [LiveView].
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../app/providers.dart';
import '../../core/coach/tts_coach.dart';
import '../../core/engine/engine_types.dart';
import '../../core/session/orchestrator.dart';
import 'court_camera.dart';
import 'live_view.dart';

class LiveScreen extends ConsumerStatefulWidget {
  const LiveScreen({super.key});

  @override
  ConsumerState<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends ConsumerState<LiveScreen> {
  CaptionEvent? _caption;
  LiveStats _stats = LiveStats.zero;
  SessionPhase _phase = SessionPhase.live;
  PoseFrame? _lastFrame;
  bool _swinging = false;
  bool _ending = false;

  /// Racquet-hand path of the current or last swing, in source pixels.
  List<Offset> _trail = const [];
  late final DateTime _startedAt;
  Timer? _ticker;
  final List<StreamSubscription<Object?>> _subs = [];
  final List<Map<String, dynamic>> _highlights = [];

  @override
  void initState() {
    super.initState();
    _startedAt = DateTime.now();
    final session = ref.read(activeSessionProvider);
    if (session != null) {
      _subs.add(
        session.coach.captions.listen((c) => setState(() => _caption = c)),
      );
      _subs.add(
        session.orchestrator.stats.listen((s) => setState(() => _stats = s)),
      );
      _subs.add(
        session.orchestrator.phase.listen((p) => setState(() => _phase = p)),
      );
      _subs.add(
        session.orchestrator.processor.swinging.listen((s) {
          _swinging = s;
          if (s) _trail = const [];
        }),
      );
      _subs.add(session.poseSource.frames.listen(_onFrame));
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      ref.read(activeSessionProvider)?.orchestrator.tick();
      setState(() {});
    });
  }

  void _onFrame(PoseFrame frame) {
    final leftHanded =
        ref.read(activeSessionProvider)?.orchestrator.config.leftHanded ??
        false;
    final hand = frame.keypoints[leftHanded ? Kp.leftWrist : Kp.rightWrist];
    setState(() {
      _lastFrame = frame;
      if (_swinging && hand[2] >= kMinKeypointConf) {
        _trail = [
          ..._trail.skip(_trail.length > 40 ? 1 : 0),
          Offset(hand[0], hand[1]),
        ];
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  Future<void> _end() async {
    if (_ending) return;
    _ending = true;
    final session = ref.read(activeSessionProvider);
    if (session == null) {
      if (mounted) context.go('/home');
      return;
    }
    final result = await session.orchestrator.end(highlights: _highlights);
    await ref.read(activeSessionProvider.notifier).stop();
    await WakelockPlus.disable();
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    if (mounted) context.pushReplacement('/summary/${result.sessionId}');
  }

  void _bookmark() {
    _highlights.add({
      'tOffsetMs': DateTime.now().difference(_startedAt).inMilliseconds,
      'shotIndex': _stats.shots,
    });
    HapticFeedback.lightImpact();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(activeSessionProvider);
    final orchestrator = session?.orchestrator;
    final source = session?.cameraSource;
    final paused = _phase == SessionPhase.paused;
    final type = orchestrator?.config.type ?? 'session';
    return LiveView(
      title: type == 'full' ? 'All strokes' : type,
      elapsed: DateTime.now().difference(_startedAt),
      stats: _stats,
      paused: paused,
      caption: _caption,
      notice: source?.thermalFallbackActive ?? false
          ? 'Phone is hot, tracking simplified'
          : null,
      camera: source == null
          ? null
          : CourtCamera(
              source: source,
              frame: paused ? null : _lastFrame,
              trail: paused ? const [] : _trail,
            ),
      onPauseToggle: () =>
          paused ? orchestrator?.resume() : orchestrator?.pause(),
      onBookmark: _bookmark,
      onEnd: _end,
    );
  }
}
