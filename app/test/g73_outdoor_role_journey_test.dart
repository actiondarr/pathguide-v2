import 'dart:io';

import 'package:flutter/material.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/outdoor_routes/outdoor_covered_record_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_covered_passage.dart';
import 'package:pathguide/outdoor_routes/outdoor_recording_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/vision/platform_contract.dart';
import 'package:pathguide/vision/platform_vision.dart'
    show defaultModelManifestKey;
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g61_outdoor_manual_gap_test.dart' show disk;
import 'g62_h2_covered_recording_test.dart' as covered_helpers;
import 'mall_page_test.dart' show photoReply, analyzeReply;
import 'outdoor_route_fixtures.dart' show metres;
import 'outdoor_route_page_test.dart' show TestLocation, captureRecordingMap;
import 'route_camera_fixture.dart';
import 'support/g15_capture.dart';

class _RoleObserver extends NavigatorObserver {
  int pages = 0, dialogs = 0, exitedPages = 0;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previous) {
    if (previous != null && route is PageRoute<dynamic>) pages++;
    if (route is PopupRoute<dynamic>) dialogs++;
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previous) {
    if (route is PageRoute<dynamic>) exitedPages++;
  }
}

void main() {
  testWidgets(
    'G73 role 3 single recording: start, GPS recovery, covered evidence, pause, review and encrypted reopen',
    (t) async {
      captureRecordingMap();
      final semantics = t.ensureSemantics();
      try {
        int taps = 0, textEntries = 0;
        final observer = _RoleObserver();
        Future<void> press(WidgetTester tester, Finder target) async {
          await covered_helpers.press(tester, target);
          taps++;
        }

        Future<void> input(Finder target, String value) async {
          await t.enterText(target, value);
          textEntries++;
        }

        void checkpoint(String stage) {
          debugPrint('G73 role3: $stage');
          final error = t.takeException();
          expect(error, isNull, reason: 'H4 actual UI checkpoint $stage');
        }

        final settings = AppSettings.memory(language: AppLanguage.chinese);
        addTearDown(settings.dispose);
        final root = (await t.runAsync(
          () => Directory.systemTemp.createTemp('g73-role3-'),
        ))!;
        addTearDown(() => root.delete(recursive: true));
        final vault = TestVault()..key = List.generate(32, (i) => i + 1);
        Future<OutdoorRouteStore> open() async => OutdoorRouteStore(
          await EncryptedRouteStore.open(
            root: root,
            vault: vault,
            outdoor: true,
          ),
        );
        final store = await disk(t, open);
        final location = TestLocation();
        addTearDown(location.events.close);
        final grid = File(
          'test/fixtures/route_camera/synthetic-detail-grid.jpg',
        ).readAsBytesSync();
        var sequence = 0;
        var recordedHeading = 90.0;
        final native = RouteNativeFixture()
          ..changeCapture = (result) =>
              photoReply(result, grid, ++sequence, steps: 12);
        native.attach();
        addTearDown(native.detach);
        // Real route-feed PlatformVision still runs. Bind the actual manifest
        // asset deterministically in each fake-async test and explicitly
        // return unavailable model storage at the native boundary. These
        // location/lease fixtures do not claim model inference; native model
        // and shared object-feed regressions are separate.
        rootBundle.evict(defaultModelManifestKey);
        final manifest = ByteData.sublistView(
          File(defaultModelManifestKey).readAsBytesSync(),
        );
        native.messenger.setMockMessageHandler('flutter/assets', (message) {
          final key = const StringCodec().decodeMessage(message);
          return key == defaultModelManifestKey
              ? SynchronousFuture<ByteData?>(manifest)
              : native.messenger.delegate.send('flutter/assets', message);
        });
        const visionChannel = MethodChannel(kVisionChannel);
        native.messenger.setMockMethodCallHandler(visionChannel, (call) async {
          expect(call.method, VisionMethods.modelDir);
          return null;
        });
        addTearDown(() {
          rootBundle.evict(defaultModelManifestKey);
          native.messenger.setMockMessageHandler('flutter/assets', null);
          native.messenger.setMockMethodCallHandler(visionChannel, null);
        });

        const landmark = MethodChannel('hk.pathguide/route_landmark');
        const legacyCloud = MethodChannel(
          'plugins.flutter.io/firebase_functions',
        );
        const callable = BasicMessageChannel<Object?>(
          'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call',
          StandardMessageCodec(),
        );
        final cloudCalls = <Object?>[];
        native.messenger.setMockMethodCallHandler(legacyCloud, (call) async {
          cloudCalls.add(call.method);
          throw PlatformException(code: 'offline_test_block');
        });
        native.messenger.setMockDecodedMessageHandler<Object?>(callable, (
          call,
        ) async {
          cloudCalls.add(call);
          return ['offline_test_block', 'No cloud requests authorized', null];
        });
        addTearDown(() {
          native.messenger.setMockMethodCallHandler(legacyCloud, null);
          native.messenger.setMockDecodedMessageHandler<Object?>(
            callable,
            null,
          );
        });
        native.messenger.setMockMethodCallHandler(landmark, (call) async {
          if (call.method == 'cancel') return null;
          expect(call.method, 'analyze');
          return analyzeReply(
            Map<String, Object?>.from(call.arguments as Map),
            Uint8List.fromList([sequence, 1, 2]),
          );
        });
        addTearDown(
          () => native.messenger.setMockMethodCallHandler(landmark, null),
        );
        // No Firebase call in this local companion operation.
        // Match the injected camera clock, independent of host rendering speed.
        final start = DateTime.utc(2026, 11, 27, 12);
        var wall = start.subtract(const Duration(seconds: 22));
        var clock = Duration.zero;
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(430, 932);
        addTearDown(t.view.reset);
        String l(String zh, String en) => zh;
        await t.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            navigatorObservers: [observer],
            theme: theme,
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx)
                  .copyWith(textScaler: const TextScaler.linear(1)),
              child: child!,
            ),
            home: Builder(
              builder: (ctx) => Scaffold(
                body: FilledButton(
                  onPressed: () => Navigator.push(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) => OutdoorRecordingPage(
                        settings: settings,
                        location: location,
                        speaker: NullSpeaker(),
                        clock: () => clock,
                        wallClock: () => wall,
                        openStore: () async => store,
                        coveredPreviewBuilder: (_) => Image.memory(grid),
                        coveredHeading: () async =>
                            (degrees: recordedHeading, sampledAt: wall),
                      ),
                    ),
                  ),
                  child: const Text('Open recording'),
                ),
              ),
            ),
          ),
        );
        await press(t, find.text('Open recording'));
        Future<void> go(
          int x, {
          double speed = 1.4,
          double accuracy = 3,
          DateTime? sample,
        }) async {
          final next = sample ?? wall.add(const Duration(seconds: 3));
          clock += next.difference(wall);
          wall = next;
          location.events.add(
            LocationFix(
              coordinate: metres(x, 0),
              accuracy: accuracy,
              sampledAt: wall,
              receivedAt: clock,
              speed: speed,
              speedAccuracy: 0.2,
              course: 90,
              ageSeconds: 0,
            ),
          );
          await t.pump(const Duration(milliseconds: 350));
        }

        await go(0);
        expect(find.textContaining('GPS 定位已確認，錄製中。'), findsWidgets);
        checkpoint('01-02 outdoor recorder and confirmed starting GPS');
        // Name the actual recorded first point through the ordinary landmark
        // note dialog. No synthetic text is inserted into the route store.
        await press(t, find.bySemanticsLabel('其他路標'));
        await press(t, find.text('文字'));
        final startNote = find.byType(TextField);
        await input(startNote, 'Role3 starting gate, face east');
        await press(t, find.text('加文字路標'));
        expect(find.textContaining('已加路標'), findsOneWidget);
        await go(6);
        await press(t, find.bySemanticsLabel('行人過路燈'));
        expect(find.textContaining('已加路標，行人過路燈'), findsOneWidget);
        checkpoint('03 recorded start note and pedestrian signal');
        await captureG15(t, 'g73-role3-start-and-marker');
        // Short failed sample, then a bounded independently observed position.
        // The failed sample must not become a fabricated trusted point.
        await go(9, accuracy: 25, sample: wall.add(const Duration(seconds: 1)));
        expect(find.textContaining('已保留之前錄低嘅路段'), findsOneWidget);
        checkpoint('04 weak GPS retained earlier data');
        await captureG15(t, 'g73-role3-weak-gps');
        await go(12, sample: wall.add(const Duration(seconds: 2)));
        expect(find.textContaining('GPS 定位已確認，錄製中。'), findsWidgets);
        checkpoint('05 bounded recovery of independent GPS');
        for (final x in [18, 24]) {
          await go(x);
        }
        await go(
          24,
          speed: 0,
          sample: start.subtract(const Duration(seconds: 3)),
        );
        await go(
          24,
          speed: 0,
          sample: start.subtract(const Duration(seconds: 1)),
        );
        await press(
          t,
          find.bySemanticsLabel(l('錄製有蓋路段', 'Record covered passage')),
        );
        await covered_helpers.waitFor(
          t,
          find.text(l('有蓋路段錄製', 'Covered passage recording')),
        );
        await t.pumpAndSettle();
        checkpoint('06 covered camera active');
        expect(find.text(l('第 1 步：入口', 'Step 1: entrance')), findsOneWidget);
        await captureG15(t, 'g73-role3-active-camera');

        // While cover camera owns capture, even precise GPS inside must never
        // become part of the GPS track. Weak observations similarly remain gaps.
        final scrollable = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first;
        Future<void> locate(Finder f) async {
          final pos = t.state<ScrollableState>(scrollable).position;
          for (var i = 0; i < 80 && f.evaluate().isEmpty; i++) {
            pos.jumpTo((pos.pixels + 120).clamp(0, pos.maxScrollExtent));
            await t.pump(const Duration(milliseconds: 30));
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 2)),
            );
          }
          expect(f, findsOneWidget);
          await t.ensureVisible(f);
          await t.pump(const Duration(milliseconds: 350));
        }

        Future<void> anchor(
          String name,
          String floor, {
          bool exit = false,
          bool left = false,
        }) async {
          // Return to the top of the actual scrollable recording list before
          // the next set of labels, then scroll each lazily built control.
          final state = t.state<ScrollableState>(scrollable);
          state.position.jumpTo(0);
          await t.pump();
          final labels = [
            sequence == 0
                ? l('入口固定地標', 'Entrance landmark')
                : l('固定地標／出口', 'Fixed landmark / exit'),
            l('實際層級（橋上／地面等）', 'Actual level (bridge / ground etc.)'),
            l('鏡頭面向', 'Camera facing'),
          ];
          for (final (i, value) in [
            (0, name),
            (1, floor),
            (2, exit ? 'Facing north' : 'Facing east'),
          ]) {
            final field = find.byWidgetPredicate(
              (w) => w is TextField && w.decoration?.labelText == labels[i],
            );
            await locate(field);
            if (i == 1 && sequence == 0) {
              final picker = find.byTooltip(
                l(
                  '揀現場位置類型，或自訂',
                  'Choose the level you are on, or type another',
                ),
              );
              await press(t, picker);
              await press(t, find.text(l('天橋上', 'On a footbridge')));
              expect(
                t.widget<TextField>(field).controller!.text,
                l('天橋上', 'On a footbridge'),
              );
              // A preset fills only this field. It never confirms the place,
              // captures an image, or creates an anchor without the companion.
              expect(sequence, 0);
              await press(t, picker);
              await press(t, find.text(l('其他，自行輸入', 'Other, type a level')));
              expect(t.widget<TextField>(field).controller!.text, isEmpty);
            }
            await input(field, value);
            await t.pump();
          }
          if (left) {
            final chooser = find.byType(
              DropdownButtonFormField<OutdoorCoveredAction>,
            );
            await locate(chooser);
            await press(t, chooser);
            await t.pumpAndSettle();
            final option = find.text(l('左轉', 'Left')).last;
            await press(t, option);
            await t.pumpAndSettle();
          }
          await locate(find.byType(Checkbox));
          await press(t, find.byType(Checkbox));
          if (sequence == 0) {
            await captureG15(t, 'g73-role3-confirmed-entry');
          }
          final action = find.text(
            exit
                ? l('拍攝並確認出口', 'Capture and confirm exit')
                : sequence == 0
                ? l('拍攝並確認入口', 'Capture and confirm entrance')
                : l('拍攝並確認地標／轉向', 'Capture and confirm landmark'),
          );
          await locate(action);
          await press(t, action);
          // New anchor shifts list position; observe from top before waiting
          // on its real readback row.
          for (var i = 0; i < 400; i++) {
            await t.pump(const Duration(milliseconds: 16));
            final fixed = find.byWidgetPredicate(
              (w) =>
                  w is FilledButton &&
                  w.onPressed != null &&
                  (w.child is Text) &&
                  ((w.child as Text).data ==
                          l('保留已有資料並返回', 'Keep captured evidence and return') ||
                      (w.child as Text).data ==
                          l('保留出口，核對 GPS', 'Keep exit and check GPS')),
            );
            if (fixed.evaluate().isNotEmpty) break;
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 3)),
            );
          }
          state.position.jumpTo(0);
          await t.pump();
          await locate(find.widgetWithText(ListTile, name));
          checkpoint("recorded visual anchor $name");
        }

        wall = start;
        clock += const Duration(seconds: 1);
        await anchor('Gate east', 'Ground');
        checkpoint('07 captured entrance anchor');
        t.state<ScrollableState>(scrollable).position.jumpTo(0);
        await t.pump();
        expect(
          find.text(l('第 2 步：沿路地標', 'Step 2: landmarks along the way')),
          findsOneWidget,
        );
        await captureG15(t, 'g73-role3-entry');
        await go(
          39,
          accuracy: 25,
          sample: start.add(const Duration(seconds: 3)),
        );
        await anchor('Bridge pillar', 'Bridge level', left: true);
        checkpoint('08 captured middle landmark and actual left turn');
        await go(
          45,
          accuracy: 3,
          sample: start.add(const Duration(seconds: 6)),
        );
        recordedHeading = 0.0;
        await anchor('West exit', 'Ground', exit: true);
        checkpoint('09 captured actual exit anchor');
        t.state<ScrollableState>(scrollable).position.jumpTo(0);
        await t.pump();
        expect(find.text(l('第 3 步：出口', 'Step 3: exit')), findsOneWidget);
        await captureG15(t, 'g73-role3-exit-review');
        await press(t, find.text(l('保留出口，核對 GPS', 'Keep exit and check GPS')));
        await t.pumpAndSettle();
        expect(find.byType(OutdoorCoveredRecordPage), findsNothing);
        checkpoint("return to exit GPS wait");
        await captureG15(t, 'g73-role3-exit-gps-wait');
        final firstExit = wall.add(const Duration(milliseconds: 50));
        await go(60, speed: 0, sample: firstExit);
        await go(
          60,
          speed: 0,
          sample: firstExit.add(const Duration(seconds: 1)),
        );
        for (final x in [66, 72, 78, 84]) {
          await go(x);
        }
        expect(find.textContaining('GPS 定位已確認，錄製中。'), findsWidgets);
        checkpoint('10 returned to independent outdoor GPS');
        await press(t, find.bySemanticsLabel('暫停'));
        expect(find.bySemanticsLabel('原地繼續'), findsOneWidget);
        checkpoint('11 recording paused without inventing movement');
        await captureG15(t, 'g73-role3-paused');
        wall = wall.add(const Duration(seconds: 6));
        clock += const Duration(seconds: 6);
        await press(t, find.bySemanticsLabel('原地繼續'));
        await go(84, speed: 0, sample: wall.add(const Duration(seconds: 1)));
        expect(find.textContaining('未恢復錄製'), findsWidgets);
        await go(84, speed: 0, sample: wall.add(const Duration(seconds: 1)));
        expect(find.textContaining('GPS 定位已確認，錄製中。'), findsWidgets);
        checkpoint('12 two fresh stationary resume fixes');
        await captureG15(t, 'g73-role3-resumed');
        for (final x in [90, 96, 102]) {
          await go(x);
        }
        await press(t, find.bySemanticsLabel('完成錄製，檢查路線'));
        final recorded = t
            .widget<OutdoorRouteOverview>(find.byType(OutdoorRouteOverview))
            .track;
        expect(
          recorded.segments,
          hasLength(2),
          reason: 'short weak GPS and pause cannot create fake segments',
        );
        expect(
          recorded.hasGap,
          isTrue,
          reason: 'covered passage is not an invented GPS path',
        );
        expect(recorded.marks.map((m) => m.kind), [
          OutdoorMarkKind.text,
          OutdoorMarkKind.pedestrianSignal,
        ]);
        expect(
          recorded.startNotes.single.text,
          'Role3 starting gate, face east',
        );
        expect(recorded.coveredPassages.single.entryWitnesses, hasLength(2));
        expect(recorded.coveredPassages.single.exitWitnesses, hasLength(2));
        checkpoint('13 finished same outdoor recording');
        await captureG15(t, 'g73-role3-finished');
        final name = find.byType(TextField).last;
        await t.ensureVisible(name);
        await input(name, 'Role3 outdoor covered route');
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        // Choose a return review without approving a return.
        await press(t, find.byKey(const ValueKey('g73-review-return')));
        expect((await disk(t, store.list)).routes, isEmpty);
        await press(t, find.byKey(const ValueKey('g73-record-save')));
        final preview = find.byType(OutdoorRoutePreviewPage);
        await covered_helpers.waitFor(t, preview);
        await t.pumpAndSettle();
        final page = t.widget<OutdoorRoutePreviewPage>(preview);
        expect(page.reverseVerifiedSegments, isEmpty);
        expect(page.track.toMap(), recorded.toMap());
        final verify = find.widgetWithText(FilledButton, '儲存回程核對');
        await t.ensureVisible(verify);
        await t.pumpAndSettle();
        expect(t.widget<FilledButton>(verify).onPressed, isNull);
        await captureG15(t, 'g73-role3-return-unverified');
        // Check the existing gap review, not a modelled replacement path.
        final repair = find.text('補錄指定缺口（自選）');
        final previewScroll = find
            .descendant(of: preview, matching: find.byType(Scrollable))
            .first;
        Future<void> locateReview(Finder target) async {
          final pos = t.state<ScrollableState>(previewScroll).position;
          for (var i = 0; i < 80 && target.evaluate().isEmpty; i++) {
            pos.jumpTo((pos.pixels + 200).clamp(0, pos.maxScrollExtent));
            await t.pump(const Duration(milliseconds: 30));
          }
          expect(
            target,
            findsOneWidget,
            reason: 'scroll to actual review action',
          );
          await t.ensureVisible(target);
          await t.pumpAndSettle();
        }

        await locateReview(repair);
        await press(t, repair);
        final target = find.text('補錄缺口 1（保存新版本）');
        await locateReview(target);
        await covered_helpers.waitFor(t, target);
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        await captureG15(t, 'g73-role3-gap-review');
        checkpoint('14 verified saved-version gap and unapproved return UI');
        // Return to the original companion entry. The recording has already
        // saved successfully; close both pages before independent disk reopen.
        await t.pageBack();
        taps++;
        await t.pumpAndSettle();
        expect(preview, findsNothing);
        expect(find.byType(OutdoorRecordingPage), findsNothing);
        final result = await disk(t, () async {
          final fresh = await open(), listing = await fresh.list();
          final entry = listing.routes.single;
          final snapshot = await fresh.read(entry);
          final media = await fresh.readMedia(snapshot);
          return (fresh, entry, snapshot, media);
        });
        final snapshot = result.$3;
        final track = snapshot.document.outdoor!;
        expect(snapshot.document.toMap()['schemaVersion'], 11);
        expect(track.segments.length, 2);
        expect(track.toMap(), recorded.toMap());
        expect(snapshot.canReplayReverse, isFalse);
        expect(result.$2.versions, [1]);
        checkpoint(
          '15 reopened exact recorded route version from encrypted disk',
        );
        expect(track.coveredPassages.length, 1);
        final passage = track.coveredPassages.single;
        expect(passage.anchors.map((a) => a.level), [
          'Ground',
          'Bridge level',
          'Ground',
        ]);
        expect(passage.anchors[1].action, OutdoorCoveredAction.left);
        expect(passage.anchors.last.headingDegrees, 0.0);
        expect(passage.entryWitnesses.length, 2);
        expect(passage.exitWitnesses.length, 2);
        expect(passage.usableFor(track), isTrue);
        expect(
          track.segments
              .expand((s) => s)
              .any((p) => p.coordinate.distanceTo(metres(45, 0)) < 1),
          isFalse,
        );
        expect(track.gapRepairs, isEmpty);
        expect(track.manualGapConnections, isEmpty);
        expect(snapshot.document.views.length, 3);
        expect(result.$4.length, 6);
        expect(native.calls.where((c) => c == 'start').length, 1);
        expect(native.calls.where((c) => c == 'captureKeyframe').length, 3);
        // Validate every owned byte against its authenticated media address,
        // including the three photographs and three FeaturePrint fixtures.
        for (final cell in result.$4.entries) {
          expect(sha256.convert(cell.value).toString(), cell.key);
        }
        expect(track.marks.map((m) => m.kind), [
          OutdoorMarkKind.text,
          OutdoorMarkKind.pedestrianSignal,
        ]);
        expect(track.startNotes.single.text, 'Role3 starting gate, face east');
        expect(
          track.distance,
          lessThan(100),
          reason: 'covered section and bad fix are not GPS path',
        );
        expect(
          track.segments.expand((s) => s).any((p) => p.accuracy == 25),
          isFalse,
        );
        expect(result.$1, isNot(same(store)));
        expect(cloudCalls, isEmpty);
        debugPrint(
          'G73 role3 measured UI: $taps button/back actions; $textEntries text entries; ${observer.pages} page opens; ${observer.exitedPages} page closes; ${observer.dialogs} dialogs. Programmatic test scrolling and synthetic GPS/camera events excluded.',
        );
        checkpoint(
          '16 verified all six media SHA256 plus original marks, segments, witnesses, no reverse approval',
        );
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        semantics.dispose();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}
