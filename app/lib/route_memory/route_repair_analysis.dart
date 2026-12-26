import '../mall/mall_map.dart';
import '../outdoor_routes/outdoor_gap_repair.dart';
import '../outdoor_routes/outdoor_track.dart';
import 'route_package.dart' show RouteSnapshot;

/// Companion-side evidence inventory. No storage, sensors, localization or
/// navigation actions. An entry is a request to review, never a new route.
enum RepairIssueKind {
  blockedSegment,
  reportedSegment,
  reportedShop,
  unfinishedPassage,
  unpairedLift,
  gpsGap,
  manualGap,
  shortSection,
  incompleteCovered,
  unavailableTrack,
}

typedef RepairJourney = ({
  String originId,
  String destinationId,
  String shopId,
  bool isReturn,
});

typedef RepairSource = ({String routeId, int version, int revision});

List<RepairJourney> _ordered(Iterable<RepairJourney> values) {
  final result = values.toSet().toList()
    ..sort((a, b) {
      final direction = (a.isReturn ? 1 : 0).compareTo(b.isReturn ? 1 : 0);
      if (direction != 0) return direction;
      final origin = a.originId.compareTo(b.originId);
      if (origin != 0) return origin;
      final dest = a.destinationId.compareTo(b.destinationId);
      return dest != 0 ? dest : a.shopId.compareTo(b.shopId);
    });
  return List.unmodifiable(result);
}

class RouteRepairItem {
  RouteRepairItem._(
    this.kind,
    this.targetId, {
    this.repairLeftSegment,
    Iterable<String> details = const [],
    Iterable<String> before = const [],
    Iterable<String> after = const [],
    Iterable<RepairJourney> affected = const [],
    Iterable<RepairJourney> alternative = const [],
  }) : detailIds = List.unmodifiable(details),
       beforeIds = List.unmodifiable(before),
       afterIds = List.unmodifiable(after),
       journeys = _ordered(affected),
       alternativeJourneys = _ordered(alternative);

  final RepairIssueKind kind;
  final String targetId;

  /// Stable within this source version; do not match IDs across revisions.
  String get id => '${kind.name}:$targetId';

  /// Only an existing eligible GPS repair target, never a guessed anchor.
  final int? repairLeftSegment;

  /// Existing evidence identifiers in the source's coordinate/ID system.
  /// An empty side has no independently recorded boundary.
  final List<String> detailIds, beforeIds, afterIds;
  final List<RepairJourney> journeys, alternativeJourneys;
}

class RouteRepairReport {
  RouteRepairReport._({
    required List<RouteRepairItem> entries,
    Iterable<String> reusable = const [],
    Map<String, List<RepairJourney>> shared = const {},
    Iterable<String> withoutReturn = const [],
    Iterable<String> blockedReturns = const [],
    Iterable<String> reportedReturns = const [],
    Iterable<int> forward = const [],
    Iterable<int> reverse = const [],
    this.sourceChanged = false,
  }) : items = List.unmodifiable(entries..sort(_byPriority)),
       reusableSegmentIds = Set.unmodifiable(reusable),
       sharedSegmentJourneys = Map.unmodifiable(shared),
       shopsWithoutReturn = Set.unmodifiable(withoutReturn),
       shopsWithBlockedReturn = Set.unmodifiable(blockedReturns),
       shopsWithReportedReturn = Set.unmodifiable(reportedReturns),
       forwardSections = Set.unmodifiable(forward),
       returnSections = Set.unmodifiable(reverse);

  final List<RouteRepairItem> items;

  /// Retained recordings, not permission to issue directions in a new context.
  final Set<String> reusableSegmentIds;
  final Map<String, List<RepairJourney>> sharedSegmentJourneys;
  final Set<String> shopsWithoutReturn,
      shopsWithBlockedReturn,
      shopsWithReportedReturn;
  final Set<int> forwardSections, returnSections;

  /// Supplied historical observations did not match this document version.
  final bool sourceChanged;

