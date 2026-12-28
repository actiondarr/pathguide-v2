import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';

import 'navigation_test.dart' as gps;
import 'support/g68_direction_fixture.dart';
import 'support/g15_capture.dart';

const companion = '請同行者先核對現場安全';
const alone = '冇同行者請企定';
const help = '由佢帶你行';

void main() {
  for (final reader in [false, true]) {
    testWidgets(
      'G76 user strictly follows stationary instruction; only explicit on-site companion can guide departure reader=$reader',
      (t) async {
        final svc = gps.Services();
        final nav = NavigationController(
          searchService: svc,
          routeService: svc,
          location: svc,
          store: gps.MemoryStore(),
          clock: () => svc.now,
          wallClock: () => syntheticNavigationWall(svc),
        );
        final cfg = AppSettings.memory();
        await cfg.setNavigationRecognition(false);
        const voice = MethodChannel('flutter_tts');
        final api =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final native = <String>[], ax = <String>[];
        api.setMockMethodCallHandler(voice, (c) async {
          if (c.method == 'getLanguages') return ['zh-HK', 'en-US'];
          if (c.method == 'speak') {
            native.add(c.arguments as String);
            scheduleMicrotask(
              () => api.handlePlatformMessage(
                voice.name,
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('speak.onComplete'),
                ),
                (_) {},
              ),
            );
          }
          return 1;
        });
        api.setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility,
          (m) async {
            if (m is Map && m['type'] == 'announce')
              ax.add(m['data']['message'] as String);
            return null;
          },
        );
        addTearDown(() {
          api.setMockMethodCallHandler(voice, null);
          api.setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          );
        });
        final out = reader ? ax : native;
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(430, 932);
        addTearDown(t.view.reset);
        bool directed() => nav.hasDirection;
        try {
          final theme = await g15CaptureTheme(t);
          await t.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  accessibleNavigation: reader,
                  supportsAnnounce: true,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: NavigationPage(
                  settings: cfg,
                  controller: nav,
                  speech: gps.SilentSpeech(),
                  mapBuilder: (_, _) => const SizedBox(height: 50),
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
          for (var sec = 1; sec <= 36; sec++) {
            svc.now += const Duration(seconds: 1);
            emitSyntheticPosition(svc, 0);
            await t.pump(const Duration(seconds: 1));
            await t.pumpAndSettle();
            expect(
              directed(),
              isFalse,
              reason: 'No movement was supplied to a stationary user.',
            );
            expect(nav.isNearDestination, isFalse);
          }
          expect(nav.hasRouteMatch, isTrue);
          final card = t.widget<GuideStatus>(find.byType(GuideStatus));
          final transcript = List<String>.from(out);
          debugPrint(
            'G76 36s strictly stationary verified position=${nav.hasRouteMatch}, direction=${nav.hasDirection}, visible=${card.message}, spoken=$transcript',
          );
          await captureG15(
            t,
            'g76-stationary-awaiting-companion-${reader ? "ax" : "tts"}',
          );
          expect(
            transcript.any(
              (w) =>
                  w.contains(companion) &&
                  w.contains(alone) &&
                  w.contains(help),
            ),
            isTrue,
            reason: 'A stationary participant must actually hear a clear, conditional external companion route to verify movement, not be forced to secretly provide course evidence.',
          );
          // A participant WITHOUT a companion stays stationary. No app walking/turn cue yet.
          expect(card.semanticMessage ?? card.message, contains('冇同行者請保持原位'));
          expect([
            Icons.turn_left_rounded,
            Icons.turn_right_rounded,
            Icons.arrow_upward_rounded,
          ], isNot(contains(card.icon)));
          expect(
            reader ? native : ax,
            isEmpty,
            reason: 'Choose one automatic voice output route.',
          );
          // Synthetic external companion, not app guidance: independently confirms
          // surrounding safety and physically accompanies the participant. Only
          // when the exact conditional instruction was heard can the fixture now
          // deliver independent true movement; never a shortcut through the
          // controller or merely rotating the camera.
          final externalCompanionConfirmsSafetyAndAccompanies = true;
          expect(externalCompanionConfirmsSafetyAndAccompanies, isTrue);
          svc.now += const Duration(seconds: 1);
          emitSyntheticTravel(svc, 1, course: 90);
          await t.pump();
          await t.pumpAndSettle();
          expect(nav.hasDirection, isFalse);
          svc.now += const Duration(seconds: 1);
          emitSyntheticTravel(svc, 2, course: 90);
          await t.pump();
          await t.pumpAndSettle();
          expect(nav.hasDirection, isTrue);
          expect(
            out.any(
              (w) => w.contains('已確認') && w.contains('方向') && w.contains('沿'),
            ),
            isTrue,
          );
          await captureG15(
            t,
            'g76-companion-confirmed-travel-${reader ? "ax" : "tts"}',
          );
          svc.now += const Duration(seconds: 11);
          await t.pump(const Duration(seconds: 11));
          await t.pumpAndSettle();
          expect(nav.hasDirection, isFalse);
          expect(nav.hasRouteMatch, isFalse);
          final after = t.widget<GuideStatus>(find.byType(GuideStatus));
          expect(after.message, contains('請停低'));
          expect(
            after.semanticMessage ?? after.message,
            isNot(contains(companion)),
          );
          await captureG15(
            t,
            'g76-companion-expired-location-${reader ? "ax" : "tts"}',
          );
        } finally {
          await t.pumpWidget(const SizedBox());
          await t.pump();
          await svc.stream.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
