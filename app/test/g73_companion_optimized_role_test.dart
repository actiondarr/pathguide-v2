import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'g60_p4_companion_journey_test.dart' show Journey;
import 'support/g60_guided_fixture.dart';

class CountingRoutes extends NavigatorObserver {
  final events = <String>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    events.add('enter:${route.runtimeType}');
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    events.add('back:${route.runtimeType}');
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    events.add('replace:${newRoute.runtimeType}');
  }
}

void main() {
  testWidgets(
    'G73 fair three-floor, two-shop role including actual route/sheet transitions',
    (t) async {
      final counter = CountingRoutes();
      final h = G60GuidedHost(t, mapName: '驗收測試商場', routeObserver: counter);
      await h.setup();
      final j = Journey(h, typeAll: false, guidedShortcuts: true);
      final sem = t.ensureSemantics();
      try {
        await j.record();
        final enters = counter.events
            .where((s) => s.startsWith('enter:'))
            .length;
        final backs = counter.events.where((s) => s.startsWith('back:')).length;
        debugPrintSynchronously(
          'G73_FAIR new-guided taps=${h.taps} inputs=${h.inputs} enters=$enters backs=$backs events=${counter.events.join(",")}',
        );
        await j.navigate();
        expect(t.takeException(), isNull);
      } finally {
        await h.close();
        j.preview.dispose();
        sem.dispose();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  if (const bool.fromEnvironment('PATHGUIDE_G73_SCREEN_SWEEP')) {
    for (final en in [false, true]) {
      for (final (small, large) in [
        (false, false),
        (true, false),
        (true, true),
      ]) {
        testWidgets(
          'G73 home-to-reopened recording ${en ? "en" : "zh"} ${small ? 320 : 430} scale=${large ? 2 : 1}',
          (t) async {
            final h = G60GuidedHost(
              t,
              mapName: '驗收測試商場',
              english: en,
              compact: large,
              smallNormal: small && !large,
            );
            await h.setup();
            final j = Journey(h, typeAll: false, guidedShortcuts: true);
            final sem = t.ensureSemantics();
            try {
              await j.record(fromHome: true);
              expect(j.map.shops, hasLength(2));
              expect(j.map.lifts, hasLength(2));
              expect(j.saved.views, hasLength(14));
              expect(t.takeException(), isNull);
            } finally {
              await h.close();
              j.preview.dispose();
              sem.dispose();
            }
          },
          variant: TargetPlatformVariant.only(TargetPlatform.iOS),
        );
      }
    }
  }
}
