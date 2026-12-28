import 'dart:typed_data';

import 'mall_camera.dart';
import 'mall_floor_evidence.dart';
import 'mall_initial_localizer.dart';
import 'mall_navigation.dart';
import 'mall_recording.dart';

/// Presentation of the last usable comparison, never a navigation lease.
enum MallGateCheckStatus {
  waiting,
  needFreshView,
  floorConflict,
  entranceUnverified,
}

/// Physical entrance evidence only. No selected shop, route or turn.
class MallGateWitness {
  MallGateWitness({
    required this.saved,
    required this.startId,
    required this.camera,
    required this.contextCurrent,
  }) : _locator = MallInitialLocalizer(saved.map, onlyAnchor: startId) {
    final view = saved.map.anchorView(startId);
    final index = {for (final item in saved.views) item.viewId: item};
    if (!saved.map.gates.containsKey(startId) ||
        view == null ||
        index[view] == null) {
      throw const FormatException('Missing recorded entrance');
    }
    for (final id in _locator.referenceIds) {
      final bytes = saved.media[index[id]?.featureSha];
      if (bytes == null || bytes.isEmpty) {
        throw const FormatException('Missing reference');
      }
      _references[id] = bytes;
    }
    final image = saved.media[index[view]!.imageSha];
    if (image == null || image.isEmpty) {
      throw const FormatException('Missing entrance image');
    }
    _entranceImages[view] = image;
  }

  final MallSavedMap saved;
  final String startId;
  final MallCamera camera;
  // Must include active task, live GPS entry evidence, map revision and foreground.
  final bool Function() contextCurrent;
  final MallInitialLocalizer _locator;
  final _references = <String, Uint8List>{},
      _entranceImages = <String, Uint8List>{};
  int _epoch = 0;
  int? _generation;
  bool _busy = false;
  Duration? _after;
  MallLocatedAnchor? _proof;
  MallGateCheckStatus _status = MallGateCheckStatus.waiting;
  MallGateCheckStatus get status => _status;

  bool get _enabled =>
      contextCurrent() && camera.running && !camera.viewBlocked;

  bool get current => remainingValidity != null;

  /// Zero is valid at the inclusive boundary; null means do not offer a
  /// verified gate. Recheck on resume and again when a user selects a shop.
  Duration? get remainingValidity {
    final proof = _proof;
    if (!_enabled) {
      if (proof != null) reset();
      return null;
    }
    if (proof == null || _generation != camera.generation) return null;
    final now = camera.now;
    if (now < proof.second.capturedAt) return null;
    final remaining =
        MallNavigation.maximumFrameAge - (now - proof.first.capturedAt);
    return remaining.isNegative ? null : remaining;
  }

  /// Invalidates both frames and any unfinished asynchronous read.
  void reset() {
    ++_epoch;
    _proof = null;
    _status = MallGateCheckStatus.waiting;
    _generation = camera.generation;
    _after = camera.now;
    _locator.reset();
  }

  /// Borrows the running camera. Never opens, stops or disposes it.
  Future<bool> sample() async {
    // Even after a dark or obscured frame the owner must keep sampling:
    // the shared camera needs two healthy frames to exit its hold.
    if (!contextCurrent() || !camera.running) {
      reset();
      return false;
    }
    if (_busy) return false;
    if (_generation != null && _generation != camera.generation) reset();
    _generation = camera.generation;
    final ticket = _epoch;
    bool valid() =>
        ticket == _epoch && _enabled && _generation == camera.generation;
    _busy = true;
    try {
      final result = await camera.observe(
        _references,
        entranceImages: _entranceImages,
        hasSigns: false,
        verifyingFloor: true,
      );
      if (!valid()) {
        if (ticket == _epoch) reset();
        return false;
      }
      if (result == null ||
          result.walkingStatus != 'available' ||
          (_after != null && result.observation.capturedAt <= _after!) ||
          !await camera.observationStillCurrent(
            result.frame,
            result.observation.capturedAt,
          ) ||
          !valid()) {
        if (ticket == _epoch) reset();
        return false;
      }
      final observation = result.observation;
      final proof = _locator.observe(observation, now: camera.now);
      _proof = proof;
      final floor = saved.map.anchorNode(startId)?.floorId;
      final (matched, ambiguous) = MallNavigation.matchViews(
        observation.distances,
        _locator.referenceIds,
      );
      final desired = saved.map.anchorView(startId);
      _status = proof != null
          ? MallGateCheckStatus.waiting
          : floor != null &&
                MallFloorEvidence.conflicts(saved.map, floor, observation.text)
          ? MallGateCheckStatus.floorConflict
          : ambiguous ||
                matched != desired ||
                observation.alignedEntranceView != desired
          ? MallGateCheckStatus.entranceUnverified
          : MallGateCheckStatus.needFreshView;
      if (proof != null) {
        // Keep a sliding two-frame window without inventing a new observation.
        _locator.reset();
        _locator.observe(proof.second, now: camera.now);
      }
      return current;
    } catch (_) {
      if (ticket == _epoch) reset();
      return false;
    } finally {
      _busy = false;
    }
  }
}
