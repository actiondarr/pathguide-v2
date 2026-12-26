import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

import '../menu/menu_document.dart';
import '../menu/menu_reader.dart';
import '../menu/reading_sections.dart';
import '../platform/ai_callable.dart';

class ChatTurn {
  const ChatTurn(
    this.role,
    this.text, {
    this.local = false,
    this.photoRevision = 0,
  });
  final String role, text;
  final bool local;
  final int photoRevision;
}

typedef ChatBackend = Future<String> Function(
  List<ChatTurn> messages,
  Uint8List? jpeg,
  bool Function() current,
);

/// Ephemeral and bounded; no conversation/image persistence or background calls.
/// A new successful photo starts a new provider context, while previous visible
/// turns remain explicitly stamped as belonging to their previous photo.
class ChatController extends ChangeNotifier {
  ChatController({
    required this.reader,
    required this.backend,
    this.english = false,
    this.accountIdentity,
  });
  final MenuReader reader;
  final ChatBackend backend;
  final bool english;
  final String? Function()? accountIdentity;
  final List<ChatTurn> _turns = [];
  final List<ChatTurn> _context = [];
  List<ChatTurn> get turns => List.unmodifiable(_turns);
  MenuDocument? image;
  String _status = '';
  String get status => _status.isNotEmpty
      ? _status
      : _tr(
          '可以直接提問。加入相片後，可以喺手機離線讀字。',
          'Ask a question. Add a photo to read text offline on your phone.',
        );
  String? _operation, _contextAccount;
  bool _accountPinned = false;
  bool _ocrInProgress = false, _ocrPrepared = false;
  bool _disposed = false;
  int _generation = 0, _photoRevision = 0;
  int get photoRevision => _photoRevision;
  bool get busy => _operation != null;
  bool get listening => _operation == 'listen';
  bool get canSend => !busy && !_disposed;
  bool get hasImage => image != null;
  static const maxTextChars = 1200;
  static const maxContextBytes = 4000;
  static const maxContextTurns = 11;
  static const maxVisibleTurns = 40;

  String _tr(String zh, String en) => english ? en : zh;
  bool _current(int g) => !_disposed && g == _generation;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _setStatus(String value) {
    _status = value;
    _notify();
  }

  int _start(String operation, String status) {
    _operation = operation;
    final g = ++_generation;
    _setStatus(status);
    return g;
  }

  void _finish(int g) {
    if (!_current(g)) return;
    _operation = null;
    _notify();
  }

  void _append(ChatTurn turn) {
    _turns.add(turn);
    if (_turns.length > maxVisibleTurns) {
      _turns.removeRange(0, _turns.length - maxVisibleTurns);
    }
  }

  Future<void> capture(MenuImageSource source) async {
    if (!canSend || !reader.supported) return;
    final g = _start(
      'capture',
      _tr('正在開啟相機或相簿。', 'Opening camera or photo library.'),
    );
    try {
      final result = await reader.read(
        source,
        onRecognizing: () {
          if (_current(g)) {
            _setStatus(_tr('正在準備相片。', 'Preparing photo.'));
          }
        },
      );
      if (!_current(g)) return;
      final valid =
          result != null &&
          (result.readingPhoto != null ||
              result.localReadingImage != null ||
              result.readingLines.any((line) => line.text.trim().isNotEmpty) ||
              result.original.trim().isNotEmpty);
      if (!valid) {
        _setStatus(
          image != null
              ? _tr(
                  '未取得新相片，保留上次相片及結果。',
                  'No new photo. Previous photo and results kept.',
                )
              : _tr(
                  '未取得相片，可以再試或直接提問。',
                  'No photo acquired. Retry or ask a question.',
                ),
        );
        return;
      }
      image = result;
      _ocrPrepared =
          result.localReadingImage == null || result.readingLines.isNotEmpty;
      ++_photoRevision;
      // Do not silently reinterpret history from a different photo.
      _context.clear();
      _setStatus(
        _tr(
          '已加入新相片。舊回答仍保留；今次 AI 只會用新相片及其後對話。',
          'New photo added. Earlier answers are kept; AI uses only this photo and later turns.',
        ),
      );
    } catch (_) {
      if (_current(g)) {
        _setStatus(
          image == null
              ? _tr(
                  '未能取得相片，可以再試或直接提問。',
                  'Could not acquire photo. Retry or ask a question.',
                )
              : _tr(
                  '未能取得新相片，保留上次相片及結果。',
                  'Could not acquire new photo. Previous photo and results kept.',
                ),
        );
      }
    } finally {
      _finish(g);
    }
  }

