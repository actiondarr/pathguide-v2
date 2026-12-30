import 'detection.dart';
import 'coco_policy.dart';
import 'labels.dart';
import 'frame_region.dart';

typedef FrameObject = ({Label label, FrameRegion region, double score});

/// Keep the strongest valid observation per class and region. A name alone
/// adds no information when the same class already has a known position.
List<FrameObject> frameObjects(
  List<Detection> detections, {
  required double minScore,
  void Function(Label, double)? onRejected,
}) {
  final best = <(int, FrameRegion), FrameObject>{};
  final located = <int>{};
  for (final d in detections) {
    final label = labelOf(d.id);
    if (label == null || !label.announced) continue;
    if (!d.score.isFinite ||
        d.score < 0 ||
        d.score > 1 ||
        !(d.score >= minScore)) {
      onRejected?.call(label, d.score);
      continue;
    }
    final region = FrameRegion.of(d);
    if (region != FrameRegion.unknown) located.add(d.id);
    final key = (d.id, region);
    if ((best[key]?.score ?? -1) < d.score) {
      best[key] = (label: label, region: region, score: d.score);
    }
  }
  for (final id in located) {
    best.remove((id, FrameRegion.unknown));
  }
  return best.values.toList();
}

const dualRecognition = '主模型同輔助模型辨識中。';
const restrictedRecognition = '主模型辨識18類。輔助模型減慢，只辨識行人同單車。';
const primaryRecognition = '只用主模型辨識18類。行人、單車等輔助類別暫停。';
const pausedRecognition = '物件辨識已暫停，暫時冇可靠結果。';
const waitingRecognition = '等待新畫面，暫時冇可靠辨識結果。';

String modelModeSummary(String summary, String? modelMode) =>
    switch (modelMode) {
      'dual_trial' =>
        summary.isEmpty ? dualRecognition : '$dualRecognition $summary',
      'dual_restricted' =>
        summary.isEmpty
            ? restrictedRecognition
            : '$restrictedRecognition $summary',
      'primary_only' =>
        summary.isEmpty ? primaryRecognition : '$primaryRecognition $summary',
      'recognition_paused' => pausedRecognition,
      _ => summary,
    };

String modelWaitingSummary(String? mode) => mode == 'dual_trial'
    ? waitingRecognition
    : modelModeSummary(waitingRecognition, mode);

/// Report only a reason actually received from the native scheduler.
String? modelReasonLabel(String? reason) => switch (reason) {
  'both_loaded' => '兩個模型已載入。',
  'auxiliary_recovered' => '輔助模型已有可靠新結果。',
  'restricted_recovery' => '正以低頻率核對輔助模型。',
  'restricted_load' ||
  'sustained_load' ||
  'auxiliary_budget' ||
  'auxiliary_probe_slow' => '模型持續未能喺限時內完成。',
  'restricted_expiry' ||
  'sustained_expiry' ||
  'primary_expired' => '模型結果過時，已棄用。',
  'sustained_thermal' => '手機持續過熱，已減少辨識工作。',
  'critical_thermal' => '手機溫度達到嚴重水平。',
  'primary_requested' => '目前設定只啟用主模型。',
  'primary_recovered' => '主模型已有可靠新結果。',
  'auxiliary_unavailable' || 'auxiliary_error' => '輔助模型暫時不可用。',
  'primary_error' || 'primary_unavailable' => '主模型暫時不可用。',
  _ => null,
};

/// Describe only supported, sufficiently confident classes. No distance,
/// escalator direction, safety or instance-count inference comes from boxes.
String resultSummary(
  List<Detection> detections, {
  required double minScore,
  bool simulated = false,
  String? modelMode,
  bool queryOnlyRamp = false,
}) {
  final restrictRamp = queryOnlyRamp || modelMode != null;
  // The routine ribbon/readback follows COCO speech policy. Full evidence
  // remains available to explicit object questions.
  final sorted =
      frameObjects(
        detections
            .where(
              (d) =>
                  (!restrictRamp || d.id != 4) &&
                  CocoPolicy.allowsAutomatic(d, minScore: minScore),
            )
            .toList(),
        minScore: minScore,
      )..sort((a, b) {
        final priority = a.label.priority.compareTo(b.label.priority);
        if (priority != 0) return priority;
        final id = a.label.id.compareTo(b.label.id);
        return id != 0 ? id : a.region.index.compareTo(b.region.index);
      });
  final prefix = simulated ? '模擬結果：' : '';
  final summary = sorted.isEmpty
      ? detections.any(
              (d) =>
                  (restrictRamp && d.id == 4) ||
                  CocoPolicy.queryOnly.contains(d.id) ||
                  CocoPolicy.conditional.contains(d.id),
            )
            ? '$prefix暫未有自動提示嘅物件，可喺「更多操作」揀「問目前畫面」。'
            : '$prefix暫未辨識到支援的物件'
      : '$prefix辨識到：${sorted.map((entry) => entry.region.zh + entry.label.nameZh).join('、')}';
  return modelModeSummary(summary, modelMode);
}
