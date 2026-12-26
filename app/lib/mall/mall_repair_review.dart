import 'package:flutter/material.dart';

import '../route_memory/route_repair_analysis.dart';
import '../settings/app_settings.dart';
import 'mall_map.dart';
import 'mall_widgets.dart';

import 'dart:convert';

String mallRepairTitle(
  AppSettings settings,
  MallMap map,
  RouteRepairItem item,
) {
  String t(String zh, String en) => mallText(settings, zh, en);
  final edge = map.segments[item.targetId];
  final shop = map.shops[item.targetId];
  final anchor = map.anchorNode(item.targetId);
  final path = edge == null
      ? ''
      : '${map.nodes[edge.fromId]!.name} → ${map.nodes[edge.toId]!.name}';
  return switch (item.kind) {
    RepairIssueKind.blockedSegment => t('已封閉：$path', 'Closed: $path'),
    RepairIssueKind.reportedSegment => t(
      '同行者申報待核對：$path',
      'Companion reported for review: $path',
    ),
    RepairIssueKind.reportedShop => t(
      '同行者申報店舖有變：${shop?.name ?? ""}',
      'Companion reported shop change: ${shop?.name ?? ""}',
    ),
    RepairIssueKind.unfinishedPassage => t(
      '未完成路段：${anchor?.name ?? ""}',
      'Unfinished passage: ${anchor?.name ?? ""}',
    ),
    RepairIssueKind.unpairedLift => t(
      '升降機未配對：${anchor?.name ?? ""}',
      'Unpaired lift: ${anchor?.name ?? ""}',
    ),
    _ => t('有待現場核對', 'Needs on-site review'),
  };
}

/// Merely a suggested existing floor label. Never location evidence.
String? mallRepairFloor(MallMap map, RouteRepairItem item) {
  final edge = map.segments[item.targetId];
  return switch (item.kind) {
    RepairIssueKind.blockedSegment || RepairIssueKind.reportedSegment =>
      edge == null ? null : map.nodes[edge.fromId]?.floorId,
    RepairIssueKind.reportedShop => map.shops[item.targetId]?.floorId,
    RepairIssueKind.unfinishedPassage ||
    RepairIssueKind.unpairedLift => map.anchorNode(item.targetId)?.floorId,
    _ => null,
  };
}

class MallRepairReviewPanel extends StatefulWidget {
  const MallRepairReviewPanel({
    super.key,
    required this.map,
    required this.settings,
    this.onRepairTarget,
  });
  final MallMap map;
  final AppSettings settings;
  final Future<void> Function(RouteRepairItem)? onRepairTarget;

  @override
  State<MallRepairReviewPanel> createState() => _MallRepairReviewPanelState();
}

class _MallRepairReviewPanelState extends State<MallRepairReviewPanel> {
  final _reportedShops = <String>{}, _reportedSegments = <String>{};
  RouteRepairReport? _report;
  bool _open = false, _busy = false;
  String? _selectedShop, _selectedSegment;
  MallMap get map => widget.map;
  String t(String zh, String en) => mallText(widget.settings, zh, en);

  void _refresh() {
    _report = RouteRepairAnalysis.mall(
      map,
      reportedShopIds: _reportedShops,
      reportedSegmentIds: _reportedSegments,
    );
  }

  @override
  void didUpdateWidget(MallRepairReviewPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Observations are transient and attached only to the exact loaded map.
    // Never reapply them to a different version, even if IDs match.
    if (!identical(oldWidget.map, map)) {
      _reportedShops.clear();
      _reportedSegments.clear();
      _selectedShop = null;
      _selectedSegment = null;
      if (_open) {
        _refresh();
      } else {
        _report = null;
      }
    }
  }

  String _anchor(String id) {
    final node = map.anchorNode(id);
    if (node == null) return t('未有已錄位置', 'No recorded position');
    return '${map.floors[node.floorId]!.label} · ${node.name}';
  }

  String _edge(MallSegment edge) =>
      '${map.floors[map.nodes[edge.fromId]!.floorId]!.label} · ${map.nodes[edge.fromId]!.name} → ${map.nodes[edge.toId]!.name}';

  String _journey(RepairJourney value) {
    final shop = map.shops[value.shopId]?.name ?? '';
    final exit = map.exits[value.destinationId];
    final origin = _anchor(value.originId);
    final destination = exit == null ? shop : _anchor(exit.gateStartId);
    return value.isReturn
        ? t(
            '回程：$shop · $origin → $destination',
            'Return: $shop · $origin → $destination',
          )
        : t('去程：$origin → $shop', 'Outbound: $origin → $shop');
  }

