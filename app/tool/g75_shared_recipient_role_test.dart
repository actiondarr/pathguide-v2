// Run with a loopback Firestore emulator and a demo- project, as for
// mall_share_emulator_flow_test.dart. This is an opt-in integration target;
// no credentials, public services, device or location are used.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_functions/cloud_functions.dart'
    show FirebaseFunctionsException;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_share_cloud.dart';
import 'package:pathguide/mall/mall_share_invite.dart';
import 'package:pathguide/mall/mall_share_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/navigation/navigation_hub_page.dart';

import '../test/support/g15_capture.dart';

import 'package:pathguide/ui/guide_design.dart';

import '../test/captured_route_store_test.dart' show TestVault;
import '../test/mall_page_test.dart' show analyzeReply, photoReply;
import '../test/route_camera_fixture.dart';
import '../test/support/mall_fixture.dart';
import '../test/support/pump_real_io.dart';

class _EmulatedFailure extends FirebaseFunctionsException {
  _EmulatedFailure(String code) : super(code: code, message: 'Local emulator');
}

/// Same Firestore handler and JSON bridge as the transport acceptance test.
/// Serialize request/response pairs, including racing UI reads from both users.
class _Bridge {
  _Bridge(this.process, this.lines, this.ids, this.zone);
  final Process process;
  final StreamIterator<String> lines;
  final List<String> ids;
  final Zone zone;
  Future<void> _queue = Future.value();
  final operations = <(String, String)>[];
  static Future<_Bridge> start() async {
    if (!RegExp(r'^127\.0\.0\.1:\d+$')
            .hasMatch(Platform.environment['FIRESTORE_EMULATOR_HOST'] ?? '') ||
        !RegExp(r'^demo-[a-z0-9-]+$')
            .hasMatch(Platform.environment['GCLOUD_PROJECT'] ?? '')) {
      fail('Must use a separate local Firestore emulator and a demo project');
    }
    final p = await Process.start(
      Platform.environment['MALL_TEST_NODE'] ?? 'node',
      ['../backend/test/mall_share_bridge.cjs'],
    );
    final lines = StreamIterator(
      p.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    final err = p.stderr.transform(utf8.decoder).join();
    if (!await lines.moveNext().timeout(const Duration(seconds: 25))) {
      fail('Local bridge unavailable: ${await err}');
    }
    final ids = ((jsonDecode(lines.current) as Map)['ids'] as List)
        .cast<String>();
    return _Bridge(p, lines, ids, Zone.current);
  }

  Future<Map> send(String identity, Map<String, Object?> request) {
    expect(request['expectedUid'], identity);
    final result = Completer<Map>();
    zone.run(() {
      _queue = _queue.then((_) async {
        try {
          operations.add((identity, request['op'] as String));
          process.stdin.writeln(jsonEncode(request));
          if (!await lines.moveNext().timeout(const Duration(seconds: 25))) {
            throw StateError('Local Firestore bridge stopped');
          }
          final response = jsonDecode(lines.current) as Map;
          if (response.containsKey('error')) {
            throw _EmulatedFailure(response['error'] as String);
          }
          result.complete(response['value'] as Map);
        } catch (e, st) {
          result.completeError(e, st);
        }
      });
    });
    return result.future;
  }

  Future<void> close() async {
    await _queue;
    await process.stdin.close();
    await lines.cancel();
    process.kill();
    await process.exitCode;
  }
}

/// Same recipient and Firestore rules as the callable journey. An independent
/// authenticated client receives real marker updates and permission errors.
/// Only the Dart/native SDK adapter is replaced; no test sends an access decision,
/// 'allowed' result or invalidation event to the app.
class _Markers {
  _Markers(this.process) {
    process.stderr.drain<void>();
    _sub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            _last = jsonDecode(line) as Map;
            _events.add(_last!);
          },
          onError: (_, _) => _events.add({'state': 'unverified'}),
          onDone: () {
            if (!_events.isClosed) _events.add({'state': 'unverified'});
          },
        );
  }
  final Process process;
  final _events = StreamController<Map>.broadcast(sync: true);
  late final StreamSubscription<String> _sub;
  Map? _last;
  static Future<_Markers> start(String uid, String share) async => _Markers(
    await Process.start(Platform.environment['MALL_TEST_NODE'] ?? 'node', [
      '../backend/test/g75_role_c_marker.cjs',
      uid,
      share,
    ]),
  );
  Stream<MallSnapshotAccess> forVersion(int version) => Stream.multi((sink) {
    void deliver(Map m) => sink.add(switch (m['state']) {
      'marker' =>
        m['version'] == version
            ? MallSnapshotAccess.allowed
            : MallSnapshotAccess.newerVersion,
      'denied' => MallSnapshotAccess.noAccess,
      _ => MallSnapshotAccess.unverified,
    });
    final sub = _events.stream.listen(deliver);
    if (_last case final m?) deliver(m);
    sink.onCancel = sub.cancel;
  });
  Future<void> close() async {
    await process.stdin.close();
    await _sub.cancel();
    process.kill();
    await process.exitCode;
    await _events.close();
  }
}

