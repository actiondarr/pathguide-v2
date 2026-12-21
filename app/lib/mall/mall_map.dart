import 'dart:collection';

import '../navigation/navigation_models.dart' show Coordinate;

enum MallDirection { left, right, straight }

enum MallSide { left, right, ahead }

typedef MallPassage = ({String incomingId, String outgoingId});

class MallFloor {
  const MallFloor(this.id, this.label);
  final String id, label;

  Map<String, Object> toMap() => {'id': id, 'label': label};
  factory MallFloor.fromMap(Map value) =>
      MallFloor(value['id'] as String, value['label'] as String);
}

class MallNode {
  const MallNode(this.id, this.floorId, this.name);
  final String id, floorId, name;

  Map<String, Object> toMap() => {'id': id, 'floor': floorId, 'name': name};
  factory MallNode.fromMap(Map value) => MallNode(
    value['id'] as String,
    value['floor'] as String,
    value['name'] as String,
  );
}

/// A recorded stationary start pose. Its ID is the approach for the first turn.
class MallStart {
  const MallStart(this.id, this.nodeId, this.facing, this.viewId);
  final String id, nodeId, facing, viewId;

  Map<String, Object> toMap() => {
    'id': id,
    'node': nodeId,
    'facing': facing,
    'view': viewId,
  };
  factory MallStart.fromMap(Map value) => MallStart(
    value['id'] as String,
    value['node'] as String,
    value['facing'] as String,
    value['view'] as String,
  );
}

/// Each segment was walked and checked in this direction. Positions along it
/// are represented by two views, in the order they are encountered.
class MallSegment {
  const MallSegment(
    this.id,
    this.fromId,
    this.toId,
    this.approachViewId,
    this.endViewId, {
    this.blocked = false,
  });
  final String id, fromId, toId, approachViewId, endViewId;
  final bool blocked;

  Map<String, Object> toMap() => {
    'id': id,
    'from': fromId,
    'to': toId,
    'approachView': approachViewId,
    'endView': endViewId,
    'blocked': blocked,
  };
  factory MallSegment.fromMap(Map value) => MallSegment(
    value['id'] as String,
    value['from'] as String,
    value['to'] as String,
    value['approachView'] as String,
    value['endView'] as String,
    blocked: value['blocked'] as bool,
  );
}

class MallShop {
  MallShop(
    this.id,
    this.floorId,
    this.name,
    this.detail,
    Iterable<String> aliases,
    Map<String, MallSide> entrances,
  ) : aliases = List.unmodifiable(aliases),
      entrances = Map.unmodifiable(entrances);

  final String id, floorId, name, detail;
  final List<String> aliases;
  // Each key is the directed segment whose end is at the actual entrance.
  final Map<String, MallSide> entrances;

  Map<String, Object> toMap() => {
    'id': id,
    'floor': floorId,
    'name': name,
    'detail': detail,
    'aliases': aliases,
    'entrances': entrances.map((segment, side) => MapEntry(segment, side.name)),
  };
  factory MallShop.fromMap(Map value) => MallShop(
    value['id'] as String,
    value['floor'] as String,
    value['name'] as String,
    value['detail'] as String,
    (value['aliases'] as List).cast<String>(),
    (value['entrances'] as Map).map(
      (id, side) =>
          MapEntry(id as String, MallSide.values.byName(side as String)),
    ),
  );
}

/// Only signs assigned to a walked segment have an order and direction.
class MallSign {
  const MallSign(
    this.id,
    this.nodeId,
    this.name,
    this.viewId, {
    this.shopId,
    this.segmentId,
    this.order,
  });
  final String id, nodeId, name, viewId;
  final String? shopId, segmentId;
  final int? order;

  Map<String, Object?> toMap() => {
    'id': id,
    'nearNode': nodeId,
    'name': name,
    'view': viewId,
    if (shopId != null) 'shop': shopId,
    if (segmentId != null) 'segment': segmentId,
    if (order != null) 'order': order,
  };
  factory MallSign.fromMap(Map value) => MallSign(
    value['id'] as String,
    value['nearNode'] as String,
    value['name'] as String,
    value['view'] as String,
    shopId: value['shop'] as String?,
    segmentId: value['segment'] as String?,
    order: value['order'] as int?,
  );
}

/// Explicitly paired by a companion. A lift is never a walking segment.
/// Null exit means a waiting point recorded for later completion.
class MallLift {
  const MallLift(this.group, this.waitId, {this.exitId, this.floorSign});
  final String group, waitId;
  final String? exitId, floorSign;
  Map<String, Object?> toMap() => {
    'group': group,
    'wait': waitId,
    'exit': exitId,
    'sign': floorSign,
  };
  factory MallLift.fromMap(Map m) => MallLift(
    m['group'] as String,
    m['wait'] as String,
    exitId: m['exit'] as String?,
    floorSign: m['sign'] as String?,
  );
}

