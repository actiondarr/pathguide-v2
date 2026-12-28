import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_return_page.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/mall/mall_widgets.dart';
import 'package:pathguide/mall/mall_share_package.dart';
import 'package:pathguide/mall/mall_share_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/navigation/destination_store.dart';
import 'package:pathguide/navigation/navigation_services.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/ui/app_shell.dart';

import 'g69_companion_recovery_journey_test.dart' show runCompanionJourney;
import 'g60_p4_companion_journey_test.dart' show Journey;

import 'g60_p3_guided_extension_test.dart' show disk;
import 'support/g15_capture.dart' show g15CaptureTheme;

// This test invokes the original three-floor first companion recorder, not a
// prepared map. Only sensors and the unrelated destination outside are synthetic.
Future<void> _tap(WidgetTester t, Finder control) async {
  expect(control, findsOneWidget);
  await t.ensureVisible(control);
  await t.pump(const Duration(milliseconds: 350));
  expect(control.hitTestable(), findsOneWidget);
  await t.tap(control);
  // Opening the encrypted store displays a spinning progress indicator.
  // Allow the destination to settle using its own actual ready condition.
  await t.pump(const Duration(milliseconds: 350));
}

Future<void> _enterFromHome(Journey j) async {
  final h = j.h, t = j.t;
  await t.pumpWidget(
    MaterialApp(
      theme: await g15CaptureTheme(t),
      home: AppShell(
        settings: h.settings,
        navigationMallStore: () async => h.store,
      ),
    ),
  );
  await h.wait(find.text('路線導航'));
  await j.press('路線導航', 'Navigation');
  if (find.text('開始前').evaluate().isNotEmpty) await j.press('開始', 'Start');
  await h.wait(find.byKey(const ValueKey('nav-entry-mall')));
  await _tap(t, find.byKey(const ValueKey('nav-entry-mall')));
  await h.wait(find.byType(MallPage));
}

Future<void> _linkGate(Journey j) async {
  final h = j.h;
  const nav = MethodChannel('hk.pathguide/navigation');
  var fixes = 0;
  h.native.messenger.setMockMethodCallHandler(nav, (call) async {
    if (call.method == 'currentLocation') {
      fixes++;
      return {
        'coordinate': {'latitude': 22.31, 'longitude': 114.17},
        'accuracy': 3.0,
        'ageSeconds': 0.0,
        'sampledAtMillis': DateTime.now().toUtc().millisecondsSinceEpoch,
      };
    }
    if (call.method == 'route' || call.method == 'search') {
      throw PlatformException(code: 'offline_fixture');
    }
    return null;
  });
  addTearDown(() => h.native.messenger.setMockMethodCallHandler(nav, null));
  final baseline = await h.persisted();
  const linked = '已連接戶外入口。路線未儲存。';
  const expired = '入口定位已過期，未更改入口。請企喺同一入口，再連接戶外入口。';
  for (var attempt = 0; attempt < 2; attempt++) {
    final fixesBefore = fixes;
    await j.press('更多操作', 'More actions');
    await j.press('連接戶外入口', 'Link outdoor entrance');
    await h.wait(find.text('核實入口 萬寧'));
    expect(
      fixes,
      greaterThan(fixesBefore),
      reason: 'A new GPS sample is required',
    );
    await j.press('確認連接', 'Link entrance');
    await h.wait(
      find.byWidgetPredicate(
        (w) => w is Text && (w.data == linked || w.data == expired),
      ),
    );
    if (find.text(linked).evaluate().isNotEmpty) break;
    expect(find.text(expired), findsOneWidget);
    final unchanged = await h.persisted();
    expect(unchanged.entry.draftId, baseline.entry.draftId);
    expect(unchanged.entry.revision, baseline.entry.revision);
    expect(unchanged.snapshot.map!.gates, isEmpty);
    // A real companion can reopen the link flow. Only retry after an explicit
    // expiry; a missing receipt, a bad coordinate or a second expiry fails.
    expect(attempt, 0, reason: 'The second entrance link must complete');
  }
  expect(find.text(linked), findsOneWidget);
  final saved = await h.persisted();
  expect(saved.entry.draftId, baseline.entry.draftId);
  expect(saved.entry.revision, baseline.entry.revision + 1);
  expect(saved.snapshot.map!.gates.length, 1);
}

