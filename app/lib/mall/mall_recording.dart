import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../route_memory/route_landmark_client.dart';
import '../route_memory/route_media.dart';
import '../route_memory/route_observation_source.dart';
import '../route_memory/route_token.dart';
import 'mall_map.dart';

class MallCapture {
  MallCapture(this.frame, this.analysis, {DateTime? capturedAt})
    : capturedAt = (capturedAt ?? DateTime.now()).toUtc();
  final RouteKeyframe frame;
  final LandmarkAnalysis analysis;
  final DateTime capturedAt;

  late final List<String> recognizedLabels = List.unmodifiable(
    analysis.text.map((line) => line.trim()).where(MallMap.validLabel).toSet(),
  );

  CapturedRouteView reference(String ownerId, String viewId) =>
      CapturedRouteView(
        nodeId: ownerId,
        viewId: viewId,
        imageSha: analysis.imageSha,
        imageBytes: frame.bytes.length,
        width: frame.width,
        height: frame.height,
        savedAtUtc: capturedAt.toIso8601String(),
        observation: frame.observation,
        featureSha: sha256.convert(analysis.feature).toString(),
        featureBytes: analysis.feature.length,
      );
}

class MallDoorDetails {
  const MallDoorDetails({
    required this.name,
    required this.side,
    this.detail = '',
    this.aliases = const [],
    this.existingShopId,
  });
  final String name, detail;
  final List<String> aliases;
  final MallSide side;
  final String? existingShopId;
}

class MallSignDraft {
  MallSignDraft._(this.id, this.nodeId, this.capture);
  final String id, nodeId;
  final MallCapture capture;
  String? _segmentId;
  int? _order;
  String? _confirmedName;

  String? get confirmedName => _confirmedName;
  String get suggestion =>
      _confirmedName ?? capture.recognizedLabels.firstOrNull ?? '';
}

class MallSavedMap {
  MallSavedMap(
    this.map,
    this.version,
    this.revision,
    Iterable<CapturedRouteView> views,
    Map<String, Uint8List> media,
  ) : views = List.unmodifiable(views),
      media = Map.unmodifiable(media);

  final MallMap map;
  final int version, revision;
  final List<CapturedRouteView> views;
  final Map<String, Uint8List> media;
}

/// A companion explicitly checks each pose, direction, arrival and connection.
class MallRecording {
  MallRecording({
    required this.id,
    required this.name,
    required this.floor,
    MallSavedMap? existing,
  }) : baseRevision = existing?.revision ?? 0,
       _floors = {...?existing?.map.floors, floor.id: floor},
       _nodes = {...?existing?.map.nodes},
       _starts = {...?existing?.map.starts},
       _segments = {...?existing?.map.segments},
       _turns = {...?existing?.map.turns},
       _shops = {...?existing?.map.shops},
       _gates = {...?existing?.map.gates},
       _exits = {...?existing?.map.exits},
       _lifts = {...?existing?.map.lifts},
       _unfinished = {...?existing?.map.unfinished},
       _signs = {...?existing?.map.signs},
       _views = [...?existing?.views],
       _media = {...?existing?.media} {
    if ((existing != null &&
            (existing.map.id != id || existing.map.name != name)) ||
        !MallMap.validLabel(name) ||
        !MallMap.validLabel(floor.label)) {
      throw const FormatException('Invalid mall recording');
    }
  }

  final String id, name;
  final MallFloor floor;
  final int baseRevision;
  final Map<String, MallFloor> _floors;
  final Map<String, MallNode> _nodes;
  final Map<String, MallStart> _starts;
  final Map<String, MallSegment> _segments;
  final Map<MallPassage, MallDirection> _turns;
  final Map<String, MallShop> _shops;
  final Map<String, MallSign> _signs;
  final Map<String, MallGate> _gates;
  final Map<String, MallExit> _exits;
  Iterable<MallExit> get exits => _exits.values;
  Map<String, String> get exitGateChoices {
    final edge = _segments[_incomingId];
    if (edge == null ||
        edge.blocked ||
        _direction != null ||
        _exits.values.any((e) => e.arrivalSegmentId == edge.id)) {
      return const {};
    }
    return {
      for (final gate in _gates.values)
        if (_starts[gate.startId]?.nodeId == edge.toId)
          gate.startId: _nodes[edge.toId]!.name,
    };
  }

  MallGate? exitGate(String gateStartId) =>
      exitGateChoices.containsKey(gateStartId) ? _gates[gateStartId] : null;

