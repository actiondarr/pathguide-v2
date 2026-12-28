import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/l10n/navigation_text.dart';
import 'package:pathguide/navigation/route_progress.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';

import 'navigation_test.dart' as gps;
import 'support/g15_capture.dart';

final _epoch = DateTime.utc(2030);

class _RouteService extends gps.Services {
  _RouteService(this.path);
  final WalkingRoute path;
  int addressReads = 0;
  @override
  Future<String?> address(Coordinate coordinate) async {
    addressReads++;
    return '九龍測試大廈';
  }

  @override
  Future<WalkingRoute> calculate(Coordinate origin, Place destination) async {
    calculations++;
    return path;
  }
}

WalkingRoute _realLeft() => WalkingRoute(
  provider: MapProvider.apple,
  id: 'real-left',
  polyline: [gps.point(0), gps.point(100), gps.point(100, 100)],
  steps: [
    RouteStep(instructions: '沿測試街前進', polyline: [gps.point(0), gps.point(100)]),
    RouteStep(
      instructions: '左轉進入測試路',
      polyline: [gps.point(100), gps.point(100, 100)],
    ),
  ],
  distance: 200,
  duration: 180,
);

class _Harness {
  _Harness(this.t, this.service, this.cfg);
  late final readerMode = ValueNotifier<bool>(cfg.reader);
  late AppSettings settings;
  final WidgetTester t;
  final _RouteService service;
  final ({bool english, bool large, bool reader, bool announce}) cfg;
  late final nav = NavigationController(
    searchService: service,
    routeService: service,
    location: service,
    store: gps.MemoryStore(),
    clock: () => service.now,
    wallClock: () => _epoch.add(service.now),
  );
  final words = <String>[], ax = <String>[];
  List<String> previewAnnouncements = const [];
  final platform =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final voice = gps.RecordingNavigationSpeaker();
  final nativeCalls = <MethodCall>[];
  Completer<void>? nativeDelay;
  bool delayNextRate = false, delayNextAudio = false;
  bool delayNextStop = false;
  int rejectTurns = 0;
  final refused = <String>[];
  AppLanguage get lang =>
      cfg.english ? AppLanguage.english : AppLanguage.chinese;
  String get card => t.widget<GuideStatus>(find.byType(GuideStatus)).message;

