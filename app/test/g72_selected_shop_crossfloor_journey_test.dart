import 'dart:async';
import 'dart:convert';

import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_return_page.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/l10n/app_language.dart';

import 'g66_navigation_arrival_test.dart' as arrival;
import 'mall_lift_test.dart' show recordLift;
import 'support/mall_fixture.dart' show MallFork, mallCapture;

import 'package:pathguide/mall/mall_recording.dart';

import 'navigation_test.dart' as gps;
import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show analyzeReply, photoReply, waitFor;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pathguide/mall/mall_destination.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/app_shell.dart';
import 'package:pathguide/ui/guide_design.dart';
import 'package:pathguide/ui/app_theme.dart';
import 'package:pathguide/ui/demo_page.dart';
import 'package:pathguide/vision/vision_preview.dart';

import 'package:pathguide/vision/pilot_frame_capabilities.dart';
import 'package:pathguide/vision/platform_vision.dart'
    show dualModelTrialEnabled;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
// Same isolated test platform override as the existing recording fixtures.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pathguide/mall/mall_store.dart';

import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_services.dart'
    show SavedDestination;
import 'package:pathguide/navigation/destination_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';

import 'outdoor_route_fixtures.dart';

import 'route_camera_fixture.dart';

class IsolatedPath extends PathProviderPlatform {
  IsolatedPath(this.dir);
  final String dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
  @override
  Future<String?> getTemporaryPath() async => dir;
  @override
  Future<String?> getApplicationDocumentsPath() async => dir;
}

