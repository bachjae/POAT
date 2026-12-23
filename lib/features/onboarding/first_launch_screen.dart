/// First launch — "Meet your coach" (DESIGN 2.0, bundled-model edition).
///
/// The brain ships inside the install, so this is a one-time on-device
/// unpack with progress, not a download. No wifi, ever. If the build has no
/// bundled model (or the RAM gate fails) the screen explains Lite mode.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/brain/model_manager.dart';
import '../../shared/widgets/rc_widgets.dart';

class FirstLaunchScreen extends ConsumerStatefulWidget {
  const FirstLaunchScreen({super.key});

  @override
  ConsumerState<FirstLaunchScreen> createState() => _FirstLaunchScreenState();
}

class _FirstLaunchScreenState extends ConsumerState<FirstLaunchScreen> {
  double _progress = 0;
  BrainStatus? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      final manager = await ref.read(modelManagerProvider.future);
      final status = await manager.status;
      if (status == BrainStatus.ready) {
        setState(() => _status = BrainStatus.ready);
        return;
      }
      if (status == BrainStatus.absent && manager.liteOnly) {
        setState(() => _status = BrainStatus.absent);
        return;
      }
      await for (final p in manager.prepare()) {
        if (!mounted) return;
        setState(() => _progress = p);
      }
      if (!mounted) return;
      ref.invalidate(brainStatusProvider);
      setState(() => _status = BrainStatus.ready);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = BrainStatus.failed;
        _error = 'Setup paused — restart the app to retry.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _status == BrainStatus.ready;
    final liteOnly = _status == BrainStatus.absent;
    final onCourt = RcType.body.copyWith(color: RcColors.paper);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: RcColors.court,
        body: Column(
          children: [
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  RcPhotoHero(
                    photo: 'leap',
                    photoPart: .72,
                    minHeight: MediaQuery.sizeOf(context).height * .74,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 200, 20, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'A coach that talks between shots',
                            style: RcType.display.copyWith(
                              color: RcColors.paper,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Prop your phone beside the court and hit. After '
                            'each shot you hear one short correction. It all '
                            'runs on this phone: no wifi, no account, no '
                            'uploads.',
                            style: onCourt,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (liteOnly)
                      Text(
                        'This version has no chat model on board. Live '
                        'corrections, drills and summaries all work '
                        'without it.',
                        style: RcType.caption.copyWith(color: RcColors.haze),
                      )
                    else if (_error != null)
                      Text(
                        _error!,
                        style: onCourt.copyWith(color: RcColors.coralLight),
                      )
                    else ...[
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              ready ? 'Coach ready' : 'Unpacking your coach',
                              style: onCourt,
                            ),
                          ),
                          StatText(
                            value: '${(_progress * 100).round()}%',
                            color: RcColors.paper,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: ready ? 1.0 : _progress,
                          minHeight: 8,
                          backgroundColor: RcColors.courtLight,
                          valueColor: const AlwaysStoppedAnimation(
                            RcColors.ball,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    RcPrimaryButton(
                      label: ready || liteOnly
                          ? 'Start playing'
                          : 'Practice while it unpacks',
                      onPressed: () => context.go('/home'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
