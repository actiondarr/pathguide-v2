import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// Test-only platform override: forces every fixture path into the isolated
// directory without introducing a new production dependency.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pathguide/main.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/demo_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/g15_capture.dart';

class _IsolatedPreferencesPath extends PathProviderPlatform {
  _IsolatedPreferencesPath(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

void main() {
  for (final compact in [false, true]) {
    testWidgets(
      'actual home preferences survive recognition, assistant and navigation tasks (compact=$compact)',
      (t) async {
        final root = Directory.systemTemp.createTempSync('prefs-flow-');
        final oldPath = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _IsolatedPreferencesPath(root.path);
        addTearDown(() {
          PathProviderPlatform.instance = oldPath;
          root.deleteSync(recursive: true);
        });
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const tts = MethodChannel('flutter_tts');
        const native = MethodChannel('hk.pathguide/vision');
        final cameraCalls = <String>[];
        messenger.setMockMethodCallHandler(
          tts,
          (call) async => call.method == 'getLanguages' ? ['zh-HK'] : 1,
        );
        messenger.setMockMethodCallHandler(native, (call) async {
          cameraCalls.add(call.method);
          return null;
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(tts, null);
          messenger.setMockMethodCallHandler(native, null);
        });
        final settings = await AppSettings.load();
        await settings.completeTaskIntroduction(AppTask.recognition);
        await settings.completeTaskIntroduction(AppTask.navigation);
        await settings.setNavigationDetail(NavigationDetail.concise);
        await settings.setSpeakThreshold(.45);
        final theme = await g15CaptureTheme(t);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = compact
            ? const Size(320, 568)
            : const Size(430, 932);
        t.platformDispatcher.textScaleFactorTestValue = compact ? 2 : 1;
        addTearDown(t.view.reset);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await t.pumpWidget(
          PathGuideApp(
            settings: settings,
            theme: theme,
            initialMode: SourceMode.mock,
          ),
        );
        await t.pumpAndSettle();
        Future<void> tap(Finder f) async {
          await t.ensureVisible(f.first);
          await t.pumpAndSettle();
          expect(f.first.hitTestable(), findsOneWidget);
          await t.tap(f.first);
          await t.pumpAndSettle();
        }

        final object = find.byKey(const ValueKey('settings-object-speech'));
        final walking = find.byKey(
          const ValueKey('settings-walking-recognition'),
        );
        final speed = find.byKey(const ValueKey('speech-speed-row'));
        final back = find.byTooltip('返回首頁');
        Future<void> ensureSetting(Finder f) async {
          if (f.evaluate().isEmpty) {
            await t.scrollUntilVisible(
              f,
              130,
              scrollable: find.byType(Scrollable).first,
            );
          }
          await t.ensureVisible(f);
          await t.pumpAndSettle();
        }

        Future<void> goHome() async {
          if (back.evaluate().isEmpty) {
            await t.scrollUntilVisible(
              back,
              -220,
              scrollable: find.byType(Scrollable).first,
            );
          }
          await tap(back);
        }

        await tap(find.byTooltip('設定與使用教學'));
        await ensureSetting(speed);
        await tap(speed);
        await tap(find.text('0.8 倍速'));
        await ensureSetting(object);
        await tap(object);
        await ensureSetting(walking);
        await tap(walking);
        expect(settings.speechSpeed, SpeechSpeed.slow);
        expect(settings.objectSpeech, isFalse);
        expect(settings.navigationRecognition, isFalse);
        await captureG15(t, 's7-preferences-${compact ? "compact" : "normal"}');
        await goHome();
        await tap(find.text('即時物件辨識'));
        expect(find.byType(DemoPage), findsOneWidget);
        await tap(find.byTooltip('返回首頁'));
        await tap(find.text('AI智能助手'));
        await tap(find.byTooltip('返回'));
        await tap(find.text('路線導航'));
        await tap(find.byTooltip('搜尋目的地'));
        expect(find.text('搜尋目的地'), findsOneWidget);
        await tap(find.text('返回路線導航'));
        await goHome();
        await tap(find.byTooltip('設定與使用教學'));
        await ensureSetting(object);
        expect(t.widget<SwitchListTile>(object).value, isFalse);
        await ensureSetting(walking);
        expect(t.widget<SwitchListTile>(walking).value, isFalse);
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        final restored = await AppSettings.load();
        expect(restored.speechSpeed, SpeechSpeed.slow);
        expect(restored.objectSpeech, isFalse);
        expect(restored.navigationRecognition, isFalse);
        expect(restored.recognitionForTrip(true), isFalse);
        expect(restored.navigationDetail, NavigationDetail.concise);
        expect(restored.speakThreshold, .45);
        expect(restored.hasTaskIntroduction(AppTask.recognition), isTrue);
        expect(restored.hasTaskIntroduction(AppTask.navigation), isTrue);
        expect(
          cameraCalls.where((method) => method == 'startPreview'),
          isEmpty,
        );
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        restored.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
