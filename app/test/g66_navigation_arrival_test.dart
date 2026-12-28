import 'dart:io';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/mall/mall_destination.dart';
import 'package:pathguide/mall/mall_gate_place_picker.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/navigation/navigation_services.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'indoor_transfer_test.dart' show approach;
import 'mall_page_test.dart' show tapLabel, waitFor, photoReply, analyzeReply;
import 'navigation_phase_b_test.dart' show controller;
import 'navigation_test.dart' as gps;
import 'route_camera_fixture.dart';
import 'support/g15_capture.dart';
import 'support/g68_direction_fixture.dart';
import 'support/g71_test_events.dart';
import 'support/mall_fixture.dart';

const venue = 'test-apple-official-venue';
Place place({
  String? identifier = venue,
  double east = 200,
  String id = 'ordinary',
  String name = '測試商場',
  MapProvider provider = MapProvider.apple,
}) => Place(
  provider: provider,
  id: id,
  appleVenueId: identifier,
  name: name,
  address: 'synthetic entrance',
  coordinate: gps.point(east),
);

// Keep elapsed, receipt and raw device observation times on one synthetic clock.
// Advancing receipt time without advancing device time simulates redelivery.
class _TimedArrivalLocation extends gps.Services {
  static final _epoch = DateTime.utc(2026, 1, 1);
  DateTime get wall => _epoch.add(now);

  void raw(
    double east,
    DateTime observed, {
    double north = 0,
    double accuracy = 5,
  }) {
    stream.add(
      LocationFix(
        coordinate: gps.point(east, north),
        receivedAt: now,
        sampledAt: observed,
        accuracy: accuracy,
      ),
    );
  }

  @override
  void emit(double east, {double north = 0, double accuracy = 5}) =>
      raw(east, wall, north: north, accuracy: accuracy);
}

class FailingDestinations extends gps.MemoryStore {
  bool reject = false;
  @override
  Future<void> save(List<SavedDestination> a, List<SavedDestination> b) async {
    if (reject) throw StateError('synthetic protected store unavailable');
    await super.save(a, b);
  }
}

Future<MallStore> testStore() async {
  final dir = await Directory.systemTemp.createTemp('b66-handoff-');
  addTearDown(() => dir.delete(recursive: true));
  return MallStore.open(root: dir, vault: TestVault());
}

Future<({MallFork fork, MallSavedMap saved})> record(
  MallStore store, {
  String? identity = venue,
  bool twoGates = false,
}) async {
  final fork = MallFork(), d = fork.recording;
  d.continueFrom(fork.start.id);
  d.connectGate(
    MallGate(
      fork.start.id,
      gps.point(200),
      accuracy: 5,
      stepFree: true,
      appleVenueId: identity,
    ),
  );
  if (twoGates) {
    final other = d.recordStart(
      name: 'Opposite door',
      facing: 'in',
      capture: mallCapture(d.id, 30),
    );
    d.connectGate(
      MallGate(other.id, gps.point(198), accuracy: 5, stepFree: true),
    );
  }
  return (fork: fork, saved: await store.saveRecording(d));
}

Future<void> anotherBoundMap(MallStore s) async {
  final d = MallRecording(
    id: 'other-map',
    name: 'same venue',
    floor: MallFork.floor,
  );
  final start = d.recordStart(
    name: 'Gate',
    facing: 'in',
    capture: mallCapture(d.id, 1),
  );
  d.connectGate(
    MallGate(
      start.id,
      gps.point(200),
      accuracy: 4,
      stepFree: true,
      appleVenueId: venue,
    ),
  );
  d.beginSegment(MallDirection.straight);
  d.recordApproach(mallCapture(d.id, 2));
  d.finishSegment(
    name: 'Door',
    capture: mallCapture(d.id, 3),
    door: const MallDoorDetails(name: 'Book', side: MallSide.left),
  );
  await s.saveRecording(d);
}

