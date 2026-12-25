import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_navigation.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/route_memory/route_observation_source.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show tapLabel, waitFor;
import 'route_camera_fixture.dart';
import 'support/mall_fixture.dart';

MallCapture candidate(
  String id,
  int sequence, {
  String session = 'mall-test',
  int viewEpoch = 1,
  String health = 'clear',
  Map<String, Object?> override = const {},
}) {
  final original = mallCapture(id, sequence, session: session);
  return MallCapture(
    RouteKeyframe(
      original.frame.bytes,
      original.frame.width,
      original.frame.height,
      {
        ...original.frame.observation,
        'viewEpoch': viewEpoch,
        'cameraHealth': health,
        'ageMs': 40.0,
        'nativeNowHostSeconds': sequence + .04,
        ...override,
      },
    ),
    original.analysis,
    capturedAt: DateTime.utc(2026, 12, 26, 0, 0, sequence),
  );
}

MallRecording draft(
  String id, {
  MallSavedMap? existing,
  MallFloor floor = const MallFloor('g', 'G'),
}) => MallRecording(
  id: id,
  name: 'Synthetic mall',
  floor: floor,
  existing: existing,
);

RouteDocument document(MallRecording recording) => RouteDocument(
  id: recording.id,
  name: recording.name,
  buildingId: recording.id,
  nodes: const [],
  edges: const [],
  source: RouteContentSource.mall,
  mall: recording.build(),
  views: recording.views.toList(),
  featureRevision: 'vision-featureprint-v1',
  preprocessRevision: 'upright-jpeg-v1',
);

Map<String, dynamic> cloneDocument(RouteDocument source) =>
    (jsonDecode(jsonEncode(source.toMap())) as Map<String, dynamic>);

MallSegment appendSelected(MallRecording d, int startSequence) {
  d.beginSegment(MallDirection.straight);
  d.recordSelectedApproaches(
    candidate(d.id, startSequence + 2),
    intermediate: [
      candidate(d.id, startSequence),
      candidate(d.id, startSequence + 1),
    ],
  );
  return d.finishSegment(
    name: 'Destination',
    capture: candidate(d.id, startSequence + 3, viewEpoch: 2),
    door: const MallDoorDetails(name: 'Shop', side: MallSide.right),
  );
}

