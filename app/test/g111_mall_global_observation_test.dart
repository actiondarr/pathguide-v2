import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_camera.dart';
import 'package:pathguide/mall/mall_navigation.dart';

import 'mall_page_test.dart' show analyzeReply, photoReply;
import 'route_camera_fixture.dart';

void main() {
  for (final failure in [
    'none',
    'viewChanged',
    'healthChanged',
    'batchError',
    'signedBatchError',
    'signedCompareException',
    'signedChangedScope',
    'signedChangedView',
    'signedChangedHealth',
    'signedExpired',
    'badOcrReceipt',
    'badOcrPhoto',
    'badOcrRevision',
  ]) {
    testWidgets('M2 MallCamera global 128 actual observation: $failure', (
      t,
    ) async {
      final image = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
          .readAsBytesSync();
      final native = RouteNativeFixture()
        ..changeCapture = (response) =>
            photoReply(response, image, 1, steps: 12);
      native.attach();
      addTearDown(native.detach);
      final camera = MallCamera();
      const channel = MethodChannel('hk.pathguide/route_landmark');
      addTearDown(
        () => native.messenger.setMockMethodCallHandler(channel, null),
      );
      final counts = <int>[], hashes = <String>[];
      var analyses = 0;
      native.messenger.setMockMethodCallHandler(channel, (call) async {
        final args = Map<String, Object?>.from(call.arguments as Map);
        if (call.method == 'cancel') return null;
        if (call.method == 'analyze') {
          analyses++;
          final result = analyzeReply(
            args,
            Uint8List.fromList([1, 2, 3]),
            text: failure.startsWith('signed') || failure.startsWith('badOcr')
                ? ['L9']
                : ['書局 OCR'],
          );
          return switch (failure) {
            'badOcrReceipt' => {...result, 'requestId': 'unrelated'},
            'badOcrPhoto' => {...result, 'inputSha': 'not-this-photo'},
            'badOcrRevision' => {
              ...result,
              'featureRevision': 'stale-revision',
            },
            _ => result,
          };
        }
        final refs = (args['references'] as List).cast<Uint8List>();
        counts.add(refs.length);
        hashes.add(args['inputSha'] as String);
        if (counts.length == 2) {
          if (failure == 'viewChanged') native.latestViewEpoch = 2;
          if (failure == 'healthChanged') native.latestViewHealth = 'shake';
          if (failure == 'signedCompareException') {
            throw PlatformException(code: 'compare-failed');
          }
          if (failure == 'signedChangedView') native.latestViewEpoch = 2;
          if (failure == 'signedChangedHealth') {
            native.latestViewHealth = 'shake';
          }
          if (failure == 'signedExpired') {
            await Future<void>.delayed(const Duration(milliseconds: 2100));
          }
          if (failure == 'batchError' || failure.startsWith('signed')) {
            return {...args, 'status': 'invalid'};
          }
        }
        return {
          ...args,
          'status': 'ok',
          'distances': [
            for (final ref in refs)
              ref.first == 0
                  ? 2.0
                  : ref.first == 127
                  ? 2.5
                  : 20.0,
          ],
        };
      });
      await t.runAsync(() async {
        await camera.start('mall-global', 1, walking: true);
        final references = {
          for (var i = 0; i < 128; i++)
            'floor-${i ~/ 64}-view-$i': Uint8List.fromList([i]),
        };
        final value = await camera.observe(
          references,
          // If local-only alignment is attempted on floor 0 despite its
          // other-floor rival, decoding this deliberately invalid image
          // would fail, rather than returning the complete ambiguous result.
          entranceImages: {
            'floor-0-view-0': Uint8List.fromList([1]),
          },
          hasSigns: true,
          verifyingFloor: true,
          rejectFloorEvidence: (lines) =>
              failure != 'signedChangedScope' && lines.contains('L9'),
        );
        expect(analyses, 1);
        expect(counts, failure.startsWith('badOcr') ? isEmpty : [64, 64]);
        expect(hashes.toSet().length, failure.startsWith('badOcr') ? 0 : 1);
        if (failure == 'none') {
          expect(value, isNotNull);
          expect(value!.observation.distances.length, 128);
          expect(
            MallNavigation.matchViews(
              value.observation.distances,
              references.keys,
            ),
            (null, true),
          );
          expect(value.observation.alignedEntranceView, isNull);
          expect(value.observation.text, ['書局 OCR']);
          expect(
            native.calls.where((c) => c == 'latestObservation').length,
            greaterThanOrEqualTo(4),
          );
        } else if (failure == 'signedBatchError' ||
            failure == 'signedCompareException') {
          expect(value, isNotNull);
          expect(value!.observation.negativeFloorOnly, isTrue);
          expect(value.observation.distances, isEmpty);
          expect(value.observation.alignedEntranceView, isNull);
          expect(value.observation.text, ['L9']);
        } else {
          expect(value, isNull);
        }
        expect(native.calls.where((c) => c == 'start'), hasLength(1));
        expect(native.calls.where((c) => c == 'captureKeyframe'), hasLength(1));
        await camera.stop();
      });
      camera.dispose();
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  }
}
