import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_services.dart';

import 'navigation_test.dart' as f;

// Independent synthetic measurement and receipt clocks. Never use a device,
// a real route, a geocoding API or a physical location in this test.
final epoch = DateTime.utc(2026, 1, 1);

class ManualTimer implements Timer {
  ManualTimer(this.period, this.callback);
  final Duration period;
  final void Function(Timer) callback;
  @override
  bool isActive = true;
  @override
  int tick = 0;
  @override
  void cancel() => isActive = false;
  void fire() {
    if (isActive) {
      tick++;
      callback(this);
    }
  }
}

class RecoveryFixture extends f.Services
    implements NavigationRecoveryLocationService {
  final modeCalls = <({bool enabled, bool refresh})>[];
  final subscriptions = <StreamController<LocationFix>>[];
  @override
  Stream<LocationFix> get updates {
    final next = StreamController<LocationFix>.broadcast(sync: true);
    subscriptions.add(next);
    return next.stream;
  }

  @override
  Future<void> setRecoveryMode(bool enabled, {bool refresh = false}) async {
    modeCalls.add((enabled: enabled, refresh: refresh));
  }
}

// GPS-only fixtures keep the original route-position gate separate from
// G72 movement authority. True walking-course tests use explicit device
// measurement metadata in g72_facing_controller_test.dart.
void main() {
  late f.Services gps;
  late NavigationController nav;
  setUp(() async {
    gps = f.Services();
    nav = NavigationController(
      searchService: gps,
      routeService: gps,
      location: gps,
      store: f.MemoryStore(),
      clock: () => gps.now,
      wallClock: () => epoch.add(gps.now),
    );
    await nav.select(f.place());
    await nav.start();
  });
  tearDown(() async {
    await nav.end();
    nav.dispose();
    await gps.stream.close();
  });
  void sample(
    int atMs, {
    int? measuredMs,
    double lateral = 0,
    double east = 0,
    double accuracy = 13,
    double age = 0,
  }) {
    gps.now = Duration(milliseconds: atMs);
    gps.stream.add(
      LocationFix(
        coordinate: f.point(east, lateral),
        accuracy: accuracy,
        receivedAt: gps.now,
        ageSeconds: age,
        sampledAt: epoch.add(Duration(milliseconds: measuredMs ?? atMs)),
      ),
    );
  }

  void noCue() {
    expect(nav.hasRouteMatch, isFalse);
    expect(nav.hasDirection, isFalse);
    expect(nav.nextInstruction(), isNot(contains('測試街')));
    expect(nav.canConfirmEntrance, isFalse);
    expect(nav.entranceFixes, isEmpty);
    expect(nav.walkingTask, isTrue);
  }

  test('start with clear 13m GPS is a real task but not a movement cue', () {
    noCue();
    expect(nav.announcement, isNot(contains('測試街')));
    sample(1000);
    noCue();
    sample(2000);
    expect(nav.hasRouteMatch, isTrue);
    // The same two position votes match a road; without measured travel
    // course they cannot authorize the old walking cue.
    expect(nav.progress!.instruction, contains('測試街'));
    expect(nav.hasDirection, isFalse);
    expect(nav.nextInstruction(), isNot(contains('測試街')));
  });
  test('one receipt replayed 100 times never votes/refreshes an entrance or direction', () {
    sample(1000);
    for (var i = 1; i <= 100; i++) {
      sample(1000 + i, measuredMs: 1000, age: i / 1000.0 - 0.0001);
      noCue();
    }
    sample(1250, measuredMs: 999);
    noCue();
    sample(2000);
    noCue();
    sample(3000);
    expect(nav.hasRouteMatch, isTrue);
  });
  test('retry retains original route/session; queued before retry cannot unlock it', () async {
    sample(1000, lateral: 20);
    sample(2000, lateral: 20);
    final original = nav.session, calls = gps.calculations;
    gps.now = const Duration(milliseconds: 5000);
    await nav.start();
    expect(nav.session, same(original));
    expect(gps.calculations, calls);
    sample(6000, measuredMs: 4000);
    noCue();
    sample(7000);
    noCue();
    sample(8000);
    expect(nav.hasRouteMatch, isTrue);
    expect(gps.calculations, calls);
  });
  test(
    'stale raw 10.001s cannot revive progress even when reported age is 9.9',
    () {
      sample(1000);
      sample(2000);
      sample(15001, measuredMs: 5000, age: 9.9);
      noCue();
      expect(nav.locationStatus, isNot(contains('13 米')));
    },
  );
  test('matched pair expires; after loss require a new pair, no old repeat or old remaining', () async {
    sample(1000);
    sample(2000);
    expect(nav.hasRouteMatch, isTrue);
    sample(3000, lateral: 22);
    noCue();
    sample(4000);
    noCue();
    expect(await nav.currentPosition(), isNot(contains('路線剩餘')));
    sample(5000);
    expect(nav.hasRouteMatch, isTrue);
    expect(nav.entranceFixes, hasLength(2));
  });
  test('sustained 13m lateral mismatch is held; only one replan during unresolved episode', () async {
    final baseline = gps.calculations;
    for (var s = 1; s <= 64; s++) {
      sample(s * 1000, lateral: 22);
      await Future<void>.delayed(Duration.zero);
      noCue();
    }
    expect(gps.calculations, baseline + 1);
  });

  test('duration boundary uses capture time, not latest receipt', () {
    sample(11000, measuredMs: 1000, age: 9.9);
    expect(nav.hasCurrentPosition, isTrue);
    noCue();
    sample(11001, measuredMs: 1000, age: 9.89);
    expect(nav.hasCurrentPosition, isFalse);
    noCue();
  });

  test('future timestamp or bad accuracy cannot buy a later vote', () {
    sample(1000, measuredMs: 65000);
    noCue();
    sample(2000, accuracy: 50);
    noCue();
    sample(2010, measuredMs: 2000, accuracy: 2);
    noCue();
    sample(3000);
    noCue();
    sample(4000);
    expect(nav.hasRouteMatch, isTrue);
  });

  test(
    'two physically inconsistent observations on a long step are not a pair',
    () {
      sample(1000, accuracy: 2);
      sample(1010, east: 20, accuracy: 2);
      noCue();
      sample(2200, east: 20, accuracy: 2);
      // G71: a second report at the rejected coordinate cannot turn a
      // physically impossible 20m jump into a walking origin in 1.2s.
      noCue();
      // Keep the original positive recovery assertion on a genuine pair
      // after 2m + 2m + 3m/s * elapsed permits the measured 20m.
      sample(7000, east: 20, accuracy: 2);
      noCue();
      sample(8000, east: 20, accuracy: 2);
      expect(nav.hasRouteMatch, isTrue);
    },
  );

  test('pause and restart reject late samples from the former walk', () async {
    sample(1000);
    sample(2000);
    expect(nav.hasRouteMatch, isTrue);
    await nav.pause();
    expect(nav.hasRouteMatch, isFalse);
    expect(nav.hasDirection, isFalse);
    expect(nav.hasCurrentPosition, isFalse);
    gps.now = const Duration(seconds: 4);
    await nav.start();
    sample(4500, measuredMs: 3500);
    noCue();
    sample(5000);
    noCue();
    sample(6000);
    expect(nav.hasRouteMatch, isTrue);
  });

  test('fresh but beyond old route window never gives a direction upon automatic replan', () async {
    final calls = gps.calculations;
    for (final ms in [1000, 6000, 11000]) {
      gps.nextFix = LocationFix(
        coordinate: f.point(145),
        accuracy: 13,
        receivedAt: Duration(milliseconds: ms),
        sampledAt: epoch.add(Duration(milliseconds: ms)),
      );
      sample(ms, east: 145);
      await Future<void>.delayed(Duration.zero);
      noCue();
    }
    expect(gps.calculations, calls + 1);
    final id = nav.session?.id;
    expect(id, isNotNull);
    sample(11100, measuredMs: 11000, east: 145);
    noCue();
    sample(11500, east: 145);
    noCue();
    expect(nav.session?.id, id);
  });

  test('no automatic second plan after explicit retry during original 30s cooldown', () async {
    final calls = gps.calculations;
    for (final ms in [1000, 6000, 11000]) {
      sample(ms, lateral: 22);
      await Future<void>.delayed(Duration.zero);
    }
    expect(gps.calculations, calls + 1);
    await nav.start();
    noCue();
    for (final ms in [12000, 17000, 22000, 27000, 32000, 37000, 40999]) {
      sample(ms, lateral: 22);
      await Future<void>.delayed(Duration.zero);
      noCue();
    }
    expect(gps.calculations, calls + 1);
    sample(41000, lateral: 22);
    await Future<void>.delayed(Duration.zero);
    noCue();
    expect(gps.calculations, calls + 2);
  });

  test('staying just three metres beyond one turn cannot publish the old cue or force the turn', () async {
    final original = nav.progress!;
    var ms = 0;
    for (final east in [0, 1, 22, 42, 62, 82, 95]) {
      ms += 5000;
      sample(ms, east: east.toDouble());
    }
    final before = gps.calculations;
    for (final east in [103, 103, 103]) {
      ms += 5000;
      gps.nextFix = LocationFix(
        coordinate: f.point(east.toDouble()),
        accuracy: 13,
        receivedAt: Duration(milliseconds: ms),
        sampledAt: epoch.add(Duration(milliseconds: ms)),
      );
      sample(ms, east: east.toDouble());
      await Future<void>.delayed(Duration.zero);
      noCue();
      expect(nav.nextInstruction(), isNot(contains('左轉')));
    }
    expect(original.stepIndex, 0);
    expect(gps.calculations, before + 1);
  });

  for (final denied in [false, true]) {
    test(
      'silent recovery is bounded, session-scoped; permissionDenied=$denied',
      () async {
        late ManualTimer timer;
        final source = RecoveryFixture();
        final c = NavigationController(
          searchService: source,
          routeService: source,
          location: source,
          store: f.MemoryStore(),
          clock: () => source.now,
          wallClock: () => epoch.add(source.now),
          periodicTimer: (period, fn) => timer = ManualTimer(period, fn),
        );
        await c.select(f.place());
        await c.start();
        expect(source.starts, 1);
        final first = source.subscriptions.single;
        if (denied) {
          first.addError(
            const NavigationFailure('location_denied', 'synthetic'),
          );
          await first.close();
          await Future<void>.delayed(Duration.zero);
          expect(c.holdReason, NavigationHoldReason.permission);
        }
        source.now = const Duration(seconds: 15);
        expect(timer.period, const Duration(seconds: 1));
        timer.fire();
        await Future<void>.delayed(Duration.zero);
        int refreshes() => source.modeCalls.where((c) => c.refresh).length;
        expect(refreshes(), denied ? 0 : 1);
        expect(c.hasRouteMatch, isFalse);
        expect(c.hasDirection, isFalse);
        source.now = const Duration(seconds: 46);
        timer.fire();
        await Future<void>.delayed(Duration.zero);
        expect(refreshes(), denied ? 0 : 1);
        expect(
          c.holdReason,
          denied
              ? NavigationHoldReason.permission
              : NavigationHoldReason.unavailable,
        );
        if (denied) {
          await c.start();
          await Future<void>.delayed(Duration.zero);
          expect(source.starts, 2);
          expect(source.subscriptions, hasLength(2));
          expect(refreshes(), 1);
          expect(c.hasRouteMatch, isFalse);
          expect(c.hasDirection, isFalse);
        }
        await c.pause();
        final count = source.modeCalls.length;
        source.now = const Duration(minutes: 5);
        timer.fire();
        await Future<void>.delayed(Duration.zero);
        expect(source.modeCalls.length, count);
        expect(c.state, NavigationState.paused);
        c.dispose();
        for (final stream in source.subscriptions) {
          if (!stream.isClosed) await stream.close();
        }
        await source.stream.close();
      },
    );
  }
}