  /// The companion attests actual outward orientation only after a new
  /// directed arrival has been captured; never duplicate an inward image.
  MallExit recordExit(String gateStartId) {
    if (exitGate(gateStartId) == null) {
      throw const FormatException('Invalid outward exit');
    }
    final exit = MallExit(newId(), gateStartId, _incomingId!);
    _exits[exit.id] = exit;
    return exit;
  }

  void connectGate(MallGate gate) {
    if (gate.startId != _incomingId ||
        !atStart ||
        _direction != null ||
        !gate.coordinate.valid ||
        !gate.accuracy.isFinite ||
        gate.accuracy <= 0 ||
        gate.accuracy > 10) {
      throw const FormatException('Invalid outdoor entrance');
    }
    _gates[gate.startId] = gate;
  }

  final Map<String, MallLift> _lifts;
  Iterable<MallLift> get lifts => _lifts.values;
  bool get atArrival => _segments.containsKey(incomingId);
  bool get atStart => _starts.containsKey(incomingId);
  String floorLabel(String arrival) => _floors[node(arrival)!.floorId]!.label;

  void recordLiftWait(String group) {
    final wait = incomingId;
    if (wait == null ||
        !atArrival ||
        _direction != null ||
        _lifts.containsKey(wait) ||
        !MallMap.validLabel(group)) {
      throw const FormatException('Invalid lift wait');
    }
    _lifts[wait] = MallLift(group, wait);
  }

  void pairLift(String wait, String floorSign) {
    final l = _lifts[wait];
    final exit = incomingId;
    if (l == null ||
        l.exitId != null ||
        exit == null ||
        !atStart ||
        _direction != null ||
        node(wait)!.floorId == floor.id ||
        !MallMap.validLabel(floorSign)) {
      throw const FormatException('Invalid lift exit');
    }
    _lifts[wait] = MallLift(l.group, wait, exitId: exit, floorSign: floorSign);
  }

  final Map<String, MallDirection> _unfinished;
  Map<String, MallDirection> get unfinished => Map.unmodifiable(_unfinished);
  int get remainingViews =>
      RouteMediaBounds.viewsPerRoute - _views.length - _pendingSigns.length;
  int get segmentCount => _segments.length;
  int get shopCount => _shops.length;
  Iterable<String> get references =>
      _views.map((v) => v.viewId).where((id) => referenceLabel(id) != null);
  (String, String)? referenceLabel(String id) {
    for (final start in _starts.values) {
      if (start.viewId == id && node(start.id)?.floorId == floor.id) {
        return (node(start.id)!.name, 'start');
      }
    }
    for (final edge in _segments.values) {
      if (node(edge.id)?.floorId != floor.id) continue;
      final label = '${_nodes[edge.fromId]!.name} → ${node(edge.id)!.name}';
      if (edge.approachViewId == id) return (label, 'approach');
      if (edge.endViewId == id) return (label, 'end');
    }
    return null;
  }

  void replaceReference(String viewId, MallCapture capture) {
    if (_direction != null || referenceLabel(viewId) == null) {
      throw const FormatException('Invalid reference');
    }
    final i = _views.indexWhere((v) => v.viewId == viewId);
    final old = _views[i];
    final next = capture.reference(old.nodeId, viewId);
    _ensureDistinct(next);
    _views.removeAt(i);
    _attach(next, capture);
    _media.removeWhere(
      (key, _) => !_views.any((v) => v.imageSha == key || v.featureSha == key),
    );
    _incomingId = null;
  }

  final List<CapturedRouteView> _views;
  final Map<String, Uint8List> _media;
  final _pendingSigns = <String, MallSignDraft>{};
  final _segmentSigns = <MallSignDraft>[];
  String? _incomingId;
  MallDirection? _direction;
  MallCapture? _approach;

  String? get incomingId => _incomingId;
  MallDirection? get direction => _direction;
  bool get hasApproach => _approach != null;
  bool get hasStart => _starts.isNotEmpty;
  Iterable<MallNode> get floorNodes =>
      _nodes.values.where((node) => node.floorId == floor.id);
  Iterable<MallShop> get floorShops =>
      _shops.values.where((shop) => shop.floorId == floor.id);
  Iterable<MallSignDraft> get pendingSigns => _pendingSigns.values;
  Iterable<String> get currentPassageSignLabels => _segmentSigns.reversed
      .map((sign) => sign.suggestion)
      .where((label) => label.isNotEmpty);
  Iterable<CapturedRouteView> get views => List.unmodifiable(_views);
  Map<String, Uint8List> get media => Map.unmodifiable(_media);