  /// Uses already-acquired local text only; never sends an AI request.
  String get offlineText {
    final doc = image;
    if (doc == null) return '';
    final sections = readingSections(doc.readingLines);
    final lines = sections.lines
        .where((line) => line.confidence >= .5)
        .map((line) => line.text.trim())
        .where((text) => text.isNotEmpty)
        .toList();
    if (lines.isEmpty) {
      // Do not turn unverified parser pairings into claims. Some legacy reader
      // fixtures expose raw original only; mark explicitly as local uncertain.
      if (doc.readingLines.isNotEmpty || doc.original.trim().isEmpty) return '';
      return doc.original.trim();
    }
    return lines.join('\n');
  }

  String _localReply() {
    final doc = image;
    if (doc == null) {
      return _tr(
        '目前無相片。離線 OCR 唔能夠回答普通對話。',
        'No photo. Offline OCR cannot answer general chat questions.',
      );
    }
    final text = offlineText;
    if (text.isEmpty) {
      return _tr(
        '本機未讀到可靠文字；可以保留相片，網絡恢復後再問。',
        'No reliable local text. Keep this photo and ask again when online.',
      );
    }
    final uncertain =
        doc.readingLimited ||
        doc.truncated ||
        doc.warnings.isNotEmpty ||
        doc.readingLines.any((line) => line.confidence < .5) ||
        readingSections(doc.readingLines).uncertainOrder;
    final prefix = _tr(
      '本機 OCR 原文（唔係 AI 答案；可能有錯漏）',
      'Local OCR text (not an AI answer; may contain errors)',
    );
    return '$prefix${uncertain ? _tr('；部分內容或次序未能核實', '; some content or order is uncertain') : ''}：\n$text';
  }

  /// Deferred OCR uses only the retained local image of this exact revision.
  Future<void> _ensureLocalOcr(int g) async {
    final captured = image;
    final jpeg = captured?.localReadingImage;
    final localReader = reader;
    if (captured == null ||
        jpeg == null ||
        _ocrPrepared ||
        localReader is! ChatOcrReader) {
      return;
    }
    _ocrInProgress = true;
    _setStatus(_tr('正在本機辨識同一張相片。', 'Reading the same photo on device.'));
    try {
      final result = await (localReader as ChatOcrReader).readLocalPhoto(
        jpeg,
        onRecognizing: () {},
      );
      if (!_current(g) || !identical(captured, image) || result == null) return;
      image = MenuDocument(
        entries: captured.entries,
        original: captured.original,
        pages: captured.pages,
        truncated: captured.truncated || result.truncated,
        readingPhoto: captured.readingPhoto,
        localReadingImage: captured.localReadingImage,
        readingLines: result.readingLines,
        readingLimited: result.readingLimited,
        warnings: [...captured.warnings, ...result.warnings],
      );
      _ocrPrepared = true;
    } catch (_) {
      // Retain image, allow explicit retry, no fabricated OCR result.
    } finally {
      if (_current(g)) _ocrInProgress = false;
    }
  }

  Future<void> readOffline() async {
    if (!canSend) return;
    final g = _start('ocr', _tr('正在準備本機閱讀。', 'Preparing local reading.'));
    try {
      await _ensureLocalOcr(g);
      if (!_current(g)) return;
      _append(
        ChatTurn(
          'assistant',
          _localReply(),
          local: true,
          photoRevision: _photoRevision,
        ),
      );
      _setStatus(
        _tr(
          '本機閱讀，未傳送相片或問題。',
          'Local reading. No photo or question was uploaded.',
        ),
      );
    } finally {
      _finish(g);
    }
  }

