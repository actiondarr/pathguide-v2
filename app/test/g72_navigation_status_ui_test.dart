import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/l10n/app_language.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_facing.dart';
import 'package:pathguide/navigation/navigation_services.dart';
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
  _Harness(this.t, this.service, this.cfg, {this.compactNormal = false});
  final bool compactNormal;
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
  String get fullCard {
    final status = t.widget<GuideStatus>(find.byType(GuideStatus));
    return status.semanticMessage ?? status.message;
  }

  Future<void> open({
    bool methodChannelVoice = false,
    bool measureRealLayout = false,
  }) async {
    final theme = await g15CaptureTheme(
      t,
      measureRealLayout: measureRealLayout,
    );
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = (cfg.large || compactNormal)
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
    final start = find.byKey(const ValueKey('outdoor-preview-start'));
    await t.ensureVisible(start);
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
  _g74Cases();
  for (final en in [false, true]) {
    testWidgets(
      'G74 first direction and restored direction have distinct feedback en=$en',
      (t) async {
        final h = _Harness(t, _G74Compass(), (
          english: en,
          large: false,
          reader: en,
          announce: true,
        ));
        final sem = t.ensureSemantics();
        try {
          await h.open(methodChannelVoice: true);
          await h.fix(0);
          await h.fix(0);
          final out = en ? h.ax : h.words;
          final first = en ? 'Walking direction confirmed.' : '已確認行走方向。';
          final resume = en ? 'Guidance resumed.' : '已恢復導航。';
          expect(
            out.where((s) => s.contains(first) || s.contains(resume)),
            isEmpty,
          );
          await h.walk(1, 0, heading: 90);
          await h.walk(2, 0, heading: 90);
          await h.walk(3, 0, heading: 90);
          expect(h.nav.hasDirection, isTrue);
          expect(out.where((s) => s.contains(first)), hasLength(1));
          await h.fix(3, 0, 25);
          expect(h.nav.hasDirection, isFalse);
          await h.fix(3);
          await h.fix(3);
          expect(h.nav.hasDirection, isFalse);
          expect(out.where((s) => s.contains(resume)), isEmpty);
          await h.walk(4, 0, heading: 90);
          await h.walk(5, 0, heading: 90);
          await h.walk(6, 0, heading: 90);
          expect(h.nav.hasDirection, isTrue);
          expect(out.where((s) => s.contains(resume)), hasLength(1));
        } finally {
          sem.dispose();
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
  for (final mode in [(false, true), (true, true), (false, false)]) {
    final (stale, announce) = mode;
    testWidgets(
      'G74 output mode switch during native setup stale=$stale announce=$announce',
      (t) async {
        final h = _Harness(t, _G74Compass(), (
          english: false,
          large: false,
          reader: false,
          announce: announce,
        ));
        final semantics = t.ensureSemantics();
        try {
          await h.open(methodChannelVoice: true);
          await h.fix(0);
          await h.fix(0);
          for (int x = 1; x <= 50; x++) {
            await h.walk(x.toDouble(), 0, heading: 90);
          }
          h.delayNextAudio = true;
          await h.walk(51, 0, heading: 90);
          final held = h.nativeDelay!;
          h.readerMode.value = true;
          await t.pump();
          if (stale) h.service.now += const Duration(seconds: 11);
          held.complete();
          await t.pumpAndSettle();
          expect(h.words.where((w) => w.contains('左轉進入測試路')), isEmpty);
          expect(
            h.ax.where((w) => w.contains('左轉進入測試路')),
            hasLength(stale || !announce ? 0 : 1),
          );
          if (!announce) {
            expect(h.card, contains('左轉進入測試路'));
          }
        } finally {
          semantics.dispose();
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
  testWidgets(
    'G72 direct repeat reads waiting status before any walking evidence',
    (t) async {
      final h = _Harness(t, _RouteService(gps.route()), (
        english: false,
        large: false,
        reader: false,
        announce: true,
      ));
      await h.open(methodChannelVoice: true);
      final semantics = t.ensureSemantics();
      final direct = find.bySemanticsLabel('重聽目前狀態');
      expect(direct, findsOneWidget);
      final before = h.words.length;
      final node = t.getSemantics(direct);
      t.semantics.tap(find.semantics.byPredicate((n) => n.id == node.id));
      await t.pumpAndSettle();
      final after = h.words.skip(before).toList();
      expect(after, isNotEmpty);
      expect(after.join(), contains('請企定'));
      expect(after.where((w) => w.contains('左轉進入測試路')), isEmpty);
      expect(h.nav.hasDirection, isFalse);
      expect(
        t.widget<GuideStatus>(find.byType(GuideStatus)).icon,
        isNot(Icons.turn_left_rounded),
      );
      semantics.dispose();
      await h.close();
    },
  );

  for (final cfg in [
    (english: false, large: false, reader: false, announce: true),
    (english: true, large: true, reader: true, announce: true),
    (english: false, large: true, reader: true, announce: false),
    (english: true, large: false, reader: false, announce: true),
    (english: false, large: true, reader: false, announce: true),
  ]) {
    final label = '${cfg.english}-${cfg.large}-${cfg.reader}-${cfg.announce}';
    testWidgets(
      'G72 matched still position is not walking authority; real left turn $label',
      (t) async {
        final h = _Harness(t, _RouteService(_realLeft()), cfg);
        await h.open(methodChannelVoice: true);
        await h.fix(0);
        await h.fix(0);
        expect(h.nav.hasRouteMatch, isTrue);
        expect(h.nav.hasDirection, isFalse);
        final all0 = [...h.words, ...h.ax];
        expect(
          all0.where(
            (s) =>
                s.contains('左轉進入測試路') ||
                s.contains('沿測試街前進') ||
                s.contains('Turn left onto 測試路') ||
                s.contains('Continue along 測試街'),
          ),
          isEmpty,
        );
        expect(h.card, isNot(contains('沿測試街前進')));
        final status = cfg.english ? 'Repeat current status' : '重聽目前狀態';
        final direction = cfg.english ? 'Repeat next instruction' : '重聽下一步';
        final semantic = t.ensureSemantics();
        final button = find.bySemanticsLabel(status);
        expect(button, findsOneWidget);
        final node = t.getSemantics(button);
        t.semantics.tap(find.semantics.byPredicate((n) => n.id == node.id));
        await t.pumpAndSettle();
        expect(h.nav.hasDirection, isFalse);
        await h.walk(1, 0, heading: 90);
        expect(h.nav.hasDirection, isFalse);
        await h.walk(2, 0, heading: 90);
        expect(h.nav.hasDirection, isTrue);
        expect(find.bySemanticsLabel(direction), findsOneWidget);
        for (int i = 3; i <= 99; i++) {
          await h.walk(i.toDouble(), 0, heading: 90);
        }
        // The provider's road name is preserved. Its explicit single turn
        // wording follows the selected language, including on native output.
        final turnWords = cfg.english ? 'Turn left onto 測試路' : '左轉進入測試路';
        final turns = (cfg.reader ? h.ax : h.words)
            .where((s) => s.contains(turnWords))
            .toList();
        debugPrint('G72 true left $label, turns=$turns; card=${h.card}');
        expect(h.card, contains('1'));
        if (cfg.announce || !cfg.reader) {
          expect(turns, hasLength(2));
          expect(turns.first, contains('49'));
          expect(turns.last, contains('13'));
        } else {
          expect(h.ax, isEmpty);
          expect(
            t.getSemantics(find.text(h.card)).flagsCollection.isLiveRegion,
            isTrue,
          );
        }
        if (cfg.reader) expect(h.words, isEmpty);
        await captureG15(t, 'g72-real-left-$label');
        semantic.dispose();
        await h.close();
      },
    );
  }

  testWidgets(
    'G72 an actually submitted stage is not duplicated when travel briefly reverses',
    (t) async {
      final h = _Harness(t, _RouteService(_realLeft()), (
        english: false,
        large: false,
        reader: false,
        announce: true,
      ));
      await h.open(methodChannelVoice: true);
      for (int i = 1; i <= 51; i++) {
        await h.walk(i.toDouble(), 0, heading: 90);
      }
      expect(
        h.words.where((s) => s.contains('左轉進入測試路')).single,
        contains('49'),
      );
      await h.walk(48, 0, heading: 270, speed: 1.5, sec: 2);
      expect(h.nav.hasDirection, isFalse);
      await h.walk(49, 0, heading: 90);
      await h.walk(50, 0, heading: 90);
      await h.walk(51, 0, heading: 90);
      for (int i = 52; i <= 99; i++) {
        await h.walk(i.toDouble(), 0, heading: 90);
      }
      expect(h.words.where((s) => s.contains('左轉進入測試路')).toList(), [
        '準備。約 49 米後，左轉進入測試路',
        '約 13 米後，左轉進入測試路',
      ]);
      await h.close();
    },
  );

  for (final english in [false, true]) {
    for (final form in ['430', '320', '320x2']) {
      testWidgets(
        'G72 screen and real semantics controls ${english ? 'en' : 'zh'}-$form',
        (t) async {
          final h = _Harness(t, _RouteService(_realLeft()), (
            english: english,
            large: form == '320x2',
            reader: true,
            announce: true,
          ), compactNormal: form == '320');
          final part = "g72-ux-${english ? 'en' : 'zh'}-$form";
          await h.open(methodChannelVoice: true, measureRealLayout: true);
          final semantics = t.ensureSemantics();
          Future<void> tap(String label) async {
            final button = find.bySemanticsLabel(label);
            expect(button, findsOneWidget, reason: label);
            final n = t.getSemantics(button);
            t.semantics.tap(
              find.semantics.byPredicate((value) => value.id == n.id),
            );
            await t.pumpAndSettle();
          }

          final repeatStatus = english ? 'Repeat current status' : '重聽目前狀態';
          final repeat = english ? 'Repeat next instruction' : '重聽下一步';
          final pause = english ? 'Pause navigation' : '暫停導航';
          final resume = english ? 'Resume navigation' : '繼續導航';
          final help = english ? 'Pause guidance and get help' : '暫停導航並求助';
          final more = english ? 'More actions' : '更多操作';
          final settingsLabel = english ? 'Recognition settings' : '辨識設定';
          expect(find.bySemanticsLabel(repeatStatus), findsOneWidget);
          expect(find.bySemanticsLabel(help), findsOneWidget);
          await captureG15(t, '$part-waiting');
          await h.fix(0);
          await h.fix(0);
          await captureG15(t, '$part-facing-unconfirmed');
          final facingViewport = t.getRect(
            find.byKey(const ValueKey('guide-camera-scroll')),
          );
          final facingText = t.getRect(find.text(h.card));
          final actualStatus = t.widget<GuideStatus>(find.byType(GuideStatus));
          final fullStatus = english
              ? 'Position matched. Walking direction is not verified. If accompanied, ask your companion to check the surroundings first and lead you only if safe. The app has not authorized a direction. If alone, stand still and use Help if needed.'
              : '已核對位置。未能確認行走方向。 如果有同行者，請同行者先核對現場安全，安全先由佢帶你行。App未提供任何行走方向。 冇同行者請企定，需要時按求助。';
          expect(actualStatus.semanticMessage, fullStatus);
          expect(
            actualStatus.message,
            contains(english ? 'If alone, stay still.' : '冇同行者請企定。'),
          );
          expect(find.text(fullStatus), findsOneWidget);
          expect(
            actualStatus.icon,
            isNot(
              anyOf(
                Icons.turn_left_rounded,
                Icons.turn_right_rounded,
                Icons.arrow_upward_rounded,
              ),
            ),
          );
          expect(h.nav.hasDirection, isFalse);
          expect(h.ax.where((words) => words == fullStatus), hasLength(1));
          await tap(repeatStatus);
          expect(h.ax.where((words) => words == fullStatus), hasLength(2));
          expect(facingText.top, greaterThanOrEqualTo(facingViewport.top));
          expect(
            facingText.bottom,
            lessThanOrEqualTo(facingViewport.bottom + 0.001),
            reason:
                'The whole visible stop and direction-unverified warning must fit above fixed actions: $part',
          );
          expect(find.bySemanticsLabel(repeatStatus), findsOneWidget);
          expect(find.bySemanticsLabel(help), findsOneWidget);
          expect(
            find
                .bySemanticsLabel(english ? 'Check camera direction' : '核對鏡頭朝向')
                .hitTestable(),
            findsOneWidget,
          );
          for (int i = 1; i <= 51; i++) {
            await h.walk(i.toDouble(), 0, heading: 90);
          }
          expect(h.nav.hasDirection, isTrue);
          expect(find.bySemanticsLabel(repeat), findsOneWidget);
          expect(find.bySemanticsLabel(pause), findsOneWidget);
          expect(find.bySemanticsLabel(help), findsOneWidget);
          expect(find.bySemanticsLabel(settingsLabel), findsNothing);
          final viewport = t.getRect(
            find.byKey(const ValueKey('guide-camera-scroll')),
          );
          final turnText = t.getRect(find.text(h.card));
          expect(
            turnText.bottom,
            lessThanOrEqualTo(viewport.bottom),
            reason: 'The whole current turn must fit above the fixed camera controls',
          );
          await captureG15(t, '$part-turn');
          // More and its nested settings remain accessible, not a second
          // navigation page. Closing must restore the original action focus.
          await tap(more);
          await tap(settingsLabel);
          final done = find.byKey(const ValueKey('runtime-recognition-done'));
          expect(done, findsOneWidget);
          final toggle = find.byKey(const ValueKey('runtime-trip-recognition'));
          expect(toggle, findsOneWidget);
          await captureG15(t, '$part-settings');
          await t.ensureVisible(done);
          await t.tap(done);
          await t.pumpAndSettle();
          final settingsButton = find.widgetWithText(
            OutlinedButton,
            settingsLabel,
          );
          expect(settingsButton, findsOneWidget);
          expect(
            t.widget<OutlinedButton>(settingsButton).focusNode?.hasFocus,
            isTrue,
          );
          final close = find.widgetWithText(
            OutlinedButton,
            english ? 'Close' : '關閉',
          );
          // The secondary, noncritical More menu scrolls vertically at 2x.
          // The main camera controls remain fixed without any scrolling.
          if (close.evaluate().isEmpty) {
            await t.scrollUntilVisible(
              close,
              160,
              scrollable: find.byType(Scrollable).last,
            );
          }
          await t.ensureVisible(close);
          await t.tap(close);
          await t.pumpAndSettle();
          expect(find.bySemanticsLabel(repeat), findsOneWidget);
          await tap(pause);
          expect(find.bySemanticsLabel(resume), findsOneWidget);
          expect(find.bySemanticsLabel(repeatStatus), findsOneWidget);
          await tap(repeatStatus);
          expect(h.nav.hasDirection, isFalse);
          expect(find.bySemanticsLabel(help), findsOneWidget);
          await captureG15(t, '$part-paused');
          await tap(help);
          final closeHelp = find.text(english ? 'Close help' : '關閉求助');
          expect(closeHelp, findsOneWidget);
          await t.ensureVisible(closeHelp);
          await t.tap(closeHelp);
          await t.pumpAndSettle();
          expect(h.nav.hasDirection, isFalse);
          expect(find.bySemanticsLabel(resume), findsOneWidget);
          expect(t.takeException(), isNull);
          expect(
            h.words,
            isEmpty,
            reason: 'AX mode must not also run native TTS',
          );
          semantics.dispose();
          await h.close();
        },
      );
    }
  }
}

class _G74Compass extends _RouteService
    implements NavigationCameraFacingService {
  _G74Compass() : super(_realLeft());
  final streams = <StreamController<CameraFacingReading?>>[];
  String id = '';
  @override
  Stream<CameraFacingReading?> watchCameraFacing(String requestId) {
    id = requestId;
    final s = StreamController<CameraFacingReading?>.broadcast(sync: true);
    streams.add(s);
    return s.stream;
  }

  void aim(double bearing) {
    now += const Duration(milliseconds: 100);
    streams.last.add(
      CameraFacingReading(
        requestId: id,
        degrees: bearing,
        sampledAt: _epoch.add(now),
        receivedAt: now,
      ),
    );
  }
}

void _g74Cases() {
  for (final scenario in [
    'recheck',
    'feedback',
    'stationary',
    'label',
    'stale-optical',
    'wrong-request',
  ]) {
    for (final reader in [false, true]) {
      testWidgets('G74 $scenario reader=$reader', (t) async {
        final service = _G74Compass();
        final h = _Harness(t, service, (
          english: false,
          large: false,
          reader: reader,
          announce: true,
        ));
        final semantics = t.ensureSemantics();
        try {
          await h.open(methodChannelVoice: true);
          await h.fix(0);
          await h.fix(0);
          expect(h.nav.hasRouteMatch, isTrue);
          expect(h.nav.hasDirection, isFalse);
          final streamCount = service.starts, plans = service.calculations;
          List<String> out() => reader ? h.ax : h.words;
          Future<void> tapFacing() async {
            final candidate = find.bySemanticsLabel(
              RegExp(r'^(核對鏡頭朝向|重新定位並繼續)$'),
            );
            expect(candidate, findsOneWidget);
            final node = t.getSemantics(candidate);
            t.semantics.tap(find.semantics.byPredicate((n) => n.id == node.id));
            await t.pumpAndSettle();
          }

          if (scenario == 'label') {
            expect(find.bySemanticsLabel('核對鏡頭朝向'), findsOneWidget);
            expect(find.bySemanticsLabel('重新定位並繼續'), findsNothing);
          } else if (scenario == 'stationary') {
            for (int i = 0; i < 60; i++) {
              await h.fix(0);
              await t.pump(const Duration(seconds: 1));
              await t.pumpAndSettle();
              if (i == 19) {
                expect(
                  out().where((w) => w.contains('正在再試核對鏡頭朝向')),
                  hasLength(1),
                );
              }
            }
            expect(h.fullCard, contains('請保持原位，需要時按求助'));
            expect(find.text(h.fullCard), findsOneWidget);
            expect(
              out().where((w) => w.contains('請保持原位，需要時按求助')),
              hasLength(1),
            );
            expect(service.starts, streamCount);
            expect(service.calculations, plans);
          } else {
            service.aim(90);
            if (scenario == 'stale-optical') {
              await t.pump();
            } else {
              await t.pumpAndSettle();
            }
            expect(h.fullCard, contains('鏡頭已對準路線'));
            expect(find.text(h.fullCard), findsOneWidget);
            if (scenario == 'stale-optical') {
              // No new GPS or camera messages. At exactly one second optically
              // valid; one microsecond later screen and accessible cue revoke it.
              service.now += const Duration(seconds: 1);
              await t.pump(const Duration(seconds: 1));
              expect(h.nav.currentCameraAlignment, CameraAlignment.aligned);
              service.now += const Duration(microseconds: 1);
              await t.pump(const Duration(microseconds: 1));
              await t.pumpAndSettle();
              expect(h.nav.currentCameraAlignment, isNull);
              expect(h.fullCard, isNot(contains('鏡頭已對準路線')));
              expect(find.textContaining('鏡頭已對準路線'), findsNothing);
              expect(h.nav.hasDirection, isFalse);
            } else if (scenario == 'wrong-request') {
              final oldRequest = service.id;
              await tapFacing();
              expect(service.id, isNot(oldRequest));
              service.now += const Duration(milliseconds: 100);
              // Late native payload arrives on the new subscription.
              service.streams.last.add(
                CameraFacingReading(
                  requestId: oldRequest,
                  degrees: 270,
                  sampledAt: _epoch.add(service.now),
                  receivedAt: service.now,
                ),
              );
              await t.pumpAndSettle();
              expect(h.nav.currentCameraAlignment, isNull);
              expect(h.fullCard, isNot(contains('與路線相反')));
              expect(find.textContaining('與路線相反'), findsNothing);
              expect(out().where((w) => w.contains('與路線相反')), isEmpty);
            } else if (scenario == 'feedback') {
              service.aim(90);
              await t.pumpAndSettle();
              expect(out().where((w) => w.contains('鏡頭已對準路線')), hasLength(1));
              service.aim(270);
              await t.pumpAndSettle();
              expect(out().where((w) => w.contains('與路線相反')), hasLength(1));
              expect(
                (reader ? h.words : h.ax).where((w) => w.contains('與路線相反')),
                isEmpty,
              );
              expect(h.fullCard, contains('與路線相反'));
              expect(find.text(h.fullCard), findsOneWidget);
            } else {
              await tapFacing();
              expect(h.nav.currentCameraAlignment, isNull);
              expect(h.fullCard, isNot(contains('鏡頭已對準路線')));
              expect(find.textContaining('鏡頭已對準路線'), findsNothing);
              service.now += const Duration(milliseconds: 2100);
              await t.pump(const Duration(milliseconds: 2100));
              expect(h.fullCard, isNot(contains('鏡頭已對準路線')));
              expect(find.textContaining('鏡頭已對準路線'), findsNothing);
            }
          }
          expect(h.nav.hasDirection, isFalse);
          await h.walk(1, 0, heading: 90);
          await h.walk(2, 0, heading: 90);
          expect(h.nav.hasDirection, isTrue);
        } finally {
          semantics.dispose();
          await h.close();
          for (final s in service.streams) {
            await s.close();
          }
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    }
  }
}
