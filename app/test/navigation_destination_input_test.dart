import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/destination_input.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/navigation/navigation_services.dart';
import 'package:pathguide/navigation/platform_navigation.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'navigation_test.dart' as f;
import 'support/g68_direction_fixture.dart';

WalkingRoute candidate(
  String id, {
  bool alternate = false,
  MapProvider provider = MapProvider.apple,
}) {
  final points = [f.point(0), f.point(100, alternate ? 45 : 0), f.point(200)];
  return WalkingRoute(
    provider: provider,
    id: id,
    polyline: points,
    steps: [
      RouteStep(
        instructions: alternate ? '沿備選路線前進' : '沿原路線前進',
        polyline: points.sublist(0, 2),
      ),
      RouteStep(
        instructions: alternate ? '備選路線右轉' : '原路線左轉',
        polyline: points.sublist(1),
      ),
    ],
    distance: alternate ? 240 : 200,
    duration: alternate ? 240 : 180,
  );
}

class CandidateService extends f.Services
    implements AlternativeWalkingRouteService {
  int comparisons = 0;
  List<String> queries = [];
  List<WalkingRoute> candidates = [
    candidate('first'),
    candidate('second', alternate: true),
  ];

  @override
  Future<List<Place>> search(String text) async {
    queries.add(text);
    return [
      f.place(),
      Place(
        provider: MapProvider.apple,
        id: 'other',
        name: f.place().name,
        address: '另一個測試地址',
        coordinate: f.point(210),
      ),
    ];
  }

  @override
  Future<List<WalkingRoute>> calculateAlternatives(
    Coordinate origin,
    Place destination,
  ) async {
    comparisons++;
    return candidates;
  }
}

NavigationController controller(f.Services services) => NavigationController(
  searchService: services,
  routeService: services,
  location: services,
  store: f.MemoryStore(),
  clock: () => services.now,
  wallClock: () => syntheticNavigationWall(services),
);

void matchCurrentRoute(
  f.Services services,
  NavigationController nav, {
  double? course,
}) {
  if (course == null) {
    confirmSyntheticRouteMatch(services, nav);
  } else {
    confirmSyntheticDirection(
      services,
      nav,
      course: course,
      firstEast: 1,
      secondEast: 2,
    );
  }
}

class DelayedStartSpeaker extends f.RecordingNavigationSpeaker {
  Completer<void>? delayedStop;
  @override
  Future<void> stop() async {
    await delayedStop?.future;
  }
}

