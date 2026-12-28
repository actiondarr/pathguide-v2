import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../settings/app_settings.dart';
import '../route_memory/route_repair_analysis.dart';
import 'mall_map.dart';
import 'mall_health_review.dart';
import 'mall_journey_assessment.dart';
import 'mall_destination_review.dart';
import 'mall_repair_review.dart';
import 'mall_widgets.dart';

/// Read-only projection of the actual recorded graph. Node placement is simply
/// for legibility: saved nodes have no measured indoor coordinates. A pair of
/// connected walking edges need not have a recorded turn between them.
class MallTopologyPage extends StatelessWidget {
  const MallTopologyPage({
    super.key,
    required this.map,
    required this.settings,
    this.unsaved = false,
    this.canSave = false,
    this.beforeMap,
    this.onRepairTarget,
    this.historicalVersion,
    this.verifiedViewIds,
    this.version,
    this.revision,
    this.snapshotInvalidated,
    this.onTrial,
  }) : assert(unsaved || !canSave);

  final MallMap map;
  final AppSettings settings;
  final bool unsaved;
  final MallMap? beforeMap;
  final int? historicalVersion, version, revision;
  final Set<String>? verifiedViewIds;
  final Stream<void>? snapshotInvalidated;
  final Future<void> Function()? onTrial;
  final Future<void> Function(RouteRepairItem)? onRepairTarget;

  /// The recording owner may offer a save request from an unsaved, fully
  /// reviewed projection. This page never writes data; the owner must
  /// revalidate and publish using its existing guarded recording flow.
  final bool canSave;

  String t(String zh, String en) => mallText(settings, zh, en);

  String _position(MallNode node) =>
      '${map.floors[node.floorId]!.label} · ${node.name}';

  List<String> _tags(MallNode node) {
    final starts = map.starts.values.where((s) => s.nodeId == node.id);
    final shops = map.shops.values.where(
      (shop) =>
          shop.entrances.keys.any((id) => map.segments[id]!.toId == node.id),
    );
    final waits = map.lifts.values.where(
      (lift) => map.anchorNode(lift.waitId)?.id == node.id,
    );
    final exits = map.lifts.values.where(
      (lift) =>
          lift.exitId != null && map.starts[lift.exitId]?.nodeId == node.id,
    );
    final junction =
        map.segments.values.where((edge) => edge.fromId == node.id).length > 1;
    return [
      if (starts.isNotEmpty) t('起點', 'Start'),
      if (junction) t('分叉', 'Junction'),
      for (final shop in shops) '${t('店舖', 'Shop')}: ${shop.name}',
      for (final lift in waits)
        '${t('候𨋢', 'Lift wait')} ${lift.group}'
            '${lift.exitId == null ? t('（未配對）', ' (unpaired)') : ''}',
      for (final lift in exits) '${t('出𨋢', 'Lift exit')} ${lift.group}',
      if (map.unfinished.keys.any((id) => map.anchorNode(id)?.id == node.id))
        t('有待補錄', 'Unfinished recording'),
    ];
  }

  Widget _heading(String label) =>
      Semantics(header: true, child: Text(label, textAlign: TextAlign.start));

  String _incoming(String id) {
    final start = map.starts[id];
    final edge = map.segments[id];
    if (start != null) {
      return t('起點面向 ${start.facing}', 'Start facing ${start.facing}');
    }
    return t(
      '由 ${map.nodes[edge!.fromId]!.name} 行近',
      'Approaching from ${map.nodes[edge.fromId]!.name}',
    );
  }

