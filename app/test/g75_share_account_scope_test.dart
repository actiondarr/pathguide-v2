import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_share_cloud.dart';
import 'package:pathguide/mall/mall_share_invite.dart';
import 'package:pathguide/mall/mall_share_invite_page.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'review74_share_test.dart' show codec, code, row;
import 'mall_page_test.dart' show tapLabel;

final _management = <String, Object?>{
  'inviteId': List.filled(32, 'b').join(),
  'open': true,
  'expiresAt': 2000000000000,
  'maxApplicants': 8,
  'requiresApproval': false,
  'applications': [
    {'uid': 'syntheticApplicant', 'state': 'pending'},
  ],
  'allowedUid': 'syntheticRecipient',
};
final _owned = {
  ...row,
  'recipientUids': ['syntheticMember'],
};

class _OwnerHost {
  _OwnerHost(this.t, {this.delayedFirstManage = false}) {
    cloud = MallShareCloud(
      uidForTest: () => uid,
      accountChangesForTest: accounts.stream,
      callForTest: (d) async {
        ops.add(d['op'] as String);
        if (d['expectedUid'] != uid) {
          invalidIdentityCalls++;
          throw StateError('Wrong synthetic identity');
        }
        if (d['op'] == 'list') {
          return {
            'shares': d['kind'] == 'owned' ? [_owned] : [],
            'after': null,
          };
        }
        if (d['op'] == 'invite-manage') {
          manages++;
          return delayedFirstManage && manages == 1
              ? delayed.future
              : management;
        }
        if (d['op'] == 'invite-create') {
          creates++;
          if (delayCreate) return created.future;
          return {...management, 'token': code};
        }
        throw StateError('Unexpected operation');
      },
    );
  }
  final WidgetTester t;
  final bool delayedFirstManage;
  final accounts = StreamController<String?>.broadcast(sync: true);
  final delayed = Completer<Map>();
  final created = Completer<Map>();
  final qr = Completer<Uint8List>();
  final ops = <String>[];
  late final MallShareCloud cloud;
  String? uid = 'sender';
  Map management = _management;
  int manages = 0, creates = 0, qrCalls = 0, invalidIdentityCalls = 0;
  bool delayCreate = false;
  final settings = AppSettings.memory();

  Future<void> open() async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(700, 2200);
    addTearDown(t.view.reset);
    addTearDown(accounts.close);
    addTearDown(() => expect(invalidIdentityCalls, 0));
    addTearDown(settings.dispose);
    const channel = MethodChannel('hk.pathguide/mall_invite');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (c) async {
      expect(c.arguments, codec.link(code).toString());
      if (c.method == 'qr') {
        qrCalls++;
        return qr.future;
      }
      throw StateError('Unexpected operation');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await settings.setLanguage(AppLanguage.english);
    final list = await cloud.listShares();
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
  }

  void assertHidden() {
    expect(find.textContaining('syntheticApplicant'), findsNothing);
    expect(find.textContaining('syntheticRecipient'), findsNothing);
    expect(find.textContaining('Current members:'), findsNothing);
    expect(find.textContaining('Current invitation and access'), findsNothing);
    expect(find.text('Copy invitation code'), findsNothing);
    expect(find.text('Copy invitation link'), findsNothing);
    expect(find.text('Show QR code'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Image), findsNothing);
    expect(find.text('Approve'), findsNothing);
  }

  Future<void> make() async {
    await t.enterText(find.byType(TextField).first, 'Test companion');
    await t.enterText(find.byType(TextField).last, 'syntheticPrivateInput');
    await tapLabel(t, 'Create new private invitation');
    await tapLabel(t, 'Create invitation');
    await t.pumpAndSettle();
  }

  Future<void> background() async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      t.binding.handleAppLifecycleStateChanged(state);
      await t.pump();
    }
  }

  Future<void> foreground() async {
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(state);
      await t.pump();
    }
    await t.pumpAndSettle();
  }
}

