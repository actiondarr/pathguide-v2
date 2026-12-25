import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/ui/app_theme.dart';
import 'package:pathguide/ui/guide_design.dart';

import 'support/g15_capture.dart';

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
                question: action('問目前畫面'),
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
          '先停低，正重新定位',
          '重聽',
          '暫停',
          '問目前畫面',
          '場景描述',
          '更多',
          '求助',
          '結束',
        ]),
      );

      final question = find.byTooltip('問目前畫面');
      for (final label in ['結束', '求助', '重聽', '暫停', '問目前畫面', '場景描述', '更多']) {
        final control = find.byTooltip(label);
        expect(control.hitTestable(), findsOneWidget);
        expect(tester.getSize(control).shortestSide, greaterThanOrEqualTo(48));
      }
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

  for (final compact in [false, true]) {
    for (final english in [false, true]) {
      for (final withFeedback in [false, true]) {
        testWidgets(
          'all fixed camera controls initially hit-testable: compact=$compact english=$english feedback=$withFeedback',
          (tester) async {
            final theme = await g15CaptureTheme(tester) ?? buildAppTheme();
            final size = compact ? const Size(320, 568) : const Size(430, 932);
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = size;
            addTearDown(tester.view.reset);
            final handle = tester.ensureSemantics();
            String t(String zh, String en) => english ? en : zh;
            final labels = [
              t('確認入口並結束', 'Confirm entrance and end'),
              t('暫停導航並求助', 'Pause guidance and get help'),
              t('重聽下一步', 'Repeat next instruction'),
              t('重新定位並繼續', 'Recheck position and resume'),
              t('問目前畫面', 'Ask about the view'),
              t('場景描述', 'Scene descriptions'),
              t('更多操作', 'More actions'),
            ];
            final pressed = <String>[];
            GuideRoundAction action(
              int index,
              GuideActionSize size,
              IconData icon, {
              String? visible,
              GuideTone tone = GuideTone.blue,
            }) => GuideRoundAction(
              icon: icon,
              label: labels[index],
              visibleLabel: visible,
              size: size,
              tone: tone,
              boldLabel: true,
              onPressed: () => pressed.add(labels[index]),
            );
            final manual = t('我已到達入口', 'I am at the entrance');
            final feedback = t('記錄回饋', 'Record feedback');
            final longStatus = List.filled(
              10,
              t(
                '正重新核對位置及面向，請勿繼續行走。',
                'Checking position and facing. Please stop walking.',
              ),
            ).join(' ');
            await tester.pumpWidget(
              MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: theme,
                home: Scaffold(
                  body: MediaQuery(
                    data: MediaQueryData(
                      size: size,
                      textScaler: TextScaler.linear(compact ? 2 : 1),
                      padding: const EdgeInsets.only(top: 24, bottom: 20),
                    ),
                    child: GuideCameraStage(
                      navigationStyle: true,
                      preview: const ColoredBox(color: Color(0xff203d46)),
                      title: GuideRouteHeading(
                        title: t('戶外導航', 'Outdoor guidance'),
                        destination: List.filled(
                          3,
                          t(
                            '測試商場三樓目的地',
                            'Recorded destination in shopping mall',
                          ),
                        ).join(' · '),
                      ),
                      guidance: Column(
                        children: [
                          GuideStatus(
                            message: longStatus,
                            icon: Icons.location_searching,
                            navigationCard: true,
                          ),
                          OutlinedButton(
                            onPressed: () => pressed.add(manual),
                            child: Text(manual),
                          ),
                          Text(longStatus),
                        ],
                      ),
                      statusRibbon: Text(longStatus),
                      feedback: withFeedback
                          ? OutlinedButton.icon(
                              onPressed: () => pressed.add(feedback),
                              icon: const Icon(Icons.flag_outlined),
                              label: Text(feedback),
                            )
                          : null,
                      end: action(
                        0,
                        GuideActionSize.compact,
                        Icons.close,
                        tone: GuideTone.secondary,
                      ),
                      help: action(
                        1,
                        GuideActionSize.compact,
                        Icons.phone,
                        visible: 'SOS',
                        tone: GuideTone.help,
                      ),
                      repeat: action(
                        2,
                        GuideActionSize.primary,
                        Icons.volume_up,
                      ),
                      pause: action(
                        3,
                        GuideActionSize.primary,
                        Icons.my_location,
                        tone: GuideTone.yellow,
                      ),
                      question: action(4, GuideActionSize.camera, Icons.mic),
                      scene: action(
                        5,
                        GuideActionSize.camera,
                        Icons.center_focus_strong,
                        tone: GuideTone.green,
                      ),
                      more: action(
                        6,
                        GuideActionSize.primary,
                        Icons.more_horiz,
                        tone: GuideTone.guideMore,
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            final bounds = Rect.fromLTRB(0, 24, size.width, size.height - 20);
            final rects = <String, Rect>{};
            for (final label in labels) {
              final finder = find.byTooltip(label);
              expect(finder.hitTestable(), findsOneWidget, reason: label);
              expect(
                tester.getSize(finder).shortestSide,
                greaterThanOrEqualTo(48),
              );
              expect(find.bySemanticsLabel(label), findsOneWidget);
              final rect = tester.getRect(finder);
              expect(bounds.contains(rect.center), isTrue);
              rects[label] = rect;
            }
            for (var i = 0; i < labels.length; i++) {
              for (var j = i + 1; j < labels.length; j++) {
                expect(rects[labels[i]]!.overlaps(rects[labels[j]]!), isFalse);
              }
            }
            await captureG15(
              tester,
              'u1-controls-${compact ? "compact" : "normal"}-${english ? "en" : "zh"}-${withFeedback ? "feedback" : "no-feedback"}',
            );
            final info = find.byKey(const ValueKey('guide-camera-scroll'));
            await tester.ensureVisible(find.text(manual));
            await tester.pumpAndSettle();
            expect(find.text(manual).hitTestable(), findsOneWidget);
            await tester.tap(find.text(manual));
            expect(pressed, contains(manual));
            if (withFeedback) {
              await tester.ensureVisible(find.text(feedback));
              await tester.pumpAndSettle();
              expect(find.text(feedback).hitTestable(), findsOneWidget);
            }
            await tester.drag(info, const Offset(0, -160));
            await tester.pumpAndSettle();
            for (final label in labels) {
              final finder = find.byTooltip(label);
              expect(finder.hitTestable(), findsOneWidget);
              expect(tester.getRect(finder), rects[label]);
              await tester.tap(finder);
            }
            expect(pressed, containsAll(labels));
            expect(tester.takeException(), isNull);
            handle.dispose();
          },
        );
      }
    }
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