class _Client extends MallShareCloud {
  _Client(_Bridge b, this.uid)
    : super(uidForTest: () => uid, callForTest: (m) => b.send(uid, m));
  final String uid;
  _Markers? markers;
  String? watchedOwner, watchedShare;
  @override
  Stream<MallSnapshotAccess> watchSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
  }) {
    if (ownerUid != watchedOwner ||
        shareId != watchedShare ||
        markers == null) {
      return Stream.value(MallSnapshotAccess.unverified);
    }
    return markers!.forVersion(version);
  }
}

class _Camera {
  _Camera(this.t, this.sequencePerRecordedJpeg);
  final WidgetTester t;
  final Map<String, int> sequencePerRecordedJpeg;
  final native = RouteNativeFixture();
  final grid = File('test/fixtures/route_camera/synthetic-detail-grid.jpg')
      .readAsBytesSync();
  final rebuilt = <int>{};
  final spoken = <String>[];
  (int, int, bool)? next;
  int seq = 40, compares = 0;
  String? liveDigest;
  int? liveRef;
  static const landmark = MethodChannel('hk.pathguide/route_landmark');

  void attach() {
    native.changeCapture = (result) {
      final n = next;
      if (n == null) return {'status': 'no_frame'};
      next = null;
      final data = photoReply(result, grid, ++seq, steps: n.$2);
      liveRef = n.$1;
      liveDigest = data['sha256'] as String;
      if (n.$3) {
        (data['header'] as Map)['stationaryHostSeconds'] = 100.0 + seq - .05;
      }
      return data;
    };
    native.attach();
    native.messenger.setMockMethodCallHandler(landmark, (call) async {
      if (call.method == 'cancel') return null;
      final args = Map<String, Object?>.from(call.arguments as Map);
      if (call.method == 'analyze') {
        final digest = sha256.convert(args['jpeg'] as Uint8List).toString();
        final id = digest == liveDigest
            ? liveRef
            : sequencePerRecordedJpeg[digest];
        if (id == null) throw StateError('Unknown synthetic JPEG at receiver');
        if (digest != liveDigest) rebuilt.add(id);
        return analyzeReply(
          args,
          Uint8List.fromList(utf8.encode('recipient feature $id')),
          text: [],
        );
      }
      expect(call.method, 'compare');
      compares++;
      return {
        ...args,
        'status': 'ok',
        'distances': [
          for (final ref in (args['references'] as List).cast<Uint8List>())
            if (listEquals(ref, args['query'] as Uint8List)) 2.0 else 20.0,
        ],
      };
    });
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(
          accessibleNavigation: true,
          supportsAnnounce: true,
        );
    native.messenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (dynamic e) async {
        if (e is Map && e['type'] == 'announce') {
          spoken.add(e['data']['message'] as String);
        }
        return null;
      },
    );
  }

  Future<void> frame(int ref, {int steps = 0, bool stationary = true}) async {
    final before = compares;
    next = (ref, steps, stationary);
    await t.pump(const Duration(milliseconds: 801));
    await _ready(
      t,
      () => compares == before + 1,
      'frame $ref must reach real matcher',
    );
    for (var i = 0; i < 30; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 8));
    }
  }

  void detach() {
    t.platformDispatcher.clearAccessibilityFeaturesTestValue();
    native.messenger.setMockDecodedMessageHandler(
      SystemChannels.accessibility,
      null,
    );
    native.messenger.setMockMethodCallHandler(landmark, null);
    native.detach();
  }
}

