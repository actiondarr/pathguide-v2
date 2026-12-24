import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pathguide/route_memory/route_audio_note_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/feedback/feedback_page.dart';
import 'package:pathguide/feedback/feedback_store.dart';
import 'package:pathguide/feedback/feedback_trace.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/flutter_tts_speaker.dart';

import 'encrypted_route_store_test.dart' show MemoryRouteVault;

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 70 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(finder, findsOneWidget);
}

void main() {
  testWidgets('optional microphone denial and cancellation never apply audio', (
    tester,
  ) async {
    final channel = RouteNoteAudio.channel;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'start') throw PlatformException(code: 'permission');
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    var applied = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => RouteAudioNoteDialog(
                  markName: 'Feedback',
                  initial: null,
                  translate: (_, en) => en,
                  apply: (_) {
                    applied = true;
                    return true;
                  },
                ),
              ),
              child: const Text('Add note'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Add note'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start recording'));
    await tester.pumpAndSettle();
    expect(find.text('Allow microphone access in Settings.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(applied, isFalse);
    expect(find.byType(AlertDialog), findsNothing);
  });
  test(
    'opt-in ring keeps the earlier actual utterance, and disabling clears it',
    () async {
      final settings = AppSettings.memory();
      var now = DateTime.utc(2026);
      final trace = FeedbackTrace(settings, 'outdoorReplay', clock: () => now);
      addTearDown(trace.dispose);
      expect(settings.feedbackEnabled, isFalse);
      trace.queue('關閉時');
      expect(trace.snapshot().events, isEmpty);
      await settings.setFeedbackEnabled(true);
      trace.context = {'lat': 22.3, 'lng': 114.1, 'accuracy': 5, 'segment': 2};
      final turn = trace.queue('左轉');
      trace.submitted('左轉', voiceOver: false, ticket: turn);
      trace.playback(TtsPlaybackEvent.started);
      trace.playback(TtsPlaybackEvent.completed);
      final ignored = trace.queue('右轉');
      trace.event('cancelled', {'utterance': ignored, 'text': '右轉'});
      trace.submitted('停低', voiceOver: true);
      now = now.add(const Duration(seconds: 7));
      final draft = trace.snapshot();
      final spoken = draft.events
          .where((event) => event['kind'] == 'started')
          .single;
      expect(spoken['text'], '左轉');
      expect(spoken['segment'], 1);
      expect(spoken.containsKey('lat'), isFalse);
      expect(spoken.containsKey('lng'), isFalse);
      expect(spoken['offsetMs'], -7000);
      expect(
        draft.events
            .where((e) => e['kind'] == 'voiceOverSubmitted')
            .single['text'],
        '停低',
      );
      await settings.setFeedbackEnabled(false);
      expect(trace.snapshot().events, isEmpty);
      expect(draft.events, isNotEmpty);

      await settings.setFeedbackEnabled(true);
      trace.queue('舊提示');
      now = now.add(const Duration(seconds: 46));
      expect(trace.snapshot().events, isEmpty);
    },
  );

  test('camera state refresh is opt-in, immediate, and deduplicated without route cue', () async {
    final settings = AppSettings.memory();
    final trace = FeedbackTrace(settings, 'indoorNavigation');
    addTearDown(trace.dispose);
    trace.cameraState('starting');
    expect(trace.snapshot().events, isEmpty);
    await settings.setFeedbackEnabled(true);
    trace.context = {'state': 'located', 'segment': 2, 'lat': 22.3};
    trace.cameraState('starting');
    trace.cameraState('starting');
    trace.cameraState('freshFrame');
    trace.cameraState('shake');
    expect(trace.snapshot().events.map((e) => e['camera']), [
      'starting',
      'freshFrame',
      'shake',
    ]);
    expect(trace.snapshot().events.every((e) => !e.containsKey('lat')), isTrue);
    await settings.setFeedbackEnabled(false);
    expect(trace.snapshot().events, isEmpty);
  });

  test(
    'anonymous export strips legacy sensitive details and remaps segments',
    () {
      final legacy = FeedbackDraft(
        'private-id',
        'outdoorReplay',
        DateTime.utc(2026),
        [
          {
            'kind': 'location',
            'at': '2026-01-01T00:00:00Z',
            'lat': 22.3,
            'lng': 114.1,
            'text': 'private address',
            'segment': 'private-segment',
            'accuracy': 5,
          },
        ],
        audio: 'private-audio',
        photo: 'private-photo',
        version: '1.12.4+44',
      );
      final exported = anonymousFeedback(legacy);
      expect(exported.toString(), isNot(contains('private')));
      expect(exported.toString(), isNot(contains('22.3')));
      expect(exported.toString(), contains('segment: 1'));
      expect(exported.toString(), contains('offsetMs: 0'));
      expect(exported['version'], '1.12.4+44');
    },
  );

  test('two stores sharing one directory preserve concurrent saves', () async {
    final directory = await Directory.systemTemp.createTemp(
      'pg-feedback-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final vault = MemoryRouteVault();
    final first = await FeedbackStore.open(root: directory, vault: vault);
    final second = await FeedbackStore.open(root: directory, vault: vault);
    FeedbackDraft draft() =>
        FeedbackDraft(feedbackId(), 'outdoorReplay', DateTime.utc(2026), []);
    final a = draft(), b = draft();
    await Future.wait([first.save(a), second.save(b)]);
    expect((await first.list()).map((d) => d.id), [b.id, a.id]);
  });

  test('encrypted draft reopens, unsuccessful delivery keeps it, and retry uses the same ID', () async {
    final directory = await Directory.systemTemp.createTemp(
      'pg-feedback-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final vault = MemoryRouteVault();
    Future<FeedbackStore> open() =>
        FeedbackStore.open(root: directory, vault: vault);
    final draft = FeedbackDraft(
      feedbackId(),
      'outdoorReplay',
      DateTime.utc(2026),
      [
        {'kind': 'started', 'text': 'left at a private location', 'lat': 22.3},
      ],
    );
    final store = await open();
    await store.save(draft);
    final raw = await File('${directory.path}/catalog.enc').readAsBytes();
    expect(String.fromCharCodes(raw), isNot(contains('private location')));
    final reopened = await open();
    expect((await reopened.list()).single.events, draft.events);
    expect(await reopened.send(draft, null), isFalse);
    final calls = <String>[];
    Future<bool> sender(FeedbackDraft item) async {
      calls.add(item.id);
      return calls.length > 1;
    }

    expect(await reopened.send(draft, sender), isFalse);
    expect((await reopened.list()).single.sent, isFalse);
    expect(await reopened.send(draft, sender), isTrue);
    expect(await reopened.send(draft, sender), isTrue);
    expect(calls, [draft.id, draft.id]);
    expect((await reopened.list()).single.sent, isTrue);
    await reopened.delete(draft.id);
    expect(await (await open()).list(), isEmpty);
  });
  testWidgets(
    'VoiceOver gets local-only status, and review and deletion remain available when disabled',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final settings = AppSettings.memory();
      final trace = FeedbackTrace(settings, 'outdoorReplay');
      addTearDown(trace.dispose);
      final vault = MemoryRouteVault();
      late Directory root;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('pg-feedback-widget-');
      });
      addTearDown(() => root.delete(recursive: true));
      Future<FeedbackStore> open() =>
          FeedbackStore.open(root: root, vault: vault);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatedBuilder(
              animation: settings,
              builder: (ctx, _) => Column(
                children: [
                  if (settings.feedbackEnabled)
                    CaptureFeedbackButton(trace: trace, openStore: open),
                  TextButton(
                    onPressed: () => Navigator.push<void>(
                      ctx,
                      MaterialPageRoute(
                        builder: (_) =>
                            FeedbackPage(settings: settings, openStore: open),
                      ),
                    ),
                    child: const Text('待處理回饋'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final capture = find.text('記錄回饋');
      expect(capture, findsNothing);
      await settings.setFeedbackEnabled(true);
      await tester.pump();
      // A location event can leave the ring before the spoken prompt that
      // still holds its coordinates.
      trace.context = {'lat': 22.3, 'lng': 114.1, 'accuracy': 5, 'segment': 2};
      trace.submitted('向左轉', voiceOver: false);
      trace.playback(TtsPlaybackEvent.started);
      trace.playback(TtsPlaybackEvent.completed);
      await tester.pump(const Duration(seconds: 4));
      await tester.tap(capture);
      const saved = '回饋已存喺手機，未送出。';
      await _waitFor(tester, find.text(saved));
      final notice = tester.getSemantics(find.text(saved));
      expect(notice.flagsCollection.isLiveRegion, isTrue);
      expect(notice.label, contains(saved));
      expect(find.byType(AlertDialog), findsNothing);
      await settings.setFeedbackEnabled(false);
      await tester.pump();
      expect(capture, findsNothing);
      await tester.tap(find.text('待處理回饋'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final pending = find.text('只存喺手機，未送出。');
      await _waitFor(tester, pending);
      expect(find.text('待送出'), findsNothing);
      expect(find.textContaining('收件服務未開通'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('只存喺手機，未送出。')), findsOneWidget);
      await tester.tap(pending);
      await tester.pumpAndSettle();
      expect(find.text('向左轉'), findsOneWidget);
      expect(find.text('App 已開始播報'), findsOneWidget);
      expect(find.text('查看定位及路段紀錄'), findsNothing);
      await tester.ensureVisible(find.text('匯出匿名紀錄'));
      await tester.tap(find.text('匯出匿名紀錄'));
      await tester.pumpAndSettle();
      expect(find.text('覆核匿名紀錄'), findsOneWidget);
      expect(find.textContaining('"accuracy": 5'), findsOneWidget);
      expect(find.textContaining('22.3'), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = call.arguments['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.tap(find.text('匯出匿名紀錄'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('複製匿名紀錄'));
      await tester.pumpAndSettle();
      expect(copied, contains('"accuracy": 5'));
      expect(copied, isNot(contains('22.3')));
      expect(copied, isNot(contains('向左轉')));
      expect(find.text('確認送出'), findsNothing);
      expect(find.text('刪除回饋'), findsOneWidget);
      expect(find.textContaining('已送出'), findsNothing);
      expect(pending, findsOneWidget);
      await tester.tap(find.text('刪除回饋'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('確認'));
      await _waitFor(tester, find.text('暫無已保存回饋。'));
      trace.clear();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
    },
  );

  testWidgets(
    'a configured receiver needs confirmation and acknowledges a retry once',
    (tester) async {
      final settings = AppSettings.memory(language: AppLanguage.english);
      await settings.setFeedbackEnabled(true);
      final trace = FeedbackTrace(settings, 'recognition');
      addTearDown(trace.dispose);
      final vault = MemoryRouteVault();
      late Directory root;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('pg-feedback-configured-');
      });
      addTearDown(() => root.delete(recursive: true));
      Future<FeedbackStore> open() =>
          FeedbackStore.open(root: root, vault: vault);
      final deliveries = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CaptureFeedbackButton(trace: trace, openStore: open),
          ),
        ),
      );
      await tester.tap(find.text('Record feedback'));
      await _waitFor(
        tester,
        find.text('Feedback saved on this phone. Not sent.'),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: FeedbackPage(
            settings: settings,
            openStore: open,
            transport: (draft) async {
              deliveries.add(draft.id);
              return deliveries.length == 2;
            },
          ),
        ),
      );
      final pending = find.text('Pending.');
      await _waitFor(tester, pending);
      await tester.tap(pending);
      await tester.pumpAndSettle();
      expect(find.textContaining('Includes location'), findsNothing);
      expect(
        find.textContaining('receiving service is unavailable'),
        findsNothing,
      );
      final send = find.text('Review and send');
      Future<void> review() async {
        await tester.ensureVisible(send);
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(find.text('Send saved events?'), findsOneWidget);
      }

      await review();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(deliveries, isEmpty);
      await review();
      await tester.tap(find.text('Confirm'));
      await _waitFor(tester, find.textContaining('Delivery was not confirmed'));
      await tester.pumpAndSettle();
      expect(pending, findsOneWidget);
      expect(deliveries, hasLength(1));
      await review();
      await tester.tap(find.text('Confirm'));
      await _waitFor(tester, find.text('Sent.'));
      await tester.pumpAndSettle();
      expect(deliveries, [deliveries.first, deliveries.first]);
      expect(send, findsNothing);
      expect(find.text('Delete feedback'), findsOneWidget);
      trace.clear();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
    },
  );
}