  Future<void> open({
    bool methodChannelVoice = false,
    bool measureRealLayout = false,
  }) async {
    final theme = await g15CaptureTheme(
      t,
      measureRealLayout: measureRealLayout,
    );
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = cfg.large
        ? const Size(320, 568)
        : const Size(430, 932);
    addTearDown(t.view.reset);
    platform.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (msg) async {
        if (msg is Map && msg['type'] == 'announce') {
          ax.add(msg['data']['message'] as String);
        }
        return null;
      },
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() {
      platform.setMockDecodedMessageHandler<dynamic>(
        SystemChannels.accessibility,
        null,
      );
      platform.setMockMethodCallHandler(
        const MethodChannel('flutter_tts'),
        null,
      );
      debugDefaultTargetPlatformOverride = null;
    });
    if (methodChannelVoice) {
      platform.setMockMethodCallHandler(const MethodChannel('flutter_tts'), (
        c,
      ) async {
        nativeCalls.add(c);
        if ((c.method == 'setSpeechRate' && delayNextRate) ||
            (c.method == 'setSharedInstance' && delayNextAudio) ||
            (c.method == 'stop' && delayNextStop)) {
          delayNextRate = false;
          delayNextAudio = false;
          delayNextStop = false;
          await (nativeDelay = Completer<void>()).future;
        }
        if (c.method == 'getLanguages') return ['zh-HK', 'en-US'];
        if (c.method == 'speak') {
          final utterance = c.arguments as String;
          if (utterance.contains('左轉進入測試路') && rejectTurns > 0) {
            rejectTurns--;
            refused.add(utterance);
            return 0;
          }
          words.add(utterance);
          scheduleMicrotask(() {
            platform.handlePlatformMessage(
              'flutter_tts',
              const StandardMethodCodec().encodeMethodCall(
                const MethodCall('speak.onComplete'),
              ),
              (_) {},
            );
          });
        }
        return 1;
      });
    }
    settings = AppSettings.memory(language: lang);
    await settings.setNavigationRecognition(false);
    await t.pumpWidget(
      AppLanguageScope(
        language: lang,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          builder: (ctx, child) => ValueListenableBuilder<bool>(
            valueListenable: readerMode,
            child: child,
            builder: (ctx, reader, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(
                textScaler: TextScaler.linear(cfg.large ? 2 : 1),
                accessibleNavigation: reader,
                supportsAnnounce: cfg.announce,
              ),
              child: child!,
            ),
          ),
          home: Scaffold(
            body: NavigationPage(
              settings: settings,
              controller: nav,
              speech: gps.SilentSpeech(),
              speaker: methodChannelVoice ? null : voice,
              mapBuilder: (_, _) => const SizedBox(),
            ),
          ),
        ),
      ),
    );
    final place = Place(
      provider: MapProvider.apple,
      id: 'destination-test',
      name: '測試目的地',
      address: '香港測試位置',
      coordinate: service.path.polyline.last,
    );
    await nav.select(place);
    await t.pumpAndSettle();
    Future<void> revealPreview(Finder target, {double delta = 110}) async {
      if (target.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          target,
          delta,
          scrollable: find.byType(Scrollable).first,
        );
      }
      // The fixed Start action covers the lower edge of the scroll area.
      // Align the tile above this action instead of tapping an obscured row.
      await Scrollable.ensureVisible(t.element(target), alignment: .15);
      await t.pumpAndSettle();
      expect(target.hitTestable(), findsOneWidget);
    }

    final details = find.text(cfg.english ? 'Route details' : '路線詳情');
    await revealPreview(details);
    await t.tap(details);
    await t.pumpAndSettle();
    final previewTurn = find.text(
      cfg.english ? 'Turn left onto 測試路' : '左轉進入測試路',
    );
    await revealPreview(previewTurn);
    expect(previewTurn, findsOneWidget);
    await revealPreview(details, delta: -110);
    await t.tap(details);
    await t.pumpAndSettle();
    // Do not introduce a changed recording or name at selection.
    expect(service.path.steps[1].instructions, '左轉進入測試路');
    debugPrint(
      'G75 before Start: expansion/control accessibility messages: $ax',
    );
    final start = find.byKey(const ValueKey('outdoor-preview-start'));
    if (start.evaluate().isEmpty) {
      await t.scrollUntilVisible(
        start,
        -110,
        scrollable: find.byType(Scrollable).first,
      );
    } else {
      await t.ensureVisible(start);
    }
    previewAnnouncements = List.unmodifiable(ax);
    expect(
      previewAnnouncements,
      everyElement(
        isIn(['Expanded', 'Collapsed', appText('請核對目的地、地址及路線，再開始導航。', lang)]),
      ),
    );
    await t.tap(start);
    await t.pumpAndSettle();
  }

  Future<void> fix(
    double x, [
    double y = 0,
    double accuracy = 3,
    int sec = 1,
  ]) async {
    service.now += Duration(seconds: sec);
    service.stream.add(
      LocationFix(
        coordinate: gps.point(x, y),
        accuracy: accuracy,
        ageSeconds: 0,
        sampledAt: _epoch.add(service.now),
        receivedAt: service.now,
      ),
    );
    await t.pump();
    await t.pumpAndSettle();
  }

  Future<void> walk(
    double x,
    double y, {
    required double heading,
    double speed = 1,
    int sec = 1,
    double accuracy = 3,
  }) async {
    service.now += Duration(seconds: sec);
    service.stream.add(
      LocationFix(
        coordinate: gps.point(x, y),
        accuracy: accuracy,
        receivedAt: service.now,
        sampledAt: _epoch.add(service.now),
        course: heading,
        courseAccuracy: 6,
        speed: speed,
        speedAccuracy: .1,
      ),
    );
    await t.pump();
    await t.pumpAndSettle();
  }

  Future<void> close() async {
    if (nativeDelay case final gate? when !gate.isCompleted) gate.complete();
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await service.stream.close();
    debugDefaultTargetPlatformOverride = null;
  }
}

