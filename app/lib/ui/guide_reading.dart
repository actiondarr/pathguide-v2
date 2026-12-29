import 'package:flutter/material.dart';

import '../chat/chat_page.dart';
import '../settings/app_settings.dart';

/// The route remains below reading, but must first stop speech, location and
/// camera. Popping reading never reuses the last navigation direction.
Future<void> openReadingDuringGuidance({
  required BuildContext context,
  required AppSettings settings,
  required Future<bool> Function() prepare,
  required VoidCallback onReturn,
}) async {
  String t(String zh, String en) =>
      settings.language == AppLanguage.english ? en : zh;
  final proceed = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(t('暫停導航並開啟 AI 助手？', 'Pause guidance and open AI Assistant?')),
      content: Text(
        t(
          '請先停低。目的地會保留。返回後要重新定位，先可以繼續。',
          'Stop walking first. Your destination is kept. Recheck your position before resuming.',
        ),
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(dialog, false),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(t('暫停並開啟 AI 助手', 'Pause and open AI Assistant')),
        ),
      ],
    ),
  );
  if (proceed != true || !context.mounted) return;
  if (!await prepare()) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            t(
              '未能確認相機已停止，AI 助手未開啟。請重試。',
              'Camera stop could not be confirmed. AI Assistant was not opened. Retry.',
            ),
          ),
        ),
      );
      onReturn();
    }
    return;
  }
  if (!context.mounted) return;
  await openAssistantChat(context, settings);
  if (context.mounted) onReturn();
}

Future<void> openAssistantChat(
  BuildContext context,
  AppSettings settings,
) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (reading) => ChatPage(
        settings: settings,
        onBack: () => Navigator.of(reading).pop(),
      ),
    ),
  );
}
