import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'route_observation_source.dart';
import 'route_localizer.dart';
import 'route_token.dart';

class LandmarkFailure implements Exception {
  const LandmarkFailure(this.code);
  final String code;
}

class LandmarkAnalysis {
  LandmarkAnalysis(this.imageSha, List<int> feature, List<String> text)
    : feature = Uint8List.fromList(feature).asUnmodifiableView(),
      text = List.unmodifiable(text);
  final String imageSha;
  final Uint8List feature;
  final List<String> text;
}

/// Exact request identities prevent cancelled/old owners accepting late Vision
/// replies. Native retains its busy latch until cancelled work has drained.
class RouteLandmarkClient {
  static const _channel = MethodChannel('hk.pathguide/route_landmark');
  final _prefix = newRouteToken();
  int _serial = 0, _epoch = 0;
  String? _pending;
  Object? _mallComparison;
  bool _disposed = false;
  static bool _validFeature(Uint8List bytes) =>
      bytes.isNotEmpty && bytes.length <= 65536;

  Future<Map<String, Object?>> _call(
    String method,
    Map<String, Object?> args, {
    Object? mallComparison,
  }) async {
    if (_disposed) throw const LandmarkFailure('cancelled');
    if (_pending != null ||
        (_mallComparison != null &&
            !identical(_mallComparison, mallComparison))) {
      throw const LandmarkFailure('busy');
    }
    final id = '$_prefix-${++_serial}', epoch = _epoch;
    _pending = id;
    final identity = {
      'requestId': id,
      'inputSha': args['inputSha'],
      'featureRevision': RouteLocalizer.featureRevision,
      'preprocessRevision': RouteLocalizer.preprocessRevision,
    };
    try {
      final value = await _channel
          .invokeMapMethod<String, Object?>(method, {...args, ...identity})
          .timeout(const Duration(seconds: 8));
      if (_disposed || epoch != _epoch) {
        throw const LandmarkFailure('cancelled');
      }
      if (value == null ||
          identity.entries.any((e) => value[e.key] != e.value)) {
        throw const LandmarkFailure('invalid');
      }
      if (value['status'] != 'ok') {
        throw LandmarkFailure(value['status'] as String? ?? 'failed');
      }
      return value;
    } on TimeoutException {
      unawaited(_cancelNative(id));
      throw const LandmarkFailure('timeout');
    } on MissingPluginException {
      throw const LandmarkFailure('unsupported');
    } finally {
      if (_pending == id) _pending = null;
    }
  }

  Future<LandmarkAnalysis> analyze(
    RouteKeyframe frame, {
    bool includeText = true,
  }) async {
    final bytes = Uint8List.fromList(frame.bytes),
        hash = sha256.convert(frame.bytes).toString();
    final v = await _call('analyze', {
      'jpeg': bytes,
      'width': frame.width,
      'height': frame.height,
      'inputSha': hash,
      if (!includeText) 'includeText': false,
    });
    final feature = v['feature'];
    final text = v['text'];
    if (feature is! Uint8List ||
        !_validFeature(feature) ||
        v['featureSha'] != sha256.convert(feature).toString() ||
        text is! List ||
        text.length > 32 ||
        text.any((t) => t is! String || t.length > 120) ||
        v['manualFloorConfirmationRequired'] != true ||
        ![2, 3].contains(v['ocrRevision'])) {
      throw const LandmarkFailure('invalid');
    }
    return LandmarkAnalysis(hash, feature, text.cast<String>());
  }

  Future<List<double>> compare(Uint8List query, List<Uint8List> references) =>
      _compareBatch(query, references);

  Future<List<double>> _compareBatch(
    Uint8List query,
    List<Uint8List> references, {
    Object? mallComparison,
  }) async {
    if (!_validFeature(query) ||
        references.isEmpty ||
        references.length > 64 ||
        !references.every(_validFeature)) {
      throw const LandmarkFailure('invalid');
    }
    final v = await _call('compare', {
      'query': Uint8List.fromList(query),
      'references': [for (final b in references) Uint8List.fromList(b)],
      'inputSha': sha256.convert(query).toString(),
    }, mallComparison: mallComparison);
    final raw = v['distances'];
    if (raw is! List ||
        raw.length != references.length ||
        raw.any((n) => n is! num || !n.isFinite || n < 0)) {
      throw const LandmarkFailure('invalid');
    }
    return raw.map((n) => (n as num).toDouble()).toList(growable: false);
  }

  /// Mall-only reference capacity expansion. One immutable live feature, one
  /// operation, at most two native batches; no partial distance map escapes.
  /// The caller must revalidate the original captured frame's current lease,
  /// monotonic age, orientation and view/health before and after every batch.
  /// The existing public compare method and native channel still cap at 64.
  Future<Map<String, double>> compareMallGlobal(
    Uint8List query,
    Map<String, Uint8List> references, {
    required Future<bool> Function() isCurrent,
  }) async {
    if (_disposed) throw const LandmarkFailure('cancelled');
    if (_pending != null || _mallComparison != null) {
      throw const LandmarkFailure('busy');
    }
    if (!_validFeature(query) ||
        references.isEmpty ||
        references.length > 128 ||
        references.entries.any(
          (e) => e.key.isEmpty || !_validFeature(e.value),
        )) {
      throw const LandmarkFailure('invalid');
    }
    final feature = Uint8List.fromList(query);
    final snapshot = [
      for (final entry in references.entries)
        MapEntry(entry.key, Uint8List.fromList(entry.value)),
    ];
    final token = Object(), epoch = _epoch;
    _mallComparison = token;
    void checkOperation() {
      if (_disposed || epoch != _epoch || !identical(_mallComparison, token)) {
        throw const LandmarkFailure('cancelled');
      }
    }

    Future<void> checkView() async {
      checkOperation();
      final current = await isCurrent();
      checkOperation();
      if (!current) throw const LandmarkFailure('stale');
    }

    try {
      final distances = <String, double>{};
      await checkView();
      for (var offset = 0; offset < snapshot.length; offset += 64) {
        final batch = snapshot.skip(offset).take(64).toList(growable: false);
        final result = await _compareBatch(feature, [
          for (final entry in batch) entry.value,
        ], mallComparison: token);
        await checkView();
        for (var i = 0; i < batch.length; i++) {
          distances[batch[i].key] = result[i];
        }
      }
      checkOperation();
      if (distances.length != snapshot.length) {
        throw const LandmarkFailure('invalid');
      }
      return Map.unmodifiable(distances);
    } finally {
      if (identical(_mallComparison, token)) _mallComparison = null;
    }
  }

  Future<void> _cancelNative(String id) async {
    try {
      await _channel
          .invokeMethod<void>('cancel', {'requestId': id})
          .timeout(const Duration(milliseconds: 500));
    } catch (_) {}
  }

  Future<void> cancel() async {
    _epoch++;
    final id = _pending;
    _pending = null;
    if (id != null) await _cancelNative(id);
  }

  void dispose() {
    _disposed = true;
    unawaited(cancel());
  }
}
