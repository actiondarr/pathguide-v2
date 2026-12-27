import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/outdoor_routes/outdoor_covered_record_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_covered_passage.dart';
import 'package:pathguide/outdoor_routes/outdoor_recording_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/vision/vision_source.dart';
import 'package:pathguide/vision/platform_contract.dart';
import 'package:pathguide/vision/platform_vision.dart'
    show defaultModelManifestKey;
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g61_outdoor_manual_gap_test.dart' show disk;
import 'g61_outdoor_manual_gap_recording_test.dart' show saveTap;
import 'mall_page_test.dart' show photoReply, analyzeReply;
import 'outdoor_route_fixtures.dart' show metres, elapsed;
import 'outdoor_route_page_test.dart'
    show TestLocation, captureRecordingMap, RecordingSpeaker;
import 'recognition_session_test.dart' show Camera;
import 'route_camera_fixture.dart';
import 'support/g15_capture.dart';

Future<void> waitFor(WidgetTester t, Finder target) async {
  for (var i = 0; i < 600; i++) {
    await t.pump(const Duration(milliseconds: 16));
    if (target.evaluate().isNotEmpty) return;
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 3)),
    );
  }
  expect(target, findsOneWidget);
}

Future<void> press(WidgetTester t, Finder target) async {
  await waitFor(t, target);
  await t.ensureVisible(target);
  await t.pump(const Duration(milliseconds: 350));
  expect(target.hitTestable(), findsOneWidget);
  await t.tap(target);
  await t.pump(const Duration(milliseconds: 350));
}

DateTime utcNow() => DateTime.fromMillisecondsSinceEpoch(
  DateTime.now().millisecondsSinceEpoch,
  isUtc: true,
);

Future<void> _withRecordingSemantics(
  WidgetTester tester,
  Future<void> Function() run,
) async {
  final semantics = tester.ensureSemantics();
  try {
    await run();
  } finally {
    try {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    } finally {
      semantics.dispose();
    }
  }
}

