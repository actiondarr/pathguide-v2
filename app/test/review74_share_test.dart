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
  for (final scenario in ['switch', 'policy', 'disposed']) {
    testWidgets('review: owner $scenario', (t) async {
      var uid = 'sender';
      final delayed = Completer<Map>();
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(620, 1400);
      addTearDown(t.view.reset);
      final ops = <String>[];
      final calls = <Object?>[];
      final management = {
        'inviteId': List.filled(32, 'b').join(),
        'open': true,
        'expiresAt': null,
        'maxApplicants': 8,
        'requiresApproval': false,
        'applications': <Object?>[
          {'uid': 'syntheticApplicant', 'state': 'joined'},
        ],
        'allowedUid': null,
      };
      final cloud = MallShareCloud(
        uidForTest: () => uid,
        callForTest: (d) async {
          ops.add(d['op'] as String);
          if (d['op'] == 'list') {
            return {
              'shares': d['kind'] == 'owned' ? [row] : [],
              'after': null,
            };
          }
          if (d['op'] == 'invite-manage') {
            return scenario == 'disposed' ? await delayed.future : management;
          }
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

      if (scenario == 'disposed') {
        await t.pumpWidget(const SizedBox());
        delayed.complete(management);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        return;
      }
      expect(find.textContaining('syntheticApplicant'), findsOneWidget);
      if (scenario == 'switch') {
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          if (state == AppLifecycleState.paused) uid = 'newAccount';
          t.binding.handleAppLifecycleStateChanged(state);
          await t.pump();
        }
        expect(t.takeException(), isNull);
        t.view.physicalSize = const Size(621, 1400);
        await t.pumpAndSettle();
        expect(find.textContaining('syntheticApplicant'), findsNothing);
        return;
      }
      expect(find.text('Current invitation and access'), findsOneWidget);
      expect(
        find.text(
          'Current application limit: 8 (including declined and pending)',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Current application expiry: no expiry'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Current invitation: eligible code holders can join without further approval',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Current invitation: no specific recipient ID'),
        findsOneWidget,
      );
      expect(
        find.text(
          'New invitation settings (do not change the current invitation)',
        ),
        findsOneWidget,
      );
      expect(
        t.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        true,
        reason: 'New draft retains safe defaults and is explicitly separate from current access',
      );
    });
  }
  testWidgets('review: reopen same invitation after sign-in prompt closed', (
    t,
  ) async {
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
    // The first sign-in check finished, but its receipt page is still open.
    // A second tap must be consumed again, not permanently deduplicated.
    expect(inbox.receive(codec.link(code).toString()), true);
    expect(inbox.hasPending, true);
    await t.pumpAndSettle();
    expect(inbox.hasPending, false);
    expect(find.byType(MallSharePage), findsOneWidget);
    expect(find.textContaining('網上邀請需要'), findsOneWidget);
    expect(t.takeException(), isNull);
    nav.currentState!.pop();
    await t.pumpAndSettle();
    expect(find.byType(MallSharePage), findsNothing);
    await t.pump(const Duration(minutes: 3));
    expect(inbox.receive(codec.link(code).toString()), true);
    await t.pumpAndSettle();
    expect(find.byType(MallSharePage), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
