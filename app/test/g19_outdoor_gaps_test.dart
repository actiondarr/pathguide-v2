import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_recorder.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_page_state.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';

import 'outdoor_route_fixtures.dart';

void main() {
  test('gap without enough actual path is retained and not mislabelled as all gaps unusable', () {
    final track = OutdoorTrack(
      segments: [
        [OutdoorPoint(metres(0, 0), at(0), 3, 0)],
        [OutdoorPoint(metres(20, 0), at(20), 3, 0)],
      ],
      marks: const [],
      speeds: const [],
      elapsed: elapsed(21),
      hasGap: true,
      atCapacity: false,
    );
    expect(track.replayable, isFalse);
    expect(outdoorTrackLabel(track, false), contains('已保留記錄'));
    expect(outdoorTrackLabel(track, true), contains('not yet enough verified'));
    expect(() => OutdoorReplay(track), throwsArgumentError);
  });

  test('isolated poor GPS fixes are not permanent gaps when short recovery is bounded', () {
    final recorder = OutdoorRecorder();
    void observe(int t, int x, {double accuracy = 3}) =>
        recorder.fix(fix(t, x, 0, accuracy: accuracy), elapsed(t), at(t));
    observe(0, 0);
    observe(2, 5);
    observe(4, 10);
    observe(5, 11, accuracy: 22);
    expect(recorder.state, OutdoorRecordingState.weak);
    expect(recorder.hasGap, isFalse);
    expect(recorder.makeMark(OutdoorMarkKind.turnLeft, elapsed(5)), isNull);
    observe(6, 12, accuracy: 19);
    observe(7, 14);
    expect(recorder.state, OutdoorRecordingState.recording);
    expect(recorder.hasGap, isFalse);
    for (final (t, x) in [(9, 18), (11, 23), (13, 28), (15, 33)]) {
      observe(t, x);
    }
    final track = recorder.finish(elapsed(16));
    expect(track.segments, hasLength(1));
    expect(track.hasGap, isFalse);
    expect(track.draftReason, isNull);
  });

  test(
    'large unknown displacement is split even when the next fix recovers',
    () {
      final r = OutdoorRecorder();
      void observe(int t, int x, {double accuracy = 3}) =>
          r.fix(fix(t, x, 0, accuracy: accuracy), elapsed(t), at(t));
      observe(0, 0);
      observe(3, 6);
      observe(6, 12);
      observe(7, 13, accuracy: 20);
      observe(12, 25);
      expect(r.hasGap, isTrue);
      expect(r.recordedSegments, hasLength(2));
      final track = r.finish(elapsed(12));
      expect(track.draftReason, OutdoorDraftReason.gap);
      expect(track.distance, lessThan(25));
    },
  );

  test('temporary location service error can recover without splitting; denied permission cannot', () {
    final r = OutdoorRecorder();
    r.fix(fix(0, 0, 0), elapsed(0), at(0));
    r.unavailable(permission: false);
    expect(r.currentPosition, isNull);
    expect(r.hasGap, isFalse);
    r.fix(fix(3, 4, 0), elapsed(3), at(3));
    expect(r.state, OutdoorRecordingState.recording);
    expect(r.hasGap, isFalse);
    r.unavailable(permission: true);
    expect(r.state, OutdoorRecordingState.permission);
    expect(r.hasGap, isTrue);
  });

  test('a recording ending on unresolved weak evidence retains the gap', () {
    final r = OutdoorRecorder();
    r.fix(fix(0, 0, 0), elapsed(0), at(0));
    r.fix(fix(2, 2, 0, accuracy: 20), elapsed(2), at(2));
    expect(r.hasGap, isFalse);
    expect(r.finish(elapsed(2)).hasGap, isTrue);
  });

  test(
    'silence beyond the accepted sampling limit is announced before finish',
    () {
      final r = OutdoorRecorder();
      r.fix(fix(0, 0, 0), elapsed(0), at(0));
      r.fix(fix(3, 6, 0), elapsed(3), at(3));
      r.fix(fix(6, 12, 0), elapsed(6), at(6));
      r.tick(elapsed(14));
      expect(r.hasGap, isFalse);
      r.tick(elapsed(15));
      expect(r.state, OutdoorRecordingState.weak);
      expect(r.hasGap, isTrue);
    },
  );

  test('weak observation during a plausible sharp turn stays separated', () {
    final r = OutdoorRecorder();
    r.fix(fix(0, 0, 0), elapsed(0), at(0));
    r.fix(fix(2, 5, 0), elapsed(2), at(2));
    r.fix(fix(3, 5, 0, accuracy: 21), elapsed(3), at(3));
    r.fix(fix(5, 5, 5), elapsed(5), at(5));
    expect(r.hasGap, isTrue);
    expect(r.recordedSegments, hasLength(2));
  });

  OutdoorTrack partial({
    bool overlapping = false,
    double endpointAccuracy = 3,
    double finalAccuracy = 3,
  }) {
    final a = [
      OutdoorPoint(metres(0, 0), at(0), 3, 1.4),
      OutdoorPoint(metres(15, 0), at(5), 3, 1.4),
      OutdoorPoint(metres(30, 0), at(10), endpointAccuracy, 1.4),
    ];
    final origin = overlapping ? 20 : 60;
    final b = [
      OutdoorPoint(metres(origin, 0), at(20), 3, 1.4),
      OutdoorPoint(metres(origin + 15, 0), at(25), 3, 1.4),
      OutdoorPoint(metres(origin + 30, 0), at(30), finalAccuracy, 1.4),
    ];
    return OutdoorTrack(
      segments: [a, b],
      marks: [
        OutdoorMark(
          kind: OutdoorMarkKind.junction,
          point: b[1],
          segment: 1,
          pointIndex: 1,
        ),
      ],
      speeds: const [],
      elapsed: elapsed(30),
      hasGap: true,
      atCapacity: false,
    );
  }

  test(
    'partial tracks retain serialized gaps and only replay recorded segments',
    () {
      final track = OutdoorTrack.fromMap(partial().toMap());
      expect(track.draftReason, OutdoorDraftReason.gap);
      expect(track.partiallyReplayable, isTrue);
      expect(track.replayableSegmentIndices, [0, 1]);
      final replay = OutdoorReplay(track);
      void walk(int t, int x, {double speed = 1.4}) => replay.fix(
        fix(t, x, 0, course: 90, courseAccuracy: 4, speed: speed),
        elapsed(t),
        at(t),
      );
      walk(0, 0, speed: 0);
      walk(1, 2); // independent post-start measured course
      walk(3, 6);
      expect(replay.positionMatched, isTrue);
      walk(6, 12);
      walk(9, 20);
      walk(12, 25);
      expect(replay.canConfirmEnd, isFalse);
      walk(15, 29);
      expect(replay.state, OutdoorReplayState.gap);
      expect(replay.currentRecordedSegment, 1);
      expect(replay.geometry.points.first, track.segments[1].first.coordinate);
      expect(replay.nextTurn, isNull);
      expect(replay.nextLandmark, isNull);
      expect(replay.takeNewMarks(), isEmpty);
      expect(replay.confirmEnd(elapsed(15)), isFalse);
      walk(18, 42);
      walk(21, 50);
      expect(replay.state, OutdoorReplayState.gap);
      expect(replay.positionMatched, isFalse);
      walk(24, 60, speed: 0);
      walk(25, 62);
      expect(replay.inGap, isTrue);
      walk(27, 66);
      expect(replay.inGap, isFalse);
      expect(replay.positionMatched, isTrue);
      walk(30, 76);
      expect(replay.takeNewMarks().single.segment, 1);
      walk(33, 84);
      walk(36, 89);
      expect(replay.canConfirmEnd, isTrue);
      expect(replay.partial, isTrue);
      expect(replay.confirmEnd(elapsed(36)), isTrue);
    },
  );

  for (final accuracy in [10.0, 12.0, 15.0]) {
    test(
      'recorded internal endpoint ${accuracy}m safely transitions; final arrival still strict',
      () {
        final replay = OutdoorReplay(
          partial(endpointAccuracy: accuracy, finalAccuracy: 12),
        );
        void walk(int t, int x, {double accuracy = 3}) => replay.fix(
          fix(t, x, 0, course: 90, courseAccuracy: 4, accuracy: accuracy),
          elapsed(t),
          at(t),
        );
        walk(0, 0);
        walk(3, 6);
        walk(6, 12);
        walk(9, 20);
        walk(12, 25);
        expect(replay.currentRecordedSegment, 0);
        // An imprecise live fix resets boundary evidence. Two new precise
        // matched fixes are required before a gap, never a final arrival.
        walk(13, 26, accuracy: 9);
        walk(15, 29);
        expect(replay.currentRecordedSegment, 0);
        walk(18, 30);
        expect(replay.state, OutdoorReplayState.gap);
        expect(replay.currentRecordedSegment, 1);
        expect(replay.positionMatched, isFalse);
        expect(replay.nextTurn, isNull);
        expect(replay.confirmEnd(elapsed(18)), isFalse);
        walk(21, 42);
        walk(24, 60);
        walk(27, 66);
        expect(replay.positionMatched, isTrue);
        walk(30, 76);
        walk(33, 84);
        walk(36, 89);
        walk(39, 90);
        expect(replay.canConfirmEnd, isFalse);
      },
    );
  }

  test('crossing recorded segments cannot silently advance the replay', () {
    final replay = OutdoorReplay(partial(overlapping: true));
    void walk(int t, int x) => replay.fix(
      fix(t, x, 0, course: 90, courseAccuracy: 4),
      elapsed(t),
      at(t),
    );
    walk(0, 0);
    walk(3, 6);
    walk(6, 12);
    walk(9, 20);
    walk(12, 25);
    expect(replay.state, OutdoorReplayState.nearEnd);
    expect(replay.canConfirmEnd, isFalse);
    walk(15, 29);
    expect(replay.state, OutdoorReplayState.gap);
    walk(18, 20);
    walk(21, 26);
    expect(replay.inGap, isTrue);
    expect(replay.nextTurn, isNull);
    expect(replay.nearbyMarks, isEmpty);
  });
}
