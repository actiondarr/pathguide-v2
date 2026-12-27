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
  bool delayNextStop = false;
  int rejectTurns = 0;
  final refused = <String>[];
  AppLanguage get lang =>
      cfg.english ? AppLanguage.english : AppLanguage.chinese;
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
            (c.method == 'setSharedInstance' && delayNextAudio) ||
            (c.method == 'stop' && delayNextStop)) {
          delayNextRate = false;
          delayNextAudio = false;
          delayNextStop = false;
          await (nativeDelay = Completer<void>()).future;
        }
        if (c.method == 'getLanguages') return ['zh-HK', 'en-US'];
        if (c.method == 'speak') {
          final utterance = c.arguments as String;
          if (utterance.contains('左轉進入測試路') && rejectTurns > 0) {
            rejectTurns--;
            refused.add(utterance);
            return 0;
          }
          words.add(utterance);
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
    double x, {
    double? course,
    int sec = 1,
    double accuracy = 3,
    double speed = 1,
  }) async {
    service.now += Duration(seconds: sec);
    service.stream.add(
      LocationFix(
        coordinate: gps.point(x),
        accuracy: accuracy,
        ageSeconds: 0,
        sampledAt: _epoch.add(service.now),
        receivedAt: service.now,
        course: course,
        courseAccuracy: course == null ? null : 6,
        speed: course == null ? null : speed,
        speedAccuracy: course == null ? null : .1,
      ),
    );
    await t.pump();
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
  for (final delayStage in ['rate', 'audio']) {
    testWidgets(
      'G71-7 literal independent retreat and re-entry before native $delayStage submit',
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
        final cancelled = <String>[];
        for (int x = 1; x <= 99; x++) {
          if (x == 51 || x == 87) {
            h.delayNextRate = delayStage == 'rate';
            h.delayNextAudio = delayStage == 'audio';
          }
          await h.travel(x.toDouble(), course: 90);
          if (x == 51 || x == 87) {
            final pending = h.nativeDelay!;
            expect(pending.isCompleted, isFalse);
            final n = h.words.length;
            await h.travel((x - 3).toDouble(), course: 270, sec: 2, speed: 1.5);
            pending.complete();
            await t.pumpAndSettle();
            cancelled.addAll(
              h.words.skip(n).where((s) => s.contains('左轉進入測試路')),
            );
            for (int m = x - 2; m <= x; m++) {
              await h.travel(m.toDouble(), course: 90);
            }
          }
        }
        final turns = h.words
            .skip(base)
            .where((s) => s.contains('左轉進入測試路'))
            .toList();
        final card = h.card;
        debugPrint(
          'G71-7 RETREAT $delayStage at 99m: card=$card; native turns=$turns; withdrawn=$cancelled',
        );
        await h.close();
        expect(card, contains('1 米'));
        expect(cancelled, isEmpty);
        expect(turns, hasLength(2));
        expect(turns.first, contains('49 米'));
        expect(turns.last, contains('13 米'));
      },
    );
  }

  for (final reader in [false, true]) {
    testWidgets(
      'G71-7 returns before held backend releases; no superseded sound; reader=$reader',
      (t) async {
        final h = _Harness(t, _RouteService(gps.route()), (
          english: false,
          large: false,
          reader: reader,
          announce: true,
        ));
        await h.open(methodChannelVoice: true);
        await h.fix(0);
        await h.fix(0);
        expect(h.nav.hasRouteMatch, isTrue);
        expect(h.nav.hasDirection, isFalse);
        for (int x = 1; x <= 99; x++) {
          if (x == 51 || x == 87) {
            // For VoiceOver delay the command owning the shared output before
            // the accessibility announcement, not the AX acknowledgement after.
            h.delayNextStop = reader;
            h.delayNextRate = !reader;
          }
          await h.travel(x.toDouble(), course: 90);
          if (x == 51 || x == 87) {
            final wait = h.nativeDelay!;
            expect(wait.isCompleted, isFalse);
            await h.travel((x - 3).toDouble(), course: 270, sec: 2, speed: 1.5);
            for (int m = x - 2; m <= x + 1; m++) {
              await h.travel(m.toDouble(), course: 90);
            }
            wait.complete();
            await t.pumpAndSettle();
          }
        }
        final tts = h.words.where((s) => s.contains('左轉進入測試路')).toList();
        final ax = h.ax.where((s) => s.contains('左轉進入測試路')).toList();
        debugPrint('G71-7 late release: reader=$reader TTS=$tts AX=$ax');
        await h.close();
        final chosen = reader ? ax : tts;
        expect(reader ? tts : ax, isEmpty);
        expect(chosen, hasLength(2));
        expect(chosen.first, contains(reader ? '48 米' : '49 米'));
        expect(chosen.last, contains(reader ? '12 米' : '13 米'));
      },
    );
  }
  for (final reject in [1, 100]) {
    testWidgets(
      'G71-7 definite native refusal retries on later fix, once per phase: $reject',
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
        h.rejectTurns = reject;
        for (int x = 1; x <= 99; x++) {
          await h.travel(x.toDouble(), course: 90);
        }
        final good = h.words.where((s) => s.contains('左轉進入測試路')).toList();
        debugPrint(
          'G71-7 refused=$reject refusedWords=${h.refused}; accepted=$good',
        );
        await h.close();
        if (reject == 1) {
          expect(h.refused, hasLength(1));
          expect(good, hasLength(2));
          expect(good.first, contains('48 米'));
          expect(good.last, contains('13 米'));
        } else {
          expect(h.refused, hasLength(4));
          expect(good, isEmpty);
        }
      },
    );
  }

  for (final interrupt in ['permission', 'background', 'end']) {
    testWidgets('G71-7 blocks late native audio after $interrupt', (t) async {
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
      for (int x = 1; x <= 50; x++) {
        await h.travel(x.toDouble(), course: 90);
      }
      final base = h.words.length;
      h.delayNextAudio = true;
      await h.travel(51, course: 90);
      final held = h.nativeDelay!;
      expect(held.isCompleted, isFalse);
      if (interrupt == 'permission') {
        h.service.stream.addError(
          PlatformException(code: 'location_permission_changed'),
        );
      } else if (interrupt == 'background') {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      } else {
        final end = find.bySemanticsLabel('結束導航');
        await t.ensureVisible(end);
        await t.tap(end);
        await t.pumpAndSettle();
        final confirm = find.text('確認結束');
        await t.ensureVisible(confirm);
        await t.tap(confirm);
      }
      await t.pumpAndSettle();
      expect(h.nav.hasDirection, isFalse);
      held.complete();
      await t.pumpAndSettle();
      if (interrupt == 'background') {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pumpAndSettle();
      }
      final turns = h.words
          .skip(base)
          .where((w) => w.contains('左轉進入測試路'))
          .toList();
      debugPrint(
        'G71-7 withdrew before submit: $interrupt, stale turns=$turns',
      );
      await h.close();
      expect(turns, isEmpty);
    });
  }

  testWidgets(
    'G71-7 evidence expires while audio is waiting before next controller tick',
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
      for (int x = 1; x <= 50; x++) {
        await h.travel(x.toDouble(), course: 90);
      }
      h.delayNextAudio = true;
      await h.travel(51, course: 90);
      final held = h.nativeDelay!;
      final base = h.words.length;
      h.service.now += const Duration(seconds: 11);
      expect(h.nav.hasDirection, isFalse);
      held.complete();
      await t.pumpAndSettle();
      expect(h.words.skip(base).where((w) => w.contains('左轉進入測試路')), isEmpty);
      await h.fix(52);
      await h.fix(52);
      expect(h.nav.hasRouteMatch, isTrue);
      expect(h.nav.hasDirection, isFalse);
      await h.travel(53, course: 90);
      expect(h.nav.hasDirection, isFalse);
      await h.travel(54, course: 90);
      expect(h.nav.hasDirection, isTrue);
      final turns = h.words
          .skip(base)
          .where((w) => w.contains('左轉進入測試路'))
          .toList();
      debugPrint(
        'G71-7 expired pre-submit without controller event, recovered=$turns',
      );
      await h.close();
      expect(turns, hasLength(1));
      expect(turns.single, contains('46 米'));
    },
  );
}
