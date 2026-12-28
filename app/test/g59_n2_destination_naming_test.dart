import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/tts/announcer.dart';
import 'package:pathguide/ui/task_introduction.dart';

import 'navigation_test.dart' show MemoryStore, Services, SilentSpeech, place;
import 'support/g15_capture.dart';

void main() {
  for (final language in AppLanguage.values) {
    for (final (compact, large, reader) in [
      for (final compact in [false, true])
        for (final large in [false, true])
          for (final reader in [false, true]) (compact, large, reader),
    ]) {
      testWidgets(
        'N2 actual map goal field and category ($language/$compact/$large/$reader)',
        (t) async {
          final en = language == AppLanguage.english;
          String l(String zh, String english) => en ? english : zh;
          final theme = await g15CaptureTheme(t);
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = compact
              ? const Size(320, 568)
              : const Size(430, 932);
          addTearDown(t.view.reset);
          t.platformDispatcher.textScaleFactorTestValue = large ? 2 : 1;
          t.platformDispatcher.accessibilityFeaturesTestValue =
              FakeAccessibilityFeatures(
                accessibleNavigation: reader,
                supportsAnnounce: reader,
              );
          addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          final semantics = t.ensureSemantics();
          final services = Services();
          final nav = NavigationController(
            searchService: services,
            routeService: services,
            location: services,
            store: MemoryStore(),
            clock: () => services.now,
          );
          final settings = AppSettings.memory(language: language);
          await t.pumpWidget(
            AppLanguageScope(
              language: language,
              child: MaterialApp(
                theme: theme,
                home: Scaffold(
                  body: NavigationPage(
                    settings: settings,
                    controller: nav,
                    speech: SilentSpeech(),
                    speaker: NullSpeaker(),
                    mapBuilder: (_, _) => const Text('Synthetic map preview'),
                    onBack: () {},
                    onRecordedRoutes: () {},
                  ),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          expect(find.text(l('搜尋目的地', 'Search Destination')), findsOneWidget);
          expect(
            find.text(l('搜尋步行目的地', 'Search for a walking destination')),
            findsNothing,
          );
          expect(services.starts, 0);
          expect(services.calculations, 0);
          final field = find.byType(TextField);
          Future<void> visible(Finder f) async {
            if (f.evaluate().isEmpty) {
              await t.scrollUntilVisible(
                f,
                100,
                scrollable: find.byType(Scrollable).first,
              );
            }
            await t.ensureVisible(f);
            await t.pumpAndSettle();
            expect(f.hitTestable(), findsOneWidget);
          }

          await visible(field);
          expect(
            t.widget<TextField>(field).decoration!.labelText,
            l('輸入地點或已錄店舖', 'Enter a place or recorded shop'),
          );
          final editor = find.byType(EditableText);
          final expectedLabel = l(
            '輸入地點或已錄店舖',
            'Enter a place or recorded shop',
          );
          final fieldSemantics = t.getSemantics(editor).getSemanticsData();
          expect(fieldSemantics.label, contains(expectedLabel));
          expect(fieldSemantics.flagsCollection.isTextField, isTrue);
          expect(fieldSemantics.hasAction(SemanticsAction.tap), isTrue);
          final fieldNode = find.semantics.byPredicate(
            (node) =>
                node.getSemanticsData().flagsCollection.isTextField &&
                node.label.contains(expectedLabel),
          );
          expect(fieldNode, findsOneWidget);
          await captureG15(
            t,
            'g59-n2-input-${language.name}-$compact-$large-$reader',
          );
          t.semantics.tap(fieldNode);
          await t.pumpAndSettle();
          expect(t.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
          expect(
            fieldNode.evaluate().single.getSemanticsData().hasAction(
              SemanticsAction.setText,
            ),
            isTrue,
          );
          t.semantics.performAction(
            fieldNode,
            SemanticsAction.setText,
            args: 'fixture',
          );
          await t.pumpAndSettle();
          expect(t.widget<TextField>(field).controller!.text, 'fixture');
          expect(t.getSemantics(editor).value, 'fixture');
          final search = find.widgetWithText(FilledButton, l('搜尋', 'Search'));
          await visible(search);
          await t.tap(search);
          await t.pumpAndSettle();
          final category = find.text(
            l('地圖地點 · 戶外步行', 'Map places · Outdoor walking'),
          );
          await visible(category);
          expect(services.starts, 0);
          expect(services.calculations, 0);
          final result = find.text(place().name);
          await visible(result);
          await captureG15(
            t,
            'g59-n2-map-category-${language.name}-$compact-$large-$reader',
          );
          await t.tap(result);
          await t.pumpAndSettle();
          expect(nav.state, NavigationState.preview);
          expect(services.calculations, 1);
          expect(services.starts, 0);
          final start = find.byKey(const ValueKey('outdoor-preview-start'));
          expect(start.hitTestable(), findsOneWidget);
          expect(find.text(l('開始導航', 'Start navigation')), findsOneWidget);
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
          await t.pump();
          await services.stream.close();
          semantics.dispose();
        },
      );
    }
  }

  testWidgets('N2 first use English guide describes actual fixed labels', (
    t,
  ) async {
    await t.pumpWidget(
      AppLanguageScope(
        language: AppLanguage.english,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    showTaskIntroduction(context, AppTask.navigation),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    // Host platform is not iOS unless overridden; the cross-platform
    // fallback must still use the exact current goal name.
    expect(find.textContaining('Search Destination'), findsWidgets);
    expect(find.textContaining('Choose Search destination'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
}
