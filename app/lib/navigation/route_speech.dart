import 'package:flutter/widgets.dart';

import '../tts/announcer.dart';
import '../tts/flutter_tts_speaker.dart';
import '../ui/screen_reader.dart';

/// Only the newest cue may speak after a delayed TTS stop.
mixin RouteSpeech<T extends StatefulWidget> on State<T> {
  Speaker get routeSpeaker;
  bool get speechAllowed;
  int _speechEpoch = 0;
  int get speechEpoch => _speechEpoch;
  void invalidateSpeech() => _speechEpoch++;
  void onSpeechSubmitted(String message, {required bool voiceOver}) {}

  Future<void> stopSpeech() async {
    invalidateSpeech();
    await routeSpeaker.stop();
  }

  Future<void> say(String message, {bool Function()? isCurrent}) =>
      speakBoundRouteMessage(message, isCurrent: isCurrent);

  /// The exact publication's authorisation survives through native TTS
  /// preparation. A request which never reaches speak isn't a submission.
  Future<void> speakBoundRouteMessage(
    String message, {
    bool Function()? isCurrent,
    String? Function()? latestText,
    void Function(Object)? onFailure,
  }) async {
    if (!mounted || !speechAllowed || isCurrent?.call() == false) return;
    final ticket = ++_speechEpoch;
    bool current() =>
        mounted &&
        speechAllowed &&
        ticket == _speechEpoch &&
        (isCurrent?.call() ?? true);
    String? words() => latestText == null ? message : latestText();
    bool usingReader() => mounted && MediaQuery.accessibleNavigationOf(context);
    Future<void> submitToReader() async {
      if (!current() ||
          !usingReader() ||
          !MediaQuery.supportsAnnounceOf(context)) {
        return;
      }
      final actual = words();
      if (actual == null || !current()) return;
      onSpeechSubmitted(actual, voiceOver: true);
      await context.announceToScreenReader(actual);
    }

    try {
      if (usingReader()) {
        await submitToReader();
        return;
      }
      await routeSpeaker.stop();
      if (!current()) return;
      if (usingReader()) {
        await submitToReader();
        return;
      }
      final speaker = routeSpeaker;
      if (speaker is FlutterTtsSpeaker) {
        var submitted = false;
        await speaker.speakLatestIfCurrent(
          words,
          isCurrent: () => current() && !usingReader(),
          onSubmit: (actual) {
            submitted = true;
            onSpeechSubmitted(actual, voiceOver: false);
          },
        );
        // VoiceOver can turn on while the plugin initializes native audio.
        // Change lanes only before native submission, never replay both.
        if (!submitted && current() && usingReader()) await submitToReader();
      } else {
        final actual = words();
        if (actual == null || !current()) return;
        onSpeechSubmitted(actual, voiceOver: false);
        await speaker.speak(actual);
      }
    } catch (error) {
      onFailure?.call(error);
      // The current status remains accessible in the page.
    }
  }
}
