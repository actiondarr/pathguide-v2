import 'dart:async';

import 'package:pathguide/ui/usage_guide.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/main.dart';
import 'package:pathguide/account/account_models.dart';

import 'support/fake_accounts.dart';

import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/app_shell.dart';
import 'package:pathguide/ui/app_theme.dart';

import 'support/g15_capture.dart';

void main() {
  for (final lang in AppLanguage.values) {
    for (final compact in [false, true]) {
      testWidgets(
        '${lang.name} compact=$compact: grouped controls, local feedback, private data, six offline scenarios',
        (t) async {
          final english = lang == AppLanguage.english;
          final settings = AppSettings.memory(language: lang);
          final theme = await g15CaptureTheme(t) ?? buildAppTheme();
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = compact
              ? const Size(320, 568)
              : const Size(430, 932);
          t.platformDispatcher.textScaleFactorTestValue = compact ? 2 : 1;
          addTearDown(() {
            t.view.reset();
            t.platformDispatcher.clearTextScaleFactorTestValue();
          });
          // Semantics are enabled by testWidgets; never leave a manual handle open.
          final voice = <String>[];
          final outputActions = <String>[];
          final channels = <String>[];
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          const tts = MethodChannel('flutter_tts');
          messenger.setMockMethodCallHandler(tts, (c) async {
            outputActions.add(c.method);
            if (c.method == 'speak') voice.add(c.arguments.toString());
            if (c.method == 'getLanguages') return <String>['en-US', 'zh-HK'];
            return 1;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(tts, null));
          for (final id in [
            'hk.pathguide/route_camera',
            'hk.pathguide/route_camera/events',
            'hk.pathguide/route_landmark',
            'hk.pathguide/vision',
            'hk.pathguide/navigation',
            'hk.pathguide/navigation/location',
            'hk.pathguide/speech',
            'hk.pathguide/vision/frame',
            'hk.pathguide/vision/scene',
            'plugins.flutter.io/firebase_functions',
          ]) {
            final channel = MethodChannel(id);
            messenger.setMockMethodCallHandler(channel, (call) async {
              channels.add('$id/${call.method}');
              return null;
            });
            addTearDown(
              () => messenger.setMockMethodCallHandler(channel, null),
            );
          }
          const callable =
              'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call';
          messenger.setMockMessageHandler(callable, (message) async {
            channels.add(callable);
            return null;
          });
          addTearDown(() => messenger.setMockMessageHandler(callable, null));
          final fixture = AccountFixture();
          fixture.auth.current = alice;
          fixture.repository.profiles.add(alice.uid);
          fixture.repository.contacts[alice.uid] = EmergencyContact.validated(
            english ? "Example contact" : "示例聯絡人",
            "90000000",
            "",
          );
          await t.pumpWidget(
            PathGuideApp(
              initialSection: AppSection.settings,
              theme: theme,
              settings: settings,
              account: fixture.controller,
            ),
          );
          await t.pumpAndSettle();
          Future<void> hit(Finder f) async {
            if (f.evaluate().isEmpty) {
              await t.scrollUntilVisible(
                f,
                140,
                scrollable: find.byType(Scrollable).last,
              );
            }
            await t.ensureVisible(f);
            await t.pumpAndSettle();
            expect(f.hitTestable(), findsOneWidget);
            await t.tap(f);
            await t.pumpAndSettle();
          }

          Finder key(String k) => find.byKey(ValueKey(k));
          final langId = english ? 'en' : 'zh';
          final sizeId = compact ? 'compact' : 'normal';
          await captureG15(t, 'g67-settings-$langId-$sizeId');
          expect(find.text(english ? 'Preferences' : '使用偏好'), findsOneWidget);
          expect(key('call-emergency-contact'), findsOneWidget);
          expect(key('settings-routes-row'), findsOneWidget);
          await hit(key('settings-scene-row'));
          expect(
            find.textContaining(
              english ? 'does not enable the service' : '唔會啟用服務',
            ),
            findsOneWidget,
          );
          await hit(key('settings-scene-detailed'));
          expect(settings.sceneDetail, SceneDetail.detailed);
          await hit(key('settings-feedback-row'));
          expect(
            find.text(
              english
                  ? 'Saved on this phone only. Nothing is sent automatically.'
                  : '只存喺呢部手機，唔會自動送出。',
            ),
            findsOneWidget,
          );
          await hit(key('settings-feedback-toggle'));
          expect(settings.feedbackEnabled, isTrue);
          await captureG15(t, 'g67-feedback-$langId-$sizeId');
          await t.tap(find.byType(BackButton));
          await t.pumpAndSettle();
          await hit(key('settings-privacy-row'));
          expect(
            find.textContaining(english ? 'white cane' : '白杖'),
            findsOneWidget,
          );
          await t.tap(find.byType(BackButton));
          await t.pumpAndSettle();
          await hit(key('settings-guide-row'));
          for (var i = 0; i < 6; i++) {
            final row = key('guide-scenario-$i');
            await hit(row);
            expect(key('guide-sample-play'), findsOneWidget);
            await hit(key('guide-sample-play'));
            expect(voice.last, contains(english ? 'Practice only' : '只係示範'));
            final stopBefore = outputActions.where((s) => s == 'stop').length;
            await hit(key('guide-sample-stop'));
            expect(
              outputActions.where((s) => s == 'stop').length,
              greaterThan(stopBefore),
            );
            if (i == 3) await captureG15(t, 'g67-guide-mall-$langId-$sizeId');
            await hit(key('guide-back-scenarios'));
          }
          await hit(key('guide-details'));
          expect(
            find.textContaining(
              english
                  ? 'Send or Read photo with AI uploads'
                  : '按「送出」或「AI 讀相片」才會傳送',
            ),
            findsOneWidget,
          );
          expect(voice, hasLength(6));
          expect(fixture.dialer.calls, isEmpty);
          expect(channels, isEmpty);
          expect(t.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  testWidgets(
    'Closing guide during device voice setup never plays a late direction',
    (t) async {
      final languages = Completer<List<String>>();
      final calls = <String>[];
      const plugin = MethodChannel('flutter_tts');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(plugin, (call) async {
        calls.add(call.method);
        if (call.method == 'getLanguages') return languages.future;
        return 1;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(plugin, null));
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showUsageGuide(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('guide-scenario-0')));
      await t.pumpAndSettle();
      final play = find.byKey(const ValueKey('guide-sample-play'));
      await t.ensureVisible(play);
      await t.tap(play);
      await t.pumpAndSettle();
      expect(calls, contains('getLanguages'));
      expect(calls, isNot(contains('speak')));
      await t.tap(find.text('關閉教學'));
      await t.pumpAndSettle();
      languages.complete(['zh-HK']);
      await t.pumpAndSettle();
      expect(calls, contains('stop'));
      expect(calls, isNot(contains('speak')));
      expect(find.text('open'), findsOneWidget);
    },
  );

  testWidgets(
    'Unavailable device voice leaves the sample readable and never asks the cloud',
    (t) async {
      final calls = <String>[];
      const plugin = MethodChannel('flutter_tts');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(plugin, (call) async {
        calls.add(call.method);
        if (call.method == 'getLanguages') return <String>['unsupported'];
        return 1;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(plugin, null));
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showUsageGuide(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('guide-scenario-0')));
      await t.pumpAndSettle();
      final play = find.byKey(const ValueKey('guide-sample-play'));
      await t.ensureVisible(play);
      await t.tap(play);
      await t.pumpAndSettle();
      expect(find.textContaining('本機語音未能播放'), findsOneWidget);
      expect(find.textContaining('畫面左邊有人'), findsOneWidget);
      expect(calls, isNot(contains('speak')));
    },
  );
}
