import 'mall_share_origin.dart';

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../route_memory/route_landmark_client.dart';
import '../route_memory/route_media.dart';
import '../route_memory/route_observation_source.dart';
import '../route_memory/route_token.dart';
import 'mall_map.dart';
import 'mall_floor_evidence.dart';
import 'mall_draft_journal.dart';
import 'mall_segment_evidence.dart';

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
    this.reviewedOldDoors = const {},
  });
  final String name, detail;
  final List<String> aliases;
  final MallSide side;
  final String? existingShopId;
  // Explicit per-approach review: true = still a shop entrance, false = no longer opens into this shop.
  final Map<String, bool> reviewedOldDoors;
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
    Map<String, Uint8List> media, {
    Map<String, bool> catalogClosures = const {},
    this.shareOrigin,
    this.cloudReaderUid,
  }) : views = List.unmodifiable(views),
       media = Map.unmodifiable(media),
       catalogClosures = Map.unmodifiable(catalogClosures);

  // Authenticated active closure overlay, distinct from the immutable saved
  // map's built-in closed segments. Memory only; no document format change.
  final Map<String, bool> catalogClosures;
  final MallShareOrigin? shareOrigin;
  // In-memory identity of the independently verified cloud read; never stored
  // in the route package or treated as a new authorization.
  final String? cloudReaderUid;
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
    required MallFloor floor,
    MallSavedMap? existing,
  }) : _floor = floor,
       baseVersion = existing?.version ?? 0,
       baseRevision = existing?.revision ?? 0,
       _floors = {...?existing?.map.floors, floor.id: floor},
       _nodes = {...?existing?.map.nodes},
       _starts = {...?existing?.map.starts},
       _segments = {...?existing?.map.segments},
       _committedSegmentIds = {...?existing?.map.segments.keys},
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
  MallFloor _floor;
  MallFloor get floor => _floor;
  Iterable<MallFloor> get floors => List.unmodifiable(_floors.values);
  final int baseVersion, baseRevision;
  final Map<String, MallFloor> _floors;
  final Map<String, MallNode> _nodes;
  final Map<String, MallStart> _starts;
  final Map<String, MallSegment> _segments;
  final Set<String> _committedSegmentIds;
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

  MallGate? get currentOutdoorGate => _gates[incomingId];

  void connectGate(MallGate gate) {
    if (gate.startId != _incomingId ||
        !atStart ||
        _direction != null ||
        (gate.appleVenueId != null &&
            !MallGate.validVenueId(gate.appleVenueId)) ||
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

  /// Change only the working floor of the same uncommitted guided map.
  /// This is not a location fix or a lift connection. Pairing still needs a
  /// new actually captured start and explicit same-lift/floor/facing check.
  void selectLiftFloor(String waitId, String label) {
    final wait = _lifts[waitId];
    final source = node(waitId)?.floorId;
    if (wait == null ||
        wait.exitId != null ||
        source == null ||
        _direction != null ||
        _approach != null ||
        !MallMap.validLabel(label)) {
      throw const FormatException('Invalid lift floor transition');
    }
    final matches = _floors.values
        .where((f) => MallFloorEvidence.sameFloorLabel(f.label, label))
        .toList();
    if (matches.length > 1 ||
        (matches.isNotEmpty && matches.single.id == source)) {
      throw const FormatException('Verify a different floor');
    }
    final target = matches.firstOrNull ?? MallFloor(newId(), label);
    final abandoned = _floor.id;
    _floors[target.id] = target;
    // A corrected selection in a brand-new unpublished map may drop only a
    // purely provisional empty floor. Never prune an existing saved floor or
    // a floor containing any captured node/route evidence.
    if (baseVersion == 0 &&
        abandoned != source &&
        abandoned != target.id &&
        !_nodes.values.any((node) => node.floorId == abandoned)) {
      _floors.remove(abandoned);
    }
    interruptCapture(discardUnanchoredSigns: true);
    _floor = target;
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
        !MallMap.validLabel(floorSign) ||
        MallFloorEvidence.conflicts(
          previewMap(),
          floor.id,
          const <String>[],
          verifiedFloorSign: floorSign,
        )) {
      throw const FormatException('Invalid lift exit');
    }
    _lifts[wait] = MallLift(l.group, wait, exitId: exit, floorSign: floorSign);
  }

  final Map<String, MallDirection> _unfinished;
  Map<String, MallDirection> get unfinished => Map.unmodifiable(_unfinished);
  int get _floorViews =>
      _starts.values
          .where((start) => _nodes[start.nodeId]?.floorId == floor.id)
          .length +
      _segments.values
          .where((edge) => _nodes[edge.fromId]?.floorId == floor.id)
          .fold<int>(0, (count, edge) => count + edge.orderedViewIds.length) +
      _signs.values
          .where((sign) => _nodes[sign.nodeId]?.floorId == floor.id)
          .length;

  int get _availableViews => math.min(
    MallMap.maxReferences - _views.length - _pendingSigns.length,
    MallMap.maxFloorReferences -
        _floorViews -
        _pendingSigns.values
            .where((sign) => _nodes[sign.nodeId]?.floorId == floor.id)
            .length,
  );

  // Pending signs and the complete approach/end group are reserved before
  // accepting extra candidates. Total and current-floor limits both apply.
  int get remainingViews => math.max(
    0,
    _availableViews - (_direction == null ? 0 : 2 + _intermediate.length),
  );

  int get newIntermediateCount => _segments.values
      .where((edge) => !_committedSegmentIds.contains(edge.id))
      .fold<int>(0, (count, edge) => count + edge.intermediateViewIds.length);

  /// Called only by MallStore after a confirmed save. This draft may no longer
  /// discard any of the just-persisted photographs as optional new extras.
  void markCommitted() => _committedSegmentIds.addAll(_segments.keys);

  /// Explicit fallback after a capacity error. Remove only uncommitted extra
  /// views; preserve the manual approach, arrival, turns, signs, shops, floor
  /// and gate connections, and all referenced media from prior saved versions.
  void discardNewIntermediateViews() {
    if (_direction != null || _pendingSigns.isNotEmpty) {
      throw const FormatException('Finish pending passage first');
    }
    final current = build();
    final drop = <String>{
      for (final edge in _segments.values)
        if (!_committedSegmentIds.contains(edge.id))
          ...edge.intermediateViewIds,
    };
    if (drop.isEmpty) return;
    final removed = _views.where((v) => drop.contains(v.viewId)).toList();
    if (removed.length != drop.length ||
        removed.any((v) => current.viewOwners[v.viewId] != v.nodeId)) {
      throw const FormatException('Invalid mall reference');
    }
    final replacements = <String, MallSegment>{
      for (final edge in _segments.values)
        if (!_committedSegmentIds.contains(edge.id) &&
            edge.intermediateViewIds.isNotEmpty)
          edge.id: MallSegment(
            edge.id,
            edge.fromId,
            edge.toId,
            edge.approachViewId,
            edge.endViewId,
            blocked: edge.blocked,
          ),
    };
    final remaining = _views.where((v) => !drop.contains(v.viewId)).toList();
    final retainedHashes = <String>{
      for (final v in remaining) ...[
        v.imageSha,
        if (v.featureSha != null) v.featureSha!,
      ],
    };
    final removeHashes = <String>{
      for (final v in removed) ...[
        v.imageSha,
        if (v.featureSha != null) v.featureSha!,
      ],
    }..removeAll(retainedHashes);
    _segments.addAll(replacements);
    _views.removeWhere((v) => drop.contains(v.viewId));
    _media.removeWhere((sha, _) => removeHashes.contains(sha));
  }

  // Only the last new terminal branch in this in-memory session is undoable.
  // Do not recreate destructive authority from a saved or restored snapshot.
  ({String edge, String origin, String? newShop, MallDirection? previousHint})?
  _lastLeaf;
  String? get undoableLeafId {
    final last = _lastLeaf;
    if (last == null ||
        last.edge != _incomingId ||
        _direction != null ||
        _committedSegmentIds.contains(last.edge)) {
      return null;
    }
    final edge = _segments[last.edge];
    if (edge == null ||
        edge.blocked ||
        _starts.values.any((s) => s.nodeId == edge.toId) ||
        _segments.values.any(
          (s) =>
              s.id != edge.id && (s.fromId == edge.toId || s.toId == edge.toId),
        ) ||
        _turns.keys.any(
          (k) =>
              k.incomingId == edge.id ||
              (k.outgoingId == edge.id && k.incomingId != last.origin),
        ) ||
        _unfinished.containsKey(edge.id) ||
        _lifts.containsKey(edge.id) ||
        _exits.values.any((e) => e.arrivalSegmentId == edge.id) ||
        _signs.values.any(
          (s) => s.nodeId == edge.toId || s.segmentId == edge.id,
        ) ||
        _pendingSigns.values.any(
          (s) => s.nodeId == edge.toId || s._segmentId == edge.id,
        ) ||
        _shops.values.any(
          (s) =>
              s.entrances.containsKey(edge.id) &&
              (s.id != last.newShop || s.entrances.length != 1),
        )) {
      return null;
    }
    return edge.id;
  }

  /// No filesystem delete. Only prune this private recording's unreferenced
  /// in-memory media. The journal retains its own independent version and CAS.
  void undoLastLeaf(String expectedEdge) {
    if (undoableLeafId != expectedEdge) {
      throw const FormatException('Cannot undo this recorded passage');
    }
    final last = _lastLeaf!,
        edge = _segments[expectedEdge]!,
        ids = edge.orderedViewIds.toSet();
    final removed = _views.where((v) => ids.contains(v.viewId)).toList();
    if (removed.length != ids.length ||
        removed.any((v) => v.nodeId != edge.id)) {
      throw const FormatException('Unverified references; undo blocked');
    }
    _segments.remove(edge.id);
    _nodes.remove(edge.toId);
    _turns.remove((incomingId: last.origin, outgoingId: edge.id));
    if (last.newShop != null) _shops.remove(last.newShop);
    if (last.previousHint case final hint?) _unfinished[last.origin] = hint;
    _views.removeWhere((v) => ids.contains(v.viewId));
    final remaining = {
      for (final v in _views) ...[
        v.imageSha,
        if (v.featureSha != null) v.featureSha!,
      ],
    };
    for (final v in removed) {
      for (final sha in [v.imageSha, if (v.featureSha != null) v.featureSha!]) {
        if (!remaining.contains(sha)) _media.remove(sha);
      }
    }
    _lastLeaf = null;
    _lastRecordedAnchorId = null;
    // Undoing data does not mean the user has walked back to the old pose.
    _incomingId = null;
  }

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
      if (edge.intermediateViewIds.contains(id)) return (label, 'intermediate');
      if (edge.approachViewId == id) return (label, 'approach');
      if (edge.endViewId == id) return (label, 'end');
    }
    return null;
  }

  bool canRetakeReference(String viewId) =>
      referenceLabel(viewId) != null &&
      !_segments.values.any(
        (edge) =>
            edge.intermediateViewIds.isNotEmpty &&
            edge.orderedViewIds.contains(viewId),
      );

  void replaceReference(String viewId, MallCapture capture) {
    if (!canRetakeReference(viewId) && referenceLabel(viewId) != null) {
      throw const FormatException('Retake ordered passage together');
    }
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
  String? _incomingId, _lastRecordedAnchorId;
  String? _repairSegmentId;
  Set<String> _repairShopIds = const {};
  String? get repairSegmentId => _repairSegmentId;
  Set<String> get repairShopIds => _repairShopIds;

  /// Supplies a form hint, never a selected route or live position.
  void describeRepair(String? segment, Iterable<String> shops) {
    if (baseVersion <= 0 ||
        (segment == null && shops.isEmpty) ||
        (segment != null &&
            (!_committedSegmentIds.contains(segment) ||
                !_segments.containsKey(segment))) ||
        !_shops.keys.toSet().containsAll(shops)) {
      throw const FormatException('Invalid repair source');
    }
    _repairSegmentId = segment;
    _repairShopIds = Set.unmodifiable(shops);
  }

  MallDirection? _direction;
  MallCapture? _approach;
  List<MallCapture> _intermediate = const [];

  String? get incomingId => _incomingId;
  MallDirection? get direction => _direction;
  bool get hasApproach => _approach != null;
  int get pendingIntermediateCount => _intermediate.length;
  bool get hasStart => _starts.isNotEmpty;
  Map<String, String> doorsToReview(String shopId, String? sameNode) => {
    for (final id in _shops[shopId]?.entrances.keys ?? const <String>[])
      if (_segments[id] case final edge?
          when !edge.blocked && edge.toId != sameNode)
        id: '${_floors[_nodes[edge.toId]!.floorId]!.label} · ${_nodes[edge.fromId]!.name} → ${_nodes[edge.toId]!.name}',
  };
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

  /// Arrival image only. An earlier approach image is not proof of arrival.
  Uint8List? returnReference(String id) {
    if (!approaches.containsKey(id)) return null;
    final viewId = _starts[id]?.viewId ?? _segments[id]?.endViewId;
    final view = _views
        .where((v) => v.nodeId == id && v.viewId == viewId)
        .firstOrNull;
    return view == null ? null : _media[view.imageSha];
  }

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
    if (captureCount > _availableViews) {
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
    _lastRecordedAnchorId = start.id;
    return start;
  }

  /// The companion returns to the physical point and aligns with this arrival
  /// before selecting it. Returning there never creates a reverse segment.
  void continueFrom(String incomingId) {
    if (_direction != null || !approaches.containsKey(incomingId)) {
      throw const FormatException('Invalid arrival');
    }
    _lastLeaf = null;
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

  void interruptCapture({bool discardUnanchoredSigns = false}) {
    if (_direction != null && _incomingId != null) {
      _unfinished[_incomingId!] = _direction!;
    }
    cancelSegment(discardUnanchoredSigns: discardUnanchoredSigns);
    _incomingId = null;
  }

  void beginSegment(MallDirection direction) {
    if (_incomingId == null || _direction != null) {
      throw const FormatException('Choose a verified start or arrival');
    }
    _ensureRoom(2);
    _lastLeaf = null;
    _direction = direction;
  }

  void recordApproach(MallCapture capture) {
    if (_direction == null) throw const FormatException('Choose a direction');
    _ensureRoom(2);
    _ensureDistinct(capture.reference(id, id));
    _approach = capture;
    _intermediate = const [];
  }

  MallCapture _frozenCandidate(MallCapture capture) => MallCapture(
    RouteKeyframe(
      Uint8List.fromList(capture.frame.bytes).asUnmodifiableView(),
      capture.frame.width,
      capture.frame.height,
      capture.frame.observation,
    ),
    capture.analysis,
    capturedAt: capture.capturedAt,
  );

  void _validateSelectedMedia(List<MallCapture> captures) {
    final images = <String>{
      for (final view in _views) view.imageSha,
      for (final sign in _pendingSigns.values) sign.capture.analysis.imageSha,
    };
    final features = <String>{
      for (final view in _views)
        if (view.featureSha != null) view.featureSha!,
      for (final sign in _pendingSigns.values)
        sha256.convert(sign.capture.analysis.feature).toString(),
    };
    for (final capture in captures) {
      final reference = capture.reference(id, id);
      if (sha256.convert(capture.frame.bytes).toString() !=
              reference.imageSha ||
          !images.add(reference.imageSha) ||
          !features.add(reference.featureSha!)) {
        throw const FormatException('Repeated position image');
      }
    }
  }

  /// Approve ordered earlier candidate views only for the selected directed
  /// passage. Commit nothing until a real manual endpoint is also recorded.
  /// Failure leaves the previous manual/selected approach untouched.
  void recordSelectedApproaches(
    MallCapture approach, {
    List<MallCapture> intermediate = const [],
  }) {
    if (_direction == null || _incomingId == null) {
      throw const FormatException('Choose a direction');
    }
    if (intermediate.isEmpty) {
      recordApproach(approach);
      return;
    }
    if (intermediate.length > MallSegment.maxIntermediateViews) {
      throw const FormatException('Invalid ordered candidates');
    }
    try {
      _ensureRoom(2 + intermediate.length);
    } on FormatException {
      throw const FormatException('Mall candidate limit');
    }
    final captures = [
      for (final capture in intermediate) _frozenCandidate(capture),
      _frozenCandidate(approach),
    ];
    _validateSelectedMedia(captures);
    if (!orderedMallCaptureEvidence(
      [for (final capture in captures) capture.reference(id, id)],
      routeId: id,
      routeVersion: baseRevision + 1,
      candidateCount: captures.length,
    )) {
      throw const FormatException('Invalid ordered candidates');
    }
    _intermediate = List.unmodifiable(captures.take(captures.length - 1));
    _approach = captures.last;
  }

  void cancelSegment({bool discardUnanchoredSigns = false}) {
    if (discardUnanchoredSigns) {
      // These signs were captured within an interrupted passage but have no
      // verified endpoint/segment. They are not anchored at the old start.
      for (final sign in _segmentSigns) {
        if (sign._segmentId == null) _pendingSigns.remove(sign.id);
      }
    }
    _direction = null;
    _approach = null;
    _intermediate = const [];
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
    _ensureRoom(2 + _intermediate.length);
    if (_intermediate.isNotEmpty) {
      final captures = [..._intermediate, approach, capture];
      _validateSelectedMedia(captures);
      if (!orderedMallCaptureEvidence(
        [for (final item in captures) item.reference(id, id)],
        routeId: id,
        routeVersion: baseRevision + 1,
        candidateCount: _intermediate.length + 1,
      )) {
        throw const FormatException('Invalid ordered candidates');
      }
    }
    final from = node(incoming)!;
    final end = _checkedNode(name, existingNodeId);
    if (from.id == end.id) throw const FormatException('Same position');
    final edge = MallSegment.withIntermediateViews(
      newId(),
      from.id,
      end.id,
      newId(),
      newId(),
      intermediateViewIds: [for (final _ in _intermediate) newId()],
    );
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
      final requiredDoors = existing == null
          ? <String>{}
          : doorsToReview(existing.id, existingNodeId).keys.toSet();
      if (door.reviewedOldDoors.length != requiredDoors.length ||
          !requiredDoors.containsAll(door.reviewedOldDoors.keys)) {
        throw const FormatException(
          'Confirm each previous shop entrance before saving the new door',
        );
      }
      shop = MallShop(
        existing?.id ?? newId(),
        floor.id,
        door.name,
        door.detail,
        door.aliases,
        {
          for (final old
              in existing?.entrances.entries ??
                  const <MapEntry<String, MallSide>>[])
            if (door.reviewedOldDoors[old.key] != false) old.key: old.value,
          edge.id: door.side,
        },
      );
    }

    _lastLeaf = existingNodeId == null && door?.existingShopId == null
        ? (
            edge: edge.id,
            origin: incoming,
            newShop: shop?.id,
            previousHint: _unfinished[incoming],
          )
        : null;
    _nodes[end.id] = end;
    _segments[edge.id] = edge;
    _turns[(incomingId: incoming, outgoingId: edge.id)] = direction;
    if (shop != null) _shops[shop.id] = shop;
    for (var i = 0; i < _intermediate.length; i++) {
      final item = _intermediate[i];
      _attach(item.reference(edge.id, edge.intermediateViewIds[i]), item);
    }
    _attach(mid, approach);
    _attach(finish, capture);
    for (var i = 0; i < _segmentSigns.length; i++) {
      _segmentSigns[i]._segmentId = edge.id;
      _segmentSigns[i]._order = i;
    }
    if (_unfinished[incoming] == direction) _unfinished.remove(incoming);
    _incomingId = edge.id;
    _lastRecordedAnchorId = edge.id;
    cancelSegment();
    return edge;
  }

  MallSignDraft recordSign(MallCapture capture) {
    final near = _incomingId == null ? null : node(_incomingId!);
    if (near == null) throw const FormatException('Record the start first');
    _ensureRoom(_direction == null ? 1 : 3 + _intermediate.length);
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
                shop.floorId == _nodes[draft.nodeId]?.floorId &&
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

  /// Persist only the completed graph plus draft-only sign review metadata.
  /// A partially captured passage becomes a resume hint, not an edge. This
  /// snapshot never changes the live session or publishes any route.
  MallDraftSnapshot journalSnapshot({String? pendingLiftWaitId}) {
    final resumeHints = <String, MallDirection>{
      ..._unfinished,
      if (_incomingId != null && _direction != null) _incomingId!: _direction!,
    };
    final pending = <MallDraftPendingSign>[], media = {..._media};
    for (final sign in _pendingSigns.values) {
      // An unfinished passage cannot establish a sign's location. It remains
      // transient inside the live recording, never promoted on recovery.
      if (sign._segmentId == null && _segmentSigns.contains(sign)) continue;
      final ref = sign.capture.reference(sign.id, 'pending-${sign.id}');
      pending.add(
        MallDraftPendingSign(
          id: sign.id,
          nodeId: sign.nodeId,
          reference: ref,
          segmentId: sign._segmentId,
          order: sign._order,
          confirmedName: sign.confirmedName,
          recognizedLabels: sign.capture.recognizedLabels,
        ),
      );
      media[ref.imageSha] = sign.capture.frame.bytes;
      media[ref.featureSha!] = sign.capture.analysis.feature;
    }
    return MallDraftSnapshot(
      mapId: id,
      name: name,
      floor: floor,
      baseVersion: baseVersion,
      baseRevision: baseRevision,
      map: hasStart ? _mapSnapshot(resumeHints: resumeHints) : null,
      views: _views,
      media: media,
      committedSegmentIds: _committedSegmentIds,
      pendingSigns: pending,
      pendingLiftWaitId: pendingLiftWaitId,
      lastRecordedAnchorId: _lastRecordedAnchorId,
      repairSegmentId: _repairSegmentId,
      repairShopIds: _repairShopIds,
    );
  }

  /// Never recreate a live position proof, active direction, lease or pending
  /// approach from disk. The companion must physically verify a new pose.
  factory MallRecording.restoreJournal(MallDraftSnapshot snapshot) {
    final committedMedia = <String, Uint8List>{
      for (final view in snapshot.views) ...{
        view.imageSha: snapshot.media[view.imageSha]!,
        if (view.featureSha != null)
          view.featureSha!: snapshot.media[view.featureSha!]!,
      },
    };
    final map = snapshot.map;
    // A new yet unpublished map still has version/revision zero.
    final draft = MallRecording(
      id: snapshot.mapId,
      name: snapshot.name,
      floor: snapshot.floor,
      existing: map == null
          ? null
          : MallSavedMap(
              map,
              snapshot.baseVersion,
              snapshot.baseRevision,
              snapshot.views,
              committedMedia,
            ),
    );
    draft._committedSegmentIds
      ..clear()
      ..addAll(snapshot.committedSegmentIds);
    for (final sign in snapshot.pendingSigns) {
      final view = sign.reference;
      final capture = MallCapture(
        RouteKeyframe(
          snapshot.media[view.imageSha]!,
          view.width,
          view.height,
          view.observation,
        ),
        LandmarkAnalysis(
          view.imageSha,
          snapshot.media[view.featureSha!]!,
          sign.recognizedLabels,
        ),
        capturedAt: DateTime.parse(view.savedAtUtc),
      );
      draft._pendingSigns[sign.id] =
          MallSignDraft._(sign.id, sign.nodeId, capture)
            .._segmentId = sign.segmentId
            .._order = sign.order
            .._confirmedName = sign.confirmedName;
    }
    draft._lastRecordedAnchorId = snapshot.lastRecordedAnchorId;
    if (snapshot.repairSegmentId != null || snapshot.repairShopIds.isNotEmpty) {
      draft.describeRepair(snapshot.repairSegmentId, snapshot.repairShopIds);
    }
    return draft;
  }

  MallMap build() {
    if (_direction != null || _pendingSigns.isNotEmpty) {
      throw const FormatException(
        'Finish or discard the pending segment and review signs',
      );
    }
    return _mapSnapshot();
  }

  /// Review only: a completed graph may be previewed before the remaining
  /// sign decisions are committed. Pending signs and unfinished photos are
  /// not navigation references. Never mutate draft, media or storage.
  MallMap previewMap() {
    if (_direction != null) {
      throw const FormatException('Finish or discard the pending segment');
    }
    return _mapSnapshot();
  }

  MallMap _mapSnapshot({Map<String, MallDirection>? resumeHints}) {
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
      unfinished: resumeHints ?? unfinished,
      gates: _gates.values,
      exits: _exits.values,
      lifts: _lifts.values,
    );
  }
}