// UI error injection only. The real encrypted physical-cap failure/old active
// version is independently tested below using the genuine store.
class CapacityBoundary implements MallStore {
  int writes = 0;
  @override
  Future<MallSavedMap> saveRecording(MallRecording draft) async {
    writes++;
    throw const RouteStoreFailure(RouteProblem.capacity);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('legacy format and independent manual retake remain compatible', () {
    final original = MallFork().recording;
    final before = document(original).toMap();
    final roundTrip = RouteDocument.fromMap(cloneDocument(document(original)));
    expect(roundTrip.toMap(), before);
    expect(jsonEncode(roundTrip.toMap()), jsonEncode(before));
    for (final e in roundTrip.mall!.segments.values) {
      expect(e.intermediateViewIds, isEmpty);
      expect(e.toMap().containsKey('intermediateViews'), isFalse);
    }
    final edge = original.build().segments.values.first;
    original.replaceReference(
      edge.approachViewId,
      mallCapture(original.id, 60, session: 'manual-retake'),
    );
    expect(
      document(original).mall!.segments[edge.id]!.intermediateViewIds,
      isEmpty,
    );
  });

  test('ordered candidate approval is pending until finish; graph anchors and ownership preserved', () {
    final d = draft('ordered');
    final start = d.recordStart(
      name: 'Start',
      facing: 'Ahead',
      capture: mallCapture(d.id, 1),
    );
    d.beginSegment(MallDirection.straight);
    final selection = [candidate(d.id, 2), candidate(d.id, 3, viewEpoch: 2)];
    d.recordSelectedApproaches(
      candidate(d.id, 4, viewEpoch: 2),
      intermediate: selection,
    );
    final originalImage = List<int>.of(selection.first.frame.bytes);
    final originalSha = selection.first.analysis.imageSha;
    selection.first.frame.bytes[0] = 0; // The approved copy must not change.
    selection.clear(); // input list must not mutate approved pending evidence.
    expect(d.views.length, 1);
    expect(d.media.length, 2);
    final edge = d.finishSegment(
      name: 'Arrive',
      capture: candidate(d.id, 5, viewEpoch: 2),
    );
    expect(edge.intermediateViewIds, hasLength(2));
    expect(() => edge.intermediateViewIds.clear(), throwsUnsupportedError);
    final stored = document(d);
    final map = stored.mall!;
    expect(map.anchorView(edge.id), edge.endViewId);
    expect(map.anchorView(start.id), start.viewId);
    expect(map.startingApproaches, containsAll([start.id, edge.id]));
    expect(
      map.startingApproaches,
      isNot(contains(edge.intermediateViewIds.first)),
    );
    expect(map.localizationViews('g'), [
      start.viewId,
      ...edge.intermediateViewIds,
      edge.approachViewId,
      edge.endViewId,
    ]);
    final views = {for (final v in stored.views) v.viewId: v};
    expect(views[edge.intermediateViewIds.first]!.imageSha, originalSha);
    expect(d.media[originalSha], originalImage);
    expect(
      edge.orderedViewIds.map((id) => views[id]!.observation['sequence']),
      [2, 3, 4, 5],
    );
    for (final id in edge.orderedViewIds) {
      expect(views[id]!.nodeId, edge.id);
      expect(map.viewOwners[id], edge.id);
    }
    expect(
      map
          .withPassageStatus(edge.id, blocked: true)
          .segments[edge.id]!
          .intermediateViewIds,
      edge.intermediateViewIds,
    );
    expect(
      RouteDocument.fromMap(cloneDocument(stored)).toMap(),
      stored.toMap(),
    );
    expect(
      () => d.replaceReference(
        edge.approachViewId,
        mallCapture(d.id, 6, session: 'other'),
      ),
      throwsFormatException,
    );
  });

  test('actual navigation never promotes intermediate match into start or arrival proof', () {
    final d = draft('not-endpoint');
    final start = d.recordStart(
      name: 'Start',
      facing: 'Ahead',
      capture: mallCapture(d.id, 1),
    );
    final edge = appendSelected(d, 2);
    final map = d.build();
    final nav = MallNavigation(
      map,
      startId: start.id,
      shopId: map.shops.values.single.id,
    );
    expect(nav.referenceIds, containsAll(edge.intermediateViewIds));
    var sequence = 0;
    void see(String view, int steps, {bool stationary = false}) {
      final now = Duration(seconds: ++sequence);
      nav.observe(
        MallObservation(
          sequence: sequence,
          capturedAt: now,
          walkingSteps: steps,
          stationarySample: stationary ? sequence.toDouble() : null,
          alignedEntranceView: stationary ? view : null,
          distances: {
            for (final id in nav.referenceIds) id: id == view ? 2 : 20,
          },
        ),
        now: now,
      );
    }

    for (final view in edge.intermediateViewIds) {
      see(view, 0, stationary: true);
      see(view, 0, stationary: true);
      expect(nav.confirmedStart, isFalse);
      expect(nav.cue.kind, isNot(MallCueKind.arrived));
    }
    see(start.viewId, 0);
    see(start.viewId, 0);
    expect(nav.confirmedStart, isTrue);
    see(edge.intermediateViewIds.first, 3);
    see(edge.intermediateViewIds.last, 6);
    // Even matching the real terminal twice with stationary alignment must
    // not use earlier references as an approach or authorize arrival.
    see(edge.endViewId, 9, stationary: true);
    see(edge.endViewId, 9, stationary: true);
    expect(nav.lastConfirmed?.id, start.nodeId);
    expect(nav.cue.kind, isNot(MallCueKind.arrived));
    expect(nav.cue.direction, isNull);
  });

  test('unsafe selected groups fail without changing accepted pending approach; cancel and interruption never attach media', () {
    final d = draft('invalid-groups');
    d.recordStart(
      name: 'Start',
      facing: 'Ahead',
      capture: mallCapture(d.id, 1),
    );
    d.beginSegment(MallDirection.straight);
    d.recordApproach(mallCapture(d.id, 8));
    for (final extras in [
      [candidate(d.id, 3), candidate(d.id, 2)],
      [candidate(d.id, 2), candidate(d.id, 2)],
      [candidate(d.id, 2, session: 'wrong')],
      [candidate('wrong-route', 2)],
      [candidate(d.id, 2, viewEpoch: 7)],
      [candidate(d.id, 2, health: 'shake')],
      [
        candidate(d.id, 2, override: {'ageMs': 2000.0}),
      ],
      [
        candidate(d.id, 2, override: {'capturedHostSeconds': 99.0}),
      ],
      [candidate(d.id, 2), candidate(d.id, 3), candidate(d.id, 4)],
      [candidate(d.id, 1)],
    ]) {
      expect(
        () => d.recordSelectedApproaches(
          candidate(d.id, 5),
          intermediate: extras,
        ),
        throwsFormatException,
      );
      expect(d.views.length, 1);
      expect(d.hasApproach, isTrue);
    }
    final edge = d.finishSegment(name: 'End', capture: mallCapture(d.id, 9));
    expect(edge.intermediateViewIds, isEmpty);
    d.beginSegment(MallDirection.straight);
    d.recordSelectedApproaches(
      candidate(d.id, 12),
      intermediate: [candidate(d.id, 11)],
    );
    final views = d.views.length, media = d.media.length;
    d.interruptCapture();
    expect(d.hasApproach, isFalse);
    expect(d.views.length, views);
    expect(d.media.length, media);
    expect(d.build().segments.length, 1);
  });

  test('interrupted endpoint rejects selected group; manual replacement and retry do not fabricate data', () {
    final d = draft('endpoint-retry');
    d.recordStart(
      name: 'Start',
      facing: 'Ahead',
      capture: mallCapture(d.id, 1),
    );
    d.beginSegment(MallDirection.straight);
    d.recordSelectedApproaches(
      candidate(d.id, 4),
      intermediate: [candidate(d.id, 2), candidate(d.id, 3)],
    );
    final original = d.views.toList();
    expect(
      () => d.finishSegment(
        name: 'End',
        capture: candidate(d.id, 5, session: 'other'),
      ),
      throwsFormatException,
    );
    expect(d.views, original);
    d.recordApproach(mallCapture(d.id, 6, session: 'other'));
    final edge = d.finishSegment(
      name: 'End',
      capture: mallCapture(d.id, 7, session: 'other'),
    );
    expect(edge.intermediateViewIds, isEmpty);
    expect(d.views.length, 3);
  });

  test('persisted ordered metadata rejects wrong order, owner, missing/new duplicate and provenance while original legacy version remains untouched', () {
    final d = draft('tamper');
    d.recordStart(
      name: 'Start',
      facing: 'Ahead',
      capture: mallCapture(d.id, 1),
    );
    final edge = appendSelected(d, 2);
    final doc = document(d);
    final id = edge.intermediateViewIds.first;
    for (final mutate in <void Function(Map<String, dynamic>)>[
      (map) {
        final data = (map['mall']['segments'] as List).single as Map;
        data['intermediateViews'] = [...edge.intermediateViewIds.reversed];
      },
      (map) {
        final data = (map['mall']['segments'] as List).single as Map;
        data['intermediateViews'] = [edge.approachViewId];
      },
      (map) => (map['views'] as List).removeWhere((v) => v['viewId'] == id),
      (map) => (map['views'] as List).firstWhere(
        (v) => v['viewId'] == id,
      )['nodeId'] = 'wrong',
      (map) => (map['views'] as List).firstWhere(
        (v) => v['viewId'] == id,
      )['observation']['sequence'] = 100,
      (map) => (map['views'] as List).firstWhere(
        (v) => v['viewId'] == id,
      )['observation']['session'] = 'other',
      (map) => (map['views'] as List).firstWhere(
        (v) => v['viewId'] == id,
      )['observation']['cameraHealth'] = 'shake',
    ]) {
      final invalid = cloneDocument(doc);
      mutate(invalid);
      expect(() => RouteDocument.fromMap(invalid), throwsA(anything));
    }
    expect(RouteDocument.fromMap(cloneDocument(doc)).toMap(), doc.toMap());
  });

  test('floor count 64, mall 128, capacity rejects optional group before endpoint reservation changes; legacy encrypted version reopens', () async {
    final root = await Directory.systemTemp.createTemp('m2-capacity-');
    addTearDown(() => root.delete(recursive: true));
    final vault = TestVault();
    final store = await MallStore.open(root: root, vault: vault);
    final a = draft('capacity');
    for (var i = 1; i <= 62; i++) {
      a.recordStart(
        name: 'Point $i',
        facing: 'Ahead',
        capture: mallCapture(a.id, i),
      );
    }
    expect(a.remainingViews, 2);
    a.beginSegment(MallDirection.straight);
    expect(
      () => a.recordSelectedApproaches(
        candidate(a.id, 64),
        intermediate: [candidate(a.id, 63)],
      ),
      throwsFormatException,
    );
    expect(a.hasApproach, isFalse);
    a.recordApproach(mallCapture(a.id, 63));
    a.finishSegment(name: 'End', capture: mallCapture(a.id, 64));
    expect(a.remainingViews, 0);
    final old = await store.saveRecording(a);
    final b = draft(a.id, existing: old, floor: const MallFloor('one', '1/F'));
    expect(b.remainingViews, 64);
    for (var i = 65; i <= 128; i++) {
      b.recordStart(
        name: 'Point $i',
        facing: 'Ahead',
        capture: mallCapture(a.id, i),
      );
    }
    expect(b.remainingViews, 0);
    expect(
      () => b.recordStart(
        name: 'Extra',
        facing: 'Ahead',
        capture: mallCapture(a.id, 129),
      ),
      throwsFormatException,
    );
    final saved = await store.saveRecording(b);
    final reopened = await MallStore.open(root: root, vault: vault);
    final latest = await reopened.readCurrent(a.id);
    expect(latest.views.length, 128);
    expect(latest.map.localizationViews('g').length, 64);
    expect(latest.map.localizationViews('one').length, 64);
    expect(latest.media.length, 256);
    expect(latest.map.toMap(), saved.map.toMap());
    // A malformed directly imported graph must be rejected even if no
    // recording-capacity check was involved.
    final overFloor = jsonDecode(jsonEncode(latest.map.toMap())) as Map;
    final moved = (overFloor['nodes'] as List).firstWhere(
      (n) => n['floor'] == 'one',
    );
    moved['floor'] = 'g';
    expect(
      () => MallMap.fromMap(a.id, a.name, overFloor),
      throwsFormatException,
    );
    final overTotal = jsonDecode(jsonEncode(latest.map.toMap())) as Map;
    (overTotal['floors'] as List).add({'id': 'two', 'label': '2/F'});
    (overTotal['nodes'] as List).add({
      'id': 'extra-node',
      'floor': 'two',
      'name': 'Extra',
    });
    (overTotal['starts'] as List).add({
      'id': 'extra-start',
      'node': 'extra-node',
      'facing': 'Ahead',
      'view': 'extra-view',
    });
    expect(
      () => MallMap.fromMap(a.id, a.name, overTotal),
      throwsFormatException,
    );
    final low = await EncryptedRouteStore.open(
      root: root,
      vault: vault,
      mall: true,
    );
    final previous = await low.read(a.id, version: old.version);
    expect(previous.document.views.length, 64);
    expect(previous.document.mall!.toMap(), old.map.toMap());
    final c = draft(
      a.id,
      existing: latest,
      floor: const MallFloor('two', '2/F'),
    );
    expect(c.remainingViews, 0);
    expect(
      () => c.recordStart(
        name: 'Extra floor',
        facing: 'Ahead',
        capture: mallCapture(a.id, 130),
      ),
      throwsFormatException,
    );
  });

  test('mall-only storage defaults and historical physical capacity failure retain the old active version', () async {
    final root = await Directory.systemTemp.createTemp('m2-physical-');
    addTearDown(() => root.delete(recursive: true));
    final vault = TestVault();
    final normal = await EncryptedRouteStore.open(root: root, vault: vault);
    final outdoor = await EncryptedRouteStore.open(
      root: root,
      vault: vault,
      outdoor: true,
    );
    final mall = await EncryptedRouteStore.open(
      root: root,
      vault: vault,
      mall: true,
    );
    expect(normal.limits.viewsPerRoute, 64);
    expect(outdoor.limits.viewsPerRoute, 64);
    expect(mall.limits.viewsPerRoute, 128);
    expect(mall.limits.routeBytes, 64 * 1024 * 1024);
    expect(mall.limits.libraryBytes, 256 * 1024 * 1024);
    expect(mall.limits.documentBytes, 256 * 1024);
    expect(mall.limits.versionsPerRoute, 8);
    final a = draft('physical');
    a.recordStart(
      name: 'Start',
      facing: 'Ahead',
      capture: mallCapture(a.id, 1),
    );
    final edge = appendSelected(a, 2);
    final store = await MallStore.open(root: root, vault: vault);
    final old = await store.saveRecording(a);
    final b = draft(a.id, existing: old);
    b.continueFrom(edge.id);
    b.beginSegment(MallDirection.straight);
    b.recordApproach(mallCapture(a.id, 6));
    b.finishSegment(name: 'Another end', capture: mallCapture(a.id, 7));
    final limited = await EncryptedRouteStore.open(
      root: root,
      vault: vault,
      mall: true,
      limits: const RouteStoreLimits(routeBytes: 1, viewsPerRoute: 128),
    );
    await expectLater(
      limited.save(
        document(b),
        token: limited.capture(b.id),
        expectedRevision: old.revision,
        activate: true,
        media: b.media,
      ),
      throwsA(
        isA<RouteStoreFailure>().having(
          (e) => e.problem,
          'problem',
          RouteProblem.capacity,
        ),
      ),
    );
    final reopened = await store.readCurrent(a.id);
    expect(reopened.version, old.version);
    expect(reopened.map.toMap(), old.map.toMap());
    expect(
      reopened.views.map((v) => v.toMap()),
      old.views.map((v) => v.toMap()),
    );
  });

  testWidgets(
    'real review requires explicit consent before removing only new optional refs on capacity error',
    (t) async {
      final native = RouteNativeFixture()..attach();
      addTearDown(native.detach);
      final d = draft('ui-capacity');
      d.recordStart(
        name: 'Start',
        facing: 'Ahead',
        capture: mallCapture(d.id, 1),
      );
      final edge = appendSelected(d, 2);
      final store = CapacityBoundary();
      final settings = AppSettings.memory();
      addTearDown(settings.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: MallRecordPage(
            settings: settings,
            store: store,
            recording: d,
            previewBuilder: (_) => const SizedBox(),
          ),
        ),
      );
      await tapLabel(t, '完成錄製，檢查路線');
      await waitFor(t, find.byType(MallTopologyPage));
      expect(store.writes, 0);
      expect(
        t.widget<MallTopologyPage>(find.byType(MallTopologyPage)).unsaved,
        isTrue,
      );
      await t.tap(find.byKey(const ValueKey('mall-topology-return-review')));
      await t.pumpAndSettle();
      await waitFor(t, find.text('儲存路線'));
      expect(store.writes, 0);
      // Saving deliberately keeps its busy indicator running under the
      // explicit capacity dialog. Do not pumpAndSettle until dismissal.
      Future<void> waitDialog() async {
        final dialog = find.widgetWithText(AlertDialog, '路網儲存上限');
        for (var i = 0; i < 40 && dialog.evaluate().isEmpty; i++) {
          await t.pump(const Duration(milliseconds: 50));
        }
        await t.pump(const Duration(milliseconds: 350));
        expect(dialog, findsOneWidget);
      }

      Future<void> chooseDialog(String label) async {
        final action = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(label),
        );
        expect(action.hitTestable(), findsOneWidget);
        await t.tap(action.hitTestable());
        await t.pump(const Duration(milliseconds: 350));
      }

      await tapLabel(t, '儲存路線');
      await waitDialog();
      expect(d.newIntermediateCount, 2);
      expect(store.writes, 1);
      await chooseDialog('保留相片，返回覆核');
      await waitFor(t, find.textContaining('所有相片保留'));
      expect(d.newIntermediateCount, 2);
      expect(store.writes, 1);
      await tapLabel(t, '儲存路線');
      await waitDialog();
      await chooseDialog('移除新增沿途相並重試');
      await waitFor(t, find.text('路網儲存空間已滿。'));
      expect(store.writes, 3);
      expect(d.newIntermediateCount, 0);
      expect(d.views.length, 3);
      expect(d.build().segments[edge.id]!.approachViewId, edge.approachViewId);
      expect(d.build().segments[edge.id]!.endViewId, edge.endViewId);
      expect(d.build().shops.values.single.name, 'Shop');
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  test('explicit fallback removes only uncommitted extras and preserves history, manual endpoints and unrelated media', () async {
    final root = await Directory.systemTemp.createTemp('m2-fallback-');
    addTearDown(() => root.delete(recursive: true));
    final store = await MallStore.open(root: root, vault: TestVault());
    final a = draft('fallback');
    a.recordStart(
      name: 'Start',
      facing: 'Ahead',
      capture: mallCapture(a.id, 1),
    );
    final oldEdge = appendSelected(a, 2);
    final old = await store.saveRecording(a);
    expect(a.newIntermediateCount, 0);
    a.discardNewIntermediateViews();
    expect(
      a.build().segments[oldEdge.id]!.intermediateViewIds,
      oldEdge.intermediateViewIds,
    );
    final next = draft(a.id, existing: old);
    next.continueFrom(oldEdge.id);
    next.beginSegment(MallDirection.straight);
    next.recordSelectedApproaches(
      candidate(a.id, 8, override: {'routeVersion': 2}),
      intermediate: [
        candidate(a.id, 6, override: {'routeVersion': 2}),
        candidate(a.id, 7, override: {'routeVersion': 2}),
      ],
    );
    final newer = next.finishSegment(
      name: 'Another end',
      capture: candidate(a.id, 9, override: {'routeVersion': 2}),
    );
    expect(next.newIntermediateCount, 2);
    final historical = old.views.map((v) => v.toMap()).toList();
    final before = next.views.toList();
    next.discardNewIntermediateViews();
    expect(next.newIntermediateCount, 0);
    expect(
      next.build().segments[oldEdge.id]!.intermediateViewIds,
      oldEdge.intermediateViewIds,
    );
    expect(next.build().segments[newer.id]!.intermediateViewIds, isEmpty);
    expect(next.views.length, before.length - 2);
    for (final prior in historical) {
      expect(
        next.views.singleWhere((v) => v.viewId == prior['viewId']).toMap(),
        prior,
      );
    }
    final persisted = await store.saveRecording(next);
    expect(
      persisted.map.segments[newer.id]!.approachViewId,
      newer.approachViewId,
    );
    expect(persisted.map.segments[newer.id]!.endViewId, newer.endViewId);
  });
}
