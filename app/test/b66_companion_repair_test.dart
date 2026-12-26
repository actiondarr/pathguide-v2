import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_gap_repair.dart';
import 'package:pathguide/route_memory/route_repair_analysis.dart';

import 'g111_multi_lift_engine_test.dart' show graph;
import 'g110_indoor_return_test.dart' show ReturnFixture;
import 'g62_h2_covered_schema_test.dart' as roof;
import 'g19_outdoor_gap_repair_test.dart' as gps;

void main() {
  test('D2 two closures preserve affected detour origin', () {
    final first = graph(direct: true)
        .withPassageStatus('direct1', blocked: true);
    expect(first.route('start', 'shop3')!.any((s) => s.id == 'walk1'), true);
    final second = first.withPassageStatus('walk1', blocked: true);
    expect(second.route('start', 'shop3'), null);
    final result = RouteRepairAnalysis.mall(second);
    final walk = result.items.singleWhere((i) => i.targetId == 'walk1');
    debugPrint('AUDIT walk1 closures ${walk.journeys}');
    expect(
      walk.journeys.any((j) => j.originId == 'start' && j.shopId == 'shop3'),
      true,
    );
  });
  test('D2 recorded return still exists after read-only shop report', () {
    final f = ReturnFixture();
    final a = f.fork.bookShop.id;
    final report = RouteRepairAnalysis.mall(f.map, reportedShopIds: {a});
    final r = report.items.singleWhere(
      (i) => i.kind == RepairIssueKind.reportedShop,
    );
    expect(r.journeys.any((j) => j.isReturn), true);
    debugPrint(
      'AUDIT report hasReturn=true groupedWithoutReturn=${report.shopsWithoutReturn.contains(a)}',
    );
    expect(
      report.shopsWithoutReturn.contains(a),
      false,
      reason: 'UI says no recorded return, not pending review',
    );
  });
  test('D2 previously complete visual evidence after real GPS repair', () {
    final p = roof.passage(), t = roof.trackWith([p]);
    expect(p.usableFor(t), true);
    final s = OutdoorGapRepairSession(source: t, leftSegment: 0);
    gps.observe(s, 40, 20, speed: 0);
    gps.observe(s, 41, 20, speed: 0);
    for (int i = 1; i <= 8; i++) {
      gps.observe(s, 41 + 3 * i, 20 + 5 * i);
    }
    gps.observe(s, 66, 60, speed: 0);
    gps.observe(s, 67, 60, speed: 0);
    expect(s.phase, OutdoorGapRepairPhase.ready);
    final repaired = s.repairedCopy();
    expect(repaired.coveredPassages.single.toMap(), p.toMap());
    final r = RouteRepairAnalysis.outdoor(repaired);
    debugPrint(
      'AUDIT visual passage preserved. GPS joins=${repaired.gapRepairs.length} issues=${r.items.map((i) => i.kind)}',
    );
    expect(
      r.items.any((i) => i.kind == RepairIssueKind.incompleteCovered),
      false,
    );
  });
}
