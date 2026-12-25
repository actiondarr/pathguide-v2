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

Future<List<MallDestination>> searchMallShops(
  MallStore store,
  String query,
) async {
  final results = <MallDestination>[];
  for (final id in await store.activeIds()) {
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
