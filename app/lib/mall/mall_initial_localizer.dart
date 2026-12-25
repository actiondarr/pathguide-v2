import 'mall_floor_evidence.dart';
import 'mall_map.dart';
import 'mall_navigation.dart';

class MallLocatedAnchor {
  const MallLocatedAnchor(this.anchorId, this.first, this.second);
  final String anchorId;
  final MallObservation first, second;
}

/// Standalone, bounded two-frame proof for an ordinary journey. Only actual
/// stationary directional reference views can establish an anchor; all other
/// views (including other floors and intermediate views) remain negatives.
class MallInitialLocalizer {
  MallInitialLocalizer(this.map, {this.onlyAnchor})
    : referenceIds = List.unmodifiable([
        for (final floor in map.floors.keys) ...map.localizationViews(floor),
      ]),
      _anchors = Map.unmodifiable({
        if (onlyAnchor == null)
          for (final id in map.startingApproaches)
            if (map.anchorView(id) != null) map.anchorView(id)!: id,
        if (onlyAnchor != null && map.anchorView(onlyAnchor) != null)
          map.anchorView(onlyAnchor)!: onlyAnchor,
      });

  final MallMap map;
  final String? onlyAnchor;
  final List<String> referenceIds;
  final Map<String, String> _anchors;
  Iterable<String> get eligibleViewIds => _anchors.keys;
  MallObservation? _first;
  String? _firstAnchor;
  int _lastSequence = -1;
  Duration? _lastCapture;

  void reset() {
    _first = null;
    _firstAnchor = null;
    _lastSequence = -1;
    _lastCapture = null;
  }

  /// Invalid/stale/ambiguous/other-floor/moving frames revoke the first vote.
  /// Returns the original two observations, not a supplemented location guess.
  MallLocatedAnchor? observe(MallObservation frame, {required Duration now}) {
    final time = frame.capturedAt;
    final priorTime = _lastCapture;
    if (frame.sequence <= _lastSequence ||
        time.isNegative ||
        time > now ||
        now - time > MallNavigation.maximumFrameAge ||
        (priorTime != null && time <= priorTime)) {
      _first = null;
      _firstAnchor = null;
      return null;
    }
    _lastSequence = frame.sequence;
    _lastCapture = time;
    final (matched, ambiguous) = MallNavigation.matchViews(
      frame.distances,
      referenceIds,
    );
    final anchor = _anchors[matched];
    final floor = anchor == null ? null : map.anchorNode(anchor)?.floorId;
    final sample = frame.stationarySample;
    if (ambiguous ||
        anchor == null ||
        floor == null ||
        sample == null ||
        !sample.isFinite ||
        sample < 0 ||
        frame.alignedEntranceView != matched ||
        MallFloorEvidence.conflicts(map, floor, frame.text)) {
      _first = null;
      _firstAnchor = null;
      return null;
    }
    final prior = _first;
    final same = _firstAnchor == anchor;
    final stepsChanged =
        prior?.walkingSteps != null &&
        frame.walkingSteps != null &&
        prior!.walkingSteps != frame.walkingSteps;
    _first = frame;
    _firstAnchor = anchor;
    if (!same ||
        prior == null ||
        now - prior.capturedAt > MallNavigation.maximumFrameAge ||
        time - prior.capturedAt > MallNavigation.maximumFrameAge ||
        sample <= prior.stationarySample! ||
        stepsChanged) {
      return null;
    }
    _first = null;
    _firstAnchor = null;
    return MallLocatedAnchor(anchor, prior, frame);
  }
}
