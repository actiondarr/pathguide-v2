import 'package:flutter/material.dart';

import '../settings/app_settings.dart';
import 'mall_map.dart';
import 'mall_journey_assessment.dart';
import 'mall_widgets.dart';

/// Computes only the selected destination and departure pose. No plan survives
/// a change to the supplied snapshot. This is not a physical-navigation entry.
class MallDestinationReviewPanel extends StatefulWidget {
  const MallDestinationReviewPanel({
    super.key,
    required this.map,
    required this.settings,
    this.verifiedViewIds,
    this.version,
    this.revision,
  });
  final MallMap map;
  final AppSettings settings;
  final Set<String>? verifiedViewIds;
  final int? version, revision;
  @override
  State<MallDestinationReviewPanel> createState() => _ReviewState();
}

class _ReviewState extends State<MallDestinationReviewPanel> {
  String? shopId, startId, returnId, exitId;
  bool expanded = false;
  String t(String zh, String en) => mallText(widget.settings, zh, en);
  MallMap get map => widget.map;
  @override
  void didUpdateWidget(MallDestinationReviewPanel old) {
    super.didUpdateWidget(old);
    if (!identical(old.map, map) ||
        old.version != widget.version ||
        old.revision != widget.revision) {
      shopId = startId = returnId = exitId = null;
    }
  }