typedef MallItinerary = ({
  List<MallSegment> before,
  MallLift? lift,
  List<MallSegment> after,
});

/// A companion-verified outdoor coordinate for one recorded inward pose.
class MallGate {
  const MallGate(
    this.startId,
    this.coordinate, {
    required this.accuracy,
    required this.stepFree,
  });
  final String startId;
  final Coordinate coordinate;
  final double accuracy;
  final bool stepFree;
  Map<String, Object> toMap() => {
    'start': startId,
    'coordinate': coordinate.toMap(),
    'accuracy': accuracy,
    'stepFree': stepFree,
  };
  factory MallGate.fromMap(Map m) => MallGate(
    m['start'] as String,
    Coordinate.fromMap(m['coordinate'] as Map),
    accuracy: (m['accuracy'] as num).toDouble(),
    stepFree: m['stepFree'] as bool,
  );
}

class MallMap {
  MallMap({
    required this.id,
    required this.name,
    required Iterable<MallFloor> floors,
    required Iterable<MallNode> nodes,
    required Iterable<MallStart> starts,
    required Iterable<MallSegment> segments,
    required Map<MallPassage, MallDirection> turns,
    required Iterable<MallShop> shops,
    required Iterable<MallSign> signs,
    this.unfinished = const {},
    Iterable<MallLift> lifts = const [],
    Iterable<MallGate> gates = const [],
  }) : gates = _index(gates, (g) => g.startId),
       lifts = _index(lifts, (l) => l.waitId),
       floors = _index(floors, (floor) => floor.id),
       nodes = _index(nodes, (node) => node.id),
       starts = _index(starts, (start) => start.id),
       segments = _index(segments, (segment) => segment.id),
       turns = Map.unmodifiable(turns),
       shops = _index(shops, (shop) => shop.id),
       signs = _index(signs, (sign) => sign.id) {
    _validate();
  }

  final String id, name;
  final Map<String, MallGate> gates;
  final Map<String, MallLift> lifts;
  final Map<String, MallFloor> floors;
  final Map<String, MallNode> nodes;
  final Map<String, MallStart> starts;
  final Map<String, MallSegment> segments;
  final Map<MallPassage, MallDirection> turns;
  final Map<String, MallShop> shops;
  final Map<String, MallSign> signs;
  // Resume hints only. Never supply edges or evidence to the localizer.
  final Map<String, MallDirection> unfinished;

  static Map<String, T> _index<T>(Iterable<T> values, String Function(T) id) {
    final indexed = <String, T>{};
    for (final value in values) {
      final key = id(value);
      if (indexed.containsKey(key)) {
        throw const FormatException('Duplicate mall ID');
      }
      indexed[key] = value;
    }
    return Map.unmodifiable(indexed);
  }

  Map<String, String> _viewOwners() {
    final owners = <String, String>{};
    void add(String view, String owner) {
      if (!_validId(view) || owners.containsKey(view)) {
        throw const FormatException('Invalid mall reference');
      }
      owners[view] = owner;
    }

    for (final start in starts.values) {
      add(start.viewId, start.id);
    }
    for (final segment in segments.values) {
      add(segment.approachViewId, segment.id);
      add(segment.endViewId, segment.id);
    }
    for (final sign in signs.values) {
      add(sign.viewId, sign.id);
    }
    return Map.unmodifiable(owners);
  }

  late final Map<String, String> viewOwners = _viewOwners();

  static final _idPattern = RegExp(r'^[A-Za-z0-9_-]{1,80}$');
  static bool _validId(String value) => _idPattern.hasMatch(value);
  static bool validLabel(String value) =>
      value.isNotEmpty && value.length <= 120 && value == value.trim();

