import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_camera.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_share_cloud.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/mall/mall_recording.dart';
import 'package:pathguide/mall/mall_return_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'g110_indoor_return_test.dart' show ReturnFixture;
import 'mall_page_test.dart' show waitFor, tapLabel;
import 'mall_page_test.dart' show analyzeReply, photoReply;
import 'mall_share_package_test.dart' show localVision;
import 'route_camera_fixture.dart';
import 'support/mall_fixture.dart';
import 'support/pump_real_io.dart';

class _Clock extends MallCamera {
  Duration value = Duration.zero;
  @override
  Duration get now => value;
}

class _Cloud extends MallShareCloud {
  final signals = StreamController<MallSnapshotAccess>.broadcast(sync: true);
  final accounts = StreamController<String?>.broadcast(sync: true);
  String? user = 'recipient';
  @override
  Stream<String?> get accountChanges => accounts.stream;
  void switchTo(String? uid) {
    user = uid;
    accounts.add(uid);
  }

  void roundTrip() {
    switchTo('another-reader');
    switchTo('recipient');
  }

  int checks = 0;
  Completer<MallSnapshotAccess>? hold;
  @override
  String? get currentUid => user;
  @override
  Stream<MallSnapshotAccess> watchSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
  }) async* {
    yield MallSnapshotAccess.allowed;
    yield* signals.stream;
  }

  @override
  Future<MallSnapshotAccess> checkSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
    required String digest,
  }) async {
    checks++;
    return hold == null ? MallSnapshotAccess.allowed : await hold!.future;
  }
}

class _Trip {
  _Trip(this.t, {bool hasReturn = false, this.shared = true})
    : fork = hasReturn ? ReturnFixture().fork : MallFork();
  final WidgetTester t;
  final bool shared;
  final cloud = _Cloud();
  late final _Clock clock;
  final MallFork fork;
  final settings = AppSettings.memory();
  late final MallStore store;
  late final MallSavedMap copy;
  late final RouteNativeFixture native;
  int before = 0, compared = 0, seq = 0, finished = 0;
  (String, int)? next;
  late String current;
  bool delayAudio = false;
  Completer<void>? delayed;
  final tts = <String>[], ax = <String>[];
  final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
      .readAsBytesSync();

