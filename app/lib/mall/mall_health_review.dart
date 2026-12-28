import 'package:flutter/material.dart';

import '../settings/app_settings.dart';
import 'mall_journey_assessment.dart';
import 'mall_map.dart';
import 'mall_widgets.dart';

/// Computes recording coverage, not actual navigational or physical safety.
/// A destination is counted once per direction. At least one completely
/// recorded entry-to-shop or explicitly recorded shop-to-exit path is required.
class MallRecordingHealth {
  MallRecordingHealth(this.map, this.verifiedViews) {
    final entries = map.gates.isNotEmpty ? map.gates.keys : map.starts.keys;
    for (final shop in map.shops.values) {
      final out = [
        for (final start in entries)
          RecordedJourneyAssessment.assess(
            map,
            shopId: shop.id,
            startId: start,
            returning: false,
            verifiedViewIds: verifiedViews,
          ).status,
      ];
      final back = [
        for (final start in map.returnStarts(shop.id))
          for (final exit in map.exits.keys)
            RecordedJourneyAssessment.assess(
              map,
              shopId: shop.id,
              startId: start,
              exitId: exit,
              returning: true,
              verifiedViewIds: verifiedViews,
            ).status,
      ];
      outbound[shop.id] = best(out);
      returning[shop.id] = best(back);
    }
  }
  final MallMap map;
  final Set<String>? verifiedViews;
  final outbound = <String, RecordedJourneyStatus>{};
  final returning = <String, RecordedJourneyStatus>{};

  static RecordedJourneyStatus best(List<RecordedJourneyStatus> statuses) {
    // A valid alternate route wins over a closed path. A structurally
    // recorded route without verified images remains a review case.
    for (final status in [
      RecordedJourneyStatus.complete,
      RecordedJourneyStatus.requiresReview,
      RecordedJourneyStatus.blocked,
      RecordedJourneyStatus.needsRecording,
      RecordedJourneyStatus.partial,
    ]) {
      if (statuses.contains(status)) return status;
    }
    return RecordedJourneyStatus.unavailable;
  }

  int get pairedLifts => map.lifts.values.where((l) => l.exitId != null).length;
  int get blockedPassages => map.segments.values.where((s) => s.blocked).length;
  int get mappedEntrances =>
      map.gates.values.where((g) => g.appleVenueId != null).length;
  int? get unverifiedViews => verifiedViews == null
      ? null
      : map.viewOwners.keys.toSet().difference(verifiedViews!).length;
}

class MallHealthReviewPanel extends StatefulWidget {
  const MallHealthReviewPanel({
    super.key,
    required this.map,
    required this.settings,
    required this.verifiedViewIds,
    required this.unsaved,
    this.onTrial,
    this.initiallyExpanded = false,
  });
  final MallMap map;
  final AppSettings settings;
  final Set<String>? verifiedViewIds;
  final bool unsaved, initiallyExpanded;
  final Future<void> Function()? onTrial;

  @override
  State<MallHealthReviewPanel> createState() => _HealthState();
}

class _HealthState extends State<MallHealthReviewPanel> {
  late bool _expanded = widget.initiallyExpanded;
  bool _trialOpening = false;
  String t(String zh, String en) => mallText(widget.settings, zh, en);
  String status(RecordedJourneyStatus value) => switch (value) {
    RecordedJourneyStatus.complete => t(
      '資料核對通過（未證實試行）',
      'Data review passed (field walk not established)',
    ),
    RecordedJourneyStatus.requiresReview => t('影像仍需核對', 'Image review needed'),
    RecordedJourneyStatus.blocked => t(
      '暫停使用：已錄封路',
      'Unavailable: recorded closure',
    ),
    RecordedJourneyStatus.partial => t(
      '只有部分路段，需要補錄',
      'Partial: more recording needed',
    ),
    RecordedJourneyStatus.needsRecording || RecordedJourneyStatus.unavailable =>
      t('未有完整行程，需要補錄', 'No complete journey; recording needed'),
  };

  Future<void> _trial() async {
    if (_trialOpening || widget.unsaved || widget.onTrial == null) return;
    setState(() => _trialOpening = true);
    try {
      await widget.onTrial!();
    } finally {
      if (mounted) setState(() => _trialOpening = false);
    }
  }

