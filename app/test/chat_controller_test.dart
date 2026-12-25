import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/chat/chat_controller.dart';
import 'package:pathguide/chat/chat_backend.dart';
import 'package:pathguide/menu/menu_document.dart';
import 'package:pathguide/menu/menu_reader.dart';
import 'package:pathguide/platform/ai_callable.dart';

import 'support/fake_menu.dart';

MenuDocument photo(int id, {String text = '牛腩飯 HK\$48'}) => MenuDocument(
  entries: const [],
  original: '',
  pages: 1,
  truncated: false,
  readingPhoto: (jpeg: Uint8List.fromList([id]), lines: const []),
  readingLines: [
    if (text.isNotEmpty)
      MenuLine(
        text: text,
        page: 1,
        left: .1,
        top: .1,
        width: .5,
        height: .1,
        confidence: .95,
      ),
  ],
);

class LazyReader extends FakeMenuReader implements ChatOcrReader {
  int ocrCalls = 0;
  Uint8List? lastLocal;
  Future<MenuDocument?>? pendingOcr;
  @override
  Future<MenuDocument?> readLocalPhoto(
    Uint8List jpeg, {
    required void Function() onRecognizing,
  }) async {
    ocrCalls++;
    lastLocal = jpeg;
    onRecognizing();
    return pendingOcr ?? Future.value(photo(7, text: '同一張相片 HK\$48'));
  }
}

