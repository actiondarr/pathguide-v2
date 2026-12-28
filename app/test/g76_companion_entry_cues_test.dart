import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/mall/mall_record_page.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_topology_page.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_store.dart';
import 'package:pathguide/route_memory/encrypted_route_store.dart';
import 'package:pathguide/ui/app_shell.dart';

import 'g60_p3_guided_extension_test.dart' show disk;
import 'g60_p4_companion_journey_test.dart' show Journey;
import 'support/g15_capture.dart';
import 'support/g60_guided_fixture.dart';

class _EntryJourney extends Journey {
  _EntryJourney(super.h, this.reader) : super(typeAll: true);
  final bool reader;
  int axTaps = 0;
  @override
  Future<void> press(String zh, String en) async {
    if (!reader) return super.press(zh, en);
    final hit = await control(zh, en);
    // The start-facing segmented button has a deliberately different full
    // spoken label: the side relative to the photographed direction is not
    // the next turn. Match exactly the actual accessible control.
    final label = switch ((zh, en)) {
      ('右', 'Right') => l('拍攝方向右邊', 'Right of the photographed direction'),
      ('直行', 'Straight') => l('直行', 'go straight'),
      _ => l(zh, en),
    };
    // A live verification dialog may legitimately animate its progress
    // indicator behind the controls; never wait for all animations to stop.
    await t.pump(const Duration(milliseconds: 350));
    final target = find.semantics.byPredicate((n) {
      final data = n.getSemanticsData();
      return data.hasAction(ui.SemanticsAction.tap) &&
          (data.label == label ||
              data.label.split('\n').contains(label) ||
              data.tooltip == label);
    });
    final visual = t.getSemantics(hit.finder);
    final chosen = target.evaluate().length == 1
        ? target
        : find.semantics.byPredicate((n) {
            final data = n.getSemanticsData();
            return n.id == visual.id &&
                data.hasAction(ui.SemanticsAction.tap) &&
                (data.label == label ||
                    data.label.split('\n').contains(label) ||
                    data.tooltip == label);
          });
    expect(chosen, findsOneWidget, reason: 'real accessibility action: $label');
    t.semantics.performAction(chosen, ui.SemanticsAction.tap);
    axTaps++;
    h.taps++;
    debugPrint('G76_AX_TAP $label');
    await t.pump(const Duration(milliseconds: 350));
  }
}

Future<_EntryJourney> _home(
  WidgetTester t,
  Size size,
  double scale,
  bool en,
  bool reader, {
  Future<void> Function()? beforeStoreOpen,
}) async {
  t.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(
        accessibleNavigation: reader,
        supportsAnnounce: reader,
      );
  addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final h = G60GuidedHost(
    t,
    english: en,
    compact: scale == 2,
    smallNormal: size.width == 320 && scale == 1,
    mapName: 'G76 synthetic mall',
  );
  await h.setup();
  final j = _EntryJourney(h, reader);
  final outdoor = await disk(
    t,
    () async => OutdoorRouteStore(
      await EncryptedRouteStore.open(
        root: h.root,
        vault: h.vault,
        outdoor: true,
      ),
    ),
  );
  final theme = await g15CaptureTheme(t, measureRealLayout: true);
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: theme,
      debugShowCheckedModeBanner: false,
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(
          textScaler: TextScaler.linear(scale),
          accessibleNavigation: reader,
        ),
        child: AppLanguageScope(language: h.settings.language, child: child!),
      ),
      home: AppShell(
        settings: h.settings,
        navigationMallStore: () async {
          await beforeStoreOpen?.call();
          return h.store;
        },
        recordingMallJournal: () async => h.journal,
        openOutdoorStore: () async => outdoor,
        recordingPreview: (_) => Image.memory(h.grid, fit: BoxFit.cover),
      ),
    ),
  );
  await j.press('路線導航', 'Walking navigation');
  if (find.text(h.l('開始前', 'Before you start')).evaluate().isNotEmpty) {
    await j.press('開始', 'Start');
  }
  await j.press('錄路及管理（同行者）', 'Record & manage routes (companion)');
  await j.press('錄製新路線', 'Record a new route');
  await j.press('錄製商場路線', 'Record a mall route');
  // The asynchronous draft library must return the actual setup dialog.
  await h.wait(find.text(h.l('商場同樓層', 'Mall and floor')));
  return j;
}