  Widget _floor(BuildContext context, MallFloor floor) {
    final nodes = map.nodes.values
        .where((node) => node.floorId == floor.id)
        .toList(growable: false);
    final edges = map.segments.values
        .where((edge) => map.nodes[edge.fromId]!.floorId == floor.id)
        .toList(growable: false);
    final turns = map.turns.entries.where(
      (turn) => map.anchorNode(turn.key.incomingId)?.floorId == floor.id,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                floor.label,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Text(
              t(
                '${nodes.length} 個已錄位置 · ${edges.length} 個定向路段',
                '${nodes.length} recorded locations · ${edges.length} directed passages',
              ),
            ),
            const SizedBox(height: 10),
            if (nodes.isEmpty)
              Text(t('本層未有記錄位置。', 'No recorded locations on this floor.'))
            else
              _FloorDiagram(
                nodes: nodes,
                edges: edges,
                starts: map.starts.values.map((start) => start.nodeId).toSet(),
                tags: {for (final node in nodes) node.id: _tags(node)},
                openLabel: t('實線箭嘴：已錄路段', 'Solid arrows: recorded'),
                closedLabel: t('虛線箭嘴：已封閉', 'Dashed arrows: closed'),
                zoomLabel: t(
                  '雙指放大，拖動查看。',
                  'Pinch to zoom and drag to explore.',
                ),
              ),
            const SizedBox(height: 12),
            _heading(t('已錄位置', 'Recorded locations')),
            for (final node in nodes)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(node.name),
                subtitle: _tags(node).isEmpty
                    ? null
                    : Text(_tags(node).join(' · ')),
              ),
            _heading(t('定向路段', 'Directed passages')),
            if (edges.isEmpty) Text(t('未有已錄路段。', 'No recorded passages.')),
            for (final edge in edges)
              ListTile(
                key: ValueKey('mall-topology-passage-${edge.id}'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  t(
                    '${map.nodes[edge.fromId]!.name} → ${map.nodes[edge.toId]!.name}',
                    '${map.nodes[edge.fromId]!.name} to ${map.nodes[edge.toId]!.name}',
                  ),
                ),
                subtitle: Text(
                  [
                    edge.blocked
                        ? t('已封閉，唔可通行', 'Closed; not usable')
                        : t('已錄，箭嘴代表記錄方向', 'Recorded in this direction'),
                    if (edge.intermediateViewIds.isNotEmpty)
                      t(
                        '${edge.intermediateViewIds.length} 張較早沿途參照（進度證據，唔係終點）',
                        '${edge.intermediateViewIds.length} earlier reference views (progress only, not arrival)',
                      ),
                  ].join(' · '),
                ),
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(t('已記錄面向及轉向', 'Recorded facings and turns')),
              children: [
                for (final start in map.starts.values.where(
                  (start) => map.nodes[start.nodeId]!.floorId == floor.id,
                ))
                  ListTile(
                    title: Text(map.nodes[start.nodeId]!.name),
                    subtitle: Text(
                      t('面向 ${start.facing}', 'Facing ${start.facing}'),
                    ),
                  ),
                for (final turn in turns)
                  ListTile(
                    title: Text(map.anchorNode(turn.key.incomingId)!.name),
                    subtitle: Text(
                      '${_incoming(turn.key.incomingId)} · '
                      '${mallDirection(settings, turn.value)} → '
                      '${map.nodes[map.segments[turn.key.outgoingId]!.toId]!.name}',
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _reviewActions(BuildContext context) {
    final returnLabel = t('返回路線檢查', 'Back to route review');
    final compact =
        MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(16) > 22;
    final Widget action = canSave
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 4,
            children: [
              FilledButton(
                key: const ValueKey('mall-topology-save-map'),
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => Navigator.pop<bool>(context, true),
                child: Text(t('儲存路線', 'Save route')),
              ),
              OutlinedButton(
                key: const ValueKey('mall-topology-return-review'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: () => Navigator.pop<bool>(context),
                child: Text(
                  compact ? t('返回覆核', 'Back to review') : returnLabel,
                  semanticsLabel: returnLabel,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          )
        : FilledButton(
            key: const ValueKey('mall-topology-return-review'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.pop(context),
            child: Text(returnLabel),
          );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: action,
      ),
    );
  }

  Widget _recordingSummary(BuildContext context) {
    final health = MallRecordingHealth(map, verifiedViewIds);
    final doorNodes = {
      for (final shop in map.shops.values)
        for (final edgeId in shop.entrances.keys) map.segments[edgeId]!.toId,
    };
    final landmarks = map.segments.values
        .map((edge) => edge.toId)
        .toSet()
        .difference(doorNodes)
        .length;
    final turns = map.turns.values
        .where((direction) => direction != MallDirection.straight)
        .length;
    int complete(Map<String, RecordedJourneyStatus> journeys) => journeys.values
        .where((status) => status == RecordedJourneyStatus.complete)
        .length;
    final shops = map.shops.length;
    final missing =
        map.unfinished.length + map.lifts.length - health.pairedLifts;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            _heading(t('今次錄路摘要', 'Recording summary')),
            Text(
              t(
                '已錄起點：${map.starts.length} 個。已連接戶外入口：${map.gates.length} 個。',
                'Recorded starts: ${map.starts.length}. Linked outdoor entrances: ${map.gates.length}.',
              ),
            ),
            if (map.gates.isEmpty)
              Text(
                t(
                  '未核實戶外入口，只可由已錄室內起點開始。',
                  'No outdoor entrance verified; start only at a recorded indoor point.',
                ),
              ),
            Text(
              t(
                '沿途地標位置：$landmarks 個（唔包括店門）；已錄轉彎：$turns 次。',
                'Recorded landmark locations: $landmarks (excluding shop doors). Recorded turns: $turns.',
              ),
            ),
            Text(t('已錄目的地：$shops 間店。', 'Recorded destinations: $shops shops.')),
            for (final shop in map.shops.values.take(3))
              Text('${map.floors[shop.floorId]!.label} · ${shop.name}'),
            if (shops > 3)
              Text(
                t(
                  '另外 ${shops - 3} 間店，請查看路線詳情。',
                  '${shops - 3} other shops; see route details.',
                ),
              ),
            Text(
              t(
                '起點至店門資料接通：${complete(health.outbound)}/$shops；回程資料接通：${complete(health.returning)}/$shops。',
                'Start-to-shop data complete: ${complete(health.outbound)}/$shops; return data complete: ${complete(health.returning)}/$shops.',
              ),
            ),
            if (missing > 0)
              Text(
                t(
                  '有 $missing 個未完成路段或升降機配對。',
                  '$missing unfinished passages or lift pairings.',
                ),
              ),
            Text(
              t(
                '實際試行：尚未有實地試行證據。資料完整唔等於有人實際行過。',
                'Field walk: not established. Complete data does not mean someone walked the route.',
              ),
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (dialog) => AlertDialog(
                  scrollable: true,
                  title: Text(t('未完成部分', 'Unfinished recordings')),
                  content: MallHealthReviewPanel(
                    map: map,
                    settings: settings,
                    verifiedViewIds: verifiedViewIds,
                    unsaved: true,
                    initiallyExpanded: true,
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialog),
                      child: Text(t('返回', 'Back')),
                    ),
                  ],
                ),
              ),
              child: Text(t('查看未完成部分', 'Review unfinished recordings')),
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => Navigator.pop<bool>(context, false),
              child: Text(t('返回補錄', 'Return to add recordings')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        historicalVersion != null
            ? t('舊版本路網', 'Historical topology')
            : unsaved
            ? t('檢查路線（未儲存）', 'Review route (not saved)')
            : t('路網示意圖', 'Recorded topology'),
      ),
    ),
    bottomNavigationBar: !unsaved ? null : _reviewActions(context),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Semantics(
            header: true,
            child: Text(
              map.name,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
          if (unsaved) _recordingSummary(context),
          if (historicalVersion == null)
            _CurrentReview(
              map: map,
              settings: settings,
              verifiedViewIds: verifiedViewIds,
              version: version,
              revision: revision,
              invalidations: snapshotInvalidated,
              unsaved: unsaved,
              onTrial: onTrial,
            ),
          if (historicalVersion != null)
            Semantics(
              header: true,
              child: Text(
                t(
                  '版本 $historicalVersion 只供查看舊記錄，唔代表目前可行或已核對現場。當前封閉狀態另行保留。',
                  'Version $historicalVersion is historical only, not current proof of access or position. Current closures are retained separately.',
                ),
              ),
            ),
          if (unsaved)
            Semantics(
              header: true,
              child: Text(
                canSave
                    ? t(
                        '今次新錄嘅路段未儲存，未可以導航。檢查位置同方向後，撳「儲存路線」。',
                        'This route is not saved. New passages are not ready for navigation. Check places and directions, then select Save route.',
                      )
                    : t(
                        '今次新錄嘅路段未儲存，未可以導航。返回後核對未確認嘅店招，再撳「儲存路線」。',
                        'This route is not saved. New passages are not ready for navigation. Return to check pending signs, then select Save route.',
                      ),
              ),
            ),
          Text(
            t(
              '只顯示已錄位置及連接。此圖並非實際平面圖，唔代表真實距離、方向或可行路線；未錄轉向唔會自動連接。',
              'Only recorded locations and connections are shown. This is a schematic, not a physical floor plan or evidence of distance, bearing or traversability. Unrecorded turns are not implied.',
            ),
          ),
          if (beforeMap != null && beforeMap!.id == map.id) ...[
            MallRepairComparison(
              before: beforeMap!,
              after: map,
              settings: settings,
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) =>
                      MallTopologyPage(map: beforeMap!, settings: settings),
                ),
              ),
              child: Text(t('查看原路網示意圖', 'View original recorded topology')),
            ),
          ],
          if (!unsaved && onRepairTarget != null)
            MallRepairReviewPanel(
              map: map,
              settings: settings,
              onRepairTarget: onRepairTarget,
            ),
          if (map.lifts.isNotEmpty) ...[
            const SizedBox(height: 16),
            _heading(t('跨樓層升降機連接', 'Cross-floor lift links')),
            for (final lift in map.lifts.values)
              ListTile(
                key: ValueKey('mall-topology-lift-${lift.waitId}'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.elevator_outlined),
                title: Text('${t('升降機', 'Lift')} ${lift.group}'),
                subtitle: Text(
                  lift.exitId == null
                      ? t(
                          '${_position(map.anchorNode(lift.waitId)!)} · 未配對出口（唔可作跨層導航）',
                          '${_position(map.anchorNode(lift.waitId)!)} · No paired exit (not usable across floors)',
                        )
                      : t(
                          '${_position(map.anchorNode(lift.waitId)!)} → ${_position(map.anchorNode(lift.exitId!)!)} · 樓層標示 ${lift.floorSign}',
                          '${_position(map.anchorNode(lift.waitId)!)} to ${_position(map.anchorNode(lift.exitId!)!)} · Floor sign ${lift.floorSign}',
                        ),
                ),
              ),
          ],
          for (final floor in map.floors.values) _floor(context, floor),
        ],
      ),
    ),
  );
}

