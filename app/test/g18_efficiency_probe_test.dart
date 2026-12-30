// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/vision/model_cache.dart';
import 'package:pathguide/vision/model_manifest.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/l10n/navigation_text.dart';
import 'package:pathguide/settings/app_settings.dart';

class _FileBundle extends CachingAssetBundle {
  int reads = 0;
  @override
  Future<ByteData> load(String key) async {
    reads++;
    return ByteData.sublistView(await File(key).readAsBytes());
  }
}

void main() {
  test('O1 exact existing YOLO26s and YOLO26n cache preparation cost', () async {
    final directory = await Directory.systemTemp.createTemp('g18-cache-probe-');
    addTearDown(() => directory.delete(recursive: true));
    final bundle = _FileBundle();
    final names = ['yolo26s-pathguide.tflite', 'yolo26n-coco.tflite'];
    final manifests = <ModelManifest>[];
    for (final name in names) {
      final bytes = await File('assets/models/$name').readAsBytes();
      manifests.add(
        ModelManifest(
          format: 1,
          file: name,
          inputSize: 640,
          version: 'probe',
          bytes: bytes.length,
          sha256: sha256.convert(bytes).toString(),
          modelClassCount: 1,
          modelClassIds: const [7],
        ),
      );
      await File('${directory.path}/$name').writeAsBytes(bytes);
    }
    Future<void> old() async {
      for (var i = 0; i < names.length; i++) {
        final name = names[i],
            digest = manifests[i].sha256!,
            target = '${directory.path}/${names[i]}';
        final data = await bundle.load('assets/models/$name');
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        await Isolate.run(() {
          if (sha256.convert(bytes).toString() != digest ||
              sha256.convert(File(target).readAsBytesSync()).toString() !=
                  digest) {
            throw StateError('bad cache');
          }
        });
      }
    }

    Future<void> current() async {
      for (var i = 0; i < names.length; i++) {
        final result = await prepareVisionModel(
          directory: directory.path,
          assetKey: 'assets/models/${names[i]}',
          manifest: manifests[i],
          bundle: bundle,
        );
        expect(result, '${directory.path}/${names[i]}');
      }
    }

    final previous = <int>[], optimized = <int>[];
    await old();
    await current();
    for (var i = 0; i < 5; i++) {
      final a = Stopwatch()..start();
      await old();
      previous.add(a.elapsedMicroseconds);
      final before = bundle.reads;
      final b = Stopwatch()..start();
      await current();
      optimized.add(b.elapsedMicroseconds);
      expect(bundle.reads, before);
    }
    previous.sort();
    optimized.sort();
    print(
      'O1 exact YOLO26s+YOLO26n warm cache desktop microseconds baseline=$previous optimized=$optimized medians=${previous[2]},${optimized[2]}',
    );
  });

  test('O3 direct structured navigation text versus template loop', () {
    final baseline = <int>[], direct = <int>[];
    var count = 0;
    for (var round = 0; round < 20; round++) {
      final a = Stopwatch()..start();
      for (var i = 0; i < 1000; i++) {
        count += appText(
          'Walk north 距離下一步約 $i 米，路線剩餘約 ${i * 2} 米。',
          AppLanguage.english,
        ).length;
      }
      baseline.add(a.elapsedMicroseconds);
      final b = Stopwatch()..start();
      for (var i = 0; i < 1000; i++) {
        count += navigationNextText(
          'Walk north',
          i,
          i * 2,
          detailed: true,
          language: AppLanguage.english,
        ).length;
      }
      direct.add(b.elapsedMicroseconds);
    }
    baseline.sort();
    direct.sort();
    expect(count, greaterThan(0));
    print(
      'O3 desktop 1000 detailed messages x20 median microseconds baseline=${baseline[10]} direct=${direct[10]}',
    );
  });
}