void main() {
  testWidgets(
    'auth stream: immediate sign-out redacts owner data, including form and link; late QR cannot restore it',
    (t) async {
      final h = _OwnerHost(t);
      await h.open();
      expect(find.textContaining('syntheticApplicant'), findsOneWidget);
      expect(find.textContaining('syntheticRecipient'), findsOneWidget);
      expect(find.text('Current members: 1/8'), findsOneWidget);
      expect(find.textContaining('Closes at'), findsOneWidget);
      await h.make();
      expect(find.text('Copy invitation link'), findsOneWidget);
      await tapLabel(t, 'Show QR code');
      expect(h.qrCalls, 1);
      h.uid = null;
      h.accounts.add(null);
      await t.pumpAndSettle();
      h.assertHidden();
      expect(find.textContaining('Account changed'), findsOneWidget);
      // A -> signed out -> A while the previous async request is still pending.
      h.uid = 'sender';
      h.accounts.add('sender');
      h.qr.complete(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2+8AAAAASUVORK5CYII=',
        ),
      );
      await t.pumpAndSettle();
      h.assertHidden();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'late management and rapid A-B-A response cannot expose prior applicants',
    (t) async {
      final h = _OwnerHost(t, delayedFirstManage: true);
      await h.open();
      expect(h.manages, 1);
      h.assertHidden();
      h.uid = 'another';
      h.accounts.add('another');
      h.uid = 'sender';
      h.accounts.add('sender');
      h.delayed.complete(_management);
      await t.pumpAndSettle();
      h.assertHidden();
      expect(find.textContaining('Account changed'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'background clears verified content and ignores old create after fresh same-owner verification',
    (t) async {
      final h = _OwnerHost(t)..delayCreate = true;
      await h.open();
      expect(find.textContaining('syntheticApplicant'), findsOneWidget);
      await h.make();
      expect(h.creates, 1);
      await h.background();
      h.assertHidden();
      h.management = {
        ..._management,
        'applications': <Object?>[
          {'uid': 'freshApplicant', 'state': 'joined'},
        ],
        'allowedUid': null,
        'maxApplicants': 2,
      };
      await h.foreground();
      expect(
        h.manages,
        2,
        reason:
            'ops=${h.ops}; lifecycle=${t.binding.lifecycleState}; ${t.widgetList<Text>(find.byType(Text)).map((w) => w.data).join('|')}',
      );
      expect(find.textContaining('freshApplicant'), findsOneWidget);
      expect(find.textContaining('syntheticApplicant'), findsNothing);
      expect(
        find.text(
          'Current application limit: 2 (including declined and pending)',
        ),
        findsOneWidget,
      );
      expect(
        t.widget<TextField>(find.byType(TextField).first).controller!.text,
        isEmpty,
      );
      h.created.complete({..._management, 'token': code});
      await t.pumpAndSettle();
      expect(find.textContaining('syntheticApplicant'), findsNothing);
      expect(find.text('Copy invitation link'), findsNothing);
      expect(find.textContaining('freshApplicant'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  test('dedupe is limited to queued and open presentations, and other invitations wait', () {
    final inbox = MallInviteInbox(codec: codec);
    addTearDown(inbox.dispose);
    final other = '${List.filled(42, 'B').join()}A';
    expect(inbox.receive(codec.link(code).toString()), true);
    final first = inbox.take(safeToInterrupt: true)!;
    expect(first.code, code);
    expect(inbox.receive(codec.link(code).toString()), true);
    expect(inbox.hasPending, false);
    expect(inbox.receive(codec.link(other).toString()), true);
    expect(inbox.take(safeToInterrupt: true), isNull);
    inbox.complete(first);
    expect(inbox.take(safeToInterrupt: false), isNull);
    final second = inbox.take(safeToInterrupt: true)!;
    expect(second.code, other);
    inbox.complete(second);
    expect(inbox.receive(codec.link(code).toString()), true);
    expect(inbox.take(safeToInterrupt: true)?.code, code);
  });
}
