/// Session summary (DESIGN 2.5): hero score with arc underline, what
/// worked / work on / try next, chat entry, GO AGAIN.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/session/session_insights.dart';
import '../../core/session/summary_generator.dart';
import '../../core/storage/database.dart';
import '../../shared/widgets/rally_arc.dart';
import '../../shared/widgets/rc_widgets.dart';

final _sessionProvider = FutureProvider.family<Session?, int>((ref, id) async {
  final sessions = await ref
      .watch(repositoryProvider)
      .watchRecentSessions(limit: 500)
      .first;
  for (final s in sessions) {
    if (s.id == id) return s;
  }
  return null;
});

final _deltaProvider = FutureProvider.family<double?, int>((ref, id) async {
  final session = await ref.watch(_sessionProvider(id).future);
  if (session == null) return null;
  final sessions = await ref
      .watch(repositoryProvider)
      .watchRecentSessions(limit: 500)
      .first;
  for (final s in sessions) {
    if (s.type == session.type && s.startedAt.isBefore(session.startedAt)) {
      return session.overallScore - s.overallScore;
    }
  }
  return null;
});

class SummaryScreen extends ConsumerWidget {
  const SummaryScreen({super.key, required this.sessionId});

  final int sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(_sessionProvider(sessionId));
    final delta = ref.watch(_deltaProvider(sessionId)).value;
    final catalog = ref.watch(drillCatalogProvider).value;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Session'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => context.go('/home'),
        ),
      ),
      body: session.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Center(child: Text('Session not found')),
        data: (s) => s == null
            ? const Center(child: Text('Session not found'))
            : _Body(session: s, delta: delta, catalog: catalog),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.session, this.delta, this.catalog});

  final Session session;
  final double? delta;
  final DrillCatalog? catalog;

  @override
  Widget build(BuildContext context) {
    final good = (jsonDecode(session.summaryGood) as List).cast<String>();
    final improve = (jsonDecode(session.summaryImprove) as List)
        .cast<Map<String, dynamic>>();
    final drillIds = (jsonDecode(session.drills) as List).cast<String>();
    final highlights = (jsonDecode(session.highlights) as List)
        .cast<Map<String, dynamic>>();
    SessionInsights? insights;
    if (session.insights.isNotEmpty) {
      try {
        insights = SessionInsights.fromJson(
          jsonDecode(session.insights) as Map<String, dynamic>,
        );
      } catch (_) {
        // Pre-v4 session — the summary stands without the deep sections.
      }
    }
    final drills = catalog == null
        ? const <Drill>[]
        : [
            for (final d in catalog!.drills)
              if (drillIds.contains(d.id)) d,
          ];
    final typeLabel = session.type == 'full'
        ? 'All strokes'
        : session.type[0].toUpperCase() + session.type.substring(1);

    final units = session.type == 'footwork' ? 'checks' : 'shots';
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              RcDims.screenPadding,
              4,
              RcDims.screenPadding,
              24,
            ),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Column(
                    children: [
                      _CountUpScore(score: session.overallScore.round()),
                      const RallyArc(width: 96, height: 20),
                    ],
                  ),
                  const SizedBox(width: 24),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(typeLabel, style: RcType.heading),
                        const SizedBox(height: 2),
                        Text(
                          '${session.shotsTotal} $units in '
                          '${session.durationS ~/ 60} min',
                          style: RcType.bodyDim,
                        ),
                        if (delta != null)
                          Text(
                            switch (delta!.round()) {
                              0 => 'Same as last time',
                              final d => '${d > 0 ? '+' : ''}$d on last time',
                            },
                            style: RcType.body.copyWith(
                              fontWeight: FontWeight.w600,
                              color: delta!.round() < 0
                                  ? RcColors.clay
                                  : RcColors.ballText,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (session.headline.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(session.headline, style: RcType.body),
              ],
              const SizedBox(height: 20),
              if (improve.isNotEmpty)
                RcFocusCard(
                  label: 'Fix this first',
                  title: improve.first['title'] as String,
                  detail: sentence(improve.first['detail'] as String),
                  child: drills.isEmpty
                      ? null
                      : Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: _DrillLine(drill: drills.first, dark: true),
                        ),
                ),
              if (improve.length > 1) ...[
                const SizedBox(height: 28),
                const RcSectionLabel('Then'),
                for (final item in improve.skip(1))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item['title'] as String,
                          style: RcType.body.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          sentence(item['detail'] as String),
                          style: RcType.bodyDim,
                        ),
                      ],
                    ),
                  ),
              ],
              const SizedBox(height: 20),
              const RcSectionLabel('What worked'),
              if (good.isEmpty)
                const Text(
                  'Keep hitting. Strengths show up with more shots.',
                  style: RcType.bodyDim,
                )
              else
                for (final g in good)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.check,
                          size: 20,
                          color: RcColors.ballText,
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: Text(g, style: RcType.body)),
                      ],
                    ),
                  ),
              if (session.encouragement.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(session.encouragement, style: RcType.bodyDim),
              ],
              if (insights != null) _InsightsSection(insights: insights),
              if (drills.length > 1) ...[
                const SizedBox(height: 28),
                const RcSectionLabel('More drills'),
                for (final d in drills.skip(1))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _DrillLine(drill: d),
                  ),
              ],
              if (highlights.isNotEmpty) ...[
                const SizedBox(height: 28),
                const RcSectionLabel('Bookmarks'),
                for (final h in highlights)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      'Shot ${h['shotIndex']} at '
                      '${_formatOffset(h['tOffsetMs'] as int)}',
                      style: RcType.body,
                    ),
                  ),
              ],
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              RcDims.screenPadding,
              8,
              RcDims.screenPadding,
              16,
            ),
            child: Row(
              children: [
                Expanded(
                  child: RcOutlineButton(
                    label: 'Ask coach',
                    onPressed: () => context.push('/chat/${session.id}'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: RcPrimaryButton(
                    label: 'Go again',
                    onPressed: () => context.pushReplacement('/camera'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DrillLine extends StatelessWidget {
  const _DrillLine({required this.drill, this.dark = false});

  final Drill drill;
  final bool dark;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Drill: ${drill.title}, ${drill.minutes} min',
        style: RcType.body.copyWith(
          fontWeight: FontWeight.w600,
          color: dark ? RcColors.court : RcColors.line,
        ),
      ),
      const SizedBox(height: 2),
      Text(
        drill.description,
        style: RcType.body.copyWith(
          color: dark ? RcColors.net : RcColors.lineDim,
        ),
      ),
    ],
  );
}

String _formatOffset(int ms) {
  final s = ms ~/ 1000;
  final mm = (s ~/ 60).toString().padLeft(2, '0');
  final ss = (s % 60).toString().padLeft(2, '0');
  return '$mm:$ss';
}

/// The deep-analysis block: score timeline, session stats, stroke
/// breakdown, swing-phase bars, and the goal outcome. Every number is
/// measured (computed by [computeSessionInsights]) — this is the same data
/// the coach chat is grounded in, so "Ask your coach" can expand on any of
/// it.
class _InsightsSection extends StatelessWidget {
  const _InsightsSection({required this.insights});

  final SessionInsights insights;

  @override
  Widget build(BuildContext context) {
    final i = insights;
    final weakest = i.weakestPhase;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (i.timeline.length >= 2) ...[
          const SizedBox(height: 28),
          const RcSectionLabel('Start to finish'),
          _TimelineBars(timeline: i.timeline),
        ],
        const SizedBox(height: 16),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _StatChip(
                label: 'Consistency',
                value: '${i.consistency.round()}',
              ),
              const SizedBox(width: 8),
              _StatChip(label: 'Clean streak', value: '${i.bestCleanStreak}'),
              if (i.bestShotIndex >= 0) ...[
                const SizedBox(width: 8),
                _StatChip(
                  label: 'Best, at ${_formatOffset(i.bestShotOffsetMs)}',
                  value: '${i.bestShotScore.round()}',
                ),
              ],
            ],
          ),
        ),
        if (i.strokes.length > 1) ...[
          const SizedBox(height: 28),
          const RcSectionLabel('By stroke'),
          for (final e in i.strokes.entries)
            RcScoreBar(
              label:
                  '${e.key[0].toUpperCase()}${e.key.substring(1)} '
                  '×${e.value.count}',
              value: e.value.avgScore / 100,
            ),
        ],
        if (i.phaseAverages.isNotEmpty) ...[
          const SizedBox(height: 28),
          const RcSectionLabel('Parts of the swing'),
          for (final e in i.phaseAverages.entries)
            RcScoreBar(
              label: phaseLabels[e.key] ?? e.key,
              value: e.value / 100,
              flagged: e.key == weakest && i.phaseAverages.length > 1,
            ),
        ],
        if (i.focus != null) ...[
          const SizedBox(height: 28),
          RcSectionLabel('Goal: ${metricLabel(i.focus!.metricId)}'),
          Text(
            'Missed ${(i.focus!.firstHalfRate * 100).round()}% early, '
            '${(i.focus!.secondHalfRate * 100).round()}% late. '
            '${i.focus!.improved ? 'It is working.' : 'Keep it as the goal.'}',
            style: RcType.body,
          ),
        ],
      ],
    );
  }
}

