import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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
  final rich = find.descendant(of: matching, matching: find.byType(RichText));
  expect(rich, findsOneWidget);
  final paragraph = t.renderObject<RenderParagraph>(rich);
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

class _DetailLocation extends TestLocation {
  int addressReads = 0;
  Completer<String?>? gate;
  @override
  Future<String?> address(Coordinate coordinate) async {
    addressReads++;
    return gate?.future ?? '九龍測試大廈';
  }
}

void main() {
  for (final config in [
    for (final english in [false, true])
      for (final compact in [false, true])
        for (final large in [false, true])
          for (final reader in [false, true])
            (english: english, compact: compact, large: large, reader: reader),
  ]) {
    testWidgets(
      'G74 familiar role: stationary help and safe fresh instruction en=${config.english} compact=${config.compact} large=${config.large} reader=${config.reader}',
      (t) async {
        final theme = await g15CaptureTheme(t, measureRealLayout: true);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = config.compact
            ? const Size(320, 568)
            : const Size(430, 932);
        t.platformDispatcher.textScaleFactorTestValue = config.large ? 2 : 1;
        addTearDown(t.view.reset);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        final semantics = t.ensureSemantics();
        String label(String zh, String en) => config.english ? en : zh;
        final tag =
            '${config.english ? 'en' : 'zh'}-${config.compact ? '320' : '430'}${config.large ? 'x2' : 'x1'}-${config.reader ? 'ax' : 'voice'}';
        final loc = _DetailLocation(), speaker = RecordingSpeaker();
        final ax = <String>[];
        final platform =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        platform.setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility,
          (message) async {
            if (message is Map && message['type'] == 'announce') {
              ax.add(message['data']['message'] as String);
            }
            return null;
          },
        );
        addTearDown(
          () => platform.setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          ),
        );
        final output = config.reader ? ax : speaker.spoken;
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
                builder: (ctx, child) => MediaQuery(
                  data: MediaQuery.of(ctx).copyWith(
                    accessibleNavigation: config.reader,
                    supportsAnnounce: true,
                    textScaler: TextScaler.linear(config.large ? 2 : 1),
                  ),
                  child: child!,
                ),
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
          expect(output.where((s) => s.contains(recognition)), isEmpty);
          expect(output.where((s) => s.contains(hold)), hasLength(1));
          await t.tap(find.bySemanticsLabel(repeat));
          await t.pumpAndSettle();
          expect(output.last, contains(hold));
          // A repeat must not start GPS again, invent a direction or demand walking.
          expect(loc.starts, 1);
          // First and second fresh walking samples; no movement requested at
          // the earlier stationary wait. The single first sample isn't sufficient.
          seconds = 35;
          loc.events.add(fix(seconds, 4, 0, course: 90, courseAccuracy: 4));
          await t.pumpAndSettle();
          expect(output.last, isNot(contains(recognition)));
          seconds = 38;
          loc.events.add(fix(seconds, 8, 0, course: 90, courseAccuracy: 4));
          await t.pumpAndSettle();
          expect(output.last, contains(recognition));
          final total = label('已錄路線剩餘約', 'of the recorded route remaining');
          expect(
            output.last,
            isNot(contains(total)),
            reason: 'Automatic output should give the current guidance, not trip statistics.',
          );
          final instruction = cue();
          expect(instruction, contains(recognition));
          await captureG15(t, 'g74-familiar-ax-$tag-moving');
          requireVisibleCue(t, instruction);
          final next = label('重聽下一步', 'Repeat next instruction');
          expect(find.bySemanticsLabel(next).hitTestable(), findsOneWidget);
          await t.tap(find.bySemanticsLabel(next));
          await t.pumpAndSettle();
          expect(output.last, contains(instruction));
          expect(output.last, contains(total));
          expect(loc.addressReads, 0, reason: 'No automatic address request.');
          expect(
            find.byKey(const ValueKey('familiar-current-remaining')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('familiar-location-accuracy')),
            findsOneWidget,
          );
          Future<void> requestPosition() async {
            await t.tap(find.byTooltip(label('更多操作', 'More actions')));
            await t.pumpAndSettle();
            final button = find.text(label('目前位置', 'Current location'));
            final sheetScroll = find
                .descendant(
                  of: find.byType(BottomSheet),
                  matching: find.byType(Scrollable),
                )
                .first;
            if (button.evaluate().isEmpty) {
              await t.scrollUntilVisible(button, 110, scrollable: sheetScroll);
            }
            await Scrollable.ensureVisible(t.element(button), alignment: .15);
            await t.pumpAndSettle();
            expect(button.hitTestable(), findsOneWidget);
            await t.tap(button);
            await t.pumpAndSettle();
          }

          await requestPosition();
          expect(loc.addressReads, 1);
          expect(output.last, contains('九龍測試大廈'));
          expect(output.last, contains(label('定位誤差約', 'Location accuracy')));
          expect(output.last, contains(label('路線剩餘約', 'metres remaining')));
          expect(
            find.byKey(const ValueKey('familiar-current-address')),
            findsOneWidget,
          );
          loc.gate = Completer<String?>();
          await requestPosition();
          expect(loc.addressReads, 2);
          // A newer measured fix must invalidate the old address receipt.
          seconds = 41;
          loc.events.add(fix(seconds, 12, 0, course: 90, courseAccuracy: 4));
          await t.pumpAndSettle();
          loc.gate!.complete('過期測試地址');
          await t.pumpAndSettle();
          expect(output.where((w) => w.contains('過期測試地址')), isEmpty);
          expect(
            find.byKey(const ValueKey('familiar-current-address')),
            findsNothing,
          );
          expect(output.last, contains(label('定位已變更', 'Location changed')));
          // Walk the actual recorded corner using independently sampled
          // eastward and northward movement, and reach the endpoint without
          // any mock state or automatic arrival confirmation.
          for (final (x, y, course, sec) in [
            (18.0, 0.0, 90.0, 44),
            (24.0, 0.0, 90.0, 47),
            (28.0, 0.0, 90.0, 49),
            (30.0, 0.0, 90.0, 51),
            (30.0, 5.0, 0.0, 54),
            (30.0, 9.0, 0.0, 56),
            (30.0, 15.0, 0.0, 59),
            (30.0, 20.0, 0.0, 62),
            (30.0, 25.0, 0.0, 65),
            (30.0, 29.0, 0.0, 67),
            (30.0, 30.0, 0.0, 69),
          ]) {
            seconds = sec;
            loc.events.add(
              fix(seconds, x, y, course: course, courseAccuracy: 4),
            );
            await t.pumpAndSettle();
          }
          final arrivalCard = t.widget<GuideStatus>(find.byType(GuideStatus));
          expect(
            arrivalCard.semanticMessage ?? arrivalCard.message,
            contains(label('定位未能分辨入口', 'GPS cannot identify the entrance')),
          );
          if (config.compact && config.large) {
            expect(
              cue(),
              contains(label('定位未能分辨入口', 'GPS cannot identify entrance')),
            );
            expect(
              find.text(
                label('請核對你當日到達嘅位置。', 'Check where the recording ended.'),
              ),
              findsOneWidget,
            );
          }
          requireVisibleCue(t, cue());
          await captureG15(t, 'g75-familiar-near-end-$tag');
          expect(
            find.text(
              label(
                '我已核對終點，結束重行',
                'I have checked the endpoint. Finish replay.',
              ),
            ),
            findsOneWidget,
          );
          if (config.reader) expect(speaker.spoken, isEmpty);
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
          final resume = find.widgetWithText(
            FilledButton,
            label('繼續重行', 'Resume replay'),
          );
          expect(resume, findsOneWidget);
          await t.ensureVisible(resume);
          await t.tap(resume);
          await t.pumpAndSettle();
          // No fresh measurements have been delivered after the pause.
          expect(cue(), isNot(contains(recognition)));
          await captureG15(t, 'g75-familiar-recheck-$tag');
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
