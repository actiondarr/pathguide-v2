import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:pathguide/ui/guide_live_question.dart';
import 'package:pathguide/tts/speech_coordinator.dart';
import 'package:pathguide/vision/detection.dart';

class Output implements Speaker {
  final words = <String>[];
  Completer<void>? speaking;
  Completer<void>? stopping;
  @override
  Future<void> speak(String text) {
    words.add(text);
    speaking = Completer<void>();
    return speaking!.future;
  }

  @override
  Future<void> stop() async {
    await stopping?.future;
    finish();
  }

  void finish() {
    if (speaking != null && !speaking!.isCompleted) speaking!.complete();
  }

  @override
  Future<List<String>> languages() async => ['en-GB'];
}

Future<void> tick() => Future<void>.delayed(Duration.zero);
void main() {
  test('expired live answer waiting on output cannot replay after lost-position cue', () async {
    final out = Output()..stopping = Completer<void>();
    final voice = SpeechCoordinator(out);
    var clock = 1000;
    var routeCurrent = true;
    final validity = expiringGuideValidity(
      observedAtMs: 1000,
      current: () => routeCurrent,
      clock: () => clock,
    );
    final answer = voice
        .channel(SpeechChannel.environment)
        .trySpeak('old answer', isCurrent: validity);
    await tick();
    clock = 4001;
    final stop = voice.speakNavigation(
      'Directions paused. Stop.',
      isCurrent: () => true,
    );
    await tick();
    out.stopping!.complete();
    await tick();
    expect(await answer, isFalse);
    expect(out.words, ['Directions paused. Stop.']);
    out.finish();
    await stop;
    expect(validity(), isFalse);
    clock = 1500;
    routeCurrent = true;
    expect(validity(), isFalse);
  });

  test('already expired answer does not claim the output lane', () async {
    final out = Output();
    final voice = SpeechCoordinator(out);
    final scene = voice.channel(SpeechChannel.scene).speak('current scene');
    await tick();
    expect(
      await voice
          .channel(SpeechChannel.environment)
          .trySpeak('expired query', isCurrent: () => false),
      isFalse,
    );
    expect(voice.owner, SpeechChannel.scene);
    expect(out.words, ['current scene']);
    out.finish();
    await scene;
  });

  test(
    'a newer observation cannot renew speech blocked on a slow stop',
    () async {
      final out = Output()..stopping = Completer<void>();
      var now = DateTime(2026);
      final voice = SpeechCoordinator(out);
      final detector = Announcer(
        speaker: voice.channel(SpeechChannel.environment),
        clock: () => now,
      );
      const frame = [
        Detection(id: 7, score: .95, cx: .5, cy: .5, w: .1, h: .1),
      ];
      detector.onFrame(frame, validFor: const Duration(milliseconds: 1));
      await tick();
      now = now.add(const Duration(milliseconds: 2));
      detector.onFrame(frame, validFor: const Duration(seconds: 3));
      out.stopping!.complete();
      await tick();
      expect(out.words, isEmpty);
      await detector.lastSpeech;
    },
  );

  test(
    'VoiceOver submission does not release the turn to an immediate object',
    () async {
      final out = Output();
      final voice = SpeechCoordinator(out);
      final turn = voice.speakNavigation('Turn left', isCurrent: () => true);
      await tick();
      voice.protectScreenReaderCue('Turn left');
      out.finish();
      await turn;
      expect(
        await voice
            .channel(SpeechChannel.environment)
            .trySpeak('Door', isCurrent: () => true),
        isFalse,
      );
      final lost = voice.speakNavigation(
        'Directions paused',
        isCurrent: () => true,
      );
      await tick();
      out.finish();
      await lost;
      expect(out.words, ['Turn left', 'Directions paused']);
    },
  );
  for (final alreadySpeaking in [true, false]) {
    test(
      'fresh object after navigation, interrupted=$alreadySpeaking',
      () async {
        final out = Output();
        final voice = SpeechCoordinator(out);
        var now = DateTime(2026);
        final detector = Announcer(
          speaker: voice.channel(SpeechChannel.environment),
          clock: () => now,
        );
        const frame = [
          Detection(id: 7, score: .95, cx: .5, cy: .5, w: .2, h: .2),
        ];
        if (alreadySpeaking) {
          detector.onFrame(frame);
          await tick();
        }
        final nav = voice.channel(SpeechChannel.navigation).speak('轉彎');
        await tick();
        if (!alreadySpeaking) detector.onFrame(frame);
        await detector.lastSpeech;
        expect(out.words.last, '轉彎');
        out.finish();
        await nav;
        await tick();
        expect(out.words.last, '轉彎');
        now = now.add(const Duration(seconds: 1));
        expect(detector.onFrame(frame), isNotNull);
        await tick();
        expect(out.words.last, '畫面中央，垃圾桶');
        out.finish();
        await detector.lastSpeech;
        expect(detector.onFrame(frame), isNull);
      },
    );
  }
  test('clearing scene status withdraws only that notice and cannot stop navigation', () async {
    final out = Output();
    final voice = SpeechCoordinator(out);
    final notice = voice.speakStatus('等候更新', isCurrent: () => true);
    await tick();
    expect(out.words, ['等候更新']);
    await voice.stopOwned(SpeechChannel.sceneStatus);
    await notice;
    final route = voice.channel(SpeechChannel.navigation).speak('導航');
    await tick();
    await voice.stopOwned(SpeechChannel.sceneStatus);
    expect(out.speaking!.isCompleted, isFalse);
    out.finish();
    await route;
  });
  test('status notice revalidates after native stop and never announces an obsolete state', () async {
    final out = Output()..stopping = Completer<void>();
    final voice = SpeechCoordinator(out);
    var current = true;
    final work = voice.speakStatus('等候更新', isCurrent: () => current);
    await tick();
    current = false;
    out.stopping!.complete();
    await work;
    expect(out.words, isEmpty);
  });
  test(
    'fresh scene waits for a local alert and submits once after it finishes',
    () async {
      final out = Output();
      final voice = SpeechCoordinator(out);
      final events = <SceneSpeechEvent>[];
      final alert = voice.channel(SpeechChannel.environment).speak('物件提示');
      await tick();
      final scene = voice.speakScene(
        '場景描述',
        isCurrent: () => true,
        onEvent: events.add,
      );
      await tick();
      expect(out.words, ['物件提示']);
      expect(events, [SceneSpeechEvent.waiting]);
      out.finish();
      await alert;
      await tick();
      expect(out.words, ['物件提示', '場景描述']);
      out.finish();
      await scene;
      expect(events, [
        SceneSpeechEvent.waiting,
        SceneSpeechEvent.submitted,
        SceneSpeechEvent.finished,
      ]);
    },
  );
  test(
    'scene cancellation withdraws its wait without stopping the local alert',
    () async {
      final out = Output();
      final voice = SpeechCoordinator(out);
      final events = <SceneSpeechEvent>[];
      final alert = voice.channel(SpeechChannel.environment).speak('物件提示');
      await tick();
      final scene = voice.speakScene(
        '舊場景',
        isCurrent: () => true,
        onEvent: events.add,
      );
      await tick();
      await voice.channel(SpeechChannel.scene).stop();
      await scene;
      expect(events.last, SceneSpeechEvent.cancelled);
      expect(out.speaking!.isCompleted, isFalse);
      out.finish();
      await alert;
      expect(out.words, ['物件提示']);
    },
  );
  test('waiting scene expires explicitly and navigation never releases stale queued speech', () async {
    final out = Output();
    final voice = SpeechCoordinator(out);
    final events = <SceneSpeechEvent>[];
    final alert = voice.channel(SpeechChannel.environment).speak('物件提示');
    await tick();
    await voice.speakScene(
      '過期場景',
      isCurrent: () => true,
      onEvent: events.add,
      waitLimit: const Duration(milliseconds: 5),
    );
    expect(events.last, SceneSpeechEvent.priorityTimeout);
    final scene = voice.speakScene(
      '舊場景',
      isCurrent: () => true,
      onEvent: events.add,
    );
    await tick();
    final route = voice.channel(SpeechChannel.navigation).speak('導航');
    await scene;
    await tick();
    await alert;
    expect(events.last, SceneSpeechEvent.navigationBlocked);
    out.finish();
    await route;
    expect(out.words, ['物件提示', '導航']);
  });
  test(
    'scene waiting behind a slow native stop revalidates before any output',
    () async {
      final out = Output()..stopping = Completer<void>();
      final voice = SpeechCoordinator(out);
      var current = true;
      final events = <SceneSpeechEvent>[];
      final scene = voice.speakScene(
        '舊場景',
        isCurrent: () => current,
        onEvent: events.add,
      );
      await tick();
      current = false;
      out.stopping!.complete();
      await scene;
      expect(out.words, isEmpty);
      expect(events, [SceneSpeechEvent.cancelled]);
    },
  );
  test(
    'navigation preempts recognition, which cannot stop or queue behind it',
    () async {
      final out = Output();
      final voice = SpeechCoordinator(out);
      final env = voice.channel(SpeechChannel.environment);
      final nav = voice.channel(SpeechChannel.navigation);
      final first = env.speak('bin');
      await tick();
      final route = nav.speak('turn left');
      await tick();
      await first;
      await env.stop();
      await env.speak('stale stairs');
      expect(out.words, ['bin', 'turn left']);
      out.finish();
      await route;
      await tick();
      expect(out.words, ['bin', 'turn left']);
      final fresh = env.speak('door');
      await tick();
      expect(out.words.last, 'door');
      out.finish();
      await fresh;
    },
  );
  test('suspending during native stop invalidates pending speech', () async {
    final out = Output()..stopping = Completer<void>();
    final voice = SpeechCoordinator(out);
    final pending = voice.channel(SpeechChannel.environment).speak('old frame');
    await tick();
    final pause = voice.suspend(true);
    out.stopping!.complete();
    await pending;
    await pause;
    await voice.channel(SpeechChannel.navigation).speak('hidden');
    expect(out.words, isEmpty);
    await voice.suspend(false);
    final fresh = voice.channel(SpeechChannel.navigation).speak('resume');
    await tick();
    expect(out.words, ['resume']);
    out.finish();
    await fresh;
  });

  test(
    'G72 user request cannot cancel preparing turn; safety can supersede both',
    () async {
      final out = Output(), hub = SpeechCoordinator(out);
      final wait = out.stopping = Completer<void>();
      final turn = hub.speakNavigation(
        'turn',
        isCurrent: () => true,
        priority: NavigationSpeechPriority.maneuver,
      );
      await tick();
      final dropped = <SceneSpeechEvent>[];
      await hub.speakNavigation(
        'repeat',
        isCurrent: () => true,
        priority: NavigationSpeechPriority.request,
        onEvent: dropped.add,
      );
      expect(dropped, [SceneSpeechEvent.cancelled]);
      final stop = hub.speakNavigation(
        'stop',
        isCurrent: () => true,
        priority: NavigationSpeechPriority.safety,
      );
      wait.complete();
      await tick();
      await tick();
      expect(out.words, ['stop']);
      out.finish();
      await turn;
      await stop;
    },
  );
}