void main() {
  testWidgets(
    'delayed start utterance is revoked on pause; next valid start announces once in concise mode',
    (tester) async {
      final services = f.Services();
      final nav = controller(services);
      final speaker = DelayedStartSpeaker();
      final settings = AppSettings.memory();
      await settings.setNavigationRecognition(false);
      await settings.setNavigationDetail(NavigationDetail.concise);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NavigationPage(
              settings: settings,
              controller: nav,
              speaker: speaker,
              speech: f.SilentSpeech(),
              mapBuilder: (_, _) => const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await nav.select(f.place());
      await tester.pumpAndSettle();
      speaker.delayedStop = Completer<void>();
      await nav.start();
      expect(nav.hasDirection, isFalse);
      matchCurrentRoute(services, nav, course: 90);
      await tester.pumpAndSettle();
      expect(nav.state, NavigationState.navigating);
      expect(speaker.words.where((s) => s.startsWith('開始戶外導航，目的地：')), isEmpty);
      final beforeRestart = speaker.words.length;
      await tester.runAsync(nav.pause);
      speaker.delayedStop!.complete();
      speaker.delayedStop = null;
      await tester.pumpAndSettle();
      expect(speaker.words.where((s) => s.startsWith('開始戶外導航，目的地：')), isEmpty);
      await tester.runAsync(nav.start);
      expect(nav.hasDirection, isFalse);
      matchCurrentRoute(services, nav, course: 90);
      await tester.pumpAndSettle();
      final cue = speaker.words.where((s) => s.startsWith('開始戶外導航，目的地：'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(
        cue,
        hasLength(1),
        reason:
            'state=${nav.state}; msg=${nav.message}; speech=${speaker.words}',
      );
      expect(cue.single, contains('測試目的地'));
      expect(speaker.words, contains(contains('沿測試街前進')));
      await tester.runAsync(nav.pause);
      await tester.runAsync(nav.start);
      expect(nav.hasDirection, isFalse);
      matchCurrentRoute(services, nav, course: 90);
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(
        cue,
        hasLength(1),
        reason:
            'state=${nav.state}; msg=${nav.message}; speech=${speaker.words}',
      );
      expect(
        speaker.words.skip(beforeRestart),
        contains(contains('沿測試街前進')),
        reason: 'A direction heard before the pause cannot prove this restart.',
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
  test('address and explicit destination map links are parsed locally; no URL redirects', () {
    String query(String text) =>
        (DestinationInput.parse(text) as DestinationQuery).text;
    expect(query('香港觀塘道 1 號'), '香港觀塘道 1 號');
    expect(
      query('https://maps.apple.com/?address=Kwun+Tong+Road&q=Shop'),
      'Kwun Tong Road',
    );
    expect(
      query('https://maps.apple.com/?saddr=Origin&daddr=Destination'),
      'Destination',
    );
    expect(
      query('https://www.google.com/maps/search/?api=1&query=Kwun+Tong'),
      'Kwun Tong',
    );
    expect(
      query('https://www.google.com.hk/maps/place/Kwun+Tong/@22.3,114.2,17z'),
      'Kwun Tong',
    );
    expect(
      query(
        'https://www.google.com/maps/dir/?api=1&origin=Origin&destination=Destination',
      ),
      'Destination',
    );
    expect(
      query('https://www.google.com/maps/dir//Destination/data=ABC'),
      'Destination',
    );
    final coordinate = (DestinationInput.parse(
      'https://maps.apple.com/?ll=22.3,114.2',
    ) as DestinationCoordinate).coordinate;
    expect(coordinate.latitude, 22.3);
    expect(coordinate.longitude, 114.2);
    expect(
      DestinationInput.parse(
        'https://www.google.com/maps/search/?api=1&query=22.3%2C114.2',
      ),
      isA<DestinationCoordinate>(),
    );
    for (final text in [
      'https://maps.app.goo.gl/example',
      'https://goo.gl/maps/example',
      'https://maps.apple.com/shorten/example',
      'https://evil.example/?q=Kwun+Tong',
      'https://maps.apple.com.evil.example/?q=Kwun+Tong',
      'https://evil.example@maps.apple.com/?q=Kwun+Tong',
      'https://www.google.com/maps/@22.3,114.2,17z',
      'https://maps.apple.com/?q=First&q=Second',
      'https://maps.apple.com/?ll=22.3,999',
      'https://maps.apple.com/?ll=40,-73',
      'https://maps.apple.com/?q=https://evil.example',
    ]) {
      expect(
        DestinationInput.parse(text),
        isA<DestinationRejected>(),
        reason: text,
      );
    }
  });

  test(
    'native alternate contract is separate from singular MapKit route lookup',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('fixture/navigation');
      final methods = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        return call.method == 'calculateRouteAlternatives'
            ? [
                candidate('first').toMap(),
                candidate('second', alternate: true).toMap(),
              ]
            : candidate('single').toMap();
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final service = NativeNavigationServices(
        MapProvider.apple,
        channel: channel,
      );
      final options = await service.calculateAlternatives(
        f.point(0),
        f.place(),
      );
      expect(options.map((r) => r.id), ['first', 'second']);
      expect((await service.calculate(f.point(0), f.place())).id, 'single');
      expect(methods, ['calculateRouteAlternatives', 'calculateRoute']);
    },
  );

  test(
    'fresh provider order/IDs cannot silently replace a reviewed alternate',
    () async {
      final services = CandidateService();
      final nav = controller(services);
      addTearDown(nav.dispose);
      await nav.select(f.place());
      expect(nav.state, NavigationState.preview);
      expect(nav.route!.id, 'first');
      expect(nav.routeCandidates.length, 2);
      expect(services.starts, 0);
      nav.selectRouteCandidate(1);
      expect(nav.route!.id, 'second');
      services.candidates = [
        candidate('new-second', alternate: true),
        candidate('new-first'),
      ];
      await nav.start();
      expect(nav.hasDirection, isFalse);
      matchCurrentRoute(services, nav);
      expect(nav.state, NavigationState.navigating);
      expect(nav.session!.route.id, 'new-second');
      expect(services.comparisons, 2);
      expect(services.calculations, 0);
      expect(services.starts, 1);
    },
  );

  test('disappearing or changed candidate requires a fresh preview; no automatic start', () async {
    final services = CandidateService();
    final nav = controller(services);
    addTearDown(nav.dispose);
    await nav.select(f.place());
    nav.selectRouteCandidate(1);
    services.candidates = [candidate('only-current')];
    await nav.start();
    expect(nav.state, NavigationState.preview);
    expect(nav.hasTask, isFalse);
    expect(nav.route!.id, 'only-current');
    expect(nav.message, contains('重新核對'));
    expect(services.starts, 0);
    services.candidates = [candidate('current-refreshed')];
    await nav.start();
    expect(nav.session!.route.id, 'current-refreshed');
    expect(services.starts, 1);
    expect(services.comparisons, 3);
  });

  test('one displayed option is still rechecked; duplicate and incompatible candidates rejected', () async {
    final services = CandidateService();
    final nav = controller(services);
    addTearDown(nav.dispose);
    services.candidates = [
      candidate('a'),
      candidate('duplicate'),
      candidate('wrong', provider: MapProvider.google),
    ];
    await nav.select(f.place());
    expect(nav.routeCandidates.length, 1);
    await nav.start();
    // A single displayed option still binds the first start to its geometry.
    expect(services.calculations, 0);
    expect(services.comparisons, 2);
    expect(services.starts, 1);
  });

  testWidgets(
    'paste destination, disambiguate, compare and listen to one step, then explicitly start',
    (tester) async {
      final services = CandidateService();
      final nav = controller(services);
      final speaker = f.RecordingNavigationSpeaker();
      final settings = AppSettings.memory();
      await settings.setNavigationRecognition(false);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NavigationPage(
              settings: settings,
              controller: nav,
              speech: f.SilentSpeech(),
              speaker: speaker,
              mapBuilder: (route, _) => Text('map ${route?.id}'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      Future<void> search(String input) async {
        await tester.enterText(field, input);
        await tester.tap(find.text('搜尋'));
        await tester.pumpAndSettle();
      }

      await search('https://www.google.com/maps/search/?api=1&query=Kwun+Tong');
      expect(services.queries, ['Kwun Tong']);
      expect(find.text('測試目的地'), findsNWidgets(2));
      expect(nav.destination, isNull);
      expect(services.starts, 0);
      await tester.tap(find.textContaining('另一個測試地址'));
      await tester.pumpAndSettle();
      expect(nav.destination!.id, 'other');
      expect(nav.state, NavigationState.preview);
      expect(find.text('比較候選路線'), findsOneWidget);
      final second = find.text('路線 2');
      await tester.ensureVisible(second);
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(nav.route!.id, 'second');
      final detail = find.text('路線詳情');
      await tester.scrollUntilVisible(
        detail,
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('navigation-home')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(detail);
      await tester.pumpAndSettle();
      final step = find.byTooltip('試聽第 1 步');
      await tester.ensureVisible(step);
      await tester.tap(step);
      await tester.pumpAndSettle();
      expect(speaker.words, contains('沿備選路線前進'));
      expect(nav.hasTask, isFalse);
      expect(services.starts, 0);
      final start = find.text('開始導航');
      await tester.ensureVisible(start);
      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(nav.session!.route.id, 'second');
      expect(services.starts, 1);
      final startCue = speaker.words.where((s) => s.startsWith('開始戶外導航，目的地：'));
      expect(startCue, hasLength(1));
      expect(startCue.single, contains('測試目的地'));
      expect(startCue.single, contains('等緊新定位'));
      // One explicitly requested preview is already in the history.
      // The start must not repeat it until the walking evidence is valid.
      final matchingDirections = speaker.words.where(
        (s) => s.contains('沿備選路線前進'),
      );
      expect(matchingDirections, hasLength(1));
      matchCurrentRoute(services, nav, course: 66);
      await tester.pumpAndSettle();
      expect(startCue, hasLength(1));
      expect(matchingDirections, hasLength(2));
      await tester.runAsync(() async {
        await nav.pause();
        await nav.start();
      });
      expect(nav.hasDirection, isFalse);
      matchCurrentRoute(services, nav, course: 66);
      await tester.pumpAndSettle();
      expect(
        speaker.words.where((s) => s.startsWith('開始戶外導航，目的地：')),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'coordinate goes only to unverified preview, short link clears it without a provider search',
    (tester) async {
      final services = CandidateService();
      final nav = controller(services);
      final settings = AppSettings.memory();
      await settings.setNavigationRecognition(false);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NavigationPage(
              settings: settings,
              controller: nav,
              speech: f.SilentSpeech(),
              speaker: f.RecordingNavigationSpeaker(),
              mapBuilder: (_, _) => const SizedBox(height: 20),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final end = f.point(200);
      Future<void> search(String input) async {
        await tester.enterText(find.byType(TextField), input);
        await tester.tap(find.text('搜尋'));
        await tester.pumpAndSettle();
      }

      await search(
        'https://maps.apple.com/?ll=${end.latitude},${end.longitude}',
      );
      expect(nav.state, NavigationState.preview);
      expect(nav.destination!.id, startsWith('coordinate/'));
      expect(nav.destination!.name, contains('未核實'));
      expect(services.queries, isEmpty);
      expect(services.starts, 0);
      // Selected previews focus on route confirmation; explicitly return to
      // destination search before attempting a different map link.
      expect(find.byType(TextField), findsNothing);
      final modify = find.text('修改目的地');
      if (modify.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          modify,
          120,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await tester.ensureVisible(modify);
      await tester.tap(modify);
      await tester.pumpAndSettle();
      expect(nav.destination, isNull);
      await search('https://maps.app.goo.gl/opaque');
      expect(nav.destination, isNull);
      expect(nav.route, isNull);
      expect(nav.message, contains('短連結'));
      expect(services.queries, isEmpty);
      expect(services.starts, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
}
