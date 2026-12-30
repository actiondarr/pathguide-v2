import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/vision/pilot_frame_capabilities.dart';
import 'package:pathguide/vision/result_summary.dart';
import 'package:pathguide/vision/vision_source.dart';
import 'package:pathguide/vision/detection.dart';

void main() {
  Map<String, Object?> wire(
    String mode,
    Iterable<int> supported,
    Iterable<int> observed,
  ) => {
    'modelMode': mode,
    'supportedClassIds': supported.toList(),
    'observedClassIds': observed.toList(),
  };
  final primary = PilotFrameCapabilities.primary;
  final both = PilotFrameCapabilities.both;
  final aux = PilotFrameCapabilities.auxiliary;
  test('load shedding keeps all 18 custom classes; no COCO-only people or bicycles', () {
    final v = PilotFrameCapabilities.parse(
      wire('primary_only', primary, primary),
    );
    expect(v?.supported, primary);
    expect(v?.observed.length, 18);
    expect(primary, isNot(contains(6)));
    expect(primary, isNot(contains(11)));
    expect(
      PilotFrameCapabilities.parse(wire('primary_only', primary, aux)),
      isNull,
    );
    expect(
      PilotFrameCapabilities.parse(wire('primary_only', primary, {7})),
      isNull,
    );
    expect(
      PilotFrameCapabilities.parse(wire('dual_trial', both, both))
          ?.supported
          .length,
      98,
    );
  });
  test(
    'only in high load are auxiliary results restricted to person and bicycle',
    () {
      final limited = {...primary, 6, 11};
      expect(PilotFrameCapabilities.auxiliary.length, 80);
      expect(PilotFrameCapabilities.both.length, 98);
      expect(
        PilotFrameCapabilities.parse(wire('dual_trial', both, aux))?.observed,
        aux,
      );
      expect(
        PilotFrameCapabilities.parse(wire('dual_restricted', limited, {6, 11}))
            ?.supported
            .length,
        20,
      );
      for (final seen in [
        <int>{},
        primary,
        {6, 11},
        limited,
      ]) {
        expect(
          PilotFrameCapabilities.parse(wire('dual_restricted', limited, seen))
              ?.observed,
          seen,
        );
      }
      expect(
        PilotFrameCapabilities.parse(wire('dual_restricted', both, aux)),
        isNull,
      );
      expect(
        PilotFrameCapabilities.parse(
          wire('dual_restricted', limited, {6, 11, 57}),
        ),
        isNull,
      );
      expect(
        PilotFrameCapabilities.parse(wire('dual_restricted', limited, {11})),
        isNull,
      );
    },
  );
  test('new-model publication budget is 850ms inclusive; UI expiry is not silently renewed', () {
    final now = DateTime.fromMillisecondsSinceEpoch(10000);
    VisionFrame sample(int capture, double offset) => VisionFrame(
      detections: const [],
      inferenceMs: 1,
      frameWidth: 640,
      frameHeight: 640,
      modelMode: 'primary_only',
      observedAtMs: capture,
      modelEvidenceAgeMs: offset,
      observedClassIds: primary,
    );
    final f = FrameFreshness();
    expect(f.accept(sample(9300, 151), now), isNull);
    expect(
      f.accept(sample(9300, 150), now),
      const Duration(milliseconds: 2150),
    );
    expect(f.accept(sample(9300, 150), now), isNull);
    f.withdraw(now);
    expect(
      f.accept(sample(10030, 45), DateTime.fromMillisecondsSinceEpoch(10031)),
      isNull,
    );
    expect(
      f.accept(sample(10030, 29), DateTime.fromMillisecondsSinceEpoch(10031)),
      isNotNull,
    );
  });
  test('no retired model or auxiliary-only mode can authorize a frame', () {
    final old = {6, 11, 7, 8, 9, 24, 1, 49, 26, 18};
    expect(
      PilotFrameCapabilities.parse(wire('mixed10_fallback', old, old)),
      isNull,
    );
    expect(
      PilotFrameCapabilities.parse(wire('auxiliary_only', aux, aux)),
      isNull,
    );
    expect(
      PilotFrameCapabilities.parse(wire('recognition_paused', {}, {}))
          ?.supported,
      isEmpty,
    );
    expect(
      PilotFrameCapabilities.parse(wire('recognition_paused', primary, {})),
      isNull,
    );
    expect(
      PilotFrameCapabilities.parse(wire('recognition_paused', {}, {7})),
      isNull,
    );
  });
  test(
    'no stale result on pause; primary-only ramp never automatically announced',
    () {
      final notice = modelModeSummary('辨識到：左邊行人', 'recognition_paused');
      expect(notice, isNot(contains('左邊行人')));
      final ramp = Detection(id: 4, score: .99, cx: .5, cy: .5, w: .2, h: .2);
      final frame = VisionFrame(
        detections: [ramp],
        inferenceMs: 10,
        frameWidth: 640,
        frameHeight: 640,
        modelMode: 'primary_only',
      );
      expect(frame.automaticDetections, isEmpty);
      expect(frame.detections, [ramp]);
    },
  );
}
