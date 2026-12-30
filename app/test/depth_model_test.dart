import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/depth/depth_model.dart';
import 'package:pathguide/vision/pilot_model_contract.dart';

class ModelAssets extends CachingAssetBundle {
  ModelAssets({this.manifest, this.model});
  final Map<String, Object>? manifest;
  final Uint8List? model;
  final requests = <String>[];
  @override
  Future<ByteData> load(String key) async {
    requests.add(key);
    if (key.endsWith('.json') && manifest != null) {
      return ByteData.sublistView(
        Uint8List.fromList(utf8.encode(jsonEncode(manifest))),
      );
    }
    if (key.endsWith('.tflite') && model != null) {
      return ByteData.sublistView(model!);
    }
    return rootBundle.load(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(
    () async => folder = await Directory.systemTemp.createTemp(
      'pathguide-depth-model-',
    ),
  );
  tearDown(() async => folder.delete(recursive: true));
  const primary = PilotModelSpec.primary;
  final expected = {
    'assets/models/yolo26s-pathguide.json',
    'assets/models/${primary.file}',
  };

  test(
    'actual bundled models and manifests are exactly the approved pair',
    () async {
      final keys = (await AssetManifest.loadFromAssetBundle(rootBundle))
          .listAssets();
      expect(keys.where((k) => k.startsWith('assets/models/')).toSet(), {
        ...expected,
        'assets/models/yolo26n-coco.json',
        'assets/models/yolo26n-coco.tflite',
      });
    },
  );
  test(
    'depth loads verified 26s only; a stale legacy cache is never consulted',
    () async {
      final cache = await Directory('${folder.path}/PathGuideDepth').create();
      final stale = await File('${cache.path}/legacy.tflite')
          .writeAsString('old-cache-sentinel');
      final assets = ModelAssets();
      final result = await prepareDepthModel(
        bundle: assets,
        directory: () async => folder,
      );
      expect(assets.requests.toSet(), expected);
      expect(result['classIds'], primary.classIds);
      expect(result['version'], primary.version);
      final file = File(result['model'] as String);
      expect(file.path, '${cache.path}/${primary.sha256}.tflite');
      expect(
        (await sha256.bind(file.openRead()).first).toString(),
        primary.sha256,
      );
      expect(await stale.readAsString(), 'old-cache-sentinel');
    },
  );
  test(
    'same-size corrupt cached primary is repaired from the verified bundle',
    () async {
      final cache = await Directory('${folder.path}/PathGuideDepth').create();
      final path = '${cache.path}/${primary.sha256}.tflite';
      final bad = await File(path).open(mode: FileMode.write);
      await bad.truncate(primary.bytes);
      await bad.close();
      final result = await prepareDepthModel(directory: () async => folder);
      expect(result['model'], path);
      expect(
        (await sha256.bind(File(path).openRead()).first).toString(),
        primary.sha256,
      );
    },
  );
  test('same-size corrupted bundled bytes cannot be cached', () async {
    final assets = ModelAssets(
      manifest: primary.manifest,
      model: Uint8List(primary.bytes),
    );
    await expectLater(
      prepareDepthModel(bundle: assets, directory: () async => folder),
      throwsStateError,
    );
    expect(await folder.list().isEmpty, isTrue);
  });
  test('invalid class mapping rejected before any cache write', () async {
    final manifest = {
      ...primary.manifest,
      'modelClassIds': List<int>.from(primary.classIds)..[0] = 999,
    };
    final assets = ModelAssets(manifest: manifest);
    await expectLater(
      prepareDepthModel(bundle: assets, directory: () async => folder),
      throwsStateError,
    );
    expect(assets.requests.any((key) => key.endsWith('.tflite')), isFalse);
    expect(await folder.list().isEmpty, isTrue);
  });
  test('self-consistent legacy or auxiliary model cannot be used in the depth entry', () async {
    final old = Uint8List.fromList([1, 2, 3, 4]);
    final legacy = <String, Object>{
      'format': 1,
      'version': 'retired',
      'file': 'retired.tflite',
      'modelClassCount': 1,
      'modelClassIds': <int>[7],
      'inputSize': 640,
      'bytes': old.length,
      'sha256': sha256.convert(old).toString(),
    };
    for (final manifest in [legacy, PilotModelSpec.auxiliary.manifest]) {
      final assets = ModelAssets(manifest: manifest, model: old);
      await expectLater(
        prepareDepthModel(bundle: assets, directory: () async => folder),
        throwsStateError,
      );
      expect(assets.requests.any((key) => key.endsWith('.tflite')), isFalse);
      expect(await folder.list().isEmpty, isTrue);
    }
  });
}
