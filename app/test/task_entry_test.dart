import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/main.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';

void main() {
  testWidgets(
    'home has only three round task controls and keeps settings in the header',
    (t) async {
      await t.pumpWidget(PathGuideApp(settings: AppSettings.memory()));
      await t.pumpAndSettle();
      expect(find.byType(GuideRoundAction), findsNWidgets(3));
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.byTooltip('設定與使用教學'), findsOneWidget);
      for (final title in ['即時物件辨識', '路線導航', 'AI智能助手']) {
        expect(find.text(title), findsOneWidget);
        expect(
          t.getSemantics(find.text(title)).flagsCollection.isButton,
          isTrue,
        );
      }
      expect(find.text('AI智能助手：從相簿選相'), findsNothing);
      expect(find.text('室內路線工具（試驗）'), findsNothing);
      expect(find.text('首頁'), findsNothing);
      expect(find.text('描述前方'), findsNothing);
      await t.tap(find.byTooltip('設定與使用教學'));
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-object-speech')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings-walking-recognition')),
        findsOneWidget,
      );
      await t.scrollUntilVisible(find.text('開發測試'), 180);
      expect(find.text('開發測試'), findsOneWidget);
      expect(find.text('未來功能'), findsNothing);
      expect(find.text('模型與下載'), findsNothing);
      final developerButton = find.ancestor(
        of: find.text('開發測試'),
        matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
      );
      await t.ensureVisible(developerButton);
      await t.pumpAndSettle();
      for (var i = 0; i < 5 && developerButton.hitTestable().evaluate().isEmpty; i++) {
        await t.drag(find.byKey(const ValueKey('settings-page')), const Offset(0, -140));
        await t.pumpAndSettle();
      }
      expect(developerButton.hitTestable(), findsOneWidget);
      await t.tap(developerButton);
      await t.pumpAndSettle();
      expect(find.text('錄路相機試驗'), findsOneWidget);
      expect(find.text('只檢查預覽及取相；相片暫存此頁，不會保存路線或提供導航。'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'settings switches affect the real speech and navigation preferences',
    (t) async {
      final settings = AppSettings.memory();
      await t.pumpWidget(PathGuideApp(settings: settings));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('設定與使用教學'));
      await t.pumpAndSettle();
      expect(settings.objectSpeech, isTrue);
      expect(settings.navigationRecognition, isTrue);
      for (final key in [
        'settings-object-speech',
        'settings-walking-recognition',
      ]) {
        final target = find.byKey(ValueKey(key));
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pumpAndSettle();
      }
      expect(settings.objectSpeech, isFalse);
      expect(settings.navigationRecognition, isFalse);
    },
  );

  testWidgets('reading opens directly even on first use', (t) async {
    await t.pumpWidget(PathGuideApp(settings: AppSettings.memory()));
    await t.pumpAndSettle();
    await t.tap(find.text('AI智能助手'));
    await t.pumpAndSettle();
    expect(find.text('開始前'), findsNothing);
    expect(find.text('AI智能助手'), findsOneWidget);
    await t.tap(find.byTooltip('返回'));
    await t.pumpAndSettle();
    await t.tap(find.text('AI智能助手'));
    await t.pumpAndSettle();
    expect(find.text('開始前'), findsNothing);
    expect(find.text('AI智能助手'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  for (final language in AppLanguage.values) {
    testWidgets(
      '${language.name}: task help remains usable at double text size',
      (t) async {
        t.view.physicalSize = const Size(320, 568);
        t.view.devicePixelRatio = 1;
        t.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await t.pumpWidget(
          PathGuideApp(settings: AppSettings.memory(language: language)),
        );
        await t.pumpAndSettle();
        final task = find.text(
          language == AppLanguage.chinese
              ? '即時物件辨識'
              : 'Live object recognition',
        );
        await t.scrollUntilVisible(task, 150);
        await t.ensureVisible(
          find.ancestor(of: task, matching: find.byType(GuideRoundAction)),
        );
        await t.pumpAndSettle();
        await t.tap(task);
        await t.pumpAndSettle();
        expect(
          find.text(
            language == AppLanguage.chinese ? '開始前' : 'Before you start',
          ),
          findsOneWidget,
        );
        final back = find.text(language == AppLanguage.chinese ? '返回' : 'Back');
        await t.ensureVisible(back);
        await t.tap(back);
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('task-home')), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
