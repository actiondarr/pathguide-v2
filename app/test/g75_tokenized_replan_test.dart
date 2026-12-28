import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_services.dart';

import 'navigation_test.dart' as gps;

final _epoch = DateTime.utc(2030);

class _Acquisition extends gps.Services {
  final leases = <StreamController<LocationFix>>[];
  final acknowledgements = <Completer<void>>[];
  Completer<void>? hardwareStop;
  Completer<void>? wakeRelease;
  int cancelled = 0;
  @override
  Stream<LocationFix> get updates {
    final ack = Completer<void>();
    final controller = StreamController<LocationFix>(
      sync: true,
      onCancel: () {
        cancelled++;
        return ack.future;
      },
    );
    leases.add(controller);
    acknowledgements.add(ack);
    return controller.stream;
  }

  @override
  Future<void> stop() async {
    stops++;
    await hardwareStop?.future;
  }

  @override
  Future<void> keepAwake(bool value) async {
    if (!value) await wakeRelease?.future;
    awake = value;
  }

  void read(
    int seconds,
    double east,
    double north, {
    int? lease,
    double accuracy = 13,
    double? heading,
  }) {
    now = Duration(seconds: seconds);
    final fix = LocationFix(
      coordinate: gps.point(east, north),
      accuracy: accuracy,
      receivedAt: now,
      sampledAt: _epoch.add(now),
      course: heading,
      courseAccuracy: heading == null ? null : 6,
      speed: heading == null ? 0 : 1,
      speedAccuracy: .1,
    );
    nextFix = fix;
    leases[lease ?? leases.length - 1].add(fix);
  }

  Future<void> closeAll() async {
    for (final c in acknowledgements) {
      if (!c.isCompleted) c.complete();
    }
    if (hardwareStop case final gate?) {
      if (!gate.isCompleted) gate.complete();
    }
    if (wakeRelease case final gate?) {
      if (!gate.isCompleted) gate.complete();
    }
    for (final controller in leases) {
      await controller.close();
    }
    await stream.close();
  }
}

// The fixture models synchronous Dart consumer cancellation and distinct
// acquisition identity, as verified separately through actual EventChannel
// G69 owner test. Other providers do not assert this guarantee.
class _TokenAcquisition extends _Acquisition
    implements NavigationTokenizedAcquisition {}

Future<void> flush() => Future<void>.delayed(Duration.zero);
WalkingRoute _replannedRoute() => WalkingRoute(
  provider: MapProvider.apple,
  id: 'replanned',
  polyline: [gps.point(0, 22), gps.point(100, 22), gps.point(200)],
  steps: [
    RouteStep(
      instructions: '沿新路前進',
      polyline: [gps.point(0, 22), gps.point(100, 22)],
    ),
    RouteStep(
      instructions: '右轉',
      polyline: [gps.point(100, 22), gps.point(200)],
    ),
  ],
  distance: 203,
  duration: 190,
);
NavigationController _nav(_Acquisition provider) => NavigationController(
  searchService: provider,
  routeService: provider,
  location: provider,
  store: gps.MemoryStore(),
  clock: () => provider.now,
  wallClock: () => _epoch.add(provider.now),
);

Future<void> _trigger(_Acquisition service, NavigationController nav) async {
  for (var i = 1; i <= 16 && nav.state != NavigationState.rerouting; i++) {
    service.read(i, 0, 22);
    await flush();
  }
  expect(nav.state, NavigationState.rerouting);
  expect(nav.hasDirection, isFalse);
  expect(nav.session, isNull);
}