  void _validate() {
    final signPositions = <(String, int)>{};
    final ids = [
      ...floors.keys,
      ...nodes.keys,
      ...starts.keys,
      ...segments.keys,
      ...shops.keys,
      ...signs.keys,
    ];
    if (!_validId(id) ||
        !validLabel(name) ||
        floors.isEmpty ||
        starts.isEmpty ||
        ids.any((value) => !_validId(value)) ||
        ids.toSet().length != ids.length ||
        floors.values.any((floor) => !validLabel(floor.label)) ||
        nodes.values.any(
          (node) => !validLabel(node.name) || !floors.containsKey(node.floorId),
        ) ||
        starts.values.any(
          (start) =>
              !nodes.containsKey(start.nodeId) || !validLabel(start.facing),
        ) ||
        segments.values.any(
          (edge) =>
              edge.fromId == edge.toId ||
              !nodes.containsKey(edge.fromId) ||
              nodes[edge.fromId]?.floorId != nodes[edge.toId]?.floorId,
        ) ||
        turns.keys.any(
          (turn) =>
              anchorNode(turn.incomingId) == null ||
              anchorNode(turn.incomingId)?.id !=
                  segments[turn.outgoingId]?.fromId,
        ) ||
        shops.values.any(
          (shop) =>
              !validLabel(shop.name) ||
              (shop.detail.isNotEmpty && !validLabel(shop.detail)) ||
              shop.aliases.length > 8 ||
              shop.aliases.any((name) => !validLabel(name)) ||
              shop.entrances.isEmpty ||
              !floors.containsKey(shop.floorId) ||
              shop.entrances.keys.any(
                (id) => nodes[segments[id]?.toId]?.floorId != shop.floorId,
              ),
        ) ||
        signs.values.any(
          (sign) =>
              !nodes.containsKey(sign.nodeId) ||
              !validLabel(sign.name) ||
              (sign.segmentId == null) != (sign.order == null) ||
              (sign.segmentId != null &&
                  (segments[sign.segmentId]?.fromId != sign.nodeId ||
                      sign.order! < 0 ||
                      !signPositions.add((sign.segmentId!, sign.order!)))) ||
              (sign.shopId != null &&
                  shops[sign.shopId]?.floorId != nodes[sign.nodeId]?.floorId),
        )) {
      throw const FormatException('Invalid mall map');
    }
    for (final gate in gates.values) {
      if (!starts.containsKey(gate.startId) ||
          !gate.coordinate.valid ||
          !gate.accuracy.isFinite ||
          gate.accuracy <= 0 ||
          gate.accuracy > 10) {
        throw const FormatException('Invalid outdoor entrance');
      }
    }
    for (final l in lifts.values) {
      final exit = l.exitId;
      if (!validLabel(l.group) ||
          !segments.containsKey(l.waitId) ||
          (exit == null) != (l.floorSign == null) ||
          (exit != null &&
              (!starts.containsKey(exit) ||
                  !validLabel(l.floorSign!) ||
                  anchorNode(exit)!.floorId ==
                      anchorNode(l.waitId)!.floorId))) {
        throw const FormatException('Invalid lift connection');
      }
    }
    if (unfinished.keys.any((id) => anchorNode(id) == null)) {
      throw const FormatException('Invalid unfinished passage');
    }
    if (viewOwners.length > 64) {
      throw const FormatException('Too many mall references');
    }
  }

  MallNode? anchorNode(String incomingId) =>
      nodes[starts[incomingId]?.nodeId ?? segments[incomingId]?.toId];

  String? anchorView(String incomingId) =>
      starts[incomingId]?.viewId ?? segments[incomingId]?.endViewId;

  Iterable<String> get startingApproaches sync* {
    yield* starts.keys;
    for (final segment in segments.values) {
      if (!segment.blocked) yield segment.id;
    }
  }

  MallDirection? turn(String incomingId, String outgoingId) =>
      turns[(incomingId: incomingId, outgoingId: outgoingId)];

  Iterable<MallSegment> outgoing(
    String incomingId, {
    bool includeBlocked = false,
  }) => segments.values.where(
    (segment) =>
        (includeBlocked || !segment.blocked) &&
        turn(incomingId, segment.id) != null,
  );

  List<String> localizationViews(String floorId) => [
    for (final start in starts.values)
      if (nodes[start.nodeId]?.floorId == floorId) start.viewId,
    for (final edge in segments.values)
      if (nodes[edge.fromId]?.floorId == floorId) ...[
        edge.approachViewId,
        edge.endViewId,
      ],
    for (final sign in signs.values)
      if (nodes[sign.nodeId]?.floorId == floorId) sign.viewId,
  ];

  List<MallShop> search(String query) {
    final text = query.trim().toLowerCase();
    return shops.values
        .where(
          (shop) => [
            shop.name,
            shop.detail,
            ...shop.aliases,
          ].any((label) => label.toLowerCase().contains(text)),
        )
        .toList();
  }

  /// BFS is over arrivals because a verified turn belongs to a particular
  /// pair of incoming and outgoing segments. A closed incoming corridor can
  /// still be the last confirmed arrival, but never a new step of the route.
  List<MallSegment>? route(
    String incomingId,
    String shopId, {
    bool includeBlocked = false,
  }) {
    final path = itinerary(incomingId, shopId, includeBlocked: includeBlocked);
    return path == null ? null : [...path.before, ...path.after];
  }

