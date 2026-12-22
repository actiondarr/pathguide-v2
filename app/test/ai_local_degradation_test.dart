import 'dart:typed_data';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/menu/menu_controller.dart';
import 'package:pathguide/menu/menu_document.dart';
import 'package:pathguide/menu/menu_reader.dart';
import 'package:pathguide/platform/ai_callable.dart';

import 'support/fake_menu.dart';

MenuDocument _localDocument() {
  const rows = [
    MenuLine(
      text: '番茄湯 HK＄42',
      page: 1,
      left: .1,
      top: .1,
      width: .6,
      height: .06,
      confidence: .98,
    ),
    MenuLine(
      text: '星期三重開',
      page: 1,
      left: .1,
      top: .4,
      width: .6,
      height: .06,
      confidence: .98,
    ),
  ];
  return parseMenu(
    rows,
    pages: 1,
    menuImage: Uint8List.fromList([1]),
    readingLines: rows,
    readingImage: Uint8List.fromList([1]),
  );
}

void main() {
  for (final (code, expectedPhotoNotice) in [
    ('unauthenticated', '未能確認 AI 使用權限'),
    ('permission-denied', '未能確認 AI 使用權限'),
    ('app-check-unavailable', '未能確認 AI 使用權限'),
    ('unavailable', '未能連接 AI 服務'),
    ('deadline-exceeded', '未能連接 AI 服務'),
    ('resource-exhausted', 'AI 暫時受用量限制'),
    ('not-configured', 'AI 閱讀試驗暫時未能使用'),
  ]) {
    test(
      'all reading modes retain original OCR after $code without auto retry',
      () async {
        final document = _localDocument();
        final reader = FakeMenuReader()..document = document;
        final c = MenuReadingController(reader);
        addTearDown(c.dispose);
        await c.read(MenuImageSource.camera);
        expect(document.photo, isNotNull);
        expect(document.readingPhoto, isNotNull);
        var attempts = 0;
        Never fail() {
          attempts++;
          if (code == 'app-check-unavailable' || code == 'not-configured') {
            throw AiCallableFailure(code, beforeProvider: true);
          }
          throw FirebaseFunctionsException(
            code: code,
            message: 'private service details',
          );
        }

        void localIntact() {
          expect(c.document, same(document));
          expect(c.activeMenu, same(document));
          expect(c.canSearch, isTrue);
          expect(c.questionAnswer, isNull);
          expect(c.readingAnswer, isNull);
          expect(c.message, isNot(contains('private service details')));
        }

        await c.requestAnalysis((_, _) async => fail());
        localIntact();
        expect(c.hasSuggestions, isFalse);
        expect(c.message, contains('保留本機結果'));
        expect(
          await c.requestQuestion('幾錢？', (_, _, _, _) async => fail()),
          isNull,
        );
        localIntact();
        expect(c.message, MenuReadingController.questionFailure);
        expect(
          await c.requestReadingQuestion('幾時重開？', (_, _, _, _) async => fail()),
          isNull,
        );
        localIntact();
        expect(c.message, MenuReadingController.readingFailure);
        expect(
          await c.requestPhotoReading('幾時重開？', (_, _, _, _) async => fail()),
          isNull,
        );
        localIntact();
        expect(c.photoFailed, isTrue);
        expect(c.message, contains(expectedPhotoNotice));
        expect(
          attempts,
          4,
          reason: 'Only deliberate requests may reach the fake provider.',
        );
      },
    );
  }
}