void main() {
  test('G75 only complete known map clauses are localized; unknown source retains every word', () {
    const en = AppLanguage.english, zh = AppLanguage.chinese;
    for (final (raw, formatted) in [
      ('右轉進入測試路。', 'Turn right onto 測試路.'),
      ('左轉進入觀塘道', 'Turn left onto 觀塘道'),
      ('沿測試街前進', 'Continue along 測試街'),
      ('直行', 'Continue straight'),
      ('左轉進入甲街，然後右轉', '左轉進入甲街，然後右轉'),
      ('前方路段關閉，請改道', '前方路段關閉，請改道'),
      ('左轉進入甲街再右轉', '左轉進入甲街再右轉'),
      ('右轉進入', '右轉進入'),
      ('禁止左轉進入甲街', '禁止左轉進入甲街'),
      ('Turn right onto Foo Street', 'Turn right onto Foo Street'),
    ]) {
      expect(navigationMapInstruction(raw, en), formatted);
      expect(navigationMapInstruction(raw, zh), raw);
    }
    final route = WalkingRoute(
      provider: MapProvider.apple,
      id: 'notice',
      polyline: [gps.point(0), gps.point(100)],
      steps: [
        RouteStep(
          instructions: '沿原街前進',
          notice: '路段受阻，請看地圖',
          polyline: [gps.point(0), gps.point(100)],
        ),
      ],
      distance: 100,
      duration: 90,
    );
    final progress = RouteProgress(route, route.polyline.last);
    expect(progress.guidanceFor(en), 'Continue along 原街 路段受阻，請看地圖');
    expect(progress.guidanceFor(zh), '沿原街前進 路段受阻，請看地圖');
    expect(route.steps.single.instructions, '沿原街前進');
    expect(route.steps.single.notice, '路段受阻，請看地圖');
  });
  test(
    'G75 app-owned location status localizes but retains actual address',
    () async {
      const en = AppLanguage.english, zh = AppLanguage.chinese;
      expect(
        navigationPositionText(
          address: '九龍測試大廈',
          accuracy: 3,
          remaining: 10,
          language: en,
        ),
        '九龍測試大廈. Location accuracy: about 3 metres. About 10 metres remaining.',
      );
      expect(
        navigationPositionText(
          address: '九龍測試大廈',
          accuracy: 3,
          remaining: null,
          language: zh,
        ),
        '九龍測試大廈。定位誤差約 3 米。',
      );
      final serv = gps.Services();
      final nav = NavigationController(
        searchService: serv,
        routeService: serv,
        location: serv,
        store: gps.MemoryStore(),
        clock: () => serv.now,
      );
      try {
        final held = await nav.currentPosition(language: en);
        expect(held, appText('定位暫時不足，無法確認目前位置。', en));
        expect(await nav.currentPosition(language: zh), '定位暫時不足，無法確認目前位置。');
      } finally {
        nav.dispose();
        await serv.stream.close();
      }
    },
  );

  for (final english in [false, true]) {
    for (final large in [false, true]) {
      for (final reader in [false, true]) {
        testWidgets(
          'G75 explicit map maneuver, unchanged road name and live cue en=$english large=$large reader=$reader',
          (t) async {
            final h = _Harness(t, _RouteService(_realLeft()), (
              english: english,
              large: large,
              reader: reader,
              announce: true,
            ));
            final sem = t.ensureSemantics();
            final expectedTurn = english ? 'Turn left onto 測試路' : '左轉進入測試路';
            final original = h.service.path.steps[1].instructions;
            final outputs = reader ? h.ax : h.words;
            try {
              await h.open(methodChannelVoice: true, measureRealLayout: true);
              await h.fix(0);
              await h.fix(0);
              expect(h.nav.hasDirection, isFalse);
              expect(outputs.where((x) => x.contains(expectedTurn)), isEmpty);
              for (var i = 1; i <= 51; i++) {
                await h.walk(i.toDouble(), 0, heading: 90);
              }
              final confirmed = english
                  ? 'Walking direction confirmed.'
                  : '已確認行走方向。';
              final firstDirection = outputs.singleWhere(
                (word) => word.contains(confirmed),
              );
              expect(
                firstDirection,
                isNot(contains(english ? 'metres remaining' : '路線剩餘')),
              );
              expect(
                firstDirection,
                contains(english ? 'Continue along 測試街' : '沿測試街前進'),
              );

              await captureG15(
                t,
                'g75-map-turn-${english ? "en" : "zh"}-${large ? "320x2" : "430"}-${reader ? "ax" : "voice"}',
              );
              expect(h.nav.hasDirection, isTrue);
              expect(h.card, contains(expectedTurn));
              expect(
                h.card,
                english ? isNot(contains('左轉進入')) : contains('左轉進入'),
              );
              expect(h.service.path.steps[1].instructions, '左轉進入測試路');
              expect(h.service.path.steps[1].instructions, original);
              final spoken = outputs
                  .where((x) => x.contains(expectedTurn))
                  .toList();
              expect(spoken, hasLength(1));
              expect(spoken.single, contains('49'));
              debugPrint(
                'G75 after verified movement: accessibility messages: ${h.ax}',
              );
              if (reader) {
                expect(h.words, isEmpty);
              } else {
                // No new accessibility announcement at all is allowed while
                // native navigation speech is in use after the Start action.
                // Assert the entire transcript against the one captured before
                // Start, including all prior framework control announcements.
                expect(h.ax, orderedEquals(h.previewAnnouncements));
              }
              final text = find.text(h.card);
              final viewport = t.getRect(
                find.byKey(const ValueKey('guide-camera-scroll')),
              );
              final richText = find.descendant(
                of: text,
                matching: find.byType(RichText),
              );
              expect(richText, findsOneWidget);
              final paragraph = t.renderObject<RenderParagraph>(richText);
              final origin = paragraph.localToGlobal(Offset.zero);
              for (final box in paragraph.getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: h.card.length),
              )) {
                final p = box.toRect().shift(origin);
                expect(p.top, greaterThanOrEqualTo(viewport.top - .5));
                expect(p.bottom, lessThanOrEqualTo(viewport.bottom + .5));
              }
              final label = english ? 'Repeat next instruction' : '重聽下一步';
              final n = t.getSemantics(find.bySemanticsLabel(label));
              t.semantics.tap(find.semantics.byPredicate((v) => v.id == n.id));
              await t.pumpAndSettle();
              expect(
                outputs.where((x) => x.contains(expectedTurn)),
                hasLength(2),
              );
              expect(h.service.addressReads, 0);
              expect(
                find.byKey(const ValueKey('outdoor-current-remaining')),
                findsOneWidget,
              );
              await t.tap(find.byTooltip(english ? 'More actions' : '更多操作'));
              await t.pumpAndSettle();
              final query = find.text(english ? 'Current location' : '目前位置');
              final scroll = find
                  .descendant(
                    of: find.byType(BottomSheet),
                    matching: find.byType(Scrollable),
                  )
                  .first;
              if (query.evaluate().isEmpty) {
                await t.scrollUntilVisible(query, 110, scrollable: scroll);
              }
              await Scrollable.ensureVisible(t.element(query), alignment: .15);
              await t.pumpAndSettle();
              expect(query.hitTestable(), findsOneWidget);
              await t.tap(query);
              await t.pumpAndSettle();
              expect(h.service.addressReads, 1);
              expect(outputs.last, contains('九龍測試大廈'));
              expect(
                outputs.last,
                contains(english ? 'Location accuracy' : '定位誤差'),
              );
              expect(
                outputs.last,
                contains(english ? 'metres remaining' : '路線剩餘'),
              );
              expect(
                find.byKey(const ValueKey('outdoor-current-address')),
                findsOneWidget,
              );

              // Stale positioning revokes the same translated cue. No special
              // language can keep or recreate a maneuver after proof expires.
              h.service.now += const Duration(seconds: 11);
              await t.pump(const Duration(seconds: 11));
              await t.pumpAndSettle();
              expect(h.nav.hasDirection, isFalse);
              expect(h.card, isNot(contains(expectedTurn)));
              expect(
                find.byKey(const ValueKey('outdoor-current-address')),
                findsNothing,
              );
              expect(
                find.byKey(const ValueKey('outdoor-current-remaining')),
                findsNothing,
              );
            } finally {
              sem.dispose();
              await h.close();
            }
          },
          variant: TargetPlatformVariant.only(TargetPlatform.iOS),
        );
      }
    }
  }
}
