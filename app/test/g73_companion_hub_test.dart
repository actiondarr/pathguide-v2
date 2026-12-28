import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/navigation/navigation_hub_page.dart';
import 'package:pathguide/settings/app_settings.dart';

void main() {
  for (final drafts in [false, true]) {
    testWidgets(
      'companion task entry: ${drafts ? 'actual drafts' : 'empty storage'}',
      (t) async {
        final s = AppSettings.memory();
        addTearDown(s.dispose);
        final calls = <String>[];
        await t.pumpWidget(
          MaterialApp(
            home: RouteManagementPage(
              settings: s,
              loadDrafts: () async => (indoor: drafts ? 1 : 0, outdoor: 0),
              onRecordOutdoor: () => calls.add('outdoor'),
              onRecordIndoor: () => calls.add('record'),
              onAddDestination: () => calls.add('extend'),
              onCheckMall: () => calls.add('check'),
              onUpdateMall: () => calls.add('repair'),
              onManageOutdoor: () => calls.add('out'),
              onManageMall: () => calls.add('maps'),
              onManageFloorLift: () => calls.add('lift'),
              onOutdoorDrafts: () => calls.add('out-draft'),
              onIndoorDrafts: () => calls.add('in-draft'),
            ),
          ),
        );
        await t.pumpAndSettle();
        Future<void> select(String label) async {
          final f = find.text(label);
          await t.ensureVisible(f);
          await t.pumpAndSettle();
          await t.tap(f);
          await t.pumpAndSettle();
        }

        expect(find.text('繼續未完成錄製'), drafts ? findsOneWidget : findsNothing);
        if (drafts) await select('繼續未完成錄製');
        await select('加入新目的地');
        await select('更新已有路線');
        await select('商場封路、搬舖或補錄');
        await select('檢查已錄路線');
        await select('商場目的地及去回程');
        expect(calls, [if (drafts) 'in-draft', 'extend', 'repair', 'check']);
        expect(t.takeException(), isNull);
      },
    );
  }
}