void main() {
  test(
    'real gateway payload has only text roles and optional exact provider JPEG',
    () {
      final history = [
        const ChatTurn('user', 'hello'),
        const ChatTurn('assistant', 'hi'),
        const ChatTurn('user', 'photo?'),
      ];
      expect(readingChatPayload(history, null).keys, [
        'schemaVersion',
        'consent',
        'messages',
      ]);
      final photo = readingChatPayload(history, Uint8List.fromList([1, 2]));
      expect(photo['image'], {'mimeType': 'image/jpeg', 'jpegBase64': 'AQI='});
      expect(photo['messages'], [
        {'role': 'user', 'text': 'hello'},
        {'role': 'assistant', 'text': 'hi'},
        {'role': 'user', 'text': 'photo?'},
      ]);
      expect(
        () => readingChatPayload([const ChatTurn('assistant', 'fake')], null),
        throwsFormatException,
      );
      expect(
        () => readingChatPayload([
          const ChatTurn('user', 'local', local: true),
        ], null),
        throwsFormatException,
      );
    },
  );

  test(
    'text-only and multi-turn use explicit send, preserve bounded pairs',
    () async {
      final calls = <List<ChatTurn>>[];
      final r = FakeMenuReader();
      final c = ChatController(
        reader: r,
        backend: (history, image, _) async {
          expect(image, isNull);
          calls.add(history);
          return 'A' * 1200;
        },
      );
      addTearDown(c.dispose);
      expect(r.reads, 0);
      expect(calls, isEmpty);
      for (var i = 0; i < 12; i++) {
        await c.send('Q$i', online: true, consent: true);
      }
      expect(calls, hasLength(12));
      expect(calls[1].map((t) => t.role), ['user', 'assistant', 'user']);
      for (final history in calls) {
        expect(history.last.role, 'user');
        expect(history.first.role, 'user');
        expect(history.length, lessThanOrEqualTo(11));
        expect(
          history.expand((t) => utf8.encode(t.text)).length,
          lessThanOrEqualTo(4000),
        );
      }
      expect(c.turns, hasLength(24));
    },
  );

  test('AI-first capture does not run OCR; offline uses exact retained high-res bytes and caches result', () async {
    final jpeg = Uint8List.fromList([7]);
    final local = Uint8List.fromList([8, 9]);
    final r = LazyReader()
      ..document = MenuDocument(
        entries: const [],
        original: '',
        pages: 1,
        truncated: false,
        readingPhoto: (jpeg: jpeg, lines: const []),
        localReadingImage: local,
      );
    var calls = 0;
    final c = ChatController(
      reader: r,
      backend: (_, uploaded, _) async {
        calls++;
        expect(uploaded, same(jpeg));
        return 'AI';
      },
    );
    addTearDown(c.dispose);
    await c.capture(MenuImageSource.camera);
    expect(r.ocrCalls, 0);
    await c.send('ask', online: true, consent: true);
    expect(r.ocrCalls, 0);
    expect(calls, 1);
    await c.send('offline', online: false, consent: true);
    expect(r.ocrCalls, 1);
    expect(r.lastLocal, same(local));
    expect(c.turns.last.text, contains('同一張相片'));
    await c.readOffline();
    expect(r.ocrCalls, 1);
    await c.send('online restored', online: true, consent: true);
    expect(calls, 2);
    expect(r.reads, 1);
  });

  test('offline/no consent/auth failure do not manufacture AI response or auto retry; photo reused', () async {
    var calls = 0;
    final r = FakeMenuReader()..document = photo(1);
    final c = ChatController(
      reader: r,
      backend: (history, image, _) async {
        calls++;
        expect(image, [1]);
        if (calls == 1) {
          throw const AiCallableFailure('not-configured', beforeProvider: true);
        }
        expect(
          history,
          hasLength(1),
        ); // Failed/local turns never become AI context.
        return 'AI answer';
      },
    );
    addTearDown(c.dispose);
    await c.send('hello', online: false, consent: true);
    expect(c.turns.last.text, contains('無相片'));
    await c.capture(MenuImageSource.camera);
    expect(calls, 0);
    await c.send('價錢?', online: false, consent: true);
    expect(c.turns.last.local, isTrue);
    expect(c.turns.last.text, contains('牛腩飯'));
    await c.send('價錢?', online: true, consent: false);
    expect(calls, 0);
    await c.send('價錢?', online: true, consent: true);
    expect(calls, 1);
    expect(c.status, contains('未配置'));
    expect(c.turns.last.local, isTrue);
    await c.send('再問', online: true, consent: true);
    expect(calls, 2);
    expect(c.turns.last.text, 'AI answer');
    expect(r.reads, 1);
  });

  test('cancelled/failed acquisition preserves previous photo and response; new photo excludes old context', () async {
    final h = <List<ChatTurn>>[];
    final r = FakeMenuReader()..document = photo(1);
    final c = ChatController(
      reader: r,
      backend: (history, image, _) async {
        h.add(history);
        return 'image ${image!.single}';
      },
    );
    addTearDown(c.dispose);
    await c.capture(MenuImageSource.camera);
    await c.send('first', online: true, consent: true);
    final answer = c.turns.last;
    r.document = null;
    await c.capture(MenuImageSource.camera);
    expect(c.image!.readingPhoto!.jpeg, [1]);
    expect(c.turns.last, same(answer));
    r.readError = const MenuFailure('failed');
    await c.capture(MenuImageSource.camera);
    expect(c.turns.last, same(answer));
    r.readError = null;
    r.document = photo(2, text: '');
    await c.capture(MenuImageSource.library);
    expect(c.image!.readingPhoto!.jpeg, [
      2,
    ]); // AI-first: no OCR text still valid image.
    expect(c.turns.last, same(answer));
    expect(c.photoRevision, 2);
    await c.send('next', online: true, consent: true);
    expect(h.last.map((t) => t.text), ['next']);
    expect(c.turns.last.text, 'image 2');
  });

  test('cancel and reset reject delayed AI and OCR completion', () async {
    final pending = Completer<String>();
    final r = FakeMenuReader()..document = photo(1);
    final c = ChatController(
      reader: r,
      backend: (_, _, current) {
        expect(current(), isTrue);
        return pending.future;
      },
    );
    addTearDown(c.dispose);
    await c.capture(MenuImageSource.camera);
    final job = c.send('hello', online: true, consent: true);
    await c.cancel();
    pending.complete('STALE');
    await job;
    expect(c.turns.map((t) => t.text), isNot(contains('STALE')));
    final capture = Completer<MenuDocument?>();
    r.readFuture = capture.future;
    final op = c.capture(MenuImageSource.camera);
    c.reset();
    capture.complete(photo(2));
    await op;
    expect(c.image, isNull);
    expect(c.turns, isEmpty);
  });

  test(
    'cancelled deferred OCR cannot replace current photo or add old text',
    () async {
      final r = LazyReader()
        ..document = MenuDocument(
          entries: const [],
          original: '',
          pages: 1,
          truncated: false,
          readingPhoto: (jpeg: Uint8List.fromList([1]), lines: const []),
          localReadingImage: Uint8List.fromList([2]),
        );
      final c = ChatController(reader: r, backend: (_, _, _) async => 'AI');
      addTearDown(c.dispose);
      await c.capture(MenuImageSource.camera);
      final original = c.image;
      final deferred = Completer<MenuDocument?>();
      r.pendingOcr = deferred.future;
      final job = c.send('read', online: false, consent: true);
      await c.cancel();
      deferred.complete(photo(4, text: 'STALE'));
      await job;
      expect(c.image, same(original));
      expect(c.turns.map((t) => t.text), isNot(contains('STALE')));
      r.pendingOcr = null;
      await c.readOffline();
      expect(r.ocrCalls, 2);
      expect(c.turns.last.text, contains('同一張相片'));
    },
  );

  test(
    'speech only drafts and account change requires explicit new chat',
    () async {
      var uid = 'one', calls = 0;
      final c = ChatController(
        reader: FakeMenuReader(),
        accountIdentity: () => uid,
        backend: (_, _, _) async {
          calls++;
          return 'answer';
        },
      );
      addTearDown(c.dispose);
      expect(await c.listen(), isNotEmpty);
      expect(calls, 0);
      await c.send('hello', online: true, consent: true);
      uid = 'two';
      await c.send('another', online: true, consent: true);
      expect(calls, 1);
      expect(c.status, contains('帳戶已變更'));
      c.reset();
      await c.send('new', online: true, consent: true);
      expect(calls, 2);
    },
  );
}
