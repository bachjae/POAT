/// New session (DESIGN 2.2): drill grid + coach picker + camera CTA.
/// Phase 3: multi-stroke ordering (numbered badges) + session goal picker.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../shared/widgets/rc_widgets.dart';

const _drills = [
  ('full', 'All strokes', 'I work out what you hit'),
  ('forehand', 'Forehand', null),
  ('backhand', 'Backhand', null),
  ('serve', 'Serve', null),
  ('volley', 'Volley', null),
  ('footwork', 'Footwork', null),
];

const _singleOnly = {'full', 'footwork'};

/// Metrics that can be a session goal, in the words a player would use.
const _goalMetrics = [
  ('shoulder_turn', 'Turn the shoulders'),
  ('prep_before_contact_ms', 'Prepare earlier'),
  ('contact_in_front', 'Hit further in front'),
  ('contact_height', 'Contact height'),
  ('knee_flexion', 'Bend the knees'),
  ('trunk_tilt', 'Posture'),
  ('elbow_angle', 'Arm at contact'),
  ('hip_shoulder_sep', 'Hips before shoulders'),
  ('wrist_finish_height', 'Finish higher'),
  ('split_step_rate', 'Split step'),
  ('recovery_steps', 'Recover after the shot'),
];

class SetupScreen extends ConsumerWidget {
  const SetupScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(sessionDraftProvider);
    final notifier = ref.read(sessionDraftProvider.notifier);
    final seq = draft.strokeSequence;
    final isMulti = seq.length > 1;

    return Scaffold(
      appBar: AppBar(title: const Text('New session')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(RcDims.screenPadding),
                children: [
                  RcSectionLabel(
                    'What are you hitting?',
                    trailing: Text(
                      isMulti ? '${seq.length} of 3, in order' : 'Pick up to 3',
                      style: RcType.caption,
                    ),
                  ),
                  _StrokeTile(
                    drill: _drills.first,
                    draft: draft,
                    onTap: () => notifier.toggleStroke(_drills.first.$1),
                  ),
                  for (var i = 1; i < _drills.length; i += 2) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        for (var j = i; j < i + 2; j++) ...[
                          if (j > i) const SizedBox(width: 10),
                          Expanded(
                            child: j < _drills.length
                                ? _StrokeTile(
                                    drill: _drills[j],
                                    draft: draft,
                                    onTap: () =>
                                        notifier.toggleStroke(_drills[j].$1),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ],
                    ),
                  ],
                  const SizedBox(height: 28),
                  const RcSectionLabel('Your coach'),
                  Row(
                    children: [
                      for (final (i, (id, name, tagline)) in const [
                        ('maya', 'Maya', 'encouraging'),
                        ('coach_k', 'Coach K', 'direct'),
                        ('doc', 'Doc', 'analytic'),
                      ].indexed) ...[
                        if (i > 0) const SizedBox(width: 10),
                        Expanded(
                          child: RcChip(
                            label: name,
                            sublabel: tagline,
                            selected: draft.coachId == id,
                            onTap: () => notifier.setCoach(id),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 28),
                  const RcSectionLabel('Goal'),
                  _GoalChip(draft: draft, notifier: notifier),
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
                label: 'Set up camera',
                onPressed: () => context.push('/camera'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StrokeTile extends StatelessWidget {
  const _StrokeTile({
    required this.drill,
    required this.draft,
    required this.onTap,
  });

  final (String, String, String?) drill;
  final SessionDraft draft;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (id, label, note) = drill;
    final seq = draft.strokeSequence;
    final seqIdx = seq.indexOf(id);
    final inSeq = seqIdx >= 0;
    final isSingle = _singleOnly.contains(id);
    final selected = isSingle ? (seq.isEmpty && draft.type == id) : inSeq;

    return Stack(
      children: [
        RcSelectTile(
          label: label,
          note: note,
          selected: selected,
          onTap: onTap,
        ),
        if (inSeq && seq.length > 1)
          Positioned(
            top: 0,
            bottom: 0,
            right: 14,
            child: Container(
              width: 24,
              height: 24,
              decoration: const BoxDecoration(
                color: RcColors.ball,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(
                '${seqIdx + 1}',
                style: RcType.stat.copyWith(fontSize: 14, color: RcColors.line),
              ),
            ),
          ),
      ],
    );
  }
}

class _GoalChip extends ConsumerWidget {
  const _GoalChip({required this.draft, required this.notifier});

  final SessionDraft draft;
  final SessionDraftNotifier notifier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goalId = draft.goalMetricId;
    final label = goalId == null
        ? 'No goal. Tap to pick one.'
        : _goalMetrics
              .firstWhere((m) => m.$1 == goalId, orElse: () => (goalId, goalId))
              .$2;

    return InkWell(
      onTap: () => _showPicker(context),
      borderRadius: BorderRadius.circular(RcDims.radius),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        constraints: const BoxConstraints(minHeight: 52),
        decoration: BoxDecoration(
          color: RcColors.courtRaised,
          borderRadius: BorderRadius.circular(RcDims.radius),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: RcType.body.copyWith(
                  color: goalId != null ? RcColors.line : RcColors.lineDim,
                ),
              ),
            ),
            if (goalId != null)
              IconButton(
                tooltip: 'Remove goal',
                onPressed: () => notifier.setGoalMetricId(null),
                icon: const Icon(
                  Icons.close,
                  size: 20,
                  color: RcColors.lineDim,
                ),
              )
            else
              const Icon(Icons.chevron_right, color: RcColors.lineDim),
          ],
        ),
      ),
    );
  }

  Future<void> _showPicker(BuildContext context) async {
    final selected = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: RcColors.court,
        title: const Text('Pick a goal', style: RcType.heading),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final (id, name) in _goalMetrics)
                ListTile(
                  dense: true,
                  title: Text(name, style: RcType.body),
                  trailing: draft.goalMetricId == id
                      ? const Icon(
                          Icons.check,
                          color: RcColors.ballText,
                          size: 20,
                        )
                      : null,
                  onTap: () => Navigator.pop(ctx, id),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (selected != null) notifier.setGoalMetricId(selected);
  }
}
