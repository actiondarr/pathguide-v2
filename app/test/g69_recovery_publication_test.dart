import 'package:flutter/material.dart';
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

// An actual navigation page with synthetic positions. The spoken language of a
// provider instruction need not match the app language; test both output paths.
void main() {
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
      'G69 R01 recovery cannot recycle the historical near-turn cue: $name',
      (t) async {
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = cfg.large
            ? const Size(320, 568)
            : const Size(430, 932);
        addTearDown(t.view.reset);
        final base = DateTime.utc(2030);
        final lang = cfg.english ? AppLanguage.english : AppLanguage.chinese;
        final svc = gps.Services();
        final voice = gps.RecordingNavigationSpeaker();
        final ax = <String>[];
        final bus =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        bus.setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility,
          (msg) async {
            if (msg is Map && msg['type'] == 'announce') {
              ax.add(msg['data']['message'] as String);
            }
            return null;
          },
        );
        addTearDown(
          () => bus.setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          ),
        );
        final nav = NavigationController(
          searchService: svc,
          routeService: svc,
          location: svc,
          store: gps.MemoryStore(),
          clock: () => svc.now,
          wallClock: () => base.add(svc.now),
        );
        final settings = AppSettings.memory(language: lang);
        await settings.setNavigationRecognition(false);
        await t.pumpWidget(
          AppLanguageScope(
            language: lang,
            child: MaterialApp(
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
                  speaker: voice,
                  speech: gps.SilentSpeech(),
                  mapBuilder: (_, _) => const SizedBox(),
                ),
              ),
            ),
          ),
        );
        await nav.select(gps.place());
        await t.pumpAndSettle();
        final start = find.byKey(const ValueKey('outdoor-preview-start'));
        await t.ensureVisible(start);
        await t.tap(start);
        await t.pumpAndSettle();
        Future<void> fix(
          double east, {
          double accuracy = 3,
          double? course,
          double speed = 1,
        }) async {
          svc.now += const Duration(seconds: 1);
          svc.stream.add(
            LocationFix(
              coordinate: gps.point(east),
              accuracy: accuracy,
              sampledAt: base.add(svc.now),
              receivedAt: svc.now,
              ageSeconds: 0,
              course: course,
              courseAccuracy: course == null ? null : 6,
              speed: course == null ? null : speed,
              speedAccuracy: course == null ? null : .1,
            ),
          );
          await t.pumpAndSettle();
        }

        // A walking-speed approach establishes the independent 99 m baseline.
        // Jumping 20 m per second is a separate negative (G69 R07),
        // and must never establish a normal walking cue just to set up R01.
        for (final m in [0, 1, for (var x = 3; x < 99; x += 2) x, 99]) {
          await fix(
            m.toDouble(),
            course: m == 0 ? null : 90,
            speed: m <= 1 ? 1 : 2,
          );
        }
        expect(
          nav.hasDirection,
          isTrue,
          reason: 'Normal route was actually guiding before the loss.',
        );
        await fix(80, accuracy: 50);
        expect(nav.hasDirection, isFalse);
        final sinceSpeech = voice.words.length, sinceAX = ax.length;
        // R01 retains the exact 99 -> 80m geometry, but a 19m return needs a
        // plausible walking interval. Use eight seconds after loss before the
        // first fresh fix; the fix itself is not old, and the same two-fix and
        // 20m output assertions below still apply.
        svc.now += const Duration(seconds: 7);
        await fix(80);
        expect(
          nav.hasDirection,
          isFalse,
          reason: 'The first recovery fix is not sufficient.',
        );
        await fix(80);
        expect(nav.hasRouteMatch, isTrue);
        expect(nav.hasDirection, isFalse);
        expect(nav.progress!.nextDistance, closeTo(20, 1));
        expect(
          t.widget<GuideStatus>(find.byType(GuideStatus)).message,
          isNot(contains('左轉')),
        );
        await fix(78, course: 270, speed: 2);
        await fix(79, course: 90);
        await fix(80, course: 90);
        final card = t.widget<GuideStatus>(find.byType(GuideStatus)).message;
        final published = [
          card,
          ...voice.words.skip(sinceSpeech),
          ...ax.skip(sinceAX),
        ];
        final obsolete = RegExp(
          r'(^|[^0-9])1\s*(?:米|met(?:er|re)s?\b|m\b)',
          caseSensitive: false,
        );
        expect(
          published.where(obsolete.hasMatch),
          isEmpty,
          reason:
              'The phone is 20 metres from the turn. No outlet may say 1 metre. Published: $published',
        );
        expect(
          nav.hasDirection,
          isTrue,
          reason: 'Two consistent fixes on the known straight leg must restore valid guidance.',
        );
        expect(nav.progress!.nextDistance, closeTo(20, 1));
        expect(card, contains('20'));
        if (cfg.reader && !cfg.announce) {
          expect(
            t.getSemantics(find.text(card)).flagsCollection.isLiveRegion,
            isTrue,
          );
        }
        await captureG15(t, 'g69-r01-$name');
        final repeat = find.bySemanticsLabel(
          cfg.english ? 'Repeat next instruction' : '重聽下一步',
        );
        expect(repeat, findsOneWidget);
        final beforeRepeatVoice = voice.words.length;
        final beforeRepeatAx = ax.length;
        await t.ensureVisible(repeat);
        await t.tap(repeat);
        await t.pumpAndSettle();
        final replayOut = [
          ...voice.words.skip(beforeRepeatVoice),
          ...ax.skip(beforeRepeatAx),
        ];
        expect(replayOut.where(obsolete.hasMatch), isEmpty);
        if (!cfg.reader || cfg.announce) {
          expect(
            replayOut.any((w) => w.contains('20')),
            isTrue,
            reason: 'An actual replay action must publish the current 20 metre cue.',
          );
        }
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        await svc.stream.close();
      },
    );
  }
}