void main() {
  for (final compact in [false, true]) {
    testWidgets(
      'actual covered recording, owned encrypted reopen and historical same-ID version ${compact ? "compact" : "normal"}',
      (t) => _withRecordingSemantics(t, () async {
        captureRecordingMap();
        void checkpoint(String stage) {
          final error = t.takeException();
          expect(error, isNull, reason: 'H4 actual UI checkpoint $stage');
        }

        final settings = AppSettings.memory(
          language: compact ? AppLanguage.english : AppLanguage.chinese,
        );
        addTearDown(settings.dispose);
        final root = (await t.runAsync(
          () => Directory.systemTemp.createTemp('g62-h2-'),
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
        // One synthetic capture/GPS time line. Host speed and screenshot
        // rendering must never age the recorded evidence in this scenario.
        final start = DateTime.utc(2026, 11, 27, 12);
        var wall = start.subtract(const Duration(seconds: 22));
        var clock = Duration.zero;
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = compact
            ? const Size(320, 568)
            : const Size(430, 932);
        addTearDown(t.view.reset);
        String l(String zh, String en) => compact ? en : zh;
        await t.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx)
                  .copyWith(textScaler: TextScaler.linear(compact ? 2 : 1)),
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

        for (final x in [0, 6, 12, 18, 24]) {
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
        await waitFor(t, find.text(l('有蓋路段錄製', 'Covered passage recording')));
        await t.pumpAndSettle();
        checkpoint('covered camera active');
        expect(find.text(l('第 1 步：入口', 'Step 1: entrance')), findsOneWidget);
        await captureG15(
          t,
          'g62-h2-${compact ? 'compact' : 'normal'}-active-camera',
        );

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
            await t.enterText(field, value);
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
            await captureG15(
              t,
              'g62-h2-${compact ? 'compact' : 'normal'}-confirmed-entry',
            );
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

        wall = start; // one second after the last stationary witness
        if (const bool.fromEnvironment('G71_TEST_STALL_RENDERER')) {
          await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 13)));
        }
        await anchor('Gate east', 'Ground');
        t.state<ScrollableState>(scrollable).position.jumpTo(0);
        await t.pump();
        expect(
          find.text(l('第 2 步：沿路地標', 'Step 2: landmarks along the way')),
          findsOneWidget,
        );
        await captureG15(t, 'g62-h2-${compact ? 'compact' : 'normal'}-entry');
        await go(39, accuracy: 25, sample: start.add(const Duration(seconds: 3)));
        await anchor('Bridge pillar', 'Bridge level', left: true);
        await go(45, accuracy: 3, sample: start.add(const Duration(seconds: 6)));
        recordedHeading = 0.0;
        await anchor('West exit', 'Ground', exit: true);
        t.state<ScrollableState>(scrollable).position.jumpTo(0);
        await t.pump();
        expect(find.text(l('第 3 步：出口', 'Step 3: exit')), findsOneWidget);
        await captureG15(
          t,
          'g62-h2-${compact ? 'compact' : 'normal'}-exit-review',
        );
        await press(t, find.text(l('保留出口，核對 GPS', 'Keep exit and check GPS')));
        await t.pumpAndSettle();
        expect(find.byType(OutdoorCoveredRecordPage), findsNothing);
        checkpoint("return to exit GPS wait");
        await captureG15(
          t,
          'g62-h2-${compact ? 'compact' : 'normal'}-exit-gps-wait',
        );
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
        await press(
          t,
          find.bySemanticsLabel(
            l('完成錄製，檢查路線', 'Finish recording and review route'),
          ),
        );
        final name = find.byType(TextField).last;
        await t.ensureVisible(name);
        await t.enterText(name, 'Bridge fixture');
        await t.pump();
        checkpoint('recording overview before save');
        await captureG15(t, 'g62-h2-${compact ? 'compact' : 'normal'}-preview');
        await saveTap(
          t,
          find.widgetWithText(FilledButton, l('儲存路線', 'Save route')),
          find.byType(OutdoorRecordingPage),
        );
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
        final edited = track.withManualGapConnection(
          0,
          connected: true,
          confirmedAt: wall.add(const Duration(seconds: 1)),
        );
        final next = await disk(
          t,
          () => result.$1.saveRevision(result.$2, snapshot, edited),
        );
        expect(next.document.id, snapshot.document.id);
        expect(next.version, 2);
        expect(
          next.document.views.map((v) => v.toMap()).toList(),
          snapshot.document.views.map((v) => v.toMap()).toList(),
        );
        final original = await disk(
          t,
          () => result.$1.store.read(snapshot.document.id, version: 1),
        );
        expect(original.manifestSha, snapshot.manifestSha);
        expect(original.document.outdoor!.manualGapConnections, isEmpty);
        expect(
          next.document.outdoor!.coveredPassages.single.usableFor(
            next.document.outdoor!,
          ),
          isTrue,
        );
        expect(await disk(t, () => result.$1.readMedia(next)), result.$4);
        // Continue through the actual replay page on this very same reopened
        // recorded route version, not an independently fabricated document.
        final replayLocation = TestLocation(),
            replaySpeech = RecordingSpeaker();
        addTearDown(replayLocation.events.close);
        final direct = Camera()
          ..ready.complete(
            const VisionSourceStatus(ok: true, message: 'ready'),
          );
        checkpoint('reopened encrypted recording and historical version');
        final recorderLeases = native.calls.where((c) => c == 'start').length;
        final recorderStops = native.calls.where((c) => c == 'stop').length;
        var liveTime = 0, stage = 0, steps = 0;
        final replayEpoch = track.latestObservationTime!.add(
          const Duration(seconds: 30),
        );
        DateTime replayAt(int sec) => replayEpoch.add(Duration(seconds: sec));
        var lastLiveCapture = DateTime.now();
        native.changeCapture = (value) {
          lastLiveCapture = DateTime.now();
          final response = photoReply(value, grid, ++sequence, steps: 12);
          return {
            ...response,
            'header': {...response['header'] as Map, 'walkingSteps': steps},
          };
        };
        const navigation = MethodChannel('hk.pathguide/navigation');
        native.messenger.setMockMethodCallHandler(
          navigation,
          (call) async => call.method == 'checkStartHeading'
              ? {
                  'degrees': stage == 2 ? 0.0 : 90.0,
                  'sampledAtMillis': replayAt(liveTime).millisecondsSinceEpoch,
                }
              : null,
        );
        addTearDown(
          () => native.messenger.setMockMethodCallHandler(navigation, null),
        );
        native.messenger.setMockMethodCallHandler(landmark, (call) async {
          if (call.method == 'cancel') return null;
          final args = Map<String, Object?>.from(call.arguments as Map);
          if (call.method == 'analyze') {
            return analyzeReply(args, Uint8List.fromList([sequence, 5]));
          }
          final refs = (args['references'] as List).cast<Uint8List>();
          return {
            ...args,
            'status': 'ok',
            'distances': [
              for (final r in refs) r.first == stage + 1 ? 1.0 : 20.0,
            ],
          };
        });
        await t.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx)
                  .copyWith(textScaler: TextScaler.linear(compact ? 2 : 1)),
              child: child!,
            ),
            home: OutdoorReplayPage(
              settings: settings,
              snapshot: next,
              coveredStore: result.$1,
              startImmediately: true,
              location: replayLocation,
              speaker: replaySpeech,
              clock: () => elapsed(liveTime),
              wallClock: () => replayAt(liveTime),
              visionFactory: () => direct,
              preview: const SizedBox(),
            ),
          ),
        );
        await t.pumpAndSettle();
        Future<void> walk(int sec, int x, {double speed = 1.4}) async {
          liveTime = sec;
          replayLocation.events.add(
            LocationFix(
              coordinate: metres(x, 0),
              accuracy: 3,
              sampledAt: replayAt(sec),
              courseAccuracy: speed == 0 ? null : 6,
              receivedAt: elapsed(sec),
              speed: speed,
              speedAccuracy: 0.2,
              course: 90,
              ageSeconds: 0,
            ),
          );
          await t.pump();
        }

        Future<void> pollUntil(
          bool Function() done, {
          int attempts = 1200,
        }) async {
          for (var i = 0; i < attempts && !done(); i++) {
            await t.pump(const Duration(milliseconds: 20));
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
          }
          expect(
            done(),
            true,
            reason:
                'synthetic steps=$steps stage=$stage sec=$liveTime sequence=$sequence native=${native.calls.where((c) => c == 'start' || c == 'stop')} spoken=${replaySpeech.spoken} text=${find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().join('|')}',
          );
        }

        checkpoint("replay opened");
        final entryBefore = replaySpeech.spoken
            .where((s) => s.contains('Gate east'))
            .length;
        await walk(0, 0, speed: 0);
        for (final (sec, x) in [(3, 6), (6, 12), (9, 18), (12, 23), (15, 24)]) {
          await walk(sec, x);
        }
        await pollUntil(
          () =>
              native.calls.where((c) => c == 'start').length ==
              recorderLeases + 1,
        );
        expect(direct.disposed, 1);
        checkpoint("covered route lease acquired");
        final stopMessage = l(
          '位置或朝向未能核對，請停低',
          'Position or direction unverified. Stop',
        );
        final exitMessage = l(
          '已認到出口地標。請企定，等手機確認戶外位置同下一步方向。聽到方向提示先再行。',
          'Exit landmark confirmed. Stand still while the phone checks your outdoor location and next direction. Wait for a direction before moving.',
        );
        final followingMessage = l('已對上實錄軌跡', 'Matched the recorded track');
        final stopStatus = find.textContaining(stopMessage);
        final exitStatus = find.textContaining(exitMessage);
        int spokenCount(String message) =>
            replaySpeech.spoken.where((s) => s.contains(message)).length;
        int countAfter(int index, String message) => replaySpeech.spoken
            .skip(index + 1)
            .where((s) => s.contains(message))
            .length;
        await walk(18, 60, speed: 0);
        await walk(20, 60, speed: 0);
        expect(exitStatus, findsNothing);
        checkpoint("premature GPS rejected");
        await pollUntil(
          () =>
              spokenCount('Gate east') > entryBefore &&
              find.textContaining('Gate east').evaluate().isNotEmpty,
        );
        final entryIndex = replaySpeech.spoken.lastIndexWhere(
          (s) => s.contains('Gate east'),
        );
        checkpoint('visual entry cue');
        await captureG15(
          t,
          'g62-h4-${compact ? 'compact' : 'normal'}-visual-entry',
        );
        stage = 2;
        steps = 4;
        liveTime = 21;
        final wrongSequence = sequence;
        await pollUntil(
          () =>
              sequence >= wrongSequence + 3 &&
              stopStatus.evaluate().isNotEmpty &&
              countAfter(entryIndex, stopMessage) >= 1,
        );
        expect(exitStatus, findsNothing);
        // Count the actual stop message only after our genuine entry cue.
        // The prior entry picture may already have triggered the same
        // unverified state while rendering; another wrong exit must not
        // repeat the stop notice or skip the recorded middle anchor.
        expect(countAfter(entryIndex, stopMessage), 1);
        expect(countAfter(entryIndex, exitMessage), 0);
        checkpoint('audible stop, repeated skipped exit denied');
        await captureG15(
          t,
          'g62-h4-${compact ? 'compact' : 'normal'}-early-exit-denied',
        );
        final middleBefore = replaySpeech.spoken.length;
        stage = 1;
        steps = 8;
        liveTime = 23;
        await pollUntil(
          () =>
              replaySpeech.spoken
                  .skip(middleBefore)
                  .any(
                    (s) =>
                        s.contains('Bridge pillar') &&
                        s.contains(l('左轉', 'left')),
                  ) &&
              find.textContaining('Bridge pillar').evaluate().isNotEmpty,
        );
        checkpoint('visual middle turn cue');
        await captureG15(
          t,
          'g62-h4-${compact ? 'compact' : 'normal'}-visual-middle',
        );
        final exitBefore = spokenCount(exitMessage);
        stage = 2;
        steps = 12;
        liveTime = 26;
        await pollUntil(
          () =>
              spokenCount(exitMessage) > exitBefore &&
              exitStatus.evaluate().isNotEmpty,
        );
        final firstExitIndex = replaySpeech.spoken.lastIndexWhere(
          (s) => s.contains(exitMessage),
        );
        checkpoint("verified visual exit before GPS");
        await captureG15(
          t,
          'g62-h4-${compact ? 'compact' : 'normal'}-visual-exit',
        );
        expect(
          native.calls.where((c) => c == 'start').length,
          recorderLeases + 1,
        );
        // Deliberately let the verified exit proof expire. Keep the same
        // walking step count, offer the wrong entry image and wait for a
        // genuinely new audible stop. Then require a new two-frame exit
        // verification and a *new* exit-wait utterance, not old TTS history.
        final priorExitSequence = sequence;
        stage = 0;
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2100)),
        );
        await t.pump(const Duration(seconds: 1));
        await pollUntil(
          () =>
              sequence >= priorExitSequence + 3 &&
              stopStatus.evaluate().isNotEmpty &&
              countAfter(firstExitIndex, stopMessage) >= 1,
        );
        expect(exitStatus, findsNothing);
        expect(countAfter(firstExitIndex, stopMessage), 1);
        checkpoint('expired exit proof, new audible stop');
        await captureG15(
          t,
          'g62-h4-${compact ? 'compact' : 'normal'}-expired-exit-stop',
        );
        final recoveryExitCount = spokenCount(exitMessage);
        final beforeRecoveredProof = sequence;
        stage = 2;
        await pollUntil(
          () =>
              sequence >= beforeRecoveredProof + 2 &&
              spokenCount(exitMessage) > recoveryExitCount &&
              exitStatus.evaluate().isNotEmpty,
        );
        expect(countAfter(firstExitIndex, stopMessage), 1);
        checkpoint('new exit proof and new audible wait');
        debugPrint(
          'H4 verified exit at ageMs=${DateTime.now().difference(lastLiveCapture).inMilliseconds}',
        );
        await walk(26, 60, speed: 0);
        checkpoint('GPS first stationary fix');
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump();
        await walk(27, 60, speed: 0);
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump();
        checkpoint('GPS second stationary fix');
        // The actual UI exposes this direction-check button only once the
        // independent GPS seam pair has been verified in the covered mode.
        await pollUntil(
          () => find
              .widgetWithText(
                FilledButton,
                l('核對起步方向', 'Check start direction'),
              )
              .evaluate()
              .isNotEmpty,
        );
        checkpoint("GPS seam direction-ready");
        final followingBefore = spokenCount(followingMessage);
        await walk(28, 62);
        expect(spokenCount(followingMessage), followingBefore);
        await walk(30, 66);
        checkpoint("GPS directional movement");
        await pollUntil(
          () => native.calls.where((c) => c == 'stop').length > recorderStops,
        );
        await pollUntil(
          () =>
              spokenCount(followingMessage) > followingBefore &&
              find.textContaining(followingMessage).evaluate().isNotEmpty,
        );
        expect(find.textContaining(l('已到達', 'Arrived')), findsNothing);
        expect(native.calls.contains('stopObjects'), isTrue);
        checkpoint('covered lease stopped and GPS resumed');
        await captureG15(
          t,
          'g62-h4-${compact ? 'compact' : 'normal'}-gps-return',
        );
        expect(cloudCalls, isEmpty);
      }),
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }
}