class _CurrentReview extends StatelessWidget {
  const _CurrentReview({
    required this.map,
    required this.settings,
    required this.verifiedViewIds,
    required this.version,
    required this.revision,
    required this.invalidations,
    required this.unsaved,
    required this.onTrial,
  });
  final MallMap map;
  final AppSettings settings;
  final Set<String>? verifiedViewIds;
  final int? version, revision;
  final Stream<void>? invalidations;
  final bool unsaved;
  final Future<void> Function()? onTrial;
  @override
  Widget build(BuildContext context) => StreamBuilder<bool>(
    stream: invalidations?.map((_) => true),
    builder: (context, snapshot) => snapshot.data == true || snapshot.hasError
        ? Text(
            mallText(
              settings,
              '路網已改動，請返回並重新開啟路網再檢查。',
              'Map changed. Reopen the map to review the latest recording.',
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MallDestinationReviewPanel(
                map: map,
                settings: settings,
                version: version,
                revision: revision,
                verifiedViewIds: verifiedViewIds,
              ),
              MallHealthReviewPanel(
                map: map,
                settings: settings,
                verifiedViewIds: verifiedViewIds,
                unsaved: unsaved,
                onTrial: onTrial,
              ),
            ],
          ),
  );
}

/// Deterministic breadth-first rows with separate columns for each recorded
/// location. No positional information is inferred from this drawing.
class _FloorDiagram extends StatelessWidget {
  const _FloorDiagram({
    required this.nodes,
    required this.edges,
    required this.starts,
    required this.tags,
    required this.openLabel,
    required this.closedLabel,
    required this.zoomLabel,
  });

