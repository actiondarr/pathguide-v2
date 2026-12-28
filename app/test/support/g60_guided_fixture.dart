import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_draft_journal.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/settings/app_settings.dart';

import '../captured_route_store_test.dart' show TestVault;
import '../mall_page_test.dart' show analyzeReply, photoReply, field, fill;
import '../route_camera_fixture.dart';
import 'g15_capture.dart';

class G60GuidedHost {
  G60GuidedHost(
    this.t, {
    this.mapName = 'P1 synthetic mall',
    this.english = false,
    this.compact = false,
    this.smallNormal = false,
    this.routeObserver,
    TestVault? vault,
  }) : vault = vault ?? (TestVault()..key = List.generate(32, (i) => i + 1));
  final NavigatorObserver? routeObserver;
  final String mapName;
  final bool english, compact, smallNormal;
  final WidgetTester t;
  final TestVault vault;
  late final settings = AppSettings.memory(
    language: english ? AppLanguage.english : AppLanguage.chinese,
  );
  final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
      .readAsBytesSync();
  final alt = File('test/fixtures/route_camera/synthetic-detail-grid-alt.jpg')
      .readAsBytesSync();
  late Directory root;
  late MallStore store;
  late MallDraftJournal journal;
  late RouteNativeFixture native;
  int sequence = 0, taps = 0, inputs = 0;
  bool alternate = false, failNextCommit = false;
  List<String> ocr = [];
  final cloud = <Object?>[];

  int get leases => native.calls.where((c) => c == 'start').length;
  int get stops => native.calls.where((c) => c == 'stop').length;