Future<void> _interruptRepair(Journey j) async {
  final h = j.h, t = j.t, before = await h.persisted();
  expect(before.snapshot.repairSegmentId, isNotNull);
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    t.binding.handleAppLifecycleStateChanged(state);
    await t.pump();
  }
  // Simulate process loss by removing the entire widget tree and reopening
  // both encrypted stores; a new physical pose is not restored.
  await h.close();
  await h.reopen();
  await h.showManagement();
  await j.press(
    '繼續智能錄路草稿：${h.mapName}',
    'Resume guided recording: ${h.mapName}',
  );
  await h.wait(find.byType(MallRecordPage));
  final actual = t
      .widget<MallRecordPage>(find.byType(MallRecordPage))
      .recording;
  expect(actual.incomingId, isNull);
  expect(actual.repairSegmentId, before.snapshot.repairSegmentId);
  expect(actual.repairShopIds, before.snapshot.repairShopIds);
  expect(actual.baseRevision, before.snapshot.baseRevision);
  expect((await h.persisted()).entry.draftId, before.entry.draftId);
  await j.press('開啟錄路相機', 'Open recording camera');
}

Future<void> _recordReturn(Journey j) async {
  final h = j.h, t = j.t;
  // Use the actual reviewed new shop door, do not turn the inbound edge round.
  await j.press('由目的地另錄離開方向', 'Record a separate departure from destination');
  await j.press('已面向離開方向，拍攝', 'Facing departure direction, capture');
  await j.approach('直行', 'Straight');
  h.ocr = ['萬寧'];
  await j.press('拍攝固定位置／分叉', 'Capture fixed position or junction');
  await h.wait(find.text('確認分叉'));
  await _tap(t, find.byType(DropdownButtonFormField<String>).first);
  await _tap(t, find.text('萬寧').last);
  await j.press('確認記低', 'Confirm and record');
  await j.press('記錄戶外出口', 'Record outdoor exit');
  await _tap(
    t,
    find.descendant(
      of: find.byType(SimpleDialogOption),
      matching: find.textContaining('萬寧 · '),
    ),
  );
  await j.press('已實際到達並面向戶外', 'Physically at the exit, facing outside');
  await h.wait(find.textContaining('已記錄戶外出口：萬寧'));
  // An acknowledgement callback can precede the encrypted manifest write.
  // Verify receipt on disk before evaluating an outward journey.
  var data = (await h.persisted()).snapshot.map!;
  for (var n = 0; n < 100 && data.exits.isEmpty; n++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 4)),
    );
    await t.pump(const Duration(milliseconds: 16));
    data = (await h.persisted()).snapshot.map!;
  }
  expect(data.exits, hasLength(1));
  final shop = data.search('書店').single;
  expect(data.returnStarts(shop.id), hasLength(1));
  expect(
    data
        .itineraryToExit(
          data.returnStarts(shop.id).single,
          data.exits.keys.single,
        )!
        .walkingSegments
        .length,
    1,
  );
}

