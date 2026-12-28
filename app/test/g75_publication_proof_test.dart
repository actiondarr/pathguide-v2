import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:pathguide/tts/speech_coordinator.dart';

class _NativeSetup implements CoordinatedSpeaker {
  final started = Completer<void>();
  final release = Completer<void>();
  final words = <String>[];
  @override
  Future<void> speak(String text) async {
    if (!started.isCompleted) started.complete();
    await release.future;
    words.add(text);
  }

  @override
  Future<bool> trySpeak(
    String text, {
    required bool Function() isCurrent,
  }) async {
    if (!started.isCompleted) started.complete();
    await release.future;
    if (!isCurrent()) return false;
    words.add(text);
    return true;
  }

  @override
  Future<void> stop() async {}
  @override
  Future<List<String>> languages() async => [];
}

class _LegacySetup implements Speaker {
  late SpeechCoordinator hub;
  final started = Completer<void>(), release = Completer<void>();
  bool Function()? receipt;
  final words = <String>[];
  @override
  Future<void> speak(String text) async {
    receipt = hub.currentPublicationProof;
    if (!started.isCompleted) started.complete();
    await release.future;
    if (receipt?.call() == true) words.add(text);
  }

  @override
  Future<void> stop() async {}
  @override
  Future<List<String>> languages() async => [];
}

void main() {
  test('G75 legacy adapter captures only actual dispatch; withdrawal is irreversible', () async {
    final output = _LegacySetup();
    final hub = output.hub = SpeechCoordinator(output);
    expect(hub.currentPublicationProof, isNull);
    var producerCurrent = true;
    final pending = hub
        .channel(SpeechChannel.environment)
        .trySpeak('object', isCurrent: () => producerCurrent);
    await output.started.future;
    final captured = output.receipt!;
    expect(captured(), isTrue);
    producerCurrent = false;
    expect(captured(), isFalse);
    expect(hub.currentPublicationProof, isNull);
    producerCurrent = true;
    expect(
      captured(),
      isFalse,
      reason: 'An old receipt never becomes current again.',
    );
    expect(hub.currentPublicationProof, isNull);
    output.release.complete();
    await pending;
    expect(output.words, isEmpty);
    expect(hub.currentPublicationProof, isNull);
    expect(captured(), isFalse);
  });

  test('G75 a valid dispatched legacy proof is revoked by stop and by normal completion', () async {
    for (final stop in [false, true]) {
      final output = _LegacySetup();
      final hub = output.hub = SpeechCoordinator(output);
      final pending = hub.speakNavigation('turn', isCurrent: () => true);
      await output.started.future;
      final captured = output.receipt!;
      expect(captured(), isTrue);
      if (stop) {
        await hub.stop();
        expect(captured(), isFalse);
        expect(hub.currentPublicationProof, isNull);
      }
      output.release.complete();
      await pending;
      expect(output.words, stop ? isEmpty : ['turn']);
      expect(captured(), isFalse);
      expect(hub.currentPublicationProof, isNull);
    }
  });

  for (final source in [SpeechChannel.environment, SpeechChannel.scene]) {
    for (final fresh in [false, true]) {
      test(
        'G75 current source proof across native setup ${source.name} fresh=$fresh',
        () async {
          final output = _NativeSetup();
          final hub = SpeechCoordinator(output);
          var valid = true;
          final events = <SceneSpeechEvent>[];
          final request = source == SpeechChannel.scene
              ? hub.speakScene(
                  'test cue',
                  isCurrent: () => valid,
                  onEvent: events.add,
                )
              : hub
                    .channel(source)
                    .trySpeak('test cue', isCurrent: () => valid);
          await output.started.future;
          valid = fresh;
          output.release.complete();
          await request;
          expect(output.words, fresh ? ['test cue'] : isEmpty);
          if (source == SpeechChannel.scene) {
            expect(
              events.last,
              fresh ? SceneSpeechEvent.finished : SceneSpeechEvent.cancelled,
            );
          }
        },
      );
    }
  }
}
