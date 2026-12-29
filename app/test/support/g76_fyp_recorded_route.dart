import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pathguide/mall/mall_destination.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/app_shell.dart';
import 'package:pathguide/l10n/app_language.dart';

import '../captured_route_store_test.dart' show TestVault;
import '../g60_p3_guided_extension_test.dart' show disk;
import '../g60_p4_companion_journey_test.dart' show Journey;
import '../mall_page_test.dart' show field;
import '../navigation_test.dart' as gps;
import 'g15_capture.dart';
import 'g60_guided_fixture.dart';

/// Names, coordinates, photographs and OCR are fictional. This specifies
/// the companion's physical schedule, never a graph or successful result.
class FypRouteRole {
  FypRouteRole(this.t, {this.compact = false, this.gateDelayReads = 0})
    : assert(gateDelayReads >= 0 && gateDelayReads <= 2);
  static const mallName = 'G76 合成商場';
  static const entranceName = '合成南入口';
  static const landmarkA = '普通地標 A';
  static const landmarkB = '普通地標 B';
  static const junctionC = '分叉 C';
  static const landmarkD = '普通地標 D';
  static const junctionE = '分叉 E';
  static const destination = '示範主店 F';
  static const alternateDestination = '示範相似店 G';
  // Entirely synthetic, remote from the demonstration site.
  static Coordinate point(double east, [double north = 0]) =>
      Coordinate(1 + north / 111195, 1 + east / 111178);
  static const venueId = 'fixture-g76-venue-id';
  static Coordinate get gate => point(140);
  static Place get mallPlace => Place(
    provider: MapProvider.apple,
    id: 'fixture-g76-map-place',
    name: mallName,
    address: '合成地點（非真實地址）',
    coordinate: gate,
    appleVenueId: venueId,
  );

  final WidgetTester t;
  final bool compact;
  final int gateDelayReads;
  late final _GateDelayVault? _gateDelayVault = gateDelayReads > 0
      ? (_GateDelayVault()..key = List.generate(32, (index) => index + 1))
      : null;
  late final G60GuidedHost host = G60GuidedHost(
    t,
    mapName: mallName,
    compact: compact,
    vault: _gateDelayVault,
  );
  bool gateRetryUsed = false;
  int gateAttempts = 0;
  late final Journey companion = Journey(
    host,
    typeAll: true,
    guidedShortcuts: false,
  );
  late final OutdoorRouteStore outdoor;
  final List<String> companionStages = [];
  late MallSavedMap saved;
  late MallShop selected;
  late MallShop rival;
  late MallStart start;
  bool publicationVisibleReceipt = false;

  Future<void> stage(String label) async {
    companionStages.add(label);
    debugPrintSynchronously('G76-A $label');
    await companion.shot('g76-fyp-$label');
  }

