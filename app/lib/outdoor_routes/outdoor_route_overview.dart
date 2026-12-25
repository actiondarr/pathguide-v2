import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../navigation/navigation_models.dart';
import '../ui/app_theme.dart';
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
  });

  final OutdoorTrack track;
  final bool english;

  String tr(String zh, String en) => english ? en : zh;

  @override
  Widget build(BuildContext context) {
    final segments = track.segments;
    final gaps = math.max(0, track.originalSegmentCount - 1);
    final repaired = track.gapRepairs.length;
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
            tr('完整錄製軌跡', 'Full recorded track'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 260,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Semantics(
              image: true,
              excludeSemantics: true,
              label: tr(
                '錄製路線圖，${segments.length} 段已錄軌跡，${playable.length} 段可重行，$excluded 段未可重行，${track.marks.length} 個路標，${track.hasGap ? "有未核對缺口" : "沒有已記錄缺口"}。${repaired > 0 ? "$repaired 個缺口有獨立補錄路段，重行仍需重新核對定位。" : ""}',
                'Recorded track map. ${segments.length} segments, ${playable.length} replayable, $excluded not replayable, ${track.marks.length} landmarks. ${track.hasGap ? "Unverified gaps present." : "No recorded gaps."} ${repaired > 0 ? "$repaired separately recorded bridges; replay still checks location." : ""}',
              ),
              child: _OverviewMap(track: track, english: english),
            ),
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
            if (track.hasGap)
              _legend(
                Icons.warning_amber,
                AppColors.danger,
                tr('缺口邊界（未連線）', 'Gap boundary (not connected)'),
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
        const SizedBox(height: 8),
        Text(
          tr(
            '${segments.length} 段 · ${track.distance.round()} 米 · ${track.marks.length} 個路標',
            '${segments.length} segments · ${track.distance.round()} metres · ${track.marks.length} landmarks',
          ),
        ),
        for (final index in track.traversalSegmentIndices)
          Text(
            tr(
              '${bridgeNumbers.containsKey(index) ? "補錄缺口 ${bridgeNumbers[index]}" : "第 ${index + 1} 段"}：${segments[index].length} 個定位點、${outdoorDistance(segments[index]).round()} 米、${track.marks.where((mark) => mark.segment == index).length} 個路標 · ${playable.contains(index) ? "可重行，仍需核對位置" : "未可重行，保留實錄"}',
              '${bridgeNumbers.containsKey(index) ? "Repair bridge ${bridgeNumbers[index]}" : "Segment ${index + 1}"}: ${segments[index].length} points, ${outdoorDistance(segments[index]).round()} metres, ${track.marks.where((mark) => mark.segment == index).length} landmarks · ${playable.contains(index) ? "Replayable; location still needs checking" : "Not replayable; recording retained"}',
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

  Widget _legend(IconData icon, Color color, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      ExcludeSemantics(child: Icon(icon, color: color, size: 18)),
      const SizedBox(width: 4),
      Flexible(child: Text(text)),
    ],
  );
}

class OutdoorRoutePreviewPage extends StatelessWidget {
  const OutdoorRoutePreviewPage({
    super.key,
    required this.name,
    required this.track,
    required this.english,
    this.onRepairGap,
    this.reverseVerifiedSegments = const {},
    this.onVerifyReverse,
  });
  final String name;
  final OutdoorTrack track;
  final bool english;
  final Future<void> Function(int leftOriginalSegment)? onRepairGap;
  final Set<int> reverseVerifiedSegments;
  final Future<Set<int>> Function(Set<int>)? onVerifyReverse;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(english ? 'Route preview' : '路線預覽')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(name, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(outdoorTrackLabel(track, english)),
          const SizedBox(height: 16),
          OutdoorRouteOverview(track: track, english: english),
          if (onVerifyReverse != null && track.replayable)
            _ReverseApprovalPanel(
              track: track,
              english: english,
              initial: reverseVerifiedSegments,
              save: onVerifyReverse!,
            ),
          if (track.partiallyReplayable) ...[
            const SizedBox(height: 12),
            Text(
              english
                  ? 'Repair is optional. Only verified segments provide recorded directions.'
                  : '補錄缺段屬自選；只有已核對路段會提供錄路方向。',
            ),
          ],
          if (onRepairGap != null &&
              Iterable<int>.generate(
                math.max(0, track.originalSegmentCount - 1),
              ).any((left) => OutdoorGapRepairSession.canRepair(track, left)))
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(english ? 'Optional targeted repair' : '補錄指定缺口（自選）'),
              children: [
                Text(
                  english
                      ? 'Return to the recorded point before the gap. Record the missing section and verify both ends. The original route is unchanged.'
                      : '返回缺口前嘅已錄點，重新錄製缺段並核對兩端。原有路線不變。',
                ),
                for (
                  var left = 0;
                  left < track.originalSegmentCount - 1;
                  left++
                )
                  if (OutdoorGapRepairSession.canRepair(track, left))
                    OutlinedButton(
                      onPressed: () => onRepairGap!(left),
                      child: Text(
                        english
                            ? 'Repair gap ${left + 1} · save a copy'
                            : '補錄缺口 ${left + 1}（另存副本）',
                      ),
                    ),
              ],
            ),
        ],
      ),
    ),
  );
}

