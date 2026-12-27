import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_covered_passage.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/vision/vision_source.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show photoReply, analyzeReply;
import 'outdoor_route_fixtures.dart';
import 'outdoor_route_page_test.dart' show TestLocation, RecordingSpeaker;
import 'recognition_session_test.dart' show Camera;
import 'route_camera_fixture.dart';
import 'support/g15_capture.dart';

import 'package:pathguide/route_memory/route_observation_source.dart';

/// Deliberately pending borrowed model init, not a second camera or model success.
class DelayedBorrowedVision extends Camera {
  DelayedBorrowedVision(this.feed);
  final RouteObjectFeed feed;
  @override
  Future<void> dispose() async {
    await feed.stop();
    await super.dispose();
  }
}

void main() {
  for (final mode in [
    'normal',
    'delayed',
    'queued-expired',
    'version-change',
    'ax',
  ]) {
    final delayedModel = mode == 'delayed';
    final expiredGps = mode == 'queued-expired';
    final holdFirstGps = delayedModel || expiredGps;
    final versionChange = mode == 'version-change';
    final ax = mode == 'ax';
    testWidgets(
      'actual replay uses one route lease, explicit visual anchor and GPS exit; mode=$mode',
      (t) async {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        if (ax) {
          t.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(
                accessibleNavigation: true,
                supportsAnnounce: false,
              );
          addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
        }
        final semantics = ax ? t.ensureSemantics() : null;
        final grid = File(
          'test/fixtures/route_camera/synthetic-detail-grid.jpg',
        ).readAsBytesSync();
        final root = (await t.runAsync(
          () => Directory.systemTemp.createTemp('g62-covered-'),
        ))!;
        addTearDown(() => root.delete(recursive: true));
        OutdoorPoint point(int x, int time, [double speed = 0]) =>
            OutdoorPoint(metres(x, 0), at(time), 3, speed);
        final anchors = [
          OutdoorCoveredAnchor(
            id: 'entry',
            name: 'Bridge entry',
            level: 'Bridge',
            facing: 'East',
            viewId: 'entryView',
            action: OutdoorCoveredAction.straight,
            capturedAt: at(14),
            headingDegrees: 90,
            headingSampledAt: at(15),
            headingBeforeDegrees: 90,
            headingBeforeSampledAt: at(13),
          ),
          if (versionChange)
            OutdoorCoveredAnchor(
              id: 'middle',
              name: 'Bridge middle',
              level: 'Bridge',
              facing: 'East',
              viewId: 'middleView',
              action: OutdoorCoveredAction.left,
              capturedAt: at(25),
              headingDegrees: 90,
              headingSampledAt: at(26),
              headingBeforeDegrees: 90,
              headingBeforeSampledAt: at(24),
            ),
          OutdoorCoveredAnchor(
            id: 'exit',
            name: 'Bridge exit',
            level: 'Bridge',
            facing: 'East',
            viewId: 'exitView',
            action: OutdoorCoveredAction.exit,
            capturedAt: at(35),
            headingDegrees: 90,
            headingSampledAt: at(36),
            headingBeforeDegrees: 90,
            headingBeforeSampledAt: at(34),
          ),
        ];
        final passage = OutdoorCoveredPassage(
          id: 'bridge',
          leftSegment: 0,
          anchors: anchors,
          entryWitnesses: [point(30, 11), point(30, 12)],
          exitWitnesses: [point(60, 40), point(60, 41)],
        );
        final track = OutdoorTrack(
          segments: [
            [point(0, 0, 1.4), point(15, 5, 1.4), point(30, 10, 1.4)],
            [point(60, 40), point(75, 45, 1.4), point(90, 50, 1.4)],
          ],
          marks: [],
          speeds: [],
          elapsed: elapsed(50),
          hasGap: true,
          atCapacity: false,
          coveredPassages: [passage],
        );
        final views = <CapturedRouteView>[], media = <String, List<int>>{};
        for (final (i, anchor) in anchors.indexed) {
          final image = Uint8List.fromList([
            ...grid.take(2),
            255,
            254,
            0,
            3,
            i + 1,
            ...grid.skip(2),
          ]);
          final feature = Uint8List.fromList([i + 1, 2, 3]);
          final imageSha = sha256.convert(image).toString(),
              featureSha = sha256.convert(feature).toString();
          media[imageSha] = image;
          media[featureSha] = feature;
          views.add(
            CapturedRouteView(
              nodeId: anchor.id,
              viewId: anchor.viewId,
              imageSha: imageSha,
              imageBytes: image.length,
              width: 64,
              height: 64,
              savedAtUtc: anchor.capturedAt.toIso8601String(),
              featureSha: featureSha,
              featureBytes: feature.length,
              observation: {
                'routeId': 'covered-fixture',
                'routeVersion': 1,
                'session': 'recorded-session',
                'generation': 1,
                'sequence': i + 1,
                'source': 'avfoundation-back-wide',
                'profile': 'route-camera-engineering-v1',
                'walkingValidated': false,
                'mirrored': false,
                'clockMapping': 'coremedia-host',
                'rotationDegrees': 90,
                'clockEpoch': 'recorded-clock',
                'captureClockId': 'avcapture-session-recorded-clock',
                'capturedHostSeconds': 10.0 + i,
                'stationaryHostSeconds': 9.9 + i,
                'cameraHealth': 'clear',
                'viewEpoch': 1,
              },
            ),
          );
        }
        final (store, snapshot) = (await t.runAsync(() async {
          final store = OutdoorRouteStore(
            await EncryptedRouteStore.open(
              root: root,
              vault: TestVault(),
              outdoor: true,
            ),
          );
          return (
            store,
            await store.save(
              'covered-fixture',
              'Bridge fixture',
              track,
              views: views,
              media: media,
            ),
          );
        }))!;
        final location = TestLocation(), speech = RecordingSpeaker();
        addTearDown(location.events.close);
        var time = 0, sequence = 0, stage = 0, steps = 0;
        final direct = Camera()
          ..ready.complete(
            const VisionSourceStatus(ok: true, message: 'ready'),
          );
        var directStarts = 0;
        DelayedBorrowedVision? delayed;

        final native = RouteNativeFixture()
          ..changeCapture = (value) {
            final response = photoReply(value, grid, ++sequence, steps: 12);
            return {
              ...response,
              'header': {...response['header'] as Map, 'walkingSteps': steps},
            };
          };
        native.attach();
        addTearDown(native.detach);
        const landmark = MethodChannel('hk.pathguide/route_landmark');
        const heading = MethodChannel('hk.pathguide/navigation');
        native.messenger.setMockMethodCallHandler(
          heading,
          (call) async => call.method == 'checkStartHeading'
              ? {
                  'degrees': 90.0,
                  'sampledAtMillis': at(time).millisecondsSinceEpoch,
                }
              : null,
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
        addTearDown(() {
          native.messenger.setMockMethodCallHandler(heading, null);
          native.messenger.setMockMethodCallHandler(landmark, null);
        });
        final settings = AppSettings.memory();
        addTearDown(settings.dispose);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(430, 932);
        addTearDown(t.view.reset);
        final releaseFirstGpsView = Completer<void>();
        try {
          await t.pumpWidget(
            MaterialApp(
              theme: await g15CaptureTheme(t),
              home: OutdoorReplayPage(
                settings: settings,
                snapshot: snapshot,
                coveredStore: store,
                startImmediately: true,
                location: location,
                speaker: speech,
                clock: () => elapsed(time),
                wallClock: () => at(time),
                visionFactory: () {
                  directStarts++;
                  return directStarts == 1
                      ? direct
                      : (Camera()
                          ..ready.complete(
                            const VisionSourceStatus(
                              ok: true,
                              message: 'ready',
                            ),
                          ));
                },
                coveredVisionFactory: delayedModel
                    ? (feed) => delayed = DelayedBorrowedVision(feed)
                    : null,
                preview: const SizedBox(),
              ),
            ),
          );
          await t.pump();
          await t.pumpAndSettle();
          Future<void> walk(int sec, int x, {double speed = 1.4}) async {
            time = sec;
            location.events.add(
              fix(sec, x, 0, course: 90, courseAccuracy: 6, speed: speed),
            );
            await t.pump();
          }

          await walk(0, 0, speed: 0);
          await walk(3, 6);
          await walk(6, 12);
          await walk(9, 20);
          await walk(12, 25);
          await walk(15, 29);
          for (var i = 0; i < 500 && !native.calls.contains('start'); i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await t.pump(const Duration(milliseconds: 20));
          }
          expect(direct.disposed, 1);
          expect(native.calls.where((c) => c == 'start'), hasLength(1));
          if (mode == 'normal') await captureG15(t, 'h3-01-covered-entry');
          // No GPS fix can authorize the independently recorded covered gap alone.
          await walk(18, 60, speed: 0);
          await walk(20, 60, speed: 0);
          expect(find.textContaining('已認到出口地標'), findsNothing);
          Future<void> pollUntil(bool Function() done) async {
            for (var i = 0; i < 100 && !done(); i++) {
              await t.pump(const Duration(milliseconds: 200));
              await t.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 5)),
              );
            }
            expect(done(), true);
          }

          bool liveRegionContains(String text) {
            final nodes = find.bySemanticsLabel(RegExp(RegExp.escape(text)));
            for (var i = 0; i < nodes.evaluate().length; i++) {
              if (t
                  .getSemantics(nodes.at(i))
                  .getSemanticsData()
                  .flagsCollection
                  .isLiveRegion) {
                return true;
              }
            }
            return false;
          }

          bool delivered(String text) => ax
              ? liveRegionContains(text)
              : speech.spoken.any((s) => s.contains(text));
          int stopCount() =>
              speech.spoken.where((s) => s.contains('位置或朝向未能核對，請停低')).length;

          await pollUntil(() => delivered('Bridge entry'));
          if (mode == 'normal') await captureG15(t, 'h3-02-covered-entry-cue');
          // Still showing the prior anchor is the wrong next pose, not permission
          // to continue. Repeated wrong observations must not spam/cancel notice.
          final wrongBefore = sequence;
          await pollUntil(() => delivered('位置或朝向未能核對，請停低'));
          await pollUntil(() => sequence >= wrongBefore + 3);
          if (ax) {
            expect(liveRegionContains('位置或朝向未能核對，請停低'), true);
            expect(speech.spoken, isEmpty);
          } else {
            expect(stopCount(), 1);
          }
          if (versionChange) {
            final changed = await t.runAsync(() async {
              final entry = (await store.list()).routes.single;
              return store.saveRevision(
                entry,
                snapshot,
                track.withManualGapConnection(
                  0,
                  connected: true,
                  confirmedAt: at(100),
                ),
              );
            });
            expect(changed!.version, 2);
            expect(changed.manifestSha, isNot(snapshot.manifestSha));
            final before = sequence;
            // The actual next matched landmark is a non-exit left-turn anchor.
            // A fresh pose alone cannot authorize a cue from the now-stale route.
            stage = 1;
            steps = 4;
            time = 21;
            await pollUntil(
              () => find.textContaining('路線已改變或未能驗證').evaluate().isNotEmpty,
            );
            expect(sequence - before, greaterThanOrEqualTo(2));
            expect(
              speech.spoken.any((text) => text.contains('Bridge middle')),
              false,
            );
            await pollUntil(() => delivered('路線已改變或未能驗證'));
            await pollUntil(() => native.calls.contains('stop'));
            expect(find.widgetWithText(FilledButton, '繼續重行'), findsOneWidget);
            expect(
              t
                  .widget<FilledButton>(
                    find.widgetWithText(FilledButton, '繼續重行'),
                  )
                  .onPressed,
              isNull,
            );
            expect(directStarts, 1);
            await t.pumpWidget(const SizedBox());
            await t.pumpAndSettle();
            return;
          }
          stage = 1;
          steps = 4;
          time = 21;
          await pollUntil(
            () => delivered('已認到出口地標。請企定，等手機確認戶外位置同下一步方向。聽到方向提示先再行。'),
          );

          expect(native.calls.where((c) => c == 'start'), hasLength(1));
          if (mode == 'normal') {
            await captureG15(t, 'h3-03-covered-exit-wait-gps');
          }
          // Rendering consumes real time; obtain another genuine two-frame exit
          // proof in capture mode rather than allowing an aged screenshot proof.
          if (mode == 'normal' || ax) {
            final prior = sequence;
            // Hold the previously rejected picture after expiry, without
            // fabricating a pedometer reset. A new stop notice is needed once,
            // then a fresh two-frame exit can recover.
            stage = 0;
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 2100)),
            );
            await t.pump(const Duration(seconds: 1));
            await pollUntil(() => delivered('位置或朝向未能核對，請停低'));
            await pollUntil(() => sequence >= prior + 3);
            if (ax) {
              expect(liveRegionContains('位置或朝向未能核對，請停低'), true);
              expect(speech.spoken, isEmpty);
            } else {
              expect(stopCount(), 2);
            }
            final exitCount = speech.spoken
                .where(
                  (s) => s.contains('已認到出口地標。請企定，等手機確認戶外位置同下一步方向。聽到方向提示先再行。'),
                )
                .length;
            stage = 1;
            await pollUntil(
              () => ax
                  ? delivered('已認到出口地標。請企定，等手機確認戶外位置同下一步方向。聽到方向提示先再行。')
                  : speech.spoken
                            .where(
                              (s) => s.contains(
                                '已認到出口地標。請企定，等手機確認戶外位置同下一步方向。聽到方向提示先再行。',
                              ),
                            )
                            .length >
                        exitCount,
            );
          }
          // Simulate a late reply for the FIRST fix, not a slow second GPS
          // sample. Both timestamps and the real route/version checks are intact.
          // A later driver's callback must not consume the second witness first.
          var heldViewCalls = 0;
          final firstGpsViewStarted = Completer<void>();
          if (holdFirstGps) {
            native.beforeLatest = () async {
              if (++heldViewCalls == 1) {
                firstGpsViewStarted.complete();
                await releaseFirstGpsView.future;
              }
            };
          }
          await walk(21, 60, speed: 0);
          if (holdFirstGps) {
            for (var i = 0; i < 100 && !firstGpsViewStarted.isCompleted; i++) {
              await t.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 5)),
              );
              // Don't advance the heartbeat: the held reply belongs to a GPS fix.
              await t.pump();
            }
            expect(firstGpsViewStarted.isCompleted, true);
          }
          await walk(22, 60, speed: 0);
          if (holdFirstGps) {
            // Give the newer fix/store callback an opportunity to overtake.
            // This does not delay its sampled time or extend the exit proof.
            for (var i = 0; i < 30 && heldViewCalls == 1; i++) {
              await t.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 5)),
              );
              await t.pump();
            }
            expect(
              heldViewCalls,
              1,
              reason: 'second GPS validation must not overtake the first',
            );
            final speechBeforeRelease = speech.spoken.length;
            if (expiredGps) time = 24;
            releaseFirstGpsView.complete();
            if (expiredGps) {
              // The wall / monotonic replay clocks moved past both witnesses.
              // A queued GPS pair is not a fresh replacement visual exit.
              for (var i = 0; i < 10; i++) {
                await t.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 5)),
                );
                await t.pump();
              }
              expect(find.textContaining('接近下一個已錄路段'), findsNothing);
              expect(
                speech.spoken.skip(speechBeforeRelease).where((text) => text.contains('已對上實錄軌跡')),
                isEmpty,
              );
              expect(directStarts, 1);
              return;
            }
          }
          await pollUntil(
            () => find.textContaining('接近下一個已錄路段').evaluate().isNotEmpty,
          );
          final followingCount = speech.spoken
              .where((s) => s.contains('已對上實錄軌跡'))
              .length;
          await walk(25, 66);
          expect(find.textContaining('已對上實錄軌跡'), findsNothing);
          await walk(26, 68);
          await pollUntil(() => native.calls.contains('stop'));
          await pollUntil(
            () => ax
                ? delivered('已對上實錄軌跡')
                : speech.spoken.where((s) => s.contains('已對上實錄軌跡')).length >
                      followingCount,
          );
          if (ax) expect(speech.spoken, isEmpty);
          expect(find.textContaining('到達'), findsNothing);
          if (delayedModel) {
            final pending = delayed!;
            expect(
              pending.ready.isCompleted,
              false,
              reason: 'native route owner was stopped independently of pending model load',
            );
            expect(
              directStarts,
              1,
              reason: 'no new direct camera before obsolete borrowed initialization drains',
            );
            await pollUntil(() => pending.disposed > 0);
            expect(native.calls.where((c) => c == 'start'), hasLength(1));
            pending.ready.complete(
              const VisionSourceStatus(ok: false, message: 'canceled model'),
            );
            await pollUntil(() => directStarts == 2);
          }
          if (mode == 'normal') await captureG15(t, 'h3-04-resumed-gps');
        } finally {
          // Also run on an assertion failure. Do not detach native mocks
          // while the old borrowed model still has a pending stopObjects.
          if (!releaseFirstGpsView.isCompleted) releaseFirstGpsView.complete();
          await t.pumpWidget(const SizedBox());
          final pending = delayed;
          if (pending != null && !pending.ready.isCompleted) {
            pending.ready.complete(
              const VisionSourceStatus(ok: false, message: 'teardown'),
            );
          }
          await t.pumpAndSettle();
          if (pending != null) {
            expect(pending.disposed, greaterThan(0));
            expect(native.calls, contains('stopObjects'));
          }
          semantics?.dispose();
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }
}
