import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';

import 'navigation_test.dart' as gps;
import 'support/g15_capture.dart';

final _epoch = DateTime.utc(2030);

class _RouteService extends gps.Services {
  _RouteService(this.path);
  final WalkingRoute path;
  @override
  Future<WalkingRoute> calculate(Coordinate origin, Place destination) async {
    calculations++;
    return path;
  }
}

WalkingRoute _doubleCorner([String entering = '左轉第二街']) => WalkingRoute(
  provider: MapProvider.apple,
  id: 'two-corners',
  polyline: [gps.point(0), gps.point(20), gps.point(20, 40), gps.point(60, 40)],
  steps: [
    RouteStep(instructions: '沿第一街前進', polyline: [gps.point(0), gps.point(20)]),
    RouteStep(
      instructions: entering,
      polyline: [gps.point(20), gps.point(20, 40)],
    ),
    RouteStep(
      instructions: '右轉第三街',
      polyline: [gps.point(20, 40), gps.point(60, 40)],
    ),
  ],
  distance: 100,
  duration: 120,
);

class _Harness {
  _Harness(this.t, this.service, this.cfg);
  final WidgetTester t;
  final _RouteService service;
  final ({bool english, bool large, bool reader, bool announce}) cfg;
  late final nav = NavigationController(
    searchService: service,
    routeService: service,
    location: service,
    store: gps.MemoryStore(),
    clock: () => service.now,
    wallClock: () => _epoch.add(service.now),
  );
  final words = <String>[], ax = <String>[];
  final platform =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final voice = gps.RecordingNavigationSpeaker();
  final nativeCalls = <MethodCall>[];
  Completer<void>? nativeDelay;
  bool delayNextRate = false, delayNextAudio = false;
  bool get realVoice => !cfg.reader;
  AppLanguage get lang =>
      cfg.english ? AppLanguage.english : AppLanguage.chinese;
  List<String> get all => [...voice.words, ...words, ...ax];
  String get card => t.widget<GuideStatus>(find.byType(GuideStatus)).message;

  Future<void> open({bool methodChannelVoice = false}) async {
    final theme = await g15CaptureTheme(t);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = cfg.large
        ? const Size(320, 568)
        : const Size(430, 932);
    addTearDown(t.view.reset);
    platform.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (msg) async {
        if (msg is Map && msg['type'] == 'announce') {
          ax.add(msg['data']['message'] as String);
        }
        return null;
      },
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() {
      platform.setMockDecodedMessageHandler<dynamic>(
        SystemChannels.accessibility,
        null,
      );
      platform.setMockMethodCallHandler(
        const MethodChannel('flutter_tts'),
        null,
      );
      debugDefaultTargetPlatformOverride = null;
    });
    if (methodChannelVoice) {
      platform.setMockMethodCallHandler(const MethodChannel('flutter_tts'), (
        c,
      ) async {
        nativeCalls.add(c);
        if ((c.method == 'setSpeechRate' && delayNextRate) ||
            (c.method == 'setSharedInstance' && delayNextAudio)) {
          delayNextRate = false;
          delayNextAudio = false;
          await (nativeDelay = Completer<void>()).future;
        }
        if (c.method == 'getLanguages') return ['zh-HK', 'en-US'];
        if (c.method == 'speak') {
          words.add(c.arguments as String);
          scheduleMicrotask(() {
            platform.handlePlatformMessage(
              'flutter_tts',
              const StandardMethodCodec().encodeMethodCall(
                const MethodCall('speak.onComplete'),
              ),
              (_) {},
            );
          });
        }
        return 1;
      });
    }
    final settings = AppSettings.memory(language: lang);
    await settings.setNavigationRecognition(false);
    await t.pumpWidget(
      AppLanguageScope(
        language: lang,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(
              textScaler: TextScaler.linear(cfg.large ? 2 : 1),
              accessibleNavigation: cfg.reader,
              supportsAnnounce: cfg.announce,
            ),
            child: child!,
          ),
          home: Scaffold(
            body: NavigationPage(
              settings: settings,
              controller: nav,
              speech: gps.SilentSpeech(),
              speaker: methodChannelVoice ? null : voice,
              mapBuilder: (_, _) => const SizedBox(),
            ),
          ),
        ),
      ),
    );
    final place = Place(
      provider: MapProvider.apple,
      id: 'destination-test',
      name: '測試目的地',
      address: '香港測試位置',
      coordinate: service.path.polyline.last,
    );
    await nav.select(place);
    await t.pumpAndSettle();
    final start = find.byKey(const ValueKey('outdoor-preview-start'));
    await t.ensureVisible(start);
    await t.tap(start);
    await t.pumpAndSettle();
  }

  Future<void> fix(
    double x, [
    double y = 0,
    double accuracy = 3,
    int sec = 1,
  ]) async {
    service.now += Duration(seconds: sec);
    service.stream.add(
      LocationFix(
        coordinate: gps.point(x, y),
        accuracy: accuracy,
        ageSeconds: 0,
        sampledAt: _epoch.add(service.now),
        receivedAt: service.now,
      ),
    );
    await t.pump();
    await t.pumpAndSettle();
  }

  Future<void> travel(
    double x, [
    double y = 0,
    double course = 90,
    double speed = 2,
    int sec = 1,
  ]) async {
    service.now += Duration(seconds: sec);
    service.stream.add(
      LocationFix(
        coordinate: gps.point(x, y),
        accuracy: 3,
        ageSeconds: 0,
        sampledAt: _epoch.add(service.now),
        receivedAt: service.now,
        course: course,
        courseAccuracy: 6,
        speed: speed,
        speedAccuracy: .1,
      ),
    );
    await t.pump();
    await t.pumpAndSettle();
  }

  Future<void> replay() async {
    final repeat = find.bySemanticsLabel(
      cfg.english ? 'Repeat next instruction' : '重聽下一步',
    );
    expect(repeat, findsOneWidget);
    await t.ensureVisible(repeat);
    await t.tap(repeat);
    await t.pumpAndSettle();
  }

  Future<void> close() async {
    if (nativeDelay case final gate? when !gate.isCompleted) gate.complete();
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await service.stream.close();
    debugDefaultTargetPlatformOverride = null;
  }
}

