import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pathguide/vision/platform_contract.dart';
import 'package:pathguide/vision/platform_vision.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/vision/pilot_frame_capabilities.dart';
import 'package:pathguide/vision/vision_source.dart';
import 'package:pathguide/vision/recognition_question.dart';
import 'package:pathguide/vision/labels.dart';
import 'package:pathguide/vision/detection.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('actual model primary always loads; verified auxiliary is optional; paused frames withdraw capability', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final root = Directory.systemTemp.createTempSync('dual-platform-fixture-');
    addTearDown(() => root.deleteSync(recursive: true));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const methods = MethodChannel(kVisionChannel),
        events = MethodChannel(kFrameChannel);
    Map? loaded;
    messenger.setMockMethodCallHandler(methods, (call) async {
      switch (call.method) {
        case 'startPreview':
          return {'started': true};
        case 'modelDir':
          return root.path;
        case 'loadModel':
          loaded = Map.from(call.arguments as Map);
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
    messenger.setMockMethodCallHandler(events, (_) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockMethodCallHandler(events, null);
    });
    final source = PlatformVision();
    final frames = <VisionFrame>[];
    final sub = source.frames.listen(frames.add);
    addTearDown(() async {
      await sub.cancel();
      await source.dispose();
    });
    expect((await source.initialize()).ok, isTrue);
    expect(loaded!['model'], endsWith('/yolo26s-pathguide.tflite'));
    if (!dualModelTrialEnabled) {
      expect(loaded!['dualTrialPaths'], isNull);
      expect(source.classIds.toSet(), PilotFrameCapabilities.primary);
    } else {
      final paths = loaded!['dualTrialPaths'] as Map;
      expect(paths.keys.toSet(), {
        'yolo26s-pathguide.tflite',
        'yolo26n-coco.tflite',
      });
      expect(paths.values.every((v) => File(v as String).existsSync()), isTrue);
      expect(source.classIds.length, 98);
    }
    Future<void> emit(
      String mode,
      Set<int> supported,
      Set<int> observed,
    ) async {
      ServicesBinding.instance.channelBuffers.push(
        kFrameChannel,
        const StandardMethodCodec().encodeSuccessEnvelope({
          'modelMode': mode,
          'supportedClassIds': supported.toList(),
          'observedClassIds': observed.toList(),
          'detections': [
            for (final id in [6, 52])
              {'id': id, 'score': .9, 'cx': .5, 'cy': .5, 'w': .1, 'h': .1},
          ],
          'frameWidth': 640,
          'frameHeight': 640,
          'inferenceMs': 1,
        }),
        (_) {},
      );
      await Future<void>.delayed(Duration.zero);
    }

    if (dualModelTrialEnabled) {
      await emit(
        'dual_trial',
        PilotFrameCapabilities.both,
        PilotFrameCapabilities.primary,
      );
      expect(frames.last.detections.map((d) => d.id), [52]);
      expect(frames.last.observedClassIds?.length, 18);
    }
    await emit('primary_only', PilotFrameCapabilities.primary, {});
    expect(frames.last.detections, isEmpty);
    expect(source.classIds.toSet(), PilotFrameCapabilities.primary);
    await emit(
      'primary_only',
      PilotFrameCapabilities.primary,
      PilotFrameCapabilities.primary,
    );
    expect(frames.last.detections.map((d) => d.id), [52]);
    await emit('recognition_paused', {}, {});
    expect(frames.last.detections, isEmpty);
    expect(source.classIds, isEmpty);
  });

  final both = PilotFrameCapabilities.both.toList();
  final primary = PilotFrameCapabilities.primary.toList();
  Map<Object?, Object?> wire(
    String mode,
    List<int> supported,
    List<int> observed,
  ) => {
    'modelMode': mode,
    'supportedClassIds': supported,
    'observedClassIds': observed,
  };
  test('dual capabilities accept only whole fresh groups and exact 98 public classes', () {
    for (final seen in [
      <int>[],
      primary,
      PilotFrameCapabilities.auxiliary.toList(),
      both,
    ]) {
      final result = PilotFrameCapabilities.parse(
        wire('dual_trial', both, seen),
      );
      expect(result?.observed, seen.toSet());
    }
    expect(PilotFrameCapabilities.parse(wire('dual_trial', both, [6])), isNull);
    expect(
      PilotFrameCapabilities.parse(wire('dual_trial', [...both, 999], both)),
      isNull,
    );
    expect(
      PilotFrameCapabilities.parse(wire('dual_trial', [...both, 6], both)),
      isNull,
    );
  });
  test('primary-only withdraws all auxiliary classes', () {
    final ids = PilotFrameCapabilities.primary.toList();
    expect(
      PilotFrameCapabilities.parse(wire('primary_only', ids, ids))?.supported,
      ids.toSet(),
    );
    expect(
      PilotFrameCapabilities.parse(wire('primary_only', both, both)),
      isNull,
    );
    expect(
      PilotFrameCapabilities.parse(wire('primary_only', ids, [6])),
      isNull,
    );
    expect(PilotFrameCapabilities.parse(wire('unknown', ids, ids)), isNull);
  });
  test('all 98 enabled local bilingual labels are accepted without cloud', () {
    for (final id in PilotFrameCapabilities.both) {
      final label = labelOf(id)!;
      expect(RecognitionQuestion.parse(label.nameZh)?.label?.id, id);
      expect(
        RecognitionQuestion.parse(label.nameEn.replaceAll('_', ' '))?.label?.id,
        id,
      );
    }
    final ramp = Detection(id: 4, score: 0.9, cx: 0.5, cy: 0.5, w: 0.2, h: 0.2);
    final frame = VisionFrame(
      detections: [ramp],
      inferenceMs: 10,
      frameWidth: 640,
      frameHeight: 640,
      modelMode: 'dual_trial',
    );
    expect(frame.detections, [ramp]);
    expect(frame.automaticDetections, isEmpty);
  });
  test('oldest merged evidence shortens the normal expiry window', () {
    final freshness = FrameFreshness();
    final now = DateTime.fromMillisecondsSinceEpoch(10000);
    final frame = VisionFrame(
      detections: const [],
      inferenceMs: 100,
      frameWidth: 640,
      frameHeight: 640,
      observedAtMs: 9900,
      modelEvidenceAgeMs: 800,
    );
    expect(freshness.accept(frame, now), const Duration(milliseconds: 2100));
    expect(freshness.accept(frame, now), isNull);
  });
}
