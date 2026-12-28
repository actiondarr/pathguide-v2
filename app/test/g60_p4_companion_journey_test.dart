import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_recording.dart' show MallSavedMap;
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/ui/guide_design.dart';
import 'package:pathguide/ui/app_shell.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';

import 'mall_page_test.dart' show analyzeReply, photoReply, field;
import 'support/g15_capture.dart';
import 'support/g60_guided_fixture.dart';

typedef ReplayFrame = ({
  String view,
  int steps,
  bool stationary,
  String? ambiguous,
  List<String> words,
});

class Journey {
  Journey(this.h, {required this.typeAll, this.guidedShortcuts=false});
  final G60GuidedHost h;
  final bool typeAll, guidedShortcuts;
  WidgetTester get t => h.t;
  String l(String zh, String en) => h.l(zh, en);
  String get locale => h.english ? 'en' : 'zh';
  String get viewport => h.compact ? 'compact' : h.smallNormal ? 'small-normal' : 'normal';
  int prefilledNames = 0, prefilledSigns = 0, shots = 0;
  late MallSavedMap saved;
  MallMap get map => saved.map;
  late MallShop selected;
  int compared = 0, delivered = 0, walkingSteps = 0;
  ReplayFrame? next;
  late ReplayFrame current;
  final preview = ValueNotifier<Uint8List>(Uint8List(0));

  // Compact buttons intentionally shorten visible text, but retain the full
  // accessible label. Resolve the concrete control and its actual enabled
  // property, never count a visible disabled control or call a callback.
  bool? logicallyEnabled(Widget w) => switch (w) {
    ButtonStyleButton w => w.onPressed != null,
    IconButton w => w.onPressed != null,
    ListTile w => w.enabled && w.onTap != null,
    SimpleDialogOption w => w.onPressed != null,
    CheckboxListTile w => w.onChanged != null,
    DropdownButton w => w.onChanged != null && (w.items?.isNotEmpty ?? false),
    _ => null,
  };

  bool? pointerEnabled(Widget w) => switch (w) {
    InkResponse w => w.onTap != null,
    GestureDetector w => w.onTap != null,
    _ => null,
  };

  Iterable<Finder> actionable(String label) sync* {
    final matches = <Element>{
      ...find.byTooltip(label).evaluate(),
      ...find
          .byWidgetPredicate(
            (w) => w is Text && (w.data == label || w.semanticsLabel == label),
          )
          .evaluate(),
      ...find.bySemanticsLabel(label).evaluate(),
    };
    final controls = <Element>{};
    for (final target in matches) {
      Element? logical, pointer;
      void test(Element e) {
        if (logicallyEnabled(e.widget) != null) logical ??= e;
        if (pointerEnabled(e.widget) != null) pointer ??= e;
      }

      test(target);
      target.visitAncestorElements((e) {
        test(e);
        return logical == null;
      });
      // A semantics wrapper can be the parent of the real control.
      if (logical == null) {
        void descend(Element e) {
          test(e);
          if (logical == null) e.visitChildren(descend);
        }

        target.visitChildren(descend);
      }
      // Never fall back around a disabled logical button; pointer wrappers
      // are only for genuinely untyped menu items and tap targets.
      final chosen = logical ?? pointer;
      if (chosen != null &&
          controls.add(chosen) &&
          (logicallyEnabled(chosen.widget) ?? pointerEnabled(chosen.widget)) ==
              true) {
        yield find.byElementPredicate((e) => identical(e, chosen));
      }
    }
  }

  // A long 2× dialog row may be taller than the scroll viewport. Its
  // centre can be clipped even when a meaningful part of the same enabled
  // control is visible and tappable. Probe only the actual visible
  // intersection and validate each candidate against Flutter's hit path.
  ({Finder finder, Alignment at, Offset point})? visibleHit(Finder target) {
    final matches = target.evaluate();
    if (matches.length != 1) return null;
    final widget = matches.single.widget;
    if ((logicallyEnabled(widget) ?? pointerEnabled(widget)) != true) {
      return null;
    }
    final rect = t.getRect(target);
    if (rect.isEmpty) return null;
    Rect visible = rect.intersect(
      Offset.zero & (t.view.physicalSize / t.view.devicePixelRatio),
    );
    matches.single.visitAncestorElements((e) {
      if (e.widget is Scrollable) {
        final render = e.findRenderObject();
        if (render is RenderBox && render.hasSize) {
          visible = visible.intersect(
            render.localToGlobal(Offset.zero) & render.size,
          );
        }
      }
      return true;
    });
    if (visible.isEmpty) return null;
    for (final y in [.5, .25, .75, .1, .9]) {
      for (final x in [.5, .25, .75]) {
        final point = Offset(
          visible.left + visible.width * x,
          visible.top + visible.height * y,
        );
        final at = Alignment(
          (point.dx - rect.center.dx) / (rect.width / 2),
          (point.dy - rect.center.dy) / (rect.height / 2),
        );
        if (target.hitTestable(at: at).evaluate().length == 1) {
          return (finder: target, at: at, point: point);
        }
      }
    }
    return null;
  }

