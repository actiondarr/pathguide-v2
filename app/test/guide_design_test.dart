import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/ui/app_theme.dart';
import 'package:pathguide/ui/guide_design.dart';

void main() {
  test('specified palette retains strong action and body contrast', () {
    double contrast(Color a, Color b) {
      final tones = [a.computeLuminance(), b.computeLuminance()]..sort();
      return (tones.last + .05) / (tones.first + .05);
    }

    expect(AppColors.background, const Color(0xFF071421));
    for (final tone in GuideTone.values) {
      expect(contrast(tone.background, tone.foreground), greaterThan(4.5));
    }
    expect(contrast(AppColors.text, AppColors.background), greaterThan(7));
  });

  for (final profile in [
    (const Size(320, 568), 2.0, '重聽上次確認位置'),
    (const Size(430, 932), 1.0, 'Repeat the last confirmed position'),
  ]) {
    testWidgets('labeled controls stay usable at ${profile.$1}', (
      tester,
    ) async {
      final (size, factor, label) = profile;
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final handle = tester.ensureSemantics();

      var presses = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(factor),
              ),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const GuideStatus(
                    message: 'Checking position',
                    icon: Icons.location_searching,
                  ),
                  GuideActionGrid(
                    children: [
                      GuideRoundAction(
                        icon: Icons.replay,
                        label: label,
                        onPressed: () => presses++,
                        size: GuideActionSize.camera,
                      ),
                      const GuideRoundAction(
                        icon: Icons.warning,
                        label: 'Unavailable',
                        onPressed: null,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final action = find.byTooltip(label);
      expect(tester.getSize(action).shortestSide, greaterThanOrEqualTo(48));
      expect(find.bySemanticsLabel(label), findsOneWidget);
      await tester.tap(action);
      expect(presses, 1);
      expect(tester.takeException(), isNull);
      handle.dispose();
    });
  }

  for (final large in [false, true]) {
    testWidgets('camera retains direct controls with large text = $large', (
      tester,
    ) async {
      final size = large ? const Size(320, 568) : const Size(430, 932);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final handle = tester.ensureSemantics();

      GuideRoundAction action(String label) => GuideRoundAction(
        icon: Icons.help_outline,
        label: label,
        onPressed: () {},
        size: GuideActionSize.camera,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(large ? 2 : 1),
              ),
              child: GuideCameraStage(
                preview: const ColoredBox(color: Colors.black),
                title: const Text('戶外導航'),
                guidance: const GuideStatus(
                  message: '先停低，正重新定位',
                  icon: Icons.location_searching,
                ),
                end: action('結束'),
                help: action('求助'),
                question: action('問一下'),
                scene: action('場景描述'),
                repeat: action('重聽'),
                pause: action('暫停'),
                more: action('更多'),
              ),
            ),
          ),
        ),
      );
      expect(find.bySemanticsLabel('場景描述'), findsOneWidget);
      final traversal = tester.semantics
          .simulatedAccessibilityTraversal()
          .map((node) => node.getSemanticsData().label)
          .toList();
      expect(
        traversal,
        containsAllInOrder([
          '戶外導航',
          if (large) ...['求助', '結束'],
          '先停低，正重新定位',
          if (!large) ...['重聽', '暫停'],
          '問一下',
          '場景描述',
          if (large) ...['重聽', '暫停'],
          '更多',
          if (!large) ...['求助', '結束'],
        ]),
      );

      final question = find.byTooltip('問一下');
      if (large) await tester.ensureVisible(question);
      expect(question.hitTestable(), findsOneWidget);
      if (!large) {
        expect(tester.getCenter(question).dy, inInclusiveRange(540, 700));
        expect(
          tester.getCenter(question).dy,
          lessThan(tester.getCenter(find.byTooltip('暫停')).dy),
        );
      }
      expect(tester.takeException(), isNull);
      handle.dispose();
    });
  }

  testWidgets('shortcut bar exposes only three prepared entries and more', (
    tester,
  ) async {
    var showMore = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GuideShortcutBar(
            title: '常用及最近目的地',
            moreLabel: '更多目的地',
            onMore: () => showMore = true,
            items: const [Text('第一'), Text('第二'), Text('第三'), Text('第四')],
          ),
        ),
      ),
    );
    expect(find.text('第一'), findsOneWidget);
    expect(find.text('第三'), findsOneWidget);
    expect(find.text('第四'), findsNothing);
    await tester.tap(find.text('更多目的地'));
    expect(showMore, isTrue);
  });
}
