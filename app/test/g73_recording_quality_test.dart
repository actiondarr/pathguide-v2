import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/route_memory/route_frame_quality.dart';
import 'package:pathguide/route_memory/route_observation_source.dart';

Future<RouteKeyframe> sample(int color, {bool checker = false}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder),
      paint = ui.Paint()..color = ui.Color(color);
  canvas.drawRect(const ui.Rect.fromLTWH(0, 0, 32, 32), paint);
  if (checker) {
    paint.color = const ui.Color(0xffeeeeee);
    for (var y = 0; y < 32; y += 4) {
      for (var x = (y % 8 == 0 ? 0 : 4); x < 32; x += 8) {
        canvas.drawRect(
          ui.Rect.fromLTWH(x.toDouble(), y.toDouble(), 4, 4),
          paint,
        );
      }
    }
  }
  final pic = recorder.endRecording();
  final image = await pic.toImage(32, 32);
  try {
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return RouteKeyframe(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      32,
      32,
      {},
    );
  } finally {
    image.dispose();
    pic.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('actual decoded exposure and detail give specific hints, identical usable gate', () async {
    for (final (color, checker, expected) in [
      (0xff000000, false, RouteFrameQualityResult.dark),
      (0xffffffff, false, RouteFrameQualityResult.bright),
      (0xff787878, false, RouteFrameQualityResult.lowDetail),
      (0xff1e1e1e, true, RouteFrameQualityResult.usable),
    ]) {
      final frame = await sample(color, checker: checker);
      expect(await RouteFrameQuality.evaluate(frame), expected);
      expect(
        await RouteFrameQuality.usable(frame),
        expected == RouteFrameQualityResult.usable,
      );
    }
  });
}
