import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';

import '../menu/menu_reader.dart';
import '../settings/app_settings.dart';
import '../tts/announcer.dart' show Speaker;
import '../tts/flutter_tts_speaker.dart';
import '../ui/screen_reader.dart';
import 'chat_backend.dart';
import 'chat_controller.dart';

/// A single, in-memory conversation. Camera, album and microphone are optional
/// inputs; entering the page neither acquires a camera nor sends a request.
class ChatPage extends StatefulWidget {
  const ChatPage({
    super.key,
    required this.settings,
    required this.onBack,
    this.reader,
    this.backend,
    this.speaker,
    this.online,
  });

  final AppSettings settings;
  final VoidCallback onBack;
  final MenuReader? reader;
  final ChatBackend? backend;
  final Speaker? speaker;
  final Future<bool> Function()? online;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  late final MenuReader _reader =
      widget.reader ??
      NativeMenuReader(
        includeGeneral: true,
        photoOnly: true,
        chatCaptureOnly: true,
        settings: widget.settings,
      );
  late final ChatController _chat = ChatController(
    reader: _reader,
    backend: widget.backend ?? firebaseReadingChat,
    english: widget.settings.language == AppLanguage.english,
    accountIdentity: widget.backend == null ? readingChatAccount : null,
  );
  late final Speaker _speaker =
      widget.speaker ??
      FlutterTtsSpeaker(
        speechRate: widget.settings.speechSpeed.rate,
        language: widget.settings.language,
      );

  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _cameraFocus = FocusNode();
  final _libraryFocus = FocusNode();
  final _newChatFocus = FocusNode();
  final _scroll = ScrollController();
  bool _foreground = true;
  bool _capturing = false;
  bool _working = false;
  bool _reading = false;
  bool _listening = false;
  bool _leaving = false;
  bool _newChatDialog = false;
  String? _speechStatus;
  int _operation = 0;
  int _speechGeneration = 0;
  List<String> _speechTail = const [];

  String t(String zh, String en) =>
      widget.settings.language == AppLanguage.english ? en : zh;

