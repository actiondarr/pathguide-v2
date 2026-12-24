/// Ephemeral view-quality hints; neither a heading nor a safe-path certificate.
enum CameraViewIssue {
  clear,
  viewChanged,
  shake,
  deviation,
  lowLight,
  lowDetail,
  unavailable;

  static CameraViewIssue? parse(Object? value) {
    if (value == null) return null; // older test/Android sources
    return values.where((e) => e.name == value).firstOrNull ?? unavailable;
  }

  String get message => switch (this) {
    clear || viewChanged => '正在重新取得新畫面。',
    shake => '鏡頭晃動，辨識暫停。請保持手機穩定。',
    deviation => '手機偏離直向位置，辨識暫停。請保持手機頂部向上、鏡頭向前。',
    lowLight => '畫面太暗，辨識暫停。請在安全位置改善光線。',
    lowDetail => '畫面細節不足，辨識暫停。請檢查鏡頭有冇遮擋。',
    unavailable => '未能核對鏡頭狀態，辨識暫停。請保持手機穩定。',
  };
}

/// Reject bad evidence straight away; announce only a persistent interruption.
/// Two fresh healthy samples separated by time are needed after any bad one.
/// Explicit stops own the camera lease, not this gate.
class CameraHealthGate {
  static const settleMs = 350;
  static const persistentMs = 600;
  static const maxClearGapMs = 1500;
  int? _last, _badSince, _clearSince;
  CameraViewIssue? issue;
  bool get blocked => issue != null;
  bool get persistent => blocked && _last! - _badSince! >= persistentMs;

  bool accept(CameraViewIssue? sample, int? capturedMs) {
    if (sample == null || capturedMs == null) return !blocked && _last == null;
    if (_last != null && capturedMs <= _last!) return false;
    if (_last != null && capturedMs - _last! > maxClearGapMs) {
      _clearSince = null;
    }
    _last = capturedMs;
    // A new, healthy view invalidates previous detections and the pending
    // answer, but does not indicate a camera impairment. Never use this
    // notification as a recovered inference frame after a real obstruction.
    if (sample == CameraViewIssue.viewChanged) return false;
    if (sample != CameraViewIssue.clear) {
      _badSince ??= capturedMs;
      _clearSince = null;
      issue = sample;
      return false;
    }
    if (!blocked) return true;
    _clearSince ??= capturedMs;
    if (capturedMs - _clearSince! < settleMs) return false;
    issue = null;
    _badSince = _clearSince = null;
    return true;
  }
}
