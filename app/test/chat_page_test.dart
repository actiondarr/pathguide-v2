import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/chat/chat_controller.dart';
import 'package:pathguide/chat/chat_page.dart';
import 'package:pathguide/main.dart';
import 'package:pathguide/menu/menu_document.dart';
import 'package:pathguide/menu/menu_reader.dart';
import 'package:pathguide/menu/menu_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/app_theme.dart';

import 'support/fake_menu.dart';
import 'support/g15_capture.dart';

MenuDocument photoFixture() => parseMenu(
  [],
  pages: 1,
  readingImage: File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
      .readAsBytesSync(),
  readingLines: [
    const MenuLine(
      text: '示範原文 甲 48 元',
      page: 1,
      left: .1,
      top: .1,
      width: .5,
      height: .05,
      confidence: .95,
    ),
  ],
);

Future<void> tapKey(WidgetTester t, String key) async {
  await t.pumpAndSettle();
  await t.tap(find.byKey(ValueKey(key)));
  await t.pumpAndSettle();
}

Future<void> pumpChat(
  WidgetTester t, {
  required FakeMenuReader reader,
  required ChatBackend backend,
  MenuTestSpeaker? speaker,
  Future<bool> Function()? online,
  AppLanguage language = AppLanguage.chinese,
}) async {
  final captureTheme = await g15CaptureTheme(t);
  await t.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: captureTheme ?? buildAppTheme(),
      home: ChatPage(
        settings: AppSettings.memory(language: language),
        onBack: () {},
        reader: reader,
        backend: backend,
        speaker: speaker ?? MenuTestSpeaker(),
        online: online ?? () async => true,
      ),
    ),
  );
  await t.pumpAndSettle();
}

class _HeldSpeaker extends MenuTestSpeaker {
  Completer<void>? pending;
  int stops = 0;
  @override
  Future<void> speak(String text) {
    utterances.add(text);
    pending = Completer<void>();
    return pending!.future;
  }

  @override
  Future<void> stop() async {
    stops++;
    if (pending case final p? when !p.isCompleted) p.complete();
  }
}

