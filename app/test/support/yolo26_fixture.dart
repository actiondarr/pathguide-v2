// Method-channel replies at the same boundary as the iOS detector.
// IDs are frozen from the two accepted model manifests, not copied from
// the runtime parser under test. Loading has no observed group.
import 'dart:io';
import 'dart:typed_data';

const y26PrimaryIds = [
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
];
// Full auxiliary output is available normally. Under sustained load only these
// two auxiliary classes remain enabled alongside all 18 primary classes.
const y26RestrictedAuxiliaryIds = [6, 11];
final y26AuxiliaryIds = [6, 11, for (int i = 57; i <= 134; i++) i];
final y26RestrictedIds = [...y26PrimaryIds, ...y26RestrictedAuxiliaryIds];
final y26DualIds = [...y26PrimaryIds, ...y26AuxiliaryIds];

const y26RestrictedNotice = '主模型辨識18類。輔助模型減慢，只辨識行人同單車。';
const y26DualNotice = '主模型同輔助模型辨識中。';
const y26PrimaryNotice = '只用主模型辨識18類。行人、單車等輔助類別暫停。';
const y26PausedNotice = '物件辨識已暫停，暫時冇可靠結果。';

Map<String, ByteData> y26FixtureAssets({required bool dual}) => {
  for (final model in ['yolo26s-pathguide', if (dual) 'yolo26n-coco'])
    for (final ext in ['json', 'tflite'])
      'assets/models/$model.$ext': ByteData.sublistView(
        File('assets/models/$model.$ext').readAsBytesSync(),
      ),
};

bool y26HasAux(Map<Object?, Object?>? request) {
  final paths = request?['dualTrialPaths'];
  return paths is Map && paths.containsKey('yolo26n-coco.tflite');
}

Map<String, Object> y26Metadata({
  required bool dual,
  bool loaded = false,
  List<int>? observed,
  bool paused = false,
  bool restricted = false,
  int? evidenceAgeMs = 0,
}) {
  final support = paused
      ? const <int>[]
      : restricted
      ? y26RestrictedIds
      : dual
      ? y26DualIds
      : y26PrimaryIds;
  final seen = paused || loaded ? const <int>[] : observed ?? y26PrimaryIds;
  if ((!dual && restricted) || !seen.every(support.contains)) {
    throw StateError('Fixture cannot observe an unavailable group');
  }
  return {
    'modelMode': paused
        ? 'recognition_paused'
        : restricted
        ? 'dual_restricted'
        : dual
        ? 'dual_trial'
        : 'primary_only',
    'supportedClassIds': support,
    'observedClassIds': seen,
    if (paused) 'modelStatusOnly': true,
    if (!loaded && !paused) 'modelEvidenceAgeMs': ?evidenceAgeMs,
  };
}
