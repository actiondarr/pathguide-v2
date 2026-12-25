import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:pathguide/vision/coco_policy.dart';
import 'package:pathguide/vision/detection.dart';
import 'package:pathguide/vision/labels.dart';
import 'package:pathguide/vision/pilot_model_contract.dart';
import 'package:pathguide/vision/recognition_question.dart';
import 'package:pathguide/vision/result_summary.dart';
import 'package:pathguide/vision/vision_source.dart';

class _Speaker extends NullSpeaker {
  final spoken = <String>[];
  @override
  Future<void> speak(String text) async => spoken.add(text);
}

Detection box(int id, {double x = .5, bool confirmed = false}) => Detection(
  id: id,
  score: .95,
  cx: x,
  cy: .5,
  w: .1,
  h: .1,
  conditionalSpeechConfirmed: confirmed,
  conditionalSpeechScore: confirmed ? .90 : 0,
);
VisionFrame frame(List<Detection> boxes) => VisionFrame(
  detections: boxes,
  inferenceMs: 1,
  frameWidth: 640,
  frameHeight: 640,
  modelMode: 'dual_trial',
);

void main() {
  test('every COCO ID is unique, translated, classified and queryable', () {
    expect(CocoPolicy.auto.length, 6);
    expect(CocoPolicy.conditional.length, 23);
    expect(CocoPolicy.queryOnly.length, 51);
    final all = {
      ...CocoPolicy.auto,
      ...CocoPolicy.conditional,
      ...CocoPolicy.queryOnly,
    };
    expect(all.length, 80);
    expect(all, CocoPolicy.ids.toSet());
    expect(PilotModelSpec.auxiliary.classIds, CocoPolicy.ids);
    expect(PilotModelSpec.primary.classIds.toSet().intersection(all), isEmpty);
    expect(kNumClasses, 135);
    for (final id in all) {
      final l = labelOf(id)!;
      expect(RecognitionQuestion.parse(l.nameZh)?.label?.id, id);
      expect(
        RecognitionQuestion.parse(l.nameEn.replaceAll('_', ' '))?.label?.id,
        id,
      );
    }
  });
  test('A auto; B needs confirmed central evidence; C not routine ribbon or speech', () async {
    final a = box(57, x: .15);
    final b = box(111, confirmed: true);
    final unconfirmed = box(111);
    final wrongSide = box(111, x: .85, confirmed: true);
    final c = box(122);
    final custom = box(7);
    final model = frame([a, b, unconfirmed, wrongSide, c, custom]);
    expect(model.automaticDetections, [a, b, custom]);
    expect(CocoPolicy.allowsAutomatic(b, minScore: .92), isFalse);
    expect(CocoPolicy.allowsAutomatic(b, minScore: .85), isTrue);
    final routine = resultSummary(model.detections, minScore: .7);
    expect(routine, contains('椅'));
    expect(routine, isNot(contains('手機')));
    final speaker = _Speaker();
    final announcer = Announcer(speaker: speaker);
    announcer.onFrame([a, b, unconfirmed, wrongSide, c, custom]);
    await announcer.lastSpeech;
    expect(speaker.spoken.single, isNot(contains('手機')));
    expect(speaker.spoken.single, contains('汽車'));
    final english = appText(speaker.spoken.single, AppLanguage.english);
    expect(english, contains('car'));
    expect(english, contains('chair'));
    expect(announcer.onFrame([c], force: true), isNull);
  });
  test(
    'local questions find C on device, even though C is never automatic',
    () {
      final phone = box(122);
      final q = RecognitionQuestion.parse('我部電話喺邊')!;
      expect(q.label?.id, 122);
      expect(q.answer([phone], threshold: .7, english: false), contains('手機'));
      expect(
        q.answer([phone], threshold: .7, english: true),
        contains('cell phone'),
      );
      expect(RecognitionQuestion.parse('附近有冇凳')?.label?.id, 111);
      expect(
        Detection.fromMap({
          'id': 111,
          'score': .9,
          'cx': .5,
          'cy': .5,
          'w': .1,
          'h': .1,
        })!.conditionalSpeechConfirmed,
        false,
      );
    },
  );
}
