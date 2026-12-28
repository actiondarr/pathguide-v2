import 'mall_map.dart';

/// A read-only, directional assessment. It never produces navigation commands.
/// A reference manifest is evidence for this snapshot, not for live location.
enum RecordedJourneyStatus {
  complete,
  partial,
  needsRecording,
  blocked,
  requiresReview,
  unavailable,
}

class RecordedJourneyAssessment {
  const RecordedJourneyAssessment._(
    this.status,
    this.route, {
    this.blocked = const {},
    this.missingViews = const {},
    this.unfinished = const {},
    this.unpaired = const {},
    this.reachablePassages = const {},
  });
  final RecordedJourneyStatus status;
  final MallItinerary? route;
  final Set<String> blocked,
      missingViews,
      unfinished,
      unpaired,
      reachablePassages;
  bool get fieldVerified => false;

  static RecordedJourneyAssessment assess(
    MallMap map, {
    required String shopId,
    required String? startId,
    String? exitId,
    required bool returning,
    required Set<String>? verifiedViewIds,
  }) {
    const absent = RecordedJourneyAssessment._(
      RecordedJourneyStatus.unavailable,
      null,
    );
    const needsRecording = RecordedJourneyAssessment._(
      RecordedJourneyStatus.needsRecording,
      null,
    );
    if (!map.shops.containsKey(shopId)) return absent;
    if (startId == null || (returning && exitId == null)) return needsRecording;
    if (!map.starts.containsKey(startId) ||
        (returning &&
            (!map.returnStarts(shopId).contains(startId) ||
                !map.exits.containsKey(exitId)))) {
      return absent;
    }
    MallItinerary? route(bool closed) => returning
        ? map.itineraryToExit(startId, exitId!, includeBlocked: closed)
        : map.itinerary(startId, shopId, includeBlocked: closed);
    final open = route(false);
    if (open != null && open.walkingSegments.isNotEmpty) {
      final required = <String>{
        map.starts[startId]!.viewId,
        for (final edge in open.walkingSegments) ...edge.orderedViewIds,
        for (final leg in open.liftLegs) map.starts[leg.exitId]!.viewId,
      };
      final missing = verifiedViewIds == null
          ? <String>{}
          : required.difference(verifiedViewIds);
      return RecordedJourneyAssessment._(
        verifiedViewIds == null || missing.isNotEmpty
            ? RecordedJourneyStatus.requiresReview
            : RecordedJourneyStatus.complete,
        open,
        missingViews: Set.unmodifiable(missing),
      );
    }
    final recorded = route(true);
    if (recorded != null) {
      final closed = {
        for (final edge in recorded.walkingSegments)
          if (edge.blocked) edge.id,
      };
      if (closed.isNotEmpty) {
        return RecordedJourneyAssessment._(
          RecordedJourneyStatus.blocked,
          null,
          blocked: Set.unmodifiable(closed),
        );
      }
    }
    // Explain only reachable review points. Do not claim an unfinished branch
    // leads to this shop or extrapolate a missing lift connection.
    final unchecked = [startId],
        seen = <String>{},
        unfinished = <String>{},
        unpaired = <String>{};
    final reachable = <String>{};
    while (unchecked.isNotEmpty) {
      final pose = unchecked.removeLast();
      if (!seen.add(pose)) continue;
      if (map.unfinished.containsKey(pose)) unfinished.add(pose);
      final lift = map.lifts[pose];
      if (lift != null) {
        final exit = lift.exitId;
        if (exit == null) {
          unpaired.add(pose);
        } else {
          unchecked.add(exit);
        }
      }
      for (final edge in map.outgoing(pose)) {
        reachable.add(edge.id);
        unchecked.add(edge.id);
      }
    }
    return RecordedJourneyAssessment._(
      unfinished.isNotEmpty || unpaired.isNotEmpty
          ? RecordedJourneyStatus.needsRecording
          : reachable.isNotEmpty
          ? RecordedJourneyStatus.partial
          : RecordedJourneyStatus.unavailable,
      null,
      unfinished: Set.unmodifiable(unfinished),
      unpaired: Set.unmodifiable(unpaired),
      reachablePassages: Set.unmodifiable(reachable),
    );
  }
}
