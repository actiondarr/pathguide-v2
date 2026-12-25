import 'dart:typed_data';
import 'dart:ui' as ui;

import 'mall_map.dart';
import 'mall_recording.dart';

/// Curation-only thumbnail. It is never a FeaturePrint match or a location.
class MallCandidateFrame {
  MallCandidateFrame({
    required this.capture,
    required this.generation,
    required Uint8List thumbnail,
  }) : thumbnail = Uint8List.fromList(thumbnail).asUnmodifiableView();

  final MallCapture capture;
  final int generation;
  final Uint8List thumbnail;

  static Future<Uint8List> smallLuma(Uint8List jpeg) async {
    final codec = await ui.instantiateImageCodec(
      jpeg,
      targetWidth: 16,
      targetHeight: 16,
    );
    try {
      final frame = (await codec.getNextFrame()).image;
      try {
        final rgba = (await frame.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        return Uint8List.fromList([
          for (var i = 0; i < frame.width * frame.height; i++)
            (rgba.getUint8(i * 4) * 3 +
                    rgba.getUint8(i * 4 + 1) * 6 +
                    rgba.getUint8(i * 4 + 2)) ~/
                10,
        ]);
      } finally {
        frame.dispose();
      }
    } finally {
      codec.dispose();
    }
  }
}

/// The collector is scoped to an explicitly chosen directed passage. It owns
/// memory only, never the store, topology or an inferred position.
class MallCandidateBuffer {
  MallCandidateBuffer({
    required this.routeId,
    required this.routeVersion,
    required this.generation,
    required this.incomingId,
    required this.direction,
  });

  static const capacity = 8;
  final String routeId, incomingId;
  final int routeVersion, generation;
  final MallDirection direction;
  final _frames = <MallCandidateFrame>[];
  List<MallCandidateFrame> get frames => List.unmodifiable(_frames);
  ({String session, int generation, String clockEpoch})? _identity;
  int? _viewEpoch, _lastSequence;
  double? _lastHost;

  /// Invalidate retained pictures on interruption or view loss. Watermarks
  /// remain, so an older reply cannot re-enter this collection.
  void clear() => _frames.clear();

  bool add(MallCandidateFrame item) {
    final h = item.capture.frame.observation;
    final session = h['session'],
        captureGen = h['generation'],
        clock = h['clockEpoch'],
        sequence = h['sequence'],
        host = h['capturedHostSeconds'],
        view = h['viewEpoch'],
        age = h['ageMs'];
    if (item.generation != generation ||
        h['routeId'] != routeId ||
        h['routeVersion'] != routeVersion ||
        session is! String ||
        session.isEmpty ||
        captureGen is! int ||
        clock is! String ||
        clock.isEmpty ||
        h['rotationDegrees'] != 90 ||
        h['cameraHealth'] != 'clear' ||
        view is! int ||
        view < 0 ||
        sequence is! int ||
        sequence <= 0 ||
        host is! num ||
        !host.isFinite ||
        host < 0 ||
        age is! num ||
        !age.isFinite ||
        age < 0 ||
        age > 1000 ||
        item.thumbnail.length != 256) {
      clear();
      return false;
    }
    final identity = (
      session: session,
      generation: captureGen,
      clockEpoch: clock,
    );
    if (_identity != null && _identity != identity) {
      clear();
      return false;
    }
    if ((_lastSequence != null && sequence <= _lastSequence!) ||
        (_lastHost != null && host <= _lastHost!) ||
        (_viewEpoch != null && view < _viewEpoch!)) {
      return false;
    }
    _identity = identity;
    _lastSequence = sequence;
    _lastHost = host.toDouble();
    final changedView = _viewEpoch != null && view != _viewEpoch;
    _viewEpoch = view;
    final duplicate = _frames.indexWhere(
      (old) =>
          old.capture.analysis.imageSha == item.capture.analysis.imageSha ||
          _similar(old.thumbnail, item.thumbnail),
    );
    if (duplicate >= 0) {
      if (!changedView) return false;
      // A new clear view can replace a near-repeat rather than use an old
      // epoch as the current review proof. Already accepted diverse views
      // remain historical evidence on this explicitly chosen passage.
      _frames.removeAt(duplicate);
      _frames.add(item);
      return true;
    }
    // Retain an early reference and the newest diverse pictures. A long
    // passage does not need a growing image buffer or a second camera.
    if (_frames.length == capacity) _frames.removeAt(1);
    _frames.add(item);
    return true;
  }

  static bool _similar(Uint8List a, Uint8List b) {
    final aMean = a.reduce((x, y) => x + y) / a.length;
    final bMean = b.reduce((x, y) => x + y) / b.length;
    double difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference += ((a[i] - aMean) - (b[i] - bMean)).abs();
    }
    // An engineering curation threshold, not proof of position or heading.
    return difference / a.length < 12;
  }
}

/// The companion chooses the near-arrival approach independently of earlier
/// references. The endpoint is still captured by the existing manual flow.
class MallCandidateSelection {
  MallCandidateSelection({
    required this.approach,
    Iterable<MallCapture> intermediate = const [],
  }) : intermediate = List.unmodifiable(intermediate) {
    if (this.intermediate.length > 2) {
      throw ArgumentError('At most two earlier frames');
    }
  }
  final MallCapture approach;
  final List<MallCapture> intermediate;
}

/// Suggest only within the already validated, ordered candidate buffer. No
/// position/arrival inference. Reserve mandatory approach and endpoint slots
/// at the call site; the companion may still change the selection.
({int approach, List<int> earlier})? recommendedMallCandidateIndices(
  int frameCount,
  int remainingExtraSlots,
) {
  if (frameCount <= 0) return null;
  final last = frameCount - 1;
  final earlier = <int>[
    if (last > 0 && remainingExtraSlots > 0) 0,
    if (last > 1 && remainingExtraSlots > 1) last ~/ 2,
  ];
  return (approach: last, earlier: List.unmodifiable(earlier));
}