void main() {
  for (final tokenized in [false, true]) {
    test(
      'G75 only explicit tokenized cancellation may not block a verified new lease tokenized=$tokenized',
      () async {
        final service = tokenized ? _TokenAcquisition() : _Acquisition();
        final nav = _nav(service);
        final route = Completer<WalkingRoute>();
        try {
          await nav.select(gps.place());
          await nav.start();
          expect(service.leases, hasLength(1));
          final calls = service.calculations;
          service.routePending = route;
          service.hardwareStop = Completer<void>();
          service.wakeRelease = Completer<void>();
          await _trigger(service, nav);
          expect(service.cancelled, 1);
          expect(service.calculations, calls);
          service.hardwareStop!.complete();
          await flush();
          expect(
            service.calculations,
            calls,
            reason: 'Wake lock release not yet acknowledged',
          );
          service.wakeRelease!.complete();
          await flush();
          expect(service.calculations, tokenized ? calls + 1 : calls);
          if (!tokenized) {
            service.acknowledgements.first.complete();
            await flush();
          }
          expect(service.calculations, calls + 1);
          // Repeated old lease deliveries during an unfinished calculation
          // cannot start more calculations or recreate walking permission.
          var seconds = service.now.inSeconds;
          for (var i = 1; i <= 4; i++) {
            service.read(++seconds, 0, 0, lease: 0);
            await flush();
          }
          expect(service.calculations, calls + 1);
          expect(nav.session, isNull);
          expect(nav.hasDirection, isFalse);
          // New route preparation starts from the actual replan origin;
          // current fix is new and consistent with its entrance.
          service.nextFix = LocationFix(
            coordinate: gps.point(0, 22),
            accuracy: 3,
            receivedAt: service.now,
            sampledAt: _epoch.add(service.now),
          );
          route.complete(_replannedRoute());
          await flush();
          expect(nav.session?.route.id, 'replanned');
          expect(service.leases, hasLength(2));
          expect(nav.hasDirection, isFalse);
          final session = nav.session;
          // Old valid-looking values are not new acquisition observations.
          service.read(++seconds, 1, 22, lease: 0, accuracy: 3, heading: 90);
          service.read(++seconds, 2, 22, lease: 0, accuracy: 3, heading: 90);
          await flush();
          expect(identical(nav.session, session), isTrue);
          expect(nav.hasDirection, isFalse);
          if (tokenized) {
            service.acknowledgements.first.complete();
            await flush();
          }
          expect(identical(nav.session, session), isTrue);
          service.read(++seconds, 0, 22, accuracy: 3);
          service.read(++seconds, 0, 22, accuracy: 3);
          expect(nav.hasDirection, isFalse);
          service.read(++seconds, 1, 22, accuracy: 3, heading: 90);
          expect(nav.hasDirection, isFalse);
          service.read(++seconds, 2, 22, accuracy: 3, heading: 90);
          expect(nav.hasDirection, isTrue);
          expect(nav.session?.route.id, 'replanned');
          expect(service.calculations, calls + 1);
          // A genuinely recovered new lease can begin a later episode after
          // the unchanged cooldown. One pending old ACK may not buy duplicate
          // plans or prevent the next tokenized episode.
          final later = Completer<WalkingRoute>();
          service.routePending = later;
          try {
            seconds += 35;
            service.read(seconds, 2, 44);
            await flush();
            for (
              var i = 0;
              i < 64 &&
                  nav.state != NavigationState.rerouting &&
                  service.calculations == calls + 1;
              i++
            ) {
              service.read(++seconds, 2, 44);
              await flush();
            }
            expect(nav.hasDirection, isFalse);
            if (!tokenized) {
              expect(service.calculations, calls + 1);
              service.acknowledgements[1].complete();
              await flush();
            }
            expect(service.calculations, calls + 2);
            expect(nav.session, isNull);
            for (var i = 0; i < 6; i++) {
              service.read(++seconds, 0, 0, lease: 1);
              await flush();
            }
            expect(service.calculations, calls + 2);
            expect(nav.hasDirection, isFalse);
          } finally {
            if (!later.isCompleted) later.complete(_replannedRoute());
          }
        } finally {
          if (!route.isCompleted) route.complete(_replannedRoute());
          for (final c in service.acknowledgements) {
            if (!c.isCompleted) c.complete();
          }
          if (service.hardwareStop case final gate?) {
            if (!gate.isCompleted) gate.complete();
          }
          if (service.wakeRelease case final gate?) {
            if (!gate.isCompleted) gate.complete();
          }
          await nav.end();
          nav.dispose();
          await service.closeAll();
        }
      },
    );
  }

  for (final background in [true, false]) {
    test(
      'G75 old reroute cannot begin after ${background ? 'background' : 'end'} while stop ACK pending',
      () async {
        final service = _TokenAcquisition();
        final nav = _nav(service);
        try {
          await nav.select(gps.place());
          await nav.start();
          final calls = service.calculations;
          service.hardwareStop = Completer<void>();
          service.wakeRelease = Completer<void>();
          await _trigger(service, nav);
          final leaving = background ? nav.pause(background: true) : nav.end();
          await flush();
          service.hardwareStop!.complete();
          service.wakeRelease!.complete();
          await leaving;
          await flush();
          expect(service.calculations, calls);
          expect(nav.hasDirection, isFalse);
          service.acknowledgements.first.complete();
          await flush();
          expect(service.calculations, calls);
          expect(nav.hasDirection, isFalse);
          expect(nav.session, isNull);
        } finally {
          for (final c in service.acknowledgements) {
            if (!c.isCompleted) c.complete();
          }
          if (service.hardwareStop case final gate?) {
            if (!gate.isCompleted) gate.complete();
          }
          if (service.wakeRelease case final gate?) {
            if (!gate.isCompleted) gate.complete();
          }
          await nav.end();
          nav.dispose();
          await service.closeAll();
        }
      },
    );
  }
}