  MallNode? node(String incomingId) =>
      _nodes[_starts[incomingId]?.nodeId ?? _segments[incomingId]?.toId];

  Map<String, ({String label, bool isStart})> get approaches => {
    for (final start in _starts.values)
      if (node(start.id)?.floorId == floor.id)
        start.id: (label: start.facing, isStart: true),
    for (final segment in _segments.values)
      if (!segment.blocked && node(segment.id)?.floorId == floor.id)
        segment.id: (label: _nodes[segment.fromId]!.name, isStart: false),
  };

  static String newId() => newRouteToken();

  MallNode _checkedNode(String name, String? existingId) {
    if (existingId != null) {
      final node = _nodes[existingId];
      if (node == null || node.floorId != floor.id) {
        throw const FormatException('Invalid connection');
      }
      return node;
    }
    if (!MallMap.validLabel(name)) {
      throw const FormatException('Invalid position');
    }
    return MallNode(newId(), floor.id, name);
  }

  void _ensureRoom(int captureCount) {
    if (_views.length + _pendingSigns.length + captureCount >
        RouteMediaBounds.viewsPerRoute) {
      throw const FormatException('Mall reference limit');
    }
  }

  void _ensureDistinct(CapturedRouteView reference) {
    if (_views.any(
      (view) =>
          !_signs.containsKey(view.nodeId) &&
          (view.imageSha == reference.imageSha ||
              view.featureSha == reference.featureSha),
    )) {
      throw const FormatException('Repeated position image');
    }
  }

  void _attach(CapturedRouteView view, MallCapture capture) {
    _views.add(view);
    _media[view.imageSha] = Uint8List.fromList(capture.frame.bytes)
        .asUnmodifiableView();
    _media[view.featureSha!] = capture.analysis.feature;
  }

  MallStart recordStart({
    required String name,
    required String facing,
    required MallCapture capture,
    String? existingNodeId,
  }) {
    if (_direction != null || !MallMap.validLabel(facing)) {
      throw const FormatException('Invalid start');
    }
    _ensureRoom(1);
    final node = _checkedNode(name, existingNodeId);
    final start = MallStart(newId(), node.id, facing, newId());
    final view = capture.reference(start.id, start.viewId);
    _ensureDistinct(view);
    _nodes[node.id] = node;
    _starts[start.id] = start;
    _attach(view, capture);
    _incomingId = start.id;
    return start;
  }

  /// The companion returns to the physical point and aligns with this arrival
  /// before selecting it. Returning there never creates a reverse segment.
  void continueFrom(String incomingId) {
    if (_direction != null || !approaches.containsKey(incomingId)) {
      throw const FormatException('Invalid arrival');
    }
    _incomingId = incomingId;
  }

  Iterable<MallSegment> get connectionsToVerify => _segments.values.where(
    (edge) =>
        _direction == null &&
        !edge.blocked &&
        _incomingId != null &&
        edge.fromId == node(_incomingId!)?.id &&
        !_turns.containsKey((incomingId: _incomingId!, outgoingId: edge.id)),
  );

  void verifyConnection(String outgoingId, MallDirection direction) {
    if (!connectionsToVerify.any((edge) => edge.id == outgoingId)) {
      throw const FormatException('Invalid connection');
    }
    _turns[(incomingId: _incomingId!, outgoingId: outgoingId)] = direction;
  }

  void interruptCapture() {
    if (_direction != null && _incomingId != null) {
      _unfinished[_incomingId!] = _direction!;
    }
    cancelSegment();
    _incomingId = null;
  }

  void beginSegment(MallDirection direction) {
    if (_incomingId == null || _direction != null) {
      throw const FormatException('Choose a verified start or arrival');
    }
    _ensureRoom(2);
    _direction = direction;
  }

  void recordApproach(MallCapture capture) {
    if (_direction == null) throw const FormatException('Choose a direction');
    _ensureRoom(2);
    _ensureDistinct(capture.reference(id, id));
    _approach = capture;
  }

  void cancelSegment() {
    _direction = null;
    _approach = null;
    _segmentSigns.clear();
  }

