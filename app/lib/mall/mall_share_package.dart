import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import '../route_memory/route_landmark_client.dart';
import '../vision/mount_pose.dart';
import '../route_memory/route_localizer.dart';
import '../route_memory/route_observation_source.dart';
import '../route_memory/route_package.dart';
import 'mall_map.dart';
import 'mall_recording.dart';

/// A portable snapshot, not a live location, route instruction, or proof of its
/// publisher. No archive paths, executable formats, account data, device keys,
/// cloud links or native serialized Vision objects are transported.
class MallSharePreview {
  const MallSharePreview(
    this.name,
    this.sourceId,
    this.version,
    this.revision,
    this.floorCount,
    this.shopCount,
    this.viewCount,
    this.digest,
  );
  final String name, sourceId, digest;
  final int version, revision, floorCount, shopCount, viewCount;
}

typedef MallShareAnalyzer = Future<LandmarkAnalysis> Function(RouteKeyframe);

class MallSharePackage {
  MallSharePackage._(this.document, this.images, this.preview);
  final RouteDocument document;
  final Map<String, Uint8List> images;
  final MallSharePreview preview;

  /// Generate features using the receiver's installed Vision version. Never
  /// unarchive a sender-controlled Vision object or silently drop a bad view.
  Future<MallSavedMap> localCopy(String id, MallShareAnalyzer analyze) async {
    final refs = <CapturedRouteView>[];
    final media = <String, Uint8List>{...images};
    final analyses = <String, LandmarkAnalysis>{};
    for (final old in document.views) {
      String? feature;
      int? length;
      if (old.featureSha != null) {
        final result = analyses[old.imageSha] ??= await analyze(
          RouteKeyframe(
            images[old.imageSha]!,
            old.width,
            old.height,
            old.observation,
          ),
        );
        if (result.imageSha != old.imageSha ||
            result.feature.isEmpty ||
            result.feature.length > RouteMediaBounds.featureBytes) {
          throw const FormatException('Cannot rebuild landmark on this device');
        }
        feature = sha256.convert(result.feature).toString();
        length = result.feature.length;
        if (images.containsKey(feature)) {
          throw const FormatException('Invalid landmark media');
        }
        media[feature] = result.feature;
      }
      refs.add(
        CapturedRouteView.fromMap({
          ...old.toMap(),
          'featureSha': feature, 'featureBytes': length,
          // Remap only the package's namespace. Original session, chronology,
          // pose, owners and directed graph stay linked for safety validation.
          'observation': {...old.observation, 'routeId': id},
        }),
      );
    }
    return MallSavedMap(
      MallMap.fromMap(id, document.name, document.mall!.toMap()),
      1,
      1,
      refs,
      media,
    );
  }
}

abstract final class MallShareCodec {
  static const maxBytes = 128 * 1024 * 1024, maxManifest = 1024 * 1024;
  static const _prefix = 'PGMALL01';
  static const _header = 44;
  static const _observationKeys = {
    'session',
    'generation',
    'routeId',
    'routeVersion',
    'sequence',
    'captureClockId',
    'clockEpoch',
    'rawTimestampValue',
    'rawTimestampTimescale',
    'rawTimestampEpoch',
    'source',
    'profile',
    'rawWidth',
    'rawHeight',
    'uprightWidth',
    'uprightHeight',
    'rotationDegrees',
    'mirrored',
    'clockMapping',
    'walkingValidated',
    'viewEpoch',
    'mountPoseVerified',
    'capturedHostSeconds',
    'nativeNowHostSeconds',
    'ageMs',
    'cameraHealth',
  };
  static Never _bad() =>
      throw const FormatException('Invalid or unsupported mall package');

  static Uint8List encode(MallSavedMap active) {
    final doc = RouteDocument(
      id: active.map.id,
      name: active.map.name,
      buildingId: active.map.id,
      nodes: const [],
      edges: const [],
      source: RouteContentSource.mall,
      mall: active.map,
      featureRevision: RouteLocalizer.featureRevision,
      preprocessRevision: RouteLocalizer.preprocessRevision,
      views: [
        for (final view in active.views)
          CapturedRouteView.fromMap({
            ...view.toMap(),
            'observation': {
              for (final e in view.observation.entries)
                if (_observationKeys.contains(e.key)) e.key: e.value,
            },
          }),
      ],
    );
    final images = doc.views.map((v) => v.imageSha).toSet().toList()..sort();
    final sizes = <String, int>{
      for (final v in doc.views) v.imageSha: v.imageBytes,
    };
    final index = <Map<String, Object>>[];
    var size = 0;
    for (final key in images) {
      final image = active.media[key];
      if (image == null ||
          image.length != sizes[key] ||
          sha256.convert(image).toString() != key) {
        _bad();
      }
      index.add({'sha256': key, 'bytes': image.length});
      size += image.length;
    }
    final raw = utf8.encode(
      jsonEncode({
        'sourceVersion': active.version,
        'sourceRevision': active.revision,
        'document': doc.toMap(),
        'images': index,
      }),
    );
    if (raw.length > maxManifest || _header + raw.length + size > maxBytes) {
      _bad();
    }
    final output = Uint8List(_header + raw.length + size);
    output.setAll(0, _prefix.codeUnits);
    ByteData.sublistView(output).setUint32(8, raw.length, Endian.big);
    output.setAll(12, sha256.convert(raw).bytes);
    output.setAll(_header, raw);
    var at = _header + raw.length;
    for (final key in images) {
      final image = active.media[key]!;
      output.setAll(at, image);
      at += image.length;
    }
    return output;
  }

