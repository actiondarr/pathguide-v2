import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_covered_form.dart';
import 'package:pathguide/outdoor_routes/outdoor_covered_passage.dart';
import 'package:pathguide/outdoor_routes/outdoor_recorder.dart';
import 'package:pathguide/outdoor_routes/outdoor_recording_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/outdoor_routes/outdoor_track.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/route_memory/route_package.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'outdoor_route_fixtures.dart';
import 'g62_h2_covered_schema_test.dart' as covered_fixture;
import 'outdoor_route_page_test.dart'
    show TestLocation, RecordingSpeaker, captureRecordingMap;
import 'support/g15_capture.dart';

class DroppedWriteVault extends TestVault {
  @override
  Future<void> write(List<int> bytes) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('protected preflight: exact same vault, no library publication, files unchanged across competing checks and injected failure', () async {
    final root = await Directory.systemTemp.createTemp('d64-preflight-');
    addTearDown(() => root.delete(recursive: true));
    final vault = TestVault();
    Future<EncryptedRouteStore> open({
      RouteKeyVault? v,
      Future<void> Function(String)? hook,
      RouteStoreLimits? limits,
    }) => EncryptedRouteStore.open(
      root: root,
      vault: v ?? vault,
      outdoor: true,
      checkpoint: hook,
      limits: limits,
    );
    final first = await open(v: DroppedWriteVault());
    await expectLater(
      first.checkRecordingStorage(),
      throwsA(
        isA<RouteStoreFailure>().having(
          (e) => e.problem,
          'reason',
          RouteProblem.keyUnavailable,
        ),
      ),
    );
    expect(
      await first.directory
          .list()
          .where((f) => !f.path.endsWith('/.lock'))
          .length,
      0,
    );
    var fail = false;
    final seen = <String>[];
    final managed = await open(
      hook: (s) async {
        if (s == 'recordingPreflightRead') {
          for (final f in first.directory.listSync().whereType<File>().where(
            (f) => f.path.endsWith('.tmp'),
          )) {
            expect(
              f.uri.pathSegments.last,
              matches(RegExp(r'^[a-f0-9]{32}\.tmp$')),
            );
            seen.add(f.path);
          }
          if (fail) throw StateError('synthetic read failure');
        }
      },
    );
    await managed.checkRecordingStorage();
    expect((await managed.list()).routes, isEmpty);
    final owner = OutdoorRouteStore(managed);
    final passage = covered_fixture.passage();
    final track = covered_fixture.trackWith([passage]);
    final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
        .readAsBytesSync();
    final media = <String, List<int>>{};
    final views = <CapturedRouteView>[];
    for (final (i, anchor) in passage.anchors.indexed) {
      final photo = Uint8List.fromList([
        ...grid.take(2),
        255,
        254,
        0,
        3,
        i + 1,
        ...grid.skip(2),
      ]);
      final feature = Uint8List.fromList([i + 1, 2, 3]);
      final p = sha256.convert(photo).toString(),
          f = sha256.convert(feature).toString();
      media[p] = photo;
      media[f] = feature;
      views.add(
        CapturedRouteView.fromMap({
          ...covered_fixture.view(anchor, i + 1).toMap(),
          'imageSha': p,
          'imageBytes': photo.length,
          'featureSha': f,
          'featureBytes': feature.length,
        }),
      );
    }
    final snap = await owner.save(
      'route',
      'Saved covered route',
      track,
      views: views,
      media: media,
    );
    Map<String, String> digests() => {
      for (final f
          in managed.directory.listSync(recursive: true).whereType<File>())
        f.path: sha256.convert(f.readAsBytesSync()).toString(),
    };
    final previous = digests();
    final other = await open();
    await Future.wait([
      managed.checkRecordingStorage(),
      other.checkRecordingStorage(),
      managed.checkRecordingStorage(),
    ]);
    fail = true;
    await expectLater(
      managed.checkRecordingStorage(),
      throwsA(isA<RouteStoreFailure>()),
    );
    expect(seen.length, 4);
    expect(
      (await owner.read((await owner.list()).routes.single)).manifestSha,
      snap.manifestSha,
    );
    expect(await owner.readMedia(snap), media);
    expect(digests(), previous);
    final full = await open(limits: const RouteStoreLimits(libraryBytes: 12));
    await expectLater(
      full.checkRecordingStorage(),
      throwsA(
        isA<RouteStoreFailure>().having(
          (e) => e.problem,
          'reason',
          RouteProblem.capacity,
        ),
      ),
    );
    expect(digests(), previous);
  });
  test('explicit encrypted draft retains unverified words on cold reopen; old data and published + partial routes cannot acquire equivalent evidence', () async {
    final root = await Directory.systemTemp.createTemp('d64-saved-form-');
    addTearDown(() => root.delete(recursive: true));
    final vault = TestVault();
    Future<OutdoorRouteStore> open() async => OutdoorRouteStore(
      await EncryptedRouteStore.open(root: root, outdoor: true, vault: vault),
    );
    final old = routeWith([(0, 0)]);
    expect(OutdoorRecorder.canResumeDraft(old), isTrue);
    expect(old.toMap(), isNot(contains('coveredFormDraft')));
    expect(OutdoorTrack.fromMap(old.toMap()).toMap(), old.toMap());
    const form = OutdoorCoveredForm(
      '63',
      'On a footbridge',
      'Gate 2',
      OutdoorCoveredAction.right,
    );
    final track = old.withUnverifiedForm(form);
    final first = await open();
    final saved = await first.save('unsigned-words', 'Not a landmark', track);
    expect(saved.published, false);
    final clean = await open();
    final actual = await clean.read((await clean.list()).routes.single);
    final reopened = actual.document.outdoor!;
    expect(reopened.coveredFormDraft!.toMap(), form.toMap());
    expect(reopened.coveredPassages, isEmpty);
    expect(actual.document.views, isEmpty);
    expect(reopened.replayable, false);
    expect(reopened.draftReason, old.draftReason);
    expect(OutdoorRecorder.canResumeDraft(reopened), true);
    expect(
      OutdoorRecorder.fromDraft(reopened)
          .finish(Duration.zero)
          .coveredFormDraft,
      isNull,
    );
    expect(() => cornerRoute().withUnverifiedForm(form), throwsFormatException);
    final partial = OutdoorTrack(
      segments: cornerRoute().segments,
      marks: [],
      speeds: [],
      elapsed: elapsed(15),
      hasGap: true,
      atCapacity: false,
    );
    expect(partial.partiallyReplayable, true);
    expect(() => partial.withUnverifiedForm(form), throwsFormatException);
    expect(
      () => OutdoorCoveredForm.fromMap({...form.toMap(), 'confirmed': true}),
      throwsFormatException,
    );
    expect(
      () => OutdoorCoveredForm.fromMap({...form.toMap(), 'action': 'exit'}),
      throwsFormatException,
    );
    expect(
      () => OutdoorCoveredForm.fromMap({...form.toMap(), 'name': 'X' * 999}),
      throwsFormatException,
    );
  });
  for (final english in [true, false]) {
    testWidgets(
      'storage not ready: no location, no camera, retry the same page ($english)',
      (t) async {
        captureRecordingMap();
        final location = TestLocation();
        addTearDown(location.events.close);
        final hold = Completer<void>();
        var calls = 0;
        final settings = AppSettings.memory(
          language: english ? AppLanguage.english : AppLanguage.chinese,
        );
        addTearDown(settings.dispose);
        await t.pumpWidget(
          MaterialApp(
            theme: await g15CaptureTheme(t),
            home: OutdoorRecordingPage(
              settings: settings,
              location: location,
              speaker: RecordingSpeaker(),
              checkStorage: () async {
                if (++calls == 1) {
                  await hold.future;
                  throw const RouteStoreFailure(RouteProblem.keyUnavailable);
                }
              },
            ),
          ),
        );
        await t.pump();
        expect(location.starts, 0);
        expect(
          find.bySemanticsLabel(english ? 'Record covered passage' : '錄製有蓋路段'),
          findsNothing,
        );
        hold.complete();
        await t.pump();
        await t.pump();
        final error = find.textContaining(
          english ? 'Protected route storage' : '未能開啟受保護的路線儲存',
        );
        expect(error, findsOneWidget);
        expect(t.getSemantics(error).flagsCollection.isLiveRegion, true);
        await captureG15(t, 'g64-d1-preflight-${english ? "en" : "zh"}');
        final retry = find.text(english ? 'Check storage again' : '重新檢查儲存');
        await t.tap(retry);
        await t.pump();
        await t.pump();
        expect(calls, 2);
        expect(location.starts, 1);
        expect(
          find.bySemanticsLabel(english ? 'Record covered passage' : '錄製有蓋路段'),
          findsOneWidget,
        );
        await t.pumpWidget(const SizedBox());
        await t.pump();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