class _DelayedArrivalSpeech extends gps.RecordingNavigationSpeaker {
  Completer<void>? hold;
  int heldStops = 0;
  @override
  Future<void> stop() async {
    if (hold case final pending?) {
      heldStops++;
      await pending.future;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'store: explicit ID plus route end; no guessing by name/address/GPS',
    () async {
      final store = await testStore(), route = gps.route();
      final m = await record(store);
      Future<RecordedMallArrival?> get(Place p, {WalkingRoute? custom}) =>
          matchRecordedMallArrival(
            store,
            p,
            custom ?? route,
            const NavigationRules(),
          );
      final mapped = await get(place());
      expect(mapped?.shops.map((s) => s.shop.name), containsAll(['書店', '眼鏡舖']));
      for (final bad in [
        place(identifier: null),
        place(identifier: 'different-place'),
        place(id: 'coordinate/200'),
        place(east: 252),
        place(provider: MapProvider.google),
      ]) {
        expect(await get(bad), isNull);
      }
      expect(
        await get(
          place(),
          custom: WalkingRoute(
            provider: MapProvider.apple,
            id: 'wrong end',
            polyline: [gps.point(1), gps.point(250)],
            steps: route.steps,
            distance: 250,
            duration: 200,
          ),
        ),
        isNull,
      );
      await store.setPassageStatus(m.saved, m.fork.corridor.id, blocked: true);
      expect(await get(place()), isNull);
    },
  );
  test('one favourite across changed display IDs; different provider IDs do not collapse', () {
    final a = SavedDestination.fromPlace(place(id: 'old display'), 'place');
    expect(a.matchesPlace(place(id: 'new display')), isTrue);
    expect(
      a.matchesPlace(
        place(id: 'old display', identifier: 'different official id'),
      ),
      isFalse,
    );
    expect(
      a.matchesPlace(place(id: 'old display', identifier: null)),
      isTrue,
    ); // Old row: display dedupe only.
  });
  for (final kind in ['legacy', 'ambiguous gate', 'duplicate mall']) {
    test(
      'store: $kind has no automatic offer, existing map remains unchanged',
      () async {
        final s = await testStore(),
            m = await record(
              s,
              identity: kind == 'legacy' ? null : venue,
              twoGates: kind == 'ambiguous gate',
            );
        if (kind == 'duplicate mall') {
          await anotherBoundMap(s);
        }
        expect(
          await matchRecordedMallArrival(
            s,
            place(),
            gps.route(),
            const NavigationRules(),
          ),
          isNull,
        );
        expect(
          (await s.readCurrent(m.saved.map.id)).revision,
          m.saved.revision,
        );
        expect(
          m.saved.map.itinerary(m.fork.start.id, m.fork.bookShop.id),
          isNotNull,
        );
      },
    );
  }
  test(
    'failed favorite must not change UI state; confirmed removal is durable',
    () async {
      final services = gps.Services(), store = FailingDestinations();
      final nav = NavigationController(
        searchService: services,
        routeService: services,
        location: services,
        store: store,
        clock: () => services.now,
      );
      await nav.select(place());
      store.reject = true;
      await nav.favorite('test');
      expect(nav.favorites, isEmpty);
      store.reject = false;
      await nav.favorite('test');
      final saved = nav.favorites.single;
      store.reject = true;
      await nav.removeFavorite(saved);
      expect(nav.favorites.single, saved);
      store.reject = false;
      await nav.removeFavorite(saved);
      expect((await store.load()).favorites, isEmpty);
      nav.dispose();
      await services.stream.close();
    },
  );
  for (final en in [false, true]) {
    testWidgets(
      'companion optional map pairing requires explicit selection and a fixed ID (${en ? 'en' : 'zh'})',
      (t) async {
        final service = gps.Services();
        service.searchPending = Completer<List<Place>>()
          ..complete([
            place(identifier: null, name: 'No ID'),
            place(east: 400, name: 'Too far'),
            place(name: 'Matching recorded mall'),
          ]);
        Place? picked;
        await t.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: TextButton(
                  child: const Text('open'),
                  onPressed: () async {
                    picked = await showDialog<Place>(
                      context: ctx,
                      builder: (_) => MallGatePlacePicker(
                        initialQuery: 'mall',
                        gate: gps.point(200),
                        service: service,
                        tr: (a, b) => en ? b : a,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tapLabel(t, 'open');
        expect(picked, isNull);
        expect(find.text('Matching recorded mall'), findsNothing);
        await tapLabel(t, en ? 'Search Apple Maps' : '搜尋 Apple 地圖');
        expect(find.text('No ID'), findsNothing);
        expect(find.text('Too far'), findsNothing);
        await tapLabel(t, 'Matching recorded mall');
        expect(picked?.appleVenueId, venue);
        await servicesClose(service);
      },
    );
  }
  for (final scenario in [
    'shop',
    'compact shop',
    'stale GPS',
    'closure while choosing',
    'camera lost while choosing',
    'G69 R10 closure during replay',
    'G69 R09 first entrance fix expires',
    'second map paired during choice',
    'second map paired before facing check',
    'entrance GPS expires during facing check',
    'retry protected store',
    'finish',
    'finish expires in dialogue',
    'no fixed identity',
    'same device location twice',
  ]) {
    testWidgets('ordinary map arrival from real local graph: $scenario', (
      t,
    ) async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final en = scenario == 'compact shop';
      final theme = await g15CaptureTheme(t);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = en ? const Size(320, 568) : const Size(430, 932);
      addTearDown(t.view.reset);
      final s = (await t.runAsync(testStore))!;
      final m = (await t.runAsync(() => record(s)))!;
      final timed =
          (scenario == 'same device location twice' ||
              scenario.startsWith('G69'))
          ? _TimedArrivalLocation()
          : null;
      final service = timed ?? gps.Services();
      final nav = timed == null
          ? controller(service)
          : NavigationController(
              searchService: timed,
              routeService: timed,
              location: timed,
              store: gps.MemoryStore(),
              clock: () => timed.now,
              wallClock: () => timed.wall,
            );
      final speaker = _DelayedArrivalSpeech();
      final settings = AppSettings.memory(
        language: en ? AppLanguage.english : AppLanguage.chinese,
      );
      await settings.setNavigationRecognition(false);
      final native = RouteNativeFixture()..attach();
      addTearDown(native.detach);
      bool matchingFrames = false;
      var frame = 0;
      final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
          .readAsBytesSync();
      native.changeCapture = (input) => matchingFrames
          ? photoReply(input, grid, ++frame, steps: 12)
          : {'status': 'no_frame'};
      const channel = MethodChannel('hk.pathguide/route_landmark');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'cancel') return null;
        final args = Map<String, Object?>.from(call.arguments as Map);
        final feature = Uint8List.fromList(utf8.encode('feature 1'));
        if (call.method == 'analyze') return analyzeReply(args, feature);
        return {
          ...args,
          'status': 'ok',
          'distances': [
            for (final other in (args['references'] as List).cast<Uint8List>())
              listEquals(other, feature) ? 2.0 : 20.0,
          ],
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      int completed = 0, storeOpens = 0;
      final glasses = m.saved.map.shops.values.singleWhere(
        (shop) => shop.name == '眼鏡舖',
      );
      // Supply only local indoor favourites so initialize does not need to
      // open the paired-shop store before this arrival.
      await settings.rememberIndoorDestination(
        jsonEncode([m.saved.map.id, glasses.id]),
        favorite: true,
      );
      final dest = place(
        identifier: scenario == 'no fixed identity' ? null : venue,
      );
      await nav.select(dest);
      await t.pumpWidget(
        AppLanguageScope(
          language: settings.language,
          child: MaterialApp(
            theme: theme,
            debugShowCheckedModeBanner: false,
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx)
                  .copyWith(textScaler: TextScaler.linear(en ? 2 : 1)),
              child: child!,
            ),
            home: Scaffold(
              body: NavigationPage(
                controller: nav,
                settings: settings,
                speech: gps.SilentSpeech(),
                speaker: speaker,
                mapBuilder: (_, _) => const SizedBox(),
                routePreview: (_) => const SizedBox(),
                openMallStore: () async {
                  if (++storeOpens == 1 &&
                      scenario == 'retry protected store') {
                    throw StateError('synthetic locked store');
                  }
                  return s;
                },
                onIndoor: (_, _) => fail('must not reopen full mall selector'),
                onFinished: () => completed++,
              ),
            ),
          ),
        ),
      );
      await tapLabel(t, en ? 'Start navigation' : '開始導航');
      expect(
        find.byKey(const ValueKey('continue-recorded-mall')),
        findsNothing,
      );
      approach(service);
      service.now += const Duration(seconds: 1);
      if (scenario == 'same device location twice') {
        final stamp = timed!.wall;
        for (final east in [194.0, 195.0]) {
          service.now += const Duration(milliseconds: 200);
          timed.raw(east, stamp);
        }
      } else {
        emitSyntheticPosition(service, 195);
      }
      await t.pumpAndSettle();
      const key = ValueKey('continue-recorded-mall');
      if (scenario == 'no fixed identity' ||
          scenario == 'same device location twice') {
        expect(find.byKey(key), findsNothing);
        if (scenario == 'no fixed identity') {
          expect(nav.state, NavigationState.nearby);
          expect(find.byTooltip('完成戶外導航').hitTestable(), findsOneWidget);
          await t.tap(find.byTooltip('完成戶外導航'));
          await t.pumpAndSettle();
          expect(find.text('已核對入口，繼續去店舖'), findsNothing);
          await tapLabel(t, '繼續導航');
          expect(nav.destination, dest);
        }
        if (scenario == 'same device location twice') {
          expect(nav.state, NavigationState.locationPoor);
          expect(nav.holdReason, NavigationHoldReason.duplicate);
          expect(nav.hasDirection, isFalse);
          expect(nav.canConfirmEntrance, isFalse);
          expect(find.byTooltip('完成戶外導航').hitTestable(), findsNothing);
          service.now += const Duration(seconds: 1);
          service.emit(196);
          await t.pumpAndSettle();
          expect(nav.hasDirection, isFalse);
          expect(find.byKey(key), findsNothing);
          service.now += const Duration(seconds: 1);
          service.emit(197);
          await waitFor(t, find.byKey(key));
          expect(nav.state, NavigationState.nearby);
          expect(find.byTooltip('完成戶外導航').hitTestable(), findsOneWidget);
          expect(nav.destination, dest);
        }
      } else {
        if (scenario == 'retry protected store') {
          final retry = find.byKey(const ValueKey('retry-mall-pairing'));
          await waitFor(t, retry);
          expect(find.byKey(key), findsNothing);
          await t.ensureVisible(retry);
          await t.tap(retry);
        }
        await waitFor(t, find.byKey(key));
        final label = en ? 'Check mall entrance' : '核對商場入口';
        await t.ensureVisible(find.byKey(key));
        await t.pumpAndSettle();
        expect(find.bySemanticsLabel(label), findsOneWidget);
        expect(find.byTooltip(label).hitTestable(), findsOneWidget);
        final choose = en ? 'Choose a shop' : '選擇店舖';
        // Matching GPS + map identity alone cannot expose shops, let alone a direction.
        expect(find.bySemanticsLabel(choose), findsNothing);
        expect(find.text('書店'), findsNothing);
        if (!scenario.startsWith('finish') &&
            scenario != 'G69 R09 first entrance fix expires') {
          matchingFrames = true;
          await waitFor(t, find.bySemanticsLabel(choose));
          expect(frame, greaterThanOrEqualTo(2));
        }
        if (scenario == 'G69 R10 closure during replay') {
          final repeat = find.byTooltip('重聽到達提示');
          final prior = speaker.words.length;
          final wait = speaker.hold = Completer<void>();
          await t.ensureVisible(repeat);
          await t.tap(repeat);
          await t.pump();
          expect(speaker.heldStops, greaterThan(0));
          await t.runAsync(
            () =>
                s.setPassageStatus(m.saved, m.fork.corridor.id, blocked: true),
          );
          await t.pump();
          expect(find.byKey(key), findsNothing);
          wait.complete();
          await t.pumpAndSettle();
          expect(
            speaker.words.skip(prior).where((s) => s.contains('揀店舖')),
            isEmpty,
          );
        } else if (scenario == 'G69 R09 first entrance fix expires') {
          service.now += const Duration(milliseconds: 9500);
          await t.pump(const Duration(seconds: 1));
          await t.pump();
          expect(nav.canConfirmEntrance, isFalse);
          expect(find.byKey(key), findsNothing);
          expect(find.bySemanticsLabel('重新定位'), findsOneWidget);
        } else if (scenario == 'finish' ||
            scenario == 'finish expires in dialogue') {
          await t.tap(find.byTooltip('完成戶外導航'));
          await t.pumpAndSettle();
          expect(find.text('完成導航').hitTestable(), findsOneWidget);
          if (scenario == 'finish expires in dialogue') {
            service.now += const Duration(seconds: 11);
            await t.pump(const Duration(seconds: 1));
            await t.pumpAndSettle();
            expect(find.text('完成導航').hitTestable(), findsNothing);
            expect(find.textContaining('現時未能確認接近目的地'), findsOneWidget);
            expect(nav.destination, dest);
            await t.tap(find.text('確認結束'));
            await pumpToEvent(
              t,
              () => nav.state == NavigationState.idle,
              'GPS teardown and task ending completed',
              runWidgetTimers: true,
            );
            expect(nav.state, NavigationState.idle);
            expect(
              completed,
              0,
            ); // ending the task isn't a verified final arrival
            expect(service.awake, isFalse);
            expect(nav.session, isNull);
          } else {
            await t.tap(find.text('完成導航'));
            for (var i = 0; i < 120 && completed == 0; i++) {
              await t.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 2)),
              );
              await t.pump(const Duration(milliseconds: 16));
            }
            expect(nav.state, NavigationState.idle);
            expect(completed, 1);
            expect(find.byType(MallGuidancePage), findsNothing);
            expect(service.awake, isFalse);
            expect(nav.session, isNull);
          }
        } else {
          await captureG15(t, '66-arrival-${en ? 'en-compact' : 'zh-normal'}');
          await t.tap(find.byKey(key));
          await waitFor(t, find.text('書店'));
          expect(find.text('眼鏡舖'), findsOneWidget);
          expect(
            t.getTopLeft(find.text('眼鏡舖')).dy,
            lessThan(t.getTopLeft(find.text('書店')).dy),
          );
          await captureG15(
            t,
            '66-pick-shop-${en ? 'en-compact' : 'zh-normal'}',
          );
          if (scenario == 'camera lost while choosing') {
            matchingFrames = false;
            await waitFor(t, find.textContaining('入口暫時未能確認。可以先揀店舖'));
            expect(find.bySemanticsLabel(RegExp('已確認.*入口')), findsNothing);
            expect(find.text('書店'), findsOneWidget);
            await tapLabel(t, '書店');
            await waitFor(t, find.byType(MallGuidancePage));
            expect(nav.state, NavigationState.paused);
            expect(completed, 0);
            expect(nav.hasDirection, isFalse);
          } else if (scenario == 'stale GPS') {
            service.now += const Duration(seconds: 11);
            service.emit(200, accuracy: 55);
            await t.pumpAndSettle();
            expect(find.text('書店'), findsNothing);
            expect(find.byType(MallGuidancePage), findsNothing);
            await tapLabel(t, '返回戶外導航');
            expect(nav.destination, dest);
          } else if (scenario == 'second map paired during choice') {
            await t.runAsync(() => anotherBoundMap(s));
            await t.pumpAndSettle();
            expect(find.text('書店'), findsNothing);
            expect(find.textContaining('商場路網已更改'), findsOneWidget);
            await tapLabel(t, '返回戶外導航');
            expect(find.byKey(key), findsNothing);
            expect(find.byType(MallGuidancePage), findsNothing);
            expect(nav.destination, dest);
          } else if (scenario == 'closure while choosing') {
            await t.runAsync(
              () => s.setPassageStatus(
                m.saved,
                m.fork.corridor.id,
                blocked: true,
              ),
            );
            await t.pumpAndSettle();
            expect(find.text('書店'), findsNothing);
            await tapLabel(t, '返回戶外導航');
            expect(
              find.byKey(const ValueKey('continue-recorded-mall')),
              findsNothing,
            );
            expect(find.byType(MallGuidancePage), findsNothing);
            expect(nav.destination, dest);
          } else {
            await tapLabel(t, en ? 'Back to outdoor navigation' : '返回戶外導航');
            await t.pumpAndSettle();
            expect(find.byType(AlertDialog), findsNothing);
            expect(nav.state, NavigationState.nearby);
            expect(nav.destination, dest);
            await t.ensureVisible(find.byKey(key));
            await t.tap(find.byKey(key));
            await waitFor(t, find.text('書店'));
            matchingFrames = false;
            await tapLabel(t, '書店');
            await waitFor(t, find.byType(MallGuidancePage));
            final page = t.widget<MallGuidancePage>(
              find.byType(MallGuidancePage),
            );
            expect(page.startId, m.fork.start.id);
            expect(page.shopId, m.fork.bookShop.id);
            expect(nav.state, NavigationState.paused);
            expect(nav.destination, dest);
            expect(completed, 0);
            if (scenario == 'entrance GPS expires during facing check') {
              service.now += const Duration(seconds: 11);
              await t.pump(const Duration(milliseconds: 801));
              await waitFor(t, find.textContaining('戶外入口定位已失效').first);
              expect(find.textContaining('已到 書店'), findsNothing);
              expect(completed, 0);
              expect(nav.destination, dest);
              expect(nav.state, NavigationState.paused);
              await tapLabel(t, '返回原本戶外路線');
              await waitFor(t, find.byType(NavigationPage));
              expect(nav.destination, dest);
              expect(nav.state, NavigationState.paused);
            }
            if (scenario == 'second map paired before facing check') {
              await t.runAsync(() => anotherBoundMap(s));
              await waitFor(t, find.textContaining('路網已改變或無法讀取').first);
              expect(completed, 0);
              expect(nav.destination, dest);
              expect(nav.state, NavigationState.paused);
            }
            // No fresh entrance frames after shop selection. The earlier
            // verification opened the picker, but cannot authorize indoor walking.
          }
        }
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await servicesClose(service);
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  }
}

Future<void> servicesClose(gps.Services service) => service.stream.close();
