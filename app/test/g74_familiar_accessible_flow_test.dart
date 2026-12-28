import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/outdoor_routes/outdoor_replay_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';

import 'outdoor_route_fixtures.dart';
import 'outdoor_route_page_test.dart'
    show TestStore, TestLocation, RecordingSpeaker;
import 'support/g15_capture.dart';

// Assert the whole main instruction (not just that it exists in the widget
// tree). The rectangle of each text line must fall inside the real scroll
// viewport; secondary hints are permitted to scroll.
void requireVisibleCue(WidgetTester t, String cue) {
  final card = find.byType(GuideStatus);
  final matching = find.descendant(of: card, matching: find.text(cue));
  expect(matching, findsOneWidget);
  final paragraph = t.renderObject<RenderParagraph>(matching);
  final viewport = t.getRect(find.byKey(const ValueKey('guide-camera-scroll')));
  final screen = Offset.zero & t.view.physicalSize / t.view.devicePixelRatio;
  final visible = viewport.intersect(screen).inflate(.5);
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: cue.length),
  );
  expect(paragraph.didExceedMaxLines, isFalse);
  expect(boxes, isNotEmpty);
  for (final box in boxes) {
    final rect = Rect.fromPoints(
      paragraph.localToGlobal(box.toRect().topLeft),
      paragraph.localToGlobal(box.toRect().bottomRight),
    );
    expect(
      visible.contains(rect.topLeft) && visible.contains(rect.bottomRight),
      isTrue,
      reason:
          'The full instruction must be readable without scrolling: $cue; $rect outside $visible',
    );
  }
}

void main() {
  for (final config in [
    (english: true, compact: false),
    (english: true, compact: true),
    (english: false, compact: true),
  ]) {
    testWidgets(
      'G74 familiar role: stationary help and safe fresh instruction en=${config.english} compact=${config.compact}',
      (t) async {
        final theme = await g15CaptureTheme(t, measureRealLayout: true);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = config.compact
            ? const Size(320, 568)
            : const Size(430, 932);
        t.platformDispatcher.textScaleFactorTestValue = config.compact ? 2 : 1;
        addTearDown(t.view.reset);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        final semantics = t.ensureSemantics();
        String label(String zh, String en) => config.english ? en : zh;
        final tag = config.english
            ? (config.compact ? 'en-2x' : 'en')
            : 'zh-2x';
        final loc = TestLocation(), speaker = RecordingSpeaker();
        final store = TestStore()..writes = 1;
        final snapshot = await store.save(
          'fixture',
          label('熟悉測試', 'Familiar route'),
          cornerRoute(),
        );
        final settings = AppSettings.memory();
        await settings.setLanguage(
          config.english ? AppLanguage.english : AppLanguage.chinese,
        );
        await settings.setNavigationRecognition(false);
        var seconds = 0;
        String cue() => t.widget<GuideStatus>(find.byType(GuideStatus)).message;
        final hold = label(
          '暫時未能確認行進方向。請保持原位，可以求助。',
          'Direction unconfirmed. Stay still. Ask for help.',
        );
        final recognition = label('已對上實錄軌跡', 'Matched the recorded track');
        final help = label('暫停導航並求助', 'Pause guidance and get help');
        final repeat = label('重聽目前狀態', 'Repeat current status');
        Future<void> step() async {
          loc.events.add(fix(seconds, 0, 0, speed: 0));
          await t.pump(const Duration(seconds: 1));
          await t.pumpAndSettle();
        }

        try {
          await t.pumpWidget(
            AppLanguageScope(
              language: settings.language,
              child: MaterialApp(
                theme: theme,
                debugShowCheckedModeBanner: false,
                home: OutdoorReplayPage(
                  snapshot: snapshot,
                  settings: settings,
                  location: loc,
                  speaker: speaker,
                  clock: () => elapsed(seconds),
                  wallClock: () => at(seconds),
                  startImmediately: true,
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          for (seconds = 1; seconds <= 32; seconds++) {
            await step();
          }
          expect(cue(), hold);
          await captureG15(t, 'g74-familiar-ax-$tag-help');
          requireVisibleCue(t, hold);
          final helpButton = find.byKey(const ValueKey('navigation-help'));
          expect(helpButton.hitTestable(), findsOneWidget);
          final helpSemantics = t.getSemantics(helpButton).getSemanticsData();
          expect(
            [
              helpSemantics.label,
              helpSemantics.tooltip,
            ].any((s) => s.contains(help)),
            isTrue,
          );
          expect(helpSemantics.hasAction(SemanticsAction.tap), isTrue);
          expect(find.bySemanticsLabel(repeat).hitTestable(), findsOneWidget);
          expect(speaker.spoken.where((s) => s.contains(recognition)), isEmpty);
          expect(speaker.spoken.where((s) => s.contains(hold)), hasLength(1));
          await t.tap(find.bySemanticsLabel(repeat));
          await t.pumpAndSettle();
          expect(speaker.spoken.last, contains(hold));
          // A repeat must not start GPS again, invent a direction or demand walking.
          expect(loc.starts, 1);
          // First and second fresh walking samples; no movement requested at
          // the earlier stationary wait. The single first sample isn't sufficient.
          seconds = 35;
          loc.events.add(fix(seconds, 4, 0, course: 90, courseAccuracy: 4));
          await t.pumpAndSettle();
          expect(speaker.spoken.last, isNot(contains(recognition)));
          seconds = 38;
          loc.events.add(fix(seconds, 8, 0, course: 90, courseAccuracy: 4));
          await t.pumpAndSettle();
          expect(speaker.spoken.last, contains(recognition));
          final instruction = cue();
          expect(instruction, contains(recognition));
          await captureG15(t, 'g74-familiar-ax-$tag-moving');
          requireVisibleCue(t, instruction);
          final next = label('重聽下一步', 'Repeat next instruction');
          expect(find.bySemanticsLabel(next).hitTestable(), findsOneWidget);
          await t.tap(find.bySemanticsLabel(next));
          await t.pumpAndSettle();
          expect(speaker.spoken.last, contains(instruction));
          // Actual help entry, not just a finder: no contact call, no resume
          // automatically when the dialog is closed.
          await t.tap(helpButton);
          await t.pumpAndSettle();
          expect(
            find.text(label('求助，導航已暫停', 'Get help. Guidance paused.')),
            findsOneWidget,
          );
          await captureG15(t, 'g74-familiar-ax-$tag-dialog');
          final close = find.text(label('關閉求助', 'Close help'));
          expect(close.hitTestable(), findsOneWidget);
          await t.tap(close);
          await t.pumpAndSettle();
          expect(
            find.text(label('繼續重行', 'Resume replay')),
            findsAtLeastNWidgets(1),
          );
          expect(t.takeException(), isNull);
        } finally {
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
          await loc.events.close();
          semantics.dispose();
        }
      },
    );
  }
}
