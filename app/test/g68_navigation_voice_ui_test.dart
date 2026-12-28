import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';
import 'package:pathguide/tts/flutter_tts_speaker.dart';
import 'package:pathguide/vision/vision_source.dart';
import 'package:pathguide/vision/detection.dart';

import 'navigation_test.dart' as gps;
import 'recognition_session_test.dart' show Camera;
import 'support/g15_capture.dart';

// Only generated metre-scale locations. Never read real location or call MapKit.
final _epoch = DateTime.utc(2030, 1, 1);

class _Stream extends gps.Services {
  LocationFix sample(
    int second, {
    double north = 0,
    double east = 0,
    int? sampled,
    double accuracy = 13,
    double? course,
    double speed = 1,
  }) {
    final receipt = Duration(seconds: second);
    final source = Duration(seconds: sampled ?? second);
    return LocationFix(
      coordinate: gps.point(east, north),
      accuracy: accuracy,
      receivedAt: receipt,
      sampledAt: _epoch.add(source),
      ageSeconds: (receipt - source).inMilliseconds / 1000,
      course: course,
      courseAccuracy: course == null ? null : 6,
      speed: course == null ? 0 : speed,
      speedAccuracy: course == null ? null : .1,
    );
  }

  @override
  Future<LocationFix> current() async => sample(now.inSeconds);
  void observation(
    int second, {
    int? sampled,
    double north = 0,
    double east = 0,
    double accuracy = 13,
    double? course,
    double speed = 1,
  }) {
    now = Duration(seconds: second);
    stream.add(
      sample(
        second,
        sampled: sampled,
        north: north,
        east: east,
        accuracy: accuracy,
        course: course,
        speed: speed,
      ),
    );
  }
}

// Exercises the real native-speaker branch without using an audio platform.
class _DelayedNative extends FlutterTtsSpeaker {
  final words = <String>[];
  Completer<void>? hold;
  int starts = 0, stopCount = 0;
  @override
  Future<void> setSpeechRate(double value) async {}
  @override
  Future<void> setAppLanguage(AppLanguage value) async {}
  @override
  Future<String?> initialize() async {
    starts++;
    final wait = hold;
    if (wait != null) await wait.future;
    return 'yue-HK';
  }

  @override
  String? get resolvedLanguage => 'yue-HK';
  @override
  bool get isCantonese => true;
  @override
  Future<void> speak(String text) async {
    words.add(text);
  }

  @override
  Future<void> speakIfCurrent(
    String text, {
    required bool Function() isCurrent,
    VoidCallback? onSubmit,
  }) async {
    if (isCurrent()) {
      onSubmit?.call();
      await speak(text);
    }
  }

  @override
  Future<void> speakLatestIfCurrent(
    String? Function() latestText, {
    required bool Function() isCurrent,
    void Function(String)? onSubmit,
  }) async {
    if (!isCurrent()) return;
    final text = latestText();
    if (text == null || !isCurrent()) return;
    onSubmit?.call(text);
    await speak(text);
  }

  @override
  Future<void> stop() async {
    stopCount++;
  }
}

class _Voice extends gps.RecordingNavigationSpeaker {
  int stops = 0;
  bool delayNextStop = false;
  Completer<void>? waiting;
  @override
  Future<void> stop() async {
    stops++;
    if (delayNextStop) {
      delayNextStop = false;
      await (waiting = Completer<void>()).future;
    }
  }
}

