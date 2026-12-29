import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';

import 'g75_mall_safety_ui_test.dart' show IndoorSafetyUi;

void main() {
  for (final reader in [false, true]) {
    testWidgets('full approach, lost after turn, wrong facing, AX=$reader', (
      t,
    ) async {
      final h = IndoorSafetyUi(t, english: false, compact: reader);
      await h.ready(reader: reader);
      try {
        final audio = reader ? h.ax : h.tts;
        await h.toFork();
        await h.until(() => audio.any((s) => s.contains('右轉')));
        audio.clear();
        await h.frame(999, steps: 9, still: false);
        expect(h.turn, isFalse);
        debugPrintSynchronously('STOP reader=$reader: ${h.full} audio=$audio');
        audio.clear();
        await h.frame(3, steps: 9, wrongLayout: true);
        expect(h.turn, isFalse);
        await h.frame(3, steps: 9, wrongLayout: true);
        debugPrintSynchronously('TWO reader=$reader: ${h.full} audio=$audio');
        expect(h.full, isNot(contains('右轉')));
        final first = List<String>.from(audio);
        audio.clear();
        await h.tapTool(h.turn ? '重聽下一步' : '重聽目前狀態');
        await h.until(() => audio.isNotEmpty);
        debugPrintSynchronously(
          'REPEAT reader=$reader: ${h.full} audio=$audio',
        );
        expect(h.turn, isFalse);
        expect(first.join(), isNot(contains('右轉')));
        expect(audio.join(), isNot(contains('右轉')));
        expect(audio.join(), contains('停低'));
      } finally {
        await h.close();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }
}
