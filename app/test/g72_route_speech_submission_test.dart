import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/route_speech.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:pathguide/tts/flutter_tts_speaker.dart';

class _Surface extends StatefulWidget {
  const _Surface({super.key, required this.tts});
  final FlutterTtsSpeaker tts;
  @override
  State<_Surface> createState() => _SurfaceState();
}

class _SurfaceState extends State<_Surface> with RouteSpeech<_Surface> {
  @override
  late final routeSpeaker = widget.tts;
  @override
  bool get speechAllowed => true;
  final submitted = <String>[];
  @override
  void onSpeechSubmitted(String m, {required bool voiceOver}) {
    submitted.add(m);
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

// flutter_tts's platform adapter skips this audio category on macOS. Inject
// just this adapter await; production RouteSpeech/FlutterTtsSpeaker are real.
class _CategoryDelay extends FlutterTts {
  _CategoryDelay(this.delay);
  final Future<void> Function() delay;
  @override
  Future<dynamic> setIosAudioCategory(
    IosTextToSpeechAudioCategory category,
    List<IosTextToSpeechAudioCategoryOptions> options, [
    IosTextToSpeechAudioMode mode = IosTextToSpeechAudioMode.defaultMode,
  ]) async {
    await delay();
    return 1;
  }
}

void main() {
  for (final method in [
    'setSpeechRate',
    'setLanguage',
    'setSharedInstance',
    'setIosAudioCategory',
  ]) {
    testWidgets(
      'G72 shared route speech expires while native $method is preparing',
      (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final channel = const MethodChannel('flutter_tts');
        final words = <String>[];
        final delayed = Completer<void>();
        bool hold = true, current = true;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == method && hold) {
            hold = false;
            await delayed.future;
          }
          if (call.method == 'getLanguages') return ['zh-HK', 'en-US'];
          if (call.method == 'speak') {
            words.add(call.arguments as String);
            scheduleMicrotask(() {
              messenger.handlePlatformMessage(
                channel.name,
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('speak.onComplete'),
                ),
                (_) {},
              );
            });
          }
          return 1;
        });
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          messenger.setMockMethodCallHandler(channel, null);
        });
        final key = GlobalKey<_SurfaceState>();
        final tts = FlutterTtsSpeaker(
          tts: method == 'setIosAudioCategory'
              ? _CategoryDelay(() async {
                  if (hold) {
                    hold = false;
                    await delayed.future;
                  }
                })
              : null,
        );
        await t.pumpWidget(
          MaterialApp(
            home: _Surface(key: key, tts: tts),
          ),
        );
        unawaited(key.currentState!.say('old turn', isCurrent: () => current));
        await t.pumpAndSettle();
        expect(
          hold,
          isFalse,
          reason: 'Native preparation must actually be blocked',
        );
        current = false;
        delayed.complete();
        await t.pumpAndSettle();
        expect(
          words,
          isEmpty,
          reason: 'No late native turn after its witness expired',
        );
        expect(
          key.currentState!.submitted,
          isEmpty,
          reason: 'A queue is not submission evidence',
        );
        current = true;
        unawaited(
          key.currentState!.say('new verified turn', isCurrent: () => current),
        );
        await t.pumpAndSettle();
        expect(words, ['new verified turn']);
        expect(key.currentState!.submitted, ['new verified turn']);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
}
