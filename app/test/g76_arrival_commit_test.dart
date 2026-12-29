import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_camera.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_return_page.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g75_mall_safety_ui_test.dart' show IndoorSafetyUi;
import 'support/g15_capture.dart';

class _ClockCamera extends MallCamera {
  Duration advance = Duration.zero;
  @override
  Duration get now => super.now + advance;
}

class _GatedVault extends TestVault {
  Completer<void>? holdRead;
  int held = 0;
  @override
  Future<List<int>?> read() async {
    final gate = holdRead;
    if (gate != null) {
      held++;
      await gate.future;
    }
    return super.read();
  }
}

// Delay the first visible frame, after synchronous Navigator.push.
class _ObservePush extends NavigatorObserver {
  VoidCallback? nextPush;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final next = nextPush;
    nextPush = null;
    next?.call();
    super.didPush(route, previousRoute);
  }
}

// Exercise actual controls, comparison, storage, system announcement and TTS
// channels. No navigation state writes and no artificial walking while stopped.
void main() {
  for (final returning in [false, true]) {
    for (final scenario in [
      'fresh',
      'stop-expired',
      'read-expired',
      if (returning) 'first-frame-expired',
      'resumed',
      'left-page',
    ]) {
      testWidgets('G76 arrival submit return=$returning $scenario', (t) async {
        final h = IndoorSafetyUi(t, english: false, compact: false);
        late final _ClockCamera camera;
        final vault = _GatedVault();
        final observer = _ObservePush();
        final stop = Completer<void>(), read = Completer<void>();
        await h.ready(
          createCamera: () => camera = _ClockCamera(),
          vault: vault,
          observer: observer,
          reader: returning,
        );
        try {
          await h.toFork();
          await h.frame(5, steps: 9, still: false);
          await h.frame(6, steps: 12);
          await h.frame(6, steps: 12);
          expect(find.textContaining(h.arrivalWords), findsOneWidget);
          await h.until(
            () => (returning ? h.ax : h.tts).any(
              (s) => s.contains(h.arrivalWords),
            ),
          );
          h.ax.clear();
          h.tts.clear();
          final stopCount = h.native.calls.where((c) => c == 'stop').length;
          h.native.beforeStop = () => stop.future;
          await t.tap(
            find.text(returning ? h.returnTrip : h.finish).hitTestable(),
          );
          await h.until(
            () => h.native.calls.where((c) => c == 'stop').length > stopCount,
          );
          if (scenario == 'stop-expired') {
            camera.advance += const Duration(milliseconds: 5200);
          }
          if (scenario == 'read-expired') vault.holdRead = read;
          if (scenario == 'resumed') {
            t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
            await t.pump();
            t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
            await t.pump();
          }
          if (scenario == 'left-page') {
            final context = t.element(find.byType(MallGuidancePage));
            Navigator.of(context).removeRoute(ModalRoute.of(context)!);
            await t.pumpAndSettle();
          }
          if (scenario == 'first-frame-expired') {
            observer.nextPush = () =>
                camera.advance += const Duration(milliseconds: 5200);
          }
          stop.complete();
          if (scenario == 'read-expired') {
            await h.until(() => vault.held > 0);
            camera.advance += const Duration(milliseconds: 5200);
            read.complete();
          }
          if (scenario == 'fresh') {
            if (returning) {
              await h.until(
                () => find.byType(MallReturnPage).evaluate().isNotEmpty,
              );
              expect(h.completed, 0);
            } else {
              await h.until(() => h.completed == 1);
            }
          } else {
            for (var i = 0; i < 60; i++) {
              await t.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 3)),
              );
              await t.pump(const Duration(milliseconds: 10));
            }
            expect(find.byType(MallReturnPage), findsNothing);
            expect(h.completed, 0);
            expect(find.textContaining(h.arrivalWords), findsNothing);
            expect(
              [...h.ax, ...h.tts].any((s) => s.contains(h.arrivalWords)),
              isFalse,
            );
            if (scenario != 'left-page') {
              expect(find.byType(MallGuidancePage), findsOneWidget);
              // Leaving is not a claim that the shop was reached.
              await h.tapText('結束導航');
              await h.until(
                () => find.byType(MallGuidancePage).evaluate().isEmpty,
              );
              expect(h.completed, 0);
            }
          }
        } finally {
          if (!stop.isCompleted) stop.complete();
          if (!read.isCompleted) read.complete();
          await h.close();
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    }
    testWidgets(
      'G76 contradictory floor during audible stop cannot spend an old arrival return=$returning',
      (t) async {
        final h = IndoorSafetyUi(t, english: false, compact: false);
        final voice = Completer<void>();
        await h.ready(reader: false);
        try {
          await h.toFork();
          await h.frame(5, steps: 9, still: false);
          await h.frame(6, steps: 12);
          await h.frame(6, steps: 12);
          await h.until(() => h.tts.any((s) => s.contains(h.arrivalWords)));
          var entered = false;
          h.beforeVoiceStop = () {
            entered = true;
            return voice.future;
          };
          h.tts.clear();
          h.ax.clear();
          await t.tap(
            find.text(returning ? h.returnTrip : h.finish).hitTestable(),
          );
          await h.until(() => entered);
          await h.frame(999, steps: 12, signs: ['L9']);
          h.noArrival();
          // Even a fresh legal arrival cannot adopt a different pending action.
          await h.frame(6, steps: 12);
          expect(find.text(h.finish), findsNothing);
          await h.frame(6, steps: 12);
          expect(find.text(h.finish), findsNothing);
          await h.frame(6, steps: 12, signs: ['G/F']);
          expect(find.text(h.finish), findsNothing);
          await h.frame(6, steps: 12);
          expect(find.text(h.finish), findsOneWidget);
          h.beforeVoiceStop = null;
          voice.complete();
          for (var i = 0; i < 40; i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 3)),
            );
            await t.pump(const Duration(milliseconds: 10));
          }
          expect(h.completed, 0);
          expect(find.byType(MallReturnPage), findsNothing);
          expect(find.byType(MallGuidancePage), findsOneWidget);
          expect(
            [...h.ax, ...h.tts].any((s) => s.contains(h.arrivalWords)),
            isFalse,
          );
          if (returning) {
            // Withdraw the newly confirmed door once more. A cached action
            // cancellation must not continue to describe it as confirmed.
            await h.tapText('再確認入口');
            await h.tapTool('暫停導航並求助');
            await h.until(() => find.byType(AlertDialog).evaluate().isNotEmpty);
            await h.tapText('關閉求助');
            await t.pumpAndSettle();
            expect(
              find.byWidgetPredicate(
                (w) =>
                    w is Semantics &&
                    w.properties.label?.contains('店門已重新核對') == true,
              ),
              findsNothing,
            );
            await h.tapText('重新定位並繼續');
            await h.until(
              () =>
                  find.byType(MallGuidancePage).evaluate().isNotEmpty &&
                  h.native.calls.where((c) => c == 'start').length >= 2,
            );
            await h.frame(6, steps: 12);
            h.noArrival();
            await h.frame(6, steps: 12);
          }
          // Already re-established physical evidence can be used by a new
          // deliberate action. No extra steps, frame or direct engine call.
          await h.tapText(returning ? h.returnTrip : h.finish);
          if (returning) {
            await h.until(
              () => find.byType(MallReturnPage).evaluate().isNotEmpty,
            );
          } else {
            await h.until(() => h.completed == 1);
          }
        } finally {
          if (!voice.isCompleted) voice.complete();
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
  for (final english in [false, true]) {
    for (final compact in [false, true]) {
      for (final large in [false, true]) {
        testWidgets(
          'G76 real arrival/expired recovery visible english=$english compact=$compact large=$large',
          (t) async {
            final h = IndoorSafetyUi(
              t,
              english: english,
              compact: compact,
              large: large,
            );
            late final _ClockCamera camera;
            await h.ready(
              createCamera: () => camera = _ClockCamera(),
              reader: true,
            );
            try {
              await h.toFork();
              await h.frame(5, steps: 9, still: false);
              await h.frame(6, steps: 12);
              await h.frame(6, steps: 12);
              expect(find.textContaining(h.arrivalWords), findsOneWidget);
              final action = find.text(h.returnTrip);
              expect(action.hitTestable(), findsOneWidget);
              await captureG15(t, 'g76-${h.layout}-arrived');
              h.native.beforeStop = () async {
                camera.advance += const Duration(milliseconds: 5200);
              };
              await t.tap(action);
              final notice = h.l(
                '未確認到店。請停低，重新核對店門。你亦可以結束導航。',
                'Arrival not confirmed. Stop and recheck the shop entrance, or end guidance.',
              );
              final short = h.l('未確認到店。請停低。', 'Stop. Arrival not confirmed.');
              await h.until(() => find.text(short).evaluate().isNotEmpty);
              expect(
                find.byWidgetPredicate(
                  (w) => w is Semantics && w.properties.label == notice,
                ),
                findsOneWidget,
              );
              h.noArrival();
              final recover = find.text(h.l('重新核對店門', 'Recheck shop entrance'));
              expect(recover.hitTestable(), findsOneWidget);
              expect(
                find.text(h.l('結束導航', 'End guidance')).hitTestable(),
                findsOneWidget,
              );
              await t.pump(const Duration(milliseconds: 220));
              await captureG15(t, 'g76-${h.layout}-arrival-withdrawn');
              if (large) {
                h.native.beforeStop = null;
                final starts = h.native.calls.where((c) => c == 'start').length;
                await h.tapText(h.l('重新核對店門', 'Recheck shop entrance'));
                await h.until(
                  () =>
                      h.native.calls.where((c) => c == 'start').length ==
                      starts + 1,
                );
                h.noArrival();
                await h.frame(6, steps: 12);
                h.noArrival();
                await h.frame(6, steps: 12);
                expect(find.textContaining(h.arrivalWords), findsOneWidget);
                return;
              }
              await h.tapText(h.l('結束導航', 'End guidance'));
              await h.until(
                () => find.byType(MallGuidancePage).evaluate().isEmpty,
              );
              expect(h.completed, 0);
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
