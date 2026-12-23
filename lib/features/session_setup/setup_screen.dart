/// New session: pick strokes (up to 3, in order), a coach and a goal.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

    Widget tile(int i) {
      final (id, label, note) = _drills[i];
      final at = seq.indexOf(id);
      return RcSelectTile(
        label: label,
        note: note,
        selected: _singleOnly.contains(id)
            ? seq.isEmpty && draft.type == id
            : at >= 0,
        order: at >= 0 && isMulti ? at + 1 : null,
        onTap: () => notifier.toggleStroke(id),
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: RcColors.court,
        body: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 20),
                children: [
                  Stack(
                    fit: StackFit.passthrough,
                    children: [
                      RcPhotoHero(
                        photo: 'sunset',
                        minHeight: MediaQuery.sizeOf(context).height * .36,
                        subjectAt: const Offset(.62, .52),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 120, 20, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'What are you hitting?',
                                style: RcType.title.copyWith(
                                  color: RcColors.paper,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                isMulti
                                    ? '${seq.length} of 3, in order'
                                    : 'Pick up to 3',
                                style: RcType.body.copyWith(
                                  color: RcColors.paper,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      SafeArea(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: RcPhotoButton(
                            icon: Icons.arrow_back,
                            tooltip: 'Back',
                            onPressed: () => context.pop(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        tile(0),
                        for (final i in const [1, 3]) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(child: tile(i)),
                              const SizedBox(width: 10),
                              Expanded(child: tile(i + 1)),
                            ],
                          ),
                        ],
                        const SizedBox(height: 10),
                        tile(5),
                        const SizedBox(height: 32),
                        const RcSectionLabel('Your coach', onCourt: true),
                        Row(
                          children: [
                            for (final (i, (id, name, tagline)) in const [
                              ('maya', 'Maya', 'encouraging'),
                              ('coach_k', 'Coach K', 'direct'),
                              ('doc', 'Doc', 'analytic'),
                            ].indexed) ...[
                              if (i > 0) const SizedBox(width: 10),
                              Expanded(
                                child: RcSelectTile(
                                  label: name,
                                  note: tagline,
                                  selected: draft.coachId == id,
                                  onTap: () => notifier.setCoach(id),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 32),
                        const RcSectionLabel('Goal', onCourt: true),
                        _GoalChip(draft: draft, notifier: notifier),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                child: RcPrimaryButton(
                  label: 'Set up camera',
                  onPressed: () => context.push('/camera'),
                ),
              ),
            ),
          ],
        ),
      ),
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
        padding: const EdgeInsets.symmetric(horizontal: 18),
        constraints: const BoxConstraints(minHeight: 60),
        decoration: BoxDecoration(
          color: RcColors.courtLight,
          borderRadius: BorderRadius.circular(RcDims.radius),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: RcType.body.copyWith(color: RcColors.paper),
              ),
            ),
            if (goalId != null)
              IconButton(
                tooltip: 'Remove goal',
                onPressed: () => notifier.setGoalMetricId(null),
                icon: const Icon(Icons.close, size: 22, color: RcColors.paper),
              )
            else
              const Icon(Icons.chevron_right, color: RcColors.paper),
          ],
        ),
      ),
    );
  }

  Future<void> _showPicker(BuildContext context) async {
    final selected = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: RcColors.paper,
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
                      ? const Icon(Icons.check, color: RcColors.court, size: 20)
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