void main() {
  for (final reader in [false, true]) {
    testWidgets(
      'G71-5 actual current UI/replay rejects consumed unknown wording reader=$reader',
      (t) async {
        const old = '向左轉第二街';
        final h = _Harness(t, _RouteService(_doubleCorner(old)), (
          english: false,
          large: false,
          reader: reader,
          announce: true,
        ));
        try {
          await h.open();
          await h.fix(0);
          await h.fix(0);
          expect(h.nav.hasRouteMatch, isTrue);
          expect(h.nav.hasDirection, isFalse);
          for (var x = 2; x <= 20; x += 2) {
            await h.travel(x.toDouble(), 0, 90, 2);
          }
          for (var y = 2; y <= 40; y += 2) {
            await h.travel(20, y.toDouble(), 0, 2);
          }
          for (final x in [22.0, 24.0, 26.0, 28.0, 29.0]) {
            await h.travel(x, 40, 90, 2);
          }
          expect(h.nav.hasDirection, isTrue);
          expect(h.nav.progress!.stepIndex, 2);
          for (final x in [27.0, 25.0, 23.0, 22.0]) {
            await h.travel(x, 40, 270, 2);
          }
          await h.fix(22, 40, 50);
          expect(h.nav.hasDirection, isFalse);
          final base = h.all.length;
          await h.fix(20, 23, 3, 8);
          expect(h.nav.hasDirection, isFalse);
          await h.fix(20, 23);
          await h.fix(20, 23);
          expect(h.nav.hasRouteMatch, isTrue);
          expect(h.nav.hasDirection, isFalse);
          await h.travel(20, 21, 180, 2);
          await h.travel(20, 22, 0, 1);
          await h.travel(20, 23, 0, 1);
          expect(h.nav.hasDirection, isTrue);
          expect(h.nav.progress!.stepIndex, 1);
          final card = h.card;
          final arrow = t.widget<GuideStatus>(find.byType(GuideStatus)).icon;
          final before = h.all.length;
          await h.replay();
          final replay = h.all.skip(before).toList();
          debugPrint(
            'G71-5 UI recovery card=$card arrow=${arrow.codePoint} replay=$replay auto=${h.all.skip(base).toList()}',
          );
          expect(card, isNot(contains(old)));
          expect(arrow, isNot(Icons.turn_left_rounded));
          expect(h.all.skip(base).where((line) => line.contains(old)), isEmpty);
          expect(replay, isNotEmpty);
          for (var y = 25; y <= 39; y += 2) {
            await h.travel(20, y.toDouble(), 0, 2);
          }
          expect(h.card, contains('右轉第三街'));
          expect(
            t.widget<GuideStatus>(find.byType(GuideStatus)).icon,
            Icons.turn_right_rounded,
          );
        } finally {
          await h.close();
        }
      },
    );
  }
  for (final cfg in [
    (english: false, large: false, reader: false, announce: true),
    (english: true, large: true, reader: true, announce: true),
    (english: false, large: false, reader: true, announce: false),
    (english: true, large: false, reader: false, announce: true),
    (english: false, large: true, reader: false, announce: true),
  ]) {
    final name =
        '${cfg.english ? "en" : "zh"}-${cfg.large ? "large" : "normal"}-${cfg.reader ? (cfg.announce ? "ax" : "live") : "tts"}';
    testWidgets(
      'G70 second corner reverse; old left must never publish, fresh right restored: $name',
      (t) async {
        final h = _Harness(t, _RouteService(_doubleCorner()), cfg);
        await h.open();
        await h.fix(0);
        await h.fix(0);
        expect(h.nav.hasRouteMatch, isTrue);
        expect(h.nav.hasDirection, isFalse);
        for (var x = 2; x <= 20; x += 2) {
          await h.travel(x.toDouble(), 0, 90, 2);
        }
        for (var y = 2; y <= 40; y += 2) {
          await h.travel(20, y.toDouble(), 0, 2);
        }
        for (final x in [22.0, 24.0, 26.0, 28.0, 29.0]) {
          await h.travel(x, 40, 90, 2);
        }
        expect(h.nav.hasDirection, isTrue);
        expect(h.nav.progress!.stepIndex, 2);
        await h.fix(20, 35, 50);
        expect(h.nav.hasDirection, isFalse);
        final n = h.all.length;
        await h.fix(20, 35, 3, 8);
        expect(h.nav.hasDirection, isFalse);
        await h.fix(20, 35);
        expect(h.nav.hasRouteMatch, isTrue);
        expect(h.nav.hasDirection, isFalse);
        await h.travel(20, 33, 180, 2);
        await h.travel(20, 34, 0, 1);
        await h.travel(20, 35, 0, 1);
        final restored = h.card;
        final restoredArrow = t
            .widget<GuideStatus>(find.byType(GuideStatus))
            .icon;
        if (cfg.reader && !cfg.announce) {
          expect(
            t.getSemantics(find.text(restored)).flagsCollection.isLiveRegion,
            isTrue,
          );
        }
        await captureG15(t, 'g70-corner-$name');
        expect(h.nav.hasDirection, isTrue);
        expect(h.nav.progress!.stepIndex, 1);
        expect(h.nav.progress!.nextDistance, closeTo(5, 1));
        expect(h.nav.progress!.remaining, closeTo(45, 1));
        final beforeReplay = h.all.length;
        await h.replay();
        final replayOut = h.all.skip(beforeReplay).toList();
        await h.travel(20, 36, 0, 1); // A new valid northbound metre.
        final third = h.card;
        final thirdArrow = t.widget<GuideStatus>(find.byType(GuideStatus)).icon;
        debugPrint(
          'G70 TURN $name restored=$restored arrow=${restoredArrow.codePoint} third=$third arrow=${thirdArrow.codePoint} replay=$replayOut RECOVERY=${h.all.skip(n)}',
        );
        await h.close();
        // The old first turn is forbidden from automatic/replay channels.
        expect(restored, contains('右轉第三街'));
        expect(third, contains('右轉第三街'));
        expect(restoredArrow, Icons.turn_right_rounded);
        expect(thirdArrow, Icons.turn_right_rounded);
        expect(h.all.skip(n).where((line) => line.contains('左轉第二街')), isEmpty);
        if (!cfg.reader || cfg.announce) {
          expect(
            replayOut.any(
              (line) => line.contains('右轉第三街') && line.contains('5'),
            ),
            isTrue,
          );
        }
      },
    );
  }
  for (final stage in ['none', 'voice-preparation', 'audio-session']) {
    final delay = stage != 'none';
    testWidgets(
      'G70 automatic turn $stage with one fresh 1m GPS change speaks each true turn once',
      (t) async {
        final h = _Harness(t, _RouteService(gps.route()), (
          english: false,
          large: false,
          reader: false,
          announce: true,
        ));
        await h.open(methodChannelVoice: true);
        await h.fix(0);
        await h.fix(0);
        expect(h.nav.hasRouteMatch, isTrue);
        expect(h.nav.hasDirection, isFalse);
        final base = h.words.length;
        // Exact generated metre advance: standard first cue at 49m,
        // near cue at 13m (two independent matched samples).
        var releases = 0;
        for (var x = 1; x <= 99; x++) {
          if (delay && (x == 51 || x == 87)) {
            h.delayNextRate = stage == 'voice-preparation';
            h.delayNextAudio = stage == 'audio-session';
          }
          await h.travel(x.toDouble(), 0, 90, 1);
          if (h.nativeDelay case final pending? when !pending.isCompleted) {
            if (x != 51 && x != 87) {
              pending.complete();
              releases++;
              await t.pumpAndSettle();
            }
          }
        }
        final turns = h.words
            .skip(base)
            .where((w) => w.contains('左轉進入測試路'))
            .toList();
        debugPrint(
          'G70 AUTOMATIC stage=$stage releases=$releases cues=$turns; all=${h.words}',
        );
        if (delay) {
          expect(
            releases,
            2,
            reason: 'both cue preparations delayed until next independent one-metre GPS sample',
          );
        }
        expect(turns, hasLength(2));
        expect(turns.first, contains(delay ? '48' : '49'));
        expect(turns.last, contains(delay ? '12' : '13'));
        await h.close();
      },
    );
  }
  for (final revoke in [
    'bad-GPS',
    'pause',
    'cross-phase-voice',
    'cross-phase-audio',
    'unconfirmed-near',
  ]) {
    testWidgets(
      'G70 unsubmitted turn is revoked by $revoke; only newly authorized output allowed',
      (t) async {
        final h = _Harness(t, _RouteService(gps.route()), (
          english: false,
          large: false,
          reader: false,
          announce: true,
        ));
        await h.open(methodChannelVoice: true);
        await h.fix(0);
        await h.fix(0);
        expect(h.nav.hasRouteMatch, isTrue);
        expect(h.nav.hasDirection, isFalse);
        for (var m = 1; m <= 50; m++) {
          await h.travel(m.toDouble(), 0, 90, 1);
        }
        h.delayNextRate = revoke == 'cross-phase-voice';
        h.delayNextAudio = !h.delayNextRate;
        final before = h.words.length;
        await h.travel(51, 0, 90, 1);
        final pending = h.nativeDelay;
        expect(
          pending,
          isNotNull,
          reason: 'native audio preparation must be waiting',
        );
        expect(pending!.isCompleted, isFalse);
        if (revoke == 'bad-GPS') {
          await h.fix(52, 0, 50);
          expect(h.nav.hasDirection, isFalse);
          pending.complete();
          await t.pumpAndSettle();
          expect(
            h.words.skip(before).any((w) => w.contains('左轉進入測試路')),
            isFalse,
          );
          await h.fix(52);
          await h.fix(52);
          expect(h.nav.hasRouteMatch, isTrue);
          expect(h.nav.hasDirection, isFalse);
          await h.travel(53, 0, 90, 1);
          await h.travel(54, 0, 90, 1);
          expect(h.nav.hasDirection, isTrue);
          expect(
            h.words.skip(before).where((w) => w.contains('左轉進入測試路')).single,
            contains('46'),
          );
        } else if (revoke == 'pause') {
          final pause = find.bySemanticsLabel('暫停導航');
          await t.ensureVisible(pause);
          await t.tap(pause);
          await t.pumpAndSettle();
          expect(h.nav.hasDirection, isFalse);
          pending.complete();
          await t.pumpAndSettle();
          expect(
            h.words.skip(before).any((w) => w.contains('左轉進入測試路')),
            isFalse,
          );
        } else if (revoke == 'unconfirmed-near') {
          for (var m = 52; m <= 86; m++) {
            await h.travel(m.toDouble(), 0, 90, 1);
          }
          expect(
            h.nav.progress!.turnPrompt,
            isNull,
            reason: 'Near turn needs two fresh matching observations',
          );
          pending.complete();
          await t.pumpAndSettle();
          expect(
            h.words.skip(before).where((w) => w.contains('左轉進入測試路')),
            isEmpty,
          );
          await h.travel(87, 0, 90, 1);
          expect(
            h.words.skip(before).where((w) => w.contains('左轉進入測試路')).single,
            contains('13'),
          );
        } else {
          // Still waiting when the advance phase has disappeared. Only the
          // newly confirmed near phase may issue its own utterance.
          for (var m = 52; m <= 88; m++) {
            await h.travel(m.toDouble(), 0, 90, 1);
          }
          pending.complete();
          await t.pumpAndSettle();
          final turns = h.words
              .skip(before)
              .where((w) => w.contains('左轉進入測試路'))
              .toList();
          expect(turns, hasLength(1));
          expect(turns.single, contains('13'));
        }
        debugPrint('G70 REVOKE $revoke: ${h.words.skip(before)}');
        await h.close();
      },
    );
  }
}
