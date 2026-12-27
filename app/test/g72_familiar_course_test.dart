import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay.dart';

import 'outdoor_route_fixtures.dart';

void main() {
  LocationFix sample(
    int t,
    num x,
    num y, {
    double? c,
    double? error,
    double speed = 1.4,
  }) => LocationFix(
    coordinate: metres(x, y),
    accuracy: 3,
    sampledAt: at(t),
    receivedAt: elapsed(t),
    speed: speed,
    speedAccuracy: .2,
    course: c,
    courseAccuracy: error,
  );
  void send(OutdoorReplay replay, LocationFix fix, int t) =>
      replay.fix(fix, elapsed(t), at(t));
  test('G72 familiar GPS displacement alone cannot unlock a departure', () {
    final r = OutdoorReplay(cornerRoute());
    send(r, sample(1, 0, 0, speed: 0), 1);
    send(r, sample(5, 8, 0), 5);
    expect(r.state, OutdoorReplayState.checkingDirection);
    expect(r.along, 0);
    expect(r.nextTurn, isNull);
  });
  test(
    'G72 one fresh course after stationary start is not two measurements',
    () {
      final r = OutdoorReplay(cornerRoute());
      send(r, sample(1, 0, 0, speed: 0), 1);
      send(r, sample(5, 8, 0, c: 90, error: 4), 5);
      expect(r.state, OutdoorReplayState.checkingDirection);
      expect(r.nextTurn, isNull);
    },
  );
  test(
    'G72 position match survives missing direction, but old turn does not',
    () {
      final r = OutdoorReplay(cornerRoute());
      send(r, sample(1, 0, 0, c: 90, error: 4), 1);
      send(r, sample(5, 8, 0, c: 90, error: 4), 5);
      send(r, sample(9, 16, 0, c: 90, error: 4), 9);
      expect(r.nextTurn?.left, true);
      send(r, sample(10, 16, 0, speed: 0), 10);
      expect(r.positionMatched, true);
      expect(r.nextTurn, isNull);
      expect(r.along, closeTo(16, .1));
    },
  );
  test('G72 reacquisition does not borrow pre-loss course evidence', () {
    final r = OutdoorReplay(cornerRoute());
    send(r, sample(1, 0, 0, c: 90, error: 4), 1);
    send(r, sample(5, 8, 0, c: 90, error: 4), 5);
    send(r, sample(9, 16, 0, c: 90, error: 4), 9);
    expect(r.nextTurn?.left, true);
    r.tick(elapsed(18));
    send(r, sample(19, 20, 0, c: 90, error: 4), 19);
    expect(r.positionMatched, true);
    expect(r.nextTurn, isNull);
    send(r, sample(21, 22, 0, c: 90, error: 4), 21);
    expect(r.nextTurn?.left, true);
  });

  test('two fresh stationary GPS fixes retain recorded start but not walking direction', () {
    final r = OutdoorReplay(cornerRoute());
    send(r, sample(1, 0, 0, speed: 0), 1);
    send(r, sample(2, 0, 0, speed: 0), 2);
    expect(r.hasRouteMatchAt(elapsed(2)), true);
    expect(r.positionMatched, false); // never authorizes a gap transition
    expect(r.hasDirectionAt(elapsed(2)), false);
    expect(r.startFacing(90, elapsed(2)), OutdoorFacing.aligned);
    expect(r.nextTurn, isNull);
    expect(r.hasRouteMatchAt(elapsed(7)), false);
  });

  test('raw course without accuracy stays unknown; top-of-phone direction not substituted', () {
    final r = OutdoorReplay(cornerRoute());
    send(r, sample(1, 0, 0, c: 90), 1);
    send(r, sample(4, 6, 0, c: 90), 4);
    expect(r.hasDirectionAt(elapsed(4)), false);
    expect(r.nextTurn, isNull);
  });

  test(
    'turning into second run needs NEW measured course, not incoming course',
    () {
      final r = OutdoorReplay(cornerRoute());
      send(r, sample(1, 0, 0, c: 90, error: 4), 1);
      send(r, sample(5, 8, 0, c: 90, error: 4), 5);
      send(r, sample(9, 16, 0, c: 90, error: 4), 9);
      send(r, sample(12, 22, 0, c: 90, error: 4), 12);
      expect(r.hasDirectionAt(elapsed(12)), true);
      expect(r.nextTurn?.left, true);
      send(r, sample(17, 30, 3, c: 0, error: 4), 17);
      expect(r.positionMatched, true);
      expect(r.hasDirectionAt(elapsed(17)), false);
      expect(r.nextTurn, isNull);
      send(r, sample(19, 30, 6, c: 0, error: 4), 19);
      expect(r.hasDirectionAt(elapsed(19)), true);
      expect(r.nextTurn, isNull); // no previously completed left turn
    },
  );

  test(
    'duplicate or old raw fix withdraws direction, preserves matched geometry',
    () {
      final r = OutdoorReplay(cornerRoute());
      send(r, sample(1, 0, 0, c: 90, error: 4), 1);
      send(r, sample(5, 8, 0, c: 90, error: 4), 5);
      final latest = sample(9, 16, 0, c: 90, error: 4);
      send(r, latest, 9);
      expect(r.hasDirectionAt(elapsed(9)), true);
      send(r, latest, 9);
      expect(r.positionMatched, true);
      expect(r.hasDirectionAt(elapsed(9)), false);
      expect(r.nextTurn, isNull);
      send(r, sample(10, 18, 0, c: 90, error: 4), 10);
      expect(r.nextTurn, isNull);
      send(r, sample(12, 22, 0, c: 90, error: 4), 12);
      expect(r.nextTurn?.left, true);
    },
  );
}
