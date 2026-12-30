import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:pathguide/vision/platform_contract.dart';
import 'package:pathguide/vision/platform_vision.dart';
import 'package:pathguide/vision/vision_source.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:pathguide/vision/detection.dart';
import 'package:pathguide/vision/frame_region.dart';
import 'package:pathguide/vision/labels.dart';
import 'package:pathguide/vision/model_manifest.dart';
import 'package:pathguide/vision/pilot_model_contract.dart';
import 'package:pathguide/vision/pilot_frame_capabilities.dart';

class _Speaker extends NullSpeaker {
  final spoken = <String>[];
  @override
  Future<void> speak(String text) async => spoken.add(text);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('iOS loads verified primary ABI; auxiliary observations only through a validated pair', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final root = await Directory.systemTemp.createTemp(
      'pilot-contract-fixture-',
    );
    addTearDown(() => root.delete(recursive: true));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const methods = MethodChannel(kVisionChannel);
    const framesChannel = MethodChannel(kFrameChannel);
    Map? load;
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'startPreview':
          return {'started': true};
        case 'modelDir':
          return root.path;
        case 'loadModel':
          load = Map.from(call.arguments as Map);
          return {
            'loaded': true,
            'classes': 18,
            'inputSize': 640,
            'modelMode': dualModelTrialEnabled ? 'dual_trial' : 'primary_only',
            'supportedClassIds':
                (dualModelTrialEnabled
                        ? PilotFrameCapabilities.both
                        : PilotFrameCapabilities.primary)
                    .toList(),
            'observedClassIds': <int>[],
          };
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(framesChannel, (_) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockMethodCallHandler(framesChannel, null);
    });
    final source = PlatformVision();
    final frames = <VisionFrame>[];
    final subscription = source.frames.listen(frames.add);
    await Future<void>.delayed(Duration.zero);
    final status = await source.initialize();
    expect(status.ok, isTrue, reason: status.error);
    expect(load!['classIds'], PilotModelSpec.primary.classIds);
    expect(load!['tensorContract'], PilotModelSpec.primary.tensorContract);
    expect(
      source.classIds.toSet(),
      dualModelTrialEnabled
          ? PilotFrameCapabilities.both
          : PilotFrameCapabilities.primary,
    );
    expect(source.modelClassCount, 18);
    ServicesBinding.instance.channelBuffers.push(
      kFrameChannel,
      const StandardMethodCodec().encodeSuccessEnvelope({
        'modelMode': dualModelTrialEnabled ? 'dual_trial' : 'primary_only',
        'supportedClassIds':
            (dualModelTrialEnabled
                    ? PilotFrameCapabilities.both
                    : PilotFrameCapabilities.primary)
                .toList(),
        'observedClassIds': dualModelTrialEnabled
            ? PilotFrameCapabilities.auxiliary.toList()
            : PilotModelSpec.primary.classIds,
        'observedAtMs': DateTime.now().millisecondsSinceEpoch,
        'modelEvidenceAgeMs': 0,
        'detections': [
          for (final id in [6, 11, -1, 7, 0, 56])
            {'id': id, 'score': .9, 'cx': .5, 'cy': .5, 'w': .1, 'h': .1},
        ],
        'frameWidth': 640,
        'frameHeight': 640,
        'inferenceMs': 1,
      }),
      (_) {},
    );
    await Future<void>.delayed(Duration.zero);
    expect(
      frames.single.detections.map((d) => d.id),
      dualModelTrialEnabled ? [6, 11] : [7, 56],
    );
    await subscription.cancel();
    await source.dispose();
  });

  test('both model manifests match exact shipped byte counts, SHA and ABI; primary is the default', () async {
    for (final spec in [PilotModelSpec.primary, PilotModelSpec.auxiliary]) {
      final file = File('assets/models/${spec.file}');
      final raw = File(file.path.replaceAll('.tflite', '.json'))
          .readAsStringSync();
      final parsed = parseModelManifest(raw);
      expect(parsed.ok, isTrue, reason: parsed.error);
      expect(parsed.manifest!.format, 2);
      expect(parsed.manifest!.modelClassCount, spec.classIds.length);
      expect(parsed.manifest!.tensorContract, spec.tensorContract);
      expect(await file.length(), spec.bytes);
      expect(sha256.convert(await file.readAsBytes()).toString(), spec.sha256);
    }
    final current = parseModelManifest(
      File(defaultModelManifestKey).readAsStringSync(),
    ).manifest!;
    expect(current.format, 2);
    expect(current.modelClassIds, PilotModelSpec.primary.classIds);
    expect(current.tensorContract, PilotModelSpec.primary.tensorContract);
  });

  test('F3 source order maps all 18 primary labels, independent tactile and fixed IDs', () {
    final primary = PilotModelSpec.primary;
    final parsed = parseModelManifest(jsonEncode(primary.manifest)).manifest!;
    final mapping = parsed.toMapping();
    expect(mapping.ids, [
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
    ]);
    final labels = [
      for (var i = 0; i < 18; i++) labelOf(mapping.appIdFor(i)!)!,
    ];
    expect(labels.map((l) => l.nameEn), [
      'bin',
      'bollard',
      'traffic_cone',
      'caution_slippery',
      'stairs',
      'escalator',
      'temporary_barrier',
      'fence',
      'push_cart',
      'goods',
      'ramp',
      'tactile_directional_tiles',
      'tactile_positional_tiles',
      'tactile_warning_tiles',
      'zebra_crossing',
      'door',
      'sign_pictogram',
      'fixed_pole',
    ]);
    expect(labels.map((l) => l.nameZh), [
      '垃圾桶',
      '護柱',
      '交通錐',
      '小心地滑',
      '樓梯',
      '扶手電梯',
      '臨時路障',
      '圍欄',
      '手推車',
      '街邊貨物',
      '斜道',
      '方向性引路磚',
      '定位引路磚',
      '警示引路磚',
      '斑馬線',
      '門',
      '指示牌',
      '固定桿',
    ]);
    expect(mapping.appIdFor(18), isNull);
    expect(kNumClasses, 135);
    expect(labels.map((l) => l.id).toSet().length, 18);
  });

  test('COCO maps all 80 score channels to distinct stable app IDs', () {
    final parsed = parseModelManifest(
      jsonEncode(PilotModelSpec.auxiliary.manifest),
    ).manifest!;
    final mapping = parsed.toMapping();
    expect(parsed.modelClassCount, 80);
    expect(mapping.appIdFor(0), 6);
    expect(mapping.appIdFor(1), 11);
    for (var i = 2; i < 80; i++) {
      expect(mapping.appIdFor(i), 55 + i);
    }
    expect(mapping.appIdFor(-1), isNull);
    expect(mapping.appIdFor(80), isNull);
    expect(mapping.enabledIds, PilotModelSpec.auxiliary.classIds.toSet());
    expect(mapping.unsupportedClassCount, kNumClasses - 80);
    expect([labelOf(6)!.nameZh, labelOf(11)!.nameZh], ['行人', '單車']);
  });

  test('strict v2 rejects wrong artifact, ordering, e2e, NMS, layout, precision and incorrect class channels', () {
    final spec = PilotModelSpec.auxiliary;
    Map<String, dynamic> fresh() =>
        jsonDecode(jsonEncode(spec.manifest)) as Map<String, dynamic>;
    final mutations = <void Function(Map<String, dynamic>)>[
      (m) => m['sha256'] = '0' * 64,
      (m) => m['bytes'] = spec.bytes + 1,
      (m) => m['file'] = 'unknown.tflite',
      (m) => m['format'] = 2.0,
      (m) => m['format'] = 1,
      (m) => (m['modelClassIds'] as List)[2] = 6,
      (m) => (m['modelClassIds'] as List)[0] = 11,
      (m) => (m['modelClassNames'] as List)[1] = 'car',
      (m) => (m['modelClassIds'] as List).removeLast(),
      (m) => (m['tensorContract'] as Map)['inputShape'] = [1, 640, 640, 3],
      (m) => (m['tensorContract'] as Map)['inputType'] = 'int8',
      (m) => (m['tensorContract'] as Map)['inputNormalization'] = 'none',
      (m) => (m['tensorContract'] as Map)['letterboxFill'] = 0,
      (m) => (m['tensorContract'] as Map)['outputShape'] = [1, 300, 6],
      (m) => (m['tensorContract'] as Map)['end2end'] = true,
      (m) => (m['tensorContract'] as Map)['coordinateUnits'] = 'pixels',
      (m) => (m['tensorContract'] as Map)['nms'] = 'embedded',
      (m) => (m['tensorContract'] as Map)['objectness'] = true,
      (m) => (m['tensorContract'] as Map)['extra'] = 'unknown',
    ];
    for (final mutate in mutations) {
      final raw = fresh();
      mutate(raw);
      expect(
        parseModelManifest(jsonEncode(raw)).ok,
        isFalse,
        reason: jsonEncode(raw),
      );
    }
  });

  test('three tactile IDs retain independent labels and left/center/right but automatic speech is one category', () async {
    final tiles = [
      const Detection(id: 53, score: .99, cx: .15, cy: .5, w: .1, h: .2),
      const Detection(id: 54, score: .95, cx: .5, cy: .5, w: .1, h: .2),
      const Detection(id: 55, score: .98, cx: .85, cy: .5, w: .1, h: .2),
    ];
    expect(tiles.map(FrameRegion.of), [
      FrameRegion.left,
      FrameRegion.center,
      FrameRegion.right,
    ]);
    expect(tiles.map((d) => d.id).toSet().length, 3);
    final speaker = _Speaker();
    var now = DateTime.utc(2026);
    final announcer = Announcer(speaker: speaker, clock: () => now);
    announcer.onFrame(tiles);
    await announcer.lastSpeech;
    expect(speaker.spoken, ['畫面中央，引路磚']);
    expect(
      appText(speaker.spoken.single, AppLanguage.english),
      'Center of frame, tactile paving',
    );
    expect(announcer.onFrame([tiles.first]), isNull);
    now = now.add(const Duration(seconds: 6));
    announcer.onFrame([tiles.last]);
    await announcer.lastSpeech;
    expect(speaker.spoken.last, '畫面右邊，引路磚');
  });
}
