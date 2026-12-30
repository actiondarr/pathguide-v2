import 'package:flutter/material.dart';

import '../settings/app_settings.dart';
import '../vision/recognition_session.dart';

/// Presentation states derived from the existing camera owner. Initialization
/// success is not itself evidence of a current recognition frame.
enum GuideRecognitionPhase {
  off,
  paused,
  starting,
  waiting,
  active,
  checking,
  expired,
  permission,
  unavailable,
}

GuideRecognitionPhase guideRecognitionPhase(
  RecognitionSession session, {
  required bool enabled,
  required bool taskActive,
  bool supported = true,
  bool routeViewBlocked = false,
  bool routeCameraStarting = false,
  String? routeCameraFailure,
}) {
  if (!enabled) return GuideRecognitionPhase.off;
  if (!taskActive) return GuideRecognitionPhase.paused;
  if (!supported) return GuideRecognitionPhase.unavailable;
  if (routeCameraFailure != null) {
    return guidePermissionFailure(routeCameraFailure)
        ? GuideRecognitionPhase.permission
        : GuideRecognitionPhase.unavailable;
  }
  if (routeCameraStarting) return GuideRecognitionPhase.starting;
  if (routeViewBlocked || session.cameraHealthNotice != null) {
    return GuideRecognitionPhase.checking;
  }
  final diagnostic = session.diagnosticCameraState;
  if (diagnostic == 'expired') return GuideRecognitionPhase.expired;
  if (session.modelControlNotice != null) {
    return session.modelPaused
        ? GuideRecognitionPhase.paused
        : GuideRecognitionPhase.waiting;
  }
  if (session.failureNotice != null) {
    return guidePermissionFailure(session.failureNotice!)
        ? GuideRecognitionPhase.permission
        : GuideRecognitionPhase.unavailable;
  }
  if (session.requested && session.ready && session.frame != null) {
    return GuideRecognitionPhase.active;
  }
  if (session.requested && session.ready) return GuideRecognitionPhase.waiting;
  if (diagnostic != 'stopped' &&
      diagnostic != 'startingOrUnavailable' &&
      diagnostic != 'waitingFrame') {
    return GuideRecognitionPhase.checking;
  }
  return GuideRecognitionPhase.starting;
}

bool guidePermissionFailure(String message) => RegExp(
  r'permission|camera_denied|denied|權限|允許.*相機',
  caseSensitive: false,
).hasMatch(message);

String guideRecognitionLabel(
  GuideRecognitionPhase phase,
  AppLanguage language, {
  bool sharedRouteCameraRunning = false,
}) {
  final english = language == AppLanguage.english;
  String t(String zh, String en) => english ? en : zh;
  return switch (phase) {
    GuideRecognitionPhase.off =>
      sharedRouteCameraRunning
          ? t('物件辨識已關閉；定位鏡頭仍開啟', 'Object recognition off; route camera on')
          : t('物件辨識已關閉', 'Object recognition off'),
    GuideRecognitionPhase.paused => t('物件辨識已暫停', 'Object recognition paused'),
    GuideRecognitionPhase.starting => t(
      '物件辨識準備中',
      'Starting object recognition',
    ),
    GuideRecognitionPhase.waiting => t('等候最新辨識畫面', 'Waiting for a fresh frame'),
    GuideRecognitionPhase.active => t('物件辨識運作中', 'Object recognition active'),
    GuideRecognitionPhase.checking => t(
      '畫面核對中，辨識暫停',
      'Checking view; recognition paused',
    ),
    GuideRecognitionPhase.expired => t('辨識畫面已過期', 'Recognition frame expired'),
    GuideRecognitionPhase.permission => t(
      '未有相機權限，請檢查設定',
      'Camera permission required; check Settings',
    ),
    GuideRecognitionPhase.unavailable => t(
      '物件辨識暫時不可用',
      'Object recognition unavailable',
    ),
  };
}

/// Bounded by GuideCameraStage's information/ribbon viewport. No independent
/// live announcements: the existing navigation/speech owner retains priority.
class GuideRecognitionStatus extends StatelessWidget {
  const GuideRecognitionStatus({
    super.key,
    required this.phase,
    required this.language,
    this.sharedRouteCameraRunning = false,
    this.summary,
    this.detail,
  });
  final GuideRecognitionPhase phase;
  final AppLanguage language;
  final bool sharedRouteCameraRunning;
  final String? summary, detail;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        guideRecognitionLabel(
          phase,
          language,
          sharedRouteCameraRunning: sharedRouteCameraRunning,
        ),
        key: const ValueKey('guide-recognition-state'),
        textAlign: TextAlign.center,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      if (phase == GuideRecognitionPhase.active && summary != null)
        Text(summary!, textAlign: TextAlign.center),
      if (detail != null && detail!.isNotEmpty)
        Text(detail!, textAlign: TextAlign.center),
    ],
  );
}

/// Actual retry for the existing owner only. Do not display a new action for
/// routine initializing/healthy waiting, orientation changes or preference off.
Widget? guideRecognitionRetry({
  required RecognitionSession session,
  required bool enabled,
  required bool taskActive,
  required AppLanguage language,
}) {
  if (!enabled ||
      !taskActive ||
      session.modelControlNotice != null ||
      session.failureNotice == null) {
    return null;
  }
  return guideCameraRetryButton(language: language, onPressed: session.retry);
}

Widget guideCameraRetryButton({
  required AppLanguage language,
  required VoidCallback onPressed,
  bool stop = false,
  bool camera = false,
}) {
  final english = language == AppLanguage.english;
  final label = english
      ? (stop
            ? 'Retry camera stop'
            : camera
            ? 'Retry camera'
            : 'Retry object recognition')
      : (stop
            ? '重試停止相機'
            : camera
            ? '重試開相機'
            : '重試物件辨識');
  return LayoutBuilder(
    builder: (context, constraints) {
      // The middle side action has little width on 2x compact screens. A
      // short visible label avoids squeezing the guidance viewport. Tooltip
      // and semantic label preserve exactly which operation is retried.
      final compact =
          MediaQuery.sizeOf(context).width < 350 ||
          MediaQuery.sizeOf(context).height < 580 ||
          MediaQuery.textScalerOf(context).scale(16) > 24;
      final short = english
          ? (stop
                ? 'Retry stop'
                : camera
                ? 'Camera'
                : 'Retry')
          : (stop
                ? '重試停止'
                : camera
                ? '開相機'
                : '重試物件');
      return Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: OutlinedButton(
          key: const ValueKey('guide-camera-retry'),
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            minimumSize: const Size(44, 44),
          ),
          child: Text(
            compact ? short : label,
            semanticsLabel: label,
            textAlign: TextAlign.center,
          ),
        ),
      );
    },
  );
}
