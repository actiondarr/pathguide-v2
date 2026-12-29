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

/// Mark actual model mode in the existing result, not as a direction.
String modelModeSummary(String summary, String? modelMode) =>
    switch (modelMode) {
      'dual_trial' => '雙模型試驗辨識中。 $summary',
      'mixed10_fallback' => '雙模型試驗已回退至基本辨識，支援類別較少。 $summary',
      _ => summary,
    };

/// Describe only supported, sufficiently confident classes. No distance,
/// escalator direction, safety or instance-count inference comes from boxes.
String resultSummary(
  List<Detection> detections, {
  required double minScore,
  bool simulated = false,
  String? modelMode,
}) {
  // The routine ribbon/readback follows COCO speech policy. Full evidence
  // remains available to explicit object questions.
  final sorted =
      frameObjects(
        detections
            .where((d) => CocoPolicy.allowsAutomatic(d, minScore: minScore))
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
                  CocoPolicy.queryOnly.contains(d.id) ||
                  CocoPolicy.conditional.contains(d.id),
            )
            ? '$prefix暫未有自動提示嘅物件，可喺「更多操作」揀「問目前畫面」。'
            : '$prefix暫未辨識到支援的物件'
      : '$prefix辨識到：${sorted.map((entry) => entry.region.zh + entry.label.nameZh).join('、')}';
  return modelModeSummary(summary, modelMode);
}
