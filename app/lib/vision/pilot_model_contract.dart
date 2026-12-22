/// The two *specific* F2 artifacts accepted by the experimental F3 loader.
/// A new export, class order or tensor ABI needs a newly verified manifest;
/// do not silently infer layouts, score encoding or NMS from dimensions.
class PilotModelSpec {
  const PilotModelSpec({
    required this.file,
    required this.version,
    required this.bytes,
    required this.sha256,
    required this.sourceWeightSha256,
    required this.localNames,
    required this.classIds,
  });

  final String file, version, sha256, sourceWeightSha256;
  final int bytes;
  final List<String?> localNames;
  final List<int> classIds;
  static const disabled = -1;

  static const primaryFile = 'yolo26s-pathguide.tflite';
  static const auxiliaryFile = 'yolo26n-coco.tflite';

  static const primary = PilotModelSpec(
    file: primaryFile,
    version: '2026-12-22.g17-f3.primary-fp32.1',
    bytes: 38210415,
    sha256: '54b0d0e2bcf2acff2bff1909ff47f3abd88042cfe796f677d87a7ee790fece04',
    sourceWeightSha256:
        'af2156c6668d0550552b0bfc0fe3bba4681aac431e801877ed65e77c68d7111a',
    localNames: [
      'bin',
      'bollard',
      'traffic_cone',
      'caution_slippery',
      'stairs',
      'escalator',
      'temporary_barrier',
      'fence',
      'push_cart',
      'cargo',
      'ramp',
      'tactile_directional_tiles',
      'tactile_positional_tiles',
      'tactile_warning_tiles',
      'zebra_crossing',
      'door',
      'sign_pictogram',
      'fixed_pole',
    ],
    classIds: [
      7,
      8,
      9,
      24,
      1,
      49,
      52,
      26,
      13,
      31,
      4,
      53,
      54,
      55,
      16,
      18,
      20,
      56,
    ],
  );

  // COCO's entire 80-channel argmax is required. The 78 other names are
  // deliberately not offered as app categories (explicit null and -1).
  static final auxiliary = PilotModelSpec(
    file: auxiliaryFile,
    version: '2026-12-22.g17-f3.auxiliary-fp32.1',
    bytes: 9957943,
    sha256: 'de28c62bcf07c70553e4252f236343d83ed8298bb63d5289e428247a6b74e7d1',
    sourceWeightSha256:
        '9b09cc8bf347f0fc8a5f7657480587f25db09b34bf33b0652110fb03a8ad4fef',
    localNames: List.unmodifiable([
      'person',
      'bicycle',
      ...List<String?>.filled(78, null),
    ]),
    classIds: List.unmodifiable([6, 11, ...List<int>.filled(78, disabled)]),
  );

  static PilotModelSpec? forFile(Object? name) => switch (name) {
    primaryFile => primary,
    auxiliaryFile => auxiliary,
    _ => null,
  };

  Map<String, Object> get tensorContract => {
    'inputShape': const [1, 3, 640, 640],
    'inputLayout': 'NCHW',
    'inputColor': 'RGB',
    'inputType': 'float32',
    'inputNormalization': 'divide_255',
    'letterboxFill': 114,
    'outputShape': [1, classIds.length + 4, 8400],
    'outputLayout': 'NCA',
    'outputType': 'float32',
    'outputEncoding': 'raw_xywh_class_scores',
    'coordinateUnits': 'normalized',
    'objectness': false,
    'end2end': false,
    'nms': 'external_class_aware',
    'nmsIou': 0.45,
    'nmsMaximum': 100,
    'disabledClassId': disabled,
  };

  Map<String, Object> get manifest => {
    'format': 2,
    'version': version,
    'file': file,
    'bytes': bytes,
    'sha256': sha256,
    'sourceWeightSha256': sourceWeightSha256,
    'inputSize': 640,
    'modelClassCount': classIds.length,
    'modelClassIds': classIds,
    'modelClassNames': localNames,
    'experimental': true,
    'tensorContract': tensorContract,
  };

  /// Deliberately reject any extra/missing key or changed type/value.
  bool matchesManifest(Map raw) => _strictEqual(raw, manifest);

  static bool _strictEqual(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length &&
          b.keys.every((k) => a.containsKey(k) && _strictEqual(a[k], b[k]));
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_strictEqual(a[i], b[i])) return false;
      }
      return true;
    }
    return a.runtimeType == b.runtimeType && a == b;
  }
}