  Future<void> open({
    bool defer = false,
    bool reader = true,
    bool invalidateParent = false,
  }) async {
    await settings.setNavigationRecognition(false);
    addTearDown(settings.dispose);
    addTearDown(cloud.signals.close);
    addTearDown(cloud.accounts.close);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final (dir, repo, saved) = (await t.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('g75-lease-clock-');
      final publisher = await MallStore.open(
        root: Directory('${root.path}/publisher'),
        vault: TestVault(),
        shareCloud: cloud,
      );
      await publisher.saveRecording(fork.recording);
      if (!shared) {
        return (root, publisher, await publisher.readCurrent(fork.map.id));
      }
      final receiver = await MallStore.open(
        root: Directory('${root.path}/reader'),
        vault: TestVault(),
        shareCloud: cloud,
      );
      final bytes = await publisher.exportShared(fork.map.id);
      final map = await receiver.importShared(
        bytes,
        confirmedDigest: receiver.previewShared(bytes).digest,
        analyzeOnReceiver: localVision,
        cloudOwnerUid: 'sender',
        cloudShareId: 'b' * 32,
        cloudVersion: 1,
      );
      return (root, receiver, map);
    }))!;
    store = repo;
    copy = saved;
    addTearDown(() => dir.delete(recursive: true));
    native = RouteNativeFixture()
      ..changeCapture = (initial) {
        final request = next;
        if (request == null) return {'status': 'no_frame'};
        next = null;
        current = request.$1;
        final f = photoReply(initial, grid, ++seq, steps: request.$2);
        (f['header'] as Map)['stationaryHostSeconds'] = 100.0 + seq - .05;
        return f;
      };
    native.attach();
    clock = _Clock();
    addTearDown(native.detach);
    const channel = MethodChannel('hk.pathguide/route_landmark');
    final messenger = native.messenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'cancel') return null;
      final args = Map<String, Object?>.from(call.arguments as Map);
      if (call.method == 'analyze') {
        final view = copy.views.singleWhere((v) => v.viewId == current);
        return analyzeReply(args, copy.media[view.featureSha]!, text: const []);
      }
      expect(call.method, 'compare');
      compared++;
      return {
        ...args,
        'status': 'ok',
        'distances': [
          for (final x in (args['references'] as List).cast<Uint8List>())
            listEquals(x, args['query'] as Uint8List) ? 2.0 : 20.0,
        ],
      };
    });
    const voice = MethodChannel('flutter_tts');
    messenger.setMockMethodCallHandler(voice, (call) async {
      if (delayAudio && call.method == 'setSharedInstance') {
        delayAudio = false;
        await (delayed = Completer<void>()).future;
      }
      if (call.method == 'getLanguages') return ['zh-HK', 'en-US'];
      if (call.method == 'speak') {
        tts.add(call.arguments as String);
        scheduleMicrotask(
          () => messenger.handlePlatformMessage(
            voice.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('speak.onComplete'),
            ),
            (_) {},
          ),
        );
      }
      return 1;
    });
    messenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (message) async {
        if (message is Map && message['type'] == 'announce') {
          ax.add(message['data']['message'] as String);
        }
        return null;
      },
    );
    addTearDown(() {
      if (delayed?.isCompleted == false) delayed!.complete();
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(voice, null);
      messenger.setMockDecodedMessageHandler<dynamic>(
        SystemChannels.accessibility,
        null,
      );
      t.platformDispatcher.clearAccessibilityFeaturesTestValue();
    });
    setReader(reader);
    before = cloud.checks;
    MallCloudAccountScope? parent;
    if (invalidateParent) {
      parent = store.cloudAccountScope();
      addTearDown(parent.dispose);
      expect(parent.valid, isTrue);
      // Parent witnessed the transition before the new route's initState.
      cloud.roundTrip();
      expect(parent.valid, isFalse);
    }
    if (defer) cloud.hold = Completer<MallSnapshotAccess>();
    await t.pumpWidget(
      MaterialApp(
        home: MallGuidancePage(
          settings: settings,
          store: store,
          saved: copy,
          parentAccountScope: parent,
          startId: fork.start.id,
          shopId: fork.bookShop.id,
          recognize: false,
          sharedCamera: clock,
          previewBuilder: (_) => Image.memory(grid, fit: BoxFit.cover),
          onFinished: () => finished++,
        ),
      ),
    );
    if (invalidateParent) {
      await drain();
      return;
    }
    if (shared) {
      await waitForRealIo(
        t,
        () => cloud.checks == before + 1 && cloud.signals.hasListener,
        description: 'both grant checks started',
      );
    }
    if (!defer) await started();
  }

  void setReader(bool enabled) {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(
          accessibleNavigation: enabled,
          supportsAnnounce: true,
        );
  }

  Future<void> started() async {
    await waitForRealIo(
      t,
      () => native.calls.contains('start'),
      description: 'valid grant starts sole shared camera',
    );
    // Await actual camera start receipt.
    await waitForRealIo(t, () => clock.running, description: 'camera acquired');
  }

  void at(int ms) => clock.value = Duration(milliseconds: ms);
  Future<void> frame(String view, int steps) async {
    clock.value += const Duration(milliseconds: 250);
    final want = compared + 1;
    next = (view, steps);
    await t.pump(const Duration(milliseconds: 801));
    await waitForRealIo(
      t,
      () => compared == want,
      description: 'camera evidence reaches compare',
    );
    for (var i = 0; i < 35; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> nearEndTurn({int startAt = 73500}) async {
    // No timers are advanced by this wall-clock jump; fresh physical
    // observations can be available at the absolute lease boundary.
    at(startAt);
    await frame(fork.start.viewId, 0);
    await frame(fork.start.viewId, 0);
    await frame(fork.corridor.approachViewId, 3);
    await frame(fork.corridor.endViewId, 6);
    expect(
      t.widget<GuideStatus>(find.byType(GuideStatus)).icon,
      Icons.turn_right_rounded,
    );
    await waitForRealIo(
      t,
      () => [...tts, ...ax].any((s) => s.contains('喺呢度右轉')),
      description: 'verified old turn has actually been submitted',
    );
  }

  Future<void> openDestinationChooser() async {
    await t.tap(find.byTooltip('更多操作'));
    await waitFor(t, find.byType(BottomSheet));
    await tapLabel(t, '更改目的地');
    await waitFor(t, find.text('眼鏡舖 · 地下'));
  }

  Future<void> arriveBeforeExpiry() async {
    await nearEndTurn(startAt: 73000);
    await frame(fork.book.approachViewId, 9);
    await frame(fork.book.endViewId, 12);
    expect(find.text('完成導航'), findsNothing);
    await frame(fork.book.endViewId, 12);
    expect(find.text('完成導航').hitTestable(), findsOneWidget);
    expect(find.text('開始回程').hitTestable(), findsOneWidget);
  }

  Future<void> drain() async {
    for (var i = 0; i < 120; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump();
    }
  }

  bool get stoppedMessage =>
      find.textContaining('共享權限').evaluate().isNotEmpty &&
      find.textContaining('方向已停止').evaluate().isNotEmpty;
  Future<void> close() async {
    if (cloud.hold?.isCompleted == false) {
      cloud.hold!.complete(MallSnapshotAccess.unverified);
    }
    if (delayed?.isCompleted == false) delayed!.complete();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(milliseconds: 300));
    expect(t.takeException(), isNull);
  }
}

