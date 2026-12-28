import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_recording_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_list.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g61_outdoor_manual_gap_test.dart' show disk, tap, gapTrack;
import 'outdoor_route_fixtures.dart';
import 'outdoor_route_page_test.dart' show TestLocation;
import 'support/g15_capture.dart';

void main() {
  for (final (repair, narrow, compact) in [
    (false, false, false),
    (true, false, false),
    (false, true, false),
    (true, true, false),
    (false, true, true),
    (true, true, true),
  ]) {
    testWidgets(
      'G73 outdoor companion: weak fix, recorded segments, return/repair handoff $repair narrow=$narrow 2x=$compact',
      (t) async {
        final root = (await t.runAsync(
              () => Directory.systemTemp.createTemp('g73-outdoor-'),
            ))!,
            vault = TestVault();
        addTearDown(() => root.delete(recursive: true));
        final store = await disk(
          t,
          () async => OutdoorRouteStore(
            await EncryptedRouteStore.open(
              root: root,
              vault: vault,
              outdoor: true,
            ),
          ),
        );
        final settings = AppSettings.memory(
          language: repair ? AppLanguage.english : AppLanguage.chinese,
        );
        final loc = TestLocation();
        addTearDown(loc.events.close);
        addTearDown(settings.dispose);
        final theme = await g15CaptureTheme(t);
        final semantics = t.ensureSemantics();
        try {
          t.platformDispatcher.textScaleFactorTestValue = compact ? 2 : 1;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = narrow
              ? const Size(320, 568)
              : const Size(430, 932);
          addTearDown(t.view.reset);
          var sec = 0;
          await t.pumpWidget(
            MaterialApp(
              theme: theme,
              debugShowCheckedModeBanner: false,
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: FilledButton(
                    onPressed: () => Navigator.of(ctx).push<String>(
                      MaterialPageRoute(
                        builder: (_) => OutdoorRecordingPage(
                          settings: settings,
                          clock: () => elapsed(sec),
                          wallClock: () => at(sec),
                          location: loc,
                          speaker: NullSpeaker(),
                          openStore: () async => store,
                          checkStorage: () async {},
                        ),
                      ),
                    ),
                    child: const Text('Start fixture'),
                  ),
                ),
              ),
            ),
          );
          await tap(t, find.text('Start fixture'));
          Future<void> go(int time, int east, {double accuracy = 3}) async {
            sec = time;
            loc.events.add(fix(sec, east, 0, accuracy: accuracy));
            await t.pumpAndSettle();
          }

          for (final (s, x) in [
            (0, 0),
            (3, 6),
            (6, 12),
            (9, 18),
            (12, 24),
            (15, 30),
            (18, 36),
          ]) {
            await go(s, x);
          }
          final display = compact
              ? '320-2x'
              : narrow
              ? '320-normal'
              : '430-normal';
          final lang = repair ? 'en' : 'zh';
          await captureG15(t, 'g73-outdoor-record-$lang-$display');
          await tap(t, find.text(repair ? 'Steps' : '台階'));
          await go(19, 37, accuracy: 22);
          expect(
            find.textContaining(
              repair ? 'Recorded sections are kept' : '已保留之前錄低嘅路段',
            ),
            findsOneWidget,
          );
          await captureG15(t, 'g73-outdoor-weak-$lang-$display');
          for (final (s, x) in [
            (34, 90),
            (37, 96),
            (40, 102),
            (43, 108),
            (46, 114),
            (49, 120),
            (52, 126),
          ]) {
            await go(s, x);
          }
          await tap(
            t,
            find.bySemanticsLabel(
              repair ? 'Finish recording and review route' : '完成錄製，檢查路線',
            ),
          );
          final track = t
              .widget<OutdoorRouteOverview>(find.byType(OutdoorRouteOverview))
              .track;
          expect(track.originalSegmentCount, 2);
          expect(track.distance, lessThan(80));
          expect(track.marks.length, 1);
          expect(
            find.textContaining(repair ? 'Last recorded point' : '最後已錄點'),
            findsWidgets,
          );
          final act = find.byKey(
            ValueKey(repair ? 'g73-review-repair' : 'g73-review-return'),
          );
          expect(
            track.replayable,
            isTrue,
            reason: track.segments
                .map((s) => s.map((x) => x.coordinate.longitude).toList())
                .toString(),
          );
          await captureG15(
            t,
            'g73-outdoor-finish-${repair ? 'en' : 'zh'}-$display',
          );
          expect(find.byType(TextField).hitTestable(), findsOneWidget);
          await t.ensureVisible(act);
          await t.pumpAndSettle();
          await captureG15(t, 'g73-outdoor-options-$lang-$display');
          await tap(t, act);
          expect(
            (await disk(t, store.list)).routes,
            isEmpty,
            reason: 'review selection alone cannot save or grant directions',
          );
          await t.ensureVisible(find.byType(TextField));
          await t.enterText(find.byType(TextField), 'Synthetic trial');
          await t.testTextInput.receiveAction(TextInputAction.done);
          await t.pumpAndSettle();
          final save = find.byKey(const ValueKey('g73-record-save'));
          await t.ensureVisible(save);
          await t.tap(save);
          final preview = find.byType(OutdoorRoutePreviewPage);
          for (var i = 0; i < 400 && preview.evaluate().isEmpty; i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await t.pump(const Duration(milliseconds: 16));
          }
          await t.pumpAndSettle();
          expect(
            preview,
            findsOneWidget,
            reason: 'open existing saved review for this exact version',
          );
          final page = t.widget<OutdoorRoutePreviewPage>(preview);
          expect(page.name, 'Synthetic trial');
          expect(page.reverseVerifiedSegments, isEmpty);
          expect(page.track.gapRepairs, isEmpty);
          expect(page.track.segments, hasLength(2));
          final candidate = repair
              ? find.text('Repair gap 1 · save a copy')
              : find.textContaining('已實地核對回程').first;
          await t.ensureVisible(candidate);
          await t.pumpAndSettle();
          expect(candidate.hitTestable(), findsOneWidget);
          expect(
            find.byType(OutdoorRouteList, skipOffstage: false),
            findsOneWidget,
          );
          await captureG15(
            t,
            'g73-outdoor-saved-${repair ? 'repair-en' : 'return-zh'}-$display',
          );
          final listing = await disk(t, store.list);
          expect(listing.routes.length, 1);
          expect(
            (await disk(
              t,
              () => store.read(listing.routes.single),
            )).canReplayReverse,
            isFalse,
          );
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
        } finally {
          semantics.dispose();
        }
      },
    );
  }

  for (final bad in ['manifest', 'version', 'missing']) {
    testWidgets(
      'G73 declined saved review for mismatched $bad without granting return',
      (t) async {
        final root = (await t.runAsync(
          () => Directory.systemTemp.createTemp('g73-receipt-'),
        ))!;
        addTearDown(() => root.delete(recursive: true));
        final store = await disk(
          t,
          () async => OutdoorRouteStore(
            await EncryptedRouteStore.open(
              root: root,
              vault: TestVault(),
              outdoor: true,
            ),
          ),
        );
        final saved = await disk(
          t,
          () => store.save('receipt-test', 'Test record', gapTrack()),
        );
        final prefs = AppSettings.memory(language: AppLanguage.english);
        addTearDown(prefs.dispose);
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: OutdoorRouteList(
                settings: prefs,
                openStore: () async => store,
                savedReview: (
                  id: bad == 'missing' ? 'different-route' : saved.document.id,
                  version: bad == 'version' ? saved.version + 1 : saved.version,
                  manifest: bad == 'manifest' ? '0' * 64 : saved.manifestSha,
                  section: OutdoorReviewSection.returnCheck,
                ),
              ),
            ),
          ),
        );
        final msg = find.textContaining('the same version could not be opened');
        for (var i = 0; i < 350 && msg.evaluate().isEmpty; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await t.pump(const Duration(milliseconds: 16));
        }
        expect(msg, findsOneWidget);
        expect(find.byType(OutdoorRoutePreviewPage), findsNothing);
        final entries = await disk(t, store.list);
        expect(entries.routes, hasLength(1));
        expect(
          (await disk(
            t,
            () => store.read(entries.routes.single),
          )).canReplayReverse,
          isFalse,
        );
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      },
    );
  }
}