  final List<MallNode> nodes;
  final List<MallSegment> edges;
  final Set<String> starts;
  final Map<String, List<String>> tags;
  final String openLabel, closedLabel, zoomLabel;

  @override
  Widget build(BuildContext context) {
    final rank = <String, int>{};
    void traverse(Iterable<String> seeds) {
      final queue = <String>[];
      for (final id in seeds) {
        if (!rank.containsKey(id)) {
          rank[id] = 0;
          queue.add(id);
        }
      }
      for (var i = 0; i < queue.length; i++) {
        final id = queue[i];
        for (final edge in edges.where((edge) => edge.fromId == id)) {
          if (!rank.containsKey(edge.toId)) {
            rank[edge.toId] = rank[id]! + 1;
            queue.add(edge.toId);
          }
        }
      }
    }

    traverse(
      nodes.where((node) => starts.contains(node.id)).map((node) => node.id),
    );
    for (final node in nodes) {
      if (!rank.containsKey(node.id)) traverse([node.id]);
    }
    const cardWidth = 144.0;
    const cardHeight = 96.0;
    const stepX = 174.0;
    const stepY = 132.0;
    const inset = 12.0;
    final rowCounts = <int, int>{};
    final boxes = <String, Rect>{};
    for (final node in nodes) {
      final column = rank[node.id]!;
      final row = rowCounts.update(
        column,
        (value) => value + 1,
        ifAbsent: () => 0,
      );
      boxes[node.id] = Rect.fromLTWH(
        inset + row * stepX,
        inset + column * stepY,
        cardWidth,
        cardHeight,
      );
    }
    final width = boxes.values.map((r) => r.right).reduce(math.max) + inset;
    final height = boxes.values.map((r) => r.bottom).reduce(math.max) + inset;
    final color = Theme.of(context).colorScheme;
    // Accessible readout is provided directly below the diagram, as a list of
    // actual nodes, edges and directions; the drawing creates no duplicate stops.
    return ExcludeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(openLabel, style: TextStyle(color: color.primary)),
          Text(closedLabel, style: TextStyle(color: color.error)),
          Text(zoomLabel, style: Theme.of(context).textTheme.bodySmall),
          LayoutBuilder(
            builder: (context, constraints) {
              final fit = math.min(1.0, constraints.maxWidth / width);
              return SizedBox(
                width: constraints.maxWidth,
                height: math.min(360.0, height * fit),
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1,
                  child: InteractiveViewer(
                    minScale: 1,
                    maxScale: 8,
                    child: FittedBox(
                      fit: BoxFit.contain,
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: width,
                        height: height,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: CustomPaint(
                                painter: _TopologyArrows(
                                  edges: edges,
                                  boxes: boxes,
                                  open: color.primary,
                                  closed: color.error,
                                ),
                              ),
                            ),
                            for (final node in nodes)
                              Positioned.fromRect(
                                rect: boxes[node.id]!,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: color.surfaceContainerHighest,
                                    border: Border.all(color: color.outline),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(7),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          node.name,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                          ),
                                        ),
                                        Text(
                                          tags[node.id]!.join(' · '),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _TopologyArrows extends CustomPainter {
  const _TopologyArrows({
    required this.edges,
    required this.boxes,
    required this.open,
    required this.closed,
  });

  final List<MallSegment> edges;
  final Map<String, Rect> boxes;
  final Color open, closed;

  Offset _border(Rect rect, Offset vector) {
    final factor = math.min(
      vector.dx == 0 ? double.infinity : rect.width / (2 * vector.dx.abs()),
      vector.dy == 0 ? double.infinity : rect.height / (2 * vector.dy.abs()),
    );
    return rect.center + vector * factor;
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final edge in edges) {
      final from = boxes[edge.fromId]!;
      final to = boxes[edge.toId]!;
      final vector = to.center - from.center;
      final length = vector.distance;
      if (length == 0) continue;
      final unit = vector / length;
      final tangent = Offset(-unit.dy, unit.dx);
      final reciprocal = edges.any(
        (other) => other.fromId == edge.toId && other.toId == edge.fromId,
      );
      final displacement = reciprocal ? tangent * 7 : Offset.zero;
      final begin = _border(from, vector) + displacement;
      final end = _border(to, -vector) + displacement - unit * 2;
      final paint = Paint()
        ..color = edge.blocked ? closed : open
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke;
      if (edge.blocked) {
        final span = (end - begin).distance;
        for (var step = 0.0; step < span; step += 11) {
          canvas.drawLine(
            begin + unit * step,
            begin + unit * math.min(step + 6, span),
            paint,
          );
        }
      } else {
        canvas.drawLine(begin, end, paint);
      }
      canvas.drawLine(end, end - unit * 10 + tangent * 5, paint);
      canvas.drawLine(end, end - unit * 10 - tangent * 5, paint);
    }
  }

  @override
  bool shouldRepaint(_TopologyArrows oldDelegate) =>
      oldDelegate.edges != edges ||
      oldDelegate.boxes != boxes ||
      oldDelegate.open != open ||
      oldDelegate.closed != closed;
}