  Future<void> setup() async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    root = (await t.runAsync(
      () => Directory.systemTemp.createTemp('g60-guided-ui-'),
    ))!;
    addTearDown(() => root.delete(recursive: true));
    addTearDown(settings.dispose);
    await reopen();
    native = RouteNativeFixture()
      ..changeCapture = (result) {
        final n = ++sequence;
        return photoReply(result, alternate && n.isEven ? alt : grid, n);
      };
    native.attach();
    addTearDown(native.detach);
    const landmark = MethodChannel('hk.pathguide/route_landmark');
    const tts = MethodChannel('flutter_tts');
    const legacy = MethodChannel('plugins.flutter.io/firebase_functions');
    const callable = BasicMessageChannel<Object?>(
      'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call',
      StandardMessageCodec(),
    );
    native.messenger.setMockMethodCallHandler(landmark, (call) async {
      if (call.method == 'cancel') return null;
      expect(call.method, 'analyze');
      return analyzeReply(
        Map<String, Object?>.from(call.arguments as Map),
        Uint8List.fromList([sequence, 1, 2]),
        text: ocr,
      );
    });
    native.messenger.setMockMethodCallHandler(
      tts,
      (call) async =>
          call.method == 'getLanguages' ? [english ? 'en-US' : 'zh-HK'] : 1,
    );
    native.messenger.setMockMethodCallHandler(legacy, (call) async {
      cloud.add(call.method);
      throw PlatformException(code: 'offline_test_block');
    });
    native.messenger.setMockDecodedMessageHandler<Object?>(callable, (
      call,
    ) async {
      cloud.add(call);
      return ['offline_test_block', 'No cloud requests authorized', null];
    });
    addTearDown(() {
      for (final ch in [landmark, tts, legacy]) {
        native.messenger.setMockMethodCallHandler(ch, null);
      }
      native.messenger.setMockDecodedMessageHandler<Object?>(callable, null);
    });
  }

  Future<void> reopen() async {
    final result = (await t.runAsync(
      () async => (
        await MallStore.open(root: root, vault: vault),
        await MallDraftJournal.open(
          root: root,
          vault: vault,
          checkpoint: (stage) async {
            if (failNextCommit && stage == 'beforeDraftCatalogCommit') {
              failNextCommit = false;
              throw const RouteStoreFailure(RouteProblem.io);
            }
          },
        ),
      ),
    ))!;
    store = result.$1;
    journal = result.$2;
  }

  Future<void> showManagement({bool measureRealLayout = false}) async {
    final theme = await g15CaptureTheme(
      t,
      measureRealLayout: measureRealLayout,
    );
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = (compact || smallNormal)
        ? const Size(320, 568)
        : const Size(430, 932);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: theme,
        navigatorObservers: [?routeObserver],
        debugShowCheckedModeBanner: false,
        builder: (context, page) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(compact ? 2 : 1)),
          child: page!,
        ),
        home: MallPage(
          settings: settings,
          management: true,
          managementHeading: MallManagementHeading.record,
          openStore: () async => store,
          openJournal: () async => journal,
          previewBuilder: (_) => Image.memory(grid, fit: BoxFit.cover),
        ),
      ),
    );
    await wait(find.text(l('開始智能錄路', 'Start guided recording')));
  }

  Future<void> wait(Finder f, {bool busyAllowed = false}) async {
    for (var i = 0; i < 1500; i++) {
      await t.pump(const Duration(milliseconds: 16));
      if (f.evaluate().isNotEmpty &&
          (busyAllowed ||
              find.byType(LinearProgressIndicator).evaluate().isEmpty)) {
        await t.pump(const Duration(milliseconds: 350));
        return;
      }
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    expect(
      f,
      findsOneWidget,
      reason: find
          .byType(Text)
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .whereType<String>()
          .join(' | '),
    );
  }

  String l(String zh, String en) => english ? en : zh;

  Future<void> press(String label) async {
    taps++;
    final target = find.text(label);
    await wait(target);
    await t.ensureVisible(target);
    await t.pump(const Duration(milliseconds: 350));
    expect(target.hitTestable(), findsOneWidget, reason: label);
    await t.tap(target);
    await t.pump(const Duration(milliseconds: 350));
  }

  Future<void> enter(String label, String value) async {
    inputs++;
    await wait(field(label));
    await fill(t, label, value);
  }

  Future<MallDraftRecord> persisted() async {
    // Read using an independent newly-opened encrypted journal, not the live
    // widget's in-memory recording. Pump disk operations outside the fake zone.
    MallDraftRecord? result;
    Object? error;
    bool done = false;
    unawaited(() async {
      try {
        final fresh = await MallDraftJournal.open(root: root, vault: vault);
        final entries = await fresh.list();
        if (entries.length != 1) {
          throw StateError(
            'Expected one synthetic journal; got ${entries.length}',
          );
        }
        result = await fresh.read(
          entries.single.mapId,
          expectedDraftId: entries.single.draftId,
          expectedDraftRevision: entries.single.revision,
        );
      } catch (e) {
        error = e;
      } finally {
        done = true;
      }
    }());
    for (var i = 0; i < 1200 && !done; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(done, isTrue);
    expect(error, isNull);
    return result!;
  }

  Future<void> expectNoPublished() async {
    expect(await t.runAsync(store.list), isEmpty);
    expect(await t.runAsync(store.activeIds), isEmpty);
    expect(cloud, isEmpty);
  }

  Future<void> begin({bool measureRealLayout = false}) async {
    await showManagement(measureRealLayout: measureRealLayout);
    expect(native.calls, isEmpty);
    await press(l('開始智能錄路', 'Start guided recording'));
    await enter(l('商場名稱', 'Mall name'), mapName);
    await enter(l('樓層名稱', 'Floor name'), '地下');
    await press(l('開始錄製', 'Start recording'));
    await wait(find.byType(MallRecordPage));
    expect((await persisted()).snapshot.map, isNull);
    await expectNoPublished();
    await wait(find.text(l('記錄起點', 'Record starting point')));
    expect(leases, 1);
  }

  Future<void> startPoint({bool expectRecorded = true}) async {
    ocr = ['南門'];
    await press(l('記錄起點', 'Record starting point'));
    await enter(l('起點名稱', 'Start name'), '南門');
    await press(l('右', 'Right'));
    await press(l('確認記低', 'Confirm and record'));
    if (expectRecorded) await wait(find.text(l('已記低 南門', 'Recorded 南門')));
  }

  Future<void> fork(String name) async {
    ocr = [name];
    await press(l('拍攝固定位置／分叉', 'Capture fixed position or junction'));
    await enter(l('位置名稱', 'Position name'), name);
    await press(l('確認記低', 'Confirm and record'));
    await wait(find.text(l('已記低 $name', 'Recorded $name')));
  }

  Future<void> keepAndLeave({bool lastOnly = false}) async {
    taps++;
    await t.pageBack();
    await t.pump(const Duration(milliseconds: 350));
    await press(
      lastOnly
          ? l('保留上次確認進度並離開', 'Keep last confirmed progress and leave')
          : l('保留錄路進度並離開', 'Keep progress and leave'),
    );
    await wait(
      find.text(l('繼續智能錄路草稿：$mapName', 'Resume guided recording: $mapName')),
    );
    expect(find.byType(MallRecordPage), findsNothing);
    await expectNoPublished();
  }

  Future<void> close() async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}