  static int _byPriority(RouteRepairItem a, RouteRepairItem b) {
    int rank(RepairIssueKind kind) => switch (kind) {
      RepairIssueKind.blockedSegment || RepairIssueKind.reportedSegment => 0,
      RepairIssueKind.unpairedLift || RepairIssueKind.incompleteCovered => 1,
      RepairIssueKind.reportedShop || RepairIssueKind.unavailableTrack => 2,
      RepairIssueKind.gpsGap || RepairIssueKind.manualGap => 3,
      RepairIssueKind.unfinishedPassage || RepairIssueKind.shortSection => 4,
    };
    final first = rank(a.kind).compareTo(rank(b.kind));
    if (first != 0) return first;
    final reach = b.journeys.length.compareTo(a.journeys.length);
    if (reach != 0) return reach;
    final kind = a.kind.index.compareTo(b.kind.index);
    if (kind != 0) return kind;
    final left = int.tryParse(a.targetId), right = int.tryParse(b.targetId);
    return left != null && right != null
        ? left.compareTo(right)
        : a.targetId.compareTo(b.targetId);
  }
}

abstract final class RouteRepairAnalysis {
  /// Use at the saved-route entry point: old, mismatched or unpublished
  /// return approvals are not accepted merely because the segment IDs match.
  static RouteRepairReport outdoorSnapshot(RouteSnapshot snapshot) {
    final track = snapshot.document.outdoor;
    if (track == null) throw ArgumentError('Outdoor route required');
    return outdoor(
      track,
      reverseVerifiedSegments: snapshot.canReplayReverse
          ? snapshot.reverseApproval!.verifiedSegments
          : const {},
    );
  }

  /// [reverseVerifiedSegments] is the parent owner's already version-checked
  /// approval, not raw input from the user. No section follows from a GPS note.
  static RouteRepairReport outdoor(
    OutdoorTrack track, {
    Set<int> reverseVerifiedSegments = const {},
  }) {
    final items = <RouteRepairItem>[];
    final replayable = track.replayableSegmentIndices.toSet();
    final forward = track.replayable ? replayable : <int>{};
    final reverse = forward.containsAll(reverseVerifiedSegments)
        ? reverseVerifiedSegments
        : const <int>{};
    if (!track.replayable) {
      items.add(
        RouteRepairItem._(
          RepairIssueKind.unavailableTrack,
          track.draftReason?.name ?? 'capacity',
        ),
      );
    }
    for (final i in track.traversalSegmentIndices.where(
      (i) => !replayable.contains(i),
    )) {
      items.add(
        RouteRepairItem._(RepairIssueKind.shortSection, '$i', details: ['$i']),
      );
    }
    final joins = {for (final join in track.gapRepairs) join.leftSegment};
    for (var left = 0; left + 1 < track.originalSegmentCount; left++) {
      if (!track.hasGap || joins.contains(left)) continue;
      final right = left + 1;
      final covered = track.coveredPassages.where((p) => p.leftSegment == left);
      items.add(
        RouteRepairItem._(
          track.manualGapConnections.containsKey(left)
              ? RepairIssueKind.manualGap
              : RepairIssueKind.gpsGap,
          '$left',
          details: [for (final p in covered) p.id],
          before: ['$left'],
          after: ['$right'],
          // A recorded visual bridge stays in the original/current version.
          // If a verified directed passage exists, GPS repair remains optional
          // through the pre-existing preview; it is not a missing visual route.
          repairLeftSegment:
              !covered.any((p) => p.usableFor(track)) &&
                  OutdoorGapRepairSession.canRepair(track, left)
              ? left
              : null,
        ),
      );
    }
    // A loss at the open end has no right anchor. It cannot become a join.
    if (track.hasGap && track.originalSegmentCount < 2) {
      items.add(
        RouteRepairItem._(
          RepairIssueKind.gpsGap,
          'open',
          before: [if (track.originalSegmentCount == 1) '0'],
        ),
      );
    }
    for (final p in track.coveredPassages) {
      // The GPS join takes priority for replay. The recorded visual evidence is retained unchanged.
      if (joins.contains(p.leftSegment)) continue;
      if (p.usableFor(track) &&
          track.coveredPassages
                  .where(
                    (other) =>
                        other.leftSegment == p.leftSegment &&
                        other.reverse == p.reverse &&
                        other.usableFor(track),
                  )
                  .length ==
              1) {
        continue;
      }
      items.add(
        RouteRepairItem._(
          RepairIssueKind.incompleteCovered,
          p.id,
          details: [
            p.reverse ? 'reverse' : 'forward',
            ...p.anchors.map((a) => a.id),
          ],
          before: [
            if (p.leftSegment >= 0 &&
                p.leftSegment < track.originalSegmentCount)
              '${p.reverse ? p.rightSegment : p.leftSegment}',
          ].where((id) => int.parse(id) < track.originalSegmentCount),
          after: [
            if (p.leftSegment >= 0 &&
                p.rightSegment < track.originalSegmentCount)
              '${p.reverse ? p.leftSegment : p.rightSegment}',
          ],
        ),
      );
    }
    return RouteRepairReport._(
      entries: items,
      forward: forward,
      reverse: reverse,
    );
  }

