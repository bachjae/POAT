/// What the live session looks like, free of camera and session plumbing so
/// it can be rendered in tests.
///
/// The phone stands several metres away. One thing has to be readable from
/// there: the last thing the coach said. Everything else is for walking up
/// to the phone between rallies.
library;

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../core/coach/tts_coach.dart';
import '../../core/session/orchestrator.dart';
import '../../core/session/summary_generator.dart';

class LiveView extends StatelessWidget {
  const LiveView({
    super.key,
    required this.title,
    required this.elapsed,
    required this.stats,
    required this.paused,
    required this.caption,
    required this.onPauseToggle,
    required this.onBookmark,
    required this.onEnd,
    this.camera,
    this.notice,
  });

  final String title;
  final Duration elapsed;
  final LiveStats stats;
  final bool paused;

  /// Last utterance, or null before the first one.
  final CaptionEvent? caption;
  final VoidCallback onPauseToggle;
  final VoidCallback onBookmark;
  final VoidCallback onEnd;

  /// Camera preview with its overlays.
  final Widget? camera;

  /// Something the player should know, e.g. the phone is hot.
  final String? notice;

  @override
  Widget build(BuildContext context) {
    final focus = stats.focusMetricId;
    return Scaffold(
      backgroundColor: RcColors.ink,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (camera != null)
            Opacity(opacity: paused ? 0.35 : 1, child: camera),
          Column(
            children: [
              _TopBar(
                title: title,
                focus: focus == null || paused ? null : metricLabel(focus),
                notice: notice,
                elapsed: elapsed,
                paused: paused,
                onPauseToggle: onPauseToggle,
                onBookmark: onBookmark,
                onEnd: onEnd,
              ),
              const Spacer(flex: 6),
              Expanded(
                flex: 5,
                child: _CallPanel(
                  caption: paused ? null : caption,
                  text: paused ? 'Paused' : caption?.text ?? '',
                  stats: stats,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.title,
    required this.focus,
    required this.notice,
    required this.elapsed,
    required this.paused,
    required this.onPauseToggle,
    required this.onBookmark,
    required this.onEnd,
  });

  final String title;
  final String? focus;
  final String? notice;
  final Duration elapsed;
  final bool paused;
  final VoidCallback onPauseToggle;
  final VoidCallback onBookmark;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final mm = '${elapsed.inMinutes}'.padLeft(2, '0');
    final ss = '${elapsed.inSeconds % 60}'.padLeft(2, '0');
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            RcColors.ink.withValues(alpha: .85),
            RcColors.ink.withValues(alpha: 0),
          ],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 8, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        children: [
                          Text(
                            title,
                            style: RcType.heading.copyWith(
                              color: RcColors.paper,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Text(
                            '$mm:$ss',
                            style: RcType.stat.copyWith(
                              color: RcColors.paper,
                              fontSize: 30,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  _BarButton(
                    icon: paused ? Icons.play_arrow : Icons.pause,
                    label: paused ? 'Resume' : 'Pause',
                    onPressed: onPauseToggle,
                  ),
                  _BarButton(
                    icon: Icons.bookmark_add_outlined,
                    label: 'Bookmark this moment',
                    onPressed: onBookmark,
                  ),
                  _BarButton(
                    icon: Icons.stop,
                    label: 'End session',
                    onPressed: onEnd,
                  ),
                ],
              ),
              if (notice != null || focus != null)
                Text(
                  notice ?? 'Working on: $focus',
                  style: RcType.body.copyWith(
                    color: RcColors.ball,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: Icon(icon, color: RcColors.paper, size: 28),
    tooltip: label,
    constraints: const BoxConstraints.tightFor(width: 56, height: 52),
    onPressed: onPressed,
  );
}

/// The call, as big as it fits, next to the last score. Praise turns the
/// whole panel ball yellow, so "that was right" reads as a colour before it
/// reads as a word.
class _CallPanel extends StatelessWidget {
  const _CallPanel({
    required this.caption,
    required this.text,
    required this.stats,
  });

  final CaptionEvent? caption;
  final String text;
  final LiveStats stats;

  @override
  Widget build(BuildContext context) {
    final praise = caption?.kind == CoachUtteranceKind.praise;
    final long = text.length > 28;
    final ink = praise ? RcColors.ink : RcColors.paper;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: praise ? RcColors.ball : RcColors.court.withValues(alpha: .93),
          borderRadius: RcDims.panelCorners,
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: long
                      ? FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.topLeft,
                          child: SizedBox(
                            width: MediaQuery.sizeOf(context).width - 48,
                            child: Text(
                              text,
                              style: RcType.body.copyWith(
                                color: ink,
                                fontSize: 24,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        )
                      : FittedBox(
                          fit: BoxFit.contain,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            _twoLines(text),
                            style: RcType.display.copyWith(
                              color: ink,
                              fontSize: 200,
                              height: .88,
                            ),
                          ),
                        ),
                ),
                if (stats.shots > 0) ...[
                  const SizedBox(height: 16),
                  _Score(stats: stats, ink: ink),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Breaks a longer call at the space nearest its middle: on an upright
  /// screen two short lines come out larger than one long one.
  static String _twoLines(String text) {
    if (text.length < 10) return text;
    var best = -1;
    for (var i = text.indexOf(' '); i >= 0; i = text.indexOf(' ', i + 1)) {
      final middle = text.length / 2;
      if (best < 0 || (i - middle).abs() < (best - middle).abs()) best = i;
    }
    return best < 0 ? text : text.replaceRange(best, best + 1, '\n');
  }
}

class _Score extends StatelessWidget {
  const _Score({required this.stats, required this.ink});

  final LiveStats stats;
  final Color ink;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          '${stats.lastScore}',
          style: RcType.statHero.copyWith(color: ink, fontSize: 72),
        ),
        const SizedBox(width: 14),
        Text(
          stats.isSessionBest
              ? 'Best today'
              : 'avg ${stats.avgScore}, ${stats.shots} '
                    '${stats.shots == 1 ? 'shot' : 'shots'}',
          style: RcType.body.copyWith(color: ink, fontSize: 20),
        ),
      ],
    ),
  );
}
