import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/feedback/feedback_trace.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/environment_speaker.dart';
import 'package:pathguide/tts/flutter_tts_speaker.dart';
import 'package:pathguide/tts/speech_coordinator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final scenario in ['old-frame', 'reader-change', 'positive']) {
    test(
      'G75 standalone object output: $scenario rechecks at true native audio submit',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final mode = AppSettings.memory();
        final feedback = FeedbackTrace(mode, 'synthetic test');
        addTearDown(feedback.dispose);
        addTearDown(mode.dispose);
        final tts = FlutterTtsSpeaker();
        final submitted = <String>[];
        final announced = <String>[];
        final gate = Completer<void>(), waiting = Completer<void>();
        bool held = false, reader = false, current = true;
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const channel = MethodChannel('flutter_tts');
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getLanguages') {
            return ['zh-HK', 'en-US', 'yue-HK'];
          }
          if (call.method == 'setSharedInstance' && held) {
            if (!waiting.isCompleted) waiting.complete();
            await gate.future;
          }
          if (call.method == 'speak') {
            submitted.add(call.arguments as String);
            scheduleMicrotask(
              () => messenger.handlePlatformMessage(
                'flutter_tts',
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('speak.onComplete'),
                ),
                (_) {},
              ),
            );
          }
          return 1;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        expect(await tts.initialize(), isNotNull);
        final voice = SpeechCoordinator(
          EnvironmentSpeaker(
            tts: FeedbackTts(feedback, tts),
            screenReaderActive: () => reader,
            announce: (text) async => announced.add(text),
          ),
        );
        held = true;
        final sentence = voice
            .channel(SpeechChannel.environment)
            .trySpeak('畫面中央，椅', isCurrent: () => current);
        await waiting.future.timeout(const Duration(seconds: 2));
        if (scenario == 'old-frame') current = false;
        if (scenario == 'reader-change') reader = true;
        held = false;
        gate.complete();
        final result = await sentence.timeout(const Duration(seconds: 2));
        expect(announced, isEmpty);
        expect(submitted, scenario == 'positive' ? ['畫面中央，椅'] : isEmpty);
        expect(result, scenario == 'positive');
        if (scenario == 'reader-change') {
          final fresh = await voice
              .channel(SpeechChannel.environment)
              .trySpeak('新畫面', isCurrent: () => current);
          expect(fresh, isTrue);
          expect(announced, ['新畫面']);
          expect(submitted, isEmpty);
        }
      },
    );
  }
}
