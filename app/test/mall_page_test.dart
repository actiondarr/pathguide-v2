import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/vision/camera_health.dart';
import 'package:pathguide/vision/detection.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'support/h5_runtime_controls.dart';
import 'support/yolo26_fixture.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'recognition_session_test.dart' as vision;
import 'route_camera_fixture.dart';
import 'support/mall_fixture.dart';
import 'support/g15_capture.dart';
import 'support/pump_real_io.dart';

Future<void> waitFor(WidgetTester tester, Finder target) async {
  for (var attempt = 0; attempt < 1200; attempt++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (target.evaluate().isNotEmpty &&
        find.byType(LinearProgressIndicator).evaluate().isEmpty) {
      await tester.pumpAndSettle();
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
  expect(
    target,
    findsOneWidget,
    reason: find
        .byType(Text)
        .evaluate()
        .map((element) => (element.widget as Text).data)
        .whereType<String>()
        .join(' | '),
  );
}

Future<void> tapLabel(WidgetTester tester, String label) async {
  await tester.pumpAndSettle();
  final target = find.text(label);
  if (label == '我已到達，開始核對' || label == 'I’m here, check position') {
    // Decoding the original photograph runs outside the widget fake clock.
    // Do not scroll the previous page while waiting for the comparison.
    for (var i = 0; i < 500 && target.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(target, findsOneWidget);
    await tester.pumpAndSettle();
  }
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      130,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pump(const Duration(milliseconds: 350));
}

Finder field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Future<void> fill(WidgetTester tester, String label, String value) =>
    tester.enterText(field(label), value);

Future<void> openPositionMenu(WidgetTester tester) async {
  final menu = find.byType(DropdownButton<String>).last;
  await tester.ensureVisible(menu);
  await tester.pumpAndSettle();
  await tester.tap(menu);
  await tester.pumpAndSettle();
}

Map<String, Object?> photoReply(
  Map<String, Object?> result,
  Uint8List grid,
  int sequence, {
  int? steps,
}) {
  final image = Uint8List.fromList([
    ...grid.take(2),
    255,
    254,
    0,
    3,
    sequence,
    ...grid.skip(2),
  ]);
  return {
    ...result,
    'jpeg': image,
    'width': 64,
    'height': 64,
    'byteCount': image.length,
    'sha256': sha256.convert(image).toString(),
    'header': {
      ...result['header'] as Map,
      'sequence': sequence,
      'rawWidth': 64,
      'rawHeight': 64,
      'uprightWidth': 64,
      'uprightHeight': 64,
      'ageMs': 1.0,
      'capturedHostSeconds': 100.0 + sequence - 0.001,
      'nativeNowHostSeconds': 100.0 + sequence,
      if (steps != null) ...{
        if (steps == 12) 'stationaryHostSeconds': 100.0 + sequence - 0.05,
        'walkingStatus': 'available',
        'walkingSteps': steps,
      },
    },
  };
}

Map<String, Object?> analyzeReply(
  Map<String, Object?> args,
  Uint8List feature, {
  List<String> text = const ['書局 OCR'],
}) => {
  ...args,
  'status': 'ok',
  'feature': feature,
  'featureSha': sha256.convert(feature).toString(),
  'text': args['includeText'] == false ? <String>[] : text,
  'ocrRevision': 3,
  'manualFloorConfirmationRequired': true,
};

void main() {
  testWidgets(
    'indoor shortcuts use current map, deduplicate and go directly to confirmation',
    (tester) async {
      final fork = MallFork();
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('mall-shortcuts-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final (store, saved) = (await tester.runAsync(() async {
        final store = await MallStore.open(root: root, vault: TestVault());
        return (store, await store.saveRecording(fork.recording));
      }))!;
      final key = jsonEncode([saved.map.id, fork.bookShop.id]);
      final settings = AppSettings.memory();
      await settings.rememberIndoorDestination(key, favorite: true);
      await settings.rememberIndoorDestination(key);
      await tester.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(tester),
          debugShowCheckedModeBanner: g15CaptureFolder.isEmpty,
          home: MallPage(
            settings: settings,
            openStore: () async => store,
            management: false,
          ),
        ),
      );
      final label = [
        fork.bookShop.name,
        saved.map.name,
        saved.map.floors[fork.bookShop.floorId]!.label,
      ].join(' · ');
      await waitFor(tester, find.text(label));
      expect(find.text(label), findsOneWidget);
      expect(find.text('新增商場並錄路'), findsNothing);
      expect(
        tester.getSemantics(find.text(label)).flagsCollection.isButton,
        isTrue,
      );
      await tapLabel(tester, label);
      await waitFor(tester, find.text('開始導航'));
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      expect(find.byType(MallGuidancePage), findsNothing);
      await tapLabel(tester, '選擇我身處嘅位置');
      await waitFor(tester, find.text('請選擇實際出發位置'));
      expect(find.text('開始導航'), findsNothing);
      await openPositionMenu(tester);
      await tapLabel(tester, '地下 · 萬寧 · 向 KFC');
      await waitFor(tester, find.text('開始導航'));
      expect(find.text('去書店嘅路線已計好。'), findsOneWidget);
      await captureG15(tester, '11-indoor-destination-confirm');
      expect(
        find.byType(MallGuidancePage),
        findsNothing,
        reason: 'A shortcut selects the destination but never starts an unconfirmed walk.',
      );
      expect(find.text('補錄本商場'), findsNothing);
      await tapLabel(tester, '取消收藏室內目的地');
      expect(settings.indoorFavorites, isEmpty);
      expect(settings.indoorRecent, [key]);
    },
  );

  testWidgets(
    'photographed start suggests a name and keeps the chosen direction after a pause',
    (tester) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('mall-start-pause-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final store = (await tester.runAsync(
        () => MallStore.open(root: root, vault: TestVault()),
      ))!;
      final draft = MallRecording(
        id: 'mall',
        name: '測試商場',
        floor: MallFork.floor,
      );
      final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
          .readAsBytesSync();
      final native = RouteNativeFixture()
        ..changeCapture = (result) => photoReply(result, grid, 1);
      native.attach();
      addTearDown(native.detach);
      const vision = MethodChannel('hk.pathguide/route_landmark');
      native.messenger.setMockMethodCallHandler(
        vision,
        (call) async => call.method == 'cancel'
            ? null
            : analyzeReply(
                Map<String, Object?>.from(call.arguments as Map),
                Uint8List.fromList([1, 2, 3]),
                text: [' 萬寧 ', '萬寧', 'MANNINGS'],
              ),
      );
      addTearDown(
        () => native.messenger.setMockMethodCallHandler(vision, null),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MallRecordPage(
            settings: AppSettings.memory(),
            recording: draft,
            store: store,
            previewBuilder: (_) => const SizedBox(),
          ),
        ),
      );
      await tapLabel(tester, '開啟錄路相機');
      await tapLabel(tester, '記錄起點');
      expect(native.calls, isNot(contains('startObjects')));
      expect(native.current?['trackWalking'], isNot(true));
      expect(find.text('導航時辨識'), findsNothing);
      await waitFor(tester, find.text('起點名稱'));
      expect(tester.widget<TextField>(field('起點名稱')).controller!.text, '萬寧');
      final directions = find.byType(SegmentedButton<MallDirection>);
      expect(
        tester.widget<SegmentedButton<MallDirection>>(directions).selected,
        {MallDirection.straight},
      );
      expect(
        tester
            .widget<SegmentedButton<MallDirection>>(directions)
            .segments
            .map((segment) => segment.value),
        [MallDirection.left, MallDirection.straight, MallDirection.right],
      );
      await tapLabel(tester, '左');
      expect(native.capturedResponse, isNotNull);
      final captured = native.capturedResponse;
      native.sendEvent('paused');
      await waitFor(tester, find.text('相機已暫停。'));
      await fill(tester, '起點名稱', 'A 入口');
      await tapLabel(tester, '確認記低');
      expect(
        draft.hasStart,
        isTrue,
        reason: 'Reopening must show the saved start as a place to resume.',
      );
      expect(
        draft.incomingId,
        isNull,
        reason: 'An interrupted camera must not authorize a new segment.',
      );
      expect(native.capturedResponse, same(captured));
      await tapLabel(tester, '開啟錄路相機');
      await waitFor(tester, find.text('到達已錄位置後繼續'));
      expect(find.text('記錄起點'), findsNothing);
      await tapLabel(tester, '到達已錄位置後繼續');
      await tapLabel(tester, 'A 入口，拍攝方向左邊');
      await tapLabel(tester, '我已到達，開始核對');
      await tapLabel(tester, '位置及面向相同，繼續');
      await waitFor(tester, find.text('已記低 A 入口'));
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'companion records a fork, then a reopened app plans two shared routes',
    (tester) async {
      tester.view.physicalSize = const Size(450, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('mall-ui-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final vault = TestVault();
      var cameraSequence = 0;
      var recognized = <String>['書局 OCR'];
      final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
          .readAsBytesSync();
      final native = RouteNativeFixture()
        ..changeCapture = (result) =>
            photoReply(result, grid, ++cameraSequence);
      native.attach();
      addTearDown(native.detach);
      const vision = MethodChannel('hk.pathguide/route_landmark');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(vision, (call) async {
            if (call.method == 'cancel') return null;
            final args = Map<String, Object?>.from(call.arguments as Map);
            final feature = Uint8List.fromList([cameraSequence, 1, 2]);
            return analyzeReply(args, feature, text: recognized);
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(vision, null),
      );

      final settings = AppSettings.memory();
      final screenshotTheme = await g15CaptureTheme(tester);
      Widget app() => MaterialApp(
        theme: screenshotTheme,
        debugShowCheckedModeBanner: g15CaptureFolder.isEmpty,
        home: MallPage(
          settings: settings,
          openStore: () => MallStore.open(root: root, vault: vault),
          previewBuilder: (_) => const SizedBox(),
        ),
      );

      await tester.pumpWidget(app());
      await waitFor(tester, find.text('新增商場並錄路'));
      expect(native.current, isNull);
      await tapLabel(tester, '新增商場並錄路');
      await fill(tester, '商場名稱', '測試商場');
      await fill(tester, '樓層名稱', '地下');
      await tapLabel(tester, '繼續錄路');
      await tapLabel(tester, '開啟錄路相機');
      await tapLabel(tester, '記錄起點');
      await waitFor(tester, find.text('起點名稱'));
      await fill(tester, '起點名稱', '萬寧');
      await tapLabel(tester, '右');
      await tapLabel(tester, '確認記低');
      await waitFor(tester, find.text('已記低 萬寧'));
      expect(find.text('記錄起點'), findsNothing);
      expect(find.text('揀下一段要行嘅方向。以目前記錄嘅面向為準。'), findsOneWidget);
      expect(find.text('完成錄製，檢查路線'), findsOneWidget);

      Future<void> more(String action) async {
        await tapLabel(tester, '更多操作');
        await tapLabel(tester, action);
      }

      Future<void> approach(String direction) async {
        await tapLabel(tester, direction);
        expect(find.text('拍攝固定位置／分叉'), findsNothing);
        expect(find.text('拍攝目的地店門'), findsNothing);
        expect(find.text('完成錄製，檢查路線'), findsNothing);
        await captureG15(tester, '13-indoor-record-approach');
        await tapLabel(tester, '拍攝到達前嘅畫面');
        await waitFor(tester, find.text('拍攝固定位置／分叉'));
        expect(find.text('拍攝目的地店門'), findsOneWidget);
        expect(find.text('拍攝到達前嘅畫面'), findsNothing);
        expect(find.text('重拍到達前嘅畫面'), findsNothing);
        expect(find.text('拍沿路店招'), findsNothing);
      }

      Future<void> door(String name, String side, {String aliases = ''}) async {
        final capturesBefore = cameraSequence;
        await tapLabel(tester, '拍攝目的地店門');
        await waitFor(tester, field('目的地名稱'));
        final input = tester.widget<TextField>(field('目的地名稱'));
        expect(input.controller!.text, recognized.firstOrNull ?? '');
        if (recognized.length > 1) {
          await tapLabel(tester, '用「$name」做目的地名稱');
          expect(input.controller!.text, name);
        } else {
          await fill(tester, '目的地名稱', name);
        }
        if (aliases.isNotEmpty) await fill(tester, '別名，用逗號分隔', aliases);
        await tapLabel(tester, '入口位於行走方向嘅邊一側');
        await tapLabel(tester, side);
        await tapLabel(tester, '確認目的地');
        await waitFor(tester, find.text('已記錄目的地：$name'));
        expect(find.text('由目前位置繼續錄路'), findsOneWidget);
        expect(find.text('到達已錄位置後繼續'), findsOneWidget);
        expect(find.text('完成錄製，檢查路線'), findsOneWidget); // one finish action
        expect(cameraSequence, capturesBefore + 1);
      }

      await approach('直行');
      final preview = find.byKey(const ValueKey('mall-record-preview'));
      final recordBody = find
          .ancestor(of: preview, matching: find.byType(SafeArea))
          .first;
      final normalRatio =
          tester.getSize(preview).height / tester.getSize(recordBody).height;
      expect(normalRatio, inInclusiveRange(0.60, 0.70));
      expect(find.text('拍攝固定位置／分叉').hitTestable(), findsOneWidget);
      expect(find.text('拍攝目的地店門').hitTestable(), findsOneWidget);
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pumpAndSettle();
      final compactPreview = tester.getRect(preview);
      expect(
        compactPreview.height,
        lessThan(tester.getSize(recordBody).height / 2),
      );
      await tester.ensureVisible(find.text('拍攝固定位置／分叉'));
      await tester.pumpAndSettle();
      expect(tester.getRect(preview), compactPreview);
      expect(find.text('拍攝固定位置／分叉').hitTestable(), findsOneWidget);
      expect(find.text('拍攝目的地店門').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester.view.physicalSize = const Size(450, 900);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      final capturesBeforeRetake = cameraSequence;
      await more('重拍到達前嘅畫面');
      await waitFor(tester, find.text('拍攝固定位置／分叉'));
      expect(cameraSequence, capturesBeforeRetake + 1);
      recognized = ['優惠', 'KFC 分叉'];
      await tapLabel(tester, '拍攝固定位置／分叉');
      await waitFor(tester, find.text('確認分叉'));
      final positionName = tester.widget<TextField>(field('位置名稱')).controller!;
      expect(positionName.text, '優惠');
      await tapLabel(tester, '用「KFC 分叉」做位置名稱');
      expect(positionName.text, 'KFC 分叉');
      await tapLabel(tester, '確認記低');
      await waitFor(tester, find.text('已記低 KFC 分叉'));
      final left = tester.getCenter(find.text('左轉'));
      final straight = tester.getCenter(find.text('直行'));
      final right = tester.getCenter(find.text('右轉'));
      expect([left.dy, right.dy], [straight.dy, straight.dy]);
      expect(left.dx, lessThan(straight.dx));
      expect(straight.dx, lessThan(right.dx));
      await tapLabel(tester, '左轉');
      expect(find.text('錄製方向 左轉'), findsOneWidget);
      expect(find.text('取消呢段'), findsNothing);
      await more('取消呢段');
      expect(find.text('完成錄製，檢查路線'), findsOneWidget);
      recognized = ['書局 OCR'];
      await more('拍沿路店招');
      await waitFor(tester, field('店名'));
      expect(tester.widget<TextField>(field('店名')).controller!.text, '書局 OCR');
      await tapLabel(tester, '稍後覆核');

      await approach('右轉');
      await tester.tap(find.byTooltip('暫停相機'));
      await waitFor(tester, find.text('開啟錄路相機'));
      await tapLabel(tester, '開啟錄路相機');
      await waitFor(tester, find.text('到達已錄位置後繼續'));
      expect(find.text('拍攝目的地店門'), findsNothing);
      await tapLabel(tester, '到達已錄位置後繼續');
      await tapLabel(tester, 'KFC 分叉，由萬寧行過嚟嘅方向');
      await tapLabel(tester, '我已到達，開始核對');
      await tapLabel(tester, '位置及面向相同，繼續');
      await waitFor(tester, find.text('已記低 KFC 分叉'));
      await approach('右轉');
      recognized = ['書店 OCR'];
      await more('拍沿路店招');
      await waitFor(tester, field('店名'));
      expect(tester.widget<TextField>(field('店名')).controller!.text, '書店 OCR');
      await fill(tester, '店名', '書局');
      await tapLabel(tester, '採用店名');
      await waitFor(tester, find.text('已記低店招「書局」。'));
      recognized = ['優惠', '書店'];
      await door('書店', '右邊', aliases: '書局');
      expect(find.text('入口位於行走方向右邊。'), findsOneWidget);
      await tapLabel(tester, '到達已錄位置後繼續');
      expect(find.textContaining('選擇位置唔會自動定位'), findsOneWidget);
      Navigator.of(tester.element(find.byType(SimpleDialog))).pop();
      await tester.pumpAndSettle();
      expect(find.text('已記錄目的地：書店'), findsOneWidget);
      await tapLabel(tester, '由目前位置繼續錄路');
      await waitFor(tester, find.text('已記低 書店'));
      await approach('直行');
      recognized = ['咖啡店'];
      await door('咖啡店', '正前方');
      await tapLabel(tester, '到達已錄位置後繼續');
      await tapLabel(tester, 'KFC 分叉，由萬寧行過嚟嘅方向');
      await tapLabel(tester, '我已到達，開始核對');
      await tapLabel(tester, '位置及面向相同，繼續');
      await waitFor(tester, find.text('已記低 KFC 分叉'));
      await approach('直行');
      recognized = [];
      await door('眼鏡舖', '左邊');
      await tapLabel(tester, '完成錄製，檢查路線');
      await waitFor(tester, find.text('相機讀到 書局 OCR'));
      expect(find.textContaining('尚有 1 個店招未覆核').hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('相機讀到 書局 OCR')).dy,
        lessThan(tester.getTopLeft(find.text('已核對店名 書局')).dy),
      );
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '儲存路線'))
            .onPressed,
        isNull,
      );
      tester.view.physicalSize = const Size(430, 932);
      await tester.pumpAndSettle();
      await captureG15(tester, 'g111-s6-indoor-review-regular-zh');
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pumpAndSettle();
      expect(find.textContaining('尚有 1 個店招未覆核').hitTestable(), findsOneWidget);
      expect(find.text('儲存路線').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await captureG15(tester, 'g111-s6-indoor-review-compact-zh');
      tester.view.physicalSize = const Size(450, 900);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      await tapLabel(tester, '返回錄路');
      await tapLabel(tester, '開啟錄路相機');
      await more('加起點');
      await waitFor(tester, find.text('起點名稱'));
      expect(tester.widget<TextField>(field('起點名稱')).controller!.text, isEmpty);
      expect(find.text('相片未讀到文字，可以手動輸入。'), findsOneWidget);
      await fill(tester, '起點名稱', '第二入口');
      await tapLabel(tester, '確認記低');
      await waitFor(tester, find.text('已記低 第二入口'));
      await approach('直行');
      await tapLabel(tester, '拍攝固定位置／分叉');
      await waitFor(tester, find.text('確認分叉'));
      await openPositionMenu(tester);
      await tapLabel(tester, 'KFC 分叉');
      await tapLabel(tester, '確認記低');
      await waitFor(tester, find.text('接駁已錄走廊'));
      await tapLabel(tester, '接駁已錄走廊');
      await tapLabel(tester, '左轉，接往 書店');
      await tapLabel(tester, '完成錄製，檢查路線');
      await waitFor(tester, find.text('相機讀到 書局 OCR'));
      await waitFor(tester, find.text('已核對店名 書局'));
      await tapLabel(tester, '覆核店名');
      await fill(tester, '店名', '書店');
      await tapLabel(tester, '採用店名');
      expect(find.textContaining('個店招未覆核'), findsNothing);
      await tapLabel(tester, '儲存路線');
      await waitFor(tester, find.text('測試商場'));

      // Dispose the application and its store owner, then reopen from disk.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await tester.pumpWidget(app());
      await waitFor(tester, find.text('測試商場'));
      await tapLabel(tester, '測試商場');
      await waitFor(tester, find.text('搜尋店名、別名或舖號'));
      expect(find.text('地下 · 萬寧 · 拍攝方向右邊'), findsNothing);
      await fill(tester, '搜尋店名、別名或舖號', '書局');
      await tester.pump();
      await tapLabel(tester, '書店 · 地下');
      expect(find.text('去書店嘅路線已計好。'), findsNothing);
      expect(find.text('開始導航'), findsNothing);
      await openPositionMenu(tester);
      await tapLabel(tester, '地下 · 萬寧 · 拍攝方向右邊');
      await tester.pumpAndSettle();
      expect(find.text('去書店嘅路線已計好。'), findsOneWidget);
      expect(find.text('地下 · 萬寧 · 拍攝方向右邊'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '開始導航'), findsOneWidget);
      await tapLabel(tester, '路線詳情');
      expect(find.text('經 KFC 分叉'), findsOneWidget);
      await fill(tester, '搜尋店名、別名或舖號', '咖啡店');
      await tester.pump();
      await tapLabel(tester, '咖啡店 · 地下');
      expect(find.text('去咖啡店嘅路線已計好。'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '開始導航'), findsOneWidget);
      await tapLabel(tester, '路線詳情');
      expect(find.text('經 KFC 分叉'), findsOneWidget);
      expect(find.text('經 書店'), findsOneWidget);
      expect(find.text('經 咖啡店'), findsOneWidget);
      await fill(tester, '搜尋店名、別名或舖號', '');
      await tester.pump();
      await tapLabel(tester, '眼鏡舖 · 地下');
      expect(find.text('去眼鏡舖嘅路線已計好。'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '開始導航'), findsOneWidget);
      await tapLabel(tester, '路線詳情');
      expect(find.text('經 KFC 分叉'), findsOneWidget);
      expect(find.text('經 眼鏡舖'), findsOneWidget);
      await tapLabel(tester, '書店 · 地下');
      await openPositionMenu(tester);
      await tapLabel(tester, '地下 · 第二入口 · 沿拍攝方向');
      expect(find.text('去書店嘅路線已計好。'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '開始導航'), findsOneWidget);
      await tapLabel(tester, '路線詳情');
      expect(find.text('經 KFC 分叉'), findsOneWidget);
      await openPositionMenu(tester);
      await tapLabel(tester, '地下 · KFC 分叉 · 由 第二入口 行近嘅面向');
      expect(find.text('去書店嘅路線已計好。'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '開始導航'), findsOneWidget);
      await tapLabel(tester, '路線詳情');
      expect(find.text('經 KFC 分叉'), findsNothing);
      await tapLabel(tester, '補錄本商場');
      await tapLabel(tester, '繼續錄路');
      await waitFor(tester, find.byType(MallRecordPage));
      final reopenedDraft = tester
          .widget<MallRecordPage>(find.byType(MallRecordPage))
          .recording;
      final recordedSign = reopenedDraft.build().signs.values.singleWhere(
        (sign) => sign.name == '書局',
      );
      expect(recordedSign.segmentId, isNotNull);
      expect(recordedSign.shopId, isNotNull);
      expect(recordedSign.order, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  for (final english in [false, true]) {
    testWidgets(
      'a simple destination stays unsaved until one explicit Save (English: $english)',
      (tester) async {
        String label(String zh, String en) => english ? en : zh;
        final settings = AppSettings.memory(
          language: english ? AppLanguage.english : AppLanguage.chinese,
        );
        addTearDown(settings.dispose);
        final root = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('mall-door-save-'),
        ))!;
        addTearDown(() => root.delete(recursive: true));
        final store = (await tester.runAsync(
          () => MallStore.open(root: root, vault: TestVault()),
        ))!;
        final draft =
            MallRecording(id: 'notices', name: '測試商場', floor: MallFork.floor)
              ..recordStart(
                name: '入口',
                facing: '向前',
                capture: mallCapture('notices', 20),
              );
        final grid = File(
          'test/fixtures/route_camera/synthetic-detail-grid.jpg',
        ).readAsBytesSync();
        var sequence = 0;
        final native = RouteNativeFixture()
          ..changeCapture = (result) => photoReply(result, grid, ++sequence);
        native.attach();
        addTearDown(native.detach);
        const vision = MethodChannel('hk.pathguide/route_landmark');
        native.messenger.setMockMethodCallHandler(
          vision,
          (call) async => call.method == 'cancel'
              ? null
              : analyzeReply(
                  Map<String, Object?>.from(call.arguments as Map),
                  Uint8List.fromList([sequence, 1, 2]),
                ),
        );
        addTearDown(
          () => native.messenger.setMockMethodCallHandler(vision, null),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: await g15CaptureTheme(tester),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push<MallSavedMap>(
                    MaterialPageRoute(
                      builder: (_) => MallRecordPage(
                        settings: settings,
                        recording: draft,
                        store: store,
                        previewBuilder: (_) => const SizedBox(),
                      ),
                    ),
                  ),
                  child: const Text('開錄路頁'),
                ),
              ),
            ),
          ),
        );
        await tapLabel(tester, '開錄路頁');
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 568);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        final dockSemantics = tester.ensureSemantics();
        Finder action(String text) => text == label('直行', 'Straight')
            ? find.text(text)
            : find.bySemanticsLabel(text);
        Future<void> fixed(String text) async {
          final target = action(text);
          expect(target.hitTestable(), findsOneWidget);
          await tester.tap(target);
          await tester.pump(const Duration(milliseconds: 350));
        }

        await fixed(label('開啟錄路相機', 'Start recording camera'));
        await waitFor(tester, action(label('直行', 'Straight')));
        await fixed(label('直行', 'Straight'));
        await waitFor(
          tester,
          action(label('拍攝到達前嘅畫面', 'Photograph the view before arrival')),
        );
        expect(
          action(
            label('保留起點及方向，檢查路線', 'Keep start and direction, review route'),
          ).hitTestable(),
          findsOneWidget,
        );
        await fixed(label('拍攝到達前嘅畫面', 'Photograph the view before arrival'));
        await waitFor(
          tester,
          action(label('拍攝目的地店門', 'Capture destination entrance')),
        );
        final semantics = tester.ensureSemantics();
        try {
          await tester.pump();
          expect(
            find.bySemanticsLabel(
              label('拍攝目的地店門', 'Capture destination entrance'),
            ),
            findsOneWidget,
          );
        } finally {
          semantics.dispose();
        }
        expect(
          action(label('拍攝固定位置／分叉', 'Capture fixed position or junction'))
              .hitTestable(),
          findsOneWidget,
        );
        await captureG15(
          tester,
          'g111-u5-indoor-compact-${english ? 'en' : 'zh'}',
        );
        await fixed(label('拍攝目的地店門', 'Capture destination entrance'));
        // Modal destination details are independent from the recording dock.
        tester.view.physicalSize = const Size(430, 932);
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        await tester.pump(const Duration(milliseconds: 350));
        await waitFor(
          tester,
          find.text(label('確認目的地資料', 'Confirm destination details')),
        );
        await waitFor(tester, field(label('目的地名稱', 'Destination name')));
        await fill(tester, label('目的地名稱', 'Destination name'), '藥房');
        await tapLabel(
          tester,
          label('入口位於行走方向嘅邊一側', 'Entrance side as you approached'),
        );
        await tapLabel(tester, label('右邊', 'on your right'));
        await tapLabel(tester, label('確認目的地', 'Confirm destination'));
        await waitFor(
          tester,
          find.text(label('已記錄目的地：藥房', 'Destination recorded: 藥房')),
        );
        await captureG15(
          tester,
          'g111-u5-indoor-regular-${english ? 'en' : 'zh'}',
        );
        tester.view.physicalSize = const Size(320, 568);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        await tester.pumpAndSettle();
        await fixed(label('完成錄製，檢查路線', 'Finish recording and review route'));
        await waitFor(
          tester,
          find.text(label('檢查路線（未儲存）', 'Review route (not saved)')),
        );
        // Completing a simple recording cannot publish it. Inspect the same
        // route, then perform the distinct save action even at large text.
        expect((await tester.runAsync(store.list))!, isEmpty);
        await tester.pump(const Duration(milliseconds: 420));
        final save = find.byKey(const ValueKey('mall-topology-save-map'));
        expect(save, findsOneWidget);
        expect(
          find.descendant(
            of: save,
            matching: find.text(label('儲存路線', 'Save route')),
          ),
          findsOneWidget,
        );
        expect(save.hitTestable(), findsOneWidget);
        await tester.tap(save);
        await tester.pump(const Duration(milliseconds: 350));
        await waitFor(tester, find.text('開錄路頁'));
        expect(
          find.text(label('檢查店招（路線未儲存）', 'Review signs (route not saved)')),
          findsNothing,
        );
        final saved = (await tester.runAsync(
          () async => store.read((await store.list()).single),
        ))!;
        expect(saved.map.search('藥房'), hasLength(1));
        expect(saved.map.segments, hasLength(1));
        dockSemantics.dispose();
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }

  testWidgets('a cross-floor result names the shop, floor and coverage', (
    tester,
  ) async {
    final fork = MallFork();
    final root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('mall-floors-ui-'),
    ))!;
    addTearDown(() => root.delete(recursive: true));
    final store = (await tester.runAsync(() async {
      final store = await MallStore.open(root: root, vault: TestVault());
      final ground = await store.saveRecording(fork.recording);
      final draft = MallRecording(
        id: ground.map.id,
        name: ground.map.name,
        floor: const MallFloor('one', '一樓'),
        existing: ground,
      );
      draft.recordStart(
        name: '電梯外',
        facing: '向走廊',
        capture: mallCapture(ground.map.id, 21),
      );
      draft.beginSegment(MallDirection.straight);
      draft.recordApproach(mallCapture(ground.map.id, 22));
      draft.finishSegment(
        name: '一樓書店門外',
        capture: mallCapture(ground.map.id, 23),
        door: const MallDoorDetails(
          name: '書店',
          detail: '舖 102',
          side: MallSide.right,
        ),
      );
      await store.saveRecording(draft);
      return store;
    }))!;

    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: MallPage(
          settings: AppSettings.memory(),
          openStore: () async => store,
        ),
      ),
    );
    await waitFor(tester, find.text('測試商場'));
    await tapLabel(tester, '測試商場');
    await waitFor(tester, find.text('搜尋店名、別名或舖號'));
    final upstairs = find.widgetWithText(ListTile, '書店 · 一樓 · 舖 102');
    expect(upstairs, findsOneWidget);
    expect(tester.widget<ListTile>(upstairs).onTap, isNotNull);
    expect(find.text('開始導航'), findsNothing);
    final spoken = tester.getSemantics(upstairs).label;
    expect(spoken, contains('書店 · 一樓 · 舖 102'));
    expect(spoken, contains('已錄製 1 個可用起點'));
    await tapLabel(tester, '書店 · 一樓 · 舖 102');
    expect(find.text('一樓 · 電梯外 · 向走廊'), findsOneWidget);
    expect(find.text('唯一已錄步行起點'), findsOneWidget);
    expect(find.text('開始導航').hitTestable(), findsOneWidget);
    await tapLabel(tester, '更改起點／已在店門');
    await openPositionMenu(tester);
    expect(find.textContaining('地下 · 萬寧'), findsNothing);
    expect(find.textContaining('地下 · KFC'), findsNothing);
    semantics.dispose();
  });

  testWidgets(
    'camera replay reaches the guidance screen and announces only verified cues',
    (tester) async {
      // The app only speaks the post-help hint in the foreground.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final fork = MallFork();
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('mall-guidance-ui-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final (store, saved) = (await tester.runAsync(() async {
        final store = await MallStore.open(root: root, vault: TestVault());
        return (store, await store.saveRecording(fork.recording));
      }))!;
      final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
          .readAsBytesSync();
      var sequence = 0, compared = 0, activeReference = 0, textRequests = 0;
      var noFramePolls = 0;
      final preferences = AppSettings.memory();
      final detectors = <vision.Camera>[];
      var walkingStatus = 'denied';
      String? cameraHealth;
      final deliveredHealth = <(int, String)>[];
      (int, int)? next;
      bool confirmedStill = false;
      final native = RouteNativeFixture()
        ..changeCapture = (result) {
          final sample = next;
          if (sample == null) {
            noFramePolls++;
            return {'status': 'no_frame'};
          }
          next = null;
          activeReference = sample.$1;
          final reply = photoReply(result, grid, ++sequence, steps: sample.$2);
          (reply['header'] as Map)['walkingStatus'] = walkingStatus;
          if (confirmedStill) {
            (reply['header'] as Map)['stationaryHostSeconds'] =
                100.0 + sequence - 0.05;
          }
          if (cameraHealth != null) {
            (reply['header'] as Map)['cameraHealth'] = cameraHealth;
            deliveredHealth.add((sequence, cameraHealth!));
          }
          return reply;
        };
      native.attach();
      addTearDown(native.detach);
      const channel = MethodChannel('hk.pathguide/route_landmark');
      final messenger = native.messenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'cancel') return null;
        final args = Map<String, Object?>.from(call.arguments as Map);
        if (call.method == 'analyze') {
          if (args['includeText'] != false) textRequests++;
          return analyzeReply(
            args,
            Uint8List.fromList(utf8.encode('feature $activeReference')),
          );
        }
        compared++;
        return {
          ...args,
          'status': 'ok',
          'distances': [
            for (final reference in args['references'] as List)
              listEquals(reference as Uint8List, args['query'] as Uint8List)
                  ? 2.0
                  : 20.0,
          ],
        };
      });
      final announcements = <String>[];
      messenger.setMockDecodedMessageHandler<Object?>(
        SystemChannels.accessibility,
        (Object? value) async {
          if (value is Map && value['type'] == 'announce') {
            announcements.add((value['data'] as Map)['message'] as String);
          }
          return null;
        },
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockDecodedMessageHandler(
          SystemChannels.accessibility,
          null,
        );
      });
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(
            accessibleNavigation: true,
            supportsAnnounce: true,
          );
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: await g15CaptureTheme(tester),
          debugShowCheckedModeBanner: g15CaptureFolder.isEmpty,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push<MallSavedMap>(
                  MaterialPageRoute(
                    builder: (_) => MallGuidancePage(
                      settings: preferences,
                      store: store,
                      saved: saved,
                      visionFactory: (feed) {
                        final source = vision.Camera();
                        if (detectors.isNotEmpty) {
                          source.ready.complete(
                            const VisionSourceStatus(
                              ok: true,
                              message: 'ready',
                            ),
                          );
                        }
                        detectors.add(source);
                        return source;
                      },
                      startId: fork.start.id,
                      shopId: fork.bookShop.id,
                      previewBuilder: (_) => const SizedBox(),
                    ),
                  ),
                ),
                child: const Text('Enter guidance'),
              ),
            ),
          ),
        ),
      );
      await tapLabel(tester, 'Enter guidance');
      await waitFor(tester, find.text('暫停室內導航'));
      expect(native.current?['trackWalking'], isTrue);
      expect(announcements.last, contains('地下 · 萬寧 · 向 KFC'));
      expect(announcements.last, startsWith('開始室內導航，目的地：書店，地下。'));
      expect(detectors, hasLength(1));
      expect(find.text('記錄回饋'), findsNothing);
      await preferences.setFeedbackEnabled(true);
      await tester.pumpAndSettle();
      expect(find.text('記錄回饋').hitTestable(), findsOneWidget);
      await captureG15(tester, 'g18-diagnostic-direct');
      await preferences.setFeedbackEnabled(false);
      await tester.pumpAndSettle();
      expect(find.text('記錄回饋'), findsNothing);
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      bool askEnabled() =>
          tester
              .widget<OutlinedButton>(
                find.byKey(const ValueKey('ask-guide-view')),
              )
              .onPressed !=
          null;
      expect(askEnabled(), isFalse);
      detectors.first.ready.complete(
        const VisionSourceStatus(ok: true, message: 'ready'),
      );
      await tester.pump();
      expect(
        askEnabled(),
        isFalse,
        reason: 'Ready without a fresh frame is not usable.',
      );
      await tester.pump();
      expect(find.text('等候最新辨識畫面'), findsOneWidget);
      final base = DateTime.now().millisecondsSinceEpoch;
      void emitRecognitionFrame(
        CameraViewIssue health,
        int at, {
        String mode = 'dual_trial',
      }) {
        detectors.first.events.add(
          VisionFrame(
            cameraHealth: health,
            observedAtMs: base + at,
            modelMode: mode,
            // This callback observed the primary group, not merely a mode change.
            observedClassIds: y26PrimaryIds.toSet(),
            detections: const [],
            inferenceMs: 1,
            frameWidth: 640,
            frameHeight: 480,
          ),
        );
      }

      emitRecognitionFrame(CameraViewIssue.clear, -300);
      await tester.pump();
      await tester.pump();
      expect(
        askEnabled(),
        isTrue,
        reason: tester
            .widget<Text>(find.byKey(const ValueKey('guide-recognition-state')))
            .data,
      );
      expect(find.text('物件辨識運作中'), findsOneWidget);
      await captureG15(tester, 'g18-indoor-ask-ready');
      emitRecognitionFrame(CameraViewIssue.viewChanged, -200);
      await tester.pump();
      expect(askEnabled(), isFalse);
      emitRecognitionFrame(
        CameraViewIssue.clear,
        -100,
        mode: 'primary_only',
      );
      await tester.pump();
      expect(askEnabled(), isTrue);
      await tester.pump(const Duration(seconds: 4));
      expect(askEnabled(), isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final semantics = tester.ensureSemantics();
      for (final label in ['重聽目前狀態', '暫停室內導航']) {
        expect(find.bySemanticsLabel(label), findsOneWidget);
      }
      await h5OpenAndClose(tester);
      final original = native.current;
      for (var i = 0; i < 10; i++) {
        final old = detectors.last;
        await tapLabel(tester, '更多操作');
        await tapLabel(tester, '導航時辨識');
        await tapLabel(tester, '關閉');
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(preferences.navigationRecognition, isFalse);
        expect(old.disposed, 1);
        expect(native.current, same(original));
        expect(find.text('物件辨識已關閉；定位鏡頭仍開啟'), findsOneWidget);
        if (i == 0) {
          await captureG15(tester, 'u2-indoor-recognition-off-camera-on');
        }
        await tapLabel(tester, '更多操作');
        await tapLabel(tester, '導航時辨識');
        await tapLabel(tester, '關閉');
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(preferences.navigationRecognition, isTrue);
        expect(detectors, hasLength(i + 2));
        expect(native.calls.where((m) => m == 'start'), hasLength(1));
        expect(native.calls, isNot(contains('stop')));
      }
      const bin = VisionFrame(
        detections: [
          Detection(id: 7, score: .95, cx: .5, cy: .5, w: .1, h: .1),
        ],
        inferenceMs: 3,
        frameWidth: 640,
        frameHeight: 480,
      );
      detectors.first.events.add(bin);
      await tester.pumpAndSettle();
      expect(find.textContaining('垃圾桶'), findsNothing);
      detectors.last.events.add(bin);
      await tester.pumpAndSettle();
      expect(find.textContaining('垃圾桶'), findsOneWidget);
      // Current repeat remains fixed in the shared camera footer.
      expect(find.byTooltip('重聽目前狀態').hitTestable(), findsOneWidget);

      Future<void> frame(int reference, int steps, {bool still = false}) async {
        confirmedStill = still;
        final expected = compared + 1;
        final previousEmptyPolls = noFramePolls;
        next = (reference, steps);
        await tester.pump(const Duration(milliseconds: 801));
        // Native comparison is only the start of the final decision. The
        // subsequent empty poll can begin only after this frame passes the
        // real map/lease checks and the serial observation finishes.
        await waitForRealIo(
          tester,
          () => compared >= expected && noFramePolls > previousEmptyPolls,
          description: 'This one frame must complete the navigation pipeline',
        );
        expect(compared, expected);
        await tester.pumpAndSettle();
      }

      Future<void> repeatCurrentCue({bool status = false}) async {
        final before = announcements.length;
        await h5Repeat(tester, status ? '重聽目前狀態' : '重聽下一步');
        await waitForRealIo(
          tester,
          () => announcements.length > before,
          description: 'A requested repeat must produce a new verified cue',
        );
      }

      await tester.pump(const Duration(milliseconds: 801));
      await tester.pumpAndSettle();
      expect(noFramePolls, greaterThan(0));
      expect(textRequests, 0);
      await frame(1, 0);
      expect(
        textRequests,
        1,
        reason: 'An empty poll must not use the OCR slot.',
      );
      await frame(1, 0);
      expect(announcements.where((s) => s.contains('步行訊號未能使用')), hasLength(1));
      expect(announcements.any((s) => s.contains('沿已錄通道直行')), isFalse);
      walkingStatus = 'available';
      await frame(1, 0);
      await frame(1, 0);
      expect(announcements.any((s) => s.contains('沿已錄通道直行')), isFalse);
      await frame(1, 0);
      expect(announcements.last, contains('沿已錄通道直行'));
      expect(
        announcements.where((s) => s.startsWith('開始室內導航，目的地：')),
        hasLength(1),
      );
      await tapLabel(tester, '更多操作');
      await tapLabel(tester, '精簡導航');
      await tapLabel(tester, '關閉物件播報');
      expect(preferences.objectSpeech, isFalse);
      expect(detectors.last.disposed, 0);
      await tapLabel(tester, '關閉');
      await repeatCurrentCue();
      expect(announcements.last, contains('沿已錄通道直行'));
      expect(announcements.last, isNot(contains('開始去')));
      expect(native.current, same(original));
      expect(preferences.navigationDetail, NavigationDetail.concise);
      // Walk through the fork with detection off, then restore it in place.
      await tapLabel(tester, '更多操作');
      await tapLabel(tester, '導航時辨識');
      await tapLabel(tester, '關閉');
      expect(detectors.last.disposed, 1);
      await frame(2, 3);
      expect(announcements, contains('就到 KFC 分叉，準備右轉。'));
      expect(announcements, isNot(contains('到 KFC 分叉，喺呢度右轉。')));
      await frame(3, 6);
      expect(announcements, contains('到 KFC 分叉，喺呢度右轉。'));
      await tapLabel(tester, '更多操作');
      await tapLabel(tester, '導航時辨識');
      await tapLabel(tester, '關閉');
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(detectors.last.disposed, 0);
      expect(native.current, same(original));
      expect(native.calls.where((m) => m == 'start'), hasLength(1));
      expect(find.byTooltip('重聽下一步').hitTestable(), findsOneWidget);
      final beforeRepeat = announcements.length;
      await repeatCurrentCue();
      expect(announcements.length, beforeRepeat + 1);
      expect(announcements.last, '到 KFC 分叉，喺呢度右轉。');
      await frame(99, 9); // A fresh image that matches none of the saved poses.
      expect(announcements.last, contains('方向提示已暫停'));
      final beforeLostRepeat = announcements.length;
      await repeatCurrentCue(status: true);
      expect(announcements.length, beforeLostRepeat + 1);
      expect(announcements.last, contains('等候重新辨認'));
      expect(announcements.last, contains('重新確認位置'));
      expect(announcements.last, isNot(contains('重新定位並繼續')));
      expect(announcements.last, contains('方向提示已暫停'));
      expect(announcements.last, isNot(contains('右轉')));
      await frame(3, 9);
      expect(announcements.last, isNot(contains('右轉')));
      await frame(3, 9);
      expect(announcements.last, isNot(contains('右轉')));
      await repeatCurrentCue(status: true);
      expect(announcements.last, contains('請停低'));
      // Simulate a separately verified approach, then two fresh aligned views.
      await frame(2, 9);
      await frame(3, 12);
      expect(announcements.last, isNot(contains('右轉')));
      await frame(3, 12);
      expect(announcements.last, '到 KFC 分叉，喺呢度右轉。');
      // Native bad health must interrupt the existing route without restarting hardware.
      Future<void> healthFrame(String health) async {
        final expectedSequence = sequence + 1;
        final previousEmptyPolls = noFramePolls;
        final previousHealthCount = deliveredHealth.length;
        cameraHealth = health;
        next = (3, 12);
        await tester.pump(const Duration(milliseconds: 801));
        // An idle poll may be doing the authenticated disk check. The fake
        // timer may skip the next poll while it is occupied. Require this
        // original one health frame to be consumed and processed instead of
        // assuming a fixed fake-time sleep supplied it.
        await waitForRealIo(
          tester,
          () =>
              next == null &&
              sequence == expectedSequence &&
              noFramePolls > previousEmptyPolls,
          description: 'The one injected $health frame must finish processing',
        );
        expect(deliveredHealth.skip(previousHealthCount), [
          (expectedSequence, health),
        ]);
        await tester.pumpAndSettle();
      }

      final oldTurnCount = announcements
          .where((s) => s == '到 KFC 分叉，喺呢度右轉。')
          .length;
      await healthFrame('lowLight');
      expect(announcements.last, contains('方向提示已暫停'));
      expect(announcements.last, contains('畫面太暗'));
      final darkReported = announcements.length;
      final statusReplay = find.byTooltip('重聽目前狀態');
      await tester.tap(statusReplay.hitTestable());
      await tester.pumpAndSettle();
      expect(announcements.length, greaterThan(darkReported));
      expect(
        announcements.last,
        contains('畫面太暗'),
        reason: 'Replay must explain the same known camera issue as the screen',
      );
      expect(native.current, same(original));
      await healthFrame('clear');
      expect(
        announcements.where((s) => s == '到 KFC 分叉，喺呢度右轉。').length,
        oldTurnCount,
      );
      await healthFrame('clear');
      expect(
        announcements.where((s) => s == '到 KFC 分叉，喺呢度右轉。').length,
        oldTurnCount,
      );
      // Camera recovery itself cannot produce the old direction: re-localization is new work.
      await frame(3, 12);
      expect(announcements.last, isNot('到 KFC 分叉，喺呢度右轉。'));
      await frame(3, 12);
      expect(announcements.last, '到 KFC 分叉，喺呢度右轉。');
      native.sendEvent('paused');
      await waitFor(tester, find.text('重新定位並繼續'));
      expect(announcements.last, contains('方向提示已暫停'));
      await repeatCurrentCue(status: true);
      expect(detectors.last.disposed, 1);
      expect(find.bySemanticsLabel('重新定位並繼續'), findsOneWidget);
      expect(find.bySemanticsLabel('結束導航'), findsOneWidget);
      semantics.dispose();
      expect(announcements.last, contains('相機已暫停'));
      expect(announcements.last, contains('按「重新定位並繼續」'));
      await tapLabel(tester, '重新定位並繼續');
      await waitFor(tester, find.text('暫停室內導航'));
      expect(announcements.last, isNot(contains('右轉')));
      expect(native.current?['generation'], isNot(original?['generation']));
      await frame(3, 6, still: true);
      expect(announcements.last, isNot(contains('右轉')));
      await frame(3, 6, still: true);
      await tapLabel(tester, '更多操作');
      await tapLabel(tester, '導航時辨識');
      await tapLabel(tester, '關閉');
      expect(preferences.navigationRecognition, isFalse);
      await frame(4, 6);
      expect(find.text('再確認入口'), findsNothing);
      await frame(5, 9);
      await frame(6, 12);
      expect(find.text('再確認入口'), findsNothing);
      await frame(6, 12);
      await waitFor(tester, find.text('再確認入口'));
      expect(textRequests, greaterThan(0));
      expect(announcements.last, contains('已到 書店'));
      expect(announcements.last, contains('右邊'));
      expect(announcements.last, contains('未有已錄回程'));
      expect(find.text('開始回程'), findsNothing);
      await tapLabel(tester, '重聽位置');
      expect(announcements.last, contains('未有已錄回程'));
      expect(announcements.last, contains('右邊'));
      await tester.tap(find.byKey(const ValueKey('navigation-help')));
      await tester.pumpAndSettle();
      expect(find.text('求助，導航已暫停'), findsOneWidget);
      final beforeClosingHelp = announcements.length;
      final lastCamera = native.current;
      await tapLabel(tester, '關閉求助');
      await waitFor(tester, find.text('重新定位並繼續'));
      expect(find.text('再確認入口'), findsNothing);
      expect(announcements.length, beforeClosingHelp + 1);
      final recover = find.widgetWithText(FilledButton, '重新定位並繼續');
      expect(recover, findsOneWidget);
      expect(
        tester.widget<FilledButton>(recover).focusNode!.hasPrimaryFocus,
        isTrue,
      );
      final resume = announcements.last;
      expect(resume, contains('按「重新定位並繼續」'));
      expect(resume, isNot(contains('右轉')));
      await repeatCurrentCue(status: true);
      await tester.pumpAndSettle();
      expect(announcements.length, beforeClosingHelp + 2);
      expect(announcements.last, resume);
      expect(native.current, same(lastCamera));
      await tapLabel(tester, '結束導航');
      await waitFor(tester, find.text('Enter guidance'));
      for (final detector in detectors) {
        await detector.events.close();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}
