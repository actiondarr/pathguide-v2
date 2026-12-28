import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:pathguide/tts/speech_coordinator.dart';

class _ReaderReceipt implements Speaker {
  final words = <String>[];
  @override
  Future<void> speak(String text) async => words.add(text);
  @override
  Future<void> stop() async {}
  @override
  Future<List<String>> languages() async => [];
}

void main() {
  test('reader accepted a turn, automatic status must not cover it; a real stop can', () async {
    final output = _ReaderReceipt();
    final hub = SpeechCoordinator(output);
    Future<void> cue(
      String message,
      NavigationSpeechPriority p,
      bool Function() proof,
    ) => hub.speakNavigation(
      message,
      priority: p,
      isCurrent: proof,
      onEvent: (ev) {
        if (ev == SceneSpeechEvent.submitted) {
          hub.protectScreenReaderCue(message);
        }
      },
    );
    var turnValid = true;
    await cue(
      '13 metres, turn left',
      NavigationSpeechPriority.maneuver,
      () => turnValid,
    );
    expect(hub.owner, isNull); // native acknowledgement, not audible completion
    await cue('camera checked', NavigationSpeechPriority.status, () => true);
    expect(output.words, ['13 metres, turn left']);
    turnValid = false;
    await cue(
      'stop, current position lost',
      NavigationSpeechPriority.safety,
      () => true,
    );
    expect(output.words, [
      '13 metres, turn left',
      'stop, current position lost',
    ]);
  });

  test(
    'a revoked VoiceOver stop must not suppress the newly verified route',
    () async {
      final output = _ReaderReceipt();
      final hub = SpeechCoordinator(output);
      var safetyValid = true;
      await hub.speakNavigation(
        'hold',
        priority: NavigationSpeechPriority.safety,
        isCurrent: () => safetyValid,
        onEvent: (ev) {
          if (ev == SceneSpeechEvent.submitted) {
            hub.protectScreenReaderCue('hold');
          }
        },
      );
      safetyValid = false;
      await hub.speakNavigation(
        'current turn',
        priority: NavigationSpeechPriority.maneuver,
        isCurrent: () => true,
      );
      expect(output.words, ['hold', 'current turn']);
    },
  );

  // Explicit product contract, independent of enum declaration order.
  const allowed = {
    NavigationSpeechPriority.safety: {NavigationSpeechPriority.safety},
    NavigationSpeechPriority.maneuver: {
      NavigationSpeechPriority.safety,
      NavigationSpeechPriority.maneuver,
    },
    NavigationSpeechPriority.request: {
      NavigationSpeechPriority.safety,
      NavigationSpeechPriority.maneuver,
      NavigationSpeechPriority.request,
    },
    NavigationSpeechPriority.status: {
      NavigationSpeechPriority.safety,
      NavigationSpeechPriority.maneuver,
      NavigationSpeechPriority.request,
      NavigationSpeechPriority.status,
    },
  };
  for (final incumbent in NavigationSpeechPriority.values) {
    for (final challenger in NavigationSpeechPriority.values) {
      test(
        'busy native lane: ${incumbent.name} vs ${challenger.name}',
        () async {
          final gate = Completer<void>();
          final output = _ReaderReceipt();
          final hub = SpeechCoordinator(_SlowStop(output, gate));
          var proof = true;
          final pending = hub.speakNavigation(
            'existing',
            priority: incumbent,
            isCurrent: () => proof,
          );
          expect(
            hub.canSpeakNavigation(challenger),
            allowed[incumbent]!.contains(challenger),
          );
          proof = false;
          expect(
            hub.canSpeakNavigation(challenger),
            isTrue,
            reason: 'Revoked owner cannot mask valid feedback',
          );
          gate.complete();
          await pending;
          expect(output.words, isEmpty);
        },
      );
    }
  }
  test('reader reservation ends at the limit; manual replay never depends on guessed playback time', () async {
    final output = _ReaderReceipt();
    var time = Duration.zero;
    final hub = SpeechCoordinator(output, elapsed: () => time);
    await hub.speakNavigation(
      'turn',
      priority: NavigationSpeechPriority.maneuver,
      isCurrent: () => true,
      onEvent: (event) {
        if (event == SceneSpeechEvent.submitted) {
          hub.protectScreenReaderCue('turn');
        }
      },
    );
    time = const Duration(milliseconds: 2999);
    expect(hub.canSpeakNavigation(NavigationSpeechPriority.status), isFalse);
    expect(hub.canSpeakNavigation(NavigationSpeechPriority.request), isTrue);
    time = const Duration(milliseconds: 3000);
    expect(hub.canSpeakNavigation(NavigationSpeechPriority.status), isTrue);
    await hub.speakNavigation(
      'current status',
      priority: NavigationSpeechPriority.status,
      isCurrent: () => true,
    );
    expect(output.words, ['turn', 'current status']);
  });
}

class _SlowStop implements Speaker {
  _SlowStop(this.output, this.gate);
  final _ReaderReceipt output;
  final Completer<void> gate;
  @override
  Future<void> speak(String text) => output.speak(text);
  @override
  Future<void> stop() => gate.future;
  @override
  Future<List<String>> languages() => output.languages();
}