Future<void> _useAlternativeAndReturn(
  Journey j,
  String shopId,
  String detourId, {
  bool trialFromHealth = false,
}) async {
  final h = j.h, t = j.t;
  final map = j.map, start = map.gates.keys.single, book = map.shops[shopId]!;
  j.selected = book;
  // Flutter Widget tests have no Darwin view host; only the paint surface
  // is replaced. Camera capture, image matching and encrypted reads still
  // use the production path with the recorded synthetic inputs.
  h.native.messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
    call,
  ) async {
    if (call.method == 'create') {
      expect(
        (call.arguments as Map)['viewType'],
        anyOf(
          'hk.pathguide/route_camera/preview',
          'hk.pathguide/navigation/map',
        ),
      );
    }
    return null;
  });
  addTearDown(
    () => h.native.messenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      null,
    ),
  );
  final speech = <String>[];
  const tts = MethodChannel('flutter_tts');
  h.native.messenger.setMockMethodCallHandler(tts, (call) async {
    if (call.method == 'speak') speech.add(call.arguments.toString());
    return call.method == 'getLanguages' ? ['zh-HK'] : 1;
  });
  h.native.messenger.setMockDecodedMessageHandler<Object?>(
    SystemChannels.accessibility,
    (dynamic event) async {
      if (event is Map && event['type'] == 'announce') {
        speech.add(event['data']['message'].toString());
      }
      return null;
    },
  );
  addTearDown(
    () => h.native.messenger.setMockDecodedMessageHandler(
      SystemChannels.accessibility,
      null,
    ),
  );
  FlutterSecureStorage.setMockInitialValues({});
  final target = SavedDestination.fromPlace(
    const Place(
      provider: MapProvider.apple,
      id: 'synthetic-return-park',
      name: '合成公園',
      address: '測試',
      coordinate: Coordinate(22.32, 114.18),
    ),
    '合成公園',
  );
  await SecureDestinationStore().save([target], []);
  await h.settings.setNavigationRecognition(false);
  await h.close();
  j.attachNavigationReplies();
  if (trialFromHealth) {
    await h.showManagement();
    await _tap(t, find.byTooltip('查看 ${h.mapName} 路網示意圖'));
    await h.wait(find.byType(MallTopologyPage));
    await j.press('路網健康檢查', 'Recording health check');
    expect(find.textContaining('已錄製：呢個版本已儲存'), findsOneWidget);
    expect(find.textContaining('已核對回程：1/2'), findsOneWidget);
    expect(find.textContaining('已試行：未有實地試行證據'), findsOneWidget);
    await j.shot('g75-health-saved-before-trial');
    await j.press('試行已錄路線', 'Walk-test a recorded route');
  } else {
    await _enterFromHome(j);
    await j.press(h.mapName, h.mapName);
  }
  await h.wait(find.byType(TextField));
  await j.enter('搜尋店名、別名或舖號', 'Search names, aliases or unit numbers', '書店');
  await _tap(
    t,
    find.byWidgetPredicate(
      (w) =>
          w is ListTile &&
          w.title is Text &&
          (w.title as Text).data == '書店 · 地下',
    ),
  );
  if (trialFromHealth) {
    await h.wait(find.text('請選擇實際出發位置'));
    // A first companion doing a field trial is standing at the same
    // recorded ground entrance. The trial flow asks for the actual start
    // when multiple poses can reach this shop; never bypass that choice.
    final label = mallStartLabel(h.settings, map, start);
    await _tap(t, find.byType(DropdownButtonFormField<String>));
    await _tap(t, find.text(label).last);
    await h.wait(find.text('去書店嘅路線已計好。'));
  }
  await j.press('開始導航', 'Start guidance');
  await h.wait(find.byType(MallGuidancePage));
  expect(
    t.widget<MallGuidancePage>(find.byType(MallGuidancePage)).shopId,
    shopId,
  );
  final route = map.itinerary(start, shopId)!;
  expect(route.walkingSegments.last.id, detourId);
  expect(route.walkingSegments.any((s) => s.blocked), isFalse);
  await j.frame(map.anchorView(start)!);
  await j.frame(map.anchorView(start)!);
  for (final edge in route.walkingSegments) {
    await j.walk(edge, terminal: edge.id == detourId);
  }
  await h.wait(find.textContaining('已到 書店'));
  await j.press('開始回程', 'Start return trip');
  await h.wait(find.byType(MallReturnPage));
  // Secure local favourite, not an external network request.
  for (
    var i = 0;
    i < 300 &&
        find.text('合成公園').evaluate().isEmpty &&
        find.byKey(const ValueKey('indoor-return-start')).evaluate().isEmpty;
    i++
  ) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await t.pump(const Duration(milliseconds: 16));
  }
  if (find.text('合成公園').evaluate().isNotEmpty) await j.press('合成公園', '合成公園');
  await h.wait(find.byKey(const ValueKey('indoor-return-start')));
  await _tap(t, find.byKey(const ValueKey('indoor-return-start')));
  final returnStart = map.returnStarts(shopId).single;
  final returnPage = find.byWidgetPredicate(
    (w) =>
        w is MallGuidancePage &&
        w.exitId == map.exits.keys.single &&
        w.startId == returnStart,
  );
  await h.wait(returnPage);
  final returnTrace = <String>[];
  for (var n = 0; n < 3; n++) {
    await j.frame(map.anchorView(returnStart)!);
    returnTrace.add(j.status.message);
    if (j.status.message.contains('沿已錄通道直行')) break;
  }
  // A single straight corridor deliberately has no turn arrow. The actual
  // outward instruction is the text/announcement, not its card icon.
  expect(
    returnTrace.last,
    contains('沿已錄通道直行'),
    reason: returnTrace.join(' | '),
  );
  // Another management transaction for this exact authenticated map while
  // return guidance is on-screen. No direct mutation of app widgets or data.
  // Its outward movement is interrupted and the old direction cannot replay.
  final linked = map
      .itineraryToExit(returnStart, map.exits.keys.single)!
      .walkingSegments
      .single;
  final rev = await disk(
    t,
    () => h.store.setPassageStatus(j.saved, linked.id, blocked: true),
  );
  expect(rev.map.itineraryToExit(returnStart, map.exits.keys.single), isNull);
  await h.wait(find.textContaining('路網已改變'));
  expect(find.textContaining('沿已錄通道直行'), findsNothing);
  final afterStop = speech.length;
  // A revoked route only permits status replay, never an instruction.
  expect(find.byTooltip('重聽下一步'), findsNothing);
  await _tap(t, find.text('重聽目前狀態'));
  for (var n = 0; n < 120 && speech.length == afterStop; n++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 3)),
    );
    await t.pump(const Duration(milliseconds: 16));
  }
  expect(speech.skip(afterStop).any((s) => s.contains('沿已錄通道直行')), isFalse);
  expect(
    speech.skip(afterStop).any((s) => s.contains('路網')),
    isTrue,
    reason: 'Actual replay must announce a safe stopped state',
  );

  // Restore the verified synthetic return passage through the versioned store;
  // it cannot revive this invalidated guidance session. The book's original
  // passage remains closed independently throughout.
  final ack = await disk(
    t,
    () => h.store.setPassageStatus(rev, linked.id, blocked: false),
  );
  expect(ack.revision, greaterThan(rev.revision));
  expect(find.textContaining('沿已錄通道直行'), findsNothing);
  expect(find.textContaining('路網已改變'), findsWidgets);
  expect(
    ack.map.itineraryToExit(returnStart, map.exits.keys.single),
    isNotNull,
  );
  expect(ack.map.route(start, book.id)!.last.id, detourId);
  await h.close();
}

