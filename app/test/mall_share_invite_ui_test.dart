import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_share_cloud.dart';
import 'package:pathguide/mall/mall_share_invite.dart';
import 'package:pathguide/mall/mall_share_invite_page.dart';
import 'package:pathguide/mall/mall_share_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/app_shell.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show tapLabel;

const code = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
const codec = MallInviteLinkCodec('invite.invalid');
final row = <String, Object?>{
  'ownerUid': 'sender',
  'shareId': List.filled(32, '0').join(),
  'label': 'Test mall',
  'version': 1,
  'revision': 1,
  'digest': List.filled(64, 'a').join(),
  'byteLength': 55,
  'sourceId': 'mall',
  'sourceRevision': 1,
  'recipientUids': <String>[],
};
void main() {
  for (final mode in ['pending', 'cancel', 'offline', 'wrong', 'identity']) {
    testWidgets('receive real invitation screen: $mode', (t) async {
      final dir = (await t.runAsync(
        () => Directory.systemTemp.createTemp('pg-invite-ui-'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      final store = (await t.runAsync(
        () => MallStore.open(root: dir, vault: TestVault()),
      ))!;
      final calls = <String>[];
      var uid = 'receiver';
      final cloud = MallShareCloud(
        uidForTest: () => uid,
        callForTest: (d) async {
          calls.add(d['op'] as String);
          expect(d['expectedUid'], 'receiver');
          if (mode == 'offline') throw StateError('offline');
          if (mode == 'identity') uid = 'other';
          if (d['op'] == 'invite-preview') {
            return {
              ...row,
              'floorCount': 3,
              'shopCount': 1,
              'entranceCount': 2,
              'shopNames': ['Book shop'],
              'state': 'available',
              'requiresApproval': true,
              'ownerLabel': 'Companion',
            };
          }
          if (d['op'] == 'invite-join') return {'state': 'pending'};
          throw StateError('Unexpected request');
        },
      );
      final settings = AppSettings.memory();
      await settings.setLanguage(AppLanguage.english);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 568);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(
              textScaler: const TextScaler.linear(2),
              accessibleNavigation: true,
            ),
            child: child!,
          ),
          home: MallSharePage(
            settings: settings,
            store: store,
            entries: const [],
            canPublish: false,
            cloud: cloud,
            inviteCodec: codec,
            initialInvitation: mode == 'wrong'
                ? 'https://wrong.invalid/m#$code'
                : codec.link(code).toString(),
          ),
        ),
      );
      await t.pumpAndSettle();
      if (mode == 'wrong' || mode == 'offline' || mode == 'identity') {
        expect(find.text('Join Mall Navigation'), findsNothing);
        expect(calls, mode == 'wrong' ? isEmpty : ['invite-preview']);
        expect(t.takeException(), isNull);
        return;
      }
      expect(find.text('Received shared map: Test mall'), findsOneWidget);
      expect(
        find.textContaining('Sender (self-entered): Companion'),
        findsOneWidget,
      );
      expect(calls, ['invite-preview']);
      final action = mode == 'pending' ? 'Join Mall Navigation' : 'Cancel';
      await tapLabel(t, action);
      await t.pumpAndSettle();
      expect(
        calls,
        mode == 'pending'
            ? ['invite-preview', 'invite-join']
            : ['invite-preview'],
      );
      if (mode == 'pending') {
        expect(find.textContaining('Application sent'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
    });
  }
  testWidgets(
    'receipt page retries same link after cancel and offline failure without duplicate open',
    (t) async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final dir = (await t.runAsync(
        () => Directory.systemTemp.createTemp('pg-invite-retry-'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      final store = (await t.runAsync(
        () => MallStore.open(root: dir, vault: TestVault()),
      ))!;
      final inbox = MallInviteInbox(codec: codec);
      addTearDown(inbox.dispose);
      final calls = <String>[];
      var offline = false;
      final cloud = MallShareCloud(
        uidForTest: () => 'receiver',
        callForTest: (d) async {
          calls.add(d['op'] as String);
          if (d['op'] == 'invite-preview') {
            if (offline) throw StateError('offline');
            return {
              ...row,
              'floorCount': 2,
              'shopCount': 1,
              'entranceCount': 1,
              'shopNames': ['Book shop'],
              'state': 'available',
              'requiresApproval': true,
              'ownerLabel': 'Companion',
            };
          }
          if (d['op'] == 'invite-join') return {'state': 'pending'};
          throw StateError('Unexpected request');
        },
      );
      final settings = AppSettings.memory();
      await settings.setLanguage(AppLanguage.english);
      final link = codec.link(code).toString();
      expect(inbox.receive(link), true);
      final delivery = inbox.take(safeToInterrupt: true)!;
      await t.pumpWidget(
        MaterialApp(
          home: MallSharePage(
            settings: settings,
            store: store,
            entries: const [],
            canPublish: false,
            cloud: cloud,
            inviteCodec: codec,
            inviteInbox: inbox,
            initialDelivery: delivery,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Received shared map: Test mall'), findsOneWidget);
      expect(calls, ['invite-preview']);
      expect(inbox.receive(link), true);
      expect(inbox.hasPending, false);
      await t.pumpAndSettle();
      expect(calls, ['invite-preview']);
      await tapLabel(t, 'Cancel');
      await t.pumpAndSettle();
      offline = true;
      expect(inbox.receive(link), true);
      expect(inbox.hasPending, true);
      await t.pumpAndSettle();
      expect(find.textContaining('Could not finish'), findsOneWidget);
      expect(calls, ['invite-preview', 'invite-preview']);
      offline = false;
      expect(inbox.receive(link), true);
      await t.pumpAndSettle();
      expect(find.text('Received shared map: Test mall'), findsOneWidget);
      await tapLabel(t, 'Join Mall Navigation');
      await t.pumpAndSettle();
      expect(find.textContaining('Application sent'), findsOneWidget);
      expect(calls, [
        'invite-preview',
        'invite-preview',
        'invite-preview',
        'invite-join',
      ]);
      expect(inbox.hasPending, false);
      expect(inbox.receive(link), true);
      await t.pumpAndSettle();
      expect(find.text('Received shared map: Test mall'), findsOneWidget);
      expect(calls.last, 'invite-preview');
      expect(calls.length, 5);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'owner confirmation precedes publishing the code; QR and shared URL are identical',
    (t) async {
      final ops = <String>[];
      final calls = <Object?>[];
      final management = {
        'inviteId': List.filled(32, 'b').join(),
        'open': true,
        'expiresAt': null,
        'maxApplicants': 1,
        'requiresApproval': true,
        'applications': <Object?>[],
        'allowedUid': null,
      };
      final cloud = MallShareCloud(
        uidForTest: () => 'sender',
        callForTest: (d) async {
          ops.add(d['op'] as String);
          if (d['op'] == 'list') {
            return {
              'shares': d['kind'] == 'owned' ? [row] : [],
              'after': null,
            };
          }
          if (d['op'] == 'invite-manage') return {};
          if (d['op'] == 'invite-create') return {...management, 'token': code};
          throw StateError('Unexpected request');
        },
      );
      final list = await cloud.listShares();
      const channel = MethodChannel('hk.pathguide/mall_invite');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (c) async {
            calls.add(c.arguments);
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final settings = AppSettings.memory();
      await settings.setLanguage(AppLanguage.english);
      await t.pumpWidget(
        MaterialApp(
          home: MallInviteOwnerPage(
            settings: settings,
            cloud: cloud,
            share: list.single,
            codec: codec,
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'Companion');
      await tapLabel(t, 'Create new private invitation');
      expect(ops.where((op) => op == 'invite-create'), isEmpty);
      await tapLabel(t, 'Create invitation');
      await t.pumpAndSettle();
      expect(ops.where((op) => op == 'invite-create'), hasLength(1));
      await tapLabel(t, 'Share invitation link');
      await tapLabel(t, 'Show QR code');
      expect(calls, [codec.link(code).toString(), codec.link(code).toString()]);
    },
  );

  testWidgets(
    'incoming link during active route is held until the user returns home',
    (t) async {
      final dir = (await t.runAsync(
        () => Directory.systemTemp.createTemp('pg-invite-home-'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      final store = (await t.runAsync(
        () => MallStore.open(root: dir, vault: TestVault()),
      ))!;
      final settings = AppSettings.memory();
      final inbox = MallInviteInbox(codec: codec);
      addTearDown(inbox.dispose);
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          home: AppShell(
            settings: settings,
            inviteInbox: inbox,
            navigationMallStore: () async => store,
          ),
        ),
      );
      await t.pumpAndSettle();
      unawaited(
        nav.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Current task')),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(inbox.receive(codec.link(code).toString()), true);
      await t.pumpAndSettle();
      expect(find.text('Current task'), findsOneWidget);
      expect(find.byType(MallSharePage), findsNothing);
      expect(inbox.hasPending, true);
      nav.currentState!.pop();
      await t.pumpAndSettle();
      expect(find.byType(MallSharePage), findsOneWidget);
      expect(inbox.hasPending, false);
      expect(find.textContaining('網上邀請需要'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