/// Vertical mini-bars of the per-segment average scores (0–100).
class _TimelineBars extends StatelessWidget {
  const _TimelineBars({required this.timeline});

  final List<double> timeline;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 104,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var s = 0; s < timeline.length; s++) ...[
            if (s > 0) const SizedBox(width: 4),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    '${timeline[s].round()}',
                    style: RcType.stat.copyWith(
                      fontSize: 13,
                      color: RcColors.lineDim,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Flexible(
                    child: FractionallySizedBox(
                      heightFactor: timeline[s].clamp(0, 100) / 100,
                      widthFactor: 1,
                      alignment: Alignment.bottomCenter,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          color: RcColors.ballText,
                          borderRadius: BorderRadius.all(Radius.circular(8)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: const BoxDecoration(
        color: RcColors.courtRaised,
        borderRadius: RcDims.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: RcType.stat.copyWith(fontSize: 24)),
          const SizedBox(height: 2),
          Text(label, style: RcType.caption),
        ],
      ),
    ),
  );
}

/// Score counts up over 400ms (DESIGN motion rules); instant when the
/// platform asks for reduced motion.
class _CountUpScore extends StatelessWidget {
  const _CountUpScore({required this.score});

  final int score;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) {
      return Text('$score', style: RcType.statHero);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: score.toDouble()),
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutExpo,
      builder: (context, v, _) => Text('${v.round()}', style: RcType.statHero),
    );
  }
}
