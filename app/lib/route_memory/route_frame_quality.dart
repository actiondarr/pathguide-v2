import 'dart:ui' as ui;
import 'dart:math' as math;

import 'route_observation_source.dart';

enum RouteFrameQualityResult { usable, unavailable, dark, bright, lowDetail }

/// Engineering screen for unusable exposure/low detail, not a sharpness guarantee.
class RouteFrameQuality {
  static Future<bool> usable(RouteKeyframe frame) async =>
      (await evaluate(frame)) == RouteFrameQualityResult.usable;
  static Future<RouteFrameQualityResult> evaluate(RouteKeyframe frame) async {
    final scale = math.min(1.0, 64 / math.max(frame.width, frame.height));
    final codec = await ui.instantiateImageCodec(
      frame.bytes,
      targetWidth: math.max(1, (frame.width * scale).round()),
      targetHeight: math.max(1, (frame.height * scale).round()),
    );
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        final bytes = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        if (bytes == null) return RouteFrameQualityResult.unavailable;
        final w = image.width, h = image.height;
        double total = 0, gradient = 0;
        int luminance(int x, int y) {
          final i = (y * w + x) * 4;
          return (bytes.getUint8(i) * 3 +
                  bytes.getUint8(i + 1) * 6 +
                  bytes.getUint8(i + 2)) ~/
              10;
        }

        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final v = luminance(x, y);
            total += v;
            if (x > 0) gradient += (v - luminance(x - 1, y)).abs();
            if (y > 0) gradient += (v - luminance(x, y - 1)).abs();
          }
        }
        final mean = total / (w * h), energy = gradient / (2 * w * h - w - h);
        if (mean < 15) return RouteFrameQualityResult.dark;
        if (mean > 240) return RouteFrameQualityResult.bright;
        return energy >= 4
            ? RouteFrameQualityResult.usable
            : RouteFrameQualityResult.lowDetail;
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }
}