Future<void> _g75SaveAndResumeAfterLift(
  Journey j,
  String group,
  String floor,
  String exit,
) async {
  if (group != 'A組') return;
  final h = j.h, t = j.t, original = await h.persisted();
  final m = original.snapshot.map!;
  final exitStart = m.starts.values.singleWhere(
    (s) => m.anchorNode(s.id)!.name == exit,
  );
  expect(original.snapshot.floor.label, floor);
  expect(original.snapshot.pendingLiftWaitId, isNull);
  await j.press('暫存及離開', 'Save progress and leave');
  await j.press('保留錄路進度並離開', 'Keep progress and leave');
  await h.wait(find.text('繼續智能錄路草稿：${h.mapName}'));
  await h.expectNoPublished();
  await j.shot('g75-recording-paused-after-lift');
  await h.close();
  await h.reopen();
  await h.showManagement();
  await j.press(
    '繼續智能錄路草稿：${h.mapName}',
    'Resume guided recording: ${h.mapName}',
  );
  await h.wait(find.byType(MallRecordPage));
  final draft = t.widget<MallRecordPage>(find.byType(MallRecordPage)).recording;
  expect(draft.incomingId, isNull);
  expect((await h.persisted()).entry.draftId, original.entry.draftId);
  expect(draft.floor.label, floor);
  await j.press('開啟錄路相機', 'Open recording camera');
  await j.press('到達已錄位置後繼續', 'Continue after reaching a recorded position');
  await j.press('$exit，${exitStart.facing}', '$exit，${exitStart.facing}');
  await j.checkReturnPhoto(false);
  expect(draft.incomingId, isNull);
  await j.press('我已到達，開始核對', 'I’m here, check position');
  await j.checkReturnPhoto(true);
  expect(draft.incomingId, isNull);
  await j.press('位置及面向相同，繼續', 'Same position and facing, continue');
  await h.wait(find.text('已記低 $exit'));
  expect(draft.incomingId, exitStart.id);
  expect((await h.persisted()).entry.draftId, original.entry.draftId);
  await j.shot('g75-same-draft-resumed');
}