  // Preserve complete turns. Drop oldest pairs only, never cut current text.
  List<ChatTurn> _boundedHistory(ChatTurn next) {
    final history = [..._context, next];
    int bytes() =>
        history.fold(0, (n, item) => n + utf8.encode(item.text).length);
    while (history.length > maxContextTurns || bytes() > maxContextBytes) {
      if (history.length < 3) break;
      history.removeRange(0, 2);
    }
    return List.unmodifiable(history);
  }

  String _reason(Object e) {
    final code = e is AiCallableFailure
        ? e.code
        : e is FirebaseFunctionsException
        ? e.code
        : e is FormatException
        ? 'data-loss'
        : '';
    return switch (code) {
      'unauthenticated' ||
      'permission-denied' ||
      'app-check-unavailable' ||
      'stale-account' => _tr(
        'AI 登入或授權未能確認。',
        'AI sign-in or authorization could not be verified.',
      ),
      'resource-exhausted' => _tr(
        'AI 額度或服務用量受限。',
        'AI quota or service capacity is limited.',
      ),
      'not-found' ||
      'unimplemented' ||
      'failed-precondition' ||
      'not-configured' => _tr(
        'AI 對話服務未配置或未就緒。',
        'AI chat service is not configured or ready.',
      ),
      'deadline-exceeded' => _tr(
        'AI 回覆逾時。已送出嘅請求可能仍計費。',
        'AI response timed out. A submitted request may still be billed.',
      ),
      'unavailable' => _tr(
        'AI 服務暫時連唔到。',
        'AI service temporarily unreachable.',
      ),
      'data-loss' || 'invalid-answer' || 'wrong-request' => _tr(
        '未能核對 AI 回覆。',
        'AI response could not be verified.',
      ),
      _ => _tr('AI 暫時未能回答。', 'AI could not answer right now.'),
    };
  }

  Future<void> send(
    String text, {
    required bool online,
    required bool consent,
  }) async {
    if (!canSend) return;
    final question = text.trim();
    if (question.isEmpty ||
        question.length > maxTextChars ||
        utf8.encode(question).length > maxContextBytes) {
      _setStatus(
        _tr(
          '請輸入有效問題（最多 1200 字）。',
          'Enter a valid question (up to 1200 characters).',
        ),
      );
      return;
    }
    final user = ChatTurn('user', question, photoRevision: _photoRevision);
    if (!online || !consent || (image != null && image!.readingPhoto == null)) {
      _append(user);
      final reason = !online
          ? _tr('未有網絡，改用本機後備。', 'Offline. Using local fallback.')
          : !consent
          ? _tr(
              '未授權 AI 傳送，只使用本機後備。',
              'AI upload not approved. Using local fallback.',
            )
          : _tr(
              '相片未能準備上傳，只使用本機後備。',
              'Photo unavailable for upload. Using local fallback.',
            );
      final g = _start('ocr', reason);
      try {
        await _ensureLocalOcr(g);
        if (!_current(g)) return;
        _append(
          ChatTurn(
            'assistant',
            _localReply(),
            local: true,
            photoRevision: _photoRevision,
          ),
        );
        _setStatus(reason);
      } finally {
        _finish(g);
      }
      return;
    }
    final uid = accountIdentity?.call();
    if (_accountPinned && accountIdentity != null && uid != _contextAccount) {
      _setStatus(
        _tr(
          '登入帳戶已變更，請開啟新對話再送出。',
          'Account changed. Start a new chat before sending.',
        ),
      );
      return;
    }
    if (!_accountPinned && accountIdentity != null && uid != null) {
      _accountPinned = true;
      _contextAccount = uid;
    }
    _append(user);
    final g = _start(
      'send',
      _tr('AI 正在回答，可以取消。', 'AI is answering. You can cancel.'),
    );
    final history = _boundedHistory(user);
    final jpeg = image?.readingPhoto?.jpeg;
    bool current() =>
        _current(g) &&
        (accountIdentity == null || uid == accountIdentity!.call());
    try {
      final answer = (await backend(history, jpeg, current)).trim();
      if (!current()) return;
      if (answer.isEmpty || answer.length > maxTextChars) {
        throw const FormatException('Invalid response');
      }
      final reply = ChatTurn(
        'assistant',
        answer,
        photoRevision: _photoRevision,
      );
      _context
        ..clear()
        ..addAll(history)
        ..add(reply);
      _append(reply);
      _setStatus(_tr('AI 已回答，可繼續提問。', 'AI answered. Ask a follow-up.'));
    } catch (error) {
      if (!current()) return;
      await _ensureLocalOcr(g);
      if (!current()) return;
      _append(
        ChatTurn(
          'assistant',
          _localReply(),
          local: true,
          photoRevision: _photoRevision,
        ),
      );
      _setStatus(
        '${_reason(error)} ${_tr('已提供本機後備；不會自動重試。', 'Local fallback provided; no automatic retry.')}',
      );
    } finally {
      if (_current(g) && !current()) {
        _setStatus(
          _tr('登入帳戶已變更，舊回答已取消。', 'Account changed; previous reply discarded.'),
        );
      }
      _finish(g);
    }
  }

