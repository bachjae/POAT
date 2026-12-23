/// Cue selection (SPEC §8).
///
/// [pickCue] is a port of `python_lab/engine_math.py` (parity-tested). What
/// gets said, and when, is decided in `lib/core/coach/shot_coach.dart`.
library;

import 'engine_types.dart';

/// Highest weight × severity × recurrence, suppressing recently spoken metric
/// ids. [recurrenceCounts]: metric id → occurrences in the last 10 shots.
/// If [focusId] is non-null, that metric's effective score is boosted 1.5× —
/// high-severity deviations elsewhere can still win.
MetricDeviation? pickCue(
  List<MetricDeviation> deviations,
  Set<String> recentMetricIds,
  Map<String, int> recurrenceCounts, {
  String? focusId,
}) {
  MetricDeviation? best;
  var bestV = -1.0;
  for (final d in deviations) {
    if (recentMetricIds.contains(d.id)) continue;
    final rec = 1.0 + 0.15 * (recurrenceCounts[d.id] ?? 0);
    final focus = focusId != null && d.id == focusId ? 1.5 : 1.0;
    final v = d.weight * d.severity * rec * focus;
    if (v > bestV) {
      bestV = v;
      best = d;
    }
  }
  return best;
}
