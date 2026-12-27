import 'dart:async';

import 'package:pathguide/navigation/navigation_facing.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_services.dart';

/// A test explicitly supplies its independent acquisition time, coordinate,
/// speed/course and THEIR measured errors. No route or default pose determines
/// a direction. Pass null for unknown fields; a synthetic clock is not proof.
LocationFix measuredDirectionFix({
  required Coordinate coordinate,
  required DateTime sampledAt,
  required Duration receivedAt,
  required double accuracy,
  required double? speed,
  required double? speedAccuracy,
  required double? course,
  required double? courseAccuracy,
  double ageSeconds = 0,
}) => LocationFix(
  coordinate: coordinate,
  sampledAt: sampledAt,
  receivedAt: receivedAt,
  accuracy: accuracy,
  speed: speed,
  speedAccuracy: speedAccuracy,
  course: course,
  courseAccuracy: courseAccuracy,
  ageSeconds: ageSeconds,
);

/// Attach to an existing LocationService test double ONLY when testing the
/// optional camera-facing capability. Requests NEVER generate automatic
/// samples. The test explicitly emits sensor observations or revocation.
mixin CameraFacingFixture on LocationService
    implements NavigationCameraFacingService {
  final facingRequests = <String>[];
  final facingCancellations = <String>[];
  final _facing = <String, StreamController<CameraFacingReading?>>{};

  @override
  Stream<CameraFacingReading?> watchCameraFacing(String requestId) {
    facingRequests.add(requestId);
    final controller = StreamController<CameraFacingReading?>(
      sync: true,
      onCancel: () => facingCancellations.add(requestId),
    );
    _facing[requestId] = controller;
    return controller.stream;
  }

  void emitFacing(String requestId, CameraFacingReading? reading) =>
      _facing[requestId]!.add(reading);

  Future<void> closeFacing(String requestId) => _facing[requestId]!.close();

  Future<void> disposeFacing() async {
    for (final stream in _facing.values) {
      await stream.close();
    }
    _facing.clear();
  }
}
