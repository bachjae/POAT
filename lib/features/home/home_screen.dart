/// Home (DESIGN 2.1): what to work on next, last session, this week, and
/// the one button that matters.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/storage/database.dart';
import '../../shared/widgets/rally_arc.dart';
import '../../shared/widgets/rc_widgets.dart';

final _lastSessionProvider = FutureProvider<Session?>(
  (ref) => ref.watch(repositoryProvider).lastSession(),
);
final _streakProvider = FutureProvider<int>(
  (ref) => ref.watch(repositoryProvider).streakDays(DateTime.now()),
);
final _weeklyProvider = FutureProvider<Map<String, double>>(
  (ref) => ref.watch(repositoryProvider).weeklyAverages(DateTime.now()),
);

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final last = ref.watch(_lastSessionProvider);
    final streak = ref.watch(_streakProvider);
    final weekly = ref.watch(_weeklyProvider);
    final session = last.value;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  RcDims.screenPadding,
                  12,
                  RcDims.screenPadding,
                  20,
                ),
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text('RallyCoach', style: RcType.title),
                      ),
                      streak.when(
                        loading: () => const SizedBox.shrink(),
                        error: (_, _) => const SizedBox.shrink(),
                        data: (days) => days == 0
                            ? const SizedBox.shrink()
                            : Text(
                                '$days-day streak',
                                style: RcType.body.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: RcColors.ballText,
                                ),
                              ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  if (last.hasValue)
                    session == null
                        ? const _EmptyCourt()
                        : _LastSession(session: session),
                  const SizedBox(height: 28),
                  const RcSectionLabel('This week'),
                  weekly.when(
                    loading: () => const SizedBox.shrink(),
                    error: (_, _) => const SizedBox.shrink(),
                    data: (averages) => averages.isEmpty
                        ? const Text(
                            'No sessions yet this week.',
                            style: RcType.bodyDim,
                          )
                        : _WeeklyStats(averages: averages),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                RcDims.screenPadding,
                8,
                RcDims.screenPadding,
                16,
              ),
              child: RcPrimaryButton(
                label: 'Start session',
                onPressed: () => context.push('/setup'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The last session in two parts: what to work on next, and how it went.
class _LastSession extends StatelessWidget {
  const _LastSession({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final label = session.type == 'full'
        ? 'All strokes'
        : session.type[0].toUpperCase() + session.type.substring(1);
    final improve = (jsonDecode(session.summaryImprove) as List)
        .cast<Map<String, dynamic>>();
    return InkWell(
      borderRadius: RcDims.corners,
      onTap: () => context.push('/summary/${session.id}'),
      child: Column(
        children: [
          if (improve.isNotEmpty)
            RcFocusCard(
              label: 'Work on next',
              title: improve.first['title'] as String,
              detail: sentence(improve.first['detail'] as String),
            ),
          if (improve.isNotEmpty) const SizedBox(height: 10),
          Container(
            decoration: const BoxDecoration(
              color: RcColors.courtRaised,
              borderRadius: RcDims.corners,
            ),
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                Text('${session.overallScore.round()}', style: RcType.statHero),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Last: $label',
                        style: RcType.body.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${session.shotsTotal} '
                        '${session.type == 'footwork' ? 'checks' : 'shots'}'
                        ' in ${session.durationS ~/ 60} min',
                        style: RcType.bodyDim,
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: RcColors.lineDim),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WeeklyStats extends StatelessWidget {
  const _WeeklyStats({required this.averages});

  final Map<String, double> averages;

  @override
  Widget build(BuildContext context) {
    final entries = averages.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Column(
      children: [
        for (final e in entries)
          RcScoreBar(
            label: e.key == 'full'
                ? 'All strokes'
                : e.key[0].toUpperCase() + e.key.substring(1),
            value: e.value / 100,
            flagged: entries.length > 1 && e.key == entries.last.key,
          ),
      ],
    );
  }
}

class _EmptyCourt extends StatelessWidget {
  const _EmptyCourt();

  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      color: RcColors.courtRaised,
      borderRadius: RcDims.corners,
    ),
    padding: const EdgeInsets.all(20),
    child: const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RallyArc(width: 110, height: 32),
        SizedBox(height: 16),
        Text('No sessions yet', style: RcType.heading),
        SizedBox(height: 6),
        Text(
          'Prop your phone side-on, hit a few balls, and hear one short '
          'correction after each shot.',
          style: RcType.bodyDim,
        ),
      ],
    ),
  );
}
