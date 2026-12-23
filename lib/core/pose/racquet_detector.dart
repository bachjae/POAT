/// Optical racquet seam (SPEC §5a).
///
/// The production implementation is `RacquetRunner` (EfficientDet-Lite0 on
/// the racquet-hand close-up). Points are in the same upright image space as
/// the MoveNet [PoseFrame]; the shot processor normalizes them to torso units
/// and hands them to `racquetPose(..., detected:)`. A null answer leaves the
/// engine on its forearm estimate.
library;

/// A detected racquet for one camera frame.
class RacquetObservation {
  const RacquetObservation({
    required this.handle,
    required this.throat,
    required this.tip,
    required this.presence,
  });

  /// Image-space `[x, y]` points.
  final List<double> handle;
  final List<double> throat;
  final List<double> tip;

  /// 0..1 confidence that a racquet is actually present in this frame.
  final double presence;
}

/// Finds the racquet in the camera frame closest to a timestamp.
abstract interface class RacquetDetector {
  Future<RacquetObservation?> racquetAt(int timestampMs);
}