  Widget picker(
    String label,
    String key,
    Map<String, String> values,
    String? value,
    ValueChanged<String?> change,
  ) {
    if (values.isEmpty) return Text('$label: ${t("未有記錄", "not recorded")}');
    if (values.length == 1) return Text('$label: ${values.values.single}');
    return DropdownButtonFormField<String>(
      key: ValueKey('mall-assessment-$key-${value ?? ""}'),
      decoration: InputDecoration(labelText: label),
      initialValue: value,
      isExpanded: true,
      items: [
        for (final e in values.entries)
          DropdownMenuItem(
            value: e.key,
            child: Text(e.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (v) => setState(() => change(v)),
    );
  }

  String name(String id) => mallStartLabel(widget.settings, map, id);
  String result(RecordedJourneyAssessment a) {
    final value = switch (a.status) {
      RecordedJourneyStatus.complete => t(
        '已經有完整錄製資料',
        'Complete recorded journey',
      ),
      RecordedJourneyStatus.partial => t(
        '只有部分已錄路段，未有完整行程',
        'Some passages recorded; no complete journey',
      ),
      RecordedJourneyStatus.needsRecording => t('需要補錄', 'Recording needed'),
      RecordedJourneyStatus.blocked => t(
        '行程暫停使用：已核實封路',
        'Journey unavailable: confirmed closure',
      ),
      RecordedJourneyStatus.requiresReview =>
        a.missingViews.isEmpty
            ? t(
                '有已錄行程，影像未喺本頁核實',
                'Recorded journey; images not verified in this view',
              )
            : t('需要核對：缺少行程影像', 'Review required: route images missing'),
      RecordedJourneyStatus.unavailable => t(
        '未找到符合此方向嘅已錄行程',
        'No recorded journey in this direction',
      ),
    };
    return [
      value,
      if (a.reachablePassages.isNotEmpty)
        t(
          '由起點有 ${a.reachablePassages.length} 個可達已錄路段。未證明接通目的地。',
          '${a.reachablePassages.length} recorded passages reachable from this start. No connection to the destination is established.',
        ),
      if (a.missingViews.isNotEmpty)
        t(
          '${a.missingViews.length} 張必要參照未核實',
          '${a.missingViews.length} required references not verified',
        ),
      if (a.route?.liftLegs.isNotEmpty == true)
        t('包括已配對升降機', 'Includes paired lift'),
      for (final id in a.blocked)
        t(
          '已封閉：${map.nodes[map.segments[id]!.fromId]!.name} → ${map.anchorNode(id)!.name}',
          'Closed: ${map.nodes[map.segments[id]!.fromId]!.name} → ${map.anchorNode(id)!.name}',
        ),
      for (final id in a.unfinished)
        t(
          '由起點可達嘅待補錄位置：${map.anchorNode(id)!.name}',
          'Reachable unfinished recording: ${map.anchorNode(id)!.name}',
        ),
      for (final id in a.unpaired)
        t(
          '由起點可達但未配對嘅升降機：${map.lifts[id]!.group}',
          'Reachable unpaired lift: ${map.lifts[id]!.group}',
        ),
    ].join(' · ');
  }

  Widget preview(
    String direction,
    RecordedJourneyAssessment assessment,
    String? start,
  ) {
    // Only authentic complete references can expose the read-only step list.
    // This never calls navigation, localization, TTS or camera.
    final path = assessment.route;
    if (start == null ||
        assessment.status != RecordedJourneyStatus.complete ||
        path == null) {
      return const SizedBox.shrink();
    }
    String previous = start;
    final steps = <String>[];
    for (final leg in path.legs) {
      switch (leg) {
        case MallWalkLeg(:final segment):
          final turn = map.turn(previous, segment.id);
          if (turn == null) return const SizedBox.shrink();
          steps.add(
            '${map.anchorNode(previous)!.name} → ${map.anchorNode(segment.id)!.name} · ${t("錄低嘅轉向", "recorded turn")}: ${mallDirection(widget.settings, turn)}',
          );
          previous = segment.id;
        case MallLiftLeg(:final lift, :final targetFloorId):
          steps.add(
            t(
              '已錄升降機：${lift.group} → ${map.floors[targetFloorId]!.label}',
              'Recorded lift: ${lift.group} → ${map.floors[targetFloorId]!.label}',
            ),
          );
          previous = leg.exitId;
      }
    }
    return ExpansionTile(
      title: Text(
        t(
          '$direction：預覽已錄步驟（唔係即時指令）',
          '$direction: preview recorded steps (not live guidance)',
        ),
      ),
      children: [for (final line in steps) Text(line)],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      key: const ValueKey('mall-destination-review'),
      title: Text(
        t('去程同回程錄好未？', 'Review recorded outbound and return journeys'),
      ),
      onExpansionChanged: (v) => setState(() => expanded = v),
      children: expanded ? details() : const [],
    );
  }

  List<Widget> details() {
    if (map.shops.isEmpty) return [Text(t('未有已錄店舖。', 'No recorded shops.'))];
    final selected = map.shops[shopId] ?? map.shops.values.first;
    final gates = map.gates.keys.toSet();
    final starts = {for (final start in map.starts.keys) start: name(start)};
    final chosen = startId ?? gates.firstOrNull ?? starts.keys.firstOrNull;
    final returns = {
      for (final id in map.returnStarts(selected.id)) id: name(id),
    };
    final departure = returnId ?? returns.keys.firstOrNull;
    final exits = {
      for (final e in map.exits.values)
        e.id:
            '${map.floors[map.anchorNode(e.gateStartId)!.floorId]!.label} · ${map.exitName(e.id)!} · ${map.nodes[map.segments[e.arrivalSegmentId]!.fromId]!.name}',
    };
    final exit =
        exitId ??
        exits.keys
            .where((e) => map.exits[e]!.gateStartId == chosen)
            .firstOrNull ??
        exits.keys.firstOrNull;
    final outward = RecordedJourneyAssessment.assess(
      map,
      shopId: selected.id,
      startId: chosen,
      returning: false,
      verifiedViewIds: widget.verifiedViewIds,
    );
    final back = RecordedJourneyAssessment.assess(
      map,
      shopId: selected.id,
      startId: departure,
      returning: true,
      exitId: exit,
      verifiedViewIds: widget.verifiedViewIds,
    );
    return [
      if (widget.version != null)
        Text(
          t(
            '資料版本：${widget.version}${widget.revision == null ? "" : " / ${widget.revision}"}',
            'Data version: ${widget.version}${widget.revision == null ? "" : " / ${widget.revision}"}',
          ),
        ),
      picker(
        t('目的地', 'Destination'),
        'shop',
        {
          for (final s in map.shops.values)
            s.id:
                '${map.floors[s.floorId]!.label} · ${s.name}${s.detail.isEmpty ? "" : " · ${s.detail}"}',
        },
        selected.id,
        (v) {
          shopId = v;
          returnId = null;
        },
      ),
      picker(t('去程起點／面向', 'Outbound start/facing'), 'start', starts, chosen, (
        v,
      ) {
        startId = v;
        exitId = null;
      }),
      Text(
        '${t("去程", "Outbound")}: ${result(outward)}',
        key: const ValueKey('mall-assessment-outbound'),
      ),
      preview(t('去程', 'Outbound'), outward, chosen),
      picker(
        t('回程店門／面向', 'Return shop door/facing'),
        'return',
        returns,
        departure,
        (v) => returnId = v,
      ),
      picker(t('回程出口', 'Return exit'), 'exit', exits, exit, (v) => exitId = v),
      Text(
        '${t("回程", "Return")}: ${result(back)}',
        key: const ValueKey('mall-assessment-return'),
      ),
      preview(t('回程', 'Return'), back, departure),
      Text(
        t(
          '只覆核呢份錄製資料。未有實地驗證結果；唔會開啟導航。',
          'Review of this recording only. Field verification is not established; guidance does not start here.',
        ),
      ),
    ];
  }
}
