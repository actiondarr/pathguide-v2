// G1.7 H: reproducible offline engineering experiment only.
// No camera, file persistence of routes, network, new production policy or
// inference of physical position. Quality uses actual JPEG decoding. Ground
// truth and feature distances in the replay are deliberately constructed;
// they are NOT measurements of an independent walk or a model benchmark.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_navigation.dart';
import 'package:pathguide/route_memory/cross_floor_contract.dart';
import 'package:pathguide/route_memory/route_frame_quality.dart';
import 'package:pathguide/route_memory/route_localizer.dart';
import 'package:pathguide/route_memory/route_observation_source.dart';

// A deterministic 16×16 uniform (RGB 4,4,4) synthetic JPEG. Not user media.
const _darkJpeg =
    '/9j/4AAQSkZJRgABAQAASABIAAD/4QBMRXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAA6ABAAMAAAABAAEAAKACAAQAAAABAAAAEKADAAQAAAABAAAAEAAAAAD/7QA4UGhvdG9zaG9wIDMuMAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/8AAEQgAEAAQAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/bAEMAAgICAgICAwICAwUDAwMFBgUFBQUGCAYGBgYGCAoICAgICAgKCgoKCgoKCgwMDAwMDA4ODg4ODw8PDw8PDw8PD//bAEMBAgICBAQEBwQEBxALCQsQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEP/dAAQAAf/aAAwDAQACEQMRAD8A/A+iiigD/9k=';

class _Frame {
  _Frame(this.id, this.position, this.sequence, this.frame);

  final String id, position;
  final int sequence;
  final RouteKeyframe frame;
}

class _Window {
  const _Window(
    this.segment,
    this.start,
    this.end,
    this.approaches,
    this.manualId,
  );
  final String segment;
  final _Frame start, end;
  final List<_Frame> approaches;
  // Scripted companion's reviewed choice; null means missing/retake.
  final String? manualId;
}

class _Query {
  const _Query(this.frame, this.truthSegment, this.mockDistances);
  final _Frame frame;
  final String? truthSegment;
  final Map<String, double> mockDistances;
}

Future<bool> _eligible(_Frame frame, _Window window) async {
  final before = window.start.frame.observation;
  final after = window.end.frame.observation;
  final current = frame.frame.observation;
  // Window boundaries and identity remain explicitly reviewed by a companion.
  // Candidate-only policy: actual production frame-quality screen plus bounded
  // sequence/epoch and maximum existing replay age; no semantic position claim.
  if ([
    'routeId',
    'routeVersion',
    'session',
    'generation',
    'clockEpoch',
  ].any((key) => current[key] != before[key] || current[key] != after[key])) {
    return false;
  }
  if (frame.sequence <= window.start.sequence ||
      frame.sequence >= window.end.sequence ||
      (current['capturedHostSeconds'] as double) <=
          (before['capturedHostSeconds'] as double) ||
      (current['capturedHostSeconds'] as double) >=
          (after['capturedHostSeconds'] as double)) {
    return false;
  }
  final age = current['ageMs'] as int;
  if (age < 0 || age > MallNavigation.maximumFrameAge.inMilliseconds) {
    return false;
  }
  return RouteFrameQuality.usable(frame.frame);
}

Future<Map<String, _Frame>> _select(
  List<_Window> windows, {
  required bool automatic,
}) async {
  final selected = <String, _Frame>{};
  for (final window in windows) {
    // Deliberately first eligible (bounded deterministic candidate), not an
    // automatic landmark/turn detector. It never commits a segment.
    for (final frame in window.approaches) {
      if (!automatic && frame.id != window.manualId) continue;
      if (await _eligible(frame, window)) {
        selected[window.segment] = frame;
        break;
      }
    }
  }
  return selected;
}

