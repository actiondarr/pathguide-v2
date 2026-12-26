// Display only. Reading these values never polls a service, opens the camera,
// changes a preference or changes the priority of navigation speech.
import '../scene/live_scene_controller.dart';

/// State what is sent before the user chooses. Do not imply that the camera
/// can establish that the person is stopped or that a path is clear.
String guideSceneConsent({required bool english, required bool navigation}) {
  final lead = english ? 'Stop in a safe place first. ' : '請先喺合適位置停低。';
  final nav = navigation
      ? (english
            ? 'Trip directions pause. Your position must be checked again before directions resume. '
            : '導航方向會暫停。停止描述後，要重新核對位置先有方向。')
      : '';
  return lead +
      nav +
      (english
          ? 'With your agreement, photos from the active camera go to Qwen when the view is stable and changes. Trial and cost limits apply. Ordinary object announcements pause during descriptions. If the wait reaches five seconds or the service is unavailable, local object announcements follow your existing settings. This does not mean the path is clear. Stop descriptions at any time.'
          : '同意後，畫面穩定而有明顯變化時，相片會傳到 Qwen 分析。服務受試驗額度同費用限制。描述期間暫停一般物件播報。等候達五秒或服務不可用時，會按原有設定播報本機辨識到嘅物件。冇提示唔代表前路暢通。你可以隨時停止描述。');
}

String guideSceneHoldMessage(bool english) => english
    ? 'Scene descriptions active. Remain stopped. Stop descriptions to recheck your position.'
    : '正使用場景描述。請停留原地。停止描述後再核對位置。';

// Mirrors the existing controller's setAutomatic condition. This presentation
// check cannot enable anything the controller would refuse.
bool guideSceneMayStart(LiveSceneController scene) =>
    !scene.restricted &&
    !scene.usageUnknown &&
    scene.attempts < scene.maxSessionAttempts;

({String label, String? hint}) guideSceneCopy({
  required bool english,
  required bool configured,
  required bool running,
  required bool ready,
  required LiveSceneController scene,
  bool permissionDenied = false,
  bool startFailed = false,
}) {
  String t(String zh, String en) => english ? en : zh;
  String? state, hint;
  if (!configured) {
    state = t('場景描述未啟用', 'Scene descriptions unavailable');
    hint = t(
      '此版本未啟用場景描述。',
      'Scene descriptions are not enabled in this build.',
    );
  } else if (permissionDenied) {
    state = t('場景描述需要相機權限', 'Camera permission needed for descriptions');
    hint = t(
      '請喺系統設定允許相機。返回後要等相機就緒。',
      'Allow camera access in Settings. Return and wait for the camera to be ready.',
    );
  } else if (scene.stopReason == 'budget-reserve' ||
      scene.stopReason == 'daily-count' ||
      scene.stopReason == 'trial-count' ||
      scene.attempts >= scene.maxSessionAttempts) {
    state = t('場景描述已到用量上限', 'Scene description limit reached');
    hint = t(
      '暫停新描述。要有可用額度先可再用。',
      'New descriptions are paused until an allowance is available.',
    );
  } else if (scene.stopReason == 'window-expired' ||
      {
        'unauthenticated',
        'permission-denied',
        'app-check-unavailable',
        'not-configured',
      }.contains(scene.failure)) {
    state = t('場景服務未獲許可', 'Scene service not authorised');
    hint = t(
      '帳號或裝置未獲場景服務許可。要核對許可先可再用。',
      'The service has not authorised this account or device. Check access before using it again.',
    );
  } else if (scene.usageUnknown) {
    state = t('場景描述用量待核對', 'Scene usage not confirmed');
    hint = t(
      '上一次用量未能確認。核對前唔會再取新描述。',
      'Usage for the last request is unknown. No new description will be requested until this is checked.',
    );
  } else if ({
    'network-request-failed',
    'network-error',
    'offline',
  }.contains(scene.failure)) {
    state = t('場景服務連線失敗', 'Scene connection failed');
    hint = t(
      '請檢查網絡。未有新描述。',
      'Check the connection. There is no new description.',
    );
  } else if (scene.restricted) {
    state = t('場景描述暫停', 'Scene descriptions paused');
    hint = t(
      '場景服務暫停新描述，需要核對服務狀態。',
      'New descriptions are paused. Service status needs to be checked.',
    );
  } else if (startFailed || scene.failure == 'unavailable') {
    state = t('場景服務暫不可用', 'Scene service unavailable');
    hint = t(
      '暫時未有新描述。原因未確認。',
      'There is no new description. The cause is not confirmed.',
    );
  } else if (!ready && !running) {
    state = t('場景描述未就緒', 'Scene descriptions not ready');
    hint = t(
      '請等相機同目前任務就緒，再開場景描述。',
      'Wait until the camera and the current task are ready, then start descriptions.',
    );
  }
  // The action still stops the session when the service has paused analysis.
  if (running) {
    return (
      label: t('停止描述', 'Stop descriptions'),
      hint: hint == null
          ? t(
              '請停留原地聽描述。按兩下停止本次描述。',
              'Stay stopped to listen. Double-tap to stop this session.',
            )
          : (english ? '$state. $hint' : '$state。$hint'),
    );
  }
  if (ready &&
      configured &&
      !permissionDenied &&
      guideSceneMayStart(scene) &&
      (startFailed ||
          {
            'network-request-failed',
            'network-error',
            'offline',
            'unavailable',
          }.contains(scene.failure))) {
    return (label: t('重試場景描述', 'Retry scene descriptions'), hint: hint);
  }
  return (label: state ?? t('場景描述', 'Scene descriptions'), hint: hint);
}
