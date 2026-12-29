import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/chat/chat_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_reading.dart';

void main() {
  testWidgets(
    'reading waits for an acknowledged safe pause and returns to recovery',
    (tester) async {
      var safePause = false;
      var prepared = 0, returned = 0;
      final settings = AppSettings.memory();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openReadingDuringGuidance(
                  context: context,
                  settings: settings,
                  prepare: () async {
                    prepared++;
                    return safePause;
                  },
                  onReturn: () => returned++,
                ),
                child: const Text('Read during trip'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String text) async {
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      await tap('Read during trip');
      await tap('取消');
      expect(prepared, 0);
      await tap('Read during trip');
      await tap('暫停並開啟 AI 助手');
      expect(prepared, 1);
      expect(returned, 1);
      expect(find.byType(ChatPage), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      safePause = true;
      await tap('Read during trip');
      await tap('暫停並開啟 AI 助手');
      expect(prepared, 2);
      expect(find.byType(ChatPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(returned, 2);
      expect(find.text('Read during trip'), findsOneWidget);
    },
  );
}