Future<Map<String, Object?>> _replay(
  List<_Query> queries,
  Map<String, _Frame> references,
) async {
  final localizer = RouteLocalizer(
    routeId: 'synthetic-h',
    routeVersion: 1,
    landmarks: [
      for (final entry in references.entries)
        RouteLandmarkIdentity(entry.key, const FloorRef('fixture', 'g', 'G'), [
          entry.value.id,
        ]),
    ],
    elapsed: () => Duration.zero,
  );
  try {
    final counts = <String, int>{
      'correct': 0,
      'wrong': 0,
      'ambiguous': 0,
      'unknown': 0,
      'qualityRejected': 0,
      'falsePositive': 0,
    };
    final outcomes = <String, String>{};
    void count(String key) => counts.update(key, (value) => value + 1);
    for (final query in queries) {
      if (!await RouteFrameQuality.usable(query.frame.frame)) {
        count('qualityRejected');
        outcomes[query.frame.id] = 'qualityRejected';
        continue;
      }
      // Hand-authored distance matrix tests the unchanged decision gates;
      // raw JPEGs are only used by the actual RouteFrameQuality above.
      final distances = {
        for (final reference in references.values)
          reference.id: query.mockDistances[reference.id] ?? 12.0,
      };
      final (view, ambiguous) = MallNavigation.matchViews(
        distances,
        distances.keys,
      );
      final ticket = localizer.beginObservation(frameAge: Duration.zero);
      localizer.accept(
        ticket,
        [
          for (final entry in references.entries)
            RouteViewDistance(
              entry.key,
              entry.value.id,
              distances[entry.value.id]!,
            ),
        ],
        feature: RouteLocalizer.featureRevision,
        preprocess: RouteLocalizer.preprocessRevision,
      );
      if (ambiguous) {
        expect(localizer.result, RouteMatchState.ambiguous);
        count('ambiguous');
        outcomes[query.frame.id] = 'ambiguous';
      } else if (view == null) {
        expect(localizer.result, RouteMatchState.unknown);
        count('unknown');
        outcomes[query.frame.id] = 'unknown';
      } else {
        final segment = references.entries
            .singleWhere((entry) => entry.value.id == view)
            .key;
        expect(localizer.result, RouteMatchState.candidate);
        expect(localizer.candidateNodeId, segment);
        // An ambiguous/unconfirmed candidate never authorizes guidance or
        // confirms a floor or arrival.
        expect(localizer.actualNodeId, isNull);
        if (segment == query.truthSegment) {
          count('correct');
          outcomes[query.frame.id] = 'correct:$segment';
        } else {
          count('wrong');
          if (query.truthSegment == null) count('falsePositive');
          outcomes[query.frame.id] = 'wrong:$segment';
        }
      }
    }
    return {...counts, 'outcomes': outcomes};
  } finally {
    localizer.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('H same capture windows compare reviewed manual vs bounded quality-first suggestion; offline only', () async {
    final gridA = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
        .readAsBytesSync();
    final gridB = File(
      'test/fixtures/route_camera/synthetic-detail-grid-alt.jpg',
    ).readAsBytesSync();
    final dark = base64Decode(_darkJpeg);
    _Frame frame(
      String id,
      String position,
      int seq, {
      bool alternate = false,
      bool lowLight = false,
      bool oldEpoch = false,
      int age = 100,
      double? host,
    }) {
      final jpeg = lowLight
          ? dark
          : alternate
          ? gridB
          : gridA;
      return _Frame(
        id,
        position,
        seq,
        RouteKeyframe(
          Uint8List.fromList(jpeg),
          lowLight ? 16 : 64,
          lowLight ? 16 : 64,
          {
            'routeId': 'synthetic-h',
            'routeVersion': 1,
            'session': 'fixture',
            'generation': 1,
            'clockEpoch': oldEpoch ? 'old' : 'current',
            'sequence': seq,
            'capturedHostSeconds': host ?? seq.toDouble(),
            'ageMs': age,
          },
        ),
      );
    }

    final windows = [
      _Window('a', frame('a-start', 'a-start', 1), frame('a-end', 'a-end', 5), [
        frame('a-dark', 'a', 2, lowLight: true),
        frame('a-good', 'a', 3),
        frame('a-redundant', 'a', 4),
      ], 'a-good'),
      _Window(
        'b',
        frame('b-start', 'b-start', 6),
        frame('b-end', 'b-end', 10),
        [
          // Same corridor-like appearance at a wrong pose: quality is good but
          // it is NOT the intended landmark. Manual review corrects the choice.
          frame('b-wrong', 'a', 7),
          frame('b-good', 'b', 8, alternate: true),
          frame('b-redundant', 'b', 9, alternate: true),
        ],
        'b-good',
      ),
      _Window(
        'c',
        frame('c-start', 'c-start', 11),
        frame('c-end', 'c-end', 16),
        [
          frame('c-old-epoch', 'c', 12, oldEpoch: true),
          frame('c-stale', 'c', 13, age: 3000),
          frame('c-dark', 'c', 14, lowLight: true),
          frame('c-after-end', 'c', 15, host: 16.5),
        ],
        null,
      ),
      _Window(
        'd',
        frame('d-start', 'd-start', 17),
        frame('d-end', 'd-end', 21),
        [
          // Both physically within d, but the earlier view looks like b.
          frame('d-early', 'd', 18, alternate: true),
          frame('d-good', 'd', 19),
          frame('d-redundant', 'd', 20),
        ],
        'd-good',
      ),
    ];
    expect(
      await RouteFrameQuality.usable(windows.first.approaches.first.frame),
      isFalse,
    );
    expect(
      await RouteFrameQuality.usable(windows.first.approaches[1].frame),
      isTrue,
    );
    expect(
      await RouteFrameQuality.usable(windows[1].approaches[1].frame),
      isTrue,
    );
    final manual = await _select(windows, automatic: false);
    final auto = await _select(windows, automatic: true);
    expect(manual.values.map((f) => f.id), ['a-good', 'b-good', 'd-good']);
    expect(auto.values.map((f) => f.id), ['a-good', 'b-wrong', 'd-early']);
    expect(await _eligible(windows[2].approaches[0], windows[2]), isFalse);
    expect(await _eligible(windows[2].approaches[1], windows[2]), isFalse);
    expect(await _eligible(windows[2].approaches[2], windows[2]), isFalse);
    expect(await _eligible(windows[2].approaches[3], windows[2]), isFalse);

    final queries = [
      _Query(frame('qa', 'a', 22), 'a', {'a-good': 1, 'b-wrong': 1.5}),
      _Query(frame('qb', 'b', 23, alternate: true), 'b', {
        'b-good': 1,
        'd-early': 1.2,
      }),
      _Query(frame('qc', 'c', 24), 'c', {}),
      _Query(frame('qd', 'd', 25), 'd', {'d-good': 1}),
      _Query(frame('repeat-negative', 'unknown', 26), null, {
        'a-good': 1,
        'b-good': 1.4,
        'b-wrong': 1.3,
      }),
      _Query(frame('unknown-negative', 'unknown', 27), null, {}),
      _Query(frame('poor-query', 'unknown', 28, lowLight: true), null, {}),
    ];
    Map<String, Object?> selectionReport(Map<String, _Frame> selected) => {
      'proposedApproachImages': selected.length,
      'proposedCompleteWindowImagesIncludingReviewedBoundaries':
          3 * selected.length,
      'missingSegments': windows
          .where((w) => !selected.containsKey(w.segment))
          .map((w) => w.segment)
          .toList(),
      'wrongPoseSelections': selected.entries
          .where((e) => e.key != e.value.position)
          .map((e) => e.key)
          .toList(),
      'choices': {
        for (final entry in selected.entries) entry.key: entry.value.id,
      },
    };
    final manualReplay = await _replay(queries, manual);
    final autoReplay = await _replay(queries, auto);
    expect(manualReplay['correct'], 3);
    expect(manualReplay['wrong'], 0);
    expect(manualReplay['ambiguous'], 1);
    expect(autoReplay['correct'], 0);
    expect(autoReplay['wrong'], 1);
    expect(autoReplay['ambiguous'], 2);
    expect(manualReplay['falsePositive'], 0);
    expect(autoReplay['falsePositive'], 0);
    expect(manualReplay['unknown'], 2);
    expect(autoReplay['unknown'], 3);
    expect(manualReplay['qualityRejected'], 1);
    expect(autoReplay['qualityRejected'], 1);
    final rawApproaches = windows.fold<int>(
      0,
      (count, w) => count + w.approaches.length,
    );
    // Keep this machine-readable report in test output, not a separate plan.
    // Neither proposal is written to production route storage.
    // ignore: avoid_print
    print(
      'H_OFFLINE_EXPERIMENT ${jsonEncode({
        'fixtureOnly': true,
        'physicalAccuracyMeasured': false,
        'realFeatureDistancesMeasured': false,
        'windows': windows.length,
        'rawCaptureFrames': rawApproaches + 2 * windows.length,
        'rawApproachCandidates': rawApproaches,
        'reviewedBoundaryFrames': 2 * windows.length,
        'replayQueryFrames': queries.length,
        'thresholdsUnchanged': true,
        'manual': {...selectionReport(manual), 'replay': manualReplay},
        'automaticSuggestion': {...selectionReport(auto), 'replay': autoReplay},
      })}',
    );
  });
}