  bool get _available => !_working && !_chat.busy && !_leaving;
  bool get _hasContent =>
      _chat.turns.isNotEmpty || _chat.hasImage || _input.text.trim().isNotEmpty;
  ChatTurn? get _latestAnswer =>
      _chat.turns.where((turn) => turn.role == 'assistant').lastOrNull;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _chat.addListener(_changed);
    _input.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) return;
    unawaited(_stopReading());
    // Native camera/picker presentation can hide Flutter. The native camera
    // lease handles interruption itself. Do not dismiss the user's picker.
    if (!_capturing &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached ||
            state == AppLifecycleState.hidden)) {
      unawaited(_cancel());
    }
  }

  bool _current(int token) => mounted && !_leaving && token == _operation;

  Future<bool> _networkAvailable() async {
    try {
      if (widget.online != null) return await widget.online!();
      final connections = await Connectivity().checkConnectivity();
      return connections.any((c) => c != ConnectivityResult.none);
    } catch (_) {
      // No verified connection: do not offer an automatic paid retry.
      return false;
    }
  }

  void _scrollToReply() {
    // Do not move screen-reader focus to a newly built message automatically.
    if (MediaQuery.accessibleNavigationOf(context)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _stopReading() async {
    ++_speechGeneration;
    _speechTail = const [];
    final wasReading = _reading;
    _reading = false;
    try {
      if (wasReading) await _speaker.stop().timeout(const Duration(seconds: 2));
    } catch (_) {
      // A TTS failure must not block another interaction.
    }
    _changed();
  }

  List<String> _speechBatches(String text) {
    // Keep each utterance below native TTS limits without splitting surrogate
    // pairs or grapheme clusters. OCR line boundaries stay intact when possible.
    const maxLength = 900;
    final chunks = <String>[];
    var buffer = StringBuffer();
    void flush() {
      if (buffer.isNotEmpty) chunks.add(buffer.toString());
      buffer = StringBuffer();
    }

    for (final line in text.split('\n')) {
      if (buffer.isNotEmpty && buffer.length + line.length + 1 > maxLength) {
        flush();
      }
      if (buffer.isNotEmpty) buffer.write('\n');
      for (final character in line.characters) {
        if (buffer.isNotEmpty && buffer.length + character.length > maxLength) {
          flush();
        }
        buffer.write(character);
      }
    }
    flush();
    return chunks;
  }

  Future<void> _read(
    String text, {
    bool automatic = false,
    List<String>? remaining,
  }) async {
    if (text.trim().isEmpty) return;
    final batches = remaining ?? _speechBatches(text);
    if (batches.isEmpty) return;
    await _stopReading();
    final generation = _speechGeneration;
    if (!mounted || !_foreground || _leaving) return;
    _speechStatus = null;
    _changed();
    if (MediaQuery.accessibleNavigationOf(context) &&
        MediaQuery.supportsAnnounceOf(context)) {
      // VoiceOver owns speech; dispatch once, without a simultaneous TTS
      // utterance. The system screen reader's stop gesture controls playback.
      try {
        final tail = batches.skip(1).toList(growable: false);
        await context.announceToScreenReader(
          tail.isEmpty
              ? batches.first
              : '${batches.first}。 ${t('還有內容，請按繼續朗讀。', 'More text. Use Continue reading.')}',
        );
        if (mounted && generation == _speechGeneration) {
          _speechTail = tail;
          _changed();
        }
      } catch (_) {
        if (mounted && generation == _speechGeneration) {
          _speechStatus = t(
            '未能朗讀，請用 VoiceOver 查看回答。',
            'Could not read. Use VoiceOver to review the answer.',
          );
          _changed();
        }
      }
      return;
    }
    // On a screen reader without explicit announcements, the new answer's
    // live region handles automatic output rather than competing with TTS.
    if (automatic && context.needsLiveRegion) return;
    _reading = true;
    _changed();
    try {
      if (_speaker is FlutterTtsSpeaker) {
        final tts = _speaker;
        await tts.setSpeechRate(widget.settings.speechSpeed.rate);
        await tts.setAppLanguage(widget.settings.language);
        await tts.initialize();
        if (!mounted || generation != _speechGeneration || !_foreground) return;
        if (tts.resolvedLanguage == null) {
          throw StateError('No voice available');
        }
        if (widget.settings.language == AppLanguage.chinese &&
            !tts.isCantonese) {
          _speechStatus = '未有粵語語音，正在使用其他中文語音。';
          _changed();
        }
      }
      if (generation != _speechGeneration || !_foreground) return;
      for (final chunk in batches) {
        if (!mounted ||
            !_foreground ||
            generation != _speechGeneration ||
            ModalRoute.of(context)?.isCurrent == false) {
          break;
        }
        await _speaker.speak(chunk);
      }
    } catch (_) {
      if (mounted && generation == _speechGeneration) {
        _speechStatus = t(
          '未能朗讀，可在畫面查看回答。',
          'Could not read. The answer is available on screen.',
        );
      }
    } finally {
      if (mounted && generation == _speechGeneration) {
        _reading = false;
        _changed();
      }
    }
  }

  Future<void> _capture(MenuImageSource source) async {
    if (!_available || !_reader.supported) return;
    final generation = ++_operation;
    _working = true;
    _capturing = true;
    _changed();
    FocusManager.instance.primaryFocus?.unfocus();
    await _stopReading();
    try {
      if (!_current(generation)) return;
      await _chat.capture(source);
      if (mounted &&
          _current(generation) &&
          !MediaQuery.accessibleNavigationOf(context)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
        });
      }
    } finally {
      if (_current(generation)) {
        _capturing = false;
        _working = false;
        _changed();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _current(generation) && _foreground) {
            (source == MenuImageSource.library ? _libraryFocus : _cameraFocus)
                .requestFocus();
          }
        });
      }
    }
  }

  Future<void> _send([String? imageQuestion]) async {
    final question = imageQuestion ?? _input.text.trim();
    if (question.isEmpty ||
        question.length > 1200 ||
        !_available ||
        !_chat.canSend) {
      return;
    }
    final generation = ++_operation;
    final previous = _latestAnswer;
    _working = true;
    _changed();
    FocusManager.instance.primaryFocus?.unfocus();
    await _stopReading();
    try {
      if (!_current(generation) || !_foreground) return;
      final online = await _networkAvailable();
      if (!_current(generation) || !_foreground) return;
      // The persistent disclosure beside this explicit Send control states
      // exactly what leaves the device. Taking/selecting a photo never calls AI.
      final previousUser = _chat.turns
          .where((turn) => turn.role == 'user')
          .lastOrNull;
      final pending = _chat.send(question, online: online, consent: true);
      final sentUser = _chat.turns
          .where((turn) => turn.role == 'user')
          .lastOrNull;
      if (imageQuestion == null &&
          sentUser != null &&
          !identical(previousUser, sentUser)) {
        _input.clear();
      }
      await pending;
      if (!_current(generation)) return;
      final answer = _latestAnswer;
      _scrollToReply();
      if (answer != null && !identical(answer, previous)) {
        // Do not keep Send/cancel disabled while speech plays.
        _working = false;
        _changed();
        unawaited(_read(answer.text, automatic: true));
      }
    } finally {
      if (_current(generation)) {
        _working = false;
        _changed();
      }
    }
  }

  Future<void> _voice({bool allowNetwork = false}) async {
    if (!_available || !_reader.supported) return;
    final generation = ++_operation;
    _working = true;
    _listening = true;
    _changed();
    await _stopReading();
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      if (!_current(generation)) return;
      final words = await _chat.listen(allowNetwork: allowNetwork);
      if (!_current(generation) || words == null || words.trim().isEmpty) {
        return;
      }
      _input.text = words;
      _input.selection = TextSelection.collapsed(offset: words.length);
      // Dictation is only a draft; no automatic AI request.
      // The controller announces review-before-send via its status region.
      _changed();
    } on MenuFailure catch (error) {
      if (!mounted || !_current(generation) || !_foreground) return;
      if (error.code != 'offline_speech_unavailable') {
        // The controller has already reported the native failure.
        return;
      }
      _working = false;
      _listening = false;
      _changed();
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(t('使用線上語音輸入？', 'Use online dictation?')),
          content: Text(
            t(
              '裝置未能離線辨識語音。今次錄音可能由 Apple 線上處理，不會傳送相片，亦不會自動問 AI。',
              'Offline dictation is unavailable. Apple may process this recording online. No photo is sent and the AI is not asked automatically.',
            ),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('取消，改用文字', 'Cancel, type instead')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('今次使用線上語音', 'Use online dictation this time')),
            ),
          ],
        ),
      );
      if (_current(generation) && proceed == true && _foreground) {
        await _voice(allowNetwork: true);
      }
    } finally {
      if (_current(generation)) {
        _working = false;
        _listening = false;
        _changed();
      }
    }
  }

  Future<void> _readOriginal() async {
    if (!_available || !_chat.hasImage) return;
    final generation = ++_operation;
    _working = true;
    _changed();
    await _stopReading();
    try {
      if (!_current(generation)) return;
      await _chat.readOffline();
      if (!_current(generation)) return;
      _scrollToReply();
      final text = _latestAnswer?.text ?? '';
      if (text.trim().isNotEmpty) unawaited(_read(text, automatic: true));
    } finally {
      if (_current(generation)) {
        _working = false;
        _changed();
      }
    }
  }

  Future<void> _cancel() async {
    final generation = ++_operation;
    _capturing = false;
    _working = true;
    _listening = false;
    _changed();
    try {
      await Future.wait([_stopReading(), _chat.cancel()]);
    } finally {
      if (mounted && generation == _operation) {
        _working = false;
        _changed();
      }
    }
  }

  Future<void> _newChat() async {
    if (_newChatDialog || _leaving) return;
    _newChatDialog = true;
    try {
      final proceed =
          !_hasContent ||
          await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  scrollable: true,
                  title: Text(t('開始新對話？', 'Start a new chat?')),
                  content: Text(
                    t(
                      '會清除今次對話及暫存相片。已送出的 AI 請求仍可能計入額度。',
                      'This clears the current conversation and temporary photo. Requests already sent may still use your allowance.',
                    ),
                  ),
                  actions: [
                    TextButton(
                      autofocus: true,
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(t('保留對話', 'Keep chat')),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(t('開始新對話', 'Start new chat')),
                    ),
                  ],
                ),
              ) ==
              true;
      if (!mounted || !proceed) return;
      await _cancel();
      if (!mounted) return;
      _chat.reset();
      _input.clear();
      _speechStatus = null;
      FocusManager.instance.primaryFocus?.unfocus();
      _changed();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_leaving) _newChatFocus.requestFocus();
      });
    } finally {
      _newChatDialog = false;
    }
  }

  Future<void> _back() async {
    if (_leaving) return;
    _leaving = true;
    await _cancel();
    if (mounted) widget.onBack();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ++_operation;
    ++_speechGeneration;
    if (_reading) unawaited(_speaker.stop().catchError((_) {}));
    _chat.removeListener(_changed);
    _chat.dispose();
    _input.removeListener(_changed);
    _input.dispose();
    _inputFocus.dispose();
    _cameraFocus.dispose();
    _libraryFocus.dispose();
    _newChatFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Widget _action(
    String label,
    IconData icon,
    VoidCallback? action, {
    Key? key,
    FocusNode? focusNode,
  }) => IconButton(
    key: key,
    focusNode: focusNode,
    tooltip: label,
    onPressed: action,
    icon: Icon(icon, size: 28),
    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final busy = _working || _chat.busy;
    final sendAvailable =
        _available && _chat.canSend && _input.text.trim().isNotEmpty;
    final compactKeyboard =
        MediaQuery.viewInsetsOf(context).bottom > 0 &&
        (MediaQuery.sizeOf(context).height -
                    MediaQuery.viewInsetsOf(context).bottom <
                430 ||
            MediaQuery.textScalerOf(context).scale(14) > 19);
    final photo =
        _chat.image?.readingPhoto?.jpeg ?? _chat.image?.localReadingImage;
    final answer = _latestAnswer;
    final turns = _chat.turns;
    final status = Semantics(
      liveRegion: true,
      child: Text(_chat.status, key: const ValueKey('chat-status')),
    );
    final consent = t(
      '有網絡時，按送出或 AI 讀相片會把相關對話及相片傳給 AI，可能計入額度。請勿加入敏感資料。',
      'When online, Send or Read photo with AI shares relevant chat and the photo with AI and may use your allowance. Avoid sensitive information.',
    );
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: _back),
        title: Text(t('AI智能助手', 'AI Assistant')),
        actions: [
          _action(
            t('新對話', 'New chat'),
            Icons.add_comment_outlined,
            _newChat,
            key: const ValueKey('chat-new'),
            focusNode: _newChatFocus,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                key: const ValueKey('chat-history'),
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                children: [
                  if (_chat.turns.isEmpty &&
                      !_chat.hasImage &&
                      _chat.status.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 20),
                      child: Text(
                        t(
                          '直接輸入問題，或用語音提問。你亦可以加入相片。',
                          'Type a question or use dictation. You can also attach a photo.',
                        ),
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  if (_chat.hasImage)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Semantics(
                              header: true,
                              child: Text(
                                t('已加入相片', 'Photo attached'),
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (photo != null)
                              Image.memory(
                                photo,
                                key: const ValueKey('chat-photo-preview'),
                                height: 140,
                                width: double.infinity,
                                fit: BoxFit.contain,
                                semanticLabel: t(
                                  '目前加入的相片預覽',
                                  'Preview of the attached photo',
                                ),
                                errorBuilder: (_, _, _) => Text(
                                  t(
                                    '相片未能預覽，可繼續閱讀本機文字。',
                                    'Preview unavailable. Local text remains available.',
                                  ),
                                ),
                              )
                            else
                              Text(
                                t(
                                  '本機文字結果，未有可傳送嘅相片。',
                                  'Local text is available; no uploadable photo.',
                                ),
                              ),
                            if (photo != null &&
                                _chat.image?.readingPhoto == null)
                              Text(
                                t(
                                  '相片只供本機閱讀，未能準備 AI 上傳。',
                                  'Photo available for local reading only; AI upload unavailable.',
                                ),
                              ),
                            Wrap(
                              spacing: 8,
                              children: [
                                TextButton.icon(
                                  onPressed: _available && _reader.supported
                                      ? () => _capture(MenuImageSource.camera)
                                      : null,
                                  icon: const Icon(Icons.refresh),
                                  label: Text(t('重拍相片', 'Retake')),
                                ),
                                Semantics(
                                  hint: consent,
                                  child: TextButton.icon(
                                    key: const ValueKey('chat-ai-read'),
                                    onPressed: _available
                                        ? () => _send(
                                            t(
                                              '請讀出呢張相片嘅可見文字',
                                              'Read the visible text in this photo',
                                            ),
                                          )
                                        : null,
                                    icon: const Icon(
                                      Icons.auto_awesome_outlined,
                                    ),
                                    label: Text(
                                      t('AI 讀相片', 'Read photo with AI'),
                                    ),
                                  ),
                                ),
                                TextButton.icon(
                                  key: const ValueKey('chat-local-read'),
                                  onPressed: _available ? _readOriginal : null,
                                  icon: const Icon(Icons.article_outlined),
                                  label: Text(t('讀出本機原文', 'Read local text')),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  // Show the current reason next to the newest turn, so
                  // an offline/service failure is visible when reviewing its
                  // local reply. It is never represented as an AI answer.
                  if (turns.isEmpty) status,
                  if (_speechStatus != null)
                    Semantics(liveRegion: true, child: Text(_speechStatus!)),
                  for (final turn in turns) ...[
                    if (identical(turn, turns.last)) status,
                    Align(
                      alignment: turn.role == 'user'
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 560),
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: turn.role == 'user'
                              ? scheme.primary.withValues(alpha: .14)
                              : scheme.surface,
                          border: Border.all(color: scheme.outlineVariant),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Semantics(
                          container: true,
                          liveRegion:
                              identical(turn, answer) &&
                              context.needsLiveRegion,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                turn.role == 'user'
                                    ? t('你', 'You')
                                    : turn.local
                                    ? t('本機閱讀（非 AI）', 'Local reading (not AI)')
                                    : t('AI 回答', 'AI answer'),
                                style: theme.textTheme.titleSmall,
                              ),
                              if (turn.photoRevision != _chat.photoRevision)
                                Text(
                                  t(
                                    '較早對話（不是目前相片）',
                                    'Earlier context (not current photo)',
                                  ),
                                  style: theme.textTheme.bodySmall,
                                ),
                              const SizedBox(height: 4),
                              SelectableText(
                                turn.text,
                                style: theme.textTheme.bodyLarge,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (busy)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: LinearProgressIndicator(),
                    ),
                ],
              ),
            ),
            // Fixed composer, above the keyboard. Compact icon controls stay
            // at least 48 logical pixels, with VoiceOver labels at every scale.
            Material(
              color: scheme.surface,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!compactKeyboard)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _action(
                            t('拍攝相片', 'Take photo'),
                            Icons.camera_alt_outlined,
                            _available && _reader.supported
                                ? () => _capture(MenuImageSource.camera)
                                : null,
                            key: const ValueKey('chat-camera'),
                            focusNode: _cameraFocus,
                          ),
                          _action(
                            t('從相簿選取相片', 'Choose photo from library'),
                            Icons.photo_library_outlined,
                            _available && _reader.supported
                                ? () => _capture(MenuImageSource.library)
                                : null,
                            key: const ValueKey('chat-library'),
                            focusNode: _libraryFocus,
                          ),
                          _action(
                            _listening
                                ? t('停止語音輸入', 'Finish dictation')
                                : t('語音輸入問題', 'Dictate question'),
                            _listening ? Icons.mic_off : Icons.mic_none,
                            _listening
                                ? () => unawaited(
                                    _chat.finishListening().catchError((_) {}),
                                  )
                                : _available && _reader.supported
                                ? () => _voice()
                                : null,
                            key: const ValueKey('chat-mic'),
                          ),
                          _action(
                            _reading
                                ? t('停止朗讀', 'Stop reading')
                                : _speechTail.isNotEmpty
                                ? t('繼續朗讀', 'Continue reading')
                                : t('重聽最新回答', 'Read latest answer'),
                            _reading
                                ? Icons.stop_circle_outlined
                                : Icons.volume_up_outlined,
                            _reading
                                ? _stopReading
                                : _speechTail.isNotEmpty && !busy
                                ? () => _read(
                                    _speechTail.first,
                                    remaining: _speechTail,
                                  )
                                : answer != null && !busy
                                ? () => _read(answer.text)
                                : null,
                            key: const ValueKey('chat-speech'),
                          ),
                          if (busy)
                            _action(
                              t('取消目前操作', 'Cancel current operation'),
                              Icons.close,
                              _cancel,
                              key: const ValueKey('chat-cancel'),
                            ),
                        ],
                      ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('chat-input'),
                            controller: _input,
                            focusNode: _inputFocus,
                            enabled: !busy,
                            minLines: 1,
                            maxLines: compactKeyboard ? 1 : 2,
                            maxLength: 1200,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _send(),
                            decoration: InputDecoration(
                              labelText: t('輸入問題', 'Question'),
                              counterText: '',
                              border: const OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Semantics(
                          key: const ValueKey('chat-send'),
                          container: true,
                          button: true,
                          label: t('送出', 'Send'),
                          hint: consent,
                          enabled: sendAvailable,
                          onTap: sendAvailable ? _send : null,
                          excludeSemantics: true,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(56, 56),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                            ),
                            onPressed:
                                _available &&
                                    _chat.canSend &&
                                    _input.text.trim().isNotEmpty
                                ? _send
                                : null,
                            child: Text(t('送出', 'Send')),
                          ),
                        ),
                      ],
                    ),
                    // Keep concise disclosure visible when keyboard is closed;
                    // on a short/keyboard-open viewport the Send control still
                    // conveys the disclosure via the adjacent info button.
                    if (!compactKeyboard &&
                        MediaQuery.viewInsetsOf(context).bottom == 0 &&
                        MediaQuery.sizeOf(context).height >= 650 &&
                        MediaQuery.textScalerOf(context).scale(14) <= 19)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(consent, style: theme.textTheme.bodySmall),
                      )
                    else if (!compactKeyboard)
                      Semantics(
                        button: true,
                        label: consent,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                          ),
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              scrollable: true,
                              title: Text(t('送出資料提示', 'Data sent by Send')),
                              content: Text(consent),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx),
                                  child: Text(t('返回', 'Back')),
                                ),
                              ],
                            ),
                          ),
                          child: Text(
                            t(
                              '送出會傳送對話／相片，可能計費',
                              'Send shares chat/photo; may use allowance',
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