  Future<void> _start(RouteRepairItem item) async {
    if (_busy || widget.onRepairTarget == null) return;
    setState(() => _busy = true);
    try {
      await widget.onRepairTarget!(item);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _issue(RouteRepairItem item) {
    final alternative = item.alternativeJourneys.toSet();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(mallRepairTitle(widget.settings, map, item)),
            ),
            if (item.beforeIds.isNotEmpty)
              Text(t('可核對嘅已錄來向：', 'Recorded approaches to check:')),
            for (final id in item.beforeIds) Text(_anchor(id)),
            if (item.beforeIds.isEmpty)
              Text(
                t(
                  '未有可指定嘅已錄來向；須現場建立證據。',
                  'No specific recorded approach; gather evidence on site.',
                ),
              ),
            if (item.afterIds.isNotEmpty)
              Text(t('原來已錄位置：', 'Previously recorded position:')),
            for (final id in item.afterIds) Text(_anchor(id)),
            Text(
              t(
                '受影響嘅已知行程：${item.journeys.length} 條',
                'Known affected journeys: ${item.journeys.length}',
              ),
            ),
            if (item.journeys.isEmpty)
              Text(
                t(
                  '未找到可連結嘅現有行程，唔代表已可通行。',
                  'No connected journey was identified; this does not prove access.',
                ),
              ),
            if (item.journeys.isNotEmpty)
              ExpansionTile(
                title: Text(
                  t('查看去程、回程及繞路', 'View outbound, return and alternatives'),
                ),
                children: [
                  for (final journey in item.journeys)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(_journey(journey)),
                      subtitle: Text(
                        alternative.contains(journey)
                            ? t(
                                '路網內另有已錄選擇，仍要現場核對。',
                                'A recorded alternative exists; still verify on site.',
                              )
                            : t(
                                '未找到已錄替代行程。',
                                'No recorded alternative identified.',
                              ),
                      ),
                    ),
                ],
              ),
            if (widget.onRepairTarget != null)
              OutlinedButton(
                key: ValueKey('mall-target-repair-${item.id}'),
                onPressed: _busy ? null : () => _start(item),
                child: Text(t('核對並補錄此項', 'Verify and record this item')),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return ExpansionTile(
      key: const ValueKey('mall-repair-review'),
      title: Text(t('檢查及選擇補錄', 'Review and select repairs')),
      onExpansionChanged: (open) => setState(() {
        _open = open;
        if (open) _refresh();
      }),
      children: [
        if (report != null) ...[
          Text(
            t(
              '路網已錄資料唔等於現場確認。清單只用作協助同行者核對及補錄，唔改導航路線。',
              'Recorded data is not on-site confirmation. This list helps the companion review and record; it does not change navigation.',
            ),
          ),
          Text(
            t(
              '${report.reusableSegmentIds.length} 個現有路段有可重用實錄；${report.sharedSegmentJourneys.length} 個共用路段涉及多條行程。',
              '${report.reusableSegmentIds.length} existing recorded passages can be reused; ${report.sharedSegmentJourneys.length} are shared by multiple journeys.',
            ),
          ),
          if (report.shopsWithoutReturn.isNotEmpty)
            Text(
              t(
                '未有已錄回程：${report.shopsWithoutReturn.map((id) => map.shops[id]?.name ?? id).join("、")}',
                'No recorded return: ${report.shopsWithoutReturn.map((id) => map.shops[id]?.name ?? id).join(", ")}',
              ),
            ),
          if (report.sharedSegmentJourneys.isNotEmpty)
            ExpansionTile(
              title: Text(t('查看可共用路段', 'View shared recorded passages')),
              children: [
                for (final entry in report.sharedSegmentJourneys.entries)
                  ListTile(
                    title: Text(_edge(map.segments[entry.key]!)),
                    subtitle: Text(
                      t(
                        '${entry.value.length} 條行程共用；方向及位置仍須核對。',
                        'Shared by ${entry.value.length} journeys; verify position and direction.',
                      ),
                    ),
                  ),
              ],
            ),
          if (report.items.isEmpty)
            Text(
              t(
                '未找到已知待補錄項目。呢個結果未核對實地。',
                'No known repair items found. This result has not been checked on site.',
              ),
            ),
          for (final item in report.items) _issue(item),
          if (widget.onRepairTarget != null)
            ExpansionTile(
              title: Text(
                t(
                  '申報現場發現嘅問題（只作今次檢查）',
                  'Report a noticed issue (this review only)',
                ),
              ),
              children: [
                Text(
                  t(
                    '只標記今次核對所見，未有修改路網或封閉路段。如果實地不安全，請先用現有「管理定向路段」核實並封閉。',
                    'This records an observation for this review only. No map or closure is changed. If unsafe on site, use Manage directed passages to verify and close it.',
                  ),
                ),
                DropdownButtonFormField<String>(
                  key: ValueKey(
                    'mall-report-segment-${_reportedSegments.length}',
                  ),
                  initialValue: _selectedSegment,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: t(
                      '揀有問題嘅已錄路段',
                      'Choose a recorded passage to review',
                    ),
                  ),
                  items: [
                    for (final edge in map.segments.values.where(
                      (edge) =>
                          !edge.blocked && !_reportedSegments.contains(edge.id),
                    ))
                      DropdownMenuItem(
                        value: edge.id,
                        child: Text(
                          _edge(edge),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) =>
                      setState(() => _selectedSegment = value),
                ),
                TextButton(
                  onPressed: _selectedSegment == null
                      ? null
                      : () => setState(() {
                          _reportedSegments.add(_selectedSegment!);
                          _selectedSegment = null;
                          _refresh();
                        }),
                  child: Text(t('加入今次路段核對', 'Add passage to this review')),
                ),
                DropdownButtonFormField<String>(
                  key: ValueKey('mall-report-shop-${_reportedShops.length}'),
                  initialValue: _selectedShop,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: t('揀有變動嘅店舖', 'Choose a shop to review'),
                  ),
                  items: [
                    for (final shop in map.shops.values.where(
                      (shop) => !_reportedShops.contains(shop.id),
                    ))
                      DropdownMenuItem(
                        value: shop.id,
                        child: Text(shop.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) => setState(() => _selectedShop = value),
                ),
                TextButton(
                  onPressed: _selectedShop == null
                      ? null
                      : () => setState(() {
                          _reportedShops.add(_selectedShop!);
                          _selectedShop = null;
                          _refresh();
                        }),
                  child: Text(t('加入今次店舖核對', 'Add shop to this review')),
                ),
                if (_reportedShops.isNotEmpty || _reportedSegments.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() {
                      _selectedSegment = null;
                      _selectedShop = null;
                      _reportedSegments.clear();
                      _reportedShops.clear();
                      _refresh();
                    }),
                    child: Text(
                      t(
                        '清除今次申報（原路網不變）',
                        'Clear this review (original unchanged)',
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ],
    );
  }
}

/// Read-only comparison. The existing recorder owns the guarded save.
class MallRepairComparison extends StatelessWidget {
  const MallRepairComparison({
    super.key,
    required this.before,
    required this.after,
    required this.settings,
  });
  final MallMap before, after;
  final AppSettings settings;
  String t(String zh, String en) => mallText(settings, zh, en);
  @override
  Widget build(BuildContext context) {
    final added = after.segments.keys.toSet().difference(
      before.segments.keys.toSet(),
    );
    final retained = before.segments.keys
        .where(after.segments.containsKey)
        .length;
    final changed = before.segments.keys
        .where(
          (id) =>
              after.segments.containsKey(id) &&
              jsonEncode(before.segments[id]!.toMap()) !=
                  jsonEncode(after.segments[id]!.toMap()),
        )
        .length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                t('補錄前後對照（未儲存）', 'Before and after repair (not saved)'),
              ),
            ),
            Text(
              t(
                '原版 ${before.segments.length} 段，保留 $retained 段，新增 ${added.length} 段。',
                'Original ${before.segments.length} passages, retained $retained, added ${added.length}.',
              ),
            ),
            if (changed > 0)
              Text(
                t(
                  '$changed 段資料有改動，請核對。',
                  '$changed passages changed. Review the recordings.',
                ),
              ),
            for (final id in added)
              Text(
                t(
                  '新增：${after.nodes[after.segments[id]!.fromId]!.name} → ${after.nodes[after.segments[id]!.toId]!.name}',
                  'Added: ${after.nodes[after.segments[id]!.fromId]!.name} → ${after.nodes[after.segments[id]!.toId]!.name}',
                ),
              ),
            Text(
              t(
                '舊版本保持不變。新錄資料未儲存；唔會自動打通封閉路段。',
                'The prior version stays unchanged. New recordings are not saved; closed passages are not automatically reopened.',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