Future<void> _g75ReviewBeforeSave(Journey j, {required bool repaired}) async {
  final t = j.t;
  final preview = t.widget<MallTopologyPage>(find.byType(MallTopologyPage));
  expect(preview.unsaved, isTrue);
  await j.press('路網健康檢查', 'Recording health check');
  expect(find.textContaining('草稿：本次修改未正式儲存'), findsOneWidget);
  expect(find.textContaining('3 個樓層 · 2 間店 · 1 個已接駁入口'), findsOneWidget);
  expect(find.textContaining('已配對升降機：2/2'), findsOneWidget);
  expect(find.textContaining('已核對去程：2/2'), findsOneWidget);
  expect(
    find.textContaining(repaired ? '已核對回程：1/2' : '已核對回程：0/2'),
    findsOneWidget,
  );
  expect(find.textContaining('暫停使用：${repaired ? 1 : 0} 段'), findsOneWidget);
  expect(find.textContaining('已試行：未有實地試行證據'), findsOneWidget);
  expect(find.text('試行已錄路線'), findsNothing);
  await j.shot(
    repaired ? 'g75-health-after-repair' : 'g75-health-before-save-return-gap',
  );
}

Future<void> _g75ShareRestoredMall(Journey j) async {
  final h = j.h, t = j.t;
  await h.close();
  await h.reopen();
  final before = await disk(t, () => h.store.readCurrent(j.saved.map.id));
  final catalog = (await disk(t, h.store.list)).single;
  expect(catalog.activeVersion, before.version);
  expect(catalog.versions, [1, 2]);
  expect(before.revision, j.saved.revision);
  expect(before.map.segments.values.where((e) => e.blocked), hasLength(1));
  final files = const MethodChannel('hk.pathguide/route_storage');
  Uint8List? packageBytes;
  var fileWrites = 0;
  h.native.messenger.setMockMethodCallHandler(files, (call) async {
    expect(call.method, 'exportMallPackage');
    packageBytes = Uint8List.fromList(
      (call.arguments as Map)['bytes'] as Uint8List,
    );
    fileWrites++;
    return true;
  });
  addTearDown(() => h.native.messenger.setMockMethodCallHandler(files, null));
  final outdoor = await disk(
    t,
    () async => OutdoorRouteStore(
      await EncryptedRouteStore.open(
        root: h.root,
        vault: h.vault,
        outdoor: true,
      ),
    ),
  );
  await t.pumpWidget(
    MaterialApp(
      theme: await g15CaptureTheme(t),
      home: AppShell(
        settings: h.settings,
        navigationMallStore: () async => h.store,
        recordingMallJournal: () async => h.journal,
        openOutdoorStore: () async => outdoor,
        recordingPreview: (_) => Image.memory(h.grid, fit: BoxFit.cover),
      ),
    ),
  );
  await j.press('路線導航', 'Walking navigation');
  if (find.text('開始前').evaluate().isNotEmpty) {
    await j.press('開始', 'Start');
  }
  await j.press('錄路及管理（同行者）', 'Record & manage routes (companion)');
  await j.press('分享與管理路網', 'Share and manage maps');
  await j.press('分享與接收路網', 'Share and receive maps');
  await h.wait(find.byType(MallSharePage));
  await j.press('匯出路網去「檔案」', 'Export a map to Files');
  await j.press(h.mapName, h.mapName);
  await h.wait(find.textContaining('檔案包括商場地標相片'));
  expect(fileWrites, 0);
  await j.shot('g75-share-confirm-restored-version');
  await j.press('揀儲存位置', 'Choose save location');
  await h.wait(find.text('已匯出路網檔案。'));
  expect(fileWrites, 1);
  final bytes = packageBytes!;
  final package = MallShareCodec.decode(bytes);
  expect(package.preview.sourceId, before.map.id);
  expect(package.preview.version, before.version);
  expect(package.preview.revision, before.revision);
  expect(package.preview.digest, sha256.convert(bytes).toString());
  expect(
    jsonEncode(package.document.mall!.toMap()),
    jsonEncode(before.map.toMap()),
  );
  expect(
    package.document.views.map((v) => v.viewId),
    before.views.map((v) => v.viewId),
  );
  final images = before.views.map((v) => v.imageSha).toSet();
  expect(package.images.keys.toSet(), images);
  for (final sha in images) {
    expect(package.images[sha], orderedEquals(before.media[sha]!));
    expect(sha256.convert(package.images[sha]!).toString(), sha);
  }
  final after = await disk(t, () => h.store.readCurrent(before.map.id));
  final afterCatalog = (await disk(t, h.store.list)).single;
  expect(after.version, before.version);
  expect(after.revision, before.revision);
  expect(jsonEncode(after.map.toMap()), jsonEncode(before.map.toMap()));
  expect(afterCatalog.versions, catalog.versions);
  expect(await disk(t, h.journal.list), isEmpty);
  expect(h.cloud, isEmpty);
  await j.shot('g75-share-files-saved');
  debugPrint(
    'G75_ROLE_B_FILES map=${before.map.id} version=${before.version} revision=${before.revision} views=${before.views.length} images=${images.length} bytes=${bytes.length} sha256=${package.preview.digest} oldVersions=${afterCatalog.versions} exports=$fileWrites cloud=0',
  );
}