  MallItinerary? itinerary(
    String incomingId,
    String shopId, {
    bool includeBlocked = false,
  }) {
    final shop = shops[shopId];
    final floor = anchorNode(incomingId)?.floorId;
    if (shop == null || floor == null) return null;
    if (floor == shop.floorId) {
      final walk = _walk(
        incomingId,
        shop.entrances.keys.toSet(),
        includeBlocked,
      );
      return walk == null
          ? null
          : (before: walk, lift: null, after: const <MallSegment>[]);
    }
    MallItinerary? best;
    for (final lift in lifts.values) {
      final exit = lift.exitId;
      if (exit == null ||
          anchorNode(lift.waitId)!.floorId != floor ||
          anchorNode(exit)!.floorId != shop.floorId) {
        continue;
      }
      final before = _walk(incomingId, {lift.waitId}, includeBlocked);
      if (before == null) continue;
      final after = _walk(exit, shop.entrances.keys.toSet(), includeBlocked);
      if (after == null || after.isEmpty) continue;
      if (best == null ||
          before.length + after.length <
              best.before.length + best.after.length) {
        best = (before: before, lift: lift, after: after);
      }
    }
    return best;
  }

  List<MallSegment>? _walk(
    String incomingId,
    Set<String> arrivals,
    bool includeBlocked,
  ) {
    final previous = <String, String?>{incomingId: null};
    final queue = Queue<String>()..add(incomingId);
    while (queue.isNotEmpty) {
      final current = queue.removeFirst();
      if (arrivals.contains(current) &&
          (includeBlocked || segments[current]?.blocked == false)) {
        final steps = <MallSegment>[];
        for (
          String? step = current;
          previous[step] != null;
          step = previous[step]
        ) {
          steps.add(segments[step]!);
        }
        return steps.reversed.toList(growable: false);
      }
      for (final segment in outgoing(current, includeBlocked: includeBlocked)) {
        if (previous.containsKey(segment.id)) continue;
        previous[segment.id] = current;
        queue.add(segment.id);
      }
    }
    return null;
  }

  MallMap withPassageStatus(String segmentId, {required bool blocked}) {
    final segment = segments[segmentId];
    if (segment == null) throw ArgumentError.value(segmentId, 'segmentId');
    return MallMap(
      id: id,
      name: name,
      floors: floors.values,
      nodes: nodes.values,
      starts: starts.values,
      segments: [
        for (final edge in segments.values)
          if (edge.id == segmentId)
            MallSegment(
              edge.id,
              edge.fromId,
              edge.toId,
              edge.approachViewId,
              edge.endViewId,
              blocked: blocked,
            )
          else
            edge,
      ],
      turns: turns,
      shops: shops.values,
      signs: signs.values,
      unfinished: unfinished,
      gates: gates.values,
      lifts: lifts.values,
    );
  }

  Map<String, Object> toMap() => {
    if (gates.isNotEmpty) 'gates': gates.values.map((g) => g.toMap()).toList(),
    if (lifts.isNotEmpty) 'lifts': lifts.values.map((l) => l.toMap()).toList(),
    if (unfinished.isNotEmpty)
      'unfinished': unfinished.map((key, value) => MapEntry(key, value.name)),
    'floors': floors.values.map((floor) => floor.toMap()).toList(),
    'nodes': nodes.values.map((node) => node.toMap()).toList(),
    'starts': starts.values.map((start) => start.toMap()).toList(),
    'segments': segments.values.map((segment) => segment.toMap()).toList(),
    'turns': [
      for (final turn in turns.entries)
        {
          'incoming': turn.key.incomingId,
          'outgoing': turn.key.outgoingId,
          'direction': turn.value.name,
        },
    ],
    'shops': shops.values.map((shop) => shop.toMap()).toList(),
    'signs': signs.values.map((sign) => sign.toMap()).toList(),
  };

  factory MallMap.fromMap(String id, String name, Map value) {
    final turns = <MallPassage, MallDirection>{};
    for (final turn in value['turns'] as List) {
      final key = (
        incomingId: turn['incoming'] as String,
        outgoingId: turn['outgoing'] as String,
      );
      if (turns.containsKey(key)) {
        throw const FormatException('Duplicate mall turn');
      }
      turns[key] = MallDirection.values.byName(turn['direction'] as String);
    }
    return MallMap(
      id: id,
      name: name,
      gates: (value['gates'] as List? ?? []).cast<Map>().map(MallGate.fromMap),
      lifts: (value['lifts'] as List? ?? []).cast<Map>().map(MallLift.fromMap),
      unfinished: Map.unmodifiable({
        for (final e in (value['unfinished'] as Map? ?? {}).entries)
          e.key as String: MallDirection.values.byName(e.value as String),
      }),
      floors: (value['floors'] as List).cast<Map>().map(MallFloor.fromMap),
      nodes: (value['nodes'] as List).cast<Map>().map(MallNode.fromMap),
      starts: (value['starts'] as List).cast<Map>().map(MallStart.fromMap),
      segments: (value['segments'] as List).cast<Map>().map(
        MallSegment.fromMap,
      ),
      turns: turns,
      shops: (value['shops'] as List).cast<Map>().map(MallShop.fromMap),
      signs: (value['signs'] as List).cast<Map>().map(MallSign.fromMap),
    );
  }
}
