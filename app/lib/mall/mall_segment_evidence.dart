import '../route_memory/route_media.dart';

/// Historical selected pictures are not live localization evidence. Verify
/// that the actual persisted observations belong to one capture session and
/// preserve chronology. Selection/health against the latest live frame is
/// performed by M1 before this boundary; nothing here infers a pose.
bool orderedMallCaptureEvidence(
  List<CapturedRouteView> views, {
  required String routeId,
  required int candidateCount,
  int? routeVersion,
}) {
  if (candidateCount < 2 ||
      candidateCount > 3 ||
      views.length < candidateCount ||
      views.length > candidateCount + 1) {
    return false;
  }
  final images = <String>{}, features = <String>{};
  final first = views.first.observation;
  const context = [
    'routeId',
    'routeVersion',
    'session',
    'generation',
    'clockEpoch',
    'captureClockId',
  ];
  var lastSequence = 0;
  double? lastTime;
  int? lastViewEpoch;
  for (var i = 0; i < views.length; i++) {
    final v = views[i], h = v.observation;
    try {
      v.validate(routeId);
    } catch (_) {
      return false;
    }
    if (v.featureSha == null ||
        !images.add(v.imageSha) ||
        !features.add(v.featureSha!) ||
        context.any((key) => first[key] == null || first[key] != h[key]) ||
        (routeVersion != null && h['routeVersion'] != routeVersion)) {
      return false;
    }
    final seq = h['sequence'] as int;
    final time = (h['capturedHostSeconds'] as num).toDouble();
    if (seq <= lastSequence || (lastTime != null && time <= lastTime)) {
      return false;
    }
    lastSequence = seq;
    lastTime = time;
    if (i < candidateCount) {
      final epoch = h['viewEpoch'],
          age = h['ageMs'],
          now = h['nativeNowHostSeconds'];
      if (h['cameraHealth'] != 'clear' ||
          h['rotationDegrees'] != 90 ||
          epoch is! int ||
          epoch < 0 ||
          (lastViewEpoch != null && epoch < lastViewEpoch) ||
          age is! num ||
          !age.isFinite ||
          age < 0 ||
          age > 1000 ||
          now is! num ||
          !now.isFinite ||
          now < time ||
          (age - (now - time) * 1000).abs() > .01) {
        return false;
      }
      lastViewEpoch = epoch;
    } else {
      // The end is the actual manual arrival photo, not another selected
      // intermediate. A normal view change is legal at arrival. If there is
      // a monitored epoch, it must not regress.
      final epoch = h['viewEpoch'];
      if (epoch is int &&
          epoch >= 0 &&
          lastViewEpoch != null &&
          epoch < lastViewEpoch) {
        return false;
      }
    }
  }
  return true;
}
