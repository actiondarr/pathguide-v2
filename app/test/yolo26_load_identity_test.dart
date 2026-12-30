import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/vision/pilot_model_contract.dart';
import 'package:pathguide/vision/platform_vision.dart';
import 'package:pathguide/vision/platform_contract.dart';

class _Bundle extends CachingAssetBundle {
  _Bundle(this.missing);
  final String missing;
  final keys = <String>[];
  @override
  Future<ByteData> load(String key) async {
    keys.add(key);
    if (key == missing) throw StateError('unavailable');
    return ByteData.sublistView(await File(key).readAsBytes());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final missing in [
    'yolo26s-pathguide.json',
    'yolo26s-pathguide.tflite',
    'yolo26n-coco.tflite',
  ]) {
    test(
      'exact model load: $missing rejected; never consult retired cache or aux-only',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final dir = await Directory.systemTemp.createTemp('yolo-load-');
        addTearDown(() => dir.delete(recursive: true));
        // Deliberately bad bytes at the historic cache locations must never be read.
        for (final n in ['detector.tflite', 'detector-hk9.tflite']) {
          await File('${dir.path}/$n').writeAsBytes([0, 0, 0]);
        }
        final bundle = _Bundle('assets/models/$missing');
        final requests = <Map>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const native = MethodChannel(kVisionChannel);
        messenger.setMockMethodCallHandler(native, (c) async {
          if (c.method == 'startPreview') return {'started': true};
          if (c.method == 'modelDir') return dir.path;
          if (c.method == 'loadModel') {
            requests.add(Map.from(c.arguments as Map));
            return {
              'loaded': true,
              'classes': 18,
              'inputSize': 640,
              'modelMode': 'primary_only',
              'supportedClassIds': PilotModelSpec.primary.classIds,
              'observedClassIds': <int>[],
            };
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(native, null));
        final source = PlatformVision(bundle: bundle);
        addTearDown(source.dispose);
        final status = await source.initialize();
        final mainMissing = missing.startsWith('yolo26s');
        expect(status.ok, !mainMissing);
        expect(source.isReady, !mainMissing);
        expect(bundle.keys.where((k) => k.contains('detector')), isEmpty);
        if (mainMissing) {
          expect(requests, isEmpty);
          expect(source.classIds, isEmpty);
          expect(status.message, contains('暫停'));
        } else {
          final sent = requests.single;
          expect(sent['model'], endsWith(PilotModelSpec.primaryFile));
          expect(sent['tensorContract'], PilotModelSpec.primary.tensorContract);
          if (dualModelTrialEnabled) {
            expect((sent['dualTrialPaths'] as Map).keys, [
              PilotModelSpec.primaryFile,
            ]);
          } else {
            expect(sent['dualTrialPaths'], isNull);
          }
          expect(source.classIds, PilotModelSpec.primary.classIds);
        }
      },
    );
  }
}
