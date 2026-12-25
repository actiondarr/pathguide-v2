import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_navigation.dart';
import 'package:pathguide/outdoor_routes/outdoor_covered_localizer.dart';

void main() {
  OutdoorCoveredLocalizer build({bool reverse = false}) =>
      OutdoorCoveredLocalizer(
        ordered: reverse ? ['backExit', 'backEntry'] : ['entry', 'exit'],
        references: ['entry', 'exit', 'ground', 'backExit', 'backEntry'],
        headings: {'entry': 0, 'exit': 90, 'backExit': 180, 'backEntry': 270},
      );
  MallObservation frame(
    int n,
    String best,
    int count, {
    bool tie = false,
    bool missing = false,
    bool still = true,
    bool aligned = true,
  }) => MallObservation(
    sequence: n,
    capturedAt: Duration(milliseconds: n * 300),
    distances: {
      for (final v in ['entry', 'exit', 'ground', 'backExit', 'backEntry'])
        if (!missing || v != 'ground')
          v: v == best ? 1 : (tie && v == 'ground' ? 1.2 : 12),
    },
    walkingSteps: count,
    stationarySample: still ? n.toDouble() : null,
    alignedEntranceView: aligned ? best : null,
  );
  CoveredAnchorProof? add(
    OutdoorCoveredLocalizer state,
    MallObservation f, [
    double? heading = 0,
  ]) => state.observe(f, now: f.capturedAt, liveHeading: heading);
  test(
    'global rival tie, incomplete results, wrong heading, or moving reject',
    () {
      final state = build();
      expect(add(state, frame(1, 'entry', 0, tie: true)), isNull);
      expect(add(state, frame(2, 'entry', 0, missing: true)), isNull);
      expect(add(state, frame(3, 'entry', 0), 180), isNull);
      expect(add(state, frame(4, 'entry', 0, still: false)), isNull);
      expect(add(state, frame(5, 'entry', 0, aligned: false)), isNull);
      expect(state.nextIndex, 0);
    },
  );
  test(
    'two new stationary poses and steps between anchors, no skipped exit',
    () {
      final state = build();
      expect(add(state, frame(1, 'exit', 0), 90), isNull);
      expect(add(state, frame(2, 'entry', 0)), isNull);
      expect(add(state, frame(3, 'entry', 0))?.viewId, 'entry');
      expect(add(state, frame(4, 'exit', 0), 90), isNull);
      expect(add(state, frame(5, 'exit', 1), 90), isNull);
      expect(add(state, frame(6, 'exit', 2), 90), isNull);
      final proof = add(state, frame(7, 'exit', 2), 90)!;
      expect(state.complete, true);
      expect(state.isFresh(proof, const Duration(seconds: 5)), false);
      expect(add(state, frame(8, 'exit', 2), 90), isNull);
      expect(add(state, frame(9, 'exit', 2), 90)?.viewId, 'exit');
    },
  );
  test('reverse independent and duplicate/invalidated frames cannot establish pose', () {
    final state = build(reverse: true);
    expect(add(state, frame(1, 'entry', 0)), isNull);
    final start = frame(2, 'backExit', 0);
    expect(add(state, start, 180), isNull);
    expect(add(state, start, 180), isNull);
    expect(add(state, frame(3, 'backExit', 0), 180), isNull);
    expect(add(state, frame(4, 'backExit', 0), 180)?.viewId, 'backExit');
    state.reset();
    expect(state.nextIndex, 0);
    expect(add(state, frame(5, 'backEntry', 2), 270), isNull);
  });
  test('impossible cadence and reset revoke traversal, not fake movement', () {
    final state = build();
    add(state, frame(1, 'entry', 0));
    expect(add(state, frame(2, 'entry', 0))?.viewId, 'entry');
    expect(add(state, frame(3, 'exit', 2000), 90), isNull);
    expect(state.nextIndex, 0);
    expect(add(state, frame(4, 'exit', 2000), 90), isNull);
    expect(add(state, frame(5, 'entry', 2000)), isNull);
    expect(add(state, frame(6, 'entry', 2000))?.viewId, 'entry');
    expect(add(state, frame(7, 'exit', 0), 90), isNull);
    expect(state.nextIndex, 0);
  });
}
