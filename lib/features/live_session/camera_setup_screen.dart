/// Camera setup (DESIGN 2.3, landscape): prop the phone, get locked, BEGIN.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/engine/engine_types.dart';
import '../../core/session/shot_processor.dart';
import '../../shared/widgets/rc_widgets.dart';
import 'court_camera.dart';

class CameraSetupScreen extends ConsumerStatefulWidget {
  const CameraSetupScreen({super.key});

  @override
  ConsumerState<CameraSetupScreen> createState() => _CameraSetupScreenState();
}

class _CameraSetupScreenState extends ConsumerState<CameraSetupScreen> {
  ActiveSession? _session;
  PlayerVisibility _visibility = PlayerVisibility.searching;
  PoseFrame? _lastFrame;
  String? _error;
  StreamSubscription<Object?>? _visSub;
  StreamSubscription<PoseFrame>? _frameSub;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    WakelockPlus.enable();
    _start();
  }

  Future<void> _start() async {
    final status = await Permission.camera.request();
    if (!status.isGranted) {
      if (mounted) {
        setState(
          () => _error = status.isPermanentlyDenied
              ? 'Camera permission denied.\nGo to Settings → Apps → RallyCoach → Permissions and enable Camera.'
              : 'Camera permission is required to coach your technique.',
        );
      }
      return;
    }
    try {
      final session = await ref.read(activeSessionProvider.notifier).start();
      _visSub = session.orchestrator.processor.visibility.listen(
        (v) => setState(() => _visibility = v),
      );
      _frameSub = session.poseSource.frames.listen(
        (f) => setState(() => _lastFrame = f),
      );
      await session.orchestrator.beginSetup();
      if (mounted) setState(() => _session = session);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error =
              'Camera unavailable — check the camera permission and retry.',
        );
      }
    }
  }

  @override
  void dispose() {
    _visSub?.cancel();
    _frameSub?.cancel();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  /// Flips back ⇄ selfie and remembers the choice for future sessions.
  Future<void> _switchCamera() async {
    final source = _session?.cameraSource;
    if (source == null) return;
    await source.switchCamera();
    await ref
        .read(repositoryProvider)
        .setSetting('use_front_camera', '${source.isFrontCamera}');
    if (mounted) setState(() {});
  }

  Future<void> _close() async {
    // Reset orientation BEFORE popping so the previous screen never
    // briefly renders in landscape (causes RenderFlex overflow).
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    await ref.read(activeSessionProvider.notifier).stop();
    await WakelockPlus.disable();
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final source = session?.cameraSource;
    return CameraSetupView(
      camera: source == null
          ? null
          : CourtCamera(source: source, frame: _lastFrame),
      error: _error,
      locked: _visibility == PlayerVisibility.locked,
      view: session?.orchestrator.processor.majorityView,
      onClose: _close,
      onSwitchCamera: source != null && source.canSwitchCamera
          ? _switchCamera
          : null,
      onBegin: session == null
          ? null
          : () {
              session.orchestrator.beginLive();
              context.pushReplacement('/live');
            },
    );
  }
}

/// The setup screen's look, free of camera plumbing.
class CameraSetupView extends StatelessWidget {
  const CameraSetupView({
    super.key,
    required this.locked,
    required this.view,
    required this.onClose,
    required this.onSwitchCamera,
    required this.onBegin,
    this.camera,
    this.error,
  });

  final Widget? camera;
  final String? error;

  /// Whether the whole player is being tracked.
  final bool locked;

  /// Where the camera stands relative to the player, once known.
  final ViewBucket? view;
  final VoidCallback onClose;
  final VoidCallback? onSwitchCamera;
  final VoidCallback? onBegin;

  /// Headline and one line of help. Side-on is what the most checks work
  /// from, so anything else gets a nudge, never a block.
  (String, String) get _status {
    if (!locked) {
      return (
        'Step into view',
        'Prop the phone side-on to you, hip height, 4–6 m away. '
            'Keep your whole body in the frame.',
      );
    }
    return switch (view) {
      ViewBucket.front || ViewBucket.back => (
        'I can see you',
        'Move the phone to your side to also check contact point and lean.',
      ),
      ViewBucket.diagonalLeft || ViewBucket.diagonalRight => (
        'I can see you',
        'Good. Fully side-on is even better for contact point.',
      ),
      _ => ('I can see you', 'Good spot. Hit when you are ready.'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final (title, help) = _status;
    return Scaffold(
      backgroundColor: RcColors.line,
      body: Stack(
        fit: StackFit.expand,
        children: [
          ?camera,
          if (error != null || camera == null)
            Center(
              child: Text(
                error ?? 'Starting camera…',
                style: RcType.body.copyWith(color: RcColors.court),
                textAlign: TextAlign.center,
              ),
            ),
          // Frame edge: ball green once the player is tracked, so the state
          // is visible while walking onto the court.
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(
                  color: locked
                      ? RcColors.ball
                      : RcColors.court.withValues(alpha: 0.25),
                  width: locked ? 8 : 2,
                ),
              ),
            ),
          ),
          Column(
            children: [
              SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _RoundButton(
                        icon: Icons.close,
                        label: 'Close',
                        onTap: onClose,
                      ),
                      if (onSwitchCamera != null)
                        _RoundButton(
                          icon: Icons.cameraswitch_outlined,
                          label: 'Switch camera',
                          onTap: onSwitchCamera!,
                        ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              if (error == null)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: RcColors.line.withValues(alpha: 0.88),
                    borderRadius: RcDims.panelCorners,
                  ),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(28, 16, 28, 20),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  title,
                                  style: RcType.display.copyWith(
                                    fontSize: 40,
                                    color: locked
                                        ? RcColors.ball
                                        : RcColors.court,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  help,
                                  style: RcType.body.copyWith(
                                    color: RcColors.court,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 24),
                          SizedBox(
                            width: 180,
                            child: RcPrimaryButton(
                              label: 'Begin',
                              onPressed: onBegin,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    style: IconButton.styleFrom(
      backgroundColor: RcColors.line.withValues(alpha: 0.72),
      foregroundColor: RcColors.court,
      minimumSize: const Size(52, 52),
    ),
    icon: Icon(icon),
    onPressed: onTap,
  );
}
