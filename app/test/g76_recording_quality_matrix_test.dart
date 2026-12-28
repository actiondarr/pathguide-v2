import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_candidate_recording.dart';
import 'package:pathguide/route_memory/route_frame_quality.dart';
import 'package:pathguide/route_memory/route_observation_source.dart';

// Deterministic, entirely synthetic flat landmark scene. The perspective warp
// tests image variation, not an actual phone angle or real Vision matching.
const _w = 320, _h = 240;
const _focal = 360.0;

Future<ui.Image> _landmark(int floor) async {
  final recorder = ui.PictureRecorder();
  final c = ui.Canvas(recorder);
  void rect(double x, double y, double w, double h, int color) => c.drawRect(
    ui.Rect.fromLTWH(x, y, w, h),
    ui.Paint()..color = ui.Color(color),
  );
  rect(0, 0, 320, 240, 0xffe0e3df);
  rect(0, 150, 320, 90, 0xff7d858a);
  rect(12, 28, 38, 145, 0xff345775);
  rect(
    58,
    42,
    185,
    105,
    0xffe4af45,
  ); // same synthetic brand facade on all floors
  rect(65, 55, 171, 27, 0xff612f35);
  for (var n = 0; n < 5; n++) {
    rect(79 + n * 28, 61, 19, 15, 0xffede4ce);
  }
  for (var n = 0; n < 4; n++) {
    rect(67 + n * 42, 92, 28, 55, 0xff254b57);
  }
  rect(250, 22, 51, 140, 0xff444e55);
  rect(259, 33, 33, 27, 0xfff5f1b9);
  // Different actual floor-sign pattern, same storefront and similar pillar.
  for (var n = 0; n < floor; n++) {
    rect(263 + n * 9, 38, 5, 16, 0xff173744);
  }
  for (var n = 0; n < 6; n++) {
    rect(18 + n * 53, 177 + (n % 2) * 22, 35, 7, 0xffdce4e0);
  }
  rect(22, 210, 268, 5, 0xff292d32);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(_w, _h);
  } finally {
    picture.dispose();
  }
}

Future<RouteKeyframe> _sample(
  ui.Image source, {
  double yaw = 0,
  double pitch = 0,
  double blocker = 0,
  double light = 1,
  double offset = 0,
  String composition = 'center',
}) async {
  final recorder = ui.PictureRecorder();
  final c = ui.Canvas(recorder);
  c.drawColor(const ui.Color(0xff20242a), ui.BlendMode.src);
  final x = yaw * math.pi / 180, y = pitch * math.pi / 180;
  // Perspective-projected rotation about the synthetic plane's centre and a
  // fixed virtual focal length. This is not measured camera/world geometry.
  c.save();
  c.translate(_w / 2, _h / 2);
  c.transform(
    Float64List.fromList([
      math.cos(x),
      0,
      0,
      -math.sin(x) / _focal,
      0,
      math.cos(y),
      0,
      math.sin(y) / _focal,
      0,
      0,
      1,
      0,
      0,
      0,
      0,
      1,
    ]),
  );
  final src = switch (composition) {
    'left' => const ui.Rect.fromLTWH(0, 0, 260, 240),
    'right' => const ui.Rect.fromLTWH(60, 0, 260, 240),
    'closer' => const ui.Rect.fromLTWH(40, 30, 240, 180),
    _ => const ui.Rect.fromLTWH(0, 0, 320, 240),
  };
  final paint = ui.Paint()
    ..filterQuality = ui.FilterQuality.medium
    ..colorFilter = ui.ColorFilter.matrix([
      light,
      0,
      0,
      0,
      offset,
      0,
      light,
      0,
      0,
      offset,
      0,
      0,
      light,
      0,
      offset,
      0,
      0,
      0,
      1,
      0,
    ]);
  c.drawImageRect(
    source,
    src,
    const ui.Rect.fromLTWH(-160, -120, 320, 240),
    paint,
  );
  c.restore();
  if (blocker > 0) {
    // Exact requested area fraction, not a claimed person/occlusion detector.
    final width = _w * blocker;
    c.drawRect(
      ui.Rect.fromLTWH((_w - width) / 2, 0, width, _h.toDouble()),
      ui.Paint()..color = const ui.Color(0xff68686e),
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(_w, _h);
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return RouteKeyframe(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      _w,
      _h,
      {},
    );
  } finally {
    image.dispose();
    picture.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('G76 deterministic image matrix: real decode and existing quality only, not angular accuracy', () async {
    final base = await _landmark(1),
        similar = await _landmark(2),
        similar3 = await _landmark(3);
    final seen = <String>{};
    const folder = String.fromEnvironment('G76_SYNTHETIC_CAPTURE');
    Future<RouteFrameQualityResult> inspect(
      String name,
      RouteKeyframe frame,
    ) async {
      final sha = sha256.convert(frame.bytes).toString();
      expect(
        seen.add(sha),
        isTrue,
        reason: 'each synthetic variant has distinct bytes: $name',
      );
      final result = await RouteFrameQuality.evaluate(frame);
      expect(result, isNot(RouteFrameQualityResult.unavailable));
      expect(
        await RouteFrameQuality.usable(frame),
        result == RouteFrameQualityResult.usable,
      );
      final thumb = await MallCandidateFrame.smallLuma(frame.bytes);
      expect(thumb.length, 256);
      if (folder.isNotEmpty) {
        await Directory(folder).create(recursive: true);
        await File('$folder/$name.png').writeAsBytes(frame.bytes, flush: true);
      }
      // The only computed signals are exposure/detail and candidate thumbnail.
      // No result here is a camera yaw, blur, obstruction, floor or location.
      // Ignore whether a transformed view happens to qualify as usable.
      // A real Vision feature comparison is a separate native experiment.
      // ignore: avoid_print
      print(
        'G76_SYNTHETIC_QUALITY $name result=${result.name} thumb=256 sha256=$sha physicalAngleVerified=false',
      );
      return result;
    }

    try {
      expect(
        await inspect('normal-floor1', await _sample(base)),
        RouteFrameQualityResult.usable,
      );
      for (final angle in [-25, -15, -10, -5, 5, 10, 15, 25]) {
        await inspect('yaw-$angle', await _sample(base, yaw: angle.toDouble()));
      }
      for (final angle in [-15, -10, -5, 5, 10, 15]) {
        await inspect(
          'pitch-$angle',
          await _sample(base, pitch: angle.toDouble()),
        );
      }
      for (final percent in [10, 25, 40]) {
        await inspect(
          'cover-$percent',
          await _sample(base, blocker: percent / 100),
        );
      }
      await inspect('moderately-dark', await _sample(base, light: .45));
      await inspect(
        'moderately-bright',
        await _sample(base, light: 1.15, offset: 10),
      );
      expect(
        await inspect('too-dark', await _sample(base, light: .03)),
        RouteFrameQualityResult.dark,
      );
      expect(
        await inspect('too-bright', await _sample(base, light: 0, offset: 252)),
        RouteFrameQualityResult.bright,
      );
      for (final composition in ['left', 'right', 'closer']) {
        await inspect(
          'composition-$composition',
          await _sample(base, composition: composition),
        );
      }
      expect(
        await inspect('same-brand-floor2', await _sample(similar)),
        RouteFrameQualityResult.usable,
      );
      expect(
        await inspect('same-brand-floor3', await _sample(similar3)),
        RouteFrameQualityResult.usable,
      );
      expect(seen.length, 27);
    } finally {
      base.dispose();
      similar.dispose();
      similar3.dispose();
    }
  });
}
