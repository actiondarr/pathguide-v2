import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/settings/app_settings.dart';

void main() {
  test('concise English provider instruction does not include Chinese product wording', () {
    const raw = 'Walk north 距離下一步約 50 米。';
    expect(appText(raw, AppLanguage.english), 'Walk north Next step in about 50 metres.');
    expect(appText(raw, AppLanguage.chinese), raw);
  });
}