void main() {
  late MallStore journeyMall;
  late Directory models;
  final modelFixtureAssets = <String, ByteData>{};
  setUpAll(() {
    models = Directory.systemTemp.createTempSync('pg-vision-');
    // Widgets exercise native replies rather than asset-channel scheduling.
    // Use the exact bundled bytes, loaded outside the fake widget clock;
    // production SHA-256, size, extraction and manifest checks still run.
    // Default-mode UI tests use mixed10 only; the exact pilot bytes are
    // mandatory when and only when the compile-time trial is enabled.
    for (final name
        in dualModelTrialEnabled
            ? ['yolo26s-pathguide', 'yolo26n-coco']
            : <String>[]) {
      for (final suffix in ['json', 'tflite']) {
        final key = 'assets/models/$name.$suffix';
        modelFixtureAssets[key] = ByteData.sublistView(
          File(key).readAsBytesSync(),
        );
      }
    }
  });
  tearDownAll(() => models.deleteSync(recursive: true));
  final testerBinding = TestWidgetsFlutterBinding.ensureInitialized();
  final visionCalls = <String>[];
  final loadedModels = <Map<Object?, Object?>>[];
  // Legacy UI fixtures deliberately simulate a successful mixed10 fallback
  // when the pilot compile flag is enabled. Real dual-capability transitions
  // are exercised separately by pilot_frame_capabilities_test.
  Map<String, Object> fallbackMetadata({bool loaded = false}) {
    if (loadedModels.isEmpty || loadedModels.last['dualTrialPaths'] == null) {
      return const {};
    }
    final classes = PilotFrameCapabilities.mixed10;
    return {
      'modelMode': 'mixed10_fallback',
      'supportedClassIds': classes.toList(),
      'observedClassIds': loaded ? <int>[] : classes.toList(),
      'modelEvidenceAgeMs': 0,
      if (!loaded) 'observedAtMs': DateTime.now().millisecondsSinceEpoch,
    };
  }

  final speechCalls = <MethodCall>[];
  var sceneObservationEnabled = false;
  const speechLanguages = <String>['zh-HK', 'yue-HK'];

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    visionCalls.clear();
    loadedModels.clear();
    speechCalls.clear();
    sceneObservationEnabled = false;
    rootBundle.evict('assets/models/detector.json');
    rootBundle.evict('assets/models/detector.tflite');
    for (final key in modelFixtureAssets.keys) {
      rootBundle.evict(key);
    }
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (message) {
      final key = const StringCodec().decodeMessage(message);
      final fixture = modelFixtureAssets[key];
      return fixture == null
          ? messenger.delegate.send('flutter/assets', message)
          : SynchronousFuture<ByteData?>(fixture);
    });
    messenger.setMockMethodCallHandler(const MethodChannel('flutter_tts'), (
      call,
    ) async {
      speechCalls.add(call);
      if (call.method == 'speak') {
        scheduleMicrotask(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage(
                'flutter_tts',
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('speak.onStart'),
                ),
                (_) {},
              );
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage(
                'flutter_tts',
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('speak.onComplete'),
                ),
                (_) {},
              );
        });
      }
      if (call.method == 'getLanguages') return speechLanguages;
      return 1;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('hk.pathguide/vision'),
      (call) async {
        visionCalls.add(call.method);
        if (call.method == 'loadModel') {
          loadedModels.add(Map<Object?, Object?>.from(call.arguments as Map));
        }
        if (call.method == 'setSceneObservation') {
          sceneObservationEnabled = (call.arguments as Map)['enabled'] == true;
          return {
            'enabled': sceneObservationEnabled,
            'epoch': 1,
            'motionAvailable': true,
          };
        }
        return switch (call.method) {
          'startPreview' => <String, Object>{'started': true},
          'modelDir' => models.path,
          'loadModel' => <String, Object>{
            ...fallbackMetadata(loaded: true),
            'loaded': true,
            'classes':
                (call.arguments as Map)['model'].toString().contains(
                  'detector-hk9',
                )
                ? 9
                : 10,
            'inputSize': 640,
          },
          'status' => <String, Object>{
            'ready': true,
            'sceneObservationEnabled': sceneObservationEnabled,
          },
          'captureSceneFrame' => Uint8List.fromList([1]),
          _ => null,
        };
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('hk.pathguide/vision/frame'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('hk.pathguide/vision/scene'),
      (_) async => null,
    );
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    testerBinding.platformDispatcher.clearAccessibilityFeaturesTestValue();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', null);
    for (final name in [
      'flutter_tts',
      'hk.pathguide/vision',
      'hk.pathguide/vision/frame',
      'hk.pathguide/vision/scene',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(name), null);
    }
  });

  Future<void> flushAsync(WidgetTester tester) async {
    // PlatformVision materializes the bundled model through multiple real async
    // hops. A plain fake-clock pump can observe the UI before that chain finishes.
    bool verifyingModel() =>
        visionCalls.lastIndexOf('modelDir') >
            visionCalls.lastIndexOf('loadModel') &&
        visionCalls.lastIndexOf('modelDir') >
            visionCalls.lastIndexOf('release');
    for (var i = 0; i < 4 || (i < 150 && verifyingModel()); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(
        i < 4 ? const Duration(milliseconds: 20) : Duration.zero,
      );
    }
  }

  Future<void> start(
    WidgetTester tester, {
    SourceMode initialMode = SourceMode.camera,
    AppSection initialSection = AppSection.visionDiagnostics,
    required AppSettings settings,
  }) async {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    const screenshotDirectory = String.fromEnvironment('PATHGUIDE_SCREENSHOTS');
    if (screenshotDirectory.isNotEmpty && Platform.isMacOS) {
      await tester.runAsync(() async {
        final loader = FontLoader('PathGuidePreview')
          ..addFont(
            File('/System/Library/Fonts/STHeiti Light.ttc')
                .readAsBytes()
                .then((bytes) => ByteData.sublistView(bytes)),
          );
        await loader.load();
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await icons.load();
      });
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('test-preview'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: screenshotDirectory.isNotEmpty && Platform.isMacOS
              ? buildAppTheme().copyWith(
                  textTheme: buildAppTheme().textTheme.apply(
                    fontFamily: 'PathGuidePreview',
                  ),
                  primaryTextTheme: buildAppTheme().primaryTextTheme.apply(
                    fontFamily: 'PathGuidePreview',
                  ),
                )
              : buildAppTheme(),
          builder: (ctx, child) =>
              AppLanguageScope(language: settings.language, child: child!),
          home: AppShell(
            initialSection: initialSection,
            initialVisionMode: initialMode,
            settings: settings,
            navigationMallStore: () => Future.value(journeyMall),
          ),
        ),
      ),
    );
    await tester.pump();
    await flushAsync(tester);
    await tester.pump(const Duration(milliseconds: 240));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    // 廣播流取消的完成通知可能在測試假時鐘以外的 zone。
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    debugDefaultTargetPlatformOverride = null;
  }

  Future<void> capture(WidgetTester tester, String name) async {
    const dir = String.fromEnvironment('PATHGUIDE_SCREENSHOTS');
    if (dir.isEmpty) return;
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('test-preview')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(dir).create(recursive: true);
      await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  void questionFrame(double x, {int? observedAtMs, bool empty = false}) {
    ServicesBinding.instance.channelBuffers.push(
      'hk.pathguide/vision/frame',
      const StandardMethodCodec().encodeSuccessEnvelope({
        ...fallbackMetadata(),
        'detections': [
          if (!empty)
            {'id': 7, 'score': .95, 'cx': x, 'cy': .5, 'w': .1, 'h': .2},
        ],
        'frameWidth': 1280,
        'frameHeight': 720,
        // Native pilot and fallback frames must carry fresh evidence time (R7).
        'observedAtMs': observedAtMs ?? DateTime.now().millisecondsSinceEpoch,
      }),
      (_) {},
    );
  }

  testWidgets(
    'G72 selected Cafe: one AppShell, paired two-floor lift, distinct outward exit and outdoor return',
    (t) async {
      // No native rendering or Maps network. Only the binary method boundary is substituted.
      final platform =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      platform.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(
        () => platform.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        ),
      );
      final semantics = t.ensureSemantics();
      var disposedSemantics = false;
      addTearDown(() {
        if (!disposedSemantics) semantics.dispose();
      });
      Map<String, Object?>? sharedModel;
      final routeNative = RouteNativeFixture()
        ..startObjects = (args) {
          sharedModel = args;
          return {
            'loaded': true,
            'classes': 10,
            'inputSize': 640,
            if (dualModelTrialEnabled) ...{
              'modelMode': 'mixed10_fallback',
              'supportedClassIds': PilotFrameCapabilities.mixed10.toList(),
              'observedClassIds': <int>[],
            },
          };
        }
        ..attach();
      addTearDown(routeNative.detach);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final sandbox = Directory.systemTemp.createTempSync(
        'pg72-selected-cafe-',
      );
      addTearDown(() => sandbox.deleteSync(recursive: true));
      final oldPath = PathProviderPlatform.instance;
      PathProviderPlatform.instance = IsolatedPath(sandbox.path);
      addTearDown(() => PathProviderPlatform.instance = oldPath);
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      final settings = await AppSettings.load();
      final park = Place(
        provider: MapProvider.apple,
        id: 'g69-park',
        name: '測試公園',
        address: '測試位置',
        coordinate: gps.point(0),
      );
      await SecureDestinationStore().save([
        SavedDestination.fromPlace(park, park.name),
      ], []);
      expect(AppShell(settings: settings).navigationMallStore, isNull);
      final fork = MallFork();
      late MallSavedMap savedMall;
      late MallShop cafe;
      late MallStart returnDeparture;
      late MallExit outwardExit;
      await t.runAsync(() async {
        final ms = await MallStore.open(
          root: Directory('${sandbox.path}/paired-mall'),
          vault: TestVault(),
        );
        final rec = fork.recording;
        rec.continueFrom(fork.start.id);
        rec.connectGate(
          MallGate(
            fork.start.id,
            gps.point(140),
            accuracy: 5,
            stepFree: true,
            appleVenueId: arrival.venue,
          ),
        );
        final first = await recordLift(ms, fork);
        cafe = first.map.search('Cafe').single;
        final forward = first.map.itinerary(fork.start.id, cafe.id)!;
        expect(forward.liftLegs.length, 1);
        final upper = MallRecording(
          id: first.map.id,
          name: first.map.name,
          floor: const MallFloor('upper', 'L7'),
          existing: first,
        );
        returnDeparture = upper.recordStart(
          name: '',
          facing: '返升降機',
          existingNodeId: forward.after.single.toId,
          capture: mallCapture(upper.id, 30),
        );
        upper.beginSegment(MallDirection.left);
        upper.recordApproach(mallCapture(upper.id, 31));
        final wait = upper.finishSegment(
          name: '',
          existingNodeId: first.map.starts[forward.lift!.exitId]!.nodeId,
          capture: mallCapture(upper.id, 32),
        );
        upper.recordLiftWait('West');
        final upperSaved = await ms.saveRecording(upper);
        final lower = MallRecording(
          id: first.map.id,
          name: first.map.name,
          floor: MallFork.floor,
          existing: upperSaved,
        );
        final lowerPose = lower.recordStart(
          name: '',
          facing: '向出口',
          existingNodeId: first.map.segments[forward.lift!.waitId]!.toId,
          capture: mallCapture(lower.id, 33),
        );
        lower.beginSegment(MallDirection.straight);
        lower.recordApproach(mallCapture(lower.id, 34));
        final outward = lower.finishSegment(
          name: '',
          existingNodeId: fork.start.nodeId,
          capture: mallCapture(lower.id, 35),
        );
        outwardExit = lower.recordExit(fork.start.id);
        expect(
          lower.build().itineraryToExit(returnDeparture.id, outwardExit.id),
          isNull,
        );
        lower.continueFrom(lowerPose.id);
        lower.pairLift(wait.id, '地下');
        savedMall = await ms.saveRecording(lower);
        final returned = savedMall.map.itineraryToExit(
          returnDeparture.id,
          outwardExit.id,
        )!;
        expect(returned.liftLegs.length, 1);
        expect(returned.lift!.waitId, wait.id);
        expect(returned.after.single.id, outward.id);
        // Read the same protected store rather than inject a fresh graph
        // or bypass the production route/version identity.
        journeyMall = ms;
        expect(
          (await journeyMall.readCurrent(savedMall.map.id)).map.toMap(),
          savedMall.map.toMap(),
        );
        final os = await OutdoorRouteStore.open();
        await os.save('fixture_walk', '測試熟路', cornerRoute());
      });
      await settings.recordCompletedOutdoorRoute('fixture_walk');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const menu = MethodChannel('hk.pathguide/menu');
      const connectivity = MethodChannel(
        'dev.fluttercommunity.plus/connectivity',
      );
      const nav = MethodChannel('hk.pathguide/navigation');
      const legacy = MethodChannel('plugins.flutter.io/firebase_functions');
      const callable = BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call',
        StandardMessageCodec(),
      );
      final jpeg = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
          .readAsBytesSync();
      final navCalls = <String>[], cloudCalls = <Object?>[];
      final plannedDestinations = <String>[];
      final plannedOrigins = <Coordinate>[];
      // Keep the original no-detour fixture available as a direct control.
      // The normal role includes the required real bounded replan.
      const exerciseReplan = bool.fromEnvironment(
        'PG72_SELECTED_CAFE_REPLAN',
        defaultValue: true,
      );
      final speechNetworkPermissions = <Object?>[];
      messenger.setMockMethodCallHandler(menu, (call) async {
        if (call.method == 'listenMenuQuery') {
          speechNetworkPermissions.add((call.arguments as Map)['allowNetwork']);
          return {'outcome': 'finalText', 'text': 'Cafe'};
        }
        return null;
      });
      messenger.setMockMethodCallHandler(connectivity, (_) async => ['none']);
      messenger.setMockMethodCallHandler(legacy, (c) async {
        cloudCalls.add(c.method);
        throw PlatformException(code: 'unexpected_cloud');
      });
      messenger.setMockDecodedMessageHandler<Object?>(callable, (v) async {
        cloudCalls.add(v);
        return ['unexpected_cloud', 'Blocked', null];
      });

      Map<String, Object> fixMap(double x, double y, double radius) => {
        'coordinate': gps.point(x, y).toMap(),
        'accuracy': radius,
        'ageSeconds': 0.0,
        'sampledAtMillis': DateTime.now().toUtc().millisecondsSinceEpoch,
      };
      final matched = arrival.place(east: 140);
      final corners = [
        gps.point(0),
        gps.point(78),
        gps.point(78, 30),
        gps.point(140, 30),
        gps.point(140),
      ];
      WalkingRoute way(int n) => WalkingRoute(
        provider: MapProvider.apple,
        id: 'route-$n',
        polyline: corners,
        distance: 200 + n.toDouble(),
        duration: 145 + n.toDouble(),
        notices: ["測試通道 $n"],
        steps: [
          for (var i = 0; i < corners.length - 1; i++)
            RouteStep(
              instructions: ['沿通道向前', '左轉上斜路', '右轉向商場', '右轉向入口'][i],
              polyline: [corners[i], corners[i + 1]],
            ),
        ],
      );
      final backCorners = corners.reversed.toList();
      WalkingRoute returnWay() => WalkingRoute(
        provider: MapProvider.apple,
        id: 'return-park',
        polyline: backCorners,
        distance: 200,
        duration: 145,
        steps: [
          for (var i = 0; i < backCorners.length - 1; i++)
            RouteStep(
              instructions: ['沿回程通道向前', '左轉離開商場', '左轉落斜路', '右轉向公園'][i],
              polyline: [backCorners[i], backCorners[i + 1]],
            ),
        ],
      );
      var latestX = 0.0, latestY = 0.0;
      Coordinate requestedOrigin(MethodCall c) =>
          Coordinate.fromMap((c.arguments as Map)['origin'] as Map);
      double localNorth(Coordinate point) =>
          (point.latitude - gps.point(0).latitude) * 111195;
      WalkingRoute replannedWay(Coordinate origin) {
        final north = localNorth(origin);
        final points = [origin, gps.point(140, north), gps.point(140)];
        final distance =
            points[0].distanceTo(points[1]) + points[1].distanceTo(points[2]);
        return WalkingRoute(
          provider: MapProvider.apple,
          id: 'cafe-new-origin',
          polyline: points,
          distance: distance,
          duration: distance / 1.4,
          notices: const ['新路線：由最新核實位置重新規劃'],
          steps: [
            RouteStep(instructions: '沿新通道向前', polyline: points.sublist(0, 2)),
            RouteStep(instructions: '右轉去已錄入口', polyline: points.sublist(1)),
          ],
        );
      }

      bool returnRequest(MethodCall c) =>
          (c.arguments as Map)['destination']['id'] == park.id;
      bool useNewOrigin(MethodCall c) =>
          exerciseReplan &&
          !returnRequest(c) &&
          localNorth(requestedOrigin(c)) > 65;
      final matchedOffer = await t.runAsync(
        () => matchRecordedMallArrival(
          journeyMall,
          matched,
          way(2),
          const NavigationRules(),
        ),
      );
      expect(
        matchedOffer,
        isNotNull,
        reason: 'fixture map/route/venue lookup must be valid',
      );
      messenger.setMockMethodCallHandler(nav, (call) async {
        navCalls.add(call.method);
        if (call.method == 'calculateRoute' ||
            call.method == 'calculateRouteAlternatives') {
          plannedDestinations.add(
            (call.arguments as Map)['destination']['id'] as String,
          );
          plannedOrigins.add(requestedOrigin(call));
        }
        switch (call.method) {
          case 'searchPlaces':
            return [matched.toMap()];
          case 'currentLocation':
            return fixMap(latestX, latestY, 5);
          case 'calculateRouteAlternatives':
            if (useNewOrigin(call)) {
              return [replannedWay(requestedOrigin(call)).toMap()];
            }
            return returnRequest(call)
                ? [returnWay().toMap()]
                : [way(1).toMap(), way(2).toMap()];
          case 'calculateRoute':
            if (useNewOrigin(call)) {
              return replannedWay(requestedOrigin(call)).toMap();
            }
            return returnRequest(call) ? returnWay().toMap() : way(1).toMap();
          default:
            return null;
        }
      });
      const locationWire = MethodChannel('hk.pathguide/navigation/location');
      var locationSubscribed = false;
      messenger.setMockMethodCallHandler(locationWire, (call) async {
        if (call.method == 'listen') locationSubscribed = true;
        if (call.method == 'cancel') locationSubscribed = false;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(locationWire, null));
      const facingWire = MethodChannel('hk.pathguide/navigation/facing');
      // No optical alignment observations are injected by this role. The
      // actual native channel is mocked to remain available for cancellation,
      // not to automatically confirm the direction of a stationary user.
      messenger.setMockMethodCallHandler(facingWire, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(facingWire, null));
      // All observations below enter the real application's location-event
      // channel, including the production receive clock. The original replay
      // delivered four metres after 5ms of wall time; that is not a walking
      // observation. Retain the entire route and every UI assertion while
      // spacing actual synthetic native samples at a plausible walking rate.
      DateTime? lastOutdoorSample;
      Future<bool> gpsFix(
        double x,
        double y, {
        double accuracy = 5,
        double? measuredCourse,
        bool Function()? stillWalking,
      }) async {
        if (stillWalking?.call() == false) return false;
        final meters = gps.point(latestX, latestY).distanceTo(gps.point(x, y));
        final interval = Duration(
          milliseconds: (meters / 2.5 * 1000).ceil() + 50,
        );
        final earliest = lastOutdoorSample?.add(interval);
        final remaining =
            earliest?.difference(DateTime.now()) ??
            const Duration(milliseconds: 50);
        if (remaining > Duration.zero) {
          await t.runAsync(() => Future<void>.delayed(remaining));
        }
        // A replan can run asynchronously during the real waiting interval.
        // The simulated user stops when the UI tells them to, rather than
        // continuing to inject another coordinate after the accepted origin.
        if (stillWalking?.call() == false) return false;
        // A course is explicitly supplied by the scenario only for actual
        // synthetic walking. It must never be inferred from the expected route,
        // added to stationary samples, or used as a shortcut for GPS evidence.
        if (measuredCourse != null) {
          expect(meters, greaterThan(0));
          expect(accuracy, lessThanOrEqualTo(15));
        }
        latestX = x;
        latestY = y;
        lastOutdoorSample = DateTime.now();
        ServicesBinding.instance.channelBuffers.push(
          locationWire.name,
          const StandardMethodCodec().encodeSuccessEnvelope({
            ...fixMap(x, y, accuracy),
            if (measuredCourse != null) ...{
              'course': measuredCourse,
              'courseAccuracy': 8.0,
              'speed': 2.0,
              'speedAccuracy': 0.15,
            },
          }),
          (_) {},
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 15));
        return true;
      }

      String card({bool indoor = false}) {
        final matching = find.byWidgetPredicate(
          (w) => w is GuideStatus && w.navigationCard,
        );
        // During the handoff transition the paused outdoor route remains
        // mounted behind the foreground mall. Read only the mall's real card.
        final card = indoor
            ? find.descendant(
                of: find.byType(MallGuidancePage),
                matching: matching,
              )
            : matching;
        expect(
          card,
          findsOneWidget,
          reason:
              'Guidance card required here. Visible text: '
              '${find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().take(20).join(" | ")}',
        );
        return t.widget<GuideStatus>(card).message;
      }

      // A terminal comparison may legitimately remove the guidance card.
      // Failure details must not themselves require a particular screen.
      String visibleStatus() => find
          .byType(Text)
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .whereType<String>()
          .take(25)
          .join(' | ');
      // Feed only at the native observation boundary. Map evidence and progression are real.
      (int, int, bool, List<String>)? next;
      var observedText = <String>[];
      final requestedOcr = <List<String>>[];
      var ref = 0, sequence = 0, compared = 0;
      var captureRequests = 0, sampleAttempts = 0, analyzed = 0;
      int? comparedRequest;
      bool dropNextCapture = false;
      bool sendExpiredPhoto = false;
      String? stagedImageSha, analyzedImageSha, comparedImageSha;
      int? analyzedSequence, comparedSequence;
      int? droppedBeforeAnalysis, droppedBeforeCompare;
      int staleAttempts = 0, expiredJpegAttempts = 0;
      final rejectedImageShas = <String>{};
      final freshImageShas = <String>{};
      final verifiedCompareShas = <String>{};
      final frameProofs = <({int scene, int sequence, String sha})>[];
      Object? walkingOwner;
      int? lastIndoorSteps;
      var obeyedStationaryFrames = 0, movedFrames = 0;
      bool mustStandStill(String instruction) => [
        '請停低',
        '請企定',
        '保持原位',
        '保持原地',
        '方向提示已停',
        '方向提示已暫停',
        '步行提示已停',
        '方向已停',
        '暫停方向',
        '請等候',
        'Directions paused',
        'Stand still',
        'Stop.',
        'Walking directions paused',
      ].any(instruction.contains);
      // The real camera offers a new frame on the next poll after a stale or
      // undeliverable frame. Keep the scene, not an old image, available until
      // that exact scene has reached the landmark comparison boundary.
      routeNative.changeCapture = (incoming) {
        captureRequests++;
        final obs = next;
        if (obs == null || sampleAttempts >= 5) return {'status': 'no_frame'};
        sampleAttempts++;
        if (dropNextCapture) {
          dropNextCapture = false;
          staleAttempts++;
          droppedBeforeAnalysis = analyzed;
          droppedBeforeCompare = compared;
          // The stale frame must not reach Vision. Another poll may obtain
          // a NEW frame from the same physical scene.
          return {'status': 'stale_frame'};
        }
        if (sendExpiredPhoto) {
          sendExpiredPhoto = false;
          expiredJpegAttempts++;
          // Native returned a well-formed JPEG, not an error. Its coherent
          // timestamps prove that the image itself is already 2,001 ms old.
          final expired = photoReply(incoming, jpeg, ++sequence, steps: obs.$2);
          final header = expired['header'] as Map;
          header['ageMs'] = 2001.0;
          header['capturedHostSeconds'] =
              (header['nativeNowHostSeconds'] as num).toDouble() - 2.001;
          header.remove('stationaryHostSeconds');
          final sha = expired['sha256'] as String;
          expect(rejectedImageShas.add(sha), isTrue);
          expect(freshImageShas, isNot(contains(sha)));
          debugPrintSynchronously(
            'EXPIRED-JPEG scene=${obs.$1} sequence=$sequence sha=$sha',
          );
          return expired;
        }
        if (droppedBeforeAnalysis != null) {
          expect(analyzed, droppedBeforeAnalysis);
          expect(compared, droppedBeforeCompare);
          droppedBeforeAnalysis = droppedBeforeCompare = null;
        }
        ref = obs.$1;
        observedText = obs.$4;
        final reply = photoReply(incoming, jpeg, ++sequence, steps: obs.$2);
        stagedImageSha = reply['sha256'] as String;
        expect(freshImageShas.add(stagedImageSha!), isTrue);
        expect(rejectedImageShas, isNot(contains(stagedImageSha!)));
        final h = reply['header'] as Map;
        if (obs.$3) {
          h['stationaryHostSeconds'] = 100.0 + sequence - .05;
        } else {
          h.remove('stationaryHostSeconds');
        }
        return reply;
      };
      const landmark = MethodChannel('hk.pathguide/route_landmark');
      messenger.setMockMethodCallHandler(landmark, (c) async {
        if (c.method == 'cancel') return null;
        final a = Map<String, Object?>.from(c.arguments as Map);
        if (c.method == 'analyze') {
          analyzed++;
          expect(a['inputSha'], stagedImageSha);
          expect(rejectedImageShas, isNot(contains(a['inputSha'])));
          analyzedImageSha = a['inputSha'] as String;
          analyzedSequence = sequence;
          if (a['includeText'] != false) {
            requestedOcr.add(List.of(observedText));
          }
          return analyzeReply(
            a,
            Uint8List.fromList(utf8.encode('feature $ref')),
            text: observedText,
          );
        }
        expect(c.method, 'compare');
        expect(analyzedSequence, sequence);
        expect(analyzedImageSha, stagedImageSha);
        comparedSequence = analyzedSequence;
        comparedImageSha = analyzedImageSha;
        expect(comparedImageSha, isNotNull);
        expect(rejectedImageShas, isNot(contains(comparedImageSha!)));
        expect(verifiedCompareShas.add(comparedImageSha!), isTrue);
        frameProofs.add((
          scene: ref,
          sequence: sequence,
          sha: comparedImageSha!,
        ));
        compared++;
        expect(utf8.decode(a['query'] as Uint8List), 'feature $ref');
        comparedRequest = captureRequests;
        next = null;
        return {
          ...a,
          'status': 'ok',
          'distances': [
            for (final r in (a['references'] as List).cast<Uint8List>())
              listEquals(r, a['query'] as Uint8List) ? 2.0 : 20.0,
          ],
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(landmark, null));
      Future<void> see(
        int frame,
        int steps, {
        bool still = true,
        List<String> text = const [],
      }) async {
        expect(
          next,
          isNull,
          reason: 'A previous scene must not still be staged',
        );
        final identity = (
          routeNative.current!['session'],
          routeNative.current!['generation'],
        );
        final instruction = card(indoor: true);
        if (walkingOwner != identity) {
          walkingOwner = identity;
          lastIndoorSteps = null;
          expect(steps, 0, reason: 'New route-camera session starts at rest');
        }
        final beforeSteps = lastIndoorSteps ?? 0;
        if (mustStandStill(instruction)) {
          expect(
            steps,
            beforeSteps,
            reason:
                'The role must not add steps when the app says stop: $instruction',
          );
          expect(
            still,
            isTrue,
            reason: 'The role must stand still when told: $instruction',
          );
          obeyedStationaryFrames++;
          debugPrintSynchronously(
            'ROLE-STOP scene=$frame steps=$steps cue=$instruction',
          );
        }
        expect(steps, greaterThanOrEqualTo(beforeSteps));
        if (steps > beforeSteps) {
          expect(mustStandStill(instruction), isFalse);
          expect(
            instruction,
            anyOf(
              contains('直行'),
              contains('繼續行'),
              contains('準備左轉'),
              contains('準備右轉'),
              contains('喺呢度左轉'),
              contains('喺呢度右轉'),
            ),
            reason: 'Every new step in the indoor role requires a current walking cue',
          );
          movedFrames++;
          debugPrintSynchronously(
            'ROLE-WALK scene=$frame steps=$beforeSteps->$steps cue=$instruction',
          );
        }
        lastIndoorSteps = steps;
        final prior = compared,
            priorAnalyses = analyzed,
            priorSequence = sequence;
        final priorStops = routeNative.calls.where((c) => c == 'stop').length;
        sampleAttempts = 0;
        comparedRequest = null;
        stagedImageSha = analyzedImageSha = comparedImageSha = null;
        analyzedSequence = comparedSequence = null;
        next = (frame, steps, still, text);
        final elapsed = Stopwatch()..start();
        await t.pump(const Duration(milliseconds: 801));
        // Bound the test's wait, not the captured frame's validity. If the
        // app rejects a capture before comparing it, only a newly captured
        // identical scene (new JPEG and sequence) may be offered at the next
        // native capture request. No fake clock change bypasses age checks.
        while (compared == prior &&
            elapsed.elapsed < const Duration(seconds: 6)) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await t.pump(const Duration(milliseconds: 20));
        }
        expect(
          compared,
          greaterThan(prior),
          reason:
              'actual reference matcher did not receive frame $frame/$steps; attempts=$sampleAttempts, analyzed=${analyzed - priorAnalyses}, sceneId=$sequence, ui=${visibleStatus()}',
        );
        expect(next, isNull);
        expect(sequence, greaterThan(priorSequence));
        expect(comparedRequest, isNotNull);
        expect(comparedSequence, sequence);
        expect(comparedImageSha, isNotNull);
        expect(comparedImageSha, stagedImageSha);
        // The next actual native poll tells us the prior asynchronous
        // compare, current-view verification, storage check and UI update
        // have returned. A final exit can stop the camera instead.
        while (captureRequests <= comparedRequest! &&
            routeNative.calls.where((c) => c == 'stop').length == priorStops &&
            elapsed.elapsed < const Duration(seconds: 6)) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await t.pump(const Duration(milliseconds: 20));
        }
        expect(
          captureRequests > comparedRequest! ||
              routeNative.calls.where((c) => c == 'stop').length > priorStops,
          isTrue,
          reason:
              'landmark comparison did not finish/release camera for $frame/$steps: ${visibleStatus()}',
        );
        debugPrintSynchronously(
          'SCENE-ACK ref=$frame/$steps attempts=$sampleAttempts seq=$sequence compares=${compared - prior}',
        );
        await t.pump();
        debugPrintSynchronously(
          'ROLE-CUE scene=$frame steps=$steps after=${visibleStatus()}',
        );
      }

      // Exercise both stale input contracts without making the capture age,
      // outdoor proof, compare result or physical steps look fresh.
      Future<void> rejectExpiredThenCompare(int scene, int steps) async {
        expect(mustStandStill(card(indoor: true)), isTrue);
        final priorStale = staleAttempts,
            priorExpired = expiredJpegAttempts,
            priorComparisons = compared,
            previousSequence = sequence;
        dropNextCapture = true;
        sendExpiredPhoto = true;
        await see(scene, steps);
        expect(staleAttempts, priorStale + 1);
        expect(expiredJpegAttempts, priorExpired + 1);
        expect(sendExpiredPhoto, isFalse);
        expect(sampleAttempts, greaterThanOrEqualTo(3));
        expect(compared, priorComparisons + 1);
        expect(comparedSequence, greaterThanOrEqualTo(previousSequence + 2));
        expect(
          mustStandStill(card()),
          isTrue,
          reason:
              'Two rejected inputs and ONE new image never confirm the pose',
        );
        debugPrintSynchronously(
          'G75-STALE-REJECTED scene=$scene steps=$steps nativeStale=1 expiredJpeg=1 newCompare=1',
        );
      }

      addTearDown(() {
        for (final c in [menu, connectivity, nav, legacy]) {
          messenger.setMockMethodCallHandler(c, null);
        }
        messenger.setMockDecodedMessageHandler<Object?>(callable, null);
      });
      Future<void> wait(Finder f) async {
        for (var i = 0; i < 1200; i++) {
          await t.pump(const Duration(milliseconds: 16));
          if (f.evaluate().isNotEmpty &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty &&
              find.byType(CircularProgressIndicator).evaluate().isEmpty) {
            return;
          }
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
        }
        expect(
          f,
          findsWidgets,
          reason: find
              .byType(Text)
              .evaluate()
              .map((e) => (e.widget as Text).data)
              .whereType<String>()
              .join(' | '),
        );
      }

      Future<void> revealHub(Finder f, {double delta = 125}) async {
        final scroll = find
            .descendant(
              of: find.byKey(
                const ValueKey('navigation-hub-favourites-scroll'),
              ),
              matching: find.byType(Scrollable),
            )
            .first;
        if (scroll.evaluate().isNotEmpty) {
          for (var i = 0; i < 30 && f.evaluate().isEmpty; i++) {
            final action = delta > 0
                ? ui.SemanticsAction.scrollUp
                : ui.SemanticsAction.scrollDown;
            final found = find.semantics.byPredicate(
              (node) => node.getSemanticsData().hasAction(action),
            );
            if (found.evaluate().isNotEmpty) {
              final id = found.evaluate().first.id;
              t.semantics.performAction(
                find.semantics.byPredicate((node) => node.id == id),
                action,
              );
            }
            await t.pumpAndSettle();
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 30)),
            );
            await t.pumpAndSettle();
          }
        }
        await wait(f);
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
      }

      var semanticActivations = 0;
      Future<void> tap(Finder f) async {
        await wait(f);
        await t.pumpAndSettle();
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        expect(f.first.hitTestable(), findsOneWidget);
        {
          // Select the accessible control from traversal order, then invoke its
          // actual semantics tap action instead of using screen coordinates.
          try {
            final wanted = t.getSemantics(f.first);
            final traversable = t.semantics
                .simulatedAccessibilityTraversal()
                .any((node) => node.id == wanted.id);
            final data = wanted.getSemanticsData();
            if (traversable &&
                data.hasAction(ui.SemanticsAction.tap) &&
                (data.label.isNotEmpty || data.tooltip.isNotEmpty)) {
              debugPrintSynchronously('AX-TAP ${data.label} / ${data.tooltip}');
              t.semantics.tap(
                find.semantics.byPredicate((node) => node.id == wanted.id),
              );
              semanticActivations++;
            } else {
              fail(
                'AX-NO-TAP label=${data.label} tooltip=${data.tooltip} action=${data.hasAction(ui.SemanticsAction.tap)} inTraversal=$traversable',
              );
            }
          } catch (ex) {
            fail('AX-LOOKUP-FAILED $ex');
          }
        }
        await t.pump(const Duration(milliseconds: 400));
        await flushAsync(t);
      }

      Future<void> shot(String label) async {
        expect(t.takeException(), isNull);
        await capture(t, 'selected-cafe-$label');
        debugPrintSynchronously('AX-BEGIN $label');

        for (final node in t.semantics.simulatedAccessibilityTraversal()) {
          final data = node.getSemanticsData();
          if (data.label.isNotEmpty || data.tooltip.isNotEmpty) {
            debugPrintSynchronously('AX ${data.label} | ${data.tooltip}');
          }
        }
        debugPrintSynchronously('AX-END $label');
        debugPrintSynchronously(
          'TTS-LATEST ${speechCalls.where((call) => call.method == "speak").map((call) => call.arguments).toList().reversed.take(3).join(" || ")}',
        );
        debugPrintSynchronously('PASS $label');
      }

      await start(t, initialSection: AppSection.home, settings: settings);
      expect(visionCalls, isEmpty);
      await shot('01-home-camera-not-started');
      await tap(find.text('即時物件辨識'));
      await tap(find.text('開相機開始辨識'));
      await flushAsync(t);
      expect(visionCalls, contains('startPreview'));
      questionFrame(.15);
      await flushAsync(t);
      await shot('02-recognition-mocked-frame');
      questionFrame(.15);
      await t.pump();
      await flushAsync(t);
      await tap(find.byKey(const ValueKey('vision-settings-button')));
      await tap(find.byKey(const ValueKey('ask-recognition')));
      await t.pumpAndSettle();
      questionFrame(.15);
      await t.pump();
      await tap(find.text('左邊有咩？'));
      await t.pumpAndSettle();
      expect(
        speechCalls.where((c) => c.method == 'speak').last.arguments,
        contains('垃圾桶'),
      );
      await shot('03-offline-ask');
      await tap(find.byTooltip('辨識設定'));
      await shot('02a-runtime-settings');
      await tap(find.byKey(const ValueKey('runtime-recognition-done')));
      await shot('02b-settings-closed');
      final scene = t.widget<GuideRoundAction>(
        find.byKey(const ValueKey('live-scene-auto')),
      );
      if (!const bool.fromEnvironment('SCENE_DESCRIPTION_ENABLED')) {
        expect(scene.label, '場景描述未啟用');
        expect(scene.onPressed, isNull);
      }
      debugPrintSynchronously(
        'SCENE-BUTTON-ENABLED: ${scene.onPressed != null}',
      );
      // Do not tap a consent or service entry, even if a live provider is configured.

      await tap(find.byKey(const ValueKey('recognition-start-pause')));
      await shot('04-paused-recognition');
      await tap(find.byKey(const ValueKey('recognition-start-pause')));
      await flushAsync(t);
      questionFrame(.85);
      await flushAsync(t);
      await shot('05-resumed-recognition');
      await tap(find.byTooltip('結束'));
      expect(find.byType(VisionPreview), findsNothing);
      await tap(find.text('路線導航'));
      await tap(find.text('略過說明'));
      await waitFor(
        t,
        find.byKey(const ValueKey('navigation-hub-favourites-scroll')),
      );
      await t.pumpAndSettle();
      await shot('10-navigation-hub');
      await revealHub(find.text('最近完成重行'));
      expect(find.text('測試熟路'), findsOneWidget);
      await shot('10a-recent-walk-shortcut');
      await revealHub(find.text('搜尋目的地'), delta: -125);
      await tap(find.text('搜尋目的地'));
      await tap(find.text('講出目的地'));
      final label = MallDestination(savedMall, cafe).label;
      final preselected =
          'mall/${savedMall.map.id}/${cafe.id}/${fork.start.id}';
      await wait(find.text(label));
      expect(speechNetworkPermissions, [false]);
      expect(navCalls, contains('searchPlaces'));
      await shot('11-cafe-local-recorded-search');

      await tap(find.text(label));
      await wait(find.text('路線 2'));
      await tap(find.text('路線 2'));
      await shot('g69-12-route-selected');
      await tap(
        find.descendant(
          of: find.byKey(const ValueKey('outdoor-preview-start')),
          matching: find.byType(FilledButton),
        ),
      );
      await wait(find.byKey(const ValueKey('navigation-help')));
      await gpsFix(0, 0, accuracy: 25);
      await gpsFix(0, 0, accuracy: 25);
      expect(card(), isNot(contains('沿通道向前')));
      final retry = find.bySemanticsLabel('重新定位');
      await tap(retry);
      await gpsFix(0, 0);
      expect(card(), isNot(contains('沿通道向前')));
      await gpsFix(0, 0);
      // Same Build71 stationary GPS inputs still confirm the location; Build72
      // must not infer walking direction until separately measured evidence.
      expect(card(), isNot(contains('沿通道向前')));
      await shot('g72-13-stationary-position-only');
      final stoppedSpeechIndex = speechCalls.length;
      await tap(find.bySemanticsLabel('重聽目前狀態'));
      expect(
        speechCalls
            .skip(stoppedSpeechIndex)
            .where((c) => c.method == 'speak')
            .map((c) => c.arguments.toString()),
        everyElement(isNot(contains('沿通道向前'))),
      );
      await gpsFix(2, 0, measuredCourse: 90);
      await gpsFix(4, 0, measuredCourse: 90);
      expect(card(), contains('沿通道向前'));
      await shot('g72-13b-measured-walking-direction');
      await tap(find.bySemanticsLabel('重聽下一步'));
      expect(card(), contains('沿通道向前'));
      await gpsFix(8, 0, measuredCourse: 90);
      await gpsFix(12, 0, measuredCourse: 90);
      await tap(find.bySemanticsLabel('暫停導航'));
      await wait(find.bySemanticsLabel('繼續導航'));
      await shot('g72-13c-paused');
      await tap(find.bySemanticsLabel('繼續導航'));
      await gpsFix(12, 0);
      await gpsFix(12, 0);
      expect(card(), isNot(contains('沿通道向前')));
      await gpsFix(14, 0, measuredCourse: 90);
      await gpsFix(16, 0, measuredCourse: 90);
      expect(card(), contains('沿通道向前'));
      await shot('g72-13d-resume-with-new-course');
      // Real iOS lifecycle order; no stale course survives the background.
      for (final lifecycle in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        t.binding.handleAppLifecycleStateChanged(lifecycle);
        await t.pump();
      }
      await wait(find.bySemanticsLabel('繼續導航'));
      await shot('g72-13e-background-return-paused');
      await tap(find.bySemanticsLabel('繼續導航'));
      await gpsFix(16, 0);
      await gpsFix(16, 0);
      expect(card(), isNot(contains('沿通道向前')));
      await gpsFix(18, 0, measuredCourse: 90);
      await gpsFix(20, 0, measuredCourse: 90);
      expect(card(), contains('沿通道向前'));
      for (var x = 24; x <= 76; x += 4) {
        await gpsFix(x.toDouble(), 0, measuredCourse: 90);
      }
      await gpsFix(78, 0, accuracy: 45);
      expect(card(), isNot(contains('沿通道向前')));
      await gpsFix(78, 2);
      await gpsFix(78, 2);
      await gpsFix(78, 6, measuredCourse: 0);
      await gpsFix(78, 10, measuredCourse: 0);
      await gpsFix(78, 14, measuredCourse: 0);
      await gpsFix(78, 18, measuredCourse: 0);
      await shot('g69-14-after-covered-corner');
      for (var y = 22; y <= 30; y += 4) {
        await gpsFix(78, y.toDouble(), measuredCourse: 0);
      }
      if (exerciseReplan) {
        for (var x = 80; x <= 100; x += 4) {
          await gpsFix(x.toDouble(), 30, measuredCourse: 90);
        }
        final beforePlans = plannedDestinations.length;
        final offRoute = <({double north, DateTime at})>[];
        bool recalculating() =>
            find.textContaining('正在重新計算路線').evaluate().isNotEmpty;
        bool stillWalking() =>
            plannedDestinations.length == beforePlans &&
            !recalculating() &&
            find
                .byKey(const ValueKey('outdoor-preview-start'))
                .evaluate()
                .isEmpty;
        for (final y in [34, 38, 58, 66, 74, 82, 90, 98, 106]) {
          if (!stillWalking()) break;
          final sent = await gpsFix(
            100,
            y.toDouble(),
            measuredCourse: 0,
            stillWalking: stillWalking,
          );
          if (!sent) break;
          if (y >= 66) {
            offRoute.add((north: y.toDouble(), at: lastOutdoorSample!));
          }
          // Drain actual platform cancellation and native-call preparation.
          // No more physical walking while the actual navigation state tells
          // the user to wait for the new route.
          for (var i = 0; i < 8 && stillWalking(); i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 60)),
            );
            await t.pump(const Duration(milliseconds: 20));
          }
          if (recalculating()) {
            expect(find.bySemanticsLabel('重聽下一步'), findsNothing);
            await shot('14a0-Cafe-recalculation-stop-and-wait');
          }
          if (!stillWalking()) break;
          expect(plannedDestinations.length, beforePlans);
          if (y >= 58) {
            expect(find.bySemanticsLabel('重聽下一步'), findsNothing);
            expect(card(), isNot(contains('沿目前路線前進')));
          }
        }
        await wait(find.byKey(const ValueKey('outdoor-preview-start')));
        expect(plannedDestinations.length, beforePlans + 1);
        final origin = plannedOrigins.last;
        expect(localNorth(origin), greaterThan(65));
        final originIndex = offRoute.indexWhere(
          (f) => origin.distanceTo(gps.point(100, f.north)) < .05,
        );
        debugPrintSynchronously(
          'G72 REPLAN SOURCE: sent=${offRoute.map((f) => f.north).toList()}, chosenIndex=$originIndex, chosenNorth=${localNorth(origin)}, userStoppedNorth=$latestY',
        );
        expect(originIndex, greaterThanOrEqualTo(2));
        expect(
          offRoute[originIndex].at.difference(offRoute.first.at),
          greaterThanOrEqualTo(const Duration(seconds: 10)),
        );
        expect(
          origin.distanceTo(gps.point(100, latestY)),
          lessThan(.05),
          reason: 'Role stopped walking as soon as the actual replan started.',
        );
        expect(plannedDestinations.last, preselected);
        expect(navCalls.where((c) => c == 'searchPlaces'), hasLength(1));
        expect(find.text(label), findsWidgets);
        expect(find.textContaining('路線已更新'), findsWidgets);
        expect(find.text('已錄店舖'), findsNothing);
        expect(find.bySemanticsLabel('重聽下一步'), findsNothing);
        await shot('14a-Cafe-bounded-replan-fresh-origin-reviewed');
        debugPrintSynchronously(
          'G72 REAL REPLAN: source samples=${offRoute.length}; spanMs=${offRoute.last.at.difference(offRoute.first.at).inMilliseconds}; newOriginNorth=${localNorth(origin)}; sameDestination=${plannedDestinations.last}',
        );
        // The user had expressly selected route 2. If its geometry changes,
        // review this new route once, NOT the already selected Cafe.
        await tap(
          find.descendant(
            of: find.byKey(const ValueKey('outdoor-preview-start')),
            matching: find.byType(FilledButton),
          ),
        );
        await wait(find.byKey(const ValueKey('navigation-help')));
        final detourNorth = latestY;
        await gpsFix(100, detourNorth);
        expect(find.bySemanticsLabel('重聽下一步'), findsNothing);
        await gpsFix(100, detourNorth);
        expect(find.bySemanticsLabel('重聽下一步'), findsNothing);
        await shot('14b-Cafe-replan-stationary-fixes-no-direction');
        await gpsFix(102, detourNorth, measuredCourse: 90);
        expect(find.bySemanticsLabel('重聽下一步'), findsNothing);
        await gpsFix(104, detourNorth, measuredCourse: 90);
        expect(find.bySemanticsLabel('重聽下一步'), findsOneWidget);
        expect(card(), anyOf(contains('沿新通道向前'), contains('右轉去已錄入口')));
        await tap(find.bySemanticsLabel('重聽下一步'));
        await shot('14c-Cafe-replan-new-course-authorized');
        for (var x = 108; x <= 140; x += 4) {
          await gpsFix(x.toDouble(), detourNorth, measuredCourse: 90);
        }
        for (var y = detourNorth - 4; y > 0; y -= 4) {
          if (!await gpsFix(
            140,
            y.toDouble(),
            measuredCourse: 180,
            stillWalking: () => locationSubscribed,
          )) {
            break;
          }
        }
        if (latestY != 0) {
          await gpsFix(
            140,
            0,
            measuredCourse: 180,
            stillWalking: () => locationSubscribed,
          );
        }
      } else {
        for (var x = 80; x <= 140; x += 4) {
          await gpsFix(x.toDouble(), 30, measuredCourse: 90);
        }
        for (var y = 28; y >= 0; y -= 4) {
          if (!await gpsFix(
            140,
            y.toDouble(),
            measuredCourse: 180,
            stillWalking: () => locationSubscribed,
          )) {
            break;
          }
        }
      }
      // The app relinquishes its outdoor GPS subscriber on an indoor
      // handoff. Do not keep sending outdoor locations into a closed stream,
      // or age the frozen gate proof while pretending to walk outside.
      await gpsFix(140, 0, stillWalking: () => locationSubscribed);
      await gpsFix(140, 0, stillWalking: () => locationSubscribed);
      await wait(find.byType(MallGuidancePage));
      expect(
        find.byKey(const ValueKey('continue-recorded-mall')),
        findsNothing,
      );
      final indoor = t.widget<MallGuidancePage>(find.byType(MallGuidancePage));
      expect(indoor.shopId, cafe.id);
      expect(indoor.startId, fork.start.id);
      expect(indoor.saved.map.id, savedMall.map.id);
      expect(plannedDestinations, everyElement(preselected));
      expect(navCalls.where((c) => c == 'searchPlaces'), hasLength(1));
      await shot('15-cafe-auto-continuation-no-shop-reselection');
      // Check initialization before advancing the widget clock through the
      // landmark journey. Real asset I/O is allowed to finish independently.
      final initWait = Stopwatch()..start();
      while ((sharedModel == null ||
              find.text('等候最新辨識畫面').evaluate().isEmpty) &&
          initWait.elapsed < const Duration(seconds: 10)) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await t.pump();
      }
      expect(find.text('等候最新辨識畫面'), findsOneWidget);
      expect(find.text('物件辨識運作中'), findsNothing);
      expect(find.text('辨識畫面已過期'), findsNothing);
      final owner = sharedModel!;
      expect(owner['session'], routeNative.current!['session']);
      expect(indoor.entranceProofCurrent, isNotNull);
      expect(
        indoor.entranceProofCurrent!.call(),
        isTrue,
        reason: 'Entrance controls use the live frozen outdoor proof',
      );
      // The start is the recorded ground-floor entrance, not the selected
      // Cafe on L7. Actual contradictory OCR revokes entrance admission.
      final entryFloorId = savedMall.map.nodes[fork.start.nodeId]!.floorId;
      final entryFloorLabel = savedMall.map.floors[entryFloorId]!.label;
      expect(entryFloorLabel, MallFork.floor.label);
      expect(entryFloorLabel, '地下');
      final beforeWrongFloorOcr = requestedOcr.length;
      await see(13, 0, text: ['L7']); // wrong floor, NOT the entry image
      expect(
        requestedOcr
            .skip(beforeWrongFloorOcr)
            .any((words) => listEquals(words, ['L7'])),
        isTrue,
        reason: 'Actual OCR returned the contradictory floor label',
      );
      expect(card(indoor: true), contains('樓層牌同錄製資料唔一致'));
      expect(mustStandStill(card(indoor: true)), isTrue);
      expect(lastIndoorSteps, 0);
      expect(find.bySemanticsLabel('重聽下一步'), findsNothing);
      // Retain both original stale input counterexamples. They must never
      // refresh the frozen outdoor receipt or count as landmark evidence.
      // Two real fresh visually correct samples without OCR are ALSO a
      // counterexample after the explicit wrong-floor result.
      final beforeNoTextOcr = requestedOcr.length;
      await rejectExpiredThenCompare(1, 0);
      final firstEntrance = frameProofs.last;
      expect(
        indoor.entranceProofCurrent!.call(),
        isTrue,
        reason: 'A stale capture does not renew or bypass outdoor admission',
      );
      expect(card(indoor: true), contains('樓層牌同錄製資料唔一致'));
      expect(mustStandStill(card(indoor: true)), isTrue);
      expect(lastIndoorSteps, 0);
      await see(1, 0);
      final secondNoTextEntrance = frameProofs.last;
      expect(comparedSequence, greaterThan(firstEntrance.sequence));
      expect(secondNoTextEntrance.sha, isNot(firstEntrance.sha));
      expect(
        requestedOcr
            .skip(beforeNoTextOcr)
            .where((words) => words.isEmpty)
            .length,
        greaterThanOrEqualTo(2),
        reason: 'Both actual fresh compare calls lacked the expected floor OCR',
      );
      expect(card(indoor: true), contains('樓層牌同錄製資料唔一致'));
      expect(mustStandStill(card(indoor: true)), isTrue);
      expect(lastIndoorSteps, 0);
      expect(find.bySemanticsLabel('重聽下一步'), findsNothing);
      debugPrintSynchronously(
        'G76-CAFE-WRONG-FLOOR-NO-TEXT-REJECTED seq=${firstEntrance.sequence},${secondNoTextEntrance.sequence} sha=${firstEntrance.sha},${secondNoTextEntrance.sha} steps=$lastIndoorSteps',
      );

      // In the next actual stationary captures the synthetic companion can
      // now read the recorded physical floor sign. Both the sign and the
      // correct entrance visual must be fresh, independently captured, and
      // processed by the actual native analyzer and global matcher. Do NOT
      // renew the frozen outdoor proof or feed movement while asked to stop.
      final beforeCorrectOcr = requestedOcr.length;
      expect(indoor.entranceProofCurrent!.call(), isTrue);
      await see(1, 0, text: [entryFloorLabel]);
      final firstCorrectEntrance = frameProofs.last;
      expect(
        firstCorrectEntrance.sequence,
        greaterThan(secondNoTextEntrance.sequence),
      );
      expect(firstCorrectEntrance.sha, isNot(secondNoTextEntrance.sha));
      expect(
        requestedOcr
            .skip(beforeCorrectOcr)
            .any((words) => listEquals(words, [entryFloorLabel])),
        isTrue,
        reason: 'Actual OCR returned the original entrance floor label',
      );
      expect(mustStandStill(card(indoor: true)), isTrue);
      expect(find.bySemanticsLabel('重聽下一步'), findsNothing);
      expect(lastIndoorSteps, 0);
      expect(
        indoor.entranceProofCurrent!.call(),
        isTrue,
        reason: 'The first proper floor witness has not consumed or extended entrance admission',
      );
      await see(1, 0, text: [entryFloorLabel]);
      final secondCorrectEntrance = frameProofs.last;
      expect(
        secondCorrectEntrance.sequence,
        greaterThan(firstCorrectEntrance.sequence),
      );
      expect({
        firstEntrance.sha,
        secondNoTextEntrance.sha,
        firstCorrectEntrance.sha,
        secondCorrectEntrance.sha,
      }, hasLength(4));
      expect(
        requestedOcr
            .skip(beforeCorrectOcr)
            .where((words) => listEquals(words, [entryFloorLabel]))
            .length,
        greaterThanOrEqualTo(2),
        reason: 'Two independent actual OCR receipts identify the recorded ground floor',
      );
      expect(lastIndoorSteps, 0);
      expect(card(indoor: true), contains('直行'));
      expect(card(indoor: true), contains('已確認商場入口'));
      debugPrintSynchronously(
        'G76-CAFE-GROUND-FLOOR-RECOVERED floor=$entryFloorLabel seq=${firstCorrectEntrance.sequence},${secondCorrectEntrance.sequence} sha=${firstCorrectEntrance.sha},${secondCorrectEntrance.sha} steps=$lastIndoorSteps',
      );
      // The actual onEntranceVerified callback consumes the frozen outdoor
      // proof. It must not be expected to stay true after legal admission.
      // Freeze the outdoor proof only until the entrance really matches twice.
      // Do not spend its lifetime on an unrelated object-recognition check.
      // No object events at all during the real three-second product timer.
      // Route-landmark captures use another channel and cannot renew it.
      await t.pump(const Duration(seconds: 3));
      await t.pump();
      expect(find.text('辨識畫面已過期'), findsOneWidget);
      expect(find.text('等候最新辨識畫面'), findsNothing);
      expect(find.text('物件辨識運作中'), findsNothing);
      // Native inference is a fixture, but the actual recorded-camera session,
      // object-owner token, evidence time, UI and subscriber all remain real.
      expect(find.text('辨識畫面已過期'), findsOneWidget);
      expect(sharedModel!['objectId'], owner['objectId']);
      Future<void> sharedIndoorFrame(
        int sequence, {
        int? evidenceAgeMs,
        int ageMs = 0,
      }) async {
        ServicesBinding.instance.channelBuffers.push(
          RouteNativeFixture.events.name,
          const StandardMethodCodec().encodeSuccessEnvelope({
            ...routeNative.current!,
            'status': 'objects',
            'objectId': owner['objectId'],
            'sequence': sequence,
            'rotationDegrees': 90,
            'observedAtMs': DateTime.now().millisecondsSinceEpoch - ageMs,
            'frameWidth': 1280,
            'frameHeight': 720,
            'inferenceMs': 0.0,
            if (dualModelTrialEnabled) ...{
              'modelMode': 'mixed10_fallback',
              'supportedClassIds': PilotFrameCapabilities.mixed10.toList(),
              'observedClassIds': PilotFrameCapabilities.mixed10.toList(),
              'modelEvidenceAgeMs': ?evidenceAgeMs,
            },
            'detections': [
              {'id': 7, 'score': .95, 'cx': .2, 'cy': .5, 'w': .1, 'h': .1},
            ],
          }),
          (_) {},
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 30));
      }

      if (dualModelTrialEnabled) {
        expect(owner['dualTrialPaths'], isNotNull);
        // Keep the failed historical payload: even a fresh timestamp and box
        // cannot stand in for missing pilot model-evidence timing.
        await sharedIndoorFrame(1);
        expect(find.text('物件辨識運作中'), findsNothing);
      }
      // Swift supplies the capture-to-capture offset independently of the
      // newest observation timestamp. A single mixed10 capture has zero offset.
      await sharedIndoorFrame(2, evidenceAgeMs: 0, ageMs: 3100);
      expect(find.text('辨識畫面已過期'), findsOneWidget);
      expect(find.text('物件辨識運作中'), findsNothing);
      await sharedIndoorFrame(3, evidenceAgeMs: 0);
      expect(find.text('物件辨識運作中'), findsOneWidget);
      expect(find.text('辨識畫面已過期'), findsNothing);
      expect(card(), contains('直行'));
      await shot('16-entrance-two-fresh-images');
      await see(2, 3, still: false);
      await see(3, 6, still: false);
      expect(card(), contains('轉'));
      await see(11, 9, still: false);
      // The person can wait at an approach. Do not count steps while doing so.
      for (var i = 0; i < 3; i++) {
        await see(11, 9);
        expect(
          card(),
          isNot(contains('升降機')),
          reason: 'Waiting at approach is not arrival at the lift',
        );
      }
      await shot('17a-obey-indoor-approach-wait');
      await see(12, 12, still: false);
      expect(card(), contains('升降機'));
      expect(card(), contains('L7'));
      await shot('17-up-lift-pauses-walking-guidance');
      await see(13, 12, text: ['L6']);
      await see(13, 12, text: ['L7', 'L6']);
      expect(card(), contains('方向提示已停'));
      await shot('18-upstairs-wrong-floor-rejected');
      await see(13, 12, text: ['L7']);
      expect(card(), contains('方向提示已停'));
      await see(13, 12, text: ['L7']);
      expect(card(), contains('右轉'));
      await shot('19-L7-two-fresh-OCR-and-images');
      await see(14, 15, still: false);
      await see(15, 18);
      expect(find.text('完成導航'), findsNothing);
      await see(15, 18);
      await wait(find.text('完成導航'));
      expect(find.textContaining('已到 Cafe'), findsWidgets);
      await shot('20-Cafe-arrival-upper-floor');
      expect(find.text('開始回程'), findsOneWidget);
      await tap(find.text('開始回程'));
      await wait(find.byType(MallReturnPage));
      await waitFor(t, find.text(park.name));
      await shot('g69-19-return-planning');
      await tap(find.text(park.name));
      expect(find.text('最終目的地：測試公園'), findsOneWidget);
      await tap(find.text('開始離開商場'));
      await waitFor(t, find.text('暫停室內導航'));
      final returnPage = t.widget<MallGuidancePage>(
        find.byType(MallGuidancePage),
      );
      expect(returnPage.startId, returnDeparture.id);
      expect(returnPage.exitId, outwardExit.id);
      await see(15, 0); // shop arrival view is NOT its recorded return view
      expect(card(), isNot(contains('喺呢度左轉')));
      // The return start requires two new images of the outward view.
      // A native stale status and a delivered but expired JPEG are neither.
      await rejectExpiredThenCompare(30, 0);
      expect(card(), isNot(contains('喺呢度左轉')));
      final firstReturn = frameProofs.last;
      await see(30, 0);
      expect(comparedSequence, greaterThan(firstReturn.sequence));
      expect(frameProofs.last.sha, isNot(firstReturn.sha));
      await shot('21-Cafe-return-direction-distinct-view');
      await see(31, 3, still: false);
      for (var i = 0; i < 3; i++) {
        await see(31, 3);
        expect(card(), isNot(contains('升降機')));
      }
      await shot('21a-obey-return-approach-wait');
      await see(32, 6, still: false);
      expect(card(), contains('升降機'));
      expect(card(), contains('地下'));
      await shot('22-down-lift-pauses-walking-guidance');
      await see(33, 6, text: ['L7']);
      await see(33, 6, text: ['地下', 'L7']);
      expect(card(), contains('方向提示已停'));
      // A misidentified inward entrance view is NOT a verified lower
      // lift landing. While asked to stop, keep the same step count.
      await see(1, 6, text: ['地下']);
      expect(card(), contains('方向提示已停'));
      expect(find.byKey(const ValueKey('outdoor-preview-start')), findsNothing);
      await shot('23-ground-floor-conflicting-sign-rejected');
      await see(33, 6, text: ['地下']);
      expect(card(), contains('方向提示已停'));
      await see(33, 6, text: ['地下']);
      expect(card(), contains('直行'));
      await shot('24-ground-floor-two-fresh-OCR-and-images');
      await see(34, 9, still: false);
      await see(35, 12);
      expect(find.byKey(const ValueKey('outdoor-preview-start')), findsNothing);
      await see(35, 12);
      // The separate G75 exit-orientation UI counterexample covers a
      // wrong inward-facing image at the actual threshold. That person
      // stays stopped and is not allowed to fake further walking evidence.
      await waitFor(t, find.byKey(const ValueKey('outdoor-preview-start')));
      expect(
        t
            .widget<NavigationPage>(find.byType(NavigationPage))
            .initialDestination
            ?.id,
        park.id,
      );
      await shot('g69-20-verified-exit-outdoor-preview');
      await tap(
        find.descendant(
          of: find.byKey(const ValueKey('outdoor-preview-start')),
          matching: find.byType(FilledButton),
        ),
      );
      await gpsFix(140, 0);
      await gpsFix(140, 0);
      expect(card(), isNot(contains('沿回程通道向前')));
      await shot('g72-21-return-stationary-position-only');
      await gpsFix(140, 2, measuredCourse: 0);
      await gpsFix(140, 4, measuredCourse: 0);
      expect(card(), contains('沿回程通道向前'));
      await shot('g69-21-outdoor-return-directions');
      for (var y = 8; y <= 28; y += 4) {
        await gpsFix(140, y.toDouble(), measuredCourse: 0);
      }
      await gpsFix(140, 30, measuredCourse: 0);
      for (var x = 136; x >= 80; x -= 4) {
        await gpsFix(x.toDouble(), 30, measuredCourse: 270);
      }
      await gpsFix(78, 30, measuredCourse: 270);
      for (var y = 28; y >= 0; y -= 4) {
        await gpsFix(78, y.toDouble(), measuredCourse: 180);
      }
      for (var x = 76; x >= 0; x -= 4) {
        await gpsFix(x.toDouble(), 0, measuredCourse: 270);
      }
      await gpsFix(0, 0);
      await gpsFix(0, 0);
      await waitFor(t, find.byTooltip('完成戶外導航'));
      expect(card(), contains('實際入口尚未核對'));
      await tap(find.byTooltip('完成戶外導航'));
      await wait(find.text('完成戶外導航？'));
      // The user explicitly finishes the map journey. The ordinary map pin
      // itself never certifies a physical entrance. Newly arriving stationary
      // samples must still satisfy the independent position/route gates.
      await gpsFix(0, 0);
      await gpsFix(0, 0);
      await wait(find.text('完成導航'));
      expect(find.textContaining('完成只代表結束今次導航'), findsOneWidget);
      await shot('g72-22a-ordinary-completion-not-entrance-confirmation');
      await tap(find.text('完成導航'));
      await waitFor(t, find.text('即時物件辨識'));
      await t.pumpAndSettle();
      expect(find.byType(NavigationPage), findsNothing);
      await shot('g72-22-ordinary-map-destination-completed');

      expect(cloudCalls, isEmpty);
      expect(staleAttempts, 2);
      expect(expiredJpegAttempts, 2);
      expect(rejectedImageShas.length, 2);
      expect(verifiedCompareShas.intersection(rejectedImageShas), isEmpty);
      expect(frameProofs.map((p) => p.sequence).toSet().length, compared);
      expect(obeyedStationaryFrames, greaterThanOrEqualTo(8));
      expect(movedFrames, greaterThanOrEqualTo(8));
      debugPrintSynchronously(
        'G75-ROLE stopFrames=$obeyedStationaryFrames movingFrames=$movedFrames rejectedJpegs=${rejectedImageShas.length} acceptedCompareReceipts=$compared',
      );
      expect(
        requestedOcr,
        containsAll([
          ['L6'],
          ['L7', 'L6'],
          ['L7'],
          ['地下', 'L7'],
          ['地下'],
        ]),
      );
      expect(
        plannedDestinations.where((id) => id.startsWith('mall/')),
        everyElement(preselected),
      );
      expect(plannedDestinations.last, park.id);
      expect(navCalls.where((c) => c == 'searchPlaces'), hasLength(1));
      debugPrintSynchronously(
        'G72 SELECTED-CAFE sameId=$preselected; lift directions=2; OCR batches=${requestedOcr.length}',
      );

      debugPrintSynchronously(
        'JOURNEY COUNT: AX=$semanticActivations; fallback=0; cloud=${cloudCalls.length}',
      );
      await close(t);
      semantics.dispose();
      disposedSemantics = true;
    },
  );
}
