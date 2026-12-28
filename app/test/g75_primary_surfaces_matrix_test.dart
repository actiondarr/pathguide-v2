import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/app_shell.dart';
import 'package:pathguide/ui/demo_page.dart';
import 'package:pathguide/ui/guide_design.dart';

import 'navigation_test.dart' show MemoryStore;
import 'outdoor_route_page_test.dart' show TestStore;
import 'support/g15_capture.dart';

void main() {
  for (final language in AppLanguage.values) {
    for (final compact in [false, true]) {
      for (final large in [false, true]) {
        for (final reader in [false, true]) {
          final tag =
              '${language.name}-${compact ? 320 : 430}-${large ? 2 : 1}-ax$reader';
          testWidgets(
            'G75 real home/AI/live recognition/navigation hub: $tag',
            (t) async {
              final settings = AppSettings.memory(language: language);
              final messenger = TestDefaultBinaryMessengerBinding
                  .instance
                  .defaultBinaryMessenger;
              const camera = MethodChannel('hk.pathguide/vision');
              const tts = MethodChannel('flutter_tts');
              messenger.setMockMethodCallHandler(camera, (call) async {
                if (call.method == 'startPreview')
                  throw PlatformException(code: 'camera_denied');
                if (call.method == 'cameraAuthorizationStatus') return 'denied';
                return null;
              });
              messenger.setMockMethodCallHandler(
                tts,
                (call) async =>
                    call.method == 'getLanguages' ? ['yue-HK', 'en-US'] : 1,
              );
              addTearDown(() {
                messenger.setMockMethodCallHandler(camera, null);
                messenger.setMockMethodCallHandler(tts, null);
              });
              addTearDown(settings.dispose);
              await settings.completeTaskIntroduction(AppTask.recognition);
              await settings.completeTaskIntroduction(AppTask.navigation);
              final theme = await g15CaptureTheme(t, measureRealLayout: true);
              t.view.devicePixelRatio = 1;
              t.view.physicalSize = compact
                  ? const Size(320, 568)
                  : const Size(430, 932);
              t.platformDispatcher.textScaleFactorTestValue = large ? 2 : 1;
              t.platformDispatcher.accessibilityFeaturesTestValue =
                  FakeAccessibilityFeatures(
                    accessibleNavigation: reader,
                    supportsAnnounce: reader,
                  );
              addTearDown(t.view.reset);
              addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
              addTearDown(
                t.platformDispatcher.clearAccessibilityFeaturesTestValue,
              );
              final sem = t.ensureSemantics();

              final en = language == AppLanguage.english;
              String l(String zh, String english) => en ? english : zh;
              final routes = TestStore();
              await t.pumpWidget(
                AppLanguageScope(
                  language: language,
                  child: MaterialApp(
                    theme: theme,
                    debugShowCheckedModeBanner: false,
                    home: AppShell(
                      settings: settings,
                      initialVisionMode: SourceMode.camera,
                      destinationStore: MemoryStore(),
                      openOutdoorStore: () async => routes,
                    ),
                  ),
                ),
              );
              await t.pumpAndSettle();
              Future<void> visible(Finder f) async {
                if (f.evaluate().isEmpty) {
                  expect(
                    find.byType(Scrollable),
                    findsWidgets,
                    reason: '$tag missing $f',
                  );
                  await t.scrollUntilVisible(
                    f,
                    100,
                    scrollable: find.byType(Scrollable).first,
                  );
                }
                await t.ensureVisible(f);
                await t.pump(const Duration(milliseconds: 200));
                expect(f.hitTestable(), findsOneWidget, reason: '$tag $f');
              }

              Future<void> speakControl(String label) async {
                final target = find.byTooltip(label);
                await visible(target);
                expect(find.bySemanticsLabel(label), findsWidgets);
                expect(
                  t.getSize(target).shortestSide,
                  greaterThanOrEqualTo(48),
                );
              }

              Future<void> tap(Finder f) async {
                await visible(f);
                await t.tap(f);
                await t.pump(const Duration(milliseconds: 450));
              }

              try {
                final recognition = l('即時物件辨識', 'Live object recognition');
                final navigation = l('路線導航', 'Walking navigation');
                final ai = l('AI智能助手', 'AI Assistant');
                await captureG15(t, 'g75-home-$tag');
                for (final label in [recognition, navigation, ai]) {
                  await speakControl(label);
                }
                await tap(find.byTooltip(ai));
                await t.pumpAndSettle();
                expect(find.text(ai), findsOneWidget);
                final input = find.byKey(const ValueKey('chat-input'));
                final send = find.byKey(const ValueKey('chat-send'));
                await visible(input);
                await visible(send);
                // Offline candidate: do not submit real service requests.
                expect(
                  t.getSemantics(send).getSemanticsData().label,
                  contains(l('送出', 'Send')),
                );
                expect(find.byKey(const ValueKey('chat-new')), findsOneWidget);
                await captureG15(t, 'g75-ai-$tag');
                await tap(find.byType(BackButton));
                await t.pumpAndSettle();
                expect(find.byKey(const ValueKey('task-home')), findsOneWidget);
                await tap(find.byTooltip(recognition));
                await t.pump(const Duration(milliseconds: 750));
                expect(find.byType(DemoPage), findsOneWidget);
                await captureG15(t, 'g75-object-$tag');
                await speakControl(l('結束', 'End'));
                await speakControl(l('更多操作', 'More actions'));
                final pause = find.byKey(
                  const ValueKey('recognition-start-pause'),
                );
                await tap(pause);
                await t.pumpAndSettle();
                await captureG15(t, 'g75-object-denied-retry-$tag');
                await tap(find.byTooltip(l('更多操作', 'More actions')));
                await t.pumpAndSettle();
                final close = find.byTooltip(l('關閉更多操作', 'Close more actions'));
                await tap(close);
                await t.pumpAndSettle();
                await tap(find.byTooltip(l('結束', 'End')));
                await t.pumpAndSettle();
                expect(find.byKey(const ValueKey('task-home')), findsOneWidget);
                await tap(find.byTooltip(navigation));
                await t.pumpAndSettle();
                await captureG15(t, 'g75-nav-hub-$tag');
                for (final label in [
                  l('熟悉路線', 'Familiar Routes'),
                  l('搜尋目的地', 'Search Destination'),
                  l('商場導航', 'Mall Navigation'),
                ]) {
                  await speakControl(label);
                }
                final manage = l(
                  '錄路及管理（同行者）',
                  'Record & manage routes (companion)',
                );
                await visible(find.bySemanticsLabel(manage));
                expect(t.takeException(), isNull);
              } finally {
                sem.dispose();
                await t.pumpWidget(const SizedBox());
                await t.pump();
              }
            },
            variant: const TargetPlatformVariant({TargetPlatform.iOS}),
          );
        }
      }
    }
  }
}
