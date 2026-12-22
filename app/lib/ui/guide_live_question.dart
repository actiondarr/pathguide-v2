import 'package:flutter/material.dart';

import '../settings/app_settings.dart';
import '../vision/platform_vision.dart';
import '../vision/question_intent.dart';
import '../vision/recognition_question.dart';
import '../vision/recognition_session.dart';
import '../vision/vision_source.dart';
import 'recognition_question_dialog.dart';

typedef GuideQuestionAnswer = ({String text, bool Function() isCurrent});

/// A delayed stop/speech queue cannot resurrect an expired observation. Once
/// invalid, an answer stays invalid even if the next view happens to match.
bool Function() expiringGuideValidity({
  required int observedAtMs,
  required bool Function() current,
  int Function()? clock,
}) {
  // Real elapsed time must not be extended by a backwards wall clock change.
  final startedAt = DateTime.now().millisecondsSinceEpoch;
  final elapsed = Stopwatch()..start();
  final now = clock ?? (() => startedAt + elapsed.elapsedMilliseconds);
  var valid = true;
  return () {
    final age = now() - observedAtMs;
    return valid =
        valid &&
        age >= 0 &&
        age < FrameFreshness.lifetime.inMilliseconds &&
        current();
  };
}

/// Reuses the foreground owner's detections and existing question dialog.
Future<GuideQuestionAnswer?> askLiveGuideQuestion(
  BuildContext context, {
  required RecognitionSession session,
  required AppSettings settings,
  required bool voiceAvailable,
  required bool Function() taskCurrent,
}) async {
  final source = session.source;
  final epoch = session.evidenceEpoch;
  final english = settings.language == AppLanguage.english;
  final threshold = settings.speakThreshold;
  bool active() =>
      context.mounted &&
      taskCurrent() &&
      session.ready &&
      session.evidenceEpoch == epoch &&
      source != null &&
      identical(source, session.source);

  VisionFrame? freshFrame() {
    final frame = session.frame;
    final observed = frame?.observedAtMs;
    if (!active() || observed == null) return null;
    final age = DateTime.now().millisecondsSinceEpoch - observed;
    return age >= 0 && age < FrameFreshness.lifetime.inMilliseconds
        ? frame
        : null;
  }

  if (!active()) return null;
  final result = await showDialog<RecognitionSelection>(
    context: context,
    builder: (_) => RecognitionQuestionDialog(
      english: english,
      voiceAvailable: voiceAvailable,
      interpret: questionAiAvailable ? interpretRecognitionQuestion : null,
      beginEvidence: () {
        final first = freshFrame();
        if (first == null) return null;
        final evidence = recognitionEvidence(first.detections, threshold);
        if (evidence.isEmpty) return null;
        var stillValid = true;
        return () {
          final latest = freshFrame();
          return stillValid =
              stillValid &&
              settings.speakThreshold == threshold &&
              latest != null &&
              sameRecognitionView(
                evidence,
                recognitionEvidence(latest.detections, threshold),
              );
        };
      },
    ),
  );
  if (result == null || !active()) return null;
  final frame = freshFrame();
  if (frame == null || result.evidenceCurrent?.call() == false) {
    return (
      text: questionViewExpired(english),
      isCurrent: expiringGuideValidity(
        observedAtMs: DateTime.now().millisecondsSinceEpoch,
        current: active,
      ),
    );
  }
  final selected = result.question.label;
  if (source is PlatformVision &&
      selected != null &&
      !source.classIds.contains(selected.id)) {
    return (
      text: english
          ? 'This model does not support that object.'
          : '目前模型未支援呢類物件。',
      isCurrent: expiringGuideValidity(
        observedAtMs: frame.observedAtMs!,
        current: active,
      ),
    );
  }
  final answerView = recognitionEvidence(frame.detections, threshold);
  return (
    text: result.question.answer(
      frame.detections,
      threshold: threshold,
      english: english,
    ),
    isCurrent: expiringGuideValidity(
      observedAtMs: frame.observedAtMs!,
      current: () {
        final latest = freshFrame();
        return latest != null &&
            sameRecognitionView(
              answerView,
              recognitionEvidence(latest.detections, threshold),
            ) &&
            settings.speakThreshold == threshold &&
            result.evidenceCurrent?.call() != false;
      },
    ),
  );
}
