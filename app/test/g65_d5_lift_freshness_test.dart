import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_navigation.dart';
import 'package:pathguide/mall/mall_map.dart';

import 'g111_multi_lift_engine_test.dart' show graph, Walk;

Duration _ms(int value) => Duration(milliseconds: value);

// Exact reproduction of Core63 C2's real engine. Only synthetic distances,
// times and floor text enter the existing MallNavigation. No shadow matcher.
void _frame(
  MallNavigation nav,
  int sequence,
  int capture,
  int decision, {
  String view = 'vExitA',
  List<String> words = const [],
  int steps = 6,
  double? sample,
}) {
  nav.observe(
    MallObservation(
      sequence: sequence,
      capturedAt: _ms(capture),
      walkingSteps: steps,
      stationarySample: sample ?? sequence.toDouble() + 6,
      alignedEntranceView: view,
      text: words,
      distances: {
        for (final ref in nav.referenceIds) ref: ref == view ? 2 : 20,
      },
    ),
    now: _ms(decision),
  );
}

void _waiting(MallNavigation nav) {
  expect(nav.checkingLift, isTrue);
  expect(nav.liftGroup, 'A');
  expect(nav.liftTargetFloorId, 'one');
  expect(nav.anchorId, 'walkG');
  expect(nav.shopId, 'shop3');
  expect(nav.cue.kind, MallCueKind.checkExit);
  expect(nav.cue.direction, isNull);
}

void _accepted(MallNavigation nav) {
  expect(nav.checkingLift, isFalse);
  expect(nav.anchorId, 'exitA');
  expect(nav.shopId, 'shop3');
  expect(nav.cue.kind, MallCueKind.turn);
  expect(nav.cue.direction, MallDirection.right);
}

void main() {
  test('D5 C2 exact 2000ms inclusive boundary confirms fresh floor proof', () {
    final nav = (Walk(graph(), strict: true)..firstLift()).nav;
    _frame(nav, 5, 2500, 2500, words: ['L1']);
    _waiting(nav);
    _frame(nav, 6, 4000, 4500);
    _accepted(nav);
  });

  test('D5 C2 exact 2001ms is rejected; only a new fresh pair with a new sign recovers', () {
    final nav = (Walk(graph(), strict: true)..firstLift()).nav;
    _frame(nav, 5, 2500, 2500, words: ['L1']);
    _waiting(nav);
    _frame(nav, 6, 4000, 4501);
    // OLD Build63 fails here: it issued a turn on this exact input.
    _waiting(nav);
    _frame(nav, 7, 4800, 4800);
    _waiting(nav); // Neither current frame has a new floor sign.
    _frame(nav, 8, 5200, 5300, words: ['L1']);
    _accepted(nav);
  });

  test(
    'D5 current picture stale, repeated sequence or future time cannot vote',
    () {
      final nav = (Walk(graph(), strict: true)..firstLift()).nav;
      _frame(nav, 5, 2500, 2500, words: ['L1']);
      _waiting(nav);
      _frame(nav, 5, 2900, 2900, words: ['L1']);
      _waiting(nav);
      _frame(nav, 6, 3200, 3100, words: ['L1']);
      _waiting(nav);
      _frame(nav, 7, 3300, 5301, words: ['L1']);
      _waiting(nav);
      // An invalid input is never itself accepted as a second vote.
      _frame(nav, 8, 5400, 5400);
      _waiting(nav);
      _frame(nav, 9, 5800, 5800, words: ['L1']);
      _accepted(nav);
    },
  );

  test('D5 camera interruption cancels the old floor vote; retain destination and lift', () {
    final nav = (Walk(graph(), strict: true)..firstLift()).nav;
    _frame(nav, 5, 2500, 2500, words: ['L1']);
    _waiting(nav);
    // The old frame is still <2s old. This demonstrates session invalidation
    // separately from the time-boundary repair.
    nav.cameraPaused();
    expect(nav.cue.kind, MallCueKind.cameraPaused);
    expect(nav.cue.direction, isNull);
    nav.seekPosition(restartCamera: true, now: _ms(2600));
    _waiting(nav);
    _frame(nav, 99, 2550, 2700, words: ['L1']);
    _waiting(nav);
    _frame(nav, 1, 2800, 2800);
    _waiting(nav);
    _frame(nav, 2, 3200, 3200, words: ['L1']);
    _accepted(nav);
  });

  test('D5 changed passage resets a valid but unfinished lift witness', () {
    final nav = (Walk(graph(), strict: true)..firstLift()).nav;
    _frame(nav, 5, 2500, 2500, words: ['L1']);
    _waiting(nav);
    nav.updatePassages(
      nav.effectiveMap.withPassageStatus('altShop', blocked: true),
      now: _ms(2600),
    );
    _waiting(nav); // A is still the only relevant lift.
    _frame(nav, 6, 2550, 2700, words: ['L1']);
    _waiting(nav);
    _frame(nav, 7, 2800, 2800);
    _waiting(nav); // No old witness borrowed after the closure.
    _frame(nav, 8, 3200, 3300, words: ['L1']);
    _accepted(nav);
  });

  test('D5 expired earlier sign, wrong floor and wrong exit never authorize the turn', () {
    final nav = (Walk(graph(), strict: true)..firstLift()).nav;
    _frame(nav, 5, 2500, 2500, words: ['L1']);
    _waiting(nav);
    _frame(nav, 6, 4000, 4501, words: ['L3']);
    _waiting(nav);
    // The next frame matches another floor's lift exit even though OCR
    // happens to resemble the requested floor. Neither evidence is reusable.
    _frame(nav, 7, 4600, 4600, view: 'vExitB', words: ['L1']);
    _waiting(nav);
    _frame(nav, 8, 4900, 4900);
    _waiting(nav);
    _frame(nav, 9, 5300, 5400, words: ['L1']);
    _accepted(nav);
  });

  test('D5 a different graph cannot complete a pending lift', () {
    final nav = (Walk(graph(), strict: true)..firstLift()).nav;
    _frame(nav, 5, 2500, 2500, words: ['L1']);
    nav.updatePassages(graph(direct: true), now: _ms(2600));
    expect(nav.cue.kind, MallCueKind.cameraPaused);
    expect(nav.cue.direction, isNull);
    _frame(nav, 6, 2800, 2800, words: ['L1']);
    _frame(nav, 7, 3200, 3200, words: ['L1']);
    expect(nav.cue.kind, MallCueKind.cameraPaused);
    expect(nav.shopId, 'shop3');
    expect(nav.checkingLift, isTrue);
    expect(nav.cue.direction, isNull);
  });
}
