import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/l10n/navigation_text.dart';
import 'package:pathguide/settings/app_settings.dart';

void main() {
  test('direct navigation formatting matches original templates across 500 detailed cases and concise', () {
    for (final language in AppLanguage.values) {
      for (var i = 0; i < 500; i++) {
        final instruction = [
          'Walk north',
          '沿目前路線前進。',
          'Turn right',
          '沿目前路線前進。',
          'Walk south',
        ][i % 5];
        final next = i, remaining = 2 * i;
        for (final detailed in [true, false]) {
          final original =
              '$instruction 距離下一步約 $next 米${detailed ? '，路線剩餘約 $remaining 米' : ''}。';
          expect(
            navigationNextText(
              instruction,
              next,
              remaining,
              detailed: detailed,
              language: language,
            ),
            appText(original, language),
          );
        }
        expect(
          navigationAccuracyText(next, language),
          appText('定位誤差約 $next 米。', language),
        );
        expect(
          navigationTurnText(next, instruction, language),
          appText('約 $next 米後，$instruction', language),
        );
        expect(
          navigationEstimateText(next, remaining, language),
          appText('全程約 $next 米，出發預估約 $remaining 分鐘。', language),
        );
      }
    }
  });
}
