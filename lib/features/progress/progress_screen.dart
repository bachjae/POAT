/// Progress: how a stroke is trending, its usual faults, and past sessions.
library;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/session/summary_generator.dart';
import '../../core/storage/database.dart';
import '../../shared/widgets/rc_widgets.dart';

const _strokes = [
  ('forehand', 'Forehand'),
  ('backhand', 'Backhand'),
  ('serve', 'Serve'),
  ('volley', 'Volley'),
  ('footwork', 'Footwork'),
];

class _StrokeFilter extends Notifier<String> {
  @override
  String build() => 'forehand';

  void set(String id) => state = id;
}

final _strokeFilterProvider = NotifierProvider<_StrokeFilter, String>(
  _StrokeFilter.new,
);

final _trendProvider =
    FutureProvider.family<
      List<({DateTime weekStart, double avgScore})>,
      String
    >((ref, stroke) => ref.watch(repositoryProvider).trendFor(stroke));

final _metricTrendProvider =
    FutureProvider.family<
      List<({String deviationId, double frequency})>,
      String
    >((ref, stroke) => ref.watch(repositoryProvider).metricTrendFor(stroke));

final _activeGoalsProvider = FutureProvider<List<Goal>>(
  (ref) => ref.watch(repositoryProvider).getActiveGoals(),
);

final _sessionsProvider = StreamProvider<List<Session>>(
  (ref) => ref.watch(repositoryProvider).watchRecentSessions(limit: 50),
);

