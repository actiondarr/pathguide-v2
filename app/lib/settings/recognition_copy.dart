import 'app_settings.dart';

/// Shared words for a single set of preferences. The labels describe scope;
/// they do not change which camera, speech or navigation features are running.
class RecognitionCopy {
  const RecognitionCopy(this.language);
  final AppLanguage language;
  String _t(String zh, String en) => language == AppLanguage.english ? en : zh;

  String get session => _t('今次自動播報', 'Automatic speech this session');
  String get sessionHint => _t(
    '只影響今次即時辨識。唔會改動已儲存嘅設定。',
    'Applies only to this recognition session. Your saved settings stay the same.',
  );
  String get objects => _t('所有行程：播報物件名稱', 'Speak object names across sessions');
  String get navigation => _t('導航時辨識物件', 'Recognize objects during navigation');
  String get navigationHint => _t(
    '以後導航都用呢個設定。關閉唔會停導航提示或定位需要嘅相機。',
    'Saved for future trips. Turning this off does not stop directions or the camera needed for positioning.',
  );
  String get objectsHint => _t(
    '同樣用於即時辨識同導航。冇播報唔代表前方安全。',
    'Applies to recognition and navigation. Silence does not mean the way is clear.',
  );
  String get speed => _t('播報速度', 'Speech speed');
  String get speedHint => _t(
    '會儲存 App 語速。唔會改 iPhone 讀屏語速。',
    'Saves the app’s speech speed. Does not change VoiceOver speed.',
  );
  String get sceneDetail => _t('場景描述資訊量', 'Scene description detail');

  String detailChoice(SceneDetail detail) => switch (detail) {
    SceneDetail.quick => _t('簡短摘要', 'Short summary'),
    SceneDetail.concise => _t('較長摘要', 'Longer summary'),
    SceneDetail.detailed => _t('詳盡', 'Detailed'),
  };

  /// Explains a known, disabled preference. Returning null means no preference
  /// blocks speech, not that a frame, detection, voice or safe path is ready.
  String? blockedSpeech({
    required bool objectsOn,
    bool? sessionOn,
    bool? navigationOn,
  }) {
    if (sessionOn == false && !objectsOn) {
      return _t(
        '今次自動播報同所有行程嘅物件播報都已關閉。想聽物件名稱，要開返兩項。',
        'Both speech switches are off. Turn on both to hear object names.',
      );
    }
    if (navigationOn == false && !objectsOn) {
      return _t(
        '導航物件辨識、物件播報都已關閉。要聽物件名稱，請開返兩項。',
        'Recognition and object speech are off. Turn on both to hear object names.',
      );
    }
    if (sessionOn == false) {
      return _t(
        '今次自動播報已關閉。要喺今次聽物件名稱，請開返今次自動播報。',
        'Automatic speech is off for this session. Turn it on to hear object names now.',
      );
    }
    if (navigationOn == false) {
      return _t(
        '導航物件辨識已關閉。要喺導航時聽物件名稱，請開返導航物件辨識。',
        'Object recognition during navigation is off. Turn it on to hear object names during navigation.',
      );
    }
    if (!objectsOn) {
      return _t(
        '所有行程嘅物件播報已關閉。要聽物件名稱，請開返物件播報。',
        'Object speech is off across sessions. Turn on object speech to hear object names.',
      );
    }
    return null;
  }
}
