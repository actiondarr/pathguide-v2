import 'package:flutter/material.dart';

import '../settings/app_settings.dart';
import '../vision/platform_vision.dart';
import '../vision/pilot_frame_capabilities.dart';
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

/// An initialized camera is not proof of fresh evidence. Empty detections
/// are still evidence of a completed healthy inference.
bool freshQuestionTimestamp(int? observed, int now) =>
    observed != null &&
    now - observed >= 0 &&
    now - observed < FrameFreshness.lifetime.inMilliseconds;

bool guideQuestionReady(
  RecognitionSession session, {
  required bool taskCurrent,
}) =>
    taskCurrent &&
    session.requested &&
    session.ready &&
    session.source != null &&
    freshQuestionTimestamp(
      session.frame?.oldestEvidenceAtMs,
      session.clock().millisecondsSinceEpoch,
    );

/// Reuses the foreground owner's detections and existing question dialog.
Future<GuideQuestionAnswer?> askLiveGuideQuestion(
  BuildContext context, {
  required RecognitionSession session,
  required AppSettings settings,
  required bool voiceAvailable,
  required bool Function() taskCurrent,
  int Function()? clock,
}) async {
  final now = clock ?? (() => session.clock().millisecondsSinceEpoch);
  final source = session.source;
  final epoch = session.evidenceEpoch;
  final english = settings.language == AppLanguage.english;
  final threshold = settings.speakThreshold;
  bool taskActive() =>
      context.mounted &&
      taskCurrent() &&
      session.requested &&
      source != null &&
      identical(source, session.source);
  bool active() =>
      taskActive() && session.ready && session.evidenceEpoch == epoch;

  VisionFrame? freshFrame() {
    final frame = session.frame;
    final observed = frame?.oldestEvidenceAtMs;
    if (!active() || observed == null) return null;
    final age = now() - observed;
    return age >= 0 && age < FrameFreshness.lifetime.inMilliseconds
        ? frame
        : null;
  }

  if (freshFrame() == null) return null;
  final result = await showDialog<RecognitionSelection>(
    context: context,
    builder: (_) => RecognitionQuestionDialog(
      backLabel: english ? 'Back to guidance' : '返回導航',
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
  if (result == null || !taskActive()) return null;
  final frame = freshFrame();
  if (frame == null || result.evidenceCurrent?.call() == false) {
    return (
      text: questionViewExpired(english),
      isCurrent: expiringGuideValidity(
        observedAtMs: now(),
        clock: clock,
        current: taskActive,
      ),
    );
  }
  final selected = result.question.label;
  if (source is PlatformVision &&
      selected != null &&
      !(frame.observedClassIds ?? source.classIds.toSet()).contains(
        selected.id,
      )) {
    return (
      text:
          (PilotFrameCapabilities.forMode(frame.modelMode) ??
                  source.classIds.toSet())
              .contains(selected.id)
          ? (english
                ? 'No fresh result for that object yet.'
                : '暫時未有呢類物件嘅最新辨識結果。')
          : (english
                ? 'This model does not support that object.'
                : '目前模型未支援呢類物件。'),
      isCurrent: expiringGuideValidity(
        observedAtMs: frame.oldestEvidenceAtMs!,
        clock: clock,
        current: active,
      ),
    );
  }
  if (selected == null &&
      frame.modelMode != null &&
      source is PlatformVision &&
      frame.observedClassIds?.length !=
          (PilotFrameCapabilities.forMode(frame.modelMode)?.length ??
              source.classIds.length)) {
    return (
      text: english
          ? 'The two models have not both checked a fresh view yet. Hold the phone steady and try again.'
          : '兩個模型未有齊最新畫面結果，請保持手機穩定再試。',
      isCurrent: expiringGuideValidity(
        observedAtMs: frame.oldestEvidenceAtMs!,
        clock: clock,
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
      observedAtMs: frame.oldestEvidenceAtMs!,
      clock: clock,
      current: () {
        final latest = freshFrame();
        return latest != null &&
            (selected == null
                ? latest.modelMode == null ||
                      (source is PlatformVision &&
                          latest.observedClassIds?.length ==
                              (PilotFrameCapabilities.forMode(latest.modelMode)
                                      ?.length ??
                                  source.classIds.length))
                : latest.observedClassIds == null ||
                      latest.observedClassIds!.contains(selected.id)) &&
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
