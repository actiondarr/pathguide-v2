import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../platform/ai_callable.dart';
import '../secure_id.dart';
import 'chat_controller.dart';

String? readingChatAccount() =>
    Firebase.apps.isEmpty ? null : FirebaseAuth.instance.currentUser?.uid;

/// Shared strict payload builder; only a bounded user/assistant history and
/// the current provider JPEG are included (never local OCR or local JPEG).
Map<String, Object?> readingChatPayload(
  List<ChatTurn> messages,
  Uint8List? jpeg,
) {
  if (messages.isEmpty ||
      messages.length.isEven ||
      messages.length > ChatController.maxContextTurns ||
      messages.indexed.any(
        (item) =>
            item.$2.local ||
            item.$2.role != (item.$1.isEven ? 'user' : 'assistant') ||
            item.$2.text.trim().isEmpty ||
            item.$2.text.length > ChatController.maxTextChars ||
            RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]').hasMatch(item.$2.text),
      ) ||
      messages.fold<int>(0, (n, m) => n + utf8.encode(m.text).length) >
          ChatController.maxContextBytes ||
      (jpeg != null && (jpeg.isEmpty || jpeg.length > 512 * 1024))) {
    throw const FormatException('Invalid chat input');
  }
  return {
    'schemaVersion': 1,
    'consent': true,
    'messages': [
      for (final m in messages) {'role': m.role, 'text': m.text},
    ],
    if (jpeg != null)
      'image': {'mimeType': 'image/jpeg', 'jpegBase64': base64Encode(jpeg)},
  };
}

/// Only the explicitly submitted bounded conversation is sent to the new
/// callable. No provider endpoint, model name or secret is accepted locally.
Future<String> firebaseReadingChat(
  List<ChatTurn> messages,
  Uint8List? jpeg,
  bool Function() current,
) async {
  final body = readingChatPayload(messages, jpeg);
  final requestId = newSecureId();
  final response = await callFirebaseAi(
    enabled: const bool.fromEnvironment('READING_AI_ENABLED'),
    name: 'readingChat',
    timeout: const Duration(seconds: 85),
    requestId: requestId,
    isCurrent: current,
    payload: () => body,
  );
  final answer = response['answer'];
  if (response.length != 2 ||
      answer is! String ||
      answer.trim().isEmpty ||
      answer.length > ChatController.maxTextChars) {
    throw const FormatException('Invalid chat response');
  }
  return answer;
}
