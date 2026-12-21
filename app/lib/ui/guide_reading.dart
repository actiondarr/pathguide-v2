import 'package:flutter/material.dart';

import '../menu/menu_page.dart';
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
      title: Text(t('暫停導航並開啟閱讀？', 'Pause guidance and open reading?')),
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
          child: Text(t('暫停並開啟閱讀', 'Pause and open reading')),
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
              '未能確認相機已停止，閱讀未開啟。請重試。',
              'Camera stop could not be confirmed. Reading was not opened. Retry.',
            ),
          ),
        ),
      );
      onReturn();
    }
    return;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (reading) => MenuPage(
        settings: settings,
        generalReading: true,
        openCameraOnEntry: true,
        onBack: () => Navigator.of(reading).pop(),
      ),
    ),
  );
  if (context.mounted) onReturn();
}
