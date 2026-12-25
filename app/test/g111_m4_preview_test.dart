import 'package:flutter_test/flutter_test.dart';

import 'support/mall_fixture.dart';

void main() {
  test('unsaved topology includes completed directed graph but excludes pending sign and has no write effects', () {
    final d = MallFork().recording;
    final sign = d.recordSign(mallCapture(d.id, 90));
    final views = d.views.map((v) => v.toMap()).toList();
    final mediaKeys = d.media.keys.toList();
    final pending = d.pendingSigns.map((s) => s.id).toList();
    expect(pending, contains(sign.id));
    expect(() => d.build(), throwsFormatException);
    final projected = d.previewMap();
    expect(projected.segments.length, d.segmentCount);
    expect(projected.shops.length, d.shopCount);
    expect(projected.signs.containsKey(sign.id), isFalse);
    expect(d.pendingSigns.map((s) => s.id), pending);
    expect(d.views.map((v) => v.toMap()), views);
    expect(d.media.keys, mediaKeys);
    expect(
      () => d.build(),
      throwsFormatException,
      reason: 'Read-only preview never confirms a pending sign',
    );
    d.reviewSign(sign.id, null);
    expect(d.build().toMap(), projected.toMap());
  });
}
