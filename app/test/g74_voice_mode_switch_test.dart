import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/route_speech.dart';
import 'package:pathguide/tts/flutter_tts_speaker.dart';

class _Route extends StatefulWidget {
  const _Route({super.key});
  @override
  State<_Route> createState() => _RouteState();
}

class _RouteState extends State<_Route> with RouteSpeech<_Route> {
  @override
  final routeSpeaker = FlutterTtsSpeaker();
  @override
  bool get speechAllowed => true;
  final receipts = <(String, bool)>[];
  @override
  void onSpeechSubmitted(String message, {required bool voiceOver}) =>
      receipts.add((message, voiceOver));
  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  for (final cfg in [(false, true), (true, true), (false, false)]) {
    final (revoked, supportsAnnounce) = cfg;
    testWidgets(
      'screen reader takes over during native preparation; revoked=$revoked supported=$supportsAnnounce',
      (t) async {
        const channel = MethodChannel('flutter_tts');
        final platform =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final delayed = Completer<void>();
        bool entered = false;
        final native = <String>[], ax = <String>[];
        platform.setMockMethodCallHandler(channel, (c) async {
          if (c.method == 'setSpeechRate') {
            entered = true;
            await delayed.future;
          }
          if (c.method == 'getLanguages') return ['zh-HK', 'en-US'];
          if (c.method == 'speak') {
            native.add(c.arguments as String);
            scheduleMicrotask(
              () => platform.handlePlatformMessage(
                channel.name,
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('speak.onComplete'),
                ),
                (_) {},
              ),
            );
          }
          return 1;
        });
        platform.setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility,
          (m) async {
            if (m is Map && m['type'] == 'announce') {
              ax.add(m['data']['message'] as String);
            }
            return null;
          },
        );
        addTearDown(() {
          platform.setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          );
          platform.setMockMethodCallHandler(channel, null);
        });
        final key = GlobalKey<_RouteState>();
        final reader = ValueNotifier(false);
        addTearDown(reader.dispose);
        await t.pumpWidget(
          MaterialApp(
            home: ValueListenableBuilder<bool>(
              valueListenable: reader,
              builder: (ctx, on, _) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  accessibleNavigation: on,
                  supportsAnnounce: supportsAnnounce,
                ),
                child: _Route(key: key),
              ),
            ),
          ),
        );
        var current = true, words = 'old words';
        unawaited(
          key.currentState!.speakBoundRouteMessage(
            words,
            isCurrent: () => current,
            latestText: () => words,
          ),
        );
        await t.pumpAndSettle();
        expect(entered, isTrue);
        reader.value = true;
        words = 'new verified words';
        current = !revoked;
        await t.pump();
        delayed.complete();
        await t.pumpAndSettle();
        expect(
          native,
          isEmpty,
          reason: 'Never submit stale app TTS on the reader lane',
        );
        expect(
          ax,
          revoked || !supportsAnnounce ? isEmpty : ['new verified words'],
        );
        expect(
          key.currentState!.receipts,
          revoked || !supportsAnnounce
              ? isEmpty
              : [('new verified words', true)],
        );
      },
    );
  }
}
