import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pathguide/route_memory/route_audio_note_dialog.dart';

import 'support/route_audio_fixture.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'encrypted_route_store_test.dart' show MemoryRouteVault;
import 'navigation_test.dart' as f;
import 'outdoor_route_page_test.dart' show TestStore;

final _epoch = DateTime.utc(2026, 1, 1);

class WalkFixture extends f.Services {
  DateTime get wall => _epoch.add(now);

  void sample(
    double east, {
    double accuracy = 2,
    int seconds = 3,
    DateTime? sampledAt,
  }) {
    now += Duration(seconds: seconds);
    stream.add(
      LocationFix(
        coordinate: f.point(east),
        accuracy: accuracy,
        receivedAt: now,
        sampledAt: sampledAt ?? wall,
        speed: 2,
        speedAccuracy: .2,
      ),
    );
  }
}

NavigationController controller(WalkFixture services) => NavigationController(
  searchService: services,
  routeService: services,
  location: services,
  store: f.MemoryStore(),
  clock: () => services.now,
  wallClock: () => services.wall,
);

void walk(WalkFixture services) {
  for (final east in [0.0, 6.0, 12.0, 18.0, 24.0, 30.0, 36.0]) {
    services.sample(east);
  }
}

Future<void> settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
}

void main() {
  test('only new real GPS samples after consent, no planned polyline; reopen encrypted route', () async {
    final services = WalkFixture();
    final nav = controller(services);
    addTearDown(nav.dispose);
    await nav.select(f.place());
    await nav.start();
    services.sample(-5);
    expect(nav.familiarRecorder, isNull);
    expect(nav.startFamiliar(), isTrue);
    final consent = services.wall;
    services.sample(-4, sampledAt: consent);
    expect(nav.familiarRecorder!.pointCount, 0);
    walk(services);
    final track = nav.takeFamiliarForReview()!;
    expect(track.draftReason, isNull);
    expect(
      track.segments.first.first.coordinate.distanceTo(f.point(0)),
      lessThan(.001),
    );
    expect(track.distance, lessThan(40));
    expect(nav.familiarRecorder, isNull);
    expect(services.starts, 1);

    final root = await Directory.systemTemp.createTemp('familiar-walk-test');
    addTearDown(() => root.delete(recursive: true));
    final vault = MemoryRouteVault();
    Future<OutdoorRouteStore> open() async => OutdoorRouteStore(
      await EncryptedRouteStore.open(root: root, vault: vault, outdoor: true),
    );
    final id = OutdoorRouteStore.newId();
    final store = await open();
    await store.save(id, 'Familiar outdoor leg', track);
    final reopened = await open();
    final listing = await reopened.list();
    final saved = await reopened.read(listing.routes.single);
    expect(saved.published, isTrue);
    expect(saved.document.outdoor!.distance, track.distance);
    final replay = OutdoorReplay(saved.document.outdoor!);
    // The real replay state machine starts without directions until fresh
    // location and facing have been verified by its existing entry controls.
    expect(replay.state, OutdoorReplayState.waiting);
    LocationFix sample(double east, int seconds, {double? course}) =>
        LocationFix(
          coordinate: f.point(east),
          accuracy: 2,
          receivedAt: Duration(seconds: seconds),
          sampledAt: _epoch.add(Duration(seconds: seconds)),
          course: course,
          courseAccuracy: course == null ? null : 4,
          speed: course == null ? 0 : 1.5,
          speedAccuracy: .2,
        );
    void feed(double east, int seconds, {double? course}) {
      final fix = sample(east, seconds, course: course);
      replay.fix(fix, fix.receivedAt, fix.sampledAt!);
    }

    feed(30, 1);
    expect(replay.state, OutdoorReplayState.wrongStart);
    expect(replay.nextTurn, isNull);
    feed(0, 2);
    expect(replay.state, OutdoorReplayState.checkingDirection);
    expect(
      replay.startFacing(270, const Duration(seconds: 2)),
      OutdoorFacing.opposite,
    );
    expect(replay.nextTurn, isNull);
    feed(2, 3, course: 90);
    feed(6, 5, course: 90);
    expect(replay.state, OutdoorReplayState.following);
    expect(nav.startFamiliar(), isTrue);
    walk(services);
    services.sample(42, accuracy: 30);
    final gap = nav.takeFamiliarForReview()!;
    expect(gap.draftReason, OutdoorDraftReason.gap);
    await reopened.save(OutdoorRouteStore.newId(), 'Interrupted leg', gap);
    final afterDraft = await open();
    final entries = (await afterDraft.list()).routes;
    final draft = await afterDraft.read(
      entries.singleWhere((e) => e.name == 'Interrupted leg'),
    );
    expect(draft.published, isFalse);
    // Keep the interrupted source incomplete on disk, but do not make the
    // real, verified portion unusable. No recorded direction until rematched.
    expect(draft.document.complete, isFalse);
    expect(draft.document.outdoor!.partiallyReplayable, isTrue);
    final partial = OutdoorReplay(draft.document.outdoor!);
    expect(partial.partial, isTrue);
    expect(partial.state, OutdoorReplayState.waiting);
    expect(partial.nextTurn, isNull);
    expect(partial.canConfirmEnd, isFalse);
  });

  test(
    'pause or bad GPS creates draft and normal end discards temporary route',
    () async {
      final services = WalkFixture();
      final nav = controller(services);
      addTearDown(nav.dispose);
      await nav.select(f.place());
      await nav.start();
      nav.startFamiliar();
      walk(services);
      services.sample(42, accuracy: 35);
      services.sample(48);
      expect(nav.takeFamiliarForReview()!.draftReason, OutdoorDraftReason.gap);
      nav.startFamiliar();
      walk(services);
      await nav.pause();
      expect(nav.takeFamiliarForReview()!.draftReason, OutdoorDraftReason.gap);
      await nav.start();
      nav.startFamiliar();
      services.sample(0);
      await nav.end();
      expect(nav.familiarRecorder, isNull);
    },
  );

  testWidgets(
    'actual navigation consent, notes undo, explicit review then skip or save',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final audioMethods = <String>[];
      messenger.setMockMethodCallHandler(RouteNoteAudio.channel, (call) async {
        audioMethods.add(call.method);
        return switch (call.method) {
          'start' => 10000,
          'finish' => syntheticNoteWav(),
          _ => null,
        };
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(RouteNoteAudio.channel, null),
      );
      SharedPreferences.setMockInitialValues({});
      final settings = await AppSettings.load();
      await settings.setNavigationRecognition(false);
      final services = WalkFixture();
      final nav = controller(services);
      await nav.select(f.place());
      await nav.start();
      final store = TestStore()
        ..writes =
            1; // fixture's intentional initial failure is covered elsewhere.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NavigationPage(
              settings: settings,
              controller: nav,
              speaker: NullSpeaker(),
              mapBuilder: (_, _) => const SizedBox(height: 40),
              speech: f.SilentSpeech(),
              openOutdoorStore: () async => store,
              onRecordedRoutes: () {},
            ),
          ),
        ),
      );
      await settle(tester);
      Future<void> more(String label) async {
        await tester.pump(const Duration(seconds: 5));
        await tester.tap(find.byTooltip('更多操作'));
        await settle(tester);
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await settle(tester);
      }

      await more('記住今次熟路');
      expect(find.text('同意暫存熟路'), findsOneWidget);
      await tester.tap(find.text('唔記錄'));
      await settle(tester);
      expect(nav.familiarRecorder, isNull);
      await more('記住今次熟路');
      await tester.tap(find.text('同意暫存熟路'));
      await settle(tester);
      expect(nav.familiarRecorder!.pointCount, 0);
      walk(services);
      await settle(tester);
      await more('加文字路標');
      await tester.enterText(find.byType(TextField).last, 'private marker');
      await tester.tap(find.text('加文字路標'));
      await settle(tester);
      expect(nav.familiarRecorder!.marks.single.text, 'private marker');
      await more('撤銷上個路標');
      expect(nav.familiarRecorder!.markCount, 0);
      await more('加錄音路標');
      expect(audioMethods, isEmpty);
      await tester.tap(find.text('開始錄音'));
      await tester.pump();
      expect(audioMethods, contains('start'));
      await tester.tap(find.text('停止錄音'));
      await settle(tester);
      await tester.tap(find.text('套用錄音'));
      await settle(tester);
      expect(nav.familiarRecorder!.marks.single.audio, isNotNull);
      await more('撤銷上個路標');
      expect(nav.familiarRecorder!.markCount, 0);
      await more('加文字路標');
      await tester.enterText(find.byType(TextField).last, 'local only');
      await tester.tap(find.text('加文字路標'));
      await settle(tester);
      await more('覆核並另存熟路');
      expect(find.text('覆核熟路'), findsOneWidget);
      expect(find.text('local only'), findsOneWidget);
      expect(store.snapshot, isNull);
      await tester.tap(find.text('略過並清除暫存'));
      await settle(tester);
      expect(nav.familiarRecorder, isNull);
      expect(store.snapshot, isNull);
      expect(nav.hasTask, isTrue);

      await more('記住今次熟路');
      await tester.tap(find.text('同意暫存熟路'));
      await settle(tester);
      walk(services);
      await settle(tester);
      await more('覆核並另存熟路');
      expect(find.text('另存熟路'), findsOneWidget);
      await tester.tap(find.text('另存熟路'));
      await settle(tester);
      expect(store.snapshot!.published, isTrue);
      expect(nav.familiarRecorder, isNull);
      expect(nav.hasTask, isTrue);
      await more('記住今次熟路');
      await tester.tap(find.text('同意暫存熟路'));
      await settle(tester);
      walk(services);
      await settle(tester);
      await tester.tap(find.byTooltip('結束導航'));
      await settle(tester);
      expect(find.text('覆核並另存熟路'), findsOneWidget);
      await tester.tap(find.text('確認結束'));
      await settle(tester);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await settle(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(nav.state, NavigationState.idle);
      expect(nav.familiarRecorder, isNull);
      expect(store.writes, 2);
      expect(find.textContaining('戶外路線重新規劃'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.textContaining('熟悉路線'),
        150,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('navigation-home')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.textContaining('熟悉路線'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}