void main() {
  testWidgets(
    'G75 role B: first companion actual guided entry, cross-floor save/resume, gap review, repair, field-walk entry and history in one encrypted mall',
    (t) async {
      await runCompanionJourney(
        t,
        onGroundStart: _linkGate,
        onLiftPaired: _g75SaveAndResumeAfterLift,
        onDraftReview: (j) => _g75ReviewBeforeSave(j, repaired: false),
        onRepairStarted: _interruptRepair,
        onAlternativeCaptured: _recordReturn,
        onRepairReview: (j) => _g75ReviewBeforeSave(j, repaired: true),
        onRepaired: (j, shop, detour) =>
            _useAlternativeAndReturn(j, shop, detour, trialFromHealth: true),
        onAfterRole: _g75ShareRestoredMall,
        openFromHome: _enterFromHome,
        directLift: true,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  testWidgets(
    'G73 roles one, two and four use the same recorded, closed and independently repaired encrypted mall',
    (t) async {
      // Count the contacts at the Flutter input boundary. This includes taps
      // outside Journey.press. Track drags/cancelled contacts separately.
      final starts = <int, Offset>{}, moved = <int>{};
      int taps = 0, drags = 0, cancels = 0;
      void observe(PointerEvent e) {
        if (e is PointerDownEvent) {
          starts[e.pointer] = e.position;
          moved.remove(e.pointer);
        }
        final at = starts[e.pointer];
        if (at == null) return;
        if ((e.position - at).distance > kTouchSlop) moved.add(e.pointer);
        if (e is PointerUpEvent || e is PointerCancelEvent) {
          if (e is PointerCancelEvent) {
            cancels++;
          } else if (moved.contains(e.pointer)) {
            drags++;
          } else {
            taps++;
          }
          starts.remove(e.pointer);
          moved.remove(e.pointer);
        }
      }

      final router = t.binding.pointerRouter;
      router.addGlobalRoute(observe);
      addTearDown(() => router.removeGlobalRoute(observe));
      await runCompanionJourney(
        t,
        onGroundStart: _linkGate,
        onRepairStarted: _interruptRepair,
        onAlternativeCaptured: _recordReturn,
        onRepaired: _useAlternativeAndReturn,
        openFromHome: _enterFromHome,
      );
      expect(taps, greaterThan(0));
      debugPrint(
        'G73_CONTACTS completedTaps=$taps drags=$drags cancelled=$cancels (automated widget contacts, not independent human taps)',
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
