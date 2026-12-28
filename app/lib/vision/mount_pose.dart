/// Native sensor-to-upright image rotation. A supported integer alone is not
/// evidence that the phone's *physical* pose was stable at exposure.
/// Existing upright recordings predate the physical-pose marker.
bool acceptsMountPose(Map<Object?, Object?> header) {
  final rotation = header['rotationDegrees'];
  if (rotation is! int || !const {0, 90, 180, 270}.contains(rotation)) {
    return false;
  }
  if (!header.containsKey('mountPoseVerified')) return rotation == 90;
  return header['mountPoseVerified'] == true;
}