  /// [reportedShopIds] and [reportedSegmentIds] are explicit observations
  /// about the CURRENT open document. A stored report must also supply its
  /// [reportedAt] and the actual [current] identity. No session history, OCR
  /// label, timestamp or similarly named shop is used to infer a move/closure.
  static RouteRepairReport mall(
    MallMap map, {
    Set<String> reportedShopIds = const {},
    Set<String> reportedSegmentIds = const {},
    RepairSource? current,
    RepairSource? reportedAt,
  }) {
    final stale =
        (reportedAt != null && current != reportedAt) ||
        (current != null &&
            (current.routeId != map.id ||
                current.version <= 0 ||
                current.revision < 0));
    final reportedShops = stale
        ? const <String>{}
        : reportedShopIds.intersection(map.shops.keys.toSet());
    final reportedSegments = stale
        ? const <String>{}
        : reportedSegmentIds.intersection(map.segments.keys.toSet());
    final closed = {
      for (final edge in map.segments.values)
        if (edge.blocked) edge.id,
    };
    final excluded = {...closed, ...reportedSegments};
    // Immutable local what-if. The original graph is NEVER reopened or edited.
    var reviewMap = map;
    for (final id in reportedSegments.difference(closed)) {
      reviewMap = reviewMap.withPassageStatus(id, blocked: true);
    }
    final affected = <String, Set<RepairJourney>>{};
    final alternatives = <String, Set<RepairJourney>>{};
    final shopJourneys = <String, Set<RepairJourney>>{};
    final uses = <String, Set<RepairJourney>>{};
    final recordedReturn = <String>{};
    final openReturn = <String>{};
    // For each item compare with ONLY that item provisionally available.
    // These private analysis graphs never become navigable.
    final withoutOneClosure = {
      for (final id in excluded)
        id: reviewMap.withPassageStatus(id, blocked: false),
    };
    // Keep per-directed-journey planner results bounded to this analysis.
    void inspect(RepairJourney journey) {
      final origin = journey.originId, dest = journey.destinationId;
      MallItinerary? plan(MallMap graph, {bool includeBlocked = false}) =>
          journey.isReturn
          ? graph.itineraryToExit(origin, dest, includeBlocked: includeBlocked)
          : graph.itinerary(origin, dest, includeBlocked: includeBlocked);
      final open = excluded.contains(origin) ? null : plan(reviewMap);
      final historical = excluded.isEmpty
          ? open
          : plan(map, includeBlocked: true);
      if (historical == null && open == null) return;
      if (journey.isReturn &&
          (historical?.walkingSegments.isEmpty ?? true) &&
          (open?.walkingSegments.isEmpty ?? true)) {
        return;
      }
      final shopFlag = reportedShops.contains(journey.shopId);
      if (shopFlag) (shopJourneys[journey.shopId] ??= {}).add(journey);
      final hasOpen =
          open != null &&
          (!journey.isReturn || open.walkingSegments.isNotEmpty);
      if (journey.isReturn) {
        if (historical != null && historical.walkingSegments.isNotEmpty) {
          recordedReturn.add(journey.shopId);
        }
        if (hasOpen) openReturn.add(journey.shopId);
      }
      for (final entry in withoutOneClosure.entries) {
        if (excluded.contains(origin) && origin != entry.key) continue;
        final available = plan(entry.value);
        if (available == null ||
            !(origin == entry.key ||
                available.walkingSegments.any((s) => s.id == entry.key))) {
          continue;
        }
        (affected[entry.key] ??= {}).add(journey);
        if (hasOpen && !shopFlag) (alternatives[entry.key] ??= {}).add(journey);
      }
      if (open == null ||
          shopFlag ||
          (journey.isReturn && open.walkingSegments.isEmpty)) {
        return;
      }
      for (final segment in open.walkingSegments) {
        (uses[segment.id] ??= {}).add(journey);
      }
    }

    for (final shop in map.shops.values) {
      for (final origin in {...map.startingApproaches, ...closed}) {
        inspect((
          originId: origin,
          destinationId: shop.id,
          shopId: shop.id,
          isReturn: false,
        ));
      }
      for (final origin in map.returnStarts(shop.id)) {
        for (final exit in map.exits.values) {
          inspect((
            originId: origin,
            destinationId: exit.id,
            shopId: shop.id,
            isReturn: true,
          ));
        }
      }
    }

    final items = <RouteRepairItem>[];
    for (final id in excluded) {
      final edge = map.segments[id]!;
      items.add(
        RouteRepairItem._(
          closed.contains(id)
              ? RepairIssueKind.blockedSegment
              : RepairIssueKind.reportedSegment,
          id,
          details: [edge.fromId, edge.toId],
          before: [
            for (final turn in map.turns.keys)
              if (turn.outgoingId == id) turn.incomingId,
          ]..sort(),
          after: [edge.id],
          affected: affected[id] ?? const {},
          alternative: alternatives[id] ?? const {},
        ),
      );
    }
    for (final id in reportedShops) {
      final shop = map.shops[id]!;
      items.add(
        RouteRepairItem._(
          RepairIssueKind.reportedShop,
          id,
          details: shop.entrances.keys.toList()..sort(),
          before: {
            for (final turn in map.turns.keys)
              if (shop.entrances.containsKey(turn.outgoingId)) turn.incomingId,
          }.toList()..sort(),
          // The new doorway is unknown; an OLD arrival is not a new boundary.
          affected: shopJourneys[id] ?? const {},
        ),
      );
    }
    for (final e in map.unfinished.entries) {
      items.add(
        RouteRepairItem._(
          RepairIssueKind.unfinishedPassage,
          e.key,
          details: [e.value.name],
          before: [e.key],
        ),
      );
    }
    for (final lift in map.lifts.values.where((l) => l.exitId == null)) {
      items.add(
        RouteRepairItem._(
          RepairIssueKind.unpairedLift,
          lift.waitId,
          details: [lift.group],
          before: [lift.waitId],
        ),
      );
    }
    final unconfirmedDoors = {
      for (final id in reportedShops) ...map.shops[id]!.entrances.keys,
    };
    return RouteRepairReport._(
      entries: items,
      reusable: map.segments.keys.where(
        (id) =>
            !excluded.contains(id) &&
            (!unconfirmedDoors.contains(id) || uses.containsKey(id)),
      ),
      shared: {
        for (final e in uses.entries)
          if (e.value.length > 1) e.key: _ordered(e.value),
      },
      withoutReturn: map.shops.keys.where((id) => !recordedReturn.contains(id)),
      blockedReturns: recordedReturn.difference(openReturn),
      reportedReturns: recordedReturn.intersection(reportedShops),
      sourceChanged: stale,
    );
  }
}
