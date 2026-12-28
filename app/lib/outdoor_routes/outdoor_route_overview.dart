import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../navigation/navigation_models.dart';
import '../route_memory/route_repair_analysis.dart';
import '../ui/app_theme.dart';
import 'outdoor_covered_passage.dart';
import 'outdoor_gap_repair.dart';
import 'outdoor_recording_map.dart';
import 'outdoor_route_page_state.dart';
import 'outdoor_track.dart';

/// A read-only overview of recorded evidence, not a route-planning surface.
/// Each segment is drawn separately, with no line through an unknown gap.
class OutdoorRouteOverview extends StatelessWidget {
  const OutdoorRouteOverview({
    super.key,
    required this.track,
    required this.english,
    this.onManualConnectionChanged,
  });

  final OutdoorTrack track;
  final bool english;
  final ValueChanged<OutdoorTrack>? onManualConnectionChanged;
  static const _manualGapColour = Color(0xFFC5A5FF);

  String tr(String zh, String en) => english ? en : zh;

  @override
  Widget build(BuildContext context) {
    final segments = track.segments;
    final gaps = math.max(0, track.originalSegmentCount - 1);
    final repaired = track.gapRepairs.length;
    final annotated = track.manualGapConnections.length;
    final playable = track.replayable
        ? track.replayableSegmentIndices.toSet()
        : <int>{};
    final excluded = segments.length - playable.length;
    final bridgeNumbers = {
      for (final repair in track.gapRepairs)
        repair.bridgeSegment: repair.leftSegment + 1,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            tr('實錄軌跡預覽', 'Recorded track preview'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        const SizedBox(height: 8),
        _OverviewMap(
          key: ObjectKey(track),
          track: track,
          english: english,
          label: tr(
            '錄製路線圖，${segments.length} 段已錄軌跡，${playable.length} 段可重行，$excluded 段未可重行，${track.marks.length} 個路標。',
            'Recorded track map. ${segments.length} segments, ${playable.length} replayable, $excluded not replayable, ${track.marks.length} landmarks.',
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            _legend(Icons.circle, AppColors.success, tr('起點', 'Start')),
            _legend(
              Icons.horizontal_rule,
              AppColors.primary,
              tr('可重行實錄段', 'Replayable recorded section'),
            ),
            if (excluded > 0)
              _legend(
                Icons.more_horiz,
                AppColors.textMuted,
                tr(
                  '已錄但未可重行（灰色虛線）',
                  'Recorded but not replayable (gray dashed)',
                ),
              ),
            _legend(
              Icons.flag,
              AppColors.destination,
              tr('最後已錄點', 'Last recorded point'),
            ),
            _legend(Icons.place, AppColors.textMuted, tr('路標', 'Landmark')),
            if (gaps - annotated - repaired > 0)
              _legend(
                Icons.warning_amber,
                AppColors.danger,
                tr('連通未核實（無 GPS）', 'Connection not checked (no GPS)'),
              ),
            if (annotated > 0)
              _legend(
                Icons.link,
                _manualGapColour,
                tr('實地連通註記（無 GPS 路段）', 'Walked continuity note (no GPS path)'),
              ),
            if (repaired > 0)
              _legend(
                Icons.warning_amber,
                AppColors.warning,
                tr('獨立補錄段邊界（仍需定位）', 'Re-recorded boundary (relocalize)'),
              ),
          ],
        ),
        if (track.hasGap) ...[
          const SizedBox(height: 8),
          Text(
            gaps == 0
                ? tr(
                    '存在未核對缺口；現有記錄不足以確定缺口位置。只顯示已錄軌跡。',
                    'A gap is recorded, but its position is not known. Only recorded points are shown.',
                  )
                : annotated > 0 && track.coveredPassages.isNotEmpty
                ? tr(
                    '$gaps 個原有 GPS 斷段，$annotated 個有實地連通註記，$repaired 個已獨立補錄；註記不會產生 GPS 線段或指引。有蓋相機地標記錄另列。',
                    '$gaps original GPS breaks, $annotated continuity notes, $repaired separately recorded. Notes do not create GPS paths or directions. Covered camera landmarks are listed separately.',
                  )
                : annotated > 0
                ? tr(
                    '$gaps 個原有斷段，$annotated 個有實地連通註記，$repaired 個已獨立補錄。紫色只表示同行者確認，缺口仍無錄路方向；唔會用直線補接。',
                    '$gaps original breaks, $annotated manually attested, $repaired separately recorded. Purple marks companion confirmation only; gaps still have no recorded cues and no connecting line is inferred.',
                  )
                : repaired == 0
                ? tr(
                    '$gaps 個可標示嘅斷段，紅色標示缺口兩端，唔會用直線補接。',
                    '$gaps visible breaks. Red markers identify boundaries; no connecting line is inferred.',
                  )
                : tr(
                    '$gaps 個原有斷段，$repaired 個已獨立補錄。紅色為未補錄兩端，橙色為已補錄兩端，重行仍需核對定位；唔會用直線補接。',
                    '$gaps original breaks, $repaired re-recorded separately. Red marks unresolved boundaries, amber marks re-recorded boundaries. Replay still checks location; no connecting line is inferred.',
                  ),
            style: const TextStyle(color: AppColors.warning),
          ),
        ],
        if (track.coveredPassages.isNotEmpty) ...[
          const SizedBox(height: 12),
          Semantics(
            header: true,
            child: Text(tr('已錄有蓋路段', 'Recorded covered passages')),
          ),
          Text(
            tr(
              '以下係相機地標紀錄，與實錄 GPS 軌跡分開。唔推算樓層、距離或缺口直線；導航須另行核對實際位置及方向。',
              'These camera landmarks are separate from recorded GPS tracks. No level, distance or straight gap line is inferred; navigation must independently verify position and direction.',
            ),
          ),
          for (final passage in track.coveredPassages)
            _coveredRow(context, passage),
        ],
        if (onManualConnectionChanged != null &&
            Iterable<int>.generate(gaps).any(track.canAnnotateGap)) ...[
          const SizedBox(height: 12),
          Semantics(
            header: true,
            child: Text(
              tr(
                '同行者確認：呢段曾經行得通',
                'Manually connect gaps (physical continuity notes)',
              ),
            ),
          ),
          Text(
            tr(
              '只在同行者已按原方向親身走過缺口後才確認；唔會增加 GPS 線段、距離或導航提示。下一已錄段仍須重新核對位置。',
              'Confirm only after a companion physically walks the gap in the original direction. No GPS path, distance or instructions are added. The next recorded section still requires position verification.',
            ),
          ),
          for (final left in Iterable<int>.generate(
            gaps,
          ).where(track.canAnnotateGap))
            _manualGapRow(context, left),
        ] else if (annotated > 0) ...[
          for (final left in track.manualGapConnections.keys.toList()..sort())
            Text(
              tr(
                '缺口 ${left + 1}：實地連通註記（無 GPS 路段；仍需定位）',
                'Gap ${left + 1}: walked continuity note (no GPS path; relocalize)',
              ),
            ),
        ],
        const SizedBox(height: 8),
        Text(
          tr(
            '${segments.length} 段 · ${track.distance.round()} 米 · ${track.marks.length} 個路標',
            '${segments.length} segments · ${track.distance.round()} metres · ${track.marks.length} landmarks',
          ),
        ),
        for (final index in track.traversalSegmentIndices)
          Semantics(
            container: true,
            child: Text(
              tr(
                '${bridgeNumbers.containsKey(index) ? "補錄缺口 ${bridgeNumbers[index]}" : "第 ${index + 1} 段"}：${segments[index].length} 個定位點、${outdoorDistance(segments[index]).round()} 米、${track.marks.where((mark) => mark.segment == index).length} 個路標 · ${playable.contains(index) ? "可重行，仍需核對位置" : "未可重行，保留實錄"}',
                '${bridgeNumbers.containsKey(index) ? "Repair bridge ${bridgeNumbers[index]}" : "Segment ${index + 1}"}: ${segments[index].length} points, ${outdoorDistance(segments[index]).round()} metres, ${track.marks.where((mark) => mark.segment == index).length} landmarks · ${playable.contains(index) ? "Replayable; location still needs checking" : "Not replayable; recording retained"}',
              ),
            ),
          ),
        for (var i = 0; i < gaps; i++)
          Semantics(
            container: true,
            child: Text(
              tr(
                '缺口 ${i + 1}：第 ${i + 1} 段至第 ${i + 2} 段。${bridgeNumbers.containsValue(i + 1)
                    ? "已有實錄 GPS 補段，重行仍須核對。"
                    : track.manualGapConnections.containsKey(i)
                    ? "只有同行者連通註記，無實錄 GPS 路段或導航指引；下一段需重新定位。"
                    : "沒有 GPS 補段，下一段需重新核對。"}',
                'Gap ${i + 1}, between sections ${i + 1} and ${i + 2}. ${bridgeNumbers.containsValue(i + 1)
                    ? "GPS repair recorded; verify on replay."
                    : track.manualGapConnections.containsKey(i)
                    ? "Companion note only; no recorded GPS bridge or navigation cues. Verify position at the next section."
                    : "No GPS bridge; verify the next section."}',
              ),
            ),
          ),
        if (track.marks.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(tr('已錄路標', 'Recorded landmarks')),
            children: [
              for (final mark in track.marks)
                ListTile(
                  title: Text(english ? mark.kind.en : mark.kind.zh),
                  subtitle: Text(
                    tr(
                      '第 ${mark.segment + 1} 段',
                      'Segment ${mark.segment + 1}',
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _coveredRow(BuildContext context, OutdoorCoveredPassage passage) {
    final complete = passage.usableFor(track);
    final gpsReplaced = track.gapRepairs.any(
      (join) => join.leftSegment == passage.leftSegment,
    );
    final direction = passage.reverse
        ? tr('獨立實錄回程', 'Separately recorded return')
        : tr('原錄方向', 'Original recorded direction');
    final boundary = passage.leftSegment < 0
        ? tr('未連結 GPS 段', 'Not linked to a GPS section')
        : tr('缺口 ${passage.leftSegment + 1}', 'Gap ${passage.leftSegment + 1}');
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: ExpansionTile(
        key: ValueKey('outdoor-covered-preview-${passage.id}'),
        title: Text('$boundary · $direction'),
        subtitle: Text(
          gpsReplaced
              ? tr(
                  '已實錄 GPS 補段，保留原有相機地標。重行仍須定位。',
                  'GPS repair recorded. Original camera landmarks retained. Replay still checks position.',
                )
              : complete
              ? tr(
                  '已備入口及出口證據 · 重行須獨立核對',
                  'Entry and exit evidence recorded · independently verify during replay',
                )
              : tr(
                  '證據未齊，只保留相機地標，未可接續',
                  'Incomplete evidence · landmarks retained, not available for continuation',
                ),
        ),
        children: [
          for (final (index, anchor) in passage.anchors.indexed)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('地標 ${index + 1}', 'Landmark ${index + 1}')),
                  Text(
                    anchor.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    tr(
                      '實錄層級：${anchor.level} · 面向：${anchor.facing}',
                      'Recorded level: ${anchor.level} · facing: ${anchor.facing}',
                    ),
                  ),
                  Text(
                    tr(
                      '錄路動作：${_coveredAction(anchor.action)}',
                      'Recorded action: ${_coveredAction(anchor.action)}',
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _coveredAction(OutdoorCoveredAction action) => switch (action) {
    OutdoorCoveredAction.straight => tr('向前', 'forward'),
    OutdoorCoveredAction.left => tr('左轉', 'left turn'),
    OutdoorCoveredAction.right => tr('右轉', 'right turn'),
    OutdoorCoveredAction.exit => tr('出口', 'exit'),
  };

  Widget _manualGapRow(BuildContext context, int left) {
    final noted = track.manualGapConnections.containsKey(left);
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            Text(
              tr(
                '缺口 ${left + 1} · 第 ${left + 1} 段末 → 第 ${left + 2} 段起點',
                'Gap ${left + 1} · end of segment ${left + 1} to start of segment ${left + 2}',
              ),
            ),
            Text(
              noted
                  ? tr(
                      '實地連通註記（沒有 GPS 路段或錄路方向；下一段需重新定位）',
                      'Walked continuity note (no GPS path or recorded guidance; relocalize at the next section)',
                    )
                  : tr('未有實地連通註記', 'No physical continuity note'),
              style: TextStyle(
                color: noted ? _manualGapColour : AppColors.textMuted,
              ),
            ),
            OutlinedButton(
              key: ValueKey('outdoor-manual-gap-$left'),
              onPressed: () => _confirmManualGap(context, left, noted),
              child: Text(
                noted
                    ? tr(
                        '移除接駁 ${left + 1} 嘅步行註記',
                        'Remove walked note ${left + 1}',
                      )
                    : tr(
                        '標記接駁 ${left + 1} 已行過',
                        'Mark gap ${left + 1} as walked',
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmManualGap(
    BuildContext context,
    int left,
    bool noted,
  ) async {
    final accept = noted
        ? tr('確認撤銷註記', 'Revoke note')
        : tr('已親身走過，確認連通', 'I walked it, confirm continuity');
    final result = await showDialog<bool>(
      context: context,
      builder: (dialog) {
        final compact =
            MediaQuery.sizeOf(dialog).width < 360 ||
            MediaQuery.textScalerOf(dialog).scale(16) > 22;
        return AlertDialog(
          scrollable: true,
          title: Text(
            noted
                ? tr('撤銷缺口 ${left + 1} 註記？', 'Revoke gap ${left + 1} note?')
                : tr(
                    '缺口 ${left + 1}：實地核對',
                    'Gap ${left + 1}: physical confirmation',
                  ),
          ),
          content: Text(
            noted
                ? tr(
                    '只撤銷同行者嘅連通註記。原實錄路段、路標、距離同缺口不變。',
                    'Only the companion continuity note is removed. Recorded sections, landmarks, distance and the original gap remain unchanged.',
                  )
                : tr(
                    '只有已按原錄路方向，親身由第 ${left + 1} 段最後已錄點行到第 ${left + 2} 段第一個已錄點，先可確認。呢個唔係 GPS 或即時安全証明，唔代表回程已核對。缺口內冇錄路方向，亦唔會補線；重行到下一段須獨立核對位置。',
                    'Confirm only if you physically walked from the last point of segment ${left + 1} to the first point of segment ${left + 2} in the original direction. This is not GPS evidence, a current safety guarantee or reverse approval. No gap cues or line are created; the next recorded section must be independently localized.',
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(tr('取消', 'Cancel')),
            ),
            FilledButton(
              key: const ValueKey('outdoor-manual-gap-confirm'),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(
                compact && english && !noted ? 'Confirm walked' : accept,
                semanticsLabel: accept,
              ),
            ),
          ],
        );
      },
    );
    if (result != true || !context.mounted) return;
    onManualConnectionChanged?.call(
      track.withManualGapConnection(
        left,
        connected: !noted,
        confirmedAt: noted ? null : DateTime.now().toUtc(),
      ),
    );
  }

  Widget _legend(IconData icon, Color color, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      ExcludeSemantics(child: Icon(icon, color: color, size: 18)),
      const SizedBox(width: 4),
      Flexible(child: Text(text)),
    ],
  );
}

enum OutdoorReviewSection { repair, returnCheck }

class OutdoorRoutePreviewPage extends StatefulWidget {
  const OutdoorRoutePreviewPage({
    super.key,
    required this.name,
    required this.track,
    required this.english,
    this.onRepairGap,
    this.initialSection,
    this.reverseVerifiedSegments = const {},
    this.onVerifyReverse,
    this.onSaveManualConnections,
    this.currentVersion,
    this.historyVersions = const [],
    this.onViewHistory,
  });
  final String name;
  final OutdoorTrack track;
  final bool english;
  final OutdoorReviewSection? initialSection;
  final Future<void> Function(int leftOriginalSegment)? onRepairGap;
  final Set<int> reverseVerifiedSegments;
  final Future<Set<int>> Function(Set<int>)? onVerifyReverse;
  final Future<void> Function(OutdoorTrack)? onSaveManualConnections;
  final int? currentVersion;
  final List<int> historyVersions;
  final Future<bool> Function(int version)? onViewHistory;

  @override
  State<OutdoorRoutePreviewPage> createState() =>
      _OutdoorRoutePreviewPageState();
}

class _OutdoorRoutePreviewPageState extends State<OutdoorRoutePreviewPage> {
  late OutdoorTrack track = widget.track;
  String get name => widget.name;
  bool get english => widget.english;
  bool _savingManual = false, _manualAttempted = false;
  late Set<int> _verifiedReverse = widget.reverseVerifiedSegments;
  RouteRepairReport get _repairReport => RouteRepairAnalysis.outdoor(
    track,
    reverseVerifiedSegments: _verifiedReverse,
  );
  bool get _hybrid => track.coveredPassages.isNotEmpty;
  String? _manualError;
  bool get _manualDirty =>
      !mapEquals(track.manualGapConnections, widget.track.manualGapConnections);
  String tr(String zh, String en) => english ? en : zh;

  Future<void> _saveManual() async {
    if (_savingManual ||
        !_manualDirty ||
        widget.onSaveManualConnections == null) {
      return;
    }
    setState(() {
      _savingManual = true;
      _manualAttempted = true;
      _manualError = null;
    });
    try {
      await widget.onSaveManualConnections!(track);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          _savingManual = false;
          _manualError = _hybrid
              ? tr(
                  '未能確認新版本儲存結果；原版本保留。可重試同一版本，或返回列表核對。',
                  'Could not confirm the new version; the prior version is retained. Retry the same version or return to the list to check.',
                )
              : tr(
                  '未能確認副本儲存結果，原路線不變。可重試保存同一份副本，或返回列表核對。',
                  'Could not confirm the copy. The original is unchanged. Retry the same copy or return to the list to check.',
                );
        });
      }
    }
  }

  List<int> _repairTargets() {
    final recommended = _repairReport.items
        .map((item) => item.repairLeftSegment)
        .nonNulls;
    return <int>{
      ...recommended,
      // Keep explicit optional GPS repairs, including hybrid routes.
      for (var left = 0; left < track.originalSegmentCount - 1; left++)
        if (OutdoorGapRepairSession.canRepair(track, left)) left,
    }.where((left) => OutdoorGapRepairSession.canRepair(track, left)).toList();
  }

  String _repairIssue(RouteRepairItem item) {
    final index = int.tryParse(item.targetId);
    final number = index == null ? '' : ' ${index + 1}';
    return switch (item.kind) {
      RepairIssueKind.gpsGap => tr('GPS 缺口$number', 'GPS gap$number'),
      RepairIssueKind.manualGap => tr(
        '只有手動接駁註記$number（未有 GPS）',
        'Continuity note only$number (no GPS)',
      ),
      RepairIssueKind.shortSection => tr(
        '路段$number 未足夠重行',
        'Section$number not ready for replay',
      ),
      RepairIssueKind.incompleteCovered => tr(
        '有蓋段未有完整相機證據',
        'Covered section lacks complete camera evidence',
      ),
      RepairIssueKind.unavailableTrack => tr(
        '未有可重行路線',
        'Route not ready for replay',
      ),
      _ => tr('有待現場核對', 'Needs on-site review'),
    };
  }

  Widget _repairSummary() {
    final report = _repairReport;
    final notes = report.items
        .where((i) => i.kind == RepairIssueKind.manualGap)
        .length;
    final usable = track.traversalSegmentIndices
        .where(report.forwardSections.contains)
        .firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text(tr('錄路檢查', 'Recording check'))),
        Text(
          tr(
            '以下係已錄資料預覽，唔係即時導航，亦唔代表已完成實地試行。',
            'Preview of recorded evidence, not live directions or a field test.',
          ),
        ),
        Text(
          tr(
            '去程：${report.forwardSections.length} 段有錄路證據；回程：${report.returnSections.length} 段已核對。',
            'Outbound: ${report.forwardSections.length} recorded sections; return: ${report.returnSections.length} verified sections.',
          ),
        ),
        if (usable != null)
          Text(
            tr(
              report.forwardSections.length == 1 && track.partiallyReplayable
                  ? '只有第 ${usable + 1} 段有足夠 GPS 可重行（${outdoorDistance(track.segments[usable]).round()} 米）。到呢段終點只代表用完可用路段，未確認全程到達。'
                  : '首個可重行實錄路段 ${outdoorDistance(track.segments[usable]).round()} 米。實際起點及定位仍須核對。',
              report.forwardSections.length == 1 && track.partiallyReplayable
                  ? 'Only section ${usable + 1} has enough GPS to replay (${outdoorDistance(track.segments[usable]).round()} m). Its end does not confirm arrival at the destination.'
                  : 'First replayable recorded section ${outdoorDistance(track.segments[usable]).round()} m. The actual start and position still require verification.',
            ),
          ),
        if (report.items.isNotEmpty)
          Text(
            tr(
              '待核對／可補錄：${report.items.length - notes} 項。${notes > 0 ? "另有 $notes 個去程接駁已由同行者行過，無 GPS 方向。" : ""} 其餘可用路段可繼續重行。',
              'Items to review or optionally re-record: ${report.items.length - notes}.${notes > 0 ? " Outbound connections walked by a companion: $notes. These notes give no GPS directions." : ""} Other usable sections stay available.',
            ),
          ),
        if (track.coveredPassages.isNotEmpty)
          Text(
            tr(
              '有蓋相機沿途證據唔計入 GPS 路段數；重行時必須獨立核對。',
              'Covered camera evidence is separate from GPS section counts and requires independent verification during replay.',
            ),
          ),
        if (_manualDirty)
          Text(
            tr(
              '以上係原版本嘅回程數字，唔代表新版本已核對回程。',
              'Return count belongs to the original version. It is not an approval for a new version.',
            ),
          ),
      ],
    );
  }

  List<Widget> _orderForReview(List<Widget> widgets) {
    final focus = widget.initialSection;
    if (focus != null) {
      final i = widgets.indexWhere((w) => w.key == ValueKey(focus));
      if (i > 1) widgets.insert(1, widgets.removeAt(i));
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_savingManual,
    child: Scaffold(
      appBar: AppBar(title: Text(english ? 'Route preview' : '路線預覽')),
      bottomNavigationBar: !_manualDirty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton(
                      key: const ValueKey('outdoor-manual-gap-save-copy'),
                      onPressed: _savingManual ? null : _saveManual,
                      child: Text(
                        _savingManual
                            ? (_hybrid
                                  ? tr('保存新版本中', 'Saving version')
                                  : tr('另存中', 'Saving copy'))
                            : (_hybrid
                                  ? tr(
                                      '保存接駁註記新版本',
                                      'Save continuity note version',
                                    )
                                  : tr(
                                      '另存接駁註記副本',
                                      'Save continuity note copy',
                                    )),
                      ),
                    ),
                  ],
                ),
              ),
            ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: _orderForReview([
            Text(name, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(outdoorTrackLabel(track, english)),
            const SizedBox(height: 12),
            _repairSummary(),
            const SizedBox(height: 4),
            if (widget.historyVersions.isNotEmpty &&
                widget.onViewHistory != null)
              ExpansionTile(
                key: const ValueKey('outdoor-history'),
                tilePadding: EdgeInsets.zero,
                title: Text(tr('路線版本紀錄', 'Recording version history')),
                children: [
                  Text(
                    tr(
                      '而家查看第 ${widget.currentVersion} 版。舊版只供核對；唔會直接開始導航。',
                      'Viewing version ${widget.currentVersion}. History is for review only, not immediate navigation.',
                    ),
                  ),
                  for (final version in widget.historyVersions)
                    OutlinedButton(
                      key: ValueKey('outdoor-history-version-$version'),
                      onPressed: _manualDirty || _savingManual
                          ? null
                          : () async {
                              final restored = await widget.onViewHistory!(
                                version,
                              );
                              if (restored && context.mounted) {
                                Navigator.pop(context);
                              }
                            },
                      child: Text(
                        tr('查看第 $version 版', 'Review version $version'),
                      ),
                    ),
                ],
              ),
            if (_manualError != null)
              Semantics(liveRegion: true, child: Text(_manualError!)),
            if (_manualDirty && _manualError == null)
              Text(
                _hybrid
                    ? tr(
                        '未保存接駁註記。將保存新版本，保留舊版本、原實錄相機地標及 GPS 軌跡。',
                        'Continuity notes not saved. Save a new version, retaining the prior version, recorded camera landmarks and GPS track.',
                      )
                    : tr(
                        '未保存接駁註記。另存副本，原路線及回程核對不變；新副本須重新核對回程。',
                        'Continuity notes not saved. Save a copy; the original route and its return approval are unchanged. The new copy needs separate return verification.',
                      ),
              ),
            OutdoorRouteOverview(
              track: track,
              english: english,
              onManualConnectionChanged:
                  widget.onSaveManualConnections == null ||
                      _savingManual ||
                      _manualAttempted
                  ? null
                  : (updated) => setState(() => track = updated),
            ),
            if (track.coveredPassages.isNotEmpty &&
                widget.onVerifyReverse != null &&
                track.replayable)
              Text(
                tr(
                  '回程有蓋段須獨立錄製。唔會倒轉原相機地標；未有已錄相反方向時，缺口內唔會提供相機方向。',
                  'Covered return sections need a separately recorded direction. Original camera landmarks are not reversed; without recorded opposite-direction evidence, no camera guidance is provided through the gap.',
                ),
              ),
            if (widget.onVerifyReverse != null &&
                track.replayable &&
                !_savingManual)
              _ReverseApprovalPanel(
                key: const ValueKey(OutdoorReviewSection.returnCheck),
                initiallyExpanded:
                    widget.initialSection == OutdoorReviewSection.returnCheck,
                track: widget.track,
                english: english,
                initial: _verifiedReverse,
                save: (indices) async {
                  final confirmed = await widget.onVerifyReverse!(indices);
                  if (mounted) setState(() => _verifiedReverse = confirmed);
                  return confirmed;
                },
              ),
            if (track.partiallyReplayable) ...[
              const SizedBox(height: 12),
              Text(
                english
                    ? (track.coveredPassages.isNotEmpty
                          ? 'Repair is optional. GPS gaps remain; covered camera cues require live independent verification.'
                          : 'Repair is optional. Only verified segments provide recorded directions.')
                    : (track.coveredPassages.isNotEmpty
                          ? '補錄屬自選。GPS 缺口仍在；有蓋相機指引須即時獨立核對。'
                          : '補錄缺段屬自選；只有已核對路段會提供錄路方向。'),
              ),
            ],
            if (widget.onRepairGap != null &&
                (_repairReport.items.isNotEmpty || _repairTargets().isNotEmpty))
              ExpansionTile(
                key: const ValueKey(OutdoorReviewSection.repair),
                initiallyExpanded:
                    widget.initialSection == OutdoorReviewSection.repair,
                tilePadding: EdgeInsets.zero,
                title: Text(
                  english ? 'Optional targeted repair' : '補錄指定缺口（自選）',
                ),
                children: [
                  Text(
                    english
                        ? 'Return to the recorded point before the gap. Record the missing section and verify both ends. The original route is unchanged.'
                        : '返回缺口前嘅已錄點，重新錄製缺段並核對兩端。原有路線不變。',
                  ),
                  for (final item in _repairReport.items)
                    ListTile(
                      key: ValueKey('outdoor-repair-issue-${item.id}'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(_repairIssue(item)),
                      subtitle: Text(
                        item.kind == RepairIssueKind.manualGap
                            ? tr(
                                '已確認接駁行得通，唔需要再確認。想喺呢段得到錄路方向，先需要親身補錄 GPS。',
                                'The connection was confirmed on foot. No repeat confirmation is needed. Re-record GPS only if you want recorded directions here.',
                              )
                            : item.repairLeftSegment != null
                            ? tr(
                                '可到兩端核對並補錄。',
                                'Both recorded ends can be independently checked and recorded.',
                              )
                            : tr(
                                '須由同行者現場核對；唔會猜測位置、方向或接駁。',
                                'Check on site. No location, direction or connection is inferred.',
                              ),
                      ),
                    ),
                  for (final left in _repairTargets())
                    OutlinedButton(
                      onPressed: _manualDirty || _savingManual
                          ? null
                          : () => widget.onRepairGap!(left),
                      child: Text(
                        _hybrid
                            ? tr(
                                '補錄缺口 ${left + 1}（保存新版本）',
                                'Repair gap ${left + 1} · save new version',
                              )
                            : (english
                                  ? 'Repair gap ${left + 1} · save a copy'
                                  : '補錄缺口 ${left + 1}（另存副本）'),
                      ),
                    ),
                ],
              ),
          ]),
        ),
      ),
    ),
  );
}

/// A historical recording is opened only through the current preview.
/// It has no navigation, annotation, repair, or reverse-approval controls.
class OutdoorRecordingHistoryPage extends StatefulWidget {
  const OutdoorRecordingHistoryPage({
    super.key,
    required this.version,
    required this.name,
    required this.track,
    required this.english,
    this.onRestore,
  });

  final int version;
  final String name;
  final OutdoorTrack track;
  final bool english;
  final Future<void> Function()? onRestore;

  @override
  State<OutdoorRecordingHistoryPage> createState() =>
      _OutdoorRecordingHistoryPageState();
}

class _OutdoorRecordingHistoryPageState
    extends State<OutdoorRecordingHistoryPage> {
  bool _busy = false, _error = false;

  String tr(String zh, String en) => widget.english ? en : zh;

  Future<void> _confirm() async {
    if (_busy || widget.onRestore == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          tr(
            '確認使用第 ${widget.version} 版？',
            'Restore version ${widget.version}?',
          ),
        ),
        content: Text(
          tr(
            '請先核對路況。呢個操作只會選用舊版實錄，所有版本都會保留。回程須重新核對。若舊版有缺口，缺口仍然存在。唔會開始導航。',
            'Check current conditions first. This selects the historical recording and retains all versions. Return directions need a new review. Any gaps remain. Navigation will not start.',
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('outdoor-history-cancel'),
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('取消', 'Cancel')),
          ),
          FilledButton(
            key: const ValueKey('outdoor-history-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('確認使用呢個版本', 'Confirm restore')),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      _busy = true;
      _error = false;
    });
    try {
      await widget.onRestore!();
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: Text(tr('舊版路線紀錄', 'Historical recording'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Semantics(
              header: true,
              child: Text(
                tr(
                  '${widget.name} · 第 ${widget.version} 版',
                  '${widget.name} · Version ${widget.version}',
                ),
              ),
            ),
            Text(
              tr(
                '舊版只供核對，唔係現行導航版本。',
                'Historical review only. Not the selected navigation version.',
              ),
            ),
            Text(outdoorTrackLabel(widget.track, widget.english)),
            if (_error)
              Semantics(
                liveRegion: true,
                child: Text(
                  tr(
                    '未能確認版本回退結果。請返路線列表重新開啟核對；未開始導航。',
                    'Could not confirm restore. Return to the list and reopen to check; navigation has not started.',
                  ),
                ),
              ),
            if (widget.onRestore != null)
              FilledButton(
                key: const ValueKey('outdoor-history-restore'),
                onPressed: _busy || _error ? null : _confirm,
                child: Text(tr('使用呢個版本', 'Restore this version')),
              )
            else
              Text(
                tr(
                  '呢個版本只可查閱，暫時唔可以切換使用。',
                  'This version is read-only and cannot be selected here.',
                ),
              ),
            OutdoorRouteOverview(track: widget.track, english: widget.english),
          ],
        ),
      ),
    ),
  );
}

typedef _Pin = ({Coordinate coordinate, String role, String label});

List<_Pin> _pins(OutdoorTrack track, bool english) {
  final segments = track.segments;
  final originals = track.originalSegmentCount;
  final repaired = track.gapRepairs.map((repair) => repair.leftSegment).toSet();
  String role(int left) => repaired.contains(left)
      ? 'bridge'
      : track.manualGapConnections.containsKey(left)
      ? 'manualGap'
      : 'gap';
  String label(int left) => repaired.contains(left)
      ? (english ? 'Re-recorded' : '已補錄')
      : track.manualGapConnections.containsKey(left)
      ? (english ? 'Walked note (no GPS)' : '實地註記（無 GPS）')
      : (english ? 'Gap' : '缺口');
  return [
    if (segments.isNotEmpty)
      (
        coordinate: segments.first.first.coordinate,
        role: 'start',
        label: english ? 'Start' : '起點',
      ),
    for (var index = 1; index < originals; index++)
      (
        coordinate: segments[index].first.coordinate,
        role: role(index - 1),
        label: english
            ? '${label(index - 1)} $index: next recorded point'
            : '${label(index - 1)} $index：下一已錄點',
      ),
    for (var index = 0; index < originals - 1; index++)
      (
        coordinate: segments[index].last.coordinate,
        role: role(index),
        label: english
            ? '${label(index)} ${index + 1}: previous recorded point'
            : '${label(index)} ${index + 1}：上一已錄點',
      ),
    if (segments.isNotEmpty)
      (
        coordinate: segments[originals - 1].last.coordinate,
        role: 'end',
        label: english ? 'Last recorded point' : '最後已錄點',
      ),
    for (final mark in track.marks)
      (
        coordinate: mark.point.coordinate,
        role: 'mark',
        label: english ? mark.kind.en : mark.kind.zh,
      ),
  ];
}

class _OverviewMap extends StatefulWidget {
  const _OverviewMap({
    super.key,
    required this.track,
    required this.english,
    required this.label,
  });
  final OutdoorTrack track;
  final bool english;
  final String label;
  @override
  State<_OverviewMap> createState() => _OverviewMapState();
}

class _OverviewMapState extends State<_OverviewMap> {
  final _transform = TransformationController();
  final _viewport = GlobalKey();
  Matrix4? _gestureStart;
  Offset _gestureFocus = Offset.zero;
  MethodChannel? _map;
  OutdoorTrack get track => widget.track;
  bool get english => widget.english;
  bool get native => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_OverviewMap old) {
    super.didUpdateWidget(old);
    if (old.english != english) _updateMarkers(initial: false);
  }

  void _updateMarkers({required bool initial}) {
    final channel = _map;
    if (channel == null) return;
    final pins = _pins(track, english);
    final playable = track.replayableSegmentIndices.toSet();
    unawaited(
      channel.invokeMethod<void>('update', {
        'overview': true,
        'fit': initial,
        if (initial)
          'nonReplayableSegments': [
            for (var i = 0; i < track.segments.length; i++)
              if (!track.replayable || !playable.contains(i)) i,
          ],
        if (initial)
          'segments': [
            for (final segment in track.segments)
              [for (final point in segment) point.coordinate.toMap()],
          ],
        'marks': [
          for (final pin in pins)
            {...pin.coordinate.toMap(), 'role': pin.role, 'label': pin.label},
        ],
      }),
    );
  }

  void _camera(String command) {
    if (native) {
      final channel = _map;
      if (channel != null) {
        unawaited(
          channel.invokeMethod<void>('update', {'cameraAction': command}),
        );
      }
      return;
    }
    if (command == 'fit') {
      _transform.value = Matrix4.identity();
      return;
    }
    final current = _transform.value;
    final scale = current.getMaxScaleOnAxis();
    final factor =
        ((command == 'in' ? scale * 2 : scale / 2).clamp(0.5, 16.0)) / scale;
    final viewport = _viewport.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return;
    final mid = viewport.size.center(Offset.zero);
    _transform.value =
        Matrix4.translationValues(mid.dx, mid.dy, 0) *
        Matrix4.diagonal3Values(factor, factor, factor) *
        Matrix4.translationValues(-mid.dx, -mid.dy, 0) *
        current;
  }

  @override
  Widget build(BuildContext context) {
    if (track.pointCount == 0) {
      return SizedBox(
        height: 260,
        child: ColoredBox(
          color: AppColors.surfaceRaised,
          child: Center(
            child: Text(english ? 'No recorded points' : '未有已錄定位點'),
          ),
        ),
      );
    }
    Widget control(String action, IconData icon, String zh, String en) =>
        IconButton(
          key: ValueKey('outdoor-map-$action'),
          tooltip: english ? en : zh,
          onPressed: () => _camera(action),
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: Icon(icon),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          key: _viewport,
          height: 260,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Semantics(
              image: true,
              excludeSemantics: true,
              label: widget.label,
              child: native
                  ? UiKitView(
                      viewType: OutdoorRecordingMap.viewType,
                      // The map owns gestures begun inside it. The surrounding page
                      // still scrolls from the legend, controls and every other row.
                      gestureRecognizers: {
                        Factory<OneSequenceGestureRecognizer>(
                          EagerGestureRecognizer.new,
                        ),
                      },
                      onPlatformViewCreated: (id) {
                        if (!mounted) return;
                        _map = MethodChannel(
                          '${OutdoorRecordingMap.viewType}/$id',
                        );
                        _updateMarkers(initial: true);
                      },
                    )
                  : RawGestureDetector(
                      key: const ValueKey('outdoor-coordinate-map'),
                      behavior: HitTestBehavior.opaque,
                      gestures: {
                        _MapScaleGestureRecognizer:
                            GestureRecognizerFactoryWithHandlers<
                              _MapScaleGestureRecognizer
                            >(
                              _MapScaleGestureRecognizer.new,
                              (r) => r
                                ..onStart = (d) {
                                  _gestureStart = _transform.value.clone();
                                  _gestureFocus = d.localFocalPoint;
                                }
                                ..onUpdate = (d) {
                                  final start = _gestureStart;
                                  if (start == null) return;
                                  final base = start.getMaxScaleOnAxis();
                                  final factor =
                                      (base * d.scale).clamp(.5, 16.0) / base;
                                  final here = d.localFocalPoint;
                                  _transform.value =
                                      Matrix4.translationValues(
                                        here.dx,
                                        here.dy,
                                        0,
                                      ) *
                                      Matrix4.diagonal3Values(
                                        factor,
                                        factor,
                                        factor,
                                      ) *
                                      Matrix4.translationValues(
                                        -_gestureFocus.dx,
                                        -_gestureFocus.dy,
                                        0,
                                      ) *
                                      start;
                                }
                                ..onEnd = (_) {
                                  _gestureStart = null;
                                },
                            ),
                      },
                      child: ValueListenableBuilder<Matrix4>(
                        valueListenable: _transform,
                        builder: (_, value, child) => Transform(
                          key: const ValueKey('outdoor-map-transform'),
                          transform: value,
                          child: child,
                        ),
                        child: SizedBox.expand(
                          child: CustomPaint(
                            painter: _TrackPainter(
                              track: track,
                              pins: _pins(track, english),
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            control('in', Icons.add, '放大', 'Zoom in'),
            control('out', Icons.remove, '縮小', 'Zoom out'),
            Tooltip(
              message: english ? 'Show full route' : '顯示全條路線',
              child: TextButton.icon(
                key: const ValueKey('outdoor-map-fit'),
                onPressed: () => _camera('fit'),
                icon: const Icon(Icons.fit_screen),
                label: Text(english ? 'Full route' : '全圖'),
                style: TextButton.styleFrom(minimumSize: const Size(60, 48)),
              ),
            ),
          ],
        ),
        Text(
          native
              ? (english
                    ? 'Street names are supplied by Apple Maps. They may use a different language.'
                    : '街名由 Apple 地圖提供，語言可能同 App 不同。')
              : (english
                    ? 'Recorded coordinates · no base map'
                    : '已錄座標示意 · 無底圖'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

// Only gestures that begin on the map are claimed. This includes a single
// vertical drag in the parent list, as well as a two-finger pinch.
class _MapScaleGestureRecognizer extends ScaleGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _TrackPainter extends CustomPainter {
  const _TrackPainter({required this.track, required this.pins});
  final OutdoorTrack track;
  final List<_Pin> pins;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = AppColors.surfaceRaised,
    );
    final origin = track.segments.first.first.coordinate;
    final longitudeScale = math.cos(origin.latitude * math.pi / 180).abs();
    Offset relative(Coordinate c) => Offset(
      (c.longitude - origin.longitude) * longitudeScale,
      origin.latitude - c.latitude,
    );
    final points = [
      for (final s in track.segments)
        for (final p in s) relative(p.coordinate),
      for (final p in pins) relative(p.coordinate),
    ];
    final minX = points.map((p) => p.dx).reduce(math.min);
    final maxX = points.map((p) => p.dx).reduce(math.max);
    final minY = points.map((p) => p.dy).reduce(math.min);
    final maxY = points.map((p) => p.dy).reduce(math.max);
    final scale = math.min(
      math.max(1.0, size.width - 48) / math.max(0.00001, maxX - minX),
      math.max(1.0, size.height - 56) / math.max(0.00001, maxY - minY),
    );
    final center = Offset((minX + maxX) / 2, (minY + maxY) / 2);
    Offset project(Coordinate c) =>
        (relative(c) - center) * scale +
        Offset(size.width / 2, (size.height - 16) / 2);
    final pathPaint = Paint()
      ..color = AppColors.primary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final playable = track.replayable
        ? track.replayableSegmentIndices.toSet()
        : <int>{};
    for (var index = 0; index < track.segments.length; index++) {
      final segment = track.segments[index];
      final enabled = playable.contains(index);
      final first = project(segment.first.coordinate);
      if (segment.length == 1) {
        canvas.drawCircle(
          first,
          4,
          Paint()..color = enabled ? AppColors.primary : AppColors.textMuted,
        );
        continue;
      }
      final path = Path()..moveTo(first.dx, first.dy);
      for (final point in segment.skip(1)) {
        final p = project(point.coordinate);
        path.lineTo(p.dx, p.dy);
      }
      if (enabled) {
        canvas.drawPath(path, pathPaint);
      } else {
        final dashed = Paint()
          ..color = AppColors.textMuted
          ..strokeWidth = 3
          ..style = PaintingStyle.stroke;
        for (final metric in path.computeMetrics()) {
          for (double at = 0; at < metric.length; at += 10) {
            canvas.drawPath(
              metric.extractPath(at, math.min(at + 5, metric.length)),
              dashed,
            );
          }
        }
      }
    }
    for (final pin in pins) {
      final p = project(pin.coordinate);
      final color = switch (pin.role) {
        'start' => AppColors.success,
        'end' => AppColors.destination,
        'gap' => AppColors.danger,
        'bridge' => AppColors.warning,
        'manualGap' => OutdoorRouteOverview._manualGapColour,
        _ => AppColors.textMuted,
      };
      if ({'gap', 'bridge', 'manualGap'}.contains(pin.role)) {
        // Ring rather than an inferred line through the gap.
        canvas.drawCircle(
          p,
          10,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3,
        );
      } else {
        canvas.drawCircle(p, 6, Paint()..color = AppColors.background);
        canvas.drawCircle(p, 4, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TrackPainter oldDelegate) =>
      oldDelegate.track != track || oldDelegate.pins != pins;
}

/// The only return-approval control is on the companion review page. It never
/// invents a route or treats a checked box as fresh localization.
class _ReverseApprovalPanel extends StatefulWidget {
  const _ReverseApprovalPanel({
    super.key,
    this.initiallyExpanded = false,
    required this.track,
    required this.english,
    required this.initial,
    required this.save,
  });

  final OutdoorTrack track;
  final bool english;
  final bool initiallyExpanded;
  final Set<int> initial;
  final Future<Set<int>> Function(Set<int>) save;

  @override
  State<_ReverseApprovalPanel> createState() => _ReverseApprovalPanelState();
}

class _ReverseApprovalPanelState extends State<_ReverseApprovalPanel> {
  late Set<int> _saved = {...widget.initial};
  late Set<int> _selected = {..._saved};
  bool _saving = false;
  String? _notice;

  String t(String zh, String en) => widget.english ? en : zh;

  Future<void> _confirm() async {
    if (_saving || setEquals(_saved, _selected)) return;
    final selected = {..._selected};
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          selected.isEmpty
              ? t('撤銷回程核對？', 'Revoke return approval?')
              : t('確認回程實地核對', 'Confirm physical return verification'),
        ),
        content: Text(
          selected.isEmpty
              ? t(
                  '只撤銷回程使用權；原有去程、路段、路標及錄音不變。',
                  'Only return approval will be removed. The outbound route, tracks, landmarks and recordings stay unchanged.',
                )
              : t(
                  '同行者必須由每段原終點行到原起點，實地核對可以反方向通行、行人方向、單向通道及障礙。已核對 ${selected.length} 段；唔會補造缺口或反向播放去程提示。未核對路段冇實錄指引。',
                  'A companion must have physically walked each selected segment from its original end to its original start, confirming legal return access, walking direction, one-way passages and obstacles. ${selected.length} sections selected. Gaps and outbound voice cues will not be invented or reversed. Unverified sections lack recorded guidance.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(
              selected.isEmpty
                  ? t('確認撤銷', 'Revoke')
                  : t('已實地核對，儲存', 'Physically verified, save'),
            ),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    setState(() {
      _saving = true;
      _notice = null;
    });
    try {
      final saved = await widget.save(selected);
      if (!mounted) return;
      setState(() {
        _saved = {...saved};
        _selected = {...saved};
        _notice = t('回程核對已儲存。', 'Return verification saved.');
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _selected = {..._saved};
        _notice = t(
          '暫時未能核實儲存結果。已保留先前顯示狀態；請返回列表並重新開啟路線核對。',
          'Could not verify the saved result. Previous displayed state retained; return to the list and reopen the route to check.',
        );
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ExpansionTile(
    initiallyExpanded: widget.initiallyExpanded,
    tilePadding: EdgeInsets.zero,
    title: Text(t('同行者核對回程', 'Companion return verification')),
    subtitle: Text(
      t('已核對 ${_saved.length} 段', '${_saved.length} verified sections'),
    ),
    children: [
      Text(
        t(
          '只勾選你已實際由原終點行到原起點，而且確認合法安全通行嘅路段。回程與去程分開核對；未核對路段唔會提供方向。',
          'Check only sections you have actually walked from their original end to original start and confirmed as legal and passable. Return and outbound are verified separately. Unverified sections do not provide directions.',
        ),
      ),
      for (final index in widget.track.replayableSegmentIndices)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _selected.contains(index),
          onChanged: _saving
              ? null
              : (value) => setState(() {
                  if (value == true) {
                    _selected.add(index);
                  } else {
                    _selected.remove(index);
                  }
                }),
          title: Text(
            t(
              '第 ${index + 1} 段，已實地核對回程',
              'Section ${index + 1}, return physically verified',
            ),
          ),
          subtitle: Text(
            t(
              '${outdoorDistance(widget.track.segments[index]).round()} 米 · 由原終點到原起點',
              '${outdoorDistance(widget.track.segments[index]).round()} metres · original end to original start',
            ),
          ),
        ),
      if (_saved.isNotEmpty && _selected.isNotEmpty)
        TextButton(
          onPressed: _saving ? null : () => setState(() => _selected.clear()),
          child: Text(t('清除全部核對', 'Clear all approvals')),
        ),
      FilledButton(
        onPressed: _saving || setEquals(_saved, _selected) ? null : _confirm,
        child: Text(t('儲存回程核對', 'Save return verification')),
      ),
      if (_notice != null) Semantics(liveRegion: true, child: Text(_notice!)),
    ],
  );
}
