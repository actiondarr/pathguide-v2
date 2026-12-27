import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_controller.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';

import 'g68_controller_safety_test.dart' show ManualTimer, epoch;
import 'navigation_test.dart' as f;

void main() {
  for (final reader in [false, true]) {
    testWidgets(
      'P0-02 actual navigation screen rejects expired off-route pair reader=$reader',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(430, 932);
        addTearDown(t.view.reset);
        final source = f.Services(), voice = f.RecordingNavigationSpeaker();
        final ax = <String>[];
        final bus =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        bus.setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility,
          (msg) async {
            if (msg is Map && msg['type'] == 'announce') {
              ax.add(msg['data']['message'] as String);
            }
            return null;
          },
        );
        addTearDown(
          () => bus.setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          ),
        );
        late ManualTimer timer;
        final controller = NavigationController(
          searchService: source,
          routeService: source,
          location: source,
          store: f.MemoryStore(),
          clock: () => source.now,
          wallClock: () => epoch.add(source.now),
          periodicTimer: (period, callback) =>
              timer = ManualTimer(period, callback),
        );
        final settings = AppSettings.memory();
        await settings.setNavigationRecognition(false);
        await t.pumpWidget(
          MaterialApp(
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(
                ctx,
              ).copyWith(accessibleNavigation: reader, supportsAnnounce: true),
              child: child!,
            ),
            home: Scaffold(
              body: NavigationPage(
                settings: settings,
                controller: controller,
                speaker: voice,
                speech: f.SilentSpeech(),
                mapBuilder: (_, _) => const SizedBox(),
              ),
            ),
          ),
        );
        Future<void> send(
          int receipt, {
          int? measured,
          double north = 0,
          double east = 0,
          double? course,
        }) async {
          final stamp = Duration(milliseconds: measured ?? receipt);
          source.now = Duration(milliseconds: receipt);
          source.stream.add(
            LocationFix(
              coordinate: f.point(east, north),
              accuracy: 5,
              sampledAt: epoch.add(stamp),
              receivedAt: source.now,
              ageSeconds: (source.now - stamp).inMicroseconds / 1e6,
              course: course,
              courseAccuracy: course == null ? null : 3,
              speed: course == null ? null : 1,
              speedAccuracy: course == null ? null : .2,
            ),
          );
          await t.pumpAndSettle();
        }

        try {
          await controller.select(f.place());
          await t.pumpAndSettle();
          final start = find.byKey(const ValueKey('outdoor-preview-start'));
          await t.ensureVisible(start);
          await t.tap(start);
          await t.pumpAndSettle();
          await send(1000);
          await send(2000);
          expect(controller.hasRouteMatch, true);
          expect(controller.hasDirection, false);
          await send(2300, east: .2, course: 90);
          expect(controller.hasDirection, false);
          await send(2700, east: .6, course: 90);
          expect(controller.hasDirection, true);
          await send(3000, north: 22);
          expect(controller.hasDirection, isFalse);
          source.now = const Duration(milliseconds: 13001);
          if (reader) timer.fire();
          await t.pumpAndSettle();
          final v = voice.words.length, a = ax.length;
          await send(13100, measured: 4000);
          await send(13200, measured: 5000);
          final card = t.widget<GuideStatus>(find.byType(GuideStatus)).message;
          final publication = [card, ...voice.words.skip(v), ...ax.skip(a)];
          final blocked = !controller.hasDirection;
          // This is an actual widget, not the controller nextInstruction text.
          // A known test route's movement phrase must be absent from all outlets.
          debugPrint(
            'AUDIT P0-02 reader=$reader blocked=$blocked publication=$publication entranceFixes=${controller.entranceFixes.length}',
          );
          expect(controller.entranceFixes, isEmpty);
          expect(blocked, true);
          expect(publication.where((m) => m.contains('測試街')), isEmpty);
          await send(14000);
          expect(controller.hasDirection, false);
          await send(15000);
          expect(controller.hasRouteMatch, true);
          expect(controller.hasDirection, false);
          await send(16000, east: 1, course: 90);
          expect(controller.hasDirection, false);
          await send(17000, east: 2, course: 90);
          expect(controller.hasDirection, true);
          expect(
            t.widget<GuideStatus>(find.byType(GuideStatus)).message,
            contains('測試街'),
          );
        } finally {
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
          await source.stream.close();
        }
      },
    );
  }
}
