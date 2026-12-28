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
import 'package:pathguide/navigation/navigation_services.dart'
    show NavigationTokenizedAcquisition;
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
    return routePending?.future ?? path;
  }
}

// Dedicated fixture explicitly models the proven token-isolated iPhone
// listener contract. The underlying broadcast listener detaches on cancel
// even while its old completion remains pending.
class _TokenOwnedRouteService extends _RouteService
    implements NavigationTokenizedAcquisition {
  _TokenOwnedRouteService(super.path);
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
  final ({bool english, bool compact, bool large, bool reader, bool announce})
  cfg;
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
    t.view.physicalSize = cfg.compact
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
  for (final scenario in [
    'imprecise-first',
    'early-turn',
    'weak-fix',
    'stale-fix',
    'wrong-arm',
    'reversing',
    'background',
  ]) {
    for (final reader in [false, true]) {
      testWidgets(
        'G76 post-turn assistance is presentation-only and revoked for $scenario reader=$reader',
        (t) async {
          final h = _Harness(t, _RouteService(_realLeft()), (
            english: false,
            compact: true,
            large: true,
            reader: reader,
            announce: true,
          ));
          final out = reader ? h.ax : h.words;
          const option = '轉彎後路段未核對。App未提供任何行走方向。';
          try {
            await h.open(methodChannelVoice: true, measureRealLayout: true);
            await h.fix(0);
            await h.fix(0);
            expect(out.any((w) => w.contains('請同行者先核對現場安全')), isTrue);
            final endpoint = scenario == 'early-turn' ? 99 : 100;
            for (var x = 1; x <= endpoint; x++) {
              await h.walk(x.toDouble(), 0, heading: 90);
            }
            expect(h.nav.hasDirection, isTrue);
            final before = out.length;
            await h.walk(
              100,
              4,
              heading: 0,
              sec: 4,
              accuracy: scenario == 'imprecise-first' ? 8 : 3,
            );
            final noScope =
                scenario == 'imprecise-first' || scenario == 'early-turn';
            expect(h.nav.hasDirection, isFalse);
            expect(h.nav.canOfferPostTurnCompanion, !noScope);
            expect(out.skip(before).any((w) => w.contains(option)), !noScope);
            if (!noScope) {
              final prior = out.length;
              switch (scenario) {
                case 'weak-fix':
                  await h.fix(100, 4, 25, 1);
                  break;
                case 'stale-fix':
                  h.service.now += const Duration(seconds: 11);
                  await t.pump(const Duration(seconds: 11));
                  await t.pumpAndSettle();
                  break;
                case 'wrong-arm':
                  await h.walk(106, 4, heading: 90, sec: 4);
                  break;
                case 'reversing':
                  await h.walk(98, 0, heading: 270, sec: 4);
                  break;
                case 'background':
                  t.binding.handleAppLifecycleStateChanged(
                    AppLifecycleState.paused,
                  );
                  await t.pumpAndSettle();
                  t.binding.handleAppLifecycleStateChanged(
                    AppLifecycleState.resumed,
                  );
                  await t.pumpAndSettle();
                  break;
              }
              expect(h.nav.canOfferPostTurnCompanion, isFalse);
              expect(h.nav.hasDirection, isFalse);
              final card = t.widget<GuideStatus>(find.byType(GuideStatus));
              expect(
                card.semanticMessage ?? card.message,
                isNot(contains(option)),
              );
              expect(out.skip(prior).where((w) => w.contains(option)), isEmpty);
              if (scenario != 'background') {
                final button = find.byTooltip('重聽目前狀態');
                expect(button.hitTestable(), findsOneWidget);
                await t.tap(button);
                await t.pumpAndSettle();
                expect(out.last, isNot(contains(option)));
                expect(out.last, contains('停低'));
              }
              debugPrint(
                'G76 postturn invalidation $scenario reader=$reader state=${h.nav.holdReason} card=${card.message} voice=${out.skip(prior).toList()}',
              );
            }
          } finally {
            t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
            await h.close();
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }
  for (final compact in [false, true]) {
    for (final english in [false, true]) {
      for (final reader in [false, true]) {
        for (final accompanied in [false, true]) {
          testWidgets(
            'G76 after a verified exact corner: stationary or explicit external accompaniment en=$english reader=$reader accompanied=$accompanied compact=$compact',
            (t) async {
              final h = _Harness(t, _RouteService(_realLeft()), (
                english: english,
                compact: compact,
                large: compact,
                reader: reader,
                announce: true,
              ));
              final out = reader ? h.ax : h.words;
              final assistance = english
                  ? 'ask your companion to check the surroundings first'
                  : '請同行者先核對現場安全';
              final postTurn = english
                  ? 'New section is not yet verified'
                  : '轉彎後路段未核對';
              final alone = english ? 'If alone, stand still' : '冇同行者請企定';
              final confirmed = english ? 'Turn left here' : '喺呢度左轉';
              final evidenceTag =
                  '${english ? "en" : "zh"}-${compact ? "320-2x" : "430-1x"}-${reader ? "ax" : "tts"}-${accompanied ? "helped" : "alone"}';
              Future<void> visibleMain(
                String cue, {
                required String repeat,
                String? snapshot,
              }) async {
                final status = t.widget<GuideStatus>(find.byType(GuideStatus));
                final text = find.text(status.message);
                final rect = t.getRect(text);
                final scroll = t.getRect(
                  find.byKey(const ValueKey('guide-camera-scroll')),
                );
                expect(status.semanticMessage ?? status.message, contains(cue));
                expect(rect.top, greaterThanOrEqualTo(scroll.top));
                expect(
                  rect.bottom,
                  lessThanOrEqualTo(scroll.bottom + .01),
                  reason:
                      'Current safety/action text must remain fully visible $evidenceTag',
                );
                final sem = t.ensureSemantics();
                try {
                  await t.pump();
                  expect(
                    t.getSemantics(text).getSemanticsData().label,
                    contains(status.semanticMessage ?? status.message),
                  );
                  for (final control in [
                    repeat,
                    english ? 'Pause guidance and get help' : '暫停導航並求助',
                    english ? 'End navigation' : '結束導航',
                  ]) {
                    expect(
                      find.bySemanticsLabel(control).hitTestable(),
                      findsOneWidget,
                      reason:
                          'Fixed action $control must remain reachable $evidenceTag',
                    );
                  }
                } finally {
                  sem.dispose();
                }
                if (snapshot != null) {
                  await captureG15(t, 'g76-postturn-$evidenceTag-$snapshot');
                }
              }

              final resumed = english ? 'New section confirmed' : '已確認新路段';
              try {
                await h.open(methodChannelVoice: true, measureRealLayout: true);
                await h.fix(0);
                await h.fix(0);
                expect(out.any((w) => w.contains(assistance)), isTrue);
                for (var x = 1; x <= 100; x++) {
                  await h.walk(x.toDouble(), 0, heading: 90);
                }
                expect(h.nav.hasDirection, isTrue);
                expect(h.nav.progress!.nextDistance, 0);
                expect(out.any((w) => w.contains(confirmed)), isTrue);
                await visibleMain(
                  confirmed,
                  repeat: english ? 'Repeat next instruction' : '重聽下一步',
                  snapshot: 'corner',
                );

                final prior = out.length;
                // Participant follows the actual now-turn cue and supplies only
                // one legitimate measured movement on the new leg. App must
                // withdraw direction until the original second vote.
                await h.walk(100, 4, heading: 0, sec: 4);
                expect(h.nav.hasDirection, isFalse);
                expect(h.nav.hasRouteMatch, isFalse);
                expect(h.nav.holdReason, NavigationHoldReason.pendingTurn);
                final initial = out.skip(prior).toList();
                debugPrint(
                  'G76 after true turn first measurement, state=${h.nav.holdReason}, actual=$initial card=${h.card}',
                );
                expect(h.card, isNot(contains(confirmed)));
                expect(
                  out.skip(prior).where((w) => w.contains(resumed)),
                  isEmpty,
                );
                final primary = h.t.widget<GuideStatus>(
                  find.byType(GuideStatus),
                );
                await visibleMain(
                  postTurn,
                  repeat: english ? 'Repeat current status' : '重聽目前狀態',
                  snapshot: 'await-companion',
                );

                expect(
                  primary.icon,
                  isNot(
                    anyOf(
                      Icons.turn_left_rounded,
                      Icons.turn_right_rounded,
                      Icons.arrow_upward_rounded,
                    ),
                  ),
                );
                if (!accompanied) {
                  for (var sec = 1; sec <= 35; sec++) {
                    await h.fix(100, 4, 3, 1);
                    expect(
                      h.nav.hasDirection,
                      isFalse,
                      reason: 'No movement after the stop message.',
                    );
                  }
                  expect(
                    out.skip(prior).where((w) => w.contains(resumed)),
                    isEmpty,
                  );
                  debugPrint(
                    'G76 35s stationary after turn, state=${h.nav.holdReason}, actual=${out.skip(prior).toList()}',
                  );
                }
                expect(
                  initial.any(
                    (w) =>
                        w.contains(assistance) &&
                        w.contains(postTurn) &&
                        w.contains(alone),
                  ),
                  isTrue,
                  reason: 'The original stop must not require the participant to secretly move before hearing a conditional on-site companion option.',
                );
                if (!accompanied) return;
                // Repeating while the precise same first post-turn evidence is
                // current confirms the conditional instruction, never a turn or
                // walk authorization.
                final replay = find.byTooltip(
                  english ? 'Repeat current status' : '重聽目前狀態',
                );
                await t.tap(replay);
                await t.pumpAndSettle();
                expect(out.last, contains(assistance));
                expect(out.last, contains(alone));
                expect(h.nav.hasDirection, isFalse);
                // External companion independently confirms safety and leads
                // the person. This is neither an app turn nor an app direction.
                final accompaniedByOnSiteHuman = true;
                expect(accompaniedByOnSiteHuman, isTrue);
                await h.walk(100, 8, heading: 0, sec: 4);
                expect(h.nav.hasDirection, isTrue);
                expect(h.nav.progress!.stepIndex, 1);
                expect(out.last, contains(resumed));
                expect(h.card, isNot(contains(assistance)));
                expect(
                  out.skip(prior).where((w) => w.contains(confirmed)),
                  isEmpty,
                );
                expect(
                  reader ? h.words : h.ax,
                  reader ? isEmpty : containsAll(h.previewAnnouncements),
                );
              } finally {
                await h.close();
              }
            },
            variant: TargetPlatformVariant.only(TargetPlatform.iOS),
          );
        }
      }
    }
  }
  for (final english in [false, true]) {
    for (final reader in [false, true]) {
      testWidgets(
        'G76 true corner at exact zero: no premature turn, current now cue, single output en=$english reader=$reader',
        (t) async {
          final h = _Harness(t, _RouteService(_realLeft()), (
            english: english,
            compact: false,
            large: false,
            reader: reader,
            announce: true,
          ));
          final out = reader ? h.ax : h.words;
          final nowText = english ? 'Turn left here' : '喺呢度左轉';
          final road = '測試路';
          final beforeText = english ? 'In about' : '米後';
          try {
            await h.open(methodChannelVoice: true, measureRealLayout: true);
            await h.fix(0);
            await h.fix(0);
            for (var x = 1; x <= 99; x++) {
              await h.walk(x.toDouble(), 0, heading: 90);
            }
            expect(h.nav.hasDirection, isTrue);
            expect(h.nav.progress!.nextDistance, greaterThan(0));
            expect(h.card, contains(beforeText));
            expect(h.card, isNot(contains(nowText)));
            expect(out.where((w) => w.contains(nowText)), isEmpty);
            // A genuinely positive sub-metre match may previously display
            // rounded 0m, but it remains an approach, never a now command.
            await h.walk(99.8, 0, heading: 90);
            expect(h.nav.hasDirection, isTrue);
            expect(h.nav.progress!.nextDistance, greaterThan(0));
            expect(h.card, contains(beforeText));
            expect(h.card, isNot(contains(nowText)));
            expect(out.where((w) => w.contains(nowText)), isEmpty);
            // At the exact recorded physical corner the previous route step
            // remains the existing confirmed current turn. There is no
            // additional journey progress or inferred course.
            await h.walk(100, 0, heading: 90);
            final d = h.nav.progress!.nextDistance;
            debugPrint(
              'G76 exact corner d=$d hasDirection=${h.nav.hasDirection} current=${h.card} actual=$out',
            );
            expect(h.nav.hasDirection, isTrue);
            expect(d, 0.0);
            expect(h.card, contains(nowText));
            expect(h.card, contains(road));
            expect(
              out.where((w) => w.contains(nowText)),
              hasLength(1),
              reason: 'Not only the display: real output must announce the newly authorized current turn.',
            );
            expect(out.last, contains(road));
            final before = out.where((w) => w.contains(nowText)).length;
            for (var n = 0; n < 3; n++) {
              await t.pump(const Duration(milliseconds: 100));
            }
            expect(out.where((w) => w.contains(nowText)), hasLength(before));
            // User asks to repeat. It must reread the current zero-distance
            // instruction, with the same live proof. Not the earlier preview.
            await h.t.tap(
              find.byTooltip(english ? 'Repeat next instruction' : '重聽下一步'),
            );
            await t.pumpAndSettle();
            expect(
              out.where((w) => w.contains(nowText)),
              hasLength(before + 1),
            );
            // Keep the original safety rule: expired direction cannot be
            // spoken again or shown merely because the last fix was at zero.
            h.service.now += const Duration(seconds: 11);
            await t.pump(const Duration(seconds: 11));
            await t.pumpAndSettle();
            expect(h.nav.hasDirection, isFalse);
            expect(h.card, isNot(contains(nowText)));
            expect(
              out.where((w) => w.contains(nowText)),
              hasLength(before + 1),
            );
            expect(
              reader ? h.words : h.ax,
              reader ? isEmpty : containsAll(h.previewAnnouncements),
            );
          } finally {
            await h.close();
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }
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
    for (final (reader, announce) in [
      (false, true),
      (true, true),
      (true, false),
    ]) {
      testWidgets(
        'G75 reliably mismatched course has distinct recalculation cue en=$english reader=$reader announce=$announce',
        (t) async {
          final h = _Harness(t, _TokenOwnedRouteService(gps.route()), (
            english: english,
            compact: false,
            large: false,
            reader: reader,
            announce: announce,
          ));
          final plan = Completer<WalkingRoute>();
          try {
            await h.open(methodChannelVoice: true);
            // This exact sustained mismatch is the original G68 recovery
            // fixture: a planning observation never permits movement.
            expect(h.nav.hasDirection, isFalse);
            final calls = h.service.calculations;
            h.service.routePending = plan;
            for (var i = 1; i <= 64 && h.service.calculations == calls; i++) {
              await h.fix(0, 22, 13, 1);
              if (i % 5 == 0) {
                debugPrint(
                  'G75 controlled mismatch $i state=${h.nav.state} hold=${h.nav.holdReason} calls=${h.service.calculations} message=${h.nav.message}',
                );
              }
            }
            expect(h.service.calculations, calls + 1);
            expect(h.nav.hasDirection, isFalse);
            expect(
              h.card,
              contains(
                english
                    ? 'GPS consistently does not match the old route'
                    : '定位持續未對上原路線',
              ),
            );
            expect(h.card, contains(english ? 'Recalculating' : '重新計算'));
            final delivered = reader ? h.ax : h.words;
            if (!reader || announce) {
              expect(
                delivered.where(
                  (w) => w.contains(
                    english
                        ? 'GPS consistently does not match the old route'
                        : '定位持續未對上原路線',
                  ),
                ),
                hasLength(1),
              );
            } else {
              expect(h.ax, isEmpty);
              expect(h.words, isEmpty);
              expect(
                t.widget<GuideStatus>(find.byType(GuideStatus)).semanticMessage,
                contains(
                  english
                      ? 'GPS consistently does not match the old route'
                      : '定位持續未對上原路線',
                ),
              );
            }
            if (reader) expect(h.words, isEmpty);
            h.service.nextFix = LocationFix(
              coordinate: gps.point(0, 22),
              accuracy: 3,
              receivedAt: h.service.now,
              sampledAt: _epoch.add(h.service.now),
            );
            final replanned = WalkingRoute(
              provider: MapProvider.apple,
              id: 'g75-replanned',
              polyline: [gps.point(0, 22), gps.point(100, 22), gps.point(200)],
              steps: [
                RouteStep(
                  instructions: '沿新路前進',
                  polyline: [gps.point(0, 22), gps.point(100, 22)],
                ),
                RouteStep(
                  instructions: '右轉',
                  polyline: [gps.point(100, 22), gps.point(200)],
                ),
              ],
              distance: 203,
              duration: 190,
            );
            plan.complete(replanned);
            await t.pumpAndSettle();
            expect(h.nav.session?.route.id, 'g75-replanned');
            expect(h.nav.hasDirection, isFalse);
            expect(h.card, contains(english ? 'New route ready' : '新路線已準備好'));
            await captureG15(
              t,
              'g75-replan-ready-${english ? "en" : "zh"}-$reader-$announce',
            );
            await h.fix(0, 22, 3);
            await h.fix(0, 22, 3);
            expect(h.nav.hasRouteMatch, isTrue);
            expect(h.nav.hasDirection, isFalse);
            await h.walk(1, 22, heading: 90);
            expect(h.nav.hasDirection, isFalse);
            await h.walk(2, 22, heading: 90);
            expect(h.nav.hasDirection, isTrue);
            expect(h.card, contains(english ? 'Continue along 新路' : '沿新路前進'));
            expect(h.service.calculations, calls + 1);
            await captureG15(
              t,
              'g75-replan-new-guidance-${english ? "en" : "zh"}-$reader-$announce',
            );
          } finally {
            if (!plan.isCompleted) plan.complete(h.service.path);
            await h.close();
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }

  for (final english in [false, true]) {
    for (final form in ['430', '430x2', '320', '320x2']) {
      final large = form.endsWith('x2'), compact = form.startsWith('320');
      for (final reader in [false, true]) {
        testWidgets(
          'G75 explicit map maneuver, unchanged road name and live cue en=$english form=$form reader=$reader',
          (t) async {
            final h = _Harness(t, _RouteService(_realLeft()), (
              english: english,
              compact: compact,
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
                'g75-map-turn-${english ? "en" : "zh"}-$form-${reader ? "ax" : "voice"}',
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
              final warning = t.widget<GuideStatus>(find.byType(GuideStatus));
              expect(warning.message, contains(english ? 'Stop' : '請停低'));
              await captureG15(
                t,
                'g75-map-expired-${english ? "en" : "zh"}-$form-${reader ? "ax" : "voice"}',
              );
              expect(
                find.byKey(const ValueKey('outdoor-current-address')),
                findsNothing,
              );
              expect(
                find.byKey(const ValueKey('outdoor-current-remaining')),
                findsNothing,
              );
              final priorDestination = h.nav.destination;
              final retry = find.bySemanticsLabel(
                english ? 'Recheck location' : '重新定位',
              );
              expect(retry.hitTestable(), findsOneWidget);
              final retryNode = t.getSemantics(retry);
              t.semantics.tap(
                find.semantics.byPredicate((n) => n.id == retryNode.id),
              );
              await t.pumpAndSettle();
              expect(identical(h.nav.destination, priorDestination), isTrue);
              expect(h.nav.hasDirection, isFalse);
              expect(h.card, isNot(contains(expectedTurn)));
              await captureG15(
                t,
                'g75-map-recheck-${english ? "en" : "zh"}-$form-${reader ? "ax" : "voice"}',
              );
            } finally {
              sem.dispose();
              await h.close();
            }
          },
          variant: TargetPlatformVariant.only(TargetPlatform.iOS),
        );
        testWidgets(
          'G75 ordinary map near arrival does not certify an entrance en=$english form=$form reader=$reader',
          (t) async {
            final h = _Harness(t, _RouteService(_realLeft()), (
              english: english,
              compact: compact,
              large: large,
              reader: reader,
              announce: true,
            ));
            final semantics = t.ensureSemantics();
            try {
              await h.open(methodChannelVoice: true, measureRealLayout: true);
              await h.fix(0);
              await h.fix(0);
              for (var x = 1; x <= 100; x++) {
                await h.walk(x.toDouble(), 0, heading: 90);
              }
              for (var y = 1; y <= 99 && !h.nav.isNearDestination; y++) {
                await h.walk(100, y.toDouble(), heading: 0);
              }
              expect(h.nav.isNearDestination, isTrue);
              final card = t.widget<GuideStatus>(find.byType(GuideStatus));
              final full = card.semanticMessage ?? card.message;
              expect(
                full,
                contains(english ? 'Actual entrance not checked' : '實際入口尚未核對'),
              );
              final cue = card.message;
              if (compact && large) {
                expect(
                  cue,
                  contains(english ? 'Entrance not checked' : '入口未核對'),
                );
                final finish = find.bySemanticsLabel(
                  english ? 'Finish outdoor navigation' : '完成戶外導航',
                );
                expect(finish.hitTestable(), findsOneWidget);
                final finishText = find.descendant(
                  of: finish,
                  matching: find.text(english ? 'End' : '完成'),
                );
                expect(finishText, findsOneWidget);

                expect(
                  find.text(
                    english
                        ? 'Check your position; you can finish outdoor guidance.'
                        : '請自行核對位置；可以完成戶外導航。',
                  ),
                  findsOneWidget,
                );
              }
              final rich = find.descendant(
                of: find.text(cue),
                matching: find.byType(RichText),
              );
              final paragraph = t.renderObject<RenderParagraph>(rich);
              final origin = paragraph.localToGlobal(Offset.zero);
              final viewport = t.getRect(
                find.byKey(const ValueKey('guide-camera-scroll')),
              );
              for (final box in paragraph.getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: cue.length),
              )) {
                final p = box.toRect().shift(origin);
                expect(p.top, greaterThanOrEqualTo(viewport.top - .5));
                expect(
                  p.bottom,
                  lessThanOrEqualTo(viewport.bottom + .5),
                  reason:
                      'Whole current arrival warning stays above fixed actions',
                );
              }
              await captureG15(
                t,
                'g75-map-arrival-${english ? "en" : "zh"}-$form-${reader ? "ax" : "voice"}',
              );
              final help = find.byKey(const ValueKey('navigation-help'));
              expect(help.hitTestable(), findsOneWidget);
              final n = t.getSemantics(help);
              expect(
                n.getSemanticsData().hasAction(SemanticsAction.tap),
                isTrue,
              );
              t.semantics.tap(
                find.semantics.byPredicate((value) => value.id == n.id),
              );
              await t.pumpAndSettle();
              final close = find.text(english ? 'Close help' : '關閉求助');
              expect(close, findsOneWidget);
              await captureG15(
                t,
                'g75-map-help-${english ? "en" : "zh"}-$form-${reader ? "ax" : "voice"}',
              );
              await t.ensureVisible(close);
              await t.tap(close);
              await t.pumpAndSettle();
              expect(h.nav.hasDirection, isFalse);
              expect(
                find.bySemanticsLabel(english ? 'Resume navigation' : '繼續導航'),
                findsOneWidget,
              );
            } finally {
              semantics.dispose();
              await h.close();
            }
          },
          variant: TargetPlatformVariant.only(TargetPlatform.iOS),
        );
      }
    }
  }
}
