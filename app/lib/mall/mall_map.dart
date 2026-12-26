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

/// Each segment was walked and checked in this direction. Earlier optional
/// observations precede the existing approach and arrival, which keep their
/// original roles. A middle observation is never an anchor/arrival.
class MallSegment {
  const MallSegment(
    this.id,
    this.fromId,
    this.toId,
    this.approachViewId,
    this.endViewId, {
    this.blocked = false,
  }) : intermediateViewIds = const [];

  MallSegment.withIntermediateViews(
    this.id,
    this.fromId,
    this.toId,
    this.approachViewId,
    this.endViewId, {
    required Iterable<String> intermediateViewIds,
    this.blocked = false,
  }) : intermediateViewIds = List.unmodifiable(intermediateViewIds) {
    if (this.intermediateViewIds.length > maxIntermediateViews) {
      throw const FormatException('Too many intermediate views');
    }
  }

  static const maxIntermediateViews = 2;
  final String id, fromId, toId, approachViewId, endViewId;
  final bool blocked;
  final List<String> intermediateViewIds;

  Iterable<String> get orderedViewIds sync* {
    yield* intermediateViewIds;
    yield approachViewId;
    yield endViewId;
  }

  Map<String, Object> toMap() => {
    'id': id,
    'from': fromId,
    'to': toId,
    if (intermediateViewIds.isNotEmpty)
      'intermediateViews': intermediateViewIds,
    'approachView': approachViewId,
    'endView': endViewId,
    'blocked': blocked,
  };
  factory MallSegment.fromMap(Map value) => MallSegment.withIntermediateViews(
    value['id'] as String,
    value['from'] as String,
    value['to'] as String,
    value['approachView'] as String,
    value['endView'] as String,
    intermediateViewIds: value.containsKey('intermediateViews')
        ? (value['intermediateViews'] as List).cast<String>()
        : const [],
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

sealed class MallItineraryLeg {
  const MallItineraryLeg();
}

final class MallWalkLeg extends MallItineraryLeg {
  const MallWalkLeg(this.segment);
  final MallSegment segment;
}

final class MallLiftLeg extends MallItineraryLeg {
  const MallLiftLeg(this.lift, this.targetFloorId);
  final MallLift lift;
  final String targetFloorId;
  String get exitId => lift.exitId!;
}

/// Ordered verified transitions between direction-specific arrival poses.
/// Legacy before/lift/after accessors remain compatible for existing
/// zero/single-lift consumers. Multi-lift direction must use the typed legs.
class MallItinerary {
  MallItinerary(Iterable<MallItineraryLeg> legs)
    : legs = List.unmodifiable(legs);
  final List<MallItineraryLeg> legs;

  List<MallSegment> get walkingSegments => List.unmodifiable([
    for (final leg in legs.whereType<MallWalkLeg>()) leg.segment,
  ]);
  List<MallLiftLeg> get liftLegs =>
      List.unmodifiable(legs.whereType<MallLiftLeg>());
  List<MallSegment> get before => List.unmodifiable(
    legs
        .takeWhile((leg) => leg is MallWalkLeg)
        .cast<MallWalkLeg>()
        .map((leg) => leg.segment),
  );
  MallLift? get lift => liftLegs.firstOrNull?.lift;
  List<MallSegment> get after => List.unmodifiable(
    legs
        .skipWhile((leg) => leg is MallWalkLeg)
        .whereType<MallWalkLeg>()
        .map((leg) => leg.segment),
  );
}

/// A companion-verified outdoor coordinate for one recorded inward pose.
class MallGate {
  const MallGate(
    this.startId,
    this.coordinate, {
    required this.accuracy,
    required this.stepFree,
    this.appleVenueId,
  });

  /// Optional, explicitly paired Apple Maps place; never inferred by proximity.
  final String? appleVenueId;
  static bool validVenueId(String? value) =>
      value != null &&
      value.isNotEmpty &&
      value.length <= 256 &&
      !RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(value);
  final String startId;
  final Coordinate coordinate;
  final double accuracy;
  final bool stepFree;
  Map<String, Object> toMap() => {
    'start': startId,
    'coordinate': coordinate.toMap(),
    'accuracy': accuracy,
    'stepFree': stepFree,
    'appleVenueId': ?appleVenueId,
  };
  factory MallGate.fromMap(Map m) => MallGate(
    m['start'] as String,
    Coordinate.fromMap(m['coordinate'] as Map),
    accuracy: (m['accuracy'] as num).toDouble(),
    stepFree: m['stepFree'] as bool,
    appleVenueId: m['appleVenueId'] as String?,
  );
}

/// A separately walked, outward-facing arrival at a companion-verified
/// physical gate. An inward MallStart alone never supplies this proof.
class MallExit {
  const MallExit(this.id, this.gateStartId, this.arrivalSegmentId);
  final String id, gateStartId, arrivalSegmentId;
  Map<String, Object> toMap() => {
    'id': id,
    'gateStart': gateStartId,
    'arrivalSegment': arrivalSegmentId,
  };
  factory MallExit.fromMap(Map m) => MallExit(
    m['id'] as String,
    m['gateStart'] as String,
    m['arrivalSegment'] as String,
  );
}

class MallMap {
  static const maxReferences = 128;
  static const maxFloorReferences = 64;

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
    Iterable<MallExit> exits = const [],
  }) : exits = _index(exits, (e) => e.id),
       gates = _index(gates, (g) => g.startId),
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
  final Map<String, MallExit> exits;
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
      for (final viewId in segment.orderedViewIds) {
        add(viewId, segment.id);
      }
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
      ...exits.keys,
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
          (gate.appleVenueId != null &&
              !MallGate.validVenueId(gate.appleVenueId)) ||
          !gate.coordinate.valid ||
          !gate.accuracy.isFinite ||
          gate.accuracy <= 0 ||
          gate.accuracy > 10) {
        throw const FormatException('Invalid outdoor entrance');
      }
    }
    final exitArrivals = <String>{};
    for (final exit in exits.values) {
      final gate = gates[exit.gateStartId];
      final segment = segments[exit.arrivalSegmentId];
      if (gate == null ||
          segment == null ||
          anchorNode(gate.startId)?.id != segment.toId ||
          !exitArrivals.add(segment.id)) {
        throw const FormatException('Invalid outward mall exit');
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
    if (viewOwners.length > maxReferences ||
        floors.keys.any(
          (floor) => localizationViews(floor).length > maxFloorReferences,
        )) {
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
      if (nodes[edge.fromId]?.floorId == floorId) ...edge.orderedViewIds,
    for (final sign in signs.values)
      if (nodes[sign.nodeId]?.floorId == floorId) sign.viewId,
  ];

  // The search index is built only from the selected, verified record.
  // Remove separators, not meaningful punctuation inside a name/unit number.
  static List<String> _searchParts(String value) {
    final halfWidth = String.fromCharCodes(
      value.runes.map(
        (code) => code >= 0xff01 && code <= 0xff5e ? code - 0xfee0 : code,
      ),
    );
    return halfWidth
        .toLowerCase()
        .replaceAll(RegExp(r'\s+/\s+'), ' ')
        .split(RegExp(r'[\s\u3000·・，,、;；:：]+'))
        .where((part) => part.isNotEmpty)
        .toList();
  }

  static String _searchText(String value) => _searchParts(value).join();

  static String _chineseFloorNumber(int value) {
    const digits = ['零', '一', '二', '三', '四', '五', '六', '七', '八', '九'];
    if (value < 10) return digits[value];
    final tens = value ~/ 10;
    final ones = value % 10;
    return '${tens == 1 ? '' : digits[tens]}十'
        '${ones == 0 ? '' : digits[ones]}';
  }

  // Aliases are permitted only for equivalent, explicit floor notation in
  // the saved label. Never interpret the opaque floor ID, guess a number,
  // or treat lower ground (LG) as a basement (B1).
  static final _floorAliases = _buildFloorAliases();

  static Map<String, Set<String>> _buildFloorAliases() {
    final aliases = <String, Set<String>>{};
    void add(Set<String> group) {
      for (final value in group) {
        aliases[value] = group;
      }
    }

    add({'地下', 'g', 'gf', 'g/f', 'g樓', 'g楼', 'groundfloor'});
    add({'lg', 'lgf', 'lg/f', 'lowergroundfloor'});
    for (var floor = 1; floor <= 99; floor++) {
      final chinese = _chineseFloorNumber(floor);
      final normal = {
        '$floor樓',
        '$floor層',
        '$floor楼',
        '$floor层',
        '${floor}f',
        '$floor/f',
        'l$floor',
        'f$floor',
        'level$floor',
        '$chinese樓',
        '$chinese層',
        '$chinese楼',
        '$chinese层',
      };
      add(normal);
      // A bare ordinal is a valid floor label when it was explicitly saved
      // as such, not a new broad query alias for every numbered floor.
      aliases['$floor'] = {...normal, '$floor'};
      aliases[chinese] = {...normal, chinese};
      add({
        'b$floor',
        'b$floor樓',
        'b${floor}f',
        'basement$floor',
        '地庫$floor樓',
        '地庫$chinese樓',
        '地库$floor楼',
        '地库$chinese楼',
      });
    }
    return aliases;
  }

  static Set<String> _floorSearchLabels(String label) {
    final value = _searchText(label);
    return _floorAliases[value] ?? {value};
  }

  static bool _floorBoundary(
    String text,
    int from,
    int to,
    String token,
    Set<int> separators,
  ) {
    // Do not split an explicit larger floor number into a unit number and
    // a smaller floor alias (e.g. "13樓" as unit "1" then floor "3樓").
    const numbers = '0123456789零一二三四五六七八九十';
    if (from > 0 &&
        !separators.contains(from) &&
        numbers.contains(text[from - 1]) &&
        numbers.contains(token[0])) {
      return false;
    }
    if (to < text.length &&
        !separators.contains(to) &&
        numbers.contains(token[token.length - 1]) &&
        numbers.contains(text[to])) {
      return false;
    }
    return true;
  }

  bool _compoundShopMatch(MallShop shop, String query, Set<int> separators) {
    // A compound match uses two or more distinct recorded fields, including
    // a shop identity (name/alias or unit detail). Every character must be
    // consumed by a known field; no fuzzy matches or cross-map combination.
    const mallBit = 1, shopBit = 2, detailBit = 4, floorBit = 8;
    final fields = <(int, String)>[
      (mallBit, _searchText(name)),
      for (final label in [shop.name, ...shop.aliases])
        (shopBit, _searchText(label)),
      (detailBit, _searchText(shop.detail)),
      for (final label in _floorSearchLabels(floors[shop.floorId]!.label))
        (floorBit, label),
    ].where((field) => field.$2.isNotEmpty).toSet();
    final visited = <(int, int)>{};
    bool consume(int offset, int used) {
      if (offset == query.length) {
        return used & (shopBit | detailBit) != 0 && (used & (used - 1)) != 0;
      }
      if (!visited.add((offset, used))) return false;
      for (final (bit, token) in fields) {
        if (used & bit != 0 || !query.startsWith(token, offset)) continue;
        final end = offset + token.length;
        if (bit == floorBit &&
            !_floorBoundary(query, offset, end, token, separators)) {
          continue;
        }
        if (consume(end, used | bit)) return true;
      }
      return false;
    }

    return consume(0, 0);
  }

  List<MallShop> search(String query, {bool includeMallOnly = false}) {
    final text = query.trim().toLowerCase();
    if (text.isEmpty) return shops.values.toList();
    final parts = _searchParts(text);
    final normalized = parts.join();
    if (normalized.isEmpty) return [];
    final separators = <int>{};
    var length = 0;
    for (final part in parts) {
      length += part.length;
      separators.add(length);
    }
    // The indoor mall-list search historically allowed a mall name alone;
    // ordinary outdoor shop lookup and selected-map search did not.
    if (includeMallOnly &&
        (name.toLowerCase().contains(text) ||
            _searchText(name).contains(normalized))) {
      return shops.values.toList();
    }
    return shops.values.where((shop) {
      final labels = [shop.name, shop.detail, ...shop.aliases];
      // Preserve the old single-field substring match; also normalize common
      // input variants before comparing against any one stored field.
      if (labels.any(
        (label) =>
            label.toLowerCase().contains(text) ||
            _searchText(label).contains(normalized),
      )) {
        return true;
      }
      // Known field labels are at most 120 characters. Four distinct fields
      // are sufficient; a longer query cannot be a valid compound.
      return normalized.length <= 480 &&
          _compoundShopMatch(shop, normalized, separators);
    }).toList();
  }

  /// Search is over arrivals because a verified turn belongs to a particular
  /// pair of incoming and outgoing segments. A closed incoming corridor can
  /// still be the last confirmed arrival, but never a new step of the route.
  List<MallSegment>? route(
    String incomingId,
    String shopId, {
    bool includeBlocked = false,
  }) {
    final path = itinerary(incomingId, shopId, includeBlocked: includeBlocked);
    return path?.walkingSegments;
  }

  MallItinerary? itinerary(
    String incomingId,
    String shopId, {
    bool includeBlocked = false,
  }) {
    final shop = shops[shopId];
    if (shop == null) return null;
    return _itineraryTo(
      incomingId,
      shop.floorId,
      shop.entrances.keys.toSet(),
      includeBlocked,
    );
  }

  /// Only stationary departure views at a recorded shop's actual arrival node.
  /// A caller must still choose an open verified itinerary and re-localize.
  Iterable<String> returnStarts(String shopId) {
    final shop = shops[shopId];
    if (shop == null) return const [];
    final nodes = shop.entrances.keys
        .map((id) => segments[id]?.toId)
        .whereType<String>()
        .toSet();
    return starts.values
        .where((start) => nodes.contains(start.nodeId))
        .map((start) => start.id);
  }

  String? exitName(String exitId) {
    final exit = exits[exitId];
    return exit == null ? null : anchorNode(exit.gateStartId)?.name;
  }

  MallItinerary? itineraryToExit(
    String incomingId,
    String exitId, {
    bool includeBlocked = false,
  }) {
    final exit = exits[exitId];
    if (exit == null) return null;
    final floor = anchorNode(exit.arrivalSegmentId)?.floorId;
    if (floor == null) return null;
    return _itineraryTo(incomingId, floor, {
      exit.arrivalSegmentId,
    }, includeBlocked);
  }

  List<MallSegment>? routeToExit(
    String incomingId,
    String exitId, {
    bool includeBlocked = false,
  }) {
    final path = itineraryToExit(
      incomingId,
      exitId,
      includeBlocked: includeBlocked,
    );
    return path?.walkingSegments;
  }

  MallItinerary? _itineraryTo(
    String incomingId,
    String targetFloor,
    Set<String> arrivals,
    bool includeBlocked,
  ) {
    if (anchorNode(incomingId) == null) return null;
    // Lexicographic positive weights prefer fewer lift transfers, then fewer
    // recorded walking segments. IDs identify arrived direction, never merely
    // a node: only an explicitly verified turn can add a walking transition.
    final cost = <String, (int, int)>{incomingId: (0, 0)};
    final previous = <String, (String, MallItineraryLeg)>{};
    final frontier = <String>[incomingId];
    int compare((int, int) a, (int, int) b) {
      final lifts = a.$1.compareTo(b.$1);
      return lifts == 0 ? a.$2.compareTo(b.$2) : lifts;
    }

    final settled = <String>{};
    void add(String from, String to, MallItineraryLeg leg, (int, int) next) {
      if (settled.contains(to)) return;
      final old = cost[to];
      if (old != null && compare(next, old) >= 0) return;
      cost[to] = next;
      previous[to] = (from, leg);
      if (!frontier.contains(to)) frontier.add(to);
    }

    while (frontier.isNotEmpty) {
      // Stable ID tie-break gives deterministic route choice independent of
      // serialization / insertion order. Every state is settled at most once.
      frontier.sort((a, b) {
        final c = compare(cost[a]!, cost[b]!);
        return c == 0 ? a.compareTo(b) : c;
      });
      final current = frontier.removeAt(0);
      if (!settled.add(current)) continue;
      if (arrivals.contains(current) &&
          anchorNode(current)?.floorId == targetFloor &&
          (includeBlocked || segments[current]?.blocked == false)) {
        final result = <MallItineraryLeg>[];
        for (var id = current; previous[id] != null;) {
          final (from, leg) = previous[id]!;
          result.add(leg);
          id = from;
        }
        return MallItinerary(result.reversed);
      }
      final c = cost[current]!;
      for (final segment in outgoing(current, includeBlocked: includeBlocked)) {
        add(current, segment.id, MallWalkLeg(segment), (c.$1, c.$2 + 1));
      }
      final lift = lifts[current];
      final exit = lift?.exitId;
      if (lift != null &&
          exit != null &&
          (includeBlocked || segments[current]?.blocked == false)) {
        final floor = anchorNode(exit)?.floorId;
        // Validation also requires an explicit floor sign and an actual start
        // pose at the exit. Do not fabricate any reverse or unpaired ride.
        if (floor != null &&
            lift.floorSign != null &&
            starts.containsKey(exit)) {
          add(current, exit, MallLiftLeg(lift, floor), (c.$1 + 1, c.$2));
        }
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
            MallSegment.withIntermediateViews(
              edge.id,
              edge.fromId,
              edge.toId,
              edge.approachViewId,
              edge.endViewId,
              intermediateViewIds: edge.intermediateViewIds,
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
      exits: exits.values,
      lifts: lifts.values,
    );
  }

  Map<String, Object> toMap() => {
    if (exits.isNotEmpty) 'exits': exits.values.map((e) => e.toMap()).toList(),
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
      exits: (value['exits'] as List? ?? []).cast<Map>().map(MallExit.fromMap),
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