void main() {
  testWidgets(
    'G75 trip account inherited revoked picker scope blocks new route before camera',
    (t) async {
      final h = _Trip(t);
      await h.open(invalidateParent: true);
      try {
        expect(h.stoppedMessage, isTrue);
        expect(h.clock.running, isFalse);
        expect(h.cloud.checks, h.before);
        expect(h.native.calls, isNot(contains('start')));
        expect(find.textContaining('書店'), findsNothing);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'G75 trip account A-B-A invalidates already-open destination list',
    (t) async {
      final h = _Trip(t);
      await h.open();
      try {
        await h.nearEndTurn(startAt: 10000);
        await h.openDestinationChooser();
        expect(find.text('眼鏡舖 · 地下'), findsOneWidget);
        h.cloud.roundTrip();
        await h.drain();
        expect(h.stoppedMessage, isTrue);
        expect(find.text('眼鏡舖 · 地下'), findsNothing);
        expect(h.clock.running, isFalse);
        expect(h.finished, 0);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final renewal in [false, true]) {
    testWidgets(
      'G75 trip account A-B-A rejects in-flight receipt immediately renewal=$renewal',
      (t) async {
        final h = _Trip(t);
        await h.open(defer: !renewal);
        try {
          if (renewal) {
            h.cloud.hold = Completer<MallSnapshotAccess>();
            h.at(60000);
            await t.pump(const Duration(seconds: 60));
            await waitForRealIo(
              t,
              () => h.cloud.checks == h.before + 2,
              description: 'renewal request held',
            );
          }
          h.cloud.roundTrip();
          await h.drain();
          // No caller response has arrived. Stop must be independent of it.
          expect(h.cloud.hold!.isCompleted, isFalse);
          expect(h.stoppedMessage, isTrue);
          expect(h.clock.running, isFalse);
          h.cloud.hold!.complete(MallSnapshotAccess.allowed);
          await h.drain();
          expect(h.stoppedMessage, isTrue);
          expect(h.clock.running, isFalse);
          expect(
            h.native.calls.where((c) => c == 'start'),
            hasLength(renewal ? 1 : 0),
          );
        } finally {
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  testWidgets(
    'G75 trip account A-B-A while background cannot reuse source on resume',
    (t) async {
      final h = _Trip(t);
      await h.open();
      try {
        await h.nearEndTurn(startAt: 10000);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await t.pump();
        final checks = h.cloud.checks;
        expect(h.cloud.signals.hasListener, isFalse);
        h.cloud.roundTrip();
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await h.drain();
        expect(h.cloud.checks, checks);
        expect(h.stoppedMessage, isTrue);
        expect(h.clock.running, isFalse);
        expect(find.textContaining('書店'), findsNothing);
        expect(h.finished, 0);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final screenReader in [false, true]) {
    testWidgets(
      'G75 trip account A-B-A blocks queued native turn reader=$screenReader',
      (t) async {
        final h = _Trip(t);
        await h.open(reader: false);
        try {
          await h.nearEndTurn(startAt: 10000);
          h.tts.clear();
          h.ax.clear();
          h.delayAudio = true;
          await t.tap(find.byTooltip('重聽下一步'));
          await waitForRealIo(
            t,
            () => h.delayed != null,
            description: 'old turn awaiting audio',
          );
          if (screenReader) {
            h.setReader(true);
            await t.pump();
          }
          h.cloud.roundTrip();
          h.delayed!.complete();
          await h.drain();
          expect(h.tts.where((s) => s.contains('喺呢度右轉')), isEmpty);
          expect(h.ax.where((s) => s.contains('喺呢度右轉')), isEmpty);
          expect(h.stoppedMessage, isTrue);
        } finally {
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  testWidgets(
    'G75 trip account local-only navigation remains valid through account A-B-A',
    (t) async {
      final h = _Trip(t, shared: false);
      await h.open();
      try {
        await h.nearEndTurn(startAt: 10000);
        await h.openDestinationChooser();
        h.cloud.roundTrip();
        await h.drain();
        expect(find.text('眼鏡舖 · 地下'), findsOneWidget);
        await tapLabel(t, '眼鏡舖 · 地下');
        await waitFor(t, find.textContaining('正重新核對位置去 眼鏡舖'));
        await h.frame(h.fork.corridor.endViewId, 6);
        expect(
          t
              .widget<GuideRouteHeading>(find.byType(GuideRouteHeading))
              .destination,
          contains('書店'),
        );
        await h.frame(h.fork.corridor.endViewId, 6);
        expect(
          t
              .widget<GuideRouteHeading>(find.byType(GuideRouteHeading))
              .destination,
          contains('眼鏡舖'),
        );
        expect(h.clock.running, isTrue);
        expect(h.cloud.checks, 0);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'G75 healthy cloud grant permits actual destination change and verified fresh replan',
    (t) async {
      final h = _Trip(t);
      await h.open();
      try {
        await h.nearEndTurn(startAt: 10000);
        await h.openDestinationChooser();
        await tapLabel(t, '眼鏡舖 · 地下');
        await waitFor(t, find.textContaining('正重新核對位置去 眼鏡舖'));
        expect(
          t
              .widget<GuideRouteHeading>(find.byType(GuideRouteHeading))
              .destination,
          contains('書店'),
        );
        await h.frame(h.fork.corridor.endViewId, 6);
        expect(
          t
              .widget<GuideRouteHeading>(find.byType(GuideRouteHeading))
              .destination,
          contains('書店'),
        );
        await h.frame(h.fork.corridor.endViewId, 6);
        expect(
          t
              .widget<GuideRouteHeading>(find.byType(GuideRouteHeading))
              .destination,
          contains('眼鏡舖'),
        );
        expect(h.clock.running, isTrue);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final revoke in [
    'expired-before-sheet',
    'expired-open-chooser',
    'switched-account',
    'server-denial',
  ]) {
    testWidgets(
      'G75 actual shared destination chooser cannot expose/select revoked map $revoke',
      (t) async {
        final h = _Trip(t);
        await h.open();
        try {
          await h.nearEndTurn();
          if (revoke == 'expired-before-sheet') {
            h.at(75001);
            await t.tap(find.byTooltip('更多操作'));
          } else {
            await h.openDestinationChooser();
            if (revoke == 'expired-open-chooser') {
              h.at(75000);
              await t.tap(find.text('眼鏡舖 · 地下'));
            } else if (revoke == 'switched-account') {
              h.cloud.user = 'different-account';
              await t.tap(find.text('眼鏡舖 · 地下'));
            } else {
              h.cloud.signals.add(MallSnapshotAccess.noAccess);
            }
          }
          await h.drain();
          expect(h.stoppedMessage, isTrue);
          expect(find.byType(BottomSheet), findsNothing);
          expect(find.text('眼鏡舖 · 地下'), findsNothing);
          expect(h.clock.running, isFalse);
          expect(h.finished, 0);
        } finally {
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  for (final finish in [false, true]) {
    testWidgets(
      'G75 shared arrival cannot finish/start return after hard expiry finish=$finish',
      (t) async {
        final h = _Trip(t, hasReturn: true);
        await h.open();
        try {
          await h.arriveBeforeExpiry();
          h.at(75001);
          await t.tap(find.text(finish ? '完成導航' : '開始回程'));
          await h.drain();
          expect(h.stoppedMessage, isTrue);
          expect(h.finished, 0);
          expect(find.byType(MallReturnPage), findsNothing);
          expect(find.text('開始回程'), findsNothing);
          expect(find.text('完成導航'), findsNothing);
        } finally {
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  testWidgets(
    'G75 fresh cloud arrival can select legitimate recorded return at 74.999s',
    (t) async {
      final h = _Trip(t, hasReturn: true);
      await h.open();
      try {
        await h.arriveBeforeExpiry();
        h.at(74999);
        await tapLabel(t, '開始回程');
        await waitFor(t, find.byType(MallReturnPage));
        expect(h.finished, 0);
        expect(h.clock.running, isFalse);
      } finally {
        await h.close();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final (age, allowed) in [
    (11999, true),
    (12000, false),
    (12001, false),
  ]) {
    testWidgets(
      'G75 initial shared grant absolute 12s, timer not fired age=$age',
      (t) async {
        final h = _Trip(t);
        await h.open(defer: true);
        try {
          h.at(age);
          h.cloud.hold!.complete(MallSnapshotAccess.allowed);
          await h.drain();
          if (allowed) {
            await h.started();
            expect(h.stoppedMessage, isFalse);
          } else {
            expect(h.native.calls, isNot(contains('start')));
            expect(h.stoppedMessage, isTrue);
          }
        } finally {
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
  for (final (duration, allowed) in [
    (9999, true),
    (10000, false),
    (10001, false),
  ]) {
    testWidgets(
      'G75 renewal absolute 10s without timeout receipt elapsed=$duration',
      (t) async {
        final h = _Trip(t);
        await h.open();
        try {
          h.cloud.hold = Completer<MallSnapshotAccess>();
          h.at(60000);
          await t.pump(const Duration(seconds: 60));
          await waitForRealIo(
            t,
            () => h.cloud.checks == h.before + 2,
            description: 'one bounded lease renewal',
          );
          h.at(60000 + duration);
          h.cloud.hold!.complete(MallSnapshotAccess.allowed);
          await h.drain();
          if (allowed) {
            expect(h.clock.running, isTrue);
            h.at(75001); // after OLD grant expiry, new receipt is valid
            await t.pump(const Duration(milliseconds: 801));
            await h.drain();
            expect(h.clock.running, isTrue);
            expect(h.stoppedMessage, isFalse);
          } else {
            expect(h.stoppedMessage, isTrue);
            expect(h.clock.running, isFalse);
          }
        } finally {
          await h.close();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
  testWidgets('G75 lease hard absolute 75s despite undispatched timer', (
    t,
  ) async {
    final h = _Trip(t);
    await h.open();
    try {
      h.at(74999);
      await t.pump(const Duration(milliseconds: 801));
      expect(h.clock.running, isTrue);
      h.at(75001);
      await t.pump(const Duration(milliseconds: 801));
      await h.drain();
      expect(h.stoppedMessage, isTrue);
      expect(h.clock.running, isFalse);
      expect(h.cloud.checks, h.before + 1);
    } finally {
      await h.close();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  for (final expired in [false, true]) {
    for (final switchReader in [false, true]) {
      testWidgets(
        'G75 final shared turn native/AX at lease boundary expired=$expired reader=$switchReader',
        (t) async {
          final h = _Trip(t);
          await h.open(reader: false);
          try {
            await h.nearEndTurn();
            h.tts.clear();
            h.ax.clear();
            h.delayAudio = true;
            await t.tap(find.byTooltip('重聽下一步'));
            await waitForRealIo(
              t,
              () => h.delayed != null,
              description:
                  'old turn waiting for actual native audio preparation',
            );
            if (switchReader) {
              h.setReader(true);
              await t.pump();
            }
            h.at(expired ? 75001 : 74999);
            h.delayed!.complete();
            await h.drain();
            expect(
              h.tts.where((s) => s.contains('喺呢度右轉')),
              hasLength(!expired && !switchReader ? 1 : 0),
            );
            expect(
              h.ax.where((s) => s.contains('喺呢度右轉')),
              hasLength(!expired && switchReader ? 1 : 0),
            );
          } finally {
            await h.close();
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }
}
