// ignore_for_file: avoid_print
// Authentic offline replay evidence is written to the test log.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:pathguide/vision/detection.dart';
import 'package:pathguide/vision/frame_region.dart';
import 'package:pathguide/vision/result_summary.dart';
import 'package:pathguide/vision/vision_source.dart';

void main() {
  test('G1.7 F8 boxes replay through real region, summary and announcer', () async {
    final archive = jsonDecode(
      File('test/fixtures/g18/f8_boxes.json').readAsStringSync(),
    ) as Map;
    for (final model in (archive['samples'] as Map).entries) {
      var count = 0, mismatch = 0, spokenMismatch = 0;
      for (final sample in (model.value as Map).entries) {
        final boxes = <Detection>[];
        for (final raw in sample.value as List) {
          final b = (raw['box_xyxy'] as List)
              .cast<num>()
              .map((n) => n.toDouble())
              .toList();
          final detection = Detection(
            id: raw['app_id'] as int,
            score: (raw['score'] as num).toDouble(),
            cx: (b[0] + b[2]) / 2,
            cy: (b[1] + b[3]) / 2,
            w: b[2] - b[0],
            h: b[3] - b[1],
          );
          boxes.add(detection);
          count++;
          if (FrameRegion.of(detection).name != raw['center_third']) {
            mismatch++;
            if (detection.score >= kMinSpeakScore) spokenMismatch++;
          }
        }
        final frame = VisionFrame(
          detections: boxes,
          inferenceMs: 0,
          frameWidth: 1,
          frameHeight: 1,
          modelMode: model.key == 'mixed10' ? 'mixed10_fallback' : 'dual_trial',
        );
        final objects = frameObjects(boxes, minScore: kMinSpeakScore);
        final announcer = Announcer(speaker: NullSpeaker());
        final utterance = announcer.onFrame(frame.automaticDetections);
        await announcer.lastSpeech;
        print(
          'R8 ${model.key}/${sample.key}: boxes=${boxes.length} shown=${objects.length} summary=${resultSummary(boxes, minScore: kMinSpeakScore)}; speech=${utterance?.text ?? "none"}',
        );
      }
      print(
        'R8 ${model.key} total=$count divergent=$mismatch aboveDefault=$spokenMismatch',
      );
      final expected = switch (model.key) {
        'official_n' => (17, 4, 4),
        'mixed10' => (13, 5, 4),
        _ => (0, 0, 0),
      };
      expect((count, mismatch, spokenMismatch), expected);
    }
  });
}