  MallSegment finishSegment({
    required String name,
    required MallCapture capture,
    String? existingNodeId,
    MallDoorDetails? door,
  }) {
    final incoming = _incomingId;
    final direction = _direction;
    final approach = _approach;
    if (incoming == null || direction == null || approach == null) {
      throw const FormatException('Missing direction or approach');
    }
    final before = approach.frame.observation,
        after = capture.frame.observation;
    if ([
          'session',
          'generation',
          'clockEpoch',
          'routeId',
          'routeVersion',
        ].any((key) => before[key] == null || before[key] != after[key]) ||
        (after['sequence'] as int) <= (before['sequence'] as int) ||
        (after['capturedHostSeconds'] as num) <=
            (before['capturedHostSeconds'] as num)) {
      throw const FormatException('Interrupted segment');
    }
    _ensureRoom(2);
    final from = node(incoming)!;
    final end = _checkedNode(name, existingNodeId);
    if (from.id == end.id) throw const FormatException('Same position');
    final edge = MallSegment(newId(), from.id, end.id, newId(), newId());
    final mid = approach.reference(edge.id, edge.approachViewId);
    final finish = capture.reference(edge.id, edge.endViewId);
    _ensureDistinct(finish);
    if (mid.imageSha == finish.imageSha ||
        mid.featureSha == finish.featureSha) {
      throw const FormatException('Approach and arrival need different views');
    }

    MallShop? shop;
    if (door != null) {
      final existing = _shops[door.existingShopId];
      if (!MallMap.validLabel(door.name) ||
          (door.detail.isNotEmpty && !MallMap.validLabel(door.detail)) ||
          door.aliases.length > 8 ||
          door.aliases.any((name) => !MallMap.validLabel(name)) ||
          (door.existingShopId != null && existing?.floorId != floor.id) ||
          (existing == null &&
              _shops.values.any(
                (shop) =>
                    shop.floorId == floor.id &&
                    shop.name.toLowerCase() == door.name.toLowerCase() &&
                    shop.detail.toLowerCase() == door.detail.toLowerCase(),
              ))) {
        throw const FormatException('Check the shop name and unit');
      }
      shop = MallShop(
        existing?.id ?? newId(),
        floor.id,
        door.name,
        door.detail,
        door.aliases,
        {...?existing?.entrances, edge.id: door.side},
      );
    }

    _nodes[end.id] = end;
    _segments[edge.id] = edge;
    _turns[(incomingId: incoming, outgoingId: edge.id)] = direction;
    if (shop != null) _shops[shop.id] = shop;
    _attach(mid, approach);
    _attach(finish, capture);
    for (var i = 0; i < _segmentSigns.length; i++) {
      _segmentSigns[i]._segmentId = edge.id;
      _segmentSigns[i]._order = i;
    }
    if (_unfinished[incoming] == direction) _unfinished.remove(incoming);
    _incomingId = edge.id;
    cancelSegment();
    return edge;
  }

  MallSignDraft recordSign(MallCapture capture) {
    final near = _incomingId == null ? null : node(_incomingId!);
    if (near == null) throw const FormatException('Record the start first');
    _ensureRoom(_direction == null ? 1 : 3);
    final sign = MallSignDraft._(newId(), near.id, capture);
    _pendingSigns[sign.id] = sign;
    if (_direction != null) _segmentSigns.add(sign);
    return sign;
  }

  void confirmSignName(String signId, String name) {
    final sign = _pendingSigns[signId];
    if (sign == null || !MallMap.validLabel(name)) {
      throw const FormatException('Check the sign name');
    }
    sign._confirmedName = name;
  }

  void reviewSign(String signId, String? name) {
    final draft = _pendingSigns[signId];
    if (draft == null ||
        _segmentSigns.contains(draft) ||
        (name != null && !MallMap.validLabel(name))) {
      throw const FormatException('Check the sign name');
    }
    if (name != null) {
      final sameName = _shops.values
          .where(
            (shop) =>
                shop.floorId == floor.id &&
                [
                  shop.name,
                  ...shop.aliases,
                ].any((label) => label.toLowerCase() == name.toLowerCase()),
          )
          .toList();
      final sign = MallSign(
        draft.id,
        draft.nodeId,
        name,
        newId(),
        shopId: sameName.length == 1 ? sameName.single.id : null,
        segmentId: draft._segmentId,
        order: draft._order,
      );
      _signs[sign.id] = sign;
      _attach(draft.capture.reference(sign.id, sign.viewId), draft.capture);
    }
    _pendingSigns.remove(signId);
  }

  MallMap build() {
    if (_direction != null || _pendingSigns.isNotEmpty) {
      throw const FormatException(
        'Finish or discard the pending segment and review signs',
      );
    }
    return MallMap(
      id: id,
      name: name,
      floors: _floors.values,
      nodes: _nodes.values,
      starts: _starts.values,
      segments: _segments.values,
      turns: _turns,
      shops: _shops.values,
      signs: _signs.values,
      unfinished: unfinished,
      gates: _gates.values,
      exits: _exits.values,
      lifts: _lifts.values,
    );
  }
}