class ProgressScreen extends ConsumerWidget {
  const ProgressScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stroke = ref.watch(_strokeFilterProvider);
    final trend = ref.watch(_trendProvider(stroke));
    final metricTrend = ref.watch(_metricTrendProvider(stroke));
    final sessions = ref.watch(_sessionsProvider);
    final activeGoals = ref.watch(_activeGoalsProvider);

    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            ColoredBox(
              color: RcColors.court,
              child: SafeArea(
                bottom: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: _side.copyWith(top: 12, bottom: 16),
                      child: Text(
                        'Progress',
                        style: RcType.title.copyWith(color: RcColors.paper),
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: _side,
                      child: Row(
                        children: [
                          for (final (i, (id, label)) in _strokes.indexed) ...[
                            if (i > 0) const SizedBox(width: 8),
                            RcChip(
                              label: label,
                              selected: stroke == id,
                              onTap: () => ref
                                  .read(_strokeFilterProvider.notifier)
                                  .set(id),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 28, 20, 20),
                      child: SizedBox(
                        height: 230,
                        child: trend.when(
                          loading: () => const SizedBox.shrink(),
                          error: (_, _) => const SizedBox.shrink(),
                          data: (points) => points.isEmpty
                              ? Center(
                                  child: Text(
                                    'No $stroke sessions yet.',
                                    style: RcType.body.copyWith(
                                      color: RcColors.haze,
                                    ),
                                  ),
                                )
                              : _TrendChart(points: points),
                        ),
                      ),
                    ),
                    Container(
                      height: 28,
                      decoration: const BoxDecoration(
                        color: RcColors.paper,
                        borderRadius: RcDims.panelCorners,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (metricTrend.value case final items? when items.isNotEmpty)
              _Section(
                title: 'Most common faults',
                child: _MetricTrendBars(items: items),
              ),
            if (activeGoals.value case final goals? when goals.isNotEmpty)
              _Section(
                title: 'Goals',
                child: _GoalsSection(goals: goals),
              ),
            _Section(
              title: 'Sessions',
              child: Column(
                children: [
                  if (sessions.value case final rows?)
                    if (rows.isEmpty)
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Your sessions will show up here.',
                          style: RcType.bodyDim,
                        ),
                      )
                    else
                      for (final (i, row) in rows.indexed) ...[
                        if (i > 0) const Hairline(),
                        _SessionRow(row: row),
                      ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const _side = EdgeInsets.symmetric(horizontal: RcDims.screenPadding);

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: _side.copyWith(top: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [RcSectionLabel(title), child],
    ),
  );
}

class _TrendChart extends StatelessWidget {
  const _TrendChart({required this.points});

  final List<({DateTime weekStart, double avgScore})> points;

  @override
  Widget build(BuildContext context) {
    final spots = [
      for (var i = 0; i < points.length; i++)
        FlSpot(i.toDouble(), points[i].avgScore),
    ];
    return LineChart(
      LineChartData(
        minY: 0,
        maxY: 100,
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(
          show: true,
          border: const Border(
            left: BorderSide(color: RcColors.haze, width: 2),
            bottom: BorderSide(color: RcColors.haze, width: 2),
          ),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: 25,
              reservedSize: 36,
              getTitlesWidget: (v, _) => Text(
                '${v.round()}',
                style: RcType.stat.copyWith(fontSize: 17, color: RcColors.haze),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: 1,
              getTitlesWidget: (v, meta) {
                final i = v.round();
                // First, middle and last week: more would collide.
                final last = points.length - 1;
                if (i != 0 && i != last && (last < 4 || i != last ~/ 2)) {
                  return const SizedBox.shrink();
                }
                final d = points[i].weekStart;
                return SideTitleWidget(
                  meta: meta,
                  fitInside: SideTitleFitInsideData.fromTitleMeta(meta),
                  child: Text(
                    '${d.month}/${d.day}',
                    style: RcType.stat.copyWith(
                      fontSize: 17,
                      color: RcColors.haze,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: true,
            color: RcColors.paper,
            barWidth: 5,
            preventCurveOverShooting: true,
            dotData: FlDotData(
              show: true,
              checkToShowDot: (spot, bar) => spot.x == spots.last.x,
              getDotPainter: (spot, _, _, _) => FlDotCirclePainter(
                radius: 9,
                color: RcColors.ball,
                strokeColor: RcColors.court,
                strokeWidth: 3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// How often each fault shows up in the chosen stroke.
class _MetricTrendBars extends StatelessWidget {
  const _MetricTrendBars({required this.items});

  final List<({String deviationId, double frequency})> items;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final item in items.take(5))
        RcScoreBar(
          label: metricLabel(item.deviationId),
          value: item.frequency,
          valueText: '${(item.frequency * 100).round()}%',
          // Missed on 4 shots in 10 or more: a habit, not a one-off.
          flagged: item.frequency >= 0.4,
        ),
    ],
  );
}

class _GoalsSection extends ConsumerWidget {
  const _GoalsSection({required this.goals});

  final List<Goal> goals;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      children: [
        for (final goal in goals)
          _GoalRow(
            goal: goal,
            onDeactivate: () async {
              await ref.read(repositoryProvider).deactivateGoal(goal.id);
              ref.invalidate(_activeGoalsProvider);
            },
          ),
      ],
    );
  }
}

final _goalRateProvider =
    FutureProvider.family<double?, ({String metricId, String stroke})>(
      (ref, key) => ref
          .watch(repositoryProvider)
          .goalCurrentRate(key.metricId, key.stroke),
    );

class _GoalRow extends ConsumerWidget {
  const _GoalRow({required this.goal, required this.onDeactivate});

  final Goal goal;
  final VoidCallback onDeactivate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rate = ref.watch(
      _goalRateProvider((metricId: goal.metricId, stroke: goal.stroke)),
    );
    final current = rate.value;
    final label = metricLabel(goal.metricId);
    final strokeLabel = goal.stroke[0].toUpperCase() + goal.stroke.substring(1);
    final targetPct = '${(goal.targetRate * 100).round()}%';
    final currentPct = current != null ? '${(current * 100).round()}%' : '–';
    final onTrack = current != null && current <= goal.targetRate;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$label · $strokeLabel', style: RcType.body),
                Text(
                  'Missed $currentPct of shots, aiming for $targetPct',
                  style: RcType.caption.copyWith(
                    color: onTrack ? RcColors.court : RcColors.coral,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Remove goal',
            onPressed: onDeactivate,
            icon: const Icon(Icons.close, size: 20, color: RcColors.inkDim),
          ),
        ],
      ),
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow({required this.row});

  final Session row;

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  @override
  Widget build(BuildContext context) {
    final d = row.startedAt;
    final label = row.type == 'full'
        ? 'All strokes'
        : row.type[0].toUpperCase() + row.type.substring(1);
    return InkWell(
      onTap: () => context.push('/summary/${row.id}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: RcType.body.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '${_months[d.month - 1]} ${d.day}, '
                    '${row.durationS ~/ 60} min',
                    style: RcType.caption,
                  ),
                ],
              ),
            ),
            Text(
              '${row.overallScore.round()}',
              style: RcType.stat.copyWith(fontSize: 40),
            ),
          ],
        ),
      ),
    );
  }
}