  List<Widget> _details() {
    final map = widget.map;
    final health = MallRecordingHealth(map, widget.verifiedViewIds);
    final views = health.unverifiedViews;
    int complete(Map<String, RecordedJourneyStatus> byShop) =>
        byShop.values.where((s) => s == RecordedJourneyStatus.complete).length;
    return [
      Text(
        widget.unsaved
            ? t('草稿：本次修改未正式儲存。', 'Draft: these changes are not published.')
            : t('已錄製：呢個版本已儲存。', 'Recorded: this version is saved.'),
      ),
      Text(
        views == null
            ? t('資料核對：本頁未核實影像。', 'Data review: images not verified here.')
            : views != 0
            ? t(
                '資料核對：有 $views 張參照未核實。',
                'Data review: $views references unverified.',
              )
            : t(
                '資料核對：已核對所有記錄參照。行程仍須逐個方向核對。',
                'Data review: all recorded references checked. Check journeys separately by direction.',
              ),
      ),
      Text(
        t(
          '已錄起點／面向：${map.starts.length}；入口定位另計。',
          'Recorded starts/facings: ${map.starts.length}; linked entrances counted separately.',
        ),
      ),
      Text(
        t(
          '已配對升降機：${health.pairedLifts}/${map.lifts.length}',
          'Paired lifts: ${health.pairedLifts}/${map.lifts.length}',
        ),
      ),
      Text(
        t(
          '已配對地圖商場入口：${health.mappedEntrances}/${map.gates.length}；已錄戶外出口：${map.exits.length}',
          'Entrances paired to a map mall: ${health.mappedEntrances}/${map.gates.length}; recorded outdoor exits: ${map.exits.length}',
        ),
      ),
      Text(
        t(
          '需要補錄：${map.unfinished.length} 個未完成路段、${map.lifts.length - health.pairedLifts} 個未配對候梯點。',
          'Recording needed: ${map.unfinished.length} unfinished passages, ${map.lifts.length - health.pairedLifts} unpaired lift waits.',
        ),
      ),
      Text(
        t(
          '暫停使用：${health.blockedPassages} 段已記錄封閉。正式開放須現場核對；其他路段保留。',
          'Unavailable: ${health.blockedPassages} recorded closed passages. Reopening needs an on-site check; other passages remain.',
        ),
      ),
      Text(
        t(
          '需要更新：如店舖搬遷、封路或環境變更，請核對並補錄受影響部分。',
          'Update needed if a shop moves, passage closes or surroundings change. Review and repair that part.',
        ),
      ),
      Text(
        t(
          '已核對去程：${complete(health.outbound)}/${map.shops.length} 間店；未有完整核對：${map.shops.length - complete(health.outbound)}。',
          'Outbound data checked: ${complete(health.outbound)}/${map.shops.length} shops; not complete: ${map.shops.length - complete(health.outbound)}.',
        ),
      ),
      Text(
        t(
          '已核對回程：${complete(health.returning)}/${map.shops.length} 間店；未有完整核對：${map.shops.length - complete(health.returning)}。',
          'Return data checked: ${complete(health.returning)}/${map.shops.length} shops; not complete: ${map.shops.length - complete(health.returning)}.',
        ),
      ),
      Text(
        map.gates.isEmpty
            ? t(
                '去程按任一已錄起點計。未有核實戶外入口。',
                'Outbound coverage is from any recorded start. No linked outdoor entrance.',
              )
            : t(
                '去程按任一已核實入口計。回程只計另行錄製嘅離開方向同出口。',
                'Outbound coverage is from any recorded linked entrance. Return coverage uses separate recorded departures and exits.',
              ),
      ),
      for (final shop in map.shops.values)
        ListTile(
          title: Text('${map.floors[shop.floorId]!.label} · ${shop.name}'),
          subtitle: Text(
            '${t("去程", "Outbound")}: ${status(health.outbound[shop.id]!)}\n${t("回程", "Return")}: ${status(health.returning[shop.id]!)}',
          ),
        ),
      Text(
        t(
          '已試行：未有實地試行證據。資料、影像核對及模擬都唔等於有人實際行過。',
          'Field walk: no field-walk evidence recorded. Recorded data, image checks and simulation do not establish a real walk.',
        ),
      ),
      if (!widget.unsaved && widget.onTrial != null)
        OutlinedButton(
          onPressed: _trialOpening ? null : _trial,
          child: Text(t('試行已錄路線', 'Walk-test a recorded route')),
        )
      else if (widget.unsaved)
        Text(
          t(
            '先儲存，先可以由已錄路線開始實地試行。',
            'Save before starting an on-site walk-test.',
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => ExpansionTile(
    key: const ValueKey('mall-health-review'),
    initiallyExpanded: widget.initiallyExpanded,
    title: Text(t('路網健康檢查', 'Recording health check')),
    subtitle: Text(
      t(
        '${widget.map.floors.length} 個樓層 · ${widget.map.shops.length} 間店 · ${widget.map.gates.length} 個已接駁入口',
        '${widget.map.floors.length} floors · ${widget.map.shops.length} shops · ${widget.map.gates.length} linked entrances',
      ),
    ),
    onExpansionChanged: (value) => setState(() => _expanded = value),
    childrenPadding: const EdgeInsets.all(12),
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    children: _expanded ? _details() : const [],
  );
}
