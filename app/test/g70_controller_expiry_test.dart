import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_services.dart';

import 'g68_controller_safety_test.dart' show ManualTimer, epoch;
import 'navigation_test.dart' as f;

// Native acquisition and receipt are independent; the simulated stream uses
// real sampledAt, not the fallback synthetic-clock identity.
class Source extends f.Services implements NavigationRecoveryLocationService {
  final refreshCalls = <Duration>[];
  @override
  Future<void> setRecoveryMode(bool enabled, {bool refresh = false}) async {
    if (refresh) refreshCalls.add(now);
  }
}

// GPS-only fixtures keep the original route-position gate separate from
// G72 movement authority. True walking-course tests use explicit device
// measurement metadata in g72_facing_controller_test.dart.
void main() {
  late Source source;
  late NavigationController controller;
  late ManualTimer timer;

  Future<void> build() async {
    source = Source();
    controller = NavigationController(
      searchService: source,
      routeService: source,
      location: source,
      store: f.MemoryStore(),
      clock: () => source.now,
      wallClock: () => epoch.add(source.now),
      periodicTimer: (period, callback) =>
          timer = ManualTimer(period, callback),
    );
    await controller.select(f.place());
    await controller.start();
  }

  tearDown(() async {
    await controller.end();
    controller.dispose();
    await source.stream.close();
  });

  void send(int receipt, {int? measured, double north = 0}) {
    final stamp = Duration(milliseconds: measured ?? receipt);
    source.now = Duration(milliseconds: receipt);
    source.stream.add(
      LocationFix(
        coordinate: f.point(0, north),
        accuracy: 5,
        sampledAt: epoch.add(stamp),
        receivedAt: source.now,
        ageSeconds: (source.now - stamp).inMicroseconds / 1e6,
      ),
    );
  }

  void noGuidance() {
    expect(controller.hasRouteMatch, false);
    expect(controller.hasDirection, false);
    expect(controller.entranceFixes, isEmpty);
    expect(controller.canConfirmEntrance, false);
    expect(controller.nextInstruction(), isNot(contains('測試街')));
    expect(controller.walkingTask, true);
  }

  for (final withTick in [true, false]) {
    test(
      'P0-02 off-route fix expires; reject pre-expiry pair withTick=$withTick',
      () async {
        await build();
        send(1000);
        send(2000);
        expect(controller.hasRouteMatch, true);
        final original = controller.session;
        send(3000, north: 22);
        noGuidance();
        source.now = const Duration(milliseconds: 13001);
        if (withTick) timer.fire();
        send(13100, measured: 4000);
        noGuidance();
        send(13200, measured: 5000);
        noGuidance();
        // At the actual 10s deadline this sample is not strictly newer.
        send(13250, measured: 13000);
        noGuidance();
        // 13.001 and 13.002 both originate after that deadline. Arrival time
        // cannot substitute for the 13.001/13.002 acquisition times.
        send(13300, measured: 13001);
        noGuidance();
        send(13400, measured: 13002);
        expect(controller.hasRouteMatch, true);
        expect(controller.entranceFixes, hasLength(2));
        expect(controller.session, same(original));
      },
    );
  }

  test(
    'P0-02 an invalid future packet cannot hide the last stream expiry',
    () async {
      await build();
      send(1000);
      send(2000);
      expect(controller.hasRouteMatch, true);
      send(3000, north: 22);
      noGuidance();
      // Reject a timestamp in the future. It clears the displayed accuracy,
      // not the last genuine GPS observation's acquisition deadline.
      send(8000, measured: 8001);
      expect(controller.hasCurrentPosition, false);
      source.now = const Duration(milliseconds: 13001);
      send(13100, measured: 4000);
      noGuidance();
      send(13200, measured: 5000);
      noGuidance();
      send(14000);
      noGuidance();
      send(15000);
      expect(controller.hasRouteMatch, true);
    },
  );
  test('P0-02 expiration and repeated stale callbacks cannot renew 15s/30s watchdog', () async {
    await build();
    send(1000);
    send(2000);
    expect(controller.hasRouteMatch, true);
    send(3000, north: 22);
    noGuidance();

    source.now = const Duration(milliseconds: 13001);
    timer.fire();
    send(14000, measured: 4000);
    for (final receipt in [16000, 17999]) {
      send(receipt, measured: 4000);
      timer.fire();
      noGuidance();
      expect(source.refreshCalls, isEmpty);
    }
    send(18000, measured: 4000);
    timer.fire();
    noGuidance();
    expect(source.refreshCalls, [const Duration(seconds: 18)]);
    send(32999, measured: 4000);
    timer.fire();
    expect(controller.holdReason, isNot(NavigationHoldReason.unavailable));
    send(33000, measured: 4000);
    timer.fire();
    noGuidance();
    expect(controller.holdReason, NavigationHoldReason.unavailable);
    expect(controller.announcement, contains('求助'));
    for (final receipt in [34000, 49000, 60000]) {
      send(receipt, measured: 4000);
      timer.fire();
      noGuidance();
      expect(source.refreshCalls, hasLength(1));
      expect(controller.holdReason, NavigationHoldReason.unavailable);
    }
    send(61000);
    noGuidance();
    send(62000);
    expect(controller.hasRouteMatch, true);
    // A later genuine loss can refresh once again: the same watchdog budget
    // is not shared between two independently recovered walking sessions.
    send(63000, north: 22);
    source.now = const Duration(seconds: 78);
    timer.fire();
    expect(source.refreshCalls, [
      const Duration(seconds: 18),
      const Duration(seconds: 78),
    ]);
  });
}
