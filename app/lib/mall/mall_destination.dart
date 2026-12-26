import '../navigation/navigation_models.dart';
import 'mall_map.dart';
import 'mall_recording.dart';
import 'mall_store.dart';

/// Retain only the graph after verifying a map. At the gate, reload the
/// selected map and reject a changed version rather than substituting it.
class MallDestination {
  MallDestination(MallSavedMap saved, this.shop)
    : map = saved.map,
      version = saved.version,
      revision = saved.revision;
  final MallMap map;
  final MallShop shop;
  final int version, revision;
  String get label => [
    shop.name,
    map.name,
    map.floors[shop.floorId]!.label,
    if (shop.detail.isNotEmpty) shop.detail,
  ].join(' · ');
  bool reachable(MallGate gate) => map.itinerary(gate.startId, shop.id) != null;
  List<MallGate> ranked(Map<String, double> distances) {
    final candidates = map.gates.values
        .where((g) => distances.containsKey(g.startId))
        .toList();
    int rank(MallGate gate) {
      final path = map.itinerary(gate.startId, shop.id);
      return (path == null ? 4 : 0) +
          (gate.stepFree ? 0 : 2) +
          (gate.accuracy <= 5 ? 0 : 1);
    }

    (int, int) complexity(MallGate g) {
      final path = map.itinerary(g.startId, shop.id);
      if (path == null) return (0, 0);
      return (path.liftLegs.length, path.walkingSegments.length);
    }

    candidates.sort((a, b) {
      final order = rank(a).compareTo(rank(b));
      if (order != 0) return order;
      final first = complexity(a), second = complexity(b);
      final rides = first.$1.compareTo(second.$1);
      if (rides != 0) return rides;
      final steps = first.$2.compareTo(second.$2);
      if (steps != 0) return steps;
      return distances[a.startId]!.compareTo(distances[b.startId]!);
    });
    return candidates;
  }

  Place place(MallGate gate) => Place(
    provider: MapProvider.apple,
    id: 'mall/${map.id}/${shop.id}/${gate.startId}',
    name: label,
    address: '${map.name} · ${map.anchorNode(gate.startId)!.name}',
    coordinate: gate.coordinate,
  );

  Future<MallSavedMap?> reload(MallStore store, MallGate gate) async {
    final latest = await store.readCurrent(map.id);
    if (latest.version != version ||
        latest.revision != revision ||
        !latest.map.gates.containsKey(gate.startId) ||
        latest.map.route(gate.startId, shop.id) == null) {
      return null;
    }
    return latest;
  }
}

/// A companion's explicit map binding identifies the *mall*, not the person.
/// GPS can offer a choice; only the normal indoor camera check gives directions.
class RecordedMallArrival {
  RecordedMallArrival(
    MallSavedMap saved,
    this.gate,
    this.shops,
    this._store,
    this.catalogGeneration,
  ) : map = saved.map,
      version = saved.version,
      revision = saved.revision;
  final MallMap map;
  final int version, revision;
  final MallGate gate;
  final List<MallDestination> shops;
  final MallStore _store;
  final int catalogGeneration;
  bool get stillCurrent => _store.catalogGeneration == catalogGeneration;
  Stream<void> get invalidations => _store.catalogChanges;
  bool sameRevision(RecordedMallArrival other) =>
      catalogGeneration == other.catalogGeneration &&
      map.id == other.map.id &&
      version == other.version &&
      revision == other.revision &&
      gate.startId == other.gate.startId &&
      gate.appleVenueId == other.gate.appleVenueId;
}

Future<RecordedMallArrival?> matchRecordedMallArrival(
  MallStore store,
  Place destination,
  WalkingRoute route,
  NavigationRules rules,
) async {
  final id = destination.appleVenueId;
  if (destination.provider != MapProvider.apple ||
      route.provider != destination.provider ||
      !MallGate.validVenueId(id) ||
      !destination.coordinate.valid ||
      route.polyline.isEmpty ||
      !route.polyline.last.valid ||
      destination.id.startsWith('mall/') ||
      destination.id.startsWith('entrance/') ||
      destination.id.startsWith('coordinate/')) {
    return null;
  }
  final observedGeneration = store.catalogGeneration;
  MallSavedMap? matched;
  List<MallGate> gates = [];
  // A partially unreadable catalogue is ambiguous. Propagate the exception;
  // the UI never substitutes a similarly named or nearby venue in that case.
  for (final mapId in await store.activeIds()) {
    final saved = await store.readCurrent(mapId);
    final paired = saved.map.gates.values.where((g) => g.appleVenueId == id);
    if (paired.isEmpty) continue;
    if (matched != null) return null;
    matched = saved;
    // Even an *unpaired* neighbouring entrance makes the user's entrance
    // ambiguous. Do not silently discard it because it has no usable path.
    gates = saved.map.gates.values
        .where(
          (g) =>
              g.coordinate.distanceTo(destination.coordinate) <=
                  rules.linkedEntranceRadius &&
              g.coordinate.distanceTo(route.polyline.last) <=
                  rules.linkedEntranceRadius,
        )
        .toList();
  }
  if (store.catalogGeneration != observedGeneration) {
    throw const FormatException('Mall catalog changed during lookup');
  }
  if (matched == null || gates.length != 1 || gates.single.appleVenueId != id) {
    return null;
  }
  final gate = gates.single;
  final shops = matched.map.shops.values
      .where((s) => matched!.map.itinerary(gate.startId, s.id) != null)
      .map((s) => MallDestination(matched!, s))
      .toList();
  if (shops.isEmpty) return null;
  return RecordedMallArrival(
    matched,
    gate,
    List.unmodifiable(shops),
    store,
    observedGeneration,
  );
}

Future<List<MallDestination>> searchMallShops(
  MallStore store,
  String query, {
  Iterable<String>? mapIds,
}) async {
  final results = <MallDestination>[];
  for (final id in mapIds ?? await store.activeIds()) {
    try {
      final saved = await store.readCurrent(id);
      for (final shop in saved.map.search(query)) {
        results.add(MallDestination(saved, shop));
      }
    } on Exception {
      // Unreadable maps cannot be used to plan a trip.
      continue;
    }
  }
  return results;
}