  Future<({Finder finder, Alignment at, Offset point})> control(
    String zh,
    String en,
  ) async {
    final label = l(zh, en);
    for (var i = 0; i < 1500; i++) {
      await t.pump(const Duration(milliseconds: 16));
      for (final target in actionable(label)) {
        if (target.evaluate().isEmpty) continue;
        final visible = visibleHit(target);
        if (visible != null) return visible;
        await t.ensureVisible(target);
        await t.pump(const Duration(milliseconds: 16));
        final scrolled = visibleHit(target);
        if (scrolled != null) return scrolled;
      }
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    throw StateError(
      'Action absent, disabled or unreachable: $label — ${find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().join(' | ')}',
    );
  }

  Future<void> press(String zh, String en) async {
    final action = await control(zh, en);
    final element = action.finder.evaluate().single;
    expect(
      (logicallyEnabled(element.widget) ?? pointerEnabled(element.widget)),
      isTrue,
      reason: 'Control enabled before actual tap: ${l(zh, en)}',
    );
    expect(
      action.finder.hitTestable(at: action.at),
      findsOneWidget,
      reason: l(zh, en),
    );
    if (zh == '儲存路線') {
      await t.runAsync(() async {
        await t.tapAt(action.point);
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
    } else {
      await t.tapAt(action.point);
    }
    h.taps++;
    debugPrintSynchronously('TAP ${h.taps}: ${l(zh, en)}');
    await t.pump(const Duration(milliseconds: 350));
  }

  Future<void> enter(
    String zh,
    String en,
    String value, {
    bool name = false,
    bool sign = false,
  }) async {
    final label = l(zh, en);
    final target = field(label);
    await h.wait(target);
    await t.ensureVisible(target);
    final widget = t.widget<TextField>(target);
    if (!typeAll && (name || sign) && widget.controller?.text == value) {
      if (name) {
        prefilledNames++;
      } else {
        prefilledSigns++;
      }
      debugPrintSynchronously('PRE-FILLED verified: $label');
      return;
    }
    await h.enter(label, value);
    debugPrintSynchronously('INPUT ${h.inputs}: $label');
  }

  Future<void> shot(String name) async {
    expect(t.takeException(), isNull);
    await captureG15(
      t,
      '${guidedShortcuts ? 'g73-guided' : 'g63-companion'}-$locale-$viewport-${typeAll ? 'manual' : 'prefill'}-${++shots}-$name',
    );
  }

  Future<void> checkReturnPhoto(bool checking) async {
    final dialog = find.byKey(
      ValueKey(checking ? 'mall-return-confirm' : 'mall-return-target'),
    );
    final photo = find.descendant(of: dialog, matching: find.byType(Image));
    await h.wait(photo);
    await t.pumpAndSettle();
    // Both checks start on the complete reference, even after scrolling the
    // previous dialog to its action. A tappable confirmation alone is unsafe.
    final pixels = find.descendant(of: photo, matching: find.byType(RawImage));
    expect(t.widget<RawImage>(pixels).image, isNotNull);
    expect(t.getSize(photo).height, greaterThanOrEqualTo(120));
    for (final y in [-.9, .9]) {
      expect(photo.hitTestable(at: Alignment(0, y)), findsOneWidget);
    }
    await shot(checking ? 'compare-current-position-facing' : 'return-target-original-photo');
    final action = find.descendant(of: dialog, matching: find.byType(FilledButton));
    await t.ensureVisible(action);
    await t.pumpAndSettle();
    expect(t.getSize(action).height, greaterThanOrEqualTo(48));
    expect(action.hitTestable(), findsOneWidget);
    await captureG15(t, 'g73-return-$locale-$viewport-${checking ? "confirm" : "target"}-actions');
  }

  Future<void> notPublished() async {
    await h.expectNoPublished();
    expect(find.byType(MallRecordPage), findsOneWidget);
  }

  Future<void> start(
    String name, {
    String? floorSign,
    bool exit = false,
  }) async {
    h.ocr = floorSign == null
        ? [name]
        : [floorSign, name]; // identical Build59 ordering.
    await press(
      exit ? '拍攝升降機出口' : '記錄起點',
      exit ? 'Capture lift exit' : 'Record starting point',
    );
    await enter('起點名稱', 'Start name', name, name: true);
    await press('右', 'Right');
    if (!exit) await press('確認記低', 'Confirm and record');
    if (exit) {
      await enter(
        '現場樓層牌文字',
        'Text on the floor sign at this location',
        floorSign!,
        sign: true,
      );
      if (!typeAll) {
        expect(
          t.widget<TextField>(field(l('起點名稱', 'Start name'))).controller!.text,
          name,
        );
      }
      await shot('combined-exit-$name');
      await press('確認出口樓層及面向', 'Confirm exit floor and facing');
    }
    await h.wait(find.text(l('已記低 $name', 'Recorded $name')));
  }

  Future<void> approach(String zh, String en) async {
    await press(zh, en);
    // Auto-candidate collection already runs; the retained manual fallback
    // is chosen deliberately for these same four baseline passages.
    await press('拍攝到達前嘅畫面', 'Photograph the view before arrival');
    await control('拍攝固定位置／分叉', 'Capture fixed position or junction');
  }

  Future<void> fork(String name) async {
    h.ocr = [name];
    await press('拍攝固定位置／分叉', 'Capture fixed position or junction');
    await enter('位置名稱', 'Position name', name, name: true);
    await press('確認記低', 'Confirm and record');
    await h.wait(find.text(l('已記低 $name', 'Recorded $name')));
  }

  Future<void> door(String name) async {
    h.ocr = [name];
    await press('拍攝目的地店門', 'Capture destination entrance');
    await enter('目的地名稱', 'Destination name', name, name: true);
    await press('右邊', 'on your right');
    await shot('direct-door-side-$name');
    await press('確認目的地', 'Confirm destination');
    await h.wait(find.text(l('已記錄目的地：$name', 'Destination recorded: $name')));
  }

  Future<void> shopPassage(String zh,String en,String name) async {
    if(!guidedShortcuts){await approach(zh,en);await door(name);return;}
    await press(zh,en);
    await control('已到店門','At the shop entrance');
    await press('已到店門','At the shop entrance');
    // The selected approach is historical. This tap also obtains a new
    // endpoint picture, and still must not create the shop by itself.
    h.ocr=[name];h.alternate=false;
    await press('使用所選相片','Use selected photos');
    await enter('目的地名稱','Destination name',name,name:true);
    await shot('direct-door-side-$name');
    await press('確認目的地，入口：右邊','Confirm destination, entrance: on your right');
    await h.wait(find.text(l('已記錄目的地：$name','Destination recorded: $name')));
  }

  Future<void> lift(String group, String floor, String exit, {bool waitingDialogOpen = false}) async {
    final original = await h.persisted();
    final oldLeases = h.leases;
    if (!waitingDialogOpen) await press('記錄升降機候梯點', 'Record lift waiting point');
    final currentGroup = field(l('升降機組別', 'Lift group'));
    await h.wait(currentGroup);
    expect(
      t.widget<TextField>(currentGroup).controller!.text,
      isEmpty,
      reason: 'Do not guess the lift group, even if another group is known.',
    );
    final picker = find.byTooltip(
      l('揀已錄升降機組別', 'Choose a recorded lift group'),
    );
    expect(picker, group == 'B組' ? findsOneWidget : findsNothing);
    await enter('升降機組別', 'Lift group', group);
    await press('確認候梯位置', 'Confirm waiting point');
    await control('確認已到達另一樓層', 'Confirm arrival on another floor');
    final pending = await h.persisted();
    expect(pending.entry.draftId, original.entry.draftId);
    expect(pending.snapshot.pendingLiftWaitId, isNotNull);
    expect(
      pending.snapshot.map!.lifts[pending.snapshot.pendingLiftWaitId]!.exitId,
      isNull,
    );
    expect(h.leases, oldLeases);
    await notPublished();
    await shot('wait-$group');
    if(guidedShortcuts){
      await press('已離開升降機，現場樓層牌係 $floor','I have left the lift and the floor sign here reads $floor');
    }else{
      await press('確認已到達另一樓層', 'Confirm arrival on another floor');
      await enter('樓層名稱', 'Floor name', floor);
      await press('已到達此樓層，繼續錄製', 'At this floor, continue recording');
    }
    await control('拍攝升降機出口', 'Capture lift exit');
    expect(h.leases, oldLeases + 1);
    final selectedFloor = await h.persisted();
    expect(selectedFloor.entry.draftId, original.entry.draftId);
    expect(selectedFloor.snapshot.floor.label, floor);
    expect(
      selectedFloor.snapshot.pendingLiftWaitId,
      pending.snapshot.pendingLiftWaitId,
    );
    expect(
      selectedFloor
          .snapshot
          .map!
          .lifts[pending.snapshot.pendingLiftWaitId]!
          .exitId,
      isNull,
    );
    await notPublished();
    await start(exit, floorSign: floor, exit: true);
    final paired = await h.persisted();
    expect(paired.entry.draftId, original.entry.draftId);
    expect(paired.snapshot.pendingLiftWaitId, isNull);
    expect(
      paired.snapshot.map!.lifts[pending.snapshot.pendingLiftWaitId]!.floorSign,
      floor,
    );
    expect(
      paired.snapshot.map!.lifts[pending.snapshot.pendingLiftWaitId]!.exitId,
      isNotNull,
    );
    await notPublished();
    await shot('paired-$group-$floor');
  }

  Future<void> record({
    Future<void> Function(Journey)? onGroundStart,
    Future<void> Function(Journey, String, String, String)? onLiftPaired,
    Future<void> Function(Journey)? onDraftReview,
    bool fromHome=false,
    bool directLift=false,
  }) async {
    if(fromHome){
      final outdoor=(await t.runAsync(()async=>OutdoorRouteStore(await EncryptedRouteStore.open(root:h.root,vault:h.vault,outdoor:true))))!;
      final theme=await g15CaptureTheme(t);
      t.view.devicePixelRatio=1;t.view.physicalSize=(h.compact||h.smallNormal)?const Size(320,568):const Size(430,932);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(theme:theme,builder:(c,child)=>MediaQuery(data:MediaQuery.of(c).copyWith(textScaler:TextScaler.linear(h.compact?2:1)),child:AppLanguageScope(language:h.settings.language,child:child!)),home:AppShell(
        settings:h.settings,navigationMallStore:()async=>h.store,recordingMallJournal:()async=>h.journal,
        openOutdoorStore:()async=>outdoor,recordingPreview:(_)=>Image.memory(h.grid,fit:BoxFit.cover))));
      await press('路線導航','Walking navigation');
      if(find.text(l('開始前','Before you start')).evaluate().isNotEmpty)await press('開始','Start');
      await press('錄路及管理（同行者）','Record & manage routes (companion)');
      await shot('companion-task-home');
      await press('錄製新路線','Record a new route');await shot('new-route-choices');
      await press('錄製商場路線','Record a mall route');
      await h.wait(field(l('商場名稱','Mall name')));
    }else{await h.showManagement();}
    expect(h.native.calls, isEmpty);
    if(!fromHome)await press('開始智能錄路', 'Start guided recording');
    await enter('商場名稱', 'Mall name', h.mapName);
    await enter('樓層名稱', 'Floor name', '地下');
    await press('開始錄製', 'Start recording');
    await h.wait(find.byType(MallRecordPage));
    final initial = await h.persisted();
    expect(initial.snapshot.map, isNull);
    await notPublished();
    await control('記錄起點', 'Record starting point');
    if(fromHome)await shot('camera-and-start-prompt');
    expect(h.leases, 1);
    await start('萬寧');
    await shot('ground-start');
    await onGroundStart?.call(this);
    h.alternate = true;
    await press('直行', 'Straight');
    await h.wait(find.textContaining(l('已暫存 2 張', '2 photos held')));
    await shot('auto-candidates-two');
    if(guidedShortcuts){
      await press('已到分叉或固定地標','At the junction or landmark');
    }else{
      await press('停止取景，揀沿路相片', 'Stop capture and choose route photos');
    }
    expect(
      find.text(l('已選到達前相片', 'Before-arrival photo selected')),
      findsOneWidget,
    );
    expect(
      t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isTrue,
    );
    await shot('selected-candidates');
    if(guidedShortcuts){
      h.ocr=['KFC 分叉'];h.alternate=false;
      await press('使用所選相片', 'Use selected photos');
      await enter('位置名稱','Position name','KFC 分叉',name:true);
      expect((await h.persisted()).snapshot.map!.segments,isEmpty);
      await press('確認記低','Confirm and record');
      await h.wait(find.text(l('已記低 KFC 分叉','Recorded KFC 分叉')));
    }else{
      await press('使用所選相片', 'Use selected photos');
      await control('拍攝固定位置／分叉', 'Capture fixed position or junction');
      expect((await h.persisted()).snapshot.map!.segments, isEmpty);
      h.alternate = false;
      await fork('KFC 分叉');
    }
    await notPublished();
    await shot('ground-fork');
    await shopPassage('右轉','Turn right','書店');
    await shot('ground-shop');
    await press('到達已錄位置後繼續', 'Continue after reaching a recorded position');
    await press('KFC 分叉，由萬寧行過嚟嘅方向', 'KFC 分叉, facing as you approach from 萬寧');
    if (fromHome) await checkReturnPhoto(false);
    await press('我已到達，開始核對', 'I’m here, check position');
    if (fromHome) await checkReturnPhoto(true);
    await press('位置及面向相同，繼續', 'Same position and facing, continue');
    Future<void> liftPassage(String zh, String en, String wait, String group, String floor, String exit) async {
      await approach(zh,en);
      if (directLift) {
        h.ocr=[wait];
        await press('拍攝升降機候梯位置','Capture lift waiting point');
        await enter('位置名稱','Position name',wait,name:true);
        await press('確認記低','Confirm and record');
        await control('確認候梯位置','Confirm waiting point');
        await lift(group,floor,exit,waitingDialogOpen:true);
      } else {
        await fork(wait);
        await lift(group,floor,exit);
      }
      await onLiftPaired?.call(this,group,floor,exit);
    }
    await liftPassage('左轉', 'Turn left', 'A候梯','A組','L1','A出口');
    await liftPassage('直行', 'Straight', 'B候梯','B組','L3','B出口');
    await shopPassage('直行','Straight','三樓測試店');
    await notPublished();
    await shot('top-shop');
    final exact = await h.persisted();
    expect(exact.entry.draftId, initial.entry.draftId);
    expect(
      exact.snapshot.map!.floors.values.map((f) => f.label),
      orderedEquals(['地下', 'L1', 'L3']),
    );
    expect(exact.snapshot.map!.segments, hasLength(5));
    expect(exact.snapshot.map!.shops, hasLength(2));
    expect(exact.snapshot.views, hasLength(14));
    expect(
      exact.snapshot.map!.segments.values.expand((e) => e.intermediateViewIds),
      hasLength(1),
    );
    expect(
      exact.snapshot.map!.lifts.values.every((lift) => lift.exitId != null),
      isTrue,
    );
    await press('完成錄製，檢查路線', 'Finish recording and review route');
    await h.wait(find.byType(MallTopologyPage));
    final review = t.widget<MallTopologyPage>(find.byType(MallTopologyPage));
    expect(review.unsaved, isTrue);
    expect(
      jsonEncode(review.map.toMap()),
      jsonEncode(exact.snapshot.map!.toMap()),
    );
    await h.expectNoPublished();
    await shot('complete-unsaved-topology');
    expect(review.canSave, isTrue);
    if(fromHome){
      await press('去程同回程錄好未？','Review recorded outbound and return journeys');
      await h.wait(find.byKey(const ValueKey('mall-assessment-outbound')));
      expect(find.byKey(const ValueKey('mall-assessment-return')),findsOneWidget);
      await shot('review-outbound-and-missing-return');
    }
    await onDraftReview?.call(this);
    await control('儲存路線', 'Save route');
    await h.expectNoPublished();
    await press('儲存路線', 'Save route');
    // Never close or retry a potentially committed publication while the
    // recording page is still busy. Verify the actual transition first.
    for (
      var i = 0;
      i < 1000 && find.byType(MallRecordPage).evaluate().isNotEmpty;
      i++
    ) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(
      find.byType(MallRecordPage),
      findsNothing,
      reason: 'One real Save must finish and leave the recorder.',
    );
    // G76 returns a verified publication receipt, not necessarily a lazy
    // standalone list tile with the map name on a compact screen.
    final receipt = find.byKey(const ValueKey('mall-after-publication'));
    await h.wait(receipt);
    final title = find.descendant(
      of: receipt,
      matching: find.text(l(
        '已儲存「${h.mapName}」：下一步',
        '“${h.mapName}” saved: next steps',
      )),
    );
    expect(title, findsOneWidget);
    expect(find.text(l(
      '路線已儲存。建議由另一位組員試行一次。請有人陪同。',
      'Route saved. Ask another team member to walk-test it with a companion.',
    )), findsOneWidget);
    await t.ensureVisible(title);
    await t.pump();
    expect(title.hitTestable(), findsOneWidget);
    final receiptEntries = (await t.runAsync(h.store.list))!;
    expect(receiptEntries, hasLength(1));
    final receiptEntry = receiptEntries.single;
    expect(receiptEntry.id, exact.snapshot.mapId);
    expect(receiptEntry.name, h.mapName);
    expect(receiptEntry.activeVersion, 1);
    expect(receiptEntry.revision, 1);
    expect(receiptEntry.versions, [1]);
    final receiptMap = (await t.runAsync(() => h.store.readCurrent(receiptEntry.id)))!;
    expect(receiptMap.map.id, exact.snapshot.mapId);
    expect(receiptMap.version, 1);
    expect(receiptMap.revision, 1);
    expect(await t.runAsync(() => h.store.isCurrent(receiptMap)), isTrue);
    debugPrintSynchronously('G76_P4_AUTHENTICATED_RECEIPT ${receiptMap.map.id} v${receiptMap.version}/r${receiptMap.revision}');
    if(fromHome)await shot('successful-publication-before-restart');
    await h.close();
    await h.reopen();
    final entries = (await t.runAsync(h.store.list))!;
    expect(entries, hasLength(1));
    expect(entries.single.versions, [1]);
    expect((await t.runAsync(h.journal.list))!, isEmpty);
    saved = (await t.runAsync(() => h.store.readCurrent(entries.single.id)))!;
    expect(saved.version, 1);
    expect(saved.map.id, exact.snapshot.mapId);
    expect(
      jsonEncode(saved.map.toMap()),
      jsonEncode(exact.snapshot.map!.toMap()),
    );
    expect(
      jsonEncode(saved.views.map((v) => v.toMap()).toList()),
      jsonEncode(exact.snapshot.views.map((v) => v.toMap()).toList()),
    );
    selected = map.search('三樓測試店').single;
    final recordedStart = map.starts.values.singleWhere(
      (s) => map.anchorNode(s.id)!.name == '萬寧',
    );
    expect(
      map
          .itinerary(recordedStart.id, selected.id)!
          .liftLegs
          .map((leg) => map.floors[leg.targetFloorId]!.label),
      orderedEquals(['L1', 'L3']),
    );
    expect(h.cloud, isEmpty);
    debugPrintSynchronously(
      'P4_RECORD ${jsonEncode({'language': locale, 'viewport': viewport, 'typeAll': typeAll, 'taps': h.taps, 'inputs': h.inputs, 'prefilledNames': prefilledNames, 'prefilledSigns': prefilledSigns, 'captureReplies': h.sequence, 'captureRequests': h.native.calls.where((c) => c == 'captureKeyframe').length, 'persistedViews': saved.views.length, 'cameraLeases': h.leases, 'publishedVersions': entries.single.versions, 'checkpoints': shots, 'cloud': h.cloud.length})}',
    );
  }

  Uint8List feature(String view) =>
      saved.media[saved.views.singleWhere((v) => v.viewId == view).featureSha]!;
  Uint8List image(String view) =>
      saved.media[saved.views.singleWhere((v) => v.viewId == view).imageSha]!;
  GuideStatus get status => t.widget<GuideStatus>(
    find.byWidgetPredicate((w) => w is GuideStatus && w.navigationCard),
  );
  String get goal =>
      t.widget<GuideRouteHeading>(find.byType(GuideRouteHeading)).destination!;
  bool get directional => [
    Icons.turn_left_rounded,
    Icons.turn_right_rounded,
    Icons.arrow_upward_rounded,
  ].contains(status.icon);
  // The active cue's short, visible action and its full landmark/evidence
  // are one instruction. Large text may move evidence into scrollable detail,
  // but may not drop it from visual reading or the actual semantics node.
  Future<void> requireRecordedStartCue() async {
    const landmark = '萬寧';
    final forward = l('直行', 'Go straight');
    final primary = status.message;
    final full = status.semanticMessage ?? primary;
    expect(full, contains(landmark));
    expect(full, contains(forward));
    expect(primary, contains(forward));

    final viewport = find.byKey(const ValueKey('guide-camera-scroll'));
    final primaryText = find.descendant(
      of: find.byType(GuideStatus),
      matching: find.text(primary),
    );
    expect(primaryText, findsOneWidget);
    expect(t.getSemantics(primaryText).getSemanticsData().label, contains(full));

    bool textVisible(Finder text, String whole, String fragment) {
      final rich = find.descendant(of: text, matching: find.byType(RichText));
      expect(rich, findsOneWidget);
      final paragraph = t.renderObject<RenderParagraph>(rich);
      expect(paragraph.didExceedMaxLines, isFalse);
      final start = whole.indexOf(fragment);
      expect(start, isNonNegative);
      final boxes = paragraph.getBoxesForSelection(TextSelection(
        baseOffset: start,
        extentOffset: start + fragment.length,
      ));
      expect(boxes, isNotEmpty);
      final screen = Offset.zero & t.view.physicalSize / t.view.devicePixelRatio;
      final bounds = t.getRect(viewport).intersect(screen).inflate(.5);
      return boxes.every((box) {
        final rect = Rect.fromPoints(
          paragraph.localToGlobal(box.toRect().topLeft),
          paragraph.localToGlobal(box.toRect().bottomRight),
        );
        return bounds.contains(rect.topLeft) &&
            bounds.contains(rect.bottomRight);
      });
    }

    expect(textVisible(primaryText, primary, primary), isTrue,
        reason: 'The primary walking action must fit the first viewport');
    if (h.english && h.compact) {
      expect(status.semanticMessage, full);
      expect(primary, isNot(contains(landmark)));
      final detail = find.text(full);
      expect(detail, findsOneWidget);
      // Exercise the real scroll viewport, rather than merely checking the
      // off-screen widget exists. The landmark must become readable without
      // authorizing another turn or changing the current cue.
      final scrolling = find.descendant(
        of: viewport,
        matching: find.byType(Scrollable),
      );
      final position = t.state<ScrollableState>(scrolling).position;
      final initial = position.pixels;
      await t.drag(viewport, const Offset(0, -120));
      await t.pump();
      expect(position.pixels, greaterThan(initial));
      for (var i = 0; i < 3 && !textVisible(detail, full, landmark); i++) {
        await t.drag(viewport, const Offset(0, -55));
        await t.pump();
      }
      expect(textVisible(detail, full, landmark), isTrue,
          reason: 'The verified start landmark must be readable after scrolling');
      expect(status.message, primary);
      expect(status.semanticMessage, full);
      await t.drag(viewport, const Offset(0, 300));
      await t.pump();
    }
  }

  Future<void> frame(
    String view, {
    bool stationary = true,
    String? ambiguous,
    List<String> words = const [],
  }) async {
    final expected = compared + 1;
    next = (
      view: view,
      steps: walkingSteps,
      stationary: stationary,
      ambiguous: ambiguous,
      words: words,
    );
    await t.pump(const Duration(milliseconds: 801));
    for (var i = 0; i < 200 && compared < expected; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(compared, expected);
    for (var i = 0; i < 45; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> walk(MallSegment segment, {bool terminal = false}) async {
    for (final mid in segment.intermediateViewIds) {
      walkingSteps += 3;
      await frame(mid, stationary: false);
      expect(goal, contains(selected.name));
      expect(find.text(l('完成導航', 'Finish guidance')), findsNothing);
    }
    walkingSteps += 3;
    await frame(segment.approachViewId, stationary: false);
    walkingSteps += 3;
    await frame(segment.endViewId, stationary: terminal);
    if (terminal) await frame(segment.endViewId);
  }

  Future<void> ride(MallLiftLeg leg) async {
    final floor = map.floors[leg.targetFloorId]!.label;
    await h.wait(find.textContaining(l('升降機去 $floor', 'to $floor')));
    expect(directional, isFalse);
    final view = map.anchorView(leg.exitId)!;
    await frame(view, words: [floor == 'L1' ? 'L3' : '99/F']);
    expect(directional, isFalse);
    await frame(view, words: [leg.lift.floorSign!]);
    expect(directional, isFalse);
    await frame(view, words: [leg.lift.floorSign!]);
    await shot('navigation-lift-$floor');
  }

  void attachNavigationReplies() {
    preview.value = h.grid;
    h.native.changeCapture = (result) {
      final frame = next;
      if (frame == null) return {'status': 'no_frame'};
      next = null;
      current = frame;
      final resultFrame = photoReply(
        result,
        image(frame.view),
        ++delivered,
        steps: frame.steps,
      );
      final header = resultFrame['header'] as Map;
      if (frame.stationary) {
        header['stationaryHostSeconds'] = 100.0 + delivered - .05;
      } else {
        header.remove('stationaryHostSeconds');
      }
      preview.value = image(frame.view);
      return resultFrame;
    };
    const channel = MethodChannel('hk.pathguide/route_landmark');
    h.native.messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'cancel') return null;
      final args = Map<String, Object?>.from(call.arguments as Map);
      if (call.method == 'analyze') {
        return analyzeReply(args, feature(current.view), text: current.words);
      }
      expect(call.method, 'compare');
      compared++;
      return {
        ...args,
        'status': 'ok',
        'distances': [
          for (final ref in (args['references'] as List).cast<Uint8List>())
            if (listEquals(ref, args['query'] as Uint8List))
              2.0
            else if (current.ambiguous != null &&
                listEquals(ref, feature(current.ambiguous!)))
              3.0
            else
              20.0,
        ],
      };
    });
  }
  Future<void> navigate({Future<void> Function(Journey)? openFromHome}) async {
    final tapsBefore = h.taps, leasesBefore = h.leases, shotsBefore = shots;
    await h.settings.setNavigationRecognition(false);
    await h.settings.rememberIndoorDestination(
      jsonEncode([map.id, selected.id]),
      favorite: true,
    );
    attachNavigationReplies();
    if (openFromHome!=null) { await openFromHome(this); } else {
    final theme = await g15CaptureTheme(t, measureRealLayout: true);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = h.compact
        ? const Size(320, 568)
        : const Size(430, 932);
    await t.pumpWidget(
      MaterialApp(
        theme: theme,
        debugShowCheckedModeBanner: false,
        builder: (context, page) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(h.compact ? 2 : 1)),
          child: page!,
        ),
        home: MallPage(
          settings: h.settings,
          openStore: () async => h.store,
          management: false,
          previewBuilder: (_) => ValueListenableBuilder(
            valueListenable: preview,
            builder: (_, bytes, _) =>
                Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
          ),
        ),
      ),
    );
    }
    final shortcut =
        '${selected.name} · ${map.name} · ${map.floors[selected.floorId]!.label}';
    await h.wait(find.text(shortcut));
    await press(shortcut, shortcut);
    expect(h.leases, leasesBefore);
    await press('開始導航', 'Start guidance');
    await h.wait(find.byType(MallGuidancePage));
    expect(goal, contains(selected.name));
    expect(directional, isFalse);
    expect(h.leases, leasesBefore + 1);
    final initial = map.starts.values
        .singleWhere((s) => map.anchorNode(s.id)!.name == '萬寧')
        .id;
    final fork = map.segments.values
        .singleWhere((s) => map.nodes[s.toId]!.name == 'KFC 分叉')
        .id;
    final startView = map.anchorView(initial)!;
    await frame(startView, stationary: false);
    expect(directional, isFalse);
    await frame(startView, ambiguous: map.anchorView(fork));
    expect(directional, isFalse);
    await frame(startView);
    expect(directional, isFalse);
    await frame(startView);
    await requireRecordedStartCue();
    final path = map.itinerary(initial, selected.id)!;
    expect(path.liftLegs, hasLength(2));
    for (var i = 0; i < path.legs.length; i++) {
      final leg = path.legs[i];
      if (leg is MallWalkLeg) {
        await walk(leg.segment, terminal: i == path.legs.length - 1);
      }
      if (leg is MallLiftLeg) await ride(leg);
    }
    await control('完成導航', 'Finish guidance');
    expect(
      find.textContaining(l('已到 三樓測試店', 'recorded entrance for 三樓測試店')),
      findsWidgets,
    );
    expect(
      find.text(l('開始回程', 'Start return trip')),
      findsNothing,
    );
    await shot('navigation-actual-recorded-arrival');
    await press('完成導航', 'Finish guidance');
    expect(h.cloud, isEmpty);
    debugPrintSynchronously(
      'P4_NAV ${jsonEncode({'language': locale, 'viewport': viewport, 'taps': h.taps - tapsBefore, 'syntheticFrames': delivered, 'compareCalls': compared, 'cameraLeases': h.leases - leasesBefore, 'checkpoints': shots - shotsBefore, 'cloud': h.cloud.length, 'samePublishedVersion': saved.version})}',
    );
  }
}

void main() {
  for (final variant in [
    (english: false, compact: false, typeAll: true),
    (english: false, compact: false, typeAll: false),
    (english: true, compact: true, typeAll: false),
  ]) {
    testWidgets(
      'P4 same actual three-floor companion journey ${variant.english
          ? "en compact prefill"
          : variant.typeAll
          ? "zh normal same inputs"
          : "zh normal verified prefills"}',
      (t) async {
        final h = G60GuidedHost(
          t,
          mapName: '驗收測試商場',
          english: variant.english,
          compact: variant.compact,
        );
        await h.setup();
        final journey = Journey(h, typeAll: variant.typeAll);
        final semantics = t.ensureSemantics();
        try {
          await journey.record();
          await journey.navigate();
          expect(t.takeException(), isNull);
        } finally {
          await h.close();
          journey.preview.dispose();
          semantics.dispose();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