void main() {
  testWidgets(
    'G69 R12 persistent 25m explains why guidance stopped without repeating every second',
    (t) async {
      final svc = _Stream(), voice = _Voice();
      final nav = NavigationController(
        searchService: svc,
        routeService: svc,
        location: svc,
        store: gps.MemoryStore(),
        clock: () => svc.now,
        wallClock: () => _epoch.add(svc.now),
      );
      final settings = AppSettings.memory();
      await settings.setNavigationRecognition(false);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NavigationPage(
              settings: settings,
              controller: nav,
              speech: gps.SilentSpeech(),
              speaker: voice,
              mapBuilder: (_, _) => const SizedBox(),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await nav.select(gps.place());
      await t.pumpAndSettle();
      final start = find.byKey(const ValueKey('outdoor-preview-start'));
      await t.ensureVisible(start);
      await t.tap(start);
      await t.pumpAndSettle();
      final before = voice.words.length;
      for (var sec = 1; sec <= 31; sec++) {
        svc.observation(sec, accuracy: 25);
        await t.pump(const Duration(seconds: 1));
      }
      expect(nav.hasDirection, isFalse);
      final spoken = voice.words.skip(before).where((w) => w.contains('誤差'));
      expect(spoken, isNotEmpty);
      expect(spoken.length, lessThanOrEqualTo(2));
      expect(voice.words.skip(before).where((w) => w.contains('左轉')), isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await svc.stream.close();
    },
  );
  for (final moved in [true, false]) {
    testWidgets(
      moved ? 'G69 R08 a fresh 11m position revokes the queued 44m replay' : 'G68 replay expires DURING native voice preparation, before the next GPS tick: no obsolete words submitted',
      (t) async {
        final svc = _Stream(), voice = _DelayedNative();
        final nav = NavigationController(
          searchService: svc,
          routeService: svc,
          location: svc,
          store: gps.MemoryStore(),
          clock: () => svc.now,
          wallClock: () => _epoch.add(svc.now),
        );
        final settings = AppSettings.memory();
        await settings.setNavigationRecognition(false);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(430, 932);
        addTearDown(t.view.reset);
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NavigationPage(
                settings: settings,
                controller: nav,
                speech: gps.SilentSpeech(),
                speaker: voice,
                mapBuilder: (_, _) => const SizedBox(),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await nav.select(gps.place());
        await t.pumpAndSettle();
        final start = find.byKey(const ValueKey('outdoor-preview-start'));
        await t.ensureVisible(start);
        await t.tap(start);
        await t.pumpAndSettle();
        svc.observation(1);
        await t.pump();
        svc.observation(2);
        await t.pumpAndSettle();
        expect(nav.hasRouteMatch, isTrue);
        expect(nav.hasDirection, isFalse);
        svc.observation(3, east: 1, course: 90);
        await t.pumpAndSettle();
        svc.observation(4, east: 2, course: 90);
        await t.pumpAndSettle();
        expect(nav.hasDirection, isTrue);
        expect(voice.words.any((m) => m.contains('測試街')), isTrue);
        if (moved) {
          var sec = 3;
          // Establish 44m at a plausible walking pace; the G70 route bound
          // must not be bypassed merely to reproduce an old audio race.
          for (final east in [16.0, 36.0, 56.0]) {
            svc.observation(
              2 + (sec++ - 2) * 7,
              east: east,
              accuracy: 3,
              course: 90,
              speed: east == 16 ? 2.8 : 20 / 7,
            );
            await t.pumpAndSettle();
          }
          expect(nav.nextInstruction(), contains('44'));
        }
        final repeat = find.bySemanticsLabel('重聽下一步');
        expect(repeat, findsOneWidget);
        final sent = List.of(voice.words), starts = voice.starts;
        final waiting = voice.hold = Completer<void>();
        await t.ensureVisible(repeat);
        await t.tap(repeat);
        await t.pump();
        await t.pump();
        expect(voice.starts, greaterThan(starts));
        // No controller notification and no timer tick while native initialization
        // is outstanding. The last publishing check must still reject this cue.
        if (moved) {
          svc.observation(30, east: 74, accuracy: 3, course: 90, speed: 18 / 7);
          await t.pump();
          svc.observation(35, east: 89, accuracy: 3, course: 90, speed: 3);
          await t.pump();
          expect(nav.hasDirection, isTrue);
          expect(nav.progress!.nextDistance.round(), 11);
        } else {
          svc.now = const Duration(seconds: 16);
          expect(nav.hasDirection, isFalse);
        }
        waiting.complete();
        await t.pump();
        if (moved) {
          expect(
            voice.words.skip(sent.length).where((m) => m.contains('44')),
            isEmpty,
          );
        } else {
          expect(voice.words, sent);
        }
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        await svc.stream.close();
      },
    );
  }
  testWidgets(
    'G68 real navigation surface: automatic replan revokes an in-flight cue and holds the replacement until newly matched',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final svc = _Stream(),
          voice = _Voice(),
          camera = Camera()
            ..ready.complete(
              const VisionSourceStatus(ok: true, message: 'fixture'),
            );
      var opens = 0;
      final nav = NavigationController(
        searchService: svc,
        routeService: svc,
        location: svc,
        store: gps.MemoryStore(),
        clock: () => svc.now,
        wallClock: () => _epoch.add(svc.now),
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NavigationPage(
              settings: AppSettings.memory(),
              controller: nav,
              speech: gps.SilentSpeech(),
              speaker: voice,
              visionFactory: () {
                opens++;
                return camera;
              },
              mapBuilder: (_, _) => const SizedBox(),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await nav.select(gps.place());
      await t.pumpAndSettle();
      final start = find.byKey(const ValueKey('outdoor-preview-start'));
      await t.ensureVisible(start);
      await t.tap(start);
      await t.pumpAndSettle();
      svc.observation(1);
      await t.pump();
      svc.observation(2);
      await t.pumpAndSettle();
      expect(nav.hasRouteMatch, isTrue);
      expect(nav.hasDirection, isFalse);
      svc.observation(3, east: 1, course: 90);
      await t.pumpAndSettle();
      svc.observation(4, east: 2, course: 90);
      await t.pumpAndSettle();
      expect(nav.hasDirection, isTrue);
      final heard = voice.words.where((m) => m.contains('測試街'));
      expect(heard, isNotEmpty);
      final before = heard.length;
      final calls = svc.calculations;
      final repeat = find.bySemanticsLabel('重聽下一步');
      expect(repeat, findsOneWidget);
      voice.delayNextStop = true;
      await t.ensureVisible(repeat);
      await t.tap(repeat);
      await t.pump();
      expect(voice.waiting, isNotNull);
      svc.routePending = Completer<WalkingRoute>();
      for (final stamp in [5, 10, 15]) {
        svc.observation(stamp, north: 18);
        await t.pump();
      }
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
      expect(nav.hasDirection, isFalse);
      voice.waiting!.complete();
      await t.pump();
      await t.pump();
      expect(
        svc.calculations,
        calls + 1,
        reason:
            'state=${nav.state}; hold=${nav.holdReason}; info=${nav.message}; starts=${svc.starts}, stops=${svc.stops}',
      );
      expect(heard.length, before);
      String card() => t.widget<GuideStatus>(find.byType(GuideStatus)).message;
      expect(card(), isNot(contains('測試街')));
      expect(camera.disposed, 0);
      camera.events.add(
        VisionFrame(
          observedAtMs: DateTime.now().millisecondsSinceEpoch,
          frameWidth: 100,
          frameHeight: 100,
          inferenceMs: 0,
          detections: const [
            Detection(id: 7, score: .95, cx: .2, cy: .5, w: .1, h: .1),
          ],
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
      expect(find.text('物件辨識運作中'), findsOneWidget);
      expect(
        nav.hasDirection,
        isFalse,
        reason: 'New camera evidence is not outdoor positioning evidence.',
      );
      expect(card(), isNot(contains('測試街')));
      svc.routePending!.complete(gps.route());
      await t.pumpAndSettle();
      expect(nav.hasDirection, isFalse);
      expect(heard.length, before);
      expect(card(), isNot(contains('測試街')));
      svc.observation(23);
      await t.pumpAndSettle();
      expect(heard.length, before);
      svc.observation(24);
      await t.pumpAndSettle();
      expect(nav.hasRouteMatch, isTrue);
      expect(nav.hasDirection, isFalse);
      svc.observation(25, east: 1, course: 90);
      await t.pumpAndSettle();
      svc.observation(26, east: 2, course: 90);
      await t.pumpAndSettle();
      expect(nav.hasDirection, isTrue);
      expect(card(), contains('測試街'));
      expect(heard.length, before + 1);
      expect(opens, 1);
      expect(camera.disposed, 0);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await svc.stream.close();
      await camera.events.close();
    },
  );
  for (final scenario in [
    (en: false, compact: false, reader: false, announce: true),
    (en: true, compact: true, reader: true, announce: true),
    (en: false, compact: false, reader: true, announce: false),
    (en: true, compact: false, reader: false, announce: true),
    (en: false, compact: true, reader: false, announce: true),
  ]) {
    final (:en, :compact, :reader, :announce) = scenario;
    final label =
        '${en ? 'en' : 'zh'}-${compact ? 'compact' : 'normal'}-${reader ? (announce ? 'ax' : 'live') : 'tts'}';
    testWidgets(
      'G68 start, withdrawn cue, retry and resume on the actual navigation surface: $label',
      (t) async {
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = compact
            ? const Size(320, 568)
            : const Size(430, 932);
        addTearDown(t.view.reset);
        final lang = en ? AppLanguage.english : AppLanguage.chinese;
        final settings = AppSettings.memory(language: lang);
        final svc = _Stream(),
            voice = _Voice(),
            camera = Camera()
              ..ready.complete(
                const VisionSourceStatus(ok: true, message: 'fixture'),
              );
        var cameraOpens = 0;
        final nav = NavigationController(
          searchService: svc,
          routeService: svc,
          location: svc,
          store: gps.MemoryStore(),
          clock: () => svc.now,
          wallClock: () => _epoch.add(svc.now),
        );
        final ax = <String>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility,
          (msg) async {
            if (msg is Map && msg['type'] == 'announce') {
              ax.add(msg['data']['message'] as String);
            }
            return null;
          },
        );
        addTearDown(
          () => messenger.setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          ),
        );
        await t.pumpWidget(
          AppLanguageScope(
            language: lang,
            child: MaterialApp(
              theme: theme,
              debugShowCheckedModeBanner: false,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  textScaler: TextScaler.linear(compact ? 2 : 1),
                  accessibleNavigation: reader,
                  supportsAnnounce: announce,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: NavigationPage(
                  settings: settings,
                  controller: nav,
                  speech: gps.SilentSpeech(),
                  speaker: voice,
                  visionFactory: () {
                    cameraOpens++;
                    return camera;
                  },
                  mapBuilder: (_, _) => const SizedBox(),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await nav.select(gps.place());
        await t.pumpAndSettle();
        final start = find.byKey(const ValueKey('outdoor-preview-start'));
        // Preview messages are not walking directions. Inspect the task from Start.
        ax.clear();
        voice.words.clear();
        await t.ensureVisible(start);
        await t.tap(start);
        await t.pumpAndSettle();
        String card() =>
            t.widget<GuideStatus>(find.byType(GuideStatus)).message;
        String status() {
          final display = find.byKey(
            const ValueKey('navigation-location-status'),
          );
          return display.evaluate().isEmpty
              ? ''
              : t.widget<Text>(display).data!;
        }

        List<String> cues() => [
          ...voice.words,
          ...ax,
        ].where((s) => s.contains('測試街') || s.contains('測試路')).toList();
        expect(
          card(),
          isNot(contains('測試街')),
          reason: 'Without two independent matched samples no route instruction may appear.',
        );
        expect(
          cues(),
          isEmpty,
          reason: 'No initial direction through TTS or screen reader.',
        );
        final destinationPrefix = en
            ? 'Starting outdoor guidance.'
            : '開始戶外導航，目的地：';
        final selectedName = gps.place().name;
        final waiting = en ? 'Waiting for a new GPS reading' : '等緊新定位';
        List<String> startWords() => [
          ...voice.words,
          ...ax,
        ].where((s) => s.startsWith(destinationPrefix)).toList();
        if (reader && !announce) {
          expect(card(), startsWith(destinationPrefix));
          expect(card(), contains(selectedName));
          expect(card(), contains(waiting));
          expect(
            t.getSemantics(find.text(card())).flagsCollection.isLiveRegion,
            isTrue,
          );
          expect(startWords(), isEmpty);
        } else {
          expect(startWords(), hasLength(1));
          expect(startWords().single, contains(selectedName));
          expect(startWords().single, contains(waiting));
        }
        expect(nav.canConfirmEntrance, isFalse);
        expect(cameraOpens, 1);
        expect(camera.disposed, 0);
        await captureG15(t, 'g68-$label-verify-start');
        svc.observation(1);
        await t.pump();
        expect(cues(), isEmpty);
        svc.observation(2);
        await t.pumpAndSettle();
        expect(nav.hasRouteMatch, isTrue);
        expect(nav.hasDirection, isFalse);
        svc.observation(3, east: 1, course: 90);
        await t.pumpAndSettle();
        svc.observation(4, east: 2, course: 90);
        await t.pumpAndSettle();
        expect(nav.hasDirection, isTrue);
        expect(card(), contains('測試街'));
        if (!reader || announce) {
          expect(cues(), isNotEmpty);
          expect(
            startWords(),
            hasLength(1),
            reason: 'No duplicate destination on matching.',
          );
        } else {
          expect(card(), isNot(startsWith(destinationPrefix)));
        }
        if (reader) expect(voice.words, isEmpty);
        if (reader && !announce) {
          expect(
            ax,
            isEmpty,
            reason: 'Use visible live region instead of unsupported manual announcements.',
          );
          expect(
            t.getSemantics(find.text(card())).flagsCollection.isLiveRegion,
            isTrue,
          );
        }
        await captureG15(t, 'g68-$label-verified');
        final before = cues().length;
        svc.observation(5, north: 18);
        await t.pumpAndSettle();
        expect(nav.hasDirection, isFalse);
        expect(card(), isNot(contains('測試街')));
        expect(status(), contains('13'));
        expect(cameraOpens, 1);
        expect(camera.disposed, 0);
        final repeat = find.bySemanticsLabel(
          en ? 'Repeat current status' : '重聽目前狀態',
        );
        expect(repeat, findsOneWidget);
        await t.tap(repeat);
        await t.pumpAndSettle();
        expect(
          cues().length,
          before,
          reason: 'Status repeat cannot speak stale movement.',
        );
        await captureG15(t, 'g68-$label-road-mismatch');
        svc.now = const Duration(seconds: 17);
        await t.pump(const Duration(seconds: 12));
        await t.pump();
        expect(
          status(),
          isNot(contains('13')),
          reason: 'An old accuracy must disappear even if the page was already waiting.',
        );
        final retry = find.bySemanticsLabel(
          lang == AppLanguage.english ? 'Recheck location' : '重新定位',
        );
        await t.ensureVisible(retry);
        await t.tap(retry);
        await t.pumpAndSettle();
        expect(nav.hasDirection, isFalse);
        expect(cues().length, before);
        final calculations = svc.calculations;
        svc.observation(18);
        await t.pump();
        svc.observation(19, sampled: 18);
        await t.pumpAndSettle();
        expect(nav.hasDirection, isFalse);
        expect(cues().length, before);
        svc.observation(20);
        await t.pump();
        svc.observation(21);
        await t.pumpAndSettle();
        expect(nav.hasRouteMatch, isTrue);
        expect(nav.hasDirection, isFalse);
        svc.observation(22, east: 1, course: 90);
        await t.pumpAndSettle();
        svc.observation(23, east: 2, course: 90);
        await t.pumpAndSettle();
        expect(nav.hasDirection, isTrue);
        expect(card(), contains('測試街'));
        expect(
          svc.calculations,
          calculations,
          reason:
              'Reacquiring the same route does not make a new route request.',
        );
        expect(cameraOpens, 1);
        expect(camera.disposed, 0);
        expect(startWords(), hasLength(reader && !announce ? 0 : 1));
        expect(card(), isNot(startsWith(destinationPrefix)));
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        await svc.stream.close();
        await camera.events.close();
      },
    );
  }
}
