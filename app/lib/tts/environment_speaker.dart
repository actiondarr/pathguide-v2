import 'announcer.dart';

/// One output route for both requested results and automatic announcements.
/// The screen reader and TTS must never read the same result simultaneously.
class EnvironmentSpeaker implements CoordinatedSpeaker {
  EnvironmentSpeaker({
    required this.tts,
    required this.screenReaderActive,
    required this.announce,
    this.announceChecked,
    this.translate,
  });

  final Speaker tts;
  final bool Function() screenReaderActive;
  final Future<void> Function(String) announce;
  final Future<bool> Function(String, bool Function())? announceChecked;
  final String Function(String)? translate;

  @override
  Future<void> speak(String text) async {
    await trySpeak(text, isCurrent: () => true);
  }

  @override
  Future<bool> trySpeak(
    String text, {
    required bool Function() isCurrent,
  }) async {
    final reader = screenReaderActive();
    bool live() => isCurrent() && screenReaderActive() == reader;
    if (!live()) return false;
    text = translate?.call(text) ?? text;
    if (!live()) return false;
    if (reader) {
      final checked = announceChecked;
      if (checked != null) return checked(text, live);
      await announce(text);
      return live();
    }
    final output = tts;
    if (output is CoordinatedSpeaker) {
      // The same source/route proof reaches the actual native audio submit.
      return output.trySpeak(text, isCurrent: live);
    }
    // Compatibility for synchronous substitutes. Production FeedbackTts
    // delegates to FlutterTtsSpeaker.speakIfCurrent.
    if (!live()) return false;
    await output.speak(text);
    return live();
  }

  @override
  Future<void> stop() => tts.stop();

  @override
  Future<List<String>> languages() => tts.languages();
}