typedef _Pin = ({Coordinate coordinate, String role, String label});

List<_Pin> _pins(OutdoorTrack track, bool english) {
  final segments = track.segments;
  final originals = track.originalSegmentCount;
  final repaired = track.gapRepairs.map((repair) => repair.leftSegment).toSet();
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
        role: repaired.contains(index - 1) ? 'bridge' : 'gap',
        label: english
            ? '${repaired.contains(index - 1) ? "Re-recorded" : "Gap"} $index: next recorded point'
            : '${repaired.contains(index - 1) ? "已補錄" : "缺口"} $index：下一已錄點',
      ),
    for (var index = 0; index < originals - 1; index++)
      (
        coordinate: segments[index].last.coordinate,
        role: repaired.contains(index) ? 'bridge' : 'gap',
        label: english
            ? '${repaired.contains(index) ? "Re-recorded" : "Gap"} ${index + 1}: previous recorded point'
            : '${repaired.contains(index) ? "已補錄" : "缺口"} ${index + 1}：上一已錄點',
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

class _OverviewMap extends StatelessWidget {
  const _OverviewMap({required this.track, required this.english});
  final OutdoorTrack track;
  final bool english;

  @override
  Widget build(BuildContext context) {
    final pins = _pins(track, english);
    if (track.pointCount == 0) {
      return ColoredBox(
        color: AppColors.surfaceRaised,
        child: Center(child: Text(english ? 'No recorded points' : '未有已錄定位點')),
      );
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return UiKitView(
        key: ObjectKey(track),
        viewType: OutdoorRecordingMap.viewType,
        onPlatformViewCreated: (id) {
          final channel = MethodChannel('${OutdoorRecordingMap.viewType}/$id');
          unawaited(
            channel.invokeMethod<void>('update', {
              'overview': true,
              'nonReplayableSegments': [
                for (var i = 0; i < track.segments.length; i++)
                  if (!track.replayable ||
                      !track.replayableSegmentIndices.contains(i))
                    i,
              ],
              'segments': [
                for (final segment in track.segments)
                  [for (final point in segment) point.coordinate.toMap()],
              ],
              'marks': [
                for (final pin in pins)
                  {
                    ...pin.coordinate.toMap(),
                    'role': pin.role,
                    'label': pin.label,
                  },
              ],
            }),
          );
        },
      );
    }
    // A coordinate-based, explicitly labeled schematic when MapKit is not
    // available. Used by Flutter UI fixtures; never invent street geometry.
    return Stack(
      fit: StackFit.expand,
      children: [
        CustomPaint(
          painter: _TrackPainter(track: track, pins: pins),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Text(
              english ? 'Recorded coordinates · no base map' : '已錄座標示意 · 無底圖',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
            ),
          ),
        ),
      ],
    );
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
        _ => AppColors.textMuted,
      };
      if (pin.role == 'gap' || pin.role == 'bridge') {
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
    required this.track,
    required this.english,
    required this.initial,
    required this.save,
  });

  final OutdoorTrack track;
  final bool english;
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
