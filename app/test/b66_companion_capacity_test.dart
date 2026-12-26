import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/route_memory/route_package.dart';

import 'g64_d3_outdoor_history_test.dart' show HistoryFixture;
import 'outdoor_route_fixtures.dart' show at;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'storage preflight at eight versions of one recorded covered walk',
    () async {
      final h = HistoryFixture();
      await h.prepare();
      addTearDown(h.dispose);
      final owner = h.store;
      for (int i = 3; i <= 8; i++) {
        final e = await h.entry;
        final last = await owner.read(e);
        final next = await owner.saveRevision(
          e,
          last,
          last.document.outdoor!.withManualGapConnection(
            0,
            connected: i.isEven,
            confirmedAt: at(100 + i),
          ),
        );
        expect(next.version, i);
      }
      final entry = await h.entry;
      final s = await owner.read(entry);
      await expectLater(
        owner.checkRevisionRoom(entry, s),
        throwsA(
          isA<RouteStoreFailure>().having(
            (e) => e.problem,
            "preflight",
            RouteProblem.capacity,
          ),
        ),
      );

      await expectLater(
        owner.saveRevision(
          entry,
          s,
          s.document.outdoor!.withManualGapConnection(0, connected: false),
        ),
        throwsA(
          isA<RouteStoreFailure>().having(
            (e) => e.problem,
            'capacity',
            RouteProblem.capacity,
          ),
        ),
      );
      expect((await h.entry).versions.length, 8);
      expect((await owner.read(await h.entry)).manifestSha, s.manifestSha);
      debugPrint('AUDIT ninth write rejected with capacity, existing eight intact.');
    },
  );
}
