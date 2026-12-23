/// The coach's explanations: what each fault is and how to fix it.
///
/// Loaded from `assets/reference/coaching_knowledge.json`, the same file the
/// written dossier (docs/TENNIS_COACHING_KNOWLEDGE.md) is built around.
library;

import 'dart:convert';

class Fault {
  const Fault({required this.name, required this.fix, required this.feel});

  final String name;

  /// What to do about it.
  final String fix;

  /// How the right version feels.
  final String feel;
}

class CoachingKnowledge {
  const CoachingKnowledge(this._faults);

  factory CoachingKnowledge.fromJsonString(String json) {
    final metrics = (jsonDecode(json) as Map<String, dynamic>)['metrics']
        as Map<String, dynamic>;
    return CoachingKnowledge({
      for (final metric in metrics.entries)
        for (final fault in ((metric.value as Map<String, dynamic>)['faults']
                as Map<String, dynamic>)
            .entries)
          '${metric.key}:${fault.key}': Fault(
            name: (fault.value as Map<String, dynamic>)['name'] as String,
            fix: (fault.value as Map<String, dynamic>)['fix'] as String,
            feel: (fault.value as Map<String, dynamic>)['feel'] as String,
          ),
    });
  }

  static Future<CoachingKnowledge> load(
          Future<String> Function(String assetPath) loadAsset) async =>
      CoachingKnowledge.fromJsonString(
          await loadAsset('assets/reference/coaching_knowledge.json'));

  final Map<String, Fault> _faults;

  Fault? faultFor(String metricId, String direction) =>
      _faults['$metricId:$direction'];
}
