import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_topology_page.dart';

import 'g60_p3_guided_extension_test.dart' show disk;
import 'g60_p4_companion_journey_test.dart' show Journey;
import 'g64_d3_mall_history_test.dart' show seed;
import 'support/g15_capture.dart' show captureG15;
import 'support/g60_guided_fixture.dart';

Future<void> _show(WidgetTester t, Finder f, {double delta = 145}) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      f,
      delta,
      scrollable: find.byType(Scrollable).first,
    );
  }
  expect(f, findsOneWidget);
  await Scrollable.ensureVisible(f.evaluate().single, alignment: .3);
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await _show(t, f);
  expect(f.hitTestable(), findsOneWidget);
  await t.tap(f);
  await t.pump(const Duration(milliseconds: 350));
}

void main() {
  for (final english in [false, true]) {
    for (final display in ['normal', 'small', 'double']) {
      testWidgets(
        'G73 managed mall real availability, closure and historical impact screens ${english ? 'en' : 'zh'} $display',
        (t) async {
          final tag = '${english ? 'en' : 'zh'}-$display';
          final h = G60GuidedHost(
            t,
            mapName: '測試商場',
            english: english,
            smallNormal: display == 'small',
            compact: display == 'double',
          );
          final j = Journey(h, typeAll: false);
          await h.setup();
          String l(String a, String b) => english ? b : a;
          final semantics = t.ensureSemantics();
          try {
            final v = await disk(t, () => seed(h.store));
            await h.showManagement();
            final row = find.text(v.next.map.name);
            await h.wait(row);
            await _show(t, row);
            await t.longPress(row);
            await t.pump(const Duration(milliseconds: 400));
            await h.wait(find.byType(MallTopologyPage));
            await _tap(
              t,
              find.byKey(const ValueKey('mall-destination-review')),
            );
            final out = find.byKey(const ValueKey('mall-assessment-outbound'));
            await _show(t, out);
            await captureG15(t, 'g73-managed-outbound-$tag');
            final back = find.byKey(const ValueKey('mall-assessment-return'));
            await _show(t, back);
            await captureG15(t, 'g73-managed-return-$tag');
            await t.pageBack();
            await t.pump(const Duration(milliseconds: 400));
            await _tap(t, row);
            await h.wait(find.byType(TextField));
            final search = find.byType(TextField);
            await _show(t, search);
            await t.showKeyboard(search);
            await t.enterText(search, '書店');
            await t.pump();
            expect(
              t
                  .widget<EditableText>(
                    find.descendant(
                      of: search,
                      matching: find.byType(EditableText),
                    ),
                  )
                  .controller
                  .text,
              '書店',
            );
            await t.enterText(search, '');
            FocusManager.instance.primaryFocus?.unfocus();
            t.testTextInput.hide();
            await t.pump();
            await _tap(t, find.text(l('管理定向路段', 'Manage directed passages')));
            final edge = v.next.map.segments[v.bookId]!;
            final route =
                '${v.next.map.nodes[edge.fromId]!.name} → ${v.next.map.nodes[edge.toId]!.name}';
            await j.press(route, route);
            await h.wait(find.byType(AlertDialog));
            await _tap(
              t,
              find.text(l('只記錄問題（今次核對）', 'Note issue for this review only')),
            );
            final noted = find.byKey(const ValueKey('mall-change-receipt'));
            await h.wait(noted);
            await _show(t, noted);
            await captureG15(t, 'g73-managed-report-no-closure-$tag');
            expect(
              (await disk(
                t,
                () => h.store.readCurrent(v.next.map.id),
              )).revision,
              v.next.revision,
            );
            await j.press(route, route);
            await h.wait(find.byType(AlertDialog));
            final verified = find.text(l('已核實封閉', 'Verified closed'));
            await _show(t, verified);
            expect(
              t.getSemantics(verified).getSemanticsData().label,
              contains(l('已核實封閉', 'Verified closed')),
            );
            await captureG15(t, 'g73-managed-closure-confirm-$tag');
            await _tap(t, find.text(l('已核實封閉', 'Verified closed')));
            final repair = find.byKey(
              const ValueKey('mall-closure-record-alternative'),
            );
            await h.wait(repair);
            await _show(t, repair);
            await captureG15(t, 'g73-managed-closure-repair-$tag');
            final current = await disk(
              t,
              () => h.store.readCurrent(v.next.map.id),
            );
            expect(current.map.segments[v.bookId]!.blocked, isTrue);
            // The history section precedes the expanded passage list. On
            // small screens it is lazily rebuilt by scrolling back up.
            final history = find.byKey(const ValueKey('mall-history-open'));
            await _show(t, history, delta: -145);
            await _tap(t, history);
            final view = find.byKey(
              ValueKey('mall-history-view-${v.old.version}'),
            );
            await h.wait(view);
            await _tap(t, view);
            await h.wait(find.byType(MallTopologyPage));
            await t.pump(const Duration(milliseconds: 450));
            await captureG15(t, 'g73-managed-history-view-only-$tag');
            final topBack = find
                .descendant(
                  of: find.byType(MallTopologyPage),
                  matching: find.byType(BackButton),
                )
                .hitTestable();
            expect(topBack, findsOneWidget);
            await t.tap(topBack);
            await t.pump(const Duration(milliseconds: 400));
            final restore = find.byKey(
              ValueKey('mall-history-restore-${v.old.version}'),
            );
            await h.wait(restore);
            await _tap(t, restore);
            await h.wait(find.byType(AlertDialog));
            await captureG15(t, 'g73-managed-restore-impact-$tag');
            await _tap(t, find.text(l('取消', 'Cancel')));
            expect(
              (await disk(
                t,
                () => h.store.readCurrent(v.next.map.id),
              )).revision,
              current.revision,
            );
            expect(h.leases, 0);
            expect(t.takeException(), isNull);
          } finally {
            await h.close();
            semantics.dispose();
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }
}