Future<void> _start(_EntryJourney j) async {
  await j.enter('商場名稱', 'Mall name', j.h.mapName);
  await j.enter('樓層名稱', 'Floor name', '地下');
  await j.press('開始錄製', 'Start recording');
  await j.h.wait(find.byType(MallRecordPage));
  await j.start('南門');
}

void _contains(_EntryJourney j, String zh, String en) => expect(
  find.textContaining(j.l(zh, en)),
  findsOneWidget,
  reason: j.l(zh, en),
);

void main() {
  // Independent baseline counterexample: no pre-recording teaching, separate
  // from the post-start gate visibility counterexample below.
  testWidgets(
    'G76 first recording setup explains three actions before opening camera',
    (t) async {
      final sem = t.ensureSemantics();
      final j = await _home(t, const Size(430, 932), 1, false, false);
      try {
        expect(j.h.leases, 0);
        _contains(j, '保持手機向前', 'Keep the phone facing forward');
        _contains(j, '去到分叉先企定', 'Stop at a junction');
        _contains(j, '記錄位置後先轉身', 'Turn only after recording the place');
        await j.shot('g76-setup-before-camera');
      } finally {
        sem.dispose();
        await j.h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final size in [const Size(430, 932), const Size(320, 568)]) {
    for (final scale in [1.0, 2.0]) {
      for (final en in [false, true]) {
        for (final reader in [false, true]) {
          final suffix =
              '${size.width.toInt()}x${size.height.toInt()}-${scale.toInt()}x-${en ? 'en' : 'zh'}-${reader ? 'ax' : 'touch'}';
          testWidgets('G76 first start gate choices $suffix', (t) async {
            final sem = t.ensureSemantics();
            final j = await _home(t, size, scale, en, reader);
            final h = j.h;
            const nav = MethodChannel('hk.pathguide/navigation');
            var fixes = 0;
            double accuracy = 25;
            h.native.messenger.setMockMethodCallHandler(nav, (call) async {
              if (call.method == 'currentLocation') {
                fixes++;
                return {
                  'coordinate': {'latitude': 22.31, 'longitude': 114.17},
                  'accuracy': accuracy,
                  'ageSeconds': 0.0,
                  'sampledAtMillis': DateTime.now()
                      .toUtc()
                      .millisecondsSinceEpoch,
                };
              }
              throw PlatformException(code: 'offline_fixture');
            });
            addTearDown(
              () => h.native.messenger.setMockMethodCallHandler(nav, null),
            );
            try {
              await _start(j);
              expect(
                fixes,
                0,
                reason: 'recording a start must not request or attach GPS',
              );
              final before = await h.persisted();
              expect(before.snapshot.map!.gates, isEmpty);
              // The real AppShell path must expose the choices on the recorder,
              // not inside an undiscovered More actions dialog.
              final compact = size.width < 360 || scale > 1;
              if (compact) {
                expect(
                  find.bySemanticsLabel(
                    h.l(
                      '想由室外導航入商場？請喺呢個入口連接戶外位置。',
                      'Want outdoor navigation into this mall? Link the outdoor position at this entrance.',
                    ),
                  ),
                  findsOneWidget,
                );
                expect(
                  find.text(h.l('由戶外入商場？', 'Link outdoors?')).hitTestable(),
                  findsOneWidget,
                );
              } else {
                _contains(
                  j,
                  '想由室外導航入商場',
                  'Want outdoor navigation into this mall',
                );
              }
              final linkLabel = h.l('連接戶外入口', 'Link outdoor entrance');
              final indoorLabel = h.l('只錄室內路線', 'Record indoors only');
              expect(find.bySemanticsLabel(linkLabel), findsOneWidget);
              expect(find.bySemanticsLabel(indoorLabel), findsOneWidget);
              await j.control('連接戶外入口', 'Link outdoor entrance');
              await j.control('只錄室內路線', 'Record indoors only');
              await j.shot('g76-entry-$suffix');
              if (!reader) {
                await j.press('只錄室內路線', 'Record indoors only');
                if (compact) {
                  expect(
                    find.bySemanticsLabel(
                      h.l(
                        '未連接戶外入口。只可由已錄室內起點開始。',
                        'No outdoor entrance linked. Start only at a recorded indoor point.',
                      ),
                    ),
                    findsOneWidget,
                  );
                  expect(
                    find
                        .text(h.l('只可室內開始', 'Indoor starts only.'))
                        .hitTestable(),
                    findsOneWidget,
                  );
                } else {
                  _contains(
                    j,
                    '只可由已錄室內起點開始',
                    'Start only at a recorded indoor point',
                  );
                }
                final indoor = await h.persisted();
                expect(indoor.snapshot.map!.gates, isEmpty);
                expect(indoor.entry.draftId, before.entry.draftId);
                expect(
                  indoor.entry.revision,
                  before.entry.revision,
                  reason:
                      'indoors only does not create evidence or mutate data',
                );
                expect(fixes, 0);
                await j.shot('g76-indoors-only-$suffix');
              } else {
                await j.press('連接戶外入口', 'Link outdoor entrance');
                await h.wait(
                  find.textContaining(
                    h.l('入口定位未夠準確', 'Cannot verify this entrance'),
                  ),
                );
                expect((await h.persisted()).snapshot.map!.gates, isEmpty);
                expect(fixes, 1);
                accuracy = 3;
                await j.press('連接戶外入口', 'Link outdoor entrance');
                await h.wait(find.text(h.l('核實入口 南門', 'Verify entrance 南門')));
                await j.press('取消', 'Cancel');
                expect((await h.persisted()).snapshot.map!.gates, isEmpty);
                expect(fixes, 2);
                await j.press('連接戶外入口', 'Link outdoor entrance');
                await h.wait(find.text(h.l('核實入口 南門', 'Verify entrance 南門')));
                await j.press('確認連接', 'Link entrance');
                await h.wait(
                  find.text(
                    h.l(
                      '已連接戶外入口。路線未儲存。',
                      'Outdoor entrance linked. The route is not saved yet.',
                    ),
                  ),
                );
                final linked = await h.persisted();
                expect(linked.entry.draftId, before.entry.draftId);
                expect(linked.entry.revision, before.entry.revision + 1);
                expect(linked.snapshot.map!.gates.values.single.accuracy, 3);
                expect(fixes, 3);
                await j.shot('g76-linked-$suffix');
              }
              // The optional reminder must not force a link to start recording.
              await j.press('直行', 'Straight');
              h.alternate = true;
              await h.wait(
                find.textContaining(h.l('已暫存 2 張', '2 photos held')),
              );
              final draft = t
                  .widget<MallRecordPage>(find.byType(MallRecordPage))
                  .recording;
              expect(
                draft.segmentCount,
                0,
                reason: 'unreviewed candidate photos do not create a route',
              );
              await h.expectNoPublished();
              expect(h.cloud, isEmpty);
              debugPrint(
                'G76_ENTRY_MATRIX $suffix taps=${h.taps} ax=${j.axTaps} input=${h.inputs} gps=$fixes cloud=0',
              );
            } finally {
              sem.dispose();
              await h.close();
            }
          }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
        }
      }
    }
  }

  for (final en in [false, true]) {
    testWidgets(
      'G76 real junction, door, review and authenticated save from the unfinished-draft entry ($en)',
      (t) async {
        final sem = t.ensureSemantics();
        var pauseNextOpen = false;
        final reopening = Completer<void>(), release = Completer<void>();
        final j = await _home(
          t,
          en ? const Size(320, 568) : const Size(430, 932),
          en ? 2 : 1,
          en,
          false,
          beforeStoreOpen: () async {
            if (!pauseNextOpen) return;
            pauseNextOpen = false;
            reopening.complete();
            await release.future;
          },
        );
        final h = j.h;
        try {
          await _start(j);
          await j.press('只錄室內路線', 'Record indoors only');
          await j.press('直行', 'Straight');
          h.alternate = true;
          await h.wait(find.textContaining(h.l('已暫存 2 張', '2 photos held')));
          await j.press('已到分叉或固定地標', 'At the junction or landmark');
          _contains(j, '企定，暫時唔好轉身', 'Stop. Do not turn yet.');
          _contains(j, '確認前唔好轉身', 'Keep facing the way you approached');
          await j.shot('g76-junction-stop-${j.locale}');
          h.ocr = ['藍色柱'];
          h.alternate = false;
          await j.press('使用所選相片', 'Use selected photos');
          await j.enter('位置名稱', 'Position name', '藍色柱');
          await j.press('確認記低', 'Confirm and record');
          await h.wait(find.text(h.l('已記低 藍色柱', 'Recorded 藍色柱')));
          final afterJunction = await h.persisted();
          final oldEdge = afterJunction.snapshot.map!.segments.values.single;
          expect(oldEdge.approachViewId, isNot(oldEdge.endViewId));
          await j.press('右轉', 'Turn right');
          h.alternate = true;
          await h.wait(find.textContaining(h.l('已暫存 2 張', '2 photos held')));
          expect(
            find.bySemanticsLabel(
              h.l(
                '已選下一段右轉。請轉向右邊通道，鏡頭向前再繼續。',
                'Right selected. Face the right passage, then continue with the camera forward.',
              ),
            ),
            findsOneWidget,
          );
          final turning = find.text(
            h.l('已選下一段右轉。請轉向右邊通道，鏡頭向前再繼續。', 'Face right.'),
          );
          expect(turning.hitTestable(), findsOneWidget);
          await j.shot('g76-next-turn-${j.locale}');
          await j.press('已到店門', 'At the shop entrance');
          _contains(j, '企定，暫時唔好轉身', 'Stop. Do not turn yet.');
          h.ocr = ['測試Cafe'];
          h.alternate = false;
          await j.press('使用所選相片', 'Use selected photos');
          await j.enter('目的地名稱', 'Destination name', '測試Cafe');
          _contains(j, '店門喺你邊一邊', 'Which side is the actual door on');
          for (final label in [
            h.l('確認目的地，入口：左邊', 'Confirm destination, entrance: on your left'),
            h.l(
              '確認目的地，入口：正前方',
              'Confirm destination, entrance: straight ahead',
            ),
            h.l('確認目的地，入口：右邊', 'Confirm destination, entrance: on your right'),
          ]) {
            expect(find.bySemanticsLabel(label), findsOneWidget);
          }
          await j.shot('g76-door-side-${j.locale}');
          await j.press(
            '確認目的地，入口：右邊',
            'Confirm destination, entrance: on your right',
          );
          await h.wait(
            find.text(h.l('已記錄目的地：測試Cafe', 'Destination recorded: 測試Cafe')),
          );
          _contains(j, '可檢查同儲存路線', 'Check and save the route');
          final before = await h.persisted();
          final graph = before.snapshot.map!;
          expect(graph.segments.length, 2);
          expect(graph.gates, isEmpty);
          expect(graph.turns.values, contains(MallDirection.right));
          expect(
            graph.shops.values.single.entrances.values.single,
            MallSide.right,
          );
          expect(
            graph.segments[oldEdge.id]!.endViewId,
            oldEdge.endViewId,
            reason: 'turning cannot replace the stored arrival photo',
          );
          await t.pageBack();
          h.taps++;
          await t.pump(const Duration(milliseconds: 350));
          await j.press('保留錄路進度並離開', 'Keep progress and leave');
          await h.wait(
            find.text(
              h.l(
                '繼續智能錄路草稿：${h.mapName}',
                'Resume guided recording: ${h.mapName}',
              ),
            ),
          );
          await h.expectNoPublished();
          await t.pageBack();
          await t.pumpAndSettle();
          await t.pageBack();
          await t.pumpAndSettle();
          await j.press('錄路及管理（同行者）', 'Record & manage routes (companion)');
          await j.press('繼續未完成錄製', 'Resume unfinished recording');
          await h.wait(find.text(h.l('未完成錄路', 'Unfinished recordings')));
          await j.press(
            '繼續智能錄路草稿：${h.mapName}',
            'Resume guided recording: ${h.mapName}',
          );
          await h.wait(find.byType(MallRecordPage));
          expect((await h.persisted()).entry.draftId, before.entry.draftId);
          await h.expectNoPublished();
          await j.press('完成錄製，檢查路線', 'Finish recording and review route');
          await h.wait(find.byType(MallTopologyPage));
          _contains(j, '今次錄路摘要', 'Recording summary');
          _contains(
            j,
            '已錄起點：1 個。已連接戶外入口：0 個',
            'Recorded starts: 1. Linked outdoor entrances: 0',
          );
          _contains(j, '沿途地標位置：1 個', 'Recorded landmark locations: 1');
          _contains(j, '已錄轉彎：1 次', 'Recorded turns: 1');
          _contains(j, '實際試行：尚未有實地試行證據', 'Field walk: not established');
          await j.shot('g76-summary-${j.locale}');
          await j.press('查看未完成部分', 'Review unfinished recordings');
          await h.wait(find.text(h.l('未完成部分', 'Unfinished recordings')));
          expect(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.textContaining(
                h.l('已核對回程：0/1', 'Return data checked: 0/1'),
              ),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text(h.l('試行已錄路線', 'Walk-test a recorded route')),
            ),
            findsNothing,
          );
          await j.shot('g76-unfinished-summary-${j.locale}');
          await j.press('返回', 'Back');
          await j.press('返回補錄', 'Return to add recordings');
          final camera = find.bySemanticsLabel(
            h.l('開啟錄路相機', 'Start recording camera'),
          );
          await h.wait(camera);
          await t.pumpAndSettle();
          expect(find.byType(MallTopologyPage), findsNothing);
          expect(ModalRoute.of(camera.evaluate().single)?.isCurrent, true);

          await h.expectNoPublished();
          await j.press('完成錄製，檢查路線', 'Finish recording and review route');
          await h.wait(find.byType(MallTopologyPage));
          pauseNextOpen = true;
          await j.press('儲存路線', 'Save route');
          // Reopening the actual encrypted catalogue after a successful save
          // can be slow. Before it can be checked, show progress, never a
          // confirmed receipt. A disk check is only additional evidence.
          for (var n = 0; n < 1500 && !reopening.isCompleted; n++) {
            await t.pump(const Duration(milliseconds: 16));
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 2)),
            );
          }
          expect(reopening.isCompleted, isTrue);
          // Wait out the actual pop transition, not the ongoing loading spinner.
          for (
            var n = 0;
            n < 150 && find.byType(MallRecordPage).evaluate().isNotEmpty;
            n++
          ) {
            await t.pump(const Duration(milliseconds: 16));
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 2)),
            );
          }
          expect(find.byType(MallRecordPage), findsNothing);
          expect(find.byType(CircularProgressIndicator), findsOneWidget);
          expect(
            find.byKey(const ValueKey('mall-after-publication')),
            findsNothing,
          );
          final checking = h.l(
            '正在核對儲存結果，唔好重複儲存。',
            'Checking the save result. Do not save again.',
          );
          expect((await disk(t, h.store.list)).single.id, graph.id);
          await j.shot('g76-delayed-save-recheck-${j.locale}');
          expect(find.text(checking).hitTestable(), findsOneWidget);
          expect(find.bySemanticsLabel(checking), findsOneWidget);
          release.complete();
          await t.pump();
          // Receipt must survive the unfinished-list filter and must come from
          // an actually saved/authenticated current version, not a UI flag.
          await h.wait(find.byKey(const ValueKey('mall-after-publication')));
          expect(find.byType(MallRecordPage), findsNothing);
          _contains(
            j,
            '路線已儲存。建議由另一位組員試行一次',
            'Route saved. Ask another team member to walk-test it',
          );
          expect(
            find.text(h.l('未完成錄路', 'Unfinished recordings')),
            findsOneWidget,
          );
          expect(
            find.text(h.l('試行已錄路線', 'Walk-test a recorded route')),
            findsOneWidget,
          );
          expect(
            find.text(
              h.l(
                '檢查去程、回程同未完成位置',
                'Review outbound, return and unfinished recordings',
              ),
            ),
            findsOneWidget,
          );
          final entries = await disk(t, h.store.list);
          expect(entries.single.id, graph.id);
          expect(entries.single.activeVersion, 1);
          expect(entries.single.versions, [1]);
          final saved = await disk(t, () => h.store.readCurrent(graph.id));
          expect(saved.map.segments.keys, graph.segments.keys);
          expect(saved.map.shops.keys, graph.shops.keys);
          expect(await disk(t, h.journal.list), isEmpty);
          expect(h.cloud, isEmpty);
          await j.shot('g76-resumed-saved-receipt-${j.locale}');
          debugPrint(
            'G76_RESUMED_SAVE ${j.locale} map=${saved.map.id} version=${saved.version} revision=${saved.revision} passages=${saved.map.segments.length} shops=${saved.map.shops.length} cloud=0',
          );
        } finally {
          if (!release.isCompleted) release.complete();
          sem.dispose();
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