void main() {
  for (final english in [false, true]) {
    testWidgets(
      'Build66 initial read hint English=$english without any request',
      (t) async {
        final reader = FakeMenuReader();
        var sends = 0;
        await pumpChat(
          t,
          reader: reader,
          language: english ? AppLanguage.english : AppLanguage.chinese,
          backend: (messages, photo, current) async {
            sends++;
            return 'not requested';
          },
        );
        final status = t
            .widget<Text>(find.byKey(const ValueKey('chat-status')))
            .data!;
        expect(status, contains(english ? 'read text offline' : '離線讀字'));
        expect(sends, 0);
        expect(find.byKey(const ValueKey('chat-local-read')), findsNothing);
        expect(find.byKey(const ValueKey('chat-input')), findsOneWidget);
        await captureG15(
          t,
          'build66-initial-local-reading-${english ? "en" : "zh"}',
        );
      },
    );
  }

  testWidgets('real home entry opens conversation without native capture', (
    t,
  ) async {
    final calls = <MethodCall>[];
    const channel = MethodChannel('hk.pathguide/menu');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(PathGuideApp(settings: AppSettings.memory()));
    await t.pumpAndSettle();
    await t.tap(find.text('AI智能助手'));
    await t.pumpAndSettle();
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-input')), findsOneWidget);
    expect(calls.where((call) => call.method == 'readMenu'), isEmpty);
    await t.tap(find.byTooltip('返回'));
    await t.pumpAndSettle();
    expect(find.byType(ChatPage), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'official assistant reads a photo without legacy menu cloud services',
    (t) async {
      final native = <MethodCall>[], cloud = <Object?>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const menu = MethodChannel('hk.pathguide/menu');
      const network = MethodChannel('dev.fluttercommunity.plus/connectivity');
      const legacyFunctions = MethodChannel(
        'plugins.flutter.io/firebase_functions',
      );
      const callable = BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call',
        StandardMessageCodec(),
      );
      final jpeg = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
          .readAsBytesSync();
      messenger.setMockMethodCallHandler(menu, (call) async {
        native.add(call);
        if (call.method == 'readMenu') {
          final args = call.arguments as Map;
          expect(args['includeGeneral'], isTrue);
          expect(args['prepareMenuImage'], isTrue);
          expect(args['photoOnly'], isTrue);
          expect(args['chatCaptureOnly'], isTrue);
          return {'pages': 1, 'menuImage': jpeg, 'localReadingImage': jpeg};
        }
        if (call.method == 'readChatOcr') {
          final args = call.arguments as Map;
          expect(args['jpeg'], jpeg);
          return {
            'readingLines': [
              {
                'text': '本機測試原文 48 元',
                'page': 1,
                'left': .1,
                'top': .1,
                'width': .6,
                'height': .1,
                'confidence': .98,
              },
            ],
          };
        }
        return null;
      });
      messenger.setMockMethodCallHandler(network, (_) async => ['wifi']);
      messenger.setMockMethodCallHandler(legacyFunctions, (call) async {
        cloud.add(call.arguments);
        throw PlatformException(code: 'unexpected-cloud-call');
      });
      messenger.setMockDecodedMessageHandler<Object?>(callable, (value) async {
        cloud.add(value);
        return ['unexpected-cloud-call', 'No network provider called.', null];
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(menu, null);
        messenger.setMockMethodCallHandler(network, null);
        messenger.setMockMethodCallHandler(legacyFunctions, null);
        messenger.setMockDecodedMessageHandler<Object?>(callable, null);
      });
      await t.pumpWidget(PathGuideApp(settings: AppSettings.memory()));
      await t.pumpAndSettle();
      await t.tap(find.text('AI智能助手'));
      await t.pumpAndSettle();
      expect(find.byType(ChatPage), findsOneWidget);
      expect(find.byType(MenuPage), findsNothing);
      await tapKey(t, 'chat-camera');
      expect(native.where((c) => c.method == 'readMenu'), hasLength(1));
      expect(native.where((c) => c.method == 'readChatOcr'), isEmpty);
      expect(cloud, isEmpty, reason: 'capture never initiates paid AI');
      expect(find.byKey(const ValueKey('chat-photo-preview')), findsOneWidget);
      // A network interface alone is not an authenticated configured provider.
      // With the test app deliberately unconfigured, the real assistant
      // must fall back to OCR of the same photo, never the old menu callable.
      await tapKey(t, 'chat-ai-read');
      expect(find.textContaining('本機測試原文 48 元'), findsWidgets);
      expect(find.text('本機閱讀（非 AI）'), findsOneWidget);
      expect(native.where((c) => c.method == 'readChatOcr'), hasLength(1));
      expect(
        cloud,
        isEmpty,
        reason: 'No Firebase/AI call (including analyzeMenu) in unconfigured fixture',
      );
      expect(find.byType(MenuPage), findsNothing);
      expect(find.text('菜單查價'), findsNothing);
      expect(find.text('AI 分析餐牌（需傳送相片）'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'text-only, photo preview, same-photo followup, preserved cancel, offline',
    (t) async {
      final reader = FakeMenuReader();
      final speaker = MenuTestSpeaker();
      final received = <List<ChatTurn>>[];
      final images = <Uint8List?>[];
      var online = true;
      await pumpChat(
        t,
        reader: reader,
        speaker: speaker,
        online: () async => online,
        backend: (messages, jpeg, current) async {
          received.add([...messages]);
          images.add(jpeg);
          expect(current(), true);
          return '示範回答 ${received.length}';
        },
      );
      expect(reader.reads, 0);
      expect(received, isEmpty);
      expect(find.byTooltip('拍攝相片'), findsOneWidget);
      await captureG15(t, 'g23-chat-idle-fixture');
      await t.enterText(find.byKey(const ValueKey('chat-input')), '你好');
      await tapKey(t, 'chat-send');
      expect(received.single.single.text, '你好');
      expect(images.single, isNull);
      expect(find.text('示範回答 1'), findsOneWidget);
      expect(speaker.utterances, ['示範回答 1']);
      reader.document = photoFixture();
      if (g15CaptureFolder.isNotEmpty) {
        await t.runAsync(
          () async => precacheImage(
            MemoryImage(reader.document!.readingPhoto!.jpeg),
            t.element(find.byType(ChatPage)),
          ),
        );
      }
      await tapKey(t, 'chat-camera');
      expect(reader.lastSource, MenuImageSource.camera);
      expect(find.byKey(const ValueKey('chat-photo-preview')), findsOneWidget);
      expect(received.length, 1, reason: 'taking a photo never submits AI');
      expect(find.byTooltip('重拍相片'), findsOneWidget);
      expect(find.byTooltip('拍攝相片'), findsNothing);
      expect(
        find.text('重拍相片'),
        findsNothing,
        reason: 'The fixed camera action is the sole retake control',
      );
      expect(
        find.byKey(const ValueKey('chat-camera')).hitTestable(),
        findsOneWidget,
      );
      expect(find.text('較早對話（不是目前相片）'), findsWidgets);
      await captureG15(t, 'g23-chat-photo-fixture');
      await tapKey(t, 'chat-ai-read');
      expect(received[1].map((turn) => turn.text), ['請讀出呢張相片嘅可見文字']);
      expect(images[1], isNotNull);
      await t.enterText(find.byKey(const ValueKey('chat-input')), '詳細一點');
      await tapKey(t, 'chat-send');
      expect(received[2].map((turn) => turn.text), [
        '請讀出呢張相片嘅可見文字',
        '示範回答 2',
        '詳細一點',
      ]);
      expect(images[2], same(images[1]));
      await captureG15(t, 'g23-chat-turn-fixture');
      reader.document = null;
      final readsBeforeCancel = reader.reads;
      await tapKey(t, 'chat-camera');
      expect(reader.reads, readsBeforeCancel + 1);
      expect(reader.lastSource, MenuImageSource.camera);
      expect(received.length, 3);
      expect(find.byKey(const ValueKey('chat-photo-preview')), findsOneWidget);
      expect(find.byTooltip('重拍相片'), findsOneWidget);
      await tapKey(t, 'chat-library');
      expect(reader.lastSource, MenuImageSource.library);
      expect(find.byKey(const ValueKey('chat-photo-preview')), findsOneWidget);
      await t.scrollUntilVisible(
        find.text('示範回答 3'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('示範回答 3'), findsOneWidget);
      online = false;
      await t.enterText(find.byKey(const ValueKey('chat-input')), '冇網絡');
      await tapKey(t, 'chat-send');
      expect(received.length, 3);
      expect(find.textContaining('示範原文'), findsOneWidget);
      expect(find.text('本機閱讀（非 AI）'), findsOneWidget);
      await captureG15(t, 'g23-chat-offline-fixture');
      await tapKey(t, 'chat-new');
      await t.tap(find.text('保留對話'));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.byKey(const ValueKey('chat-photo-preview')),
        -100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const ValueKey('chat-photo-preview')), findsOneWidget);
      await tapKey(t, 'chat-new');
      await t.tap(find.text('開始新對話'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-photo-preview')), findsNothing);
      expect(find.byTooltip('拍攝相片'), findsOneWidget);
      expect(find.text('示範回答 3'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'dictation fills draft without sending and keyboard remains usable',
    (t) async {
      final reader = FakeMenuReader()..phrase = '幫我讀字';
      var sent = 0;
      await pumpChat(
        t,
        reader: reader,
        backend: (_, _, _) async {
          sent++;
          return '回答';
        },
      );
      await tapKey(t, 'chat-mic');
      expect(reader.listens, 1);
      expect(sent, 0);
      expect(find.widgetWithText(TextField, '幫我讀字'), findsOneWidget);
      await tapKey(t, 'chat-send');
      expect(sent, 1);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('VoiceOver dispatches one reply, no competing TTS', (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(
          accessibleNavigation: true,
          supportsAnnounce: true,
        );
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final messages = <Object?>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (value) async {
        messages.add(value);
        return null;
      },
    );
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(
        SystemChannels.accessibility,
        null,
      ),
    );
    final speaker = MenuTestSpeaker();
    await pumpChat(
      t,
      reader: FakeMenuReader(),
      speaker: speaker,
      backend: (_, _, _) async => '獨立示範答覆',
    );
    await t.enterText(find.byKey(const ValueKey('chat-input')), '測試');
    await tapKey(t, 'chat-send');
    final matched = messages.where((v) => v.toString().contains('獨立示範答覆'));
    expect(matched.length, 1);
    expect(speaker.utterances, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('long answer speech is split into cancellable chunks', (t) async {
    final speaker = MenuTestSpeaker();
    final answer = List.filled(1100, '字').join();
    await pumpChat(
      t,
      reader: FakeMenuReader(),
      speaker: speaker,
      backend: (_, _, _) async => answer,
    );
    await t.enterText(find.byKey(const ValueKey('chat-input')), '測試長答案');
    await tapKey(t, 'chat-send');
    expect(speaker.utterances.length, 2);
    expect(speaker.utterances.every((line) => line.length <= 900), true);
    expect(speaker.utterances.join(), answer);
    await t.pumpWidget(const SizedBox());
  });

  for (final language in AppLanguage.values) {
    testWidgets(
      '${language.name} compact keyboard keeps voice, cancel and stop reachable',
      (t) async {
        final pending = Completer<String>();
        bool Function()? current;
        var calls = 0;
        final reader = FakeMenuReader()..phrase = '測試語音';
        final speaker = _HeldSpeaker();
        await pumpChat(
          t,
          reader: reader,
          speaker: speaker,
          language: language,
          backend: (_, _, isCurrent) {
            current = isCurrent;
            return ++calls == 1 ? pending.future : Future.value('新答案');
          },
        );
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(320, 568);
        t.view.viewInsets = const FakeViewPadding(bottom: 235);
        t.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.view.resetViewInsets);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await t.pumpAndSettle();
        final mic = find.byKey(const ValueKey('chat-mic'));
        final cancel = find.byKey(const ValueKey('chat-cancel'));
        final speech = find.byKey(const ValueKey('chat-speech'));
        final send = find.byKey(const ValueKey('chat-send'));
        void reachable(Finder finder) {
          expect(finder.hitTestable(), findsOneWidget);
          final size = t.getSize(finder);
          expect(size.width, greaterThanOrEqualTo(48));
          expect(size.height, greaterThanOrEqualTo(48));
        }

        reachable(mic);
        reachable(send);
        await t.tap(mic);
        await t.pumpAndSettle();
        expect(reader.listens, 1);
        expect(calls, 0);
        await t.tap(send);
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
        expect(calls, 1);
        expect(current!(), isTrue);
        reachable(cancel);
        await captureG15(t, 'u3-chat-${language.name}-keyboard-busy');
        await t.tap(cancel);
        await t.pumpAndSettle();
        expect(current!(), isFalse);
        pending.complete('過期答案');
        await t.pumpAndSettle();
        expect(find.text('過期答案'), findsNothing);
        await t.enterText(
          find.byKey(const ValueKey('chat-input')),
          'new question',
        );
        await t.pumpAndSettle();
        reachable(send);
        await t.tap(send);
        await t.pumpAndSettle();
        expect(calls, 2);
        expect(speaker.pending, isNotNull);
        reachable(speech);
        expect(
          find.byTooltip(
            language == AppLanguage.chinese ? '停止朗讀' : 'Stop reading',
          ),
          findsOneWidget,
        );
        await captureG15(t, 'u3-chat-${language.name}-keyboard-reading');
        await t.tap(speech);
        await t.pumpAndSettle();
        expect(speaker.pending!.isCompleted, isTrue);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }

  for (final language in AppLanguage.values) {
    testWidgets('${language.name} double text fixed composer usable', (
      t,
    ) async {
      await pumpChat(
        t,
        reader: FakeMenuReader(),
        language: language,
        backend: (_, _, _) async => 'Fixture response',
      );
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 568);
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('chat-camera')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('chat-mic')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('chat-send')).hitTestable(),
        findsOneWidget,
      );
      await t.enterText(find.byKey(const ValueKey('chat-input')), 'Question');
      await tapKey(t, 'chat-send');
      expect(find.text('Fixture response'), findsOneWidget);
      expect(t.takeException(), isNull);
      t.view.viewInsets = const FakeViewPadding(bottom: 235);
      addTearDown(t.view.resetViewInsets);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('chat-input')).hitTestable(),
        findsOneWidget,
      );
      await t.enterText(
        find.byKey(const ValueKey('chat-input')),
        'Second question',
      );
      await t.pumpAndSettle();
      final handle = t.ensureSemantics();
      expect(
        t
            .getSemantics(find.byKey(const ValueKey('chat-send')))
            .getSemanticsData()
            .hint,
        contains(
          language == AppLanguage.chinese ? '可能計入額度' : 'may use your allowance',
        ),
      );
      await expectLater(t, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
      await t.pumpWidget(const SizedBox());
    });
  }
}
