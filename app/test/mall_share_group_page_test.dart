import 'dart:io';

import 'package:cloud_functions/cloud_functions.dart'
    show FirebaseFunctionsException;

import 'package:crypto/crypto.dart';
import 'package:pathguide/mall/mall_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_share_cloud.dart';
import 'package:pathguide/mall/mall_share_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show tapLabel, waitFor;
import 'support/mall_fixture.dart';
import 'support/pump_real_io.dart';

class _CloudFailure extends FirebaseFunctionsException {
  _CloudFailure(String code) : super(code: code, message: 'Synthetic failure');
}

class _TestGroup extends MallShareCloud {
  _TestGroup(this.uid, this.payload);
  String uid;
  final Uint8List payload;
  bool online = true;
  MallSnapshotAccess access = MallSnapshotAccess.allowed;
  int checks = 0;
  @override
  Future<MallSnapshotAccess> checkSnapshot({
    required String ownerUid,
    required String shareId,
    required int version,
    required String digest,
  }) async {
    checks++;
    if (ownerUid != item.ownerUid ||
        shareId != item.shareId ||
        version != item.version ||
        digest != item.digest) {
      return MallSnapshotAccess.unverified;
    }
    return online ? access : MallSnapshotAccess.unverified;
  }

  int lists = 0, publishes = 0, grants = 0, downloads = 0;
  List<String> members = [];
  @override
  String? get currentUid => uid;
  MallCloudShare get item => MallCloudShare(
    ownerUid: 'sender',
    shareId: '00112233445566778899aabbccddeeff',
    label: '測試商場',
    version: 1,
    revision: 1,
    digest: sha256.convert(payload).toString(),
    byteLength: payload.length,
    recipientUids: members,
    sourceId: 'mall',
    sourceRevision: 1,
  );
  @override
  Future<List<MallCloudShare>> listShares() async {
    lists++;
    if (!online) throw _CloudFailure('unavailable');
    return [item];
  }

  @override
  Future<MallCloudShare> publish({
    required Uint8List bytes,
    required String label,
    required List<String> recipientUids,
    MallCloudShare? previous,
  }) async {
    expect(bytes, orderedEquals(payload));
    expect(label, '測試商場');
    publishes++;
    members = List.of(recipientUids);
    return item;
  }

  @override
  Future<MallCloudShare> setRecipients(
    MallCloudShare share,
    List<String> recipientUids,
  ) async {
    grants++;
    members = List.of(recipientUids);
    return item;
  }

  @override
  Future<Uint8List> download(MallCloudShare share) async {
    downloads++;
    if (!online) throw _CloudFailure('unavailable');
    return payload;
  }
}

