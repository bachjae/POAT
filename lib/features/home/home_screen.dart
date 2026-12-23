/// Home (DESIGN 2.1): what to work on next, last session, this week, and
/// the one button that matters.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/storage/database.dart';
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
    final streak = ref.watch(_streakProvider).value ?? 0;
    final averages = ref.watch(_weeklyProvider).value;
    final session = last.value;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: RcColors.court,
        body: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  ListView(
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      RcPhotoHero(
                        photo: strokePhoto(session?.type ?? ''),
                        minHeight: MediaQuery.sizeOf(context).height * .62,
                        child: last.hasValue
                            ? _WorkOnNext(session: session)
                            : const SizedBox.shrink(),
                      ),
                      if (session != null) _LastSession(session: session),
                      if (averages != null && averages.isNotEmpty)
                        _WeeklyStats(averages: averages),
                    ],
                  ),
                  SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'RallyCoach',
                              style: RcType.heading.copyWith(
                                color: RcColors.paper,
                              ),
                            ),
                          ),
                          if (streak > 0)
                            Text(
                              '$streak-day streak',
                              style: RcType.body.copyWith(
                                fontWeight: FontWeight.w700,
                                color: RcColors.paper,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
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

/// The one thing to fix, standing on the photo of the stroke it belongs to.
class _WorkOnNext extends StatelessWidget {
  const _WorkOnNext({required this.session});

  final Session? session;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final improve = s == null
        ? const <Map<String, dynamic>>[]
        : (jsonDecode(s.summaryImprove) as List).cast<Map<String, dynamic>>();
    final (String? label, String title, String detail) = s == null
        ? (
            null,
            'No sessions yet',
            'Prop your phone side-on, hit a few balls, and hear one short '
                'correction after each shot.',
          )
        : improve.isEmpty
        ? (null, 'Nothing to fix', 'Your last session was clean. Play on.')
        : (
            'Work on next',
            improve.first['title'] as String,
            sentence(improve.first['detail'] as String),
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 220, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (label != null)
            Text(
              label,
              style: RcType.body.copyWith(
                color: RcColors.ball,
                fontWeight: FontWeight.w700,
              ),
            ),
          const SizedBox(height: 6),
          Text(title, style: RcType.display.copyWith(color: RcColors.paper)),
          const SizedBox(height: 10),
          Text(detail, style: RcType.body.copyWith(color: RcColors.paper)),
        ],
      ),
    );
  }
}

class _LastSession extends StatelessWidget {
  const _LastSession({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final label = session.type == 'full'
        ? 'All strokes'
        : session.type[0].toUpperCase() + session.type.substring(1);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Material(
        color: RcColors.courtLight,
        borderRadius: RcDims.corners,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/summary/${session.id}'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 12, 18),
            child: Row(
              children: [
                Text(
                  '${session.overallScore.round()}',
                  style: RcType.statHero.copyWith(
                    fontSize: 72,
                    color: RcColors.paper,
                  ),
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Last: $label',
                        style: RcType.body.copyWith(
                          color: RcColors.paper,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${session.shotsTotal} '
                        '${session.type == 'footwork' ? 'checks' : 'shots'}'
                        ' in ${session.durationS ~/ 60} min',
                        style: RcType.body.copyWith(color: RcColors.haze),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right,
                  size: 30,
                  color: RcColors.paper,
                ),
              ],
            ),
          ),
        ),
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const RcSectionLabel('This week', onCourt: true),
          for (final e in entries)
            RcScoreBar(
              onCourt: true,
              label: e.key == 'full'
                  ? 'All strokes'
                  : e.key[0].toUpperCase() + e.key.substring(1),
              value: e.value / 100,
              flagged: entries.length > 1 && e.key == entries.last.key,
            ),
        ],
      ),
    );
  }
}
