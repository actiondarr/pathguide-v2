import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';

import 'g68_controller_safety_test.dart' show ManualTimer, epoch;
import 'navigation_destination_input_test.dart' show CandidateService;
import 'navigation_test.dart' as f;

// GPS-only fixtures keep the original route-position gate separate from
// G72 movement authority. True walking-course tests use explicit device
// measurement metadata in g72_facing_controller_test.dart.
void main() {
  late f.Services source;
  late NavigationController c;
  ManualTimer? timer;

  Future<void> build({f.Services? withService, int? alternative}) async {
    source = withService ?? f.Services();
    c = NavigationController(
      searchService: source,
      routeService: source,
      location: source,
      store: f.MemoryStore(),
      clock: () => source.now,
      wallClock: () => epoch.add(source.now),
      periodicTimer: (d, cb) => timer = ManualTimer(d, cb),
    );
    await c.select(f.place());
    if (alternative != null) c.selectRouteCandidate(alternative);
    await c.start();
  }

  tearDown(() async {
    await c.end();
    c.dispose();
    await source.stream.close();
  });

  void send(
    int receipt, {
    int? measured,
    double accuracy = 5,
    double east = 0,
    double north = 0,
  }) {
    final at = Duration(milliseconds: measured ?? receipt);
    source.now = Duration(milliseconds: receipt);
    source.stream.add(
      LocationFix(
        coordinate: f.point(east, north),
        accuracy: accuracy,
        sampledAt: epoch.add(at),
        receivedAt: source.now,
        ageSeconds: (source.now - at).inMicroseconds / 1e6,
      ),
    );
  }

  for (final event in ['pause', 'expiry-tick', 'expiry-delivery', 'poor']) {
    test(
      'R03/R04 $event rejects pre-loss cached fixes; accepts a new pair',
      () async {
        await build();
        send(1000);
        send(2000);
        expect(c.hasRouteMatch, true);
        final loss = event.startsWith('expiry') ? 12001 : 7000;
        source.now = Duration(milliseconds: loss);
        if (event == 'pause') {
          source.stream.addError(
            const NavigationFailure('location_paused', 'synthetic'),
          );
        }
        if (event == 'expiry-tick') timer!.fire();
        if (event == 'poor') send(loss, accuracy: 40);
        // Natural expiry was at 12000. A delivery after the deadline must also enforce it without a timer tick.
        final cached = event.startsWith('expiry') ? 3510 : 5010;
        send(loss + 100, measured: cached);
        send(loss + 200, measured: cached + 100);
        expect(c.hasRouteMatch, false);
        expect(c.hasDirection, false);
        expect(c.entranceFixes, isEmpty);
        send(loss + 1000);
        expect(c.hasRouteMatch, false);
        expect(c.hasDirection, false);
        send(loss + 2000);
        expect(c.hasRouteMatch, true);
      },
    );
  }
  test(
    'R09 first entrance fix expires: arrival, cue and recheck use one gate',
    () async {
      await build();
      var t = 0;
      // Walk at 2m/s, not 5m/s (which is rejected by the new cumulative
      // motion bound). Keep both arrival votes' ages and expiry assertions.
      for (var east = 0; east <= 200; east += 10) {
        t += 5000;
        send(t, east: east.toDouble());
      }
      t += 8000;
      send(t, east: 200);
      expect(c.canConfirmEntrance, true);
      source.now = Duration(milliseconds: t + 2500);
      expect(c.canConfirmEntrance, false);
      timer!.fire();
      expect(c.state, NavigationState.locationPoor);
      expect(c.hasRouteMatch, false);
      expect(c.hasDirection, false);
      final session = c.session, calls = source.calculations;
      await c.start();
      expect(c.session, same(session));
      expect(source.calculations, calls);
      send(t + 3500, east: 200);
      expect(c.canConfirmEntrance, false);
      send(t + 4500, east: 200);
      expect(c.canConfirmEntrance, true);
    },
  );
  test(
    'R11 explicit alternate survives pre-authorization background and retry',
    () async {
      final service = CandidateService();
      await build(withService: service, alternative: 1);
      expect(c.route!.id, 'second');
      await c.pause(background: true);
      c.foreground();
      await c.start();
      expect(c.route!.id, 'second');
      await c.start();
      expect(c.route!.id, 'second');
      send(1000);
      expect(c.hasRouteMatch, false);
      expect(c.hasDirection, false);
      send(2000);
      expect(c.hasRouteMatch, true);
    },
  );
  test('R12 sustained 25m fixes announce precision; no direction or repeated warnings', () async {
    await build();
    final afterStart = c.announcementId;
    for (var s = 1; s <= 31; s++) {
      send(s * 1000, accuracy: 25);
      timer!.fire();
    }
    expect(c.hasRouteMatch, false);
    expect(c.hasDirection, false);
    expect(c.holdReason, NavigationHoldReason.precision);
    expect(c.announcement, contains('誤差'));
    expect(c.announcementId, greaterThan(afterStart));
    final old = c.announcementId;
    send(32000, accuracy: 25);
    timer!.fire();
    expect(c.announcementId, old);
  });
  test('R13 recalculated origin never authorizes even a stable new route before a new pair', () async {
    await build();
    final calls = source.calculations;
    for (final t in [1000, 6000, 11000]) {
      send(t, north: 22);
      await Future<void>.delayed(Duration.zero);
    }
    expect(source.calculations, calls + 1);
    expect(c.hasRouteMatch, false);
    expect(c.hasDirection, false);
    send(11300, measured: 11000);
    expect(c.hasRouteMatch, false);
    expect(c.hasDirection, false);
    send(12000);
    expect(c.hasRouteMatch, false);
    expect(c.hasDirection, false);
    send(13000);
    expect(c.hasRouteMatch, true);
  });
}