/// Real I/O gets wall-clock time, independent of the animation clock. Avoid
/// advancing a 2 s safety deadline just to wait for SQLite/Firestore I/O.
Future<void> _ready(WidgetTester t, bool Function() ready, String why) async {
  for (var i = 0; i < 2000 && !ready(); i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 4)),
    );
    await t.pump(const Duration(milliseconds: 2));
  }
  expect(
    ready(),
    true,
    reason:
        '$why | ${find.byType(Text).evaluate().map((e) => (e.widget as Text).data ?? '').where((s) => s.isNotEmpty).join(' / ')}',
  );
}

Future<void> _tap(WidgetTester t, String label) async {
  final all = find.text(label);
  await _ready(t, () => all.evaluate().isNotEmpty, 'show: $label');
  final target = all.first;
  await t.ensureVisible(target);
  await t.pump(const Duration(milliseconds: 300));
  expect(target.hitTestable(), findsOneWidget, reason: 'reachable: $label');
  await t.tap(target);
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets(
    'G75-C one recipient journey: reopen same invitation, actual approval, v1 navigation, v2 replacement and live revocation',
    (t) async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(430, 932);
      addTearDown(t.view.reset);
      final b = (await t.runAsync(_Bridge.start))!;
      addTearDown(b.close);
      final owner = _Client(b, b.ids[0]), user = _Client(b, b.ids[1]);
      expect(owner.currentUid, isNot(user.currentUid));
      final fork = MallFork();
      final (root, sender, receiver, recorded, share, invite) = (await t
          .runAsync(() async {
            final dir = await Directory.systemTemp.createTemp(
              'pg75-recipient-role-',
            );
            final sender = await MallStore.open(
              root: Directory('${dir.path}/a'),
              vault: TestVault(),
              shareCloud: owner,
            );
            final receiver = await MallStore.open(
              root: Directory('${dir.path}/b'),
              vault: TestVault(),
              shareCloud: user,
            );
            final rec = await sender.saveRecording(fork.recording);
            final sh = await owner.publish(
              bytes: await sender.exportShared(rec.map.id),
              label: '合成商場',
              recipientUids: [],
            );
            final inv = await owner.createInvite(
              sh,
              maxApplicants: 1,
              expiresInHours: 1,
              requiresApproval: true,
              ownerLabel: '測試同行者',
              allowedUid: user.uid,
            );
            return (dir, sender, receiver, rec, sh, inv);
          }))!;
      addTearDown(() => root.delete(recursive: true));
      final camera = _Camera(t, {
        for (final v in recorded.views)
          v.imageSha: v.observation['sequence'] as int,
      })..attach();
      addTearDown(camera.detach);
      final settings = AppSettings.memory();
      await settings.setNavigationRecognition(false);
      addTearDown(settings.dispose);
      const codec = MallInviteLinkCodec('invite.invalid');
      final inbox = MallInviteInbox(codec: codec);
      addTearDown(inbox.dispose);
      final link = codec.link(invite.code).toString();
      final steps = <String>[];
      void point(String p) {
        steps.add(p);
        debugPrint('[G75-C] $p');
      }

      // One Navigator for the entire recipient trip. The only host wiring is
      // route construction with the synthetic identity, camera and store.
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          theme: await g15CaptureTheme(t),
          home: NavigationHubPage(
            settings: settings,
            onBack: () {},
            onOutdoor: () => fail('unexpected outdoor action'),
            onIndoor: () => nav.currentState!.push<void>(
              MaterialPageRoute(
                builder: (_) => MallPage(
                  settings: settings,
                  management: false,
                  openStore: () async => receiver,
                  previewBuilder: (_) => Image.memory(camera.grid),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      Future<void> sharePage({bool openedByLink = false}) async {
        expect(find.byType(NavigationHubPage), findsOneWidget);
        MallInviteDelivery? delivery;
        if (openedByLink) {
          expect(inbox.receive(link), true);
          delivery = inbox.take(safeToInterrupt: true)!;
        }
        unawaited(
          nav.currentState!.push<void>(
            MaterialPageRoute(
              builder: (_) => MallSharePage(
                settings: settings,
                store: receiver,
                entries: const [],
                canPublish: false,
                cloud: user,
                inviteInbox: inbox,
                inviteCodec: codec,
                initialDelivery: delivery,
              ),
            ),
          ),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 350));
      }

      Future<void> receive(MallCloudShare expected) async {
        await _ready(
          t,
          () => find.text('儲存獨立副本').evaluate().isNotEmpty,
          'valid package preview',
        );
        expect(find.byType(MallGuidancePage), findsNothing);
        await _tap(t, '儲存獨立副本');
        await _ready(
          t,
          () => find.textContaining('可以返回商場導航選用').evaluate().isNotEmpty,
          'verified import v${expected.version}',
        );
        final rows = await realIoWhilePumping(t, receiver.list);
        expect(rows.length, expected.version);
        final saved = await realIoWhilePumping(
          t,
          () => receiver.read(
            rows.singleWhere(
              (e) => e.name.contains(expected.digest.substring(0, 6)),
            ),
          ),
        );
        expect(saved.shareOrigin?.ownerUid, owner.uid);
        expect(saved.shareOrigin?.shareId, share.shareId);
        expect(saved.shareOrigin?.cloudVersion, expected.version);
        expect(saved.shareOrigin?.digest, expected.digest);
        expect(saved.map.id, isNot(recorded.map.id));
        expect(camera.rebuilt, containsAll([1, 2, 3, 5, 6]));
        await captureG15(t, 'g75-c-receipt-v${expected.version}');
        point('downloaded and locally verified v${expected.version}');
      }

      Future<void> startTrip(MallCloudShare current) async {
        final before = camera.native.calls.where((x) => x == 'start').length;
        await t.pageBack();
        await t.pumpAndSettle();
        await _tap(t, '商場導航');
        final search = find.byType(TextField);
        await _ready(t, () => search.evaluate().isNotEmpty, 'mall search');
        await t.enterText(search.first, '書店');
        final result = find.byWidgetPredicate(
          (w) =>
              w is ListTile &&
              w.title is Text &&
              ((w.title as Text).data ?? '').startsWith('書店 · ') &&
              ((w.title as Text).data ?? '').contains(
                current.digest.substring(0, 6),
              ),
        );
        await _ready(
          t,
          () => result.evaluate().isNotEmpty,
          'current shop search result',
        );
        await t.ensureVisible(result);
        await t.pump(const Duration(milliseconds: 300));
        await t.tap(result.hitTestable().first);
        await t.pump(const Duration(milliseconds: 300));
        await _tap(t, '開始導航');
        await _ready(
          t,
          () => find.byType(GuideRouteHeading).evaluate().isNotEmpty,
          'real guidance page',
        );
        expect(find.byType(MallGuidancePage), findsOneWidget);
        expect(find.byIcon(Icons.turn_right_rounded), findsNothing);
        expect(
          camera.native.calls.where((x) => x == 'start').length,
          before + 1,
        );
        await camera.frame(1);
        expect(find.byIcon(Icons.turn_right_rounded), findsNothing);
        await camera.frame(1);
        await _ready(
          t,
          () => find.textContaining('已確認 萬寧').evaluate().isNotEmpty,
          'two fresh frames for start',
        );
        await camera.frame(2, steps: 3, stationary: false);
        await camera.frame(3, steps: 6, stationary: false);
        await _ready(
          t,
          () => find.textContaining('喺呢度右轉').evaluate().isNotEmpty,
          'actual recorded turn',
        );
        expect(find.byIcon(Icons.turn_right_rounded), findsOneWidget);
        expect(camera.spoken.last, contains('右轉'));
        await captureG15(t, 'g75-c-turn-v${current.version}');
        point('fresh localization → actual turn v${current.version}');
      }

      Future<void> safeStop(String reason, int before) async {
        // Never send a fallback change signal here: wait for the actual server marker.
        await _ready(
          t,
          () => find.textContaining('方向已停').evaluate().isNotEmpty,
          'trip invalidated: $reason',
        );
        expect(find.byIcon(Icons.turn_right_rounded), findsNothing);
        expect(find.textContaining('喺呢度右轉'), findsNothing);
        final count = camera.spoken.length;
        await _tap(t, '重聽目前狀態');
        await _ready(
          t,
          () => camera.spoken.length > count,
          'replay must report stop reason',
        );
        expect(camera.spoken.last, contains(reason));
        expect(
          camera.spoken.skip(before).where((m) => m.contains('右轉')),
          isEmpty,
        );
        expect(
          camera.native.calls.lastIndexOf('stop'),
          greaterThan(camera.native.calls.lastIndexOf('start')),
        );
        await captureG15(
          t,
          reason == '路網已更新' ? 'g75-c-updated-stop' : 'g75-c-revoked-stop',
        );
        final end = find.byTooltip('結束導航並返回');
        expect(end.hitTestable(), findsOneWidget);
        await t.tap(end);
        await t.pump();
        await t.pump(const Duration(milliseconds: 350));
        if (find.byType(AlertDialog).evaluate().isNotEmpty) {
          await _tap(t, '結束導航');
        }
        await _ready(
          t,
          () => find.byType(MallGuidancePage).evaluate().isEmpty,
          'returned from invalidated trip',
        );
        for (
          var i = 0;
          i < 4 && find.byType(NavigationHubPage).evaluate().isEmpty;
          i++
        ) {
          // The search UI may expose a second inline Back tooltip. Send the
          // ordinary platform Back event instead of guessing a widget by label.
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(
                SystemChannels.navigation.name,
                SystemChannels.navigation.codec.encodeMethodCall(
                  const MethodCall('popRoute'),
                ),
                (_) {},
              );
          await t.pump();
          await t.pump(const Duration(milliseconds: 450));
        }
        expect(find.byType(NavigationHubPage), findsOneWidget);
        point('safe stop and replay, returned to hub: $reason');
      }

      try {
        await sharePage(openedByLink: true);
        await _ready(
          t,
          () => find.text('收到共享路網：合成商場').evaluate().isNotEmpty,
          'first invitation',
        );
        expect(find.byType(MallGuidancePage), findsNothing);
        expect(camera.native.calls, isNot(contains('start')));
        await _tap(t, '取消');
        expect((await realIoWhilePumping(t, receiver.list)), isEmpty);
        expect(
          b.operations.where((x) => x == (user.uid, 'invite-join')),
          isEmpty,
        );
        point('first preview cancelled: no join, download or location');
        expect(inbox.receive(link), true);
        await _tap(t, '加入商場導航');
        await _ready(
          t,
          () => find.textContaining('已提交申請').evaluate().isNotEmpty,
          'waiting for owner',
        );
        expect((await realIoWhilePumping(t, user.listShares)), isEmpty);
        expect(b.operations.where((x) => x == (user.uid, 'get')), isEmpty);
        point('same invitation retried; awaiting approval');
        final approved = await realIoWhilePumping(
          t,
          () => owner.decideInvite(
            share,
            invite.management.id,
            user.uid,
            allow: true,
          ),
        );
        expect(approved.recipientUids, contains(user.uid));
        final monitor = (await t.runAsync(
          () => _Markers.start(user.uid, share.shareId),
        ))!;
        addTearDown(monitor.close);
        user
          ..markers = monitor
          ..watchedOwner = owner.uid
          ..watchedShare = share.shareId;
        await _ready(
          t,
          () => monitor._last?['version'] == 1,
          'server marker for this authorized recipient',
        );
        expect(inbox.receive(link), true);
        await _tap(t, '下載路網');
        await receive(approved);
        await startTrip(approved);
        final mark = camera.spoken.length;
        final updated = await realIoWhilePumping(t, () async {
          final revised = await sender.setPassageStatus(
            recorded,
            fork.glasses.id,
            blocked: true,
          );
          return owner.publish(
            bytes: await sender.exportShared(revised.map.id),
            label: '合成商場',
            recipientUids: [user.uid],
            previous: approved,
          );
        });
        expect(updated.version, 2);
        expect(updated.digest, isNot(approved.digest));
        await safeStop('路網已更新', mark);
        await sharePage();
        await _tap(t, '組員共享');
        await _tap(t, '接收組員分享嘅路網');
        await _tap(t, '合成商場，分享版本 2');
        await receive(updated);
        final afterRefresh = await realIoWhilePumping(t, receiver.list);
        final current = await realIoWhilePumping(
          t,
          () => receiver.read(
            afterRefresh.singleWhere(
              (e) => e.name.contains(updated.digest.substring(0, 6)),
            ),
          ),
        );
        expect(current.map.segments[fork.glasses.id]?.blocked, isTrue);
        expect(current.map.route(fork.start.id, fork.bookShop.id), isNotNull);
        await startTrip(updated);
        final secondMark = camera.spoken.length;
        final revoked = await realIoWhilePumping(
          t,
          () => owner.setRecipients(updated, []),
        );
        expect(revoked.recipientUids, isEmpty);
        await safeStop('共享權限已失效', secondMark);
        expect((await realIoWhilePumping(t, user.listShares)), isEmpty);
        final retained = await realIoWhilePumping(t, receiver.list);
        expect(retained.length, 2);
        expect(
          retained.singleWhere((e) => e.id == current.map.id).sharedUnavailable,
          true,
        );
        point('access removed; both local snapshots retained');
        expect(steps.length, 9);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(milliseconds: 300));
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
