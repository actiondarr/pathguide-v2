import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/route_memory/route_observation_source.dart';
import 'package:pathguide/vision/camera_health.dart';

import 'route_camera_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'normal repeated view changes revoke evidence without blocking recognition',
    () {
      final gate = CameraHealthGate();
      expect(gate.accept(CameraViewIssue.clear, 100), isTrue);
      for (var time = 200; time <= 1200; time += 200) {
        expect(gate.accept(CameraViewIssue.viewChanged, time), isFalse);
        expect(gate.blocked, isFalse);
        expect(gate.persistent, isFalse);
        expect(gate.accept(CameraViewIssue.clear, time + 20), isTrue);
      }
      expect(gate.accept(CameraViewIssue.shake, 1400), isFalse);
      expect(gate.blocked, isTrue);
      expect(gate.accept(CameraViewIssue.shake, 2100), isFalse);
      expect(gate.persistent, isTrue);
      expect(gate.accept(CameraViewIssue.viewChanged, 2200), isFalse);
      expect(gate.blocked, isTrue);
      expect(gate.accept(CameraViewIssue.clear, 2300), isFalse);
      expect(gate.accept(CameraViewIssue.clear, 2700), isTrue);
    },
  );

  for (final delay in [300, 800, 1500]) {
    testWidgets(
      'landmark after ${delay}ms must reject changed view and obscuration',
      (t) async {
        final native = RouteNativeFixture()..attach();
        addTearDown(native.detach);
        final source = RouteObservationSource(supported: true);
        expect(
          await source.start(
            routeId: 'mall',
            routeVersion: 1,
            trackWalking: true,
          ),
          RouteCaptureStatus.running,
        );
        final frame = (await t.runAsync(source.capture))!.keyframe!;
        expect(await source.isCurrentView(frame), isTrue);
        await t.pump(Duration(milliseconds: delay));
        native.latestViewEpoch = 2;
        expect(await source.isCurrentView(frame), isFalse);
        native.latestViewEpoch = 1;
        native.latestViewHealth = 'lowDetail';
        expect(await source.isCurrentView(frame), isFalse);
        await source.stop();
        expect(await source.isCurrentView(frame), isFalse);
      },
    );
  }
}