  // Limit parser nesting before allocating untrusted JSON containers. The
  // bounded manifest is the only JSON; opaque image bytes never go into it.
  static void _guardStructure(Uint8List data) {
    var depth = 0, tokens = 0;
    var quoted = false, escaped = false;
    for (final b in data) {
      if (quoted) {
        if (escaped) {
          escaped = false;
        } else if (b == 92) {
          escaped = true;
        } else if (b == 34) {
          quoted = false;
        }
      } else if (b == 34) {
        quoted = true;
      } else if (b == 123 || b == 91) {
        if (++depth > 18 || ++tokens > 18000) _bad();
      } else if (b == 125 || b == 93) {
        if (--depth < 0) _bad();
      }
    }
    if (quoted || depth != 0) _bad();
  }

  static MallSharePackage decode(Uint8List bytes) {
    try {
      if (bytes.length < _header ||
          bytes.length > maxBytes ||
          String.fromCharCodes(bytes.sublist(0, 8)) != _prefix) {
        _bad();
      }
      final n = ByteData.sublistView(bytes).getUint32(8, Endian.big);
      if (n < 2 || n > maxManifest || _header + n > bytes.length) _bad();
      final manifest = Uint8List.sublistView(bytes, _header, _header + n);
      final d = sha256.convert(manifest).bytes;
      for (var i = 0; i < 32; i++) {
        if (d[i] != bytes[12 + i]) _bad();
      }
      _guardStructure(manifest);
      final json = utf8.decode(manifest);
      final raw = jsonDecode(json);
      if (raw is! Map<String, dynamic> ||
          raw.length != 4 ||
          !raw.keys.toSet().containsAll({
            'sourceVersion',
            'sourceRevision',
            'document',
            'images',
          }) ||
          jsonEncode(raw) != json) {
        _bad(); // includes duplicate members
      }
      final v = raw['sourceVersion'], revision = raw['sourceRevision'];
      if (v is! int ||
          revision is! int ||
          v < 1 ||
          revision < 1 ||
          v > 0x7fffffff ||
          revision > 0x7fffffff) {
        _bad();
      }
      final m = raw['document'];
      if (m is! Map<String, dynamic> ||
          m['schemaVersion'] != 10 ||
          m['source'] != 'mall' ||
          m['views'] is! List ||
          (m['views'] as List).length > MallMap.maxReferences) {
        _bad();
      }
      final doc = RouteDocument.fromMap(m);
      if (!doc.compatible ||
          !doc.complete ||
          doc.mall == null ||
          jsonEncode(doc.toMap()) != jsonEncode(m)) {
        _bad();
      }
      final expected = <String, int>{};
      for (final view in doc.views) {
        if (!acceptsMountPose(view.observation) ||
            view.observation.keys.any((k) => !_observationKeys.contains(k)) ||
            (expected[view.imageSha] != null &&
                expected[view.imageSha] != view.imageBytes)) {
          _bad();
        }
        expected[view.imageSha] = view.imageBytes;
      }
      final items = raw['images'];
      if (items is! List || items.length != expected.length) _bad();
      var at = _header + n;
      final media = <String, Uint8List>{};
      String previous = '';
      for (final item in items) {
        if (item is! Map || item.length != 2) _bad();
        final key = item['sha256'], len = item['bytes'];
        if (key is! String ||
            !CapturedRouteView.validSha(key) ||
            key.compareTo(previous) <= 0 ||
            len is! int ||
            len <= 0 ||
            expected[key] != len ||
            len > RouteMediaBounds.imageBytes ||
            at + len > bytes.length) {
          _bad();
        }
        final part = Uint8List.sublistView(bytes, at, at + len);
        if (sha256.convert(part).toString() != key ||
            len < 4 ||
            part[0] != 0xff ||
            part[1] != 0xd8 ||
            part[len - 2] != 0xff ||
            part[len - 1] != 0xd9) {
          _bad();
        }
        media[key] = part.asUnmodifiableView();
        previous = key;
        at += len;
      }
      if (at != bytes.length) _bad();
      return MallSharePackage._(
        doc,
        Map.unmodifiable(media),
        MallSharePreview(
          doc.name,
          doc.id,
          v,
          revision,
          doc.mall!.floors.length,
          doc.mall!.shops.length,
          doc.views.length,
          sha256.convert(bytes).toString(),
        ),
      );
    } on FormatException {
      rethrow;
    } on TypeError {
      _bad();
    } on ArgumentError {
      _bad();
    } on StateError {
      _bad();
    } on RouteStoreFailure {
      _bad();
    }
  }
}