  Future<String?> listen({bool allowNetwork = false}) async {
    if (!canSend || !reader.supported) return null;
    final g = _start('listen', _tr('正在準備咪高峰。', 'Preparing microphone.'));
    try {
      final result = await reader.listen(
        allowNetwork: allowNetwork,
        onPartial: (_) {},
        onPhase: (phase) {
          if (_current(g)) {
            _setStatus(
              phase == MenuSpeechPhase.finishing
                  ? _tr('正在整理語音。', 'Preparing transcript.')
                  : _tr('正在聆聽。', 'Listening.'),
            );
          }
        },
      );
      if (!_current(g)) return null;
      final question = result.text.trim();
      if (result.outcome != MenuSpeechOutcome.finalText || question.isEmpty) {
        _setStatus(_tr('未有有效語音輸入。', 'No usable speech input.'));
        return null;
      }
      _setStatus(
        _tr('已填入問題，可以核對再送出。', 'Question entered. Review before sending.'),
      );
      return question;
    } on MenuFailure catch (error) {
      if (_current(g)) {
        _setStatus(error.message);
        rethrow;
      }
      return null;
    } catch (_) {
      if (_current(g)) {
        _setStatus(_tr('未能收音，可以打字提問。', 'Could not record. Type a question.'));
      }
      return null;
    } finally {
      _finish(g);
    }
  }

  Future<void> finishListening() => reader.finishListening();

  Future<void> cancel() async {
    if (!busy || _operation == 'cancelling') return;
    final operation = _operation;
    final native = operation != 'send' || _ocrInProgress;
    final g = ++_generation;
    _ocrInProgress = false;
    _operation = native ? 'cancelling' : null;
    _setStatus(
      operation == 'send'
          ? _tr(
              '已取消回答。已送出嘅請求仍可能計費；不會自動重試。',
              'Reply cancelled. A submitted request may still be billed; no automatic retry.',
            )
          : _tr(
              '已取消操作，保留上次相片及結果。',
              'Action cancelled; previous photo and results kept.',
            ),
    );
    if (native) {
      try {
        await reader.cancel().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    _finish(g);
  }

  void reset() {
    if (_disposed) return;
    final native = busy && (_operation != 'send' || _ocrInProgress);
    final g = ++_generation;
    _ocrInProgress = false;
    _ocrPrepared = false;
    _operation = native ? 'cancelling' : null;
    _turns.clear();
    _context.clear();
    image = null;
    _photoRevision = 0;
    _contextAccount = null;
    _accountPinned = false;
    _status = '';
    _notify();
    if (native) {
      Future<void> finish() async {
        try {
          await reader.cancel().timeout(const Duration(seconds: 2));
        } catch (_) {}
        _finish(g);
      }

      finish();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    if (_operation != null && (_operation != 'send' || _ocrInProgress)) {
      try {
        reader.cancel().catchError((Object _) {});
      } catch (_) {}
    }
    reader.dispose();
    super.dispose();
  }
}
