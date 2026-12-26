import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/outdoor_routes/outdoor_route_overview.dart';

import 'g61_outdoor_manual_gap_test.dart' show gapTrack, tap;
import 'support/g15_capture.dart';

void main() {
  testWidgets(
    'G compact English 2x continuity note has full semantic confirmation and reversible actual controls',
    (t) async {
      final theme = await g15CaptureTheme(t);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 568);
      addTearDown(t.view.reset);
      final semantics = t.ensureSemantics();
      try {
        var saves = 0;
        await t.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: OutdoorRoutePreviewPage(
              name: 'Outdoor recorded route',
              track: gapTrack(count: 3),
              english: true,
              onSaveManualConnections: (_) async {
                saves++;
              },
            ),
          ),
        );
        await t.pumpAndSettle();
        final first = find.byKey(const ValueKey('outdoor-manual-gap-0'));
        final confirm = find.byKey(
          const ValueKey('outdoor-manual-gap-confirm'),
        );
        final save = find.byKey(const ValueKey('outdoor-manual-gap-save-copy'));
        await tap(t, first);
        expect(find.text('Gap 1: physical confirmation'), findsOneWidget);
        expect(
          find.textContaining('No gap cues or line are created'),
          findsOneWidget,
        );
        expect(confirm.hitTestable(), findsOneWidget);
        expect(find.text('Cancel').hitTestable(), findsOneWidget);
        expect(find.text('Confirm walked'), findsOneWidget);
        expect(
          find.bySemanticsLabel(RegExp('I walked it, confirm continuity')),
          findsOneWidget,
        );
        await captureG15(t, 'g61-gap-english-compact-confirm');
        await tap(t, find.text('Cancel'));
        expect(find.text('Mark gap 1 as walked'), findsOneWidget);
        expect(save, findsNothing);
        await tap(t, first);
        await tap(t, confirm);
        expect(find.text('Remove walked note 1'), findsOneWidget);
        expect(save.hitTestable(), findsOneWidget);
        expect(
          find.bySemanticsLabel(RegExp('Save continuity note copy')),
          findsOneWidget,
        );
        await t.ensureVisible(first);
        await t.pumpAndSettle();
        await captureG15(t, 'g61-gap-english-compact-noted');
        await tap(t, first);
        expect(find.text('Revoke gap 1 note?'), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('Revoke note')), findsOneWidget);
        expect(confirm.hitTestable(), findsOneWidget);
        await tap(t, find.text('Cancel'));
        expect(find.text('Remove walked note 1'), findsOneWidget);
        await tap(t, first);
        await tap(t, confirm);
        expect(find.text('Mark gap 1 as walked'), findsOneWidget);
        expect(save, findsNothing);
        expect(saves, 0);
        expect(t.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );
}
