/// Camera preview with the tracked player drawn over it, undistorted.
library;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../core/camera/camera_pose_source.dart';
import '../../core/engine/engine_types.dart';
import '../../shared/widgets/skeleton_overlay.dart';

class CourtCamera extends StatelessWidget {
  const CourtCamera({
    super.key,
    required this.source,
    required this.frame,
    this.trail = const [],
  });

  final CameraPoseSource source;
  final PoseFrame? frame;
  final List<Offset> trail;

  @override
  Widget build(BuildContext context) {
    final controller = source.controller;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.expand();
    }
    final size = source.lastSourceSize;
    // Without a frame yet, assume the upright 9:16 the camera is opened with.
    final width = size?.width ?? 720, height = size?.height ?? 1280;
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: width.toDouble(),
          height: height.toDouble(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              CameraPreview(controller),
              if (size != null)
                SkeletonOverlay(
                  frame: frame,
                  sourceWidth: width,
                  sourceHeight: height,
                  mirror: source.isFrontCamera,
                  trail: trail,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
