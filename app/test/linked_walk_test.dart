import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/mall/mall_destination.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/vision/vision_source.dart';
import 'package:pathguide/vision/detection.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'indoor_transfer_test.dart' show approach;
import 'mall_lift_test.dart' show recordLift;
import 'mall_page_test.dart' show tapLabel, waitFor, photoReply, analyzeReply;
import 'navigation_test.dart' as gps;
import 'recognition_session_test.dart' show Camera;
import 'route_camera_fixture.dart';
import 'support/mall_fixture.dart';

import 'support/g15_capture.dart';
import 'support/g68_direction_fixture.dart';
import 'support/pump_real_io.dart';

// Every generated observation has a real source time on the same synthetic
// wall clock as the controller. Dispatching a cached position is not a new
// observation; no future timestamp is manufactured for familiar-route consent.
class _LinkedGps extends gps.Services {
  final DateTime _epoch = DateTime.utc(2026, 1, 1);
  DateTime get wall => _epoch.add(now);

  LocationFix sample(double east, {double north = 0, double accuracy = 5}) =>
      LocationFix(
        coordinate: gps.point(east, north),
        accuracy: accuracy,
        receivedAt: now,
        sampledAt: wall,
      );

  @override
  Future<LocationFix> current() async => sample(0);

  @override
  void emit(double east, {double north = 0, double accuracy = 5}) =>
      stream.add(sample(east, north: north, accuracy: accuracy));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a connected gate outranks a shorter inaccessible or incomplete entrance',
    () async {
      final root = await Directory.systemTemp.createTemp('mall-gates-');
      addTearDown(() => root.delete(recursive: true));
      final f = MallFork();
      final d = f.recording;
      d.continueFrom(f.start.id);
      d.connectGate(
        MallGate(f.start.id, gps.point(200), accuracy: 5, stepFree: true),
      );
      final other = d.recordStart(
        name: 'side',
        facing: 'in',
        capture: mallCapture(d.id, 20),
      );
      d.connectGate(
        MallGate(other.id, gps.point(180), accuracy: 2, stepFree: true),
      );
      final stairs = d.recordStart(
        name: 'steps',
        facing: 'hall',
        capture: mallCapture(d.id, 21),
        existingNodeId: f.start.nodeId,
      );
      d.connectGate(
        MallGate(stairs.id, gps.point(170), accuracy: 2, stepFree: false),
      );
      d.verifyConnection(f.corridor.id, MallDirection.left);
      final store = await MallStore.open(root: root, vault: TestVault());
      final saved = await store.saveRecording(d);
      final match = (await searchMallShops(store, '書局')).single;
      final gates = match.ranked({other.id: 1, stairs.id: 2, f.start.id: 200});
      expect(gates.map((g) => g.startId), [f.start.id, stairs.id, other.id]);
      expect(match.reachable(gates[1]), isTrue);
      expect(match.reachable(gates.last), isFalse);
      await store.setPassageStatus(saved, f.corridor.id, blocked: true);
      expect(await match.reload(store, gates.first), isNull);
    },
  );

  for (final scenario in [
    'same floor',
    'lift',
    'cancel',
    'closure',
    'entrance only',
    'temporary closure',
    'familiar handoff',
    'manual gate success',
    'manual gate cancel',
  ]) {
    final enabled = scenario == 'lift';
    testWidgets(
      scenario == 'familiar handoff'
          ? 'opted-in familiar walk never adds a mandatory save or gate-as-shop shortcut'
          : enabled || scenario == 'same floor'
          ? 'zero taps after start through gate, fork and door ($scenario)'
          : 'no stale directions after $scenario',
      (t) async {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        t.view.physicalSize = const Size(500, 1100);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final f = MallFork();
        final d = f.recording;
        d.continueFrom(f.start.id);
        d.connectGate(
          MallGate(f.start.id, gps.point(200), accuracy: 4, stepFree: true),
        );
        final store = (await t.runAsync(() async {
          final root = await Directory.systemTemp.createTemp('linked-walk-');
          addTearDown(() => root.delete(recursive: true));
          final s = await MallStore.open(root: root, vault: TestVault());
          if (enabled) {
            await recordLift(s, f);
          } else {
            final saved = await s.saveRecording(d);
            if (scenario == 'entrance only') {
              await s.setPassageStatus(saved, f.corridor.id, blocked: true);
            }
          }
          return s;
        }))!;
        final service = _LinkedGps()
          ..searchPending = (Completer<List<Place>>()..complete([]));
        final nav = NavigationController(
          location: service,
          searchService: service,
          routeService: service,
          store: gps.MemoryStore(),
          clock: () => service.now,
          wallClock: () => service.wall,
        );
        final english = scenario == 'entrance only';
        final settings = AppSettings.memory(
          language: english ? AppLanguage.english : AppLanguage.chinese,
        );
        final useShortcut = scenario == 'same floor';
        final shortcut = jsonEncode([d.id, f.bookShop.id]);
        if (useShortcut) {
          await settings.rememberLinkedDestination(shortcut, favorite: false);
          await settings.rememberLinkedDestination(shortcut, favorite: true);
        }
        if (!enabled) await settings.setNavigationRecognition(false);
        if (enabled) {
          // Mute must survive automatic lift handoff.
          await settings.setObjectSpeech(false);
        }
        final cameras = <Camera>[];
        var finishedTrips = 0;
        final grid = File(
          'test/fixtures/route_camera/synthetic-detail-grid.jpg',
        ).readAsBytesSync();
        var seq = 0, view = 0, compares = 0, emptyPolls = 0;
        String? sign;
        (int, int)? next;
        final native = RouteNativeFixture()
          ..changeCapture = (result) {
            final sample = next;
            if (sample == null) {
              emptyPolls++;
              return {'status': 'no_frame'};
            }
            next = null;
            view = sample.$1;
            final reply = photoReply(result, grid, ++seq, steps: sample.$2);
            (reply['header'] as Map)['stationaryHostSeconds'] =
                100.0 + seq - 0.05;
            return reply;
          };
        native.attach();
        addTearDown(native.detach);
        const channel = MethodChannel('hk.pathguide/route_landmark');
        native.messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'cancel') return null;
          final a = Map<String, Object?>.from(call.arguments as Map);
          if (call.method == 'analyze') {
            return analyzeReply(
              a,
              Uint8List.fromList(utf8.encode('feature $view')),
              text: [?sign],
            );
          }
          compares++;
          return {
            ...a,
            'status': 'ok',
            'distances': [
              for (final ref in a['references'] as List)
                listEquals(ref as Uint8List, a['query'] as Uint8List)
                    ? 2.0
                    : 20.0,
            ],
          };
        });
        addTearDown(
          () => native.messenger.setMockMethodCallHandler(channel, null),
        );
        final spoken = <String>[];
        native.messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility,
          (value) async {
            if (value is Map && value['type'] == 'announce') {
              spoken.add((value['data'] as Map)['message'] as String);
            }
            return null;
          },
        );
        addTearDown(
          () => native.messenger.setMockDecodedMessageHandler(
            SystemChannels.accessibility,
            null,
          ),
        );
        t.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(
              accessibleNavigation: true,
              supportsAnnounce: true,
            );
        addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
        await t.pumpWidget(
          AppLanguageScope(
            language: settings.language,
            child: MaterialApp(
              theme: await g15CaptureTheme(t),
              debugShowCheckedModeBanner: g15CaptureFolder.isEmpty,
              home: Scaffold(
                body: NavigationPage(
                  settings: settings,
                  onFinished: () => finishedTrips++,
                  onIndoor: english
                      ? (_, _) => fail('Entrance-only cannot offer transfer.')
                      : null,
                  controller: nav,
                  speech: gps.SilentSpeech(),
                  speaker: gps.RecordingNavigationSpeaker(),
                  openMallStore: () async => store,
                  onRecordedRoutes: scenario == 'familiar handoff'
                      ? () {}
                      : null,
                  routePreview: (_) => const SizedBox(),
                  mapBuilder: (_, _) => const SizedBox(),
                  visionFactory: () {
                    final c = Camera()
                      ..ready.complete(
                        const VisionSourceStatus(ok: true, message: 'ready'),
                      );
                    cameras.add(c);
                    return c;
                  },
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        Future<void> twoFreshWalkingObservations() async {
          final startPrefix = english
              ? 'Starting outdoor guidance.'
              : '開始戶外導航，目的地：';
          int startCount() =>
              spoken.where((word) => word.startsWith(startPrefix)).length;
          // Spoken destination identity requires no stale walking direction.
          expect(startCount(), 1);
          expect(nav.hasDirection, isFalse);
          expect(
            spoken.any(
              (word) => word.contains('沿測試街前進') || word.contains('左轉進入測試路'),
            ),
            isFalse,
          );
          service.now += const Duration(seconds: 1);
          service.emit(0);
          await t.pumpAndSettle();
          expect(nav.hasDirection, isFalse);
          expect(nav.entranceFixes, isEmpty);
          expect(
            spoken.any(
              (word) => word.contains('沿測試街前進') || word.contains('左轉進入測試路'),
            ),
            isFalse,
          );
          service.now += const Duration(seconds: 1);
          service.emit(0);
          await t.pumpAndSettle();
          expect(nav.hasRouteMatch, true);
          expect(nav.hasDirection, false);
          // The earlier two stationary samples don't grant direction. The
          // synthetic on-site companion checks safety and leads only after
          // the real accessibility output exposes that option.
          expect(
            spoken.any(
              (w) => w.contains(
                english
                    ? 'ask your companion to check the surroundings first'
                    : '請同行者先核對現場安全',
              ),
            ),
            isTrue,
          );
          service.now += const Duration(seconds: 1);
          emitSyntheticTravel(service, 1, course: 90);
          await t.pumpAndSettle();
          expect(nav.hasDirection, false);
          service.now += const Duration(seconds: 1);
          emitSyntheticTravel(service, 2, course: 90);
          await t.pumpAndSettle();
          expect(nav.hasDirection, true);
          expect(nav.state, NavigationState.navigating);
          expect(startCount(), 1); // No second destination announcement.
        }

        final label = enabled ? 'Cafe · 測試商場 · L7 · 701' : '書店 · 測試商場 · 地下';
        if (useShortcut) {
          await waitFor(t, find.text(label));
          expect(
            find.text(label),
            findsOneWidget,
            reason: 'Favourite and recent are deduplicated.',
          );
          expect(nav.destination, isNull);
        } else {
          await t.enterText(find.byType(TextField), enabled ? 'Cafe' : '書局');
          await tapLabel(t, english ? 'Search' : '搜尋');
          await waitFor(t, find.text(label));
          expect(
            find.text(
              english
                  ? 'Outdoor route to mall entrance only. No connected route to the shop.'
                  : '可由戶外接續至店門。已錄入口及室內路線，入口仍需核對。',
            ),
            findsOneWidget,
          );
          expect(spoken.any((s) => s.contains('找不到目的地')), isFalse);
        }
        await tapLabel(t, label);
        if (english) {
          await waitFor(t, find.text('Guidance to entrance only'));
          expect(nav.destination, isNull);
          await tapLabel(t, 'Cancel');
          expect(nav.destination, isNull);
          await tapLabel(t, label);
          await tapLabel(t, 'Entrance only');
          await waitFor(t, find.text('Start navigation'));
          expect(nav.destination!.name, isNot(label));
          expect(native.current, isNull);
          expect(
            find.textContaining('Indoor route unavailable'),
            findsOneWidget,
          );
          await tapLabel(t, 'Start navigation');
          await t.pumpAndSettle();
          final cue = spoken.where(
            (s) => s.startsWith('Starting outdoor guidance.'),
          );
          expect(cue, hasLength(1));
          expect(cue.single, contains(nav.destination!.name));
          expect(cue.single, isNot(contains('書店')));
          await twoFreshWalkingObservations();
          approach(service);
          service.now += const Duration(seconds: 4);
          service.emit(194);
          await t.pumpAndSettle();
          expect(find.byType(MallGuidancePage), findsNothing);
          expect(
            find.byKey(const ValueKey('manual-entrance-check')),
            findsNothing,
          );
          expect(
            spoken.any((word) => word.contains('continue indoors')),
            isFalse,
          );
          debugPrint(
            'G72 ENTRANCE ONLY state=${nav.state} matched=${nav.hasRouteMatch} near=${nav.isNearDestination} remaining=${nav.progress?.remaining} tooltips=${t.widgetList<IconButton>(find.byType(IconButton)).map((b) => b.tooltip)}',
          );
          final finish = find.byTooltip('Finish outdoor navigation');
          expect(finish.hitTestable(), findsOneWidget);
          await t.tap(finish);
          await t.pumpAndSettle();
          expect(find.text('Finish navigation'), findsOneWidget);
          await t.pumpAndSettle();
          await captureG15(t, 'g16-entrance-only-finish-en');
          expect(find.text('完成導航'), findsNothing);
          expect(find.textContaining('continue indoors'), findsNothing);
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
          await t.runAsync(service.stream.close);
          return;
        }
        await waitFor(t, find.text('開始導航'));
        if (scenario == 'same floor') {
          await captureG15(t, '08-linked-walk-confirm');
        }
        expect(find.textContaining('未計室內路程'), findsOneWidget);
        expect(find.text('其他選項：手動接續室內'), findsNothing);
        expect(native.current, isNull);
        await tapLabel(t, '開始導航');
        await t.pumpAndSettle();
        expect(nav.hasTask, isTrue);
        expect(
          find.byKey(const ValueKey('manual-entrance-check')),
          findsOneWidget,
        );
        final outdoorCue = spoken.where((s) => s.startsWith('開始戶外導航，目的地：'));
        expect(outdoorCue, hasLength(1));
        expect(
          outdoorCue.single,
          contains(enabled ? 'Cafe · 測試商場，L7' : '書店 · 測試商場，地下'),
        );
        expect(outdoorCue.single, contains('等緊新定位'));
        expect(outdoorCue.single, contains('請企定'));
        await twoFreshWalkingObservations();
        if (scenario == 'familiar handoff') {
          await tapLabel(t, '更多操作');
          await tapLabel(t, '精簡導航');
          expect(settings.navigationDetail, NavigationDetail.concise);
          await tapLabel(t, '記住今次熟路');
          await tapLabel(t, '同意暫存熟路');
          expect(nav.familiarRecorder, isNotNull);
          // Timestamped synthetic GPS: actual local capture, not the plan.
          service.now += const Duration(seconds: 1);
          service.emit(0, accuracy: 3);
          await t.pumpAndSettle();
          expect(nav.familiarRecorder!.pointCount, 1);
        }
        if (!enabled) {
          expect(settings.linkedRecent, [shortcut]);
          expect(
            nav.recent,
            isEmpty,
            reason: 'Never replay a gate as the final shop.',
          );
        }
        service.now += const Duration(seconds: 1);
        service.emit(0, accuracy: 26);
        await t.pumpAndSettle();
        expect(find.byType(MallGuidancePage), findsNothing);
        if (scenario.startsWith('manual gate')) {
          expect(nav.state, NavigationState.locationPoor);
          expect(find.byType(MallGuidancePage), findsNothing);
          final manual = find.byKey(const ValueKey('manual-entrance-check'));
          await captureG15(t, 'g110-a2-manual-entrance');
          await t.tap(manual);
          // If the control is still present before settling, a second tap must
          // not start another camera/indoor route.
          if (manual.evaluate().isNotEmpty) {
            await t.tap(manual, warnIfMissed: false);
          }
        } else {
          for (final metres in [
            0,
            20,
            40,
            60,
            80,
            100,
            120,
            140,
            160,
            170,
            176,
            177,
          ]) {
            service.now += const Duration(seconds: 10);
            service.emit(metres.toDouble());
          }
          await t.pumpAndSettle();
          expect(find.byType(MallGuidancePage), findsNothing);
          expect(nav.state, NavigationState.navigating);
          // Original position-only fixture intentionally lacks body/course.
          // No approach or walking cue is allowed on that stale authority.
          expect(nav.hasDirection, isFalse);
          expect(nav.canCheckRecordedEntrance, isFalse);
          expect(find.textContaining('就到 測試商場 入口'), findsNothing);
          expect(spoken.any((w) => w.contains('已確認商場入口')), isFalse);
          // A real external companion can assess safety, then accompany
          // the user. The actual app output must expose that option before
          // injecting independent genuine motion samples. This is not an
          // instruction by the app to walk.
          expect(nav.hasRouteMatch, isTrue);
          expect(spoken.any((w) => w.contains('請同行者先核對現場安全')), isTrue);
          for (final metres in [178.0, 179.0, 180.0]) {
            service.now += const Duration(seconds: 1);
            emitSyntheticTravel(service, metres, course: 90);
            await t.pumpAndSettle();
          }
          expect(nav.hasDirection, isTrue);
          expect(nav.canCheckRecordedEntrance, isFalse);
          expect(find.textContaining('就到 測試商場 入口'), findsAtLeastNWidgets(1));
          expect(spoken.any((w) => w.contains('就到 測試商場 入口')), isTrue);
          expect(spoken.any((w) => w.contains('已確認商場入口')), isFalse);
          debugPrint('G76 verified selected-shop approach; speech: $spoken');
          if (scenario == 'same floor') {
            await captureG15(t, '07-outdoor-guidance');
          }
          for (final metres in [190, 194]) {
            service.now += const Duration(seconds: 10);
            service.emit(metres.toDouble());
          }
        }
        await waitFor(t, find.byType(MallGuidancePage));
        await waitFor(t, find.text('暫停室內導航'));
        expect(nav.state, NavigationState.paused);
        expect(nav.destination?.name, label);
        final transferCue = spoken.where((s) => s.startsWith('接續室內導航，目的地：'));
        expect(transferCue, hasLength(1));
        expect(transferCue.single, contains(enabled ? 'Cafe，L7' : '書店，地下'));
        expect(
          transferCue.single,
          contains(
            scenario.startsWith('manual gate') ? '手動核對入口' : '正在確認 測試商場 入口',
          ),
        );
        expect(transferCue.single, contains('請企定，保持鏡頭向前'));
        expect(transferCue.single, isNot(contains('已確認商場入口')));
        expect(
          t.widget<MallGuidancePage>(find.byType(MallGuidancePage)).shopId,
          enabled
              ? (await realIoWhilePumping(
                  t,
                  () => store.readCurrent(d.id),
                )).map.search('Cafe').single.id
              : f.bookShop.id,
        );

        expect(cameras.isNotEmpty, enabled);
        if (enabled) {
          expect(settings.objectSpeech, isFalse);
          cameras.last.events.add(
            const VisionFrame(
              detections: [
                Detection(id: 7, score: .95, cx: .5, cy: .5, w: .1, h: .1),
              ],
              inferenceMs: 1,
              frameWidth: 100,
              frameHeight: 100,
            ),
          );
          await t.pumpAndSettle();
          expect(spoken.where((s) => s.contains('垃圾桶')), isEmpty);
          expect(cameras.last.disposed, 0);
        }

        Future<void> frame(int id, int steps, {String? floor}) async {
          final n = compares, before = emptyPolls;
          next = (id, steps);
          sign = floor;
          await t.pump(const Duration(milliseconds: 801));
          for (var i = 0; i < 250; i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 3)),
            );
            await t.pump(const Duration(milliseconds: 25));
            if (compares > n && emptyPolls > before) break;
          }
          expect(emptyPolls, greaterThan(before));
          expect(compares, n + 1);
          await t.pumpAndSettle();
        }

        await frame(3, 0);
        await frame(99, 0);
        await frame(1, 0);
        expect(nav.state, NavigationState.paused);
        if (scenario == 'cancel' ||
            scenario == 'closure' ||
            scenario == 'manual gate cancel') {
          if (scenario == 'closure') {
            await realIoWhilePumping(t, () async {
              final current = await store.readCurrent(d.id);
              await store.setPassageStatus(
                current,
                f.corridor.id,
                blocked: true,
              );
              expect(await store.isCurrent(current), isFalse);
            });
            next = (1, 0);
            await t.pump(const Duration(milliseconds: 801));
            await waitFor(t, find.textContaining('路網已改變'));
          } else {
            native.delayCapture = true;
            next = (1, 0);
            await t.pump(const Duration(milliseconds: 801));
            expect(native.captureReply, isNotNull);
            await tapLabel(t, '暫停室內導航');
            native.captureReply!.complete(native.capturedResponse);
            await t.pumpAndSettle();
            await t.pump(const Duration(seconds: 15));
            expect(find.text('重新定位並繼續'), findsOneWidget);
          }
          await tapLabel(t, '返回原本戶外路線');
          await waitFor(t, find.text('繼續導航'));
          expect(nav.destination?.name, label);
          expect(nav.state, NavigationState.paused);
          expect(spoken.where((s) => s.contains('沿已錄通道直行')), isEmpty);
          expect(native.calls, contains('stop'));
        } else {
          await frame(1, 0);
          expect(nav.state, NavigationState.idle);
          if (scenario == 'familiar handoff') {
            expect(nav.familiarRecorder, isNull);
            expect(find.text('覆核熟路'), findsNothing);
            expect(nav.recent, isEmpty);
          }
          if (scenario == 'familiar handoff') {
            expect(settings.navigationDetail, NavigationDetail.concise);
            expect(spoken.where((s) => s.contains('沿已錄通道直行')), hasLength(1));
          } else {
            expect(spoken.where((s) => s.contains('沿已錄通道直行')), hasLength(1));
          }
          expect(
            spoken.where((s) => s.startsWith('接續室內導航，目的地：')),
            hasLength(1),
          );
          await frame(2, 3);
          await frame(3, 6);
          if (scenario == 'temporary closure') {
            await tapLabel(t, '更多操作');
            await tapLabel(t, '避開路段，只限今次');
            expect(spoken.last, contains('方向提示已暫停'));
            final reopened = await realIoWhilePumping(
              t,
              () => store.readCurrent(d.id),
            );
            expect(
              reopened.map.segments.values.any((edge) => edge.blocked),
              isFalse,
            );
            await t.pumpWidget(const SizedBox());
            await t.pumpAndSettle();
            await t.runAsync(service.stream.close);
            return;
          }
          if (enabled) {
            await captureG15(t, '09-indoor-navigation');
            expect(spoken.last, contains('左轉'));
            await frame(11, 9);
            await frame(12, 12);
            // Four distinct stages: a verified wait point does not claim
            // boarding; a floor label alone does not authorize an exit turn.
            expect(spoken.last, contains('West 組升降機等候位置'));
            expect(spoken.last, contains('升降機去 L7'));
            expect(spoken.last, isNot(contains('請搭')));
            await frame(12, 12);
            expect(spoken.last, contains('請搭 West 升降機去 L7'));
            expect(spoken.last, contains('步行提示已停'));
            await frame(16, 12, floor: 'L7');
            await frame(13, 12, floor: 'L6');
            expect(spoken.last, contains('樓層牌同 L7 唔一致'));
            expect(spoken.last, isNot(contains('右轉')));
            await frame(
              13,
              12,
              floor: 'L7',
            ); // Fresh first image after the contradiction.
            expect(spoken.last, isNot(contains('右轉')));
            for (var i = 0; i < 5 && !spoken.last.contains('右轉'); i++) {
              await frame(13, 12, floor: 'L7');
            }
            expect(spoken.last, contains('已確認 L7 出口'));
            expect(spoken.last, contains('右轉'));
            await frame(14, 15);
            await frame(15, 18);
            await frame(15, 18);
          } else {
            expect(spoken.last, contains('右轉'));
            await frame(5, 9);
            await frame(6, 12);
            await frame(6, 12);
          }
          expect(spoken.last, contains('已到'));
          if (scenario == 'same floor') {
            await captureG15(t, '10-indoor-arrival');
          }
          expect(native.calls.where((c) => c == 'start'), hasLength(1));
          expect(native.calls, isNot(contains('stop')));
          expect(settings.navigationRecognition, enabled);
          expect(find.widgetWithText(FilledButton, '完成導航'), findsOneWidget);
          expect(find.widgetWithText(OutlinedButton, '再確認入口'), findsOneWidget);
          expect(find.text('重聽下一步'), findsNothing);
          expect(find.text('暫停室內導航'), findsNothing);
          expect(finishedTrips, 0);
          await tapLabel(t, '完成導航');
          await waitForRealIo(
            t,
            () => finishedTrips == 1,
            description: 'Authenticated map checks and completion must succeed',
          );
          await t.pumpAndSettle();
          expect(finishedTrips, 1);
          expect(find.byType(MallGuidancePage), findsNothing);
          expect(native.calls, contains('stop'));
        }
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        for (final c in cameras) {
          await c.events.close();
        }
        await t.runAsync(service.stream.close);
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }
}