  Future<void> mountShell(AppSettings settings) async {
    final theme = await g15CaptureTheme(t);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = compact ? const Size(320, 568) : const Size(430, 932);
    await t.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(compact ? 2 : 1)),
          child: AppLanguageScope(language: settings.language, child: child!),
        ),
        home: AppShell(
          settings: settings,
          destinationStore: gps.MemoryStore(),
          navigationMallStore: () async => host.store,
          recordingMallJournal: () async => host.journal,
          openOutdoorStore: () async => outdoor,
          recordingPreview: (_) => Image.memory(host.grid, fit: BoxFit.cover),
        ),
      ),
    );
  }

  Future<void> enterCompanion() async {
    await companion.press('路線導航', 'Walking navigation');
    if (find.text('開始前').evaluate().isNotEmpty) {
      await companion.press('開始', 'Start');
    }
    await companion.press('錄路及管理（同行者）', 'Record & manage routes (companion)');
  }

  Future<void> newRecording() async {
    await companion.press('錄製新路線', 'Record a new route');
    await companion.press('錄製商場路線', 'Record a mall route');
    await host.wait(field('商場名稱'));
    await companion.enter('商場名稱', 'Mall name', mallName);
    await companion.enter('樓層名稱', 'Floor name', '地下');
    await companion.press('開始錄製', 'Start recording');
    await host.wait(find.byType(MallRecordPage));
    expect((await host.persisted()).snapshot.map, isNull);
    await host.expectNoPublished();
    await companion.start(entranceName);
  }

  /// Uses the actual GPS link and explicit map-venue pairing controls.
  Future<void> linkGate() async {
    const nav = MethodChannel('hk.pathguide/navigation');
    const success = '已連接戶外入口。路線未儲存。';
    const expired = '入口定位已過期，未更改入口。請企喺同一入口，再連接戶外入口。';
    final fixes = <({DateTime at, Coordinate coordinate})>[];
    var searches = 0;
    final physicalGate = gate;
    host.native.messenger.setMockMethodCallHandler(nav, (call) async {
      if (call.method == 'currentLocation') {
        // Each request receives an independent observation at the same actual
        // synthetic physical position. Never redate an old fix, supply a
        // future timestamp or maintain a continuously fresh cached proof.
        final wait = Stopwatch()..start();
        DateTime currentMillisecond() => DateTime.fromMillisecondsSinceEpoch(
          DateTime.now().millisecondsSinceEpoch,
          isUtc: true,
        );
        var observed = currentMillisecond();
        while (fixes.isNotEmpty &&
            !observed.isAfter(fixes.last.at) &&
            wait.elapsed < const Duration(milliseconds: 100)) {
          await Zone.root.run(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          observed = currentMillisecond();
        }
        if (fixes.isNotEmpty) expect(observed.isAfter(fixes.last.at), isTrue);
        fixes.add((at: observed, coordinate: physicalGate));
        debugPrintSynchronously(
          'G76-GATE-GPS fix=${fixes.length} sampled=${observed.toIso8601String()} coordinate=${physicalGate.toMap()} physicalMove=false',
        );
        return {
          'coordinate': physicalGate.toMap(),
          'accuracy': 3.0,
          'ageSeconds': 0.0,
          'sampledAtMillis': observed.millisecondsSinceEpoch,
        };
      }
      if (call.method == 'searchPlaces') {
        searches++;
        return [mallPlace.toMap()];
      }
      if (call.method == 'cancelSearch') return null;
      throw PlatformException(
        code: 'unexpected_g76_navigation',
        message: call.method,
      );
    });
    addTearDown(
      () => host.native.messenger.setMockMethodCallHandler(nav, null),
    );
    final before = await host.persisted();
    final anchor = t
        .widget<MallRecordPage>(find.byType(MallRecordPage))
        .recording
        .incomingId;
    final originalLeases = host.leases, originalStops = host.stops;
    expect(anchor, isNotNull);
    expect(before.snapshot.map!.gates, isEmpty);
    expect(companion.walkingSteps, 0);

    Future<String> actualOutcome() async {
      // Bound waiting for a *visible terminal acknowledgement*; this never
      // changes the real location clock or the ten-second safety lifetime.
      final wait = Stopwatch()..start();
      while (wait.elapsed < const Duration(seconds: 20)) {
        await t.pump(const Duration(milliseconds: 16));
        final successShown = find.text(success).evaluate().isNotEmpty;
        final expiredShown = find.text(expired).evaluate().isNotEmpty;
        if ((successShown || expiredShown) &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty) {
          expect(successShown && expiredShown, isFalse);
          return successShown ? success : expired;
        }
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      fail(
        'Actual link receipt missing; no retry without explicit same-entrance expiry: ${find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().join(" | ")}',
      );
    }

    Future<String> attempt({required int number}) async {
      expect(number, gateAttempts + 1);
      gateAttempts++;
      final priorFixes = fixes.length, priorSearches = searches;
      expect(companion.walkingSteps, 0);
      await companion.press('更多操作', 'More actions');
      await companion.press('連接戶外入口', 'Link outdoor entrance');
      await host.wait(find.text('核實入口 $entranceName'));
      expect(fixes.length, greaterThan(priorFixes));
      await companion.press(
        '選填：配對地圖上嘅商場',
        'Optional: pair the mall on the map',
      );
      await companion.press('搜尋 Apple 地圖', 'Search Apple Maps');
      await companion.press(mallName, mallName);
      expect(searches, priorSearches + 1);
      if (number <= gateDelayReads && _gateDelayVault != null) {
        // Diagnostic-only: delay exactly one actual encrypted draft/base
        // verification read after this confirmation. Real time, no clock override.
        expect(_gateDelayVault.delayedReads, number - 1);
        _gateDelayVault.armOneRead();
      }
      await companion.press('確認連接', 'Link entrance');
      final receipt = await actualOutcome();
      debugPrintSynchronously(
        'G76-GATE-ATTEMPT $number fixes=${fixes.length} searches=$searches receipt=$receipt',
      );
      return receipt;
    }

    Future<void> assertNothingChangedAfterExpiry() async {
      final draft = t
          .widget<MallRecordPage>(find.byType(MallRecordPage))
          .recording;
      expect(draft.incomingId, anchor);
      expect(draft.currentOutdoorGate, isNull);
      expect(draft.direction, isNull);
      expect(companion.walkingSteps, 0);
      expect(host.leases, originalLeases);
      expect(host.stops, originalStops);
      final retained = await host.persisted();
      expect(retained.entry.draftId, before.entry.draftId);
      expect(retained.entry.revision, before.entry.revision);
      expect(retained.snapshot.map!.toMap(), before.snapshot.map!.toMap());
      expect(
        retained.snapshot.views.map((v) => v.toMap()).toList(),
        before.snapshot.views.map((v) => v.toMap()).toList(),
      );
      expect(
        retained.snapshot.media.keys.toSet(),
        before.snapshot.media.keys.toSet(),
      );
      for (final key in retained.snapshot.media.keys) {
        expect(
          listEquals(retained.snapshot.media[key], before.snapshot.media[key]),
          isTrue,
        );
      }
      expect(
        fixes.every(
          (sample) =>
              sample.coordinate.latitude == physicalGate.latitude &&
              sample.coordinate.longitude == physicalGate.longitude,
        ),
        isTrue,
      );
      await host.expectNoPublished();
      debugPrintSynchronously(
        'G76-GATE-EXPIRED-NO-WRITE anchor=$anchor draft=${retained.entry.draftId} rev=${retained.entry.revision} views=${retained.snapshot.views.length} media=${retained.snapshot.media.length} gates=0 published=0 steps=0 physicalMove=false',
      );
    }

    var receipt = await attempt(number: 1);
    if (gateDelayReads > 0) {
      expect(_gateDelayVault!.delayedReads, 1);
      expect(
        _gateDelayVault.actualDelay,
        greaterThan(const Duration(seconds: 10)),
      );
      expect(
        receipt,
        expired,
        reason: 'Independent real >10s base-read latency must expose the product expiry rejection',
      );
    }
    if (receipt == expired) {
      await assertNothingChangedAfterExpiry();
      final rejectedFix = fixes.last;
      await companion.shot('g76-gate-expired-original-position');
      gateRetryUsed = true;
      receipt = await attempt(number: 2);
      expect(fixes.last.at.isAfter(rejectedFix.at), isTrue);
      expect(fixes.last.coordinate.toMap(), rejectedFix.coordinate.toMap());
      if (receipt == expired) {
        await assertNothingChangedAfterExpiry();
      }
      if (gateDelayReads == 2) {
        expect(_gateDelayVault!.delayedReads, 2);
        expect(
          _gateDelayVault.actualDelay,
          greaterThan(const Duration(seconds: 10)),
        );
        expect(
          receipt,
          expired,
          reason: 'A second independent, expired verification is also rejected',
        );
      }
      // Exactly one authorized retry. A second expiry remains a red role;
      // never loop until a previously unsuccessful capture appears green.
      expect(
        receipt,
        success,
        reason: 'One explicit same-entrance retry failed; do not retry again',
      );
    }
    expect(receipt, success);
    expect(searches, gateRetryUsed ? 2 : 1);
    if (gateDelayReads > 0) expect(gateRetryUsed, isTrue);
    final after = await host.persisted();
    expect(after.entry.draftId, before.entry.draftId);
    expect(after.snapshot.map!.gates.values.single.appleVenueId, venueId);
    expect(
      after.snapshot.map!.gates.values.single.coordinate.toMap(),
      physicalGate.toMap(),
    );
    expect(after.snapshot.map!.id, before.snapshot.map!.id);
    final originalWithoutGate = before.snapshot.map!.toMap()..remove('gates');
    final linkedWithoutGate = after.snapshot.map!.toMap()..remove('gates');
    expect(linkedWithoutGate, originalWithoutGate);
    expect(
      after.snapshot.views.map((v) => v.toMap()).toList(),
      before.snapshot.views.map((v) => v.toMap()).toList(),
    );
    expect(
      after.snapshot.media.keys.toSet(),
      before.snapshot.media.keys.toSet(),
    );
    for (final key in after.snapshot.media.keys) {
      expect(
        listEquals(after.snapshot.media[key], before.snapshot.media[key]),
        isTrue,
      );
    }
    expect(companion.walkingSteps, 0);
    expect(fixes, isNotEmpty);
    expect(
      fixes.every(
        (sample) =>
            sample.coordinate.latitude == physicalGate.latitude &&
            sample.coordinate.longitude == physicalGate.longitude,
      ),
      isTrue,
    );
    await host.expectNoPublished();
    debugPrintSynchronously(
      'G76-GATE-LINKED retry=$gateRetryUsed fixes=${fixes.length} sameDraft=${after.entry.draftId} revision=${after.entry.revision} physicalMove=false published=0',
    );
  }

  /// Earlier camera samples are real UI-selected captures. Each normal
  /// landmark is separately captured from the approach frame.
  Future<void> firstLongPassage() async {
    host.alternate = true;
    await companion.press('直行', 'Straight');
    await host.wait(find.textContaining('已暫存 2 張'));
    await companion.press('停止取景，揀沿路相片', 'Stop capture and choose route photos');
    expect(find.text('已選到達前相片'), findsOneWidget);
    expect(
      t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isTrue,
    );
    host.alternate = false;
    await companion.press('使用所選相片', 'Use selected photos');
    await companion.fork(landmarkA);
    final recorded = await host.persisted();
    expect(recorded.snapshot.map!.segments, hasLength(1));
    expect(
      recorded.snapshot.map!.segments.values.single.intermediateViewIds,
      isNotEmpty,
    );
  }

  Future<void> landmark(String direction, String english, String label) async {
    await companion.approach(direction, english);
    await companion.fork(label);
    final actual = await host.persisted();
    expect(
      actual.snapshot.map!.nodes.values.any((n) => n.name == label),
      isTrue,
    );
    await host.expectNoPublished();
  }

  Future<void> resumeAfterCameraInterruption(
    String node,
    String incomingFrom,
  ) async {
    final before = await host.persisted();
    final beforeStops = host.stops;
    // The app must discard the physical pose on backgrounding; the journal
    // alone survives. Nothing is published yet.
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
    expect(host.stops, greaterThan(beforeStops));
    await companion.press('暫存及離開', 'Save progress and leave');
    await companion.press('保留錄路進度並離開', 'Keep progress and leave');
    // UI saving owns an async storage lock. Pump the real transition before
    // reading the journal; do not block fake widget time waiting on that lock.
    await host.wait(find.text('繼續智能錄路草稿：$mallName'));
    expect(find.byType(MallRecordPage), findsNothing);
    await host.expectNoPublished();
    await stage('D19-interrupted-draft-kept');
    await host.close();
    await host.reopen();
    await mountShell(host.settings);
    await enterCompanion();
    await companion.press('繼續未完成錄製', 'Resume unfinished recording');
    await companion.press(
      '繼續智能錄路草稿：$mallName',
      'Resume guided recording: $mallName',
    );
    await host.wait(find.byType(MallRecordPage));
    final draft = t
        .widget<MallRecordPage>(find.byType(MallRecordPage))
        .recording;
    expect(draft.incomingId, isNull, reason: 'No pose survives a restart');
    final reread = await host.persisted();
    expect(reread.entry.draftId, before.entry.draftId);
    expect(reread.snapshot.map!.toMap(), before.snapshot.map!.toMap());
    expect(
      reread.snapshot.views.map((v) => v.toMap()),
      before.snapshot.views.map((v) => v.toMap()),
    );
    await companion.press('開啟錄路相機', 'Open recording camera');
    await returnToKnown(node, incomingFrom);
    expect(draft.incomingId, isNotNull);
    await stage('D19-confirmed-pose-same-draft');
  }

  Future<void> returnToKnown(String label, String incomingFrom) async {
    final draft = t
        .widget<MallRecordPage>(find.byType(MallRecordPage))
        .recording;
    final previous = draft.incomingId;
    final map = (await host.persisted()).snapshot.map!;
    final target = map.segments.values
        .singleWhere((s) => map.nodes[s.toId]!.name == label)
        .id;
    expect(previous, isNot(target));
    await companion.press(
      '到達已錄位置後繼續',
      'Continue after reaching a recorded position',
    );
    await companion.press(
      '$label，由$incomingFrom行過嚟嘅方向',
      '$label, facing as you approach from $incomingFrom',
    );
    await companion.checkReturnPhoto(false);
    expect(
      draft.incomingId,
      previous,
      reason: 'Selecting another location does not confirm it',
    );
    await companion.press('我已到達，開始核對', 'I’m here, check position');
    await companion.checkReturnPhoto(true);
    expect(
      draft.incomingId,
      previous,
      reason: 'The visual review itself does not authorize the location',
    );
    await companion.press('位置及面向相同，繼續', 'Same position and facing, continue');
    await host.wait(find.text('已記低 $label'));
    expect(draft.incomingId, target);
  }

  /// Real initial recording also drives the standalone gate expiry control.
  Future<void> prepareGateRecording() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await host.setup();
    outdoor = (await t.runAsync(
      () async => OutdoorRouteStore(
        await EncryptedRouteStore.open(
          root: host.root,
          vault: host.vault,
          outdoor: true,
        ),
      ),
    ))!;
    await mountShell(host.settings);
    await enterCompanion();
    await stage('home-companion');
    await newRecording();
    await stage('entry-recorded');
  }

  /// This is the ONLY way this test creates the graph: every saved view,
  /// link and directed segment comes through actual recording controls.
  Future<void> recordAndPublish() async {
    await prepareGateRecording();
    await linkGate();
    await stage('outdoor-gate-linked');
    await firstLongPassage();
    await stage('ordinary-A-with-earlier-reference');
    await landmark('直行', 'Straight', landmarkB);
    await stage('ordinary-B');
    await resumeAfterCameraInterruption(landmarkB, landmarkA);
    await landmark('直行', 'Straight', junctionC);
    await stage('junction-C');
    await landmark('右轉', 'Turn right', landmarkD);
    await stage('ordinary-D');
    await landmark('直行', 'Straight', junctionE);
    await stage('junction-E');
    await companion.shopPassage('左轉', 'Turn left', destination);
    await stage('destination-F');
    // Record a distinct second door from the same real junction so that
    // similar-door rejection can compare TWO actually recorded references.
    await returnToKnown(junctionE, landmarkD);
    await companion.shopPassage('右轉', 'Turn right', alternateDestination);
    await stage('rival-G-recorded');
    final draft = await host.persisted();
    await host.expectNoPublished();
    await companion.press('完成錄製，檢查路線', 'Finish recording and review route');
    await host.wait(find.byType(MallTopologyPage));
    final preview = t.widget<MallTopologyPage>(find.byType(MallTopologyPage));
    expect(preview.unsaved, isTrue);
    expect(preview.canSave, isTrue);
    expect(preview.map.toMap(), draft.snapshot.map!.toMap());
    await stage('review-before-publication');
    await companion.press('儲存路線', 'Save route');
    for (
      var i = 0;
      i < 1200 && find.byType(MallRecordPage).evaluate().isNotEmpty;
      i++
    ) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(MallRecordPage), findsNothing);
    const savedMessage = '路線已儲存。建議由另一位組員試行一次。請有人陪同。';
    await host.wait(
      find.byWidgetPredicate(
        (w) =>
            w is Text &&
            (w.data == mallName || w.data == '未完成錄路' || w.data == savedMessage),
      ),
    );
    // Wait for the actual asynchronous publication receipt rather than
    // conflating an intermediate load or a blank draft list with success.
    final receipt = find.byKey(const ValueKey('mall-after-publication'));
    for (
      var i = 0;
      i < 1500 &&
          (receipt.evaluate().isEmpty ||
              find.byType(LinearProgressIndicator).evaluate().isNotEmpty);
      i++
    ) {
      if (i % 250 == 0) {
        debugPrintSynchronously(
          'G76-PUBLICATION-WAIT $i circular=${find.byType(CircularProgressIndicator).evaluate().length} linear=${find.byType(LinearProgressIndicator).evaluate().length} text=${find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().join(" | ")}',
        );
      }
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.pump(const Duration(milliseconds: 350));
    publicationVisibleReceipt =
        receipt.evaluate().isNotEmpty &&
        (find.text(savedMessage).evaluate().isNotEmpty ||
            find.bySemanticsLabel(savedMessage).evaluate().isNotEmpty);
    debugPrintSynchronously(
      'G76-A-PUBLICATION-VISIBLE confirmed=$publicationVisibleReceipt text='
      '${find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().join(" | ")}',
    );
    await stage('publication-receipt');
    final entries = await disk(t, host.store.list);
    expect(entries, hasLength(1));
    final written = await disk(
      t,
      () => host.store.readCurrent(entries.single.id),
    );
    expect(written.map.toMap(), draft.snapshot.map!.toMap());
    expect(
      written.views.map((v) => v.toMap()).toList(),
      draft.snapshot.views.map((v) => v.toMap()).toList(),
    );
    for (final media in written.media.entries) {
      expect(sha256.convert(media.value).toString(), media.key);
    }
    // Destroy the whole companion shell. Open the same encrypted store again;
    // this is an independent object, not the original in-memory graph.
    await host.close();
    await host.reopen();
    saved = await disk(t, () => host.store.readCurrent(entries.single.id));
    expect(saved.version, written.version);
    expect(saved.revision, written.revision);
    expect(saved.map.toMap(), written.map.toMap());
    expect(
      saved.views.map((v) => v.toMap()).toList(),
      written.views.map((v) => v.toMap()).toList(),
    );
    expect(saved.media.keys.toSet(), written.media.keys.toSet());
    expect(await disk(t, host.journal.list), isEmpty);
    selected = saved.map.search(destination).single;
    rival = saved.map.search(alternateDestination).single;
    start = saved.map.starts.values.singleWhere(
      (s) => saved.map.anchorNode(s.id)!.name == entranceName,
    );
    final path = saved.map.itinerary(start.id, selected.id)!;
    expect(
      path.walkingSegments.map((e) => saved.map.nodes[e.toId]!.name),
      orderedEquals([
        landmarkA,
        landmarkB,
        junctionC,
        landmarkD,
        junctionE,
        destination,
      ]),
    );
    expect(path.walkingSegments, hasLength(6));
    final turns = [
      for (var i = 1; i < path.walkingSegments.length; i++)
        saved.map.turn(
          path.walkingSegments[i - 1].id,
          path.walkingSegments[i].id,
        ),
    ];
    expect(
      turns,
      orderedEquals([
        MallDirection.straight,
        MallDirection.straight,
        MallDirection.right,
        MallDirection.straight,
        MallDirection.left,
      ]),
    );
    expect(saved.map.itinerary(start.id, rival.id), isNotNull);
    expect(host.cloud, isEmpty);
    debugPrintSynchronously(
      'G76-A-PUBLISHED ${jsonEncode({'map': saved.map.id, 'version': saved.version, 'revision': saved.revision, 'entry': start.id, 'shop': selected.id, 'rival': rival.id, 'views': saved.views.length, 'media': saved.media.keys.toList()..sort(), 'segments': path.walkingSegments.map((s) => s.id).toList(), 'stageCount': companionStages.length})}',
    );
  }

  /// The navigator starts as a new simulated local user, without the
  /// companion widget, settings or previous destination history.
  Future<void> reopenNavigator() async {
    final newSettings = AppSettings.memory();
    addTearDown(newSettings.dispose);
    const nav = MethodChannel('hk.pathguide/navigation');
    host.native.messenger.setMockMethodCallHandler(nav, (call) async {
      if (call.method == 'searchPlaces') return <Object>[];
      if (call.method == 'currentLocation') {
        return {
          'coordinate': point(0).toMap(),
          'accuracy': 3.0,
          'ageSeconds': 0.0,
          'sampledAtMillis': DateTime.now().toUtc().millisecondsSinceEpoch,
        };
      }
      if (call.method == 'cancelSearch') return null;
      throw PlatformException(
        code: 'unsupported_fixture_request',
        message: call.method,
      );
    });
    await mountShell(newSettings);
    expect(find.byType(MallRecordPage), findsNothing);
    expect(find.text('路線導航'), findsOneWidget);
    await companion.press('路線導航', 'Walking navigation');
    if (find.text('開始前').evaluate().isNotEmpty) {
      await companion.press('開始', 'Start');
    }
    await companion.press('搜尋目的地', 'Search destination');
    final input = find.byType(TextField).first;
    await host.wait(input);
    await t.enterText(input, destination);
    await t.testTextInput.receiveAction(TextInputAction.search);
    final label = MallDestination(saved, selected).label;
    await host.wait(find.text(label));
    expect(find.text(label), findsOneWidget);
    await stage('D20-reopened-same-local-shop-search');
    debugPrintSynchronously(
      'G76-B-SEARCH savedMap=${saved.map.id} shop=${selected.id}',
    );
  }

  Future<void> close() async {
    await host.close();
    companion.preview.dispose();
    t.view.reset();
  }
}

/// A synthetic test vault can emulate a genuinely slow asynchronous base
/// verification once per explicitly armed attempt. Kept off in every normal role. The product
/// continues to use the same real Stopwatch and immutable location fix.
class _GateDelayVault extends TestVault {
  bool _armed = false;
  int delayedReads = 0;
  Duration actualDelay = Duration.zero;

  void armOneRead() {
    expect(_armed, isFalse);
    _armed = true;
  }

  @override
  Future<List<int>?> read() async {
    if (_armed) {
      _armed = false;
      delayedReads++;
      final wall = Stopwatch()..start();
      await Zone.root.run(
        () => Future<void>.delayed(const Duration(seconds: 11)),
      );
      actualDelay = wall.elapsed;
      debugPrintSynchronously(
        'G76-GATE-CONTROL delayed real verification read ${actualDelay.inMilliseconds}ms',
      );
    }
    return super.read();
  }
}