void main() {
  Future<(MallStore, Uint8List)> storeFor(WidgetTester tester) async {
    final (dir, store, bytes) = (await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('pg71-group-share-ui-');
      final store = await MallStore.open(root: dir, vault: TestVault());
      await store.saveRecording(MallFork().recording);
      return (dir, store, await store.exportShared(MallFork.id));
    }))!;
    addTearDown(() => dir.delete(recursive: true));
    return (store, bytes);
  }

  Future<void> open(
    WidgetTester t,
    MallStore st, {
    bool owner = false,
    MallShareCloud? cloud,
    bool english = false,
  }) async {
    final settings = AppSettings.memory();
    if (english) await settings.setLanguage(AppLanguage.english);
    await t.pumpWidget(
      MaterialApp(
        home: MallSharePage(
          settings: settings,
          store: st,
          entries: const [],
          canPublish: owner,
          cloud: cloud,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets(
    'disabled or signed-out sharing leaves file import available, English labels at compact width',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 568);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final (st, _) = await storeFor(t);
      await open(t, st, english: true);
      await tapLabel(t, 'Group sharing');
      if (const bool.fromEnvironment('MALL_SHARE_CLOUD_ENABLED')) {
        expect(find.textContaining('signed-in Google account'), findsOneWidget);
      } else {
        expect(
          find.textContaining('not enabled in this build'),
          findsOneWidget,
        );
      }
      expect(find.text('Import a map from Files'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'owner selects exact recipients with no upload before consent; revoke cancellable then explicit',
    (t) async {
      final (st, bytes) = await storeFor(t);
      final cloud = _TestGroup('sender', bytes);
      await open(t, st, owner: true, cloud: cloud);
      expect(cloud.lists, 0);
      expect(cloud.publishes, 0);
      await tapLabel(t, '組員共享');
      await tapLabel(t, '分享新路網俾組員');
      await waitFor(t, find.text('揀要分享嘅路網'));
      await tapLabel(t, '測試商場');
      await t.enterText(find.byType(TextFormField), 'tester1');
      await t.pump();
      await tapLabel(t, '核對收件人');
      expect(find.textContaining('只准以下組員下載：\ntester1'), findsOneWidget);
      expect(cloud.publishes, 0);
      await tapLabel(t, '確認上載同分享');
      await waitFor(t, find.textContaining('已與指定組員分享'));
      expect(cloud.members, ['tester1']);
      expect(cloud.publishes, 1);
      for (final cancel in [true, false]) {
        await tapLabel(t, '組員共享');
        await tapLabel(t, '管理已分享嘅路網');
        await tapLabel(t, '測試商場，分享版本 1');
        await tapLabel(t, '停止所有組員下載');
        expect(cloud.grants, 0);
        await tapLabel(t, cancel ? '取消' : '停止下載');
      }
      expect(cloud.members, isEmpty);
      expect(cloud.grants, 1);
      expect((await realIoWhilePumping(t, st.list)).length, 1);
    },
  );
  testWidgets(
    'recipient can review received map without saving it; no cloud read on entry or cached offline fallback',
    (t) async {
      final (st, bytes) = await storeFor(t);
      final cloud = _TestGroup('tester1', bytes)..members = ['tester1'];
      await open(t, st, cloud: cloud);
      expect(cloud.lists, 0);
      await tapLabel(t, '組員共享');
      expect(find.text('管理已分享嘅路網'), findsNothing);
      await tapLabel(t, '接收組員分享嘅路網');
      await tapLabel(t, '測試商場，分享版本 1');
      await waitFor(t, find.text('儲存獨立副本'));
      expect(cloud.downloads, 1);
      await tapLabel(t, '取消');
      expect((await realIoWhilePumping(t, st.list)).length, 1);
      cloud.online = false;
      await tapLabel(t, '組員共享');
      await tapLabel(t, '接收組員分享嘅路網');
      expect(find.textContaining('而家連唔到共享服務'), findsOneWidget);
      expect(find.textContaining('暫時冇組員分享路網'), findsNothing);
      expect(cloud.downloads, 1);
    },
  );
  testWidgets(
    'received group map goes through preview and online check; offline, updated and revoked states never enter guidance',
    (t) async {
      final (_, bytes) = await storeFor(t);
      final cloud = _TestGroup('tester1', bytes)..members = ['tester1'];
      final (dir, receiver) = (await t.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('pg71-recipient-ui-');
        final store = await MallStore.open(
          root: dir,
          vault: TestVault(),
          shareCloud: cloud,
        );
        return (dir, store);
      }))!;
      addTearDown(() => dir.delete(recursive: true));
      const landmark = MethodChannel('hk.pathguide/route_landmark');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(landmark, (call) async {
        if (call.method == 'cancel') return true;
        final args = call.arguments as Map;
        final feature = Uint8List.fromList(
          sha256.convert(args['jpeg'] as Uint8List).bytes,
        );
        return {
          ...args,
          'status': 'ok',
          'feature': feature,
          'text': <String>[],
          'featureSha': sha256.convert(feature).toString(),
          'ocrRevision': 3,
          'manualFloorConfirmationRequired': true,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(landmark, null));
      await open(t, receiver, cloud: cloud);
      await tapLabel(t, '組員共享');
      await tapLabel(t, '接收組員分享嘅路網');
      await tapLabel(t, '測試商場，分享版本 1');
      await waitFor(t, find.text('儲存獨立副本'));
      expect(find.textContaining('離線、已撤回或版本過舊'), findsOneWidget);
      await tapLabel(t, '儲存獨立副本');
      await waitFor(t, find.textContaining('可以返回商場導航選用'));
      final rows = await realIoWhilePumping(t, receiver.list);
      expect(rows.length, 1);
      final saved = await realIoWhilePumping(
        t,
        () => receiver.read(rows.single),
      );
      expect(saved.shareOrigin?.ownerUid, 'sender');
      expect(saved.shareOrigin?.shareId, cloud.item.shareId);
      expect(cloud.checks, greaterThanOrEqualTo(3));
      final settings = AppSettings.memory();
      for (final task in [MallCompanionTask.extend, MallCompanionTask.update]) {
        final checks = cloud.checks;
        await t.pumpWidget(
          MaterialApp(
            key: ValueKey(task),
            home: MallPage(
              settings: settings,
              openStore: () async => receiver,
              companionTask: task,
            ),
          ),
        );
        await waitFor(t, find.text(rows.single.name));
        await tapLabel(t, rows.single.name);
        await waitFor(t, find.textContaining('請聯絡分享者更新路網'));
        expect(cloud.checks, checks);
      }
      await t.pumpWidget(
        MaterialApp(
          home: MallPage(
            settings: settings,
            openStore: () async => receiver,
            management: false,
          ),
        ),
      );
      await waitFor(t, find.text(rows.single.name));
      for (final pair in [
        (MallSnapshotAccess.unverified, '未能連線核對'),
        (MallSnapshotAccess.newerVersion, '共享路網已有新版本'),
        (MallSnapshotAccess.noAccess, '你而家冇呢份共享路網嘅使用權'),
      ]) {
        cloud.access = pair.$1;
        await tapLabel(t, rows.single.name);
        await waitFor(t, find.textContaining(pair.$2));
        expect(find.text('開始導航'), findsNothing);
      }
      expect((await realIoWhilePumping(t, receiver.list)).length, 1);
      final name = rows.single.name;
      for (final cancel in [true, false]) {
        final menu = find.byTooltip('管理「$name」：改名或刪除');
        await t.ensureVisible(menu);
        await t.tap(menu);
        await t.pumpAndSettle();
        await tapLabel(t, '移除「$name」本機副本');
        expect(find.textContaining('只刪除呢部手機'), findsOneWidget);
        await tapLabel(t, cancel ? '取消' : '刪除本機副本');
        await waitForRealIo(
          t,
          () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
          description: 'Updated authenticated list should finish',
        );
        expect(
          (await realIoWhilePumping(t, receiver.list)).length,
          cancel ? 1 : 0,
        );
      }
    },
  );
}
