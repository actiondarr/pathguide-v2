import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/vision/platform_vision.dart';
import 'package:pathguide/vision/vision_source.dart';

void main() {
  VisionFrame frame(double offset) => VisionFrame(
    detections: const [],
    inferenceMs: 300,
    frameWidth: 1,
    frameHeight: 1,
    observedAtMs: 1000,
    modelMode: 'dual_trial',
    modelEvidenceAgeMs: offset,
  );
  test(
    'pilot result missing capture timestamp cannot take legacy fallback',
    () {
      const value = VisionFrame(
        detections: [],
        inferenceMs: 0,
        frameWidth: 1,
        frameHeight: 1,
        modelMode: 'dual_trial',
      );
      expect(FrameFreshness().accept(value, DateTime.now()), isNull);
    },
  );
  test('count elapsed time once from oldest capture', () {
    final value = frame(
      300,
    ); // oldest 700, newest 1000; completion/delivery 1300.
    expect(value.oldestEvidenceAtMs, 700);
    expect(
      FrameFreshness().accept(value, DateTime.fromMillisecondsSinceEpoch(1300)),
      const Duration(milliseconds: 2400),
    );
  });
  test(
    'missing/invalid pilot offset must not become zero or poison watermark',
    () {
      final freshness = FrameFreshness();
      for (final raw in [
        {},
        {'modelEvidenceAgeMs': '0'},
        {'modelEvidenceAgeMs': -1},
        {'modelEvidenceAgeMs': 851},
        {'modelEvidenceAgeMs': double.nan},
      ]) {
        final offset = modelEvidenceOffset(raw, pilot: true);
        expect(offset.isNaN, isTrue);
        expect(frame(offset).oldestEvidenceAtMs, isNull);
        expect(
          freshness.accept(
            frame(offset),
            DateTime.fromMillisecondsSinceEpoch(1300),
          ),
          isNull,
        );
      }
      expect(
        freshness.accept(frame(300), DateTime.fromMillisecondsSinceEpoch(1300)),
        const Duration(milliseconds: 2400),
      );
      expect(
        modelEvidenceOffset({'cameraHealth': 'viewChanged'}, pilot: true),
        0,
      );
      expect(modelEvidenceOffset({}, pilot: false), 0);
    },
  );
}
