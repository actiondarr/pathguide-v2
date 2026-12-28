// Synthetic service identity + complete real Flutter management and preview
// surfaces. No real account, invitation, network, or phone.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_share_cloud.dart';
import 'package:pathguide/mall/mall_share_invite.dart';
import 'package:pathguide/mall/mall_share_invite_page.dart';
import 'package:pathguide/mall/mall_share_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/app_theme.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'support/g15_capture.dart';

const _codec = MallInviteLinkCodec('invite.invalid');
const _token = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
final _row = <String, Object?>{
  'ownerUid': 'syntheticOwner',
  'shareId': 'a' * 32,
  'label': 'Test Mall',
  'version': 4,
  'revision': 7,
  'digest': 'b' * 64,
  'byteLength': 100,
  'sourceId': 'syntheticMall',
  'sourceRevision': 9,
  'recipientUids': ['syntheticMember'],
};

class _Fixture {
  int creates = 0, previews = 0, joins = 0;
  final expiry = DateTime.utc(2035, 4, 1, 13, 20);
  late Map<String, Object?> management = {
    'inviteId': 'c' * 32,
    'open': true,
    'expiresAt': expiry.millisecondsSinceEpoch,
    'maxApplicants': 7,
    'requiresApproval': false,
    'applications': [
      {'uid': 'oldPending', 'state': 'pending'},
    ],
    'allowedUid': 'oldTarget',
  };
  final outbound = <Map<String, Object?>>[];
  late final owner = MallShareCloud(
    uidForTest: () => 'syntheticOwner',
    callForTest: (r) async {
      outbound.add(r);
      expectSync(r['expectedUid'], 'syntheticOwner');
      switch (r['op']) {
        case 'list':
          return {
            'shares': r['kind'] == 'owned' ? [_row] : [],
            'after': null,
          };
        case 'invite-manage':
          return management;
        case 'invite-create':
          creates++;
          expectSync(r['shareId'], _row['shareId']);
          expectSync(r['expectedRevision'], 7);
          expectSync(r['maxApplicants'], 3);
          expectSync(r['expiresInHours'], null);
          expectSync(r['requiresApproval'], true);
          expectSync(r['ownerLabel'], 'New Companion');
          expectSync(r['allowedUid'], 'newTarget');
          return {
            ...(management = {
              'inviteId': 'd' * 32,
              'open': true,
              'expiresAt': null,
              'maxApplicants': r['maxApplicants'],
              'requiresApproval': r['requiresApproval'],
              'applications': [],
              'allowedUid': r['allowedUid'],
            }),
            'token': _token,
          };
        default:
          throw StateError('Unexpected owner operation: ${r['op']}');
      }
    },
  );
  late final recipient = MallShareCloud(
    uidForTest: () => 'newTarget',
    callForTest: (r) async {
      outbound.add(r);
      expectSync(r['expectedUid'], 'newTarget');
      expectSync(r['token'], _token);
      switch (r['op']) {
        case 'invite-preview':
          previews++;
          return {
            ..._row,
            'ownerLabel': 'New Companion',
            'floorCount': 3,
            'shopCount': 2,
            'entranceCount': 1,
            'shopNames': ['Book shop', 'Cafe'],
            'state': 'available',
            'requiresApproval': true,
          };
        case 'invite-join':
          joins++;
          expectSync(r['version'], 4);
          expectSync(r['digest'], _row['digest']);
          return {'state': 'pending'};
        default:
          throw StateError('Unexpected recipient operation: ${r['op']}');
      }
    },
  );
}

class _MatrixUI {
  _MatrixUI(this.t, this.name, this.reader, this.english);
  final WidgetTester t;
  final String name;
  final bool reader, english;
  int semanticTaps = 0, touchTaps = 0;
  String l(String zh, String en) => english ? en : zh;
  Finder txt(String zh, String en) => find.text(l(zh, en));
  Future<void> reveal(Finder target, {bool up = false}) async {
    await t.pumpAndSettle();
    // Lists build lazily. Use the actual scrollable before searching its
    // children again. Dialogs obscure the underlying list.
    for (var i = 0; i < 32 && target.evaluate().isEmpty; i++) {
      final scroll = find.byType(Scrollable);
      final visible = scroll.hitTestable();
      if (visible.evaluate().isEmpty) {
        await t.pump(const Duration(milliseconds: 50));
        continue;
      }
      await t.drag(visible.last, Offset(0, up ? 175 : -175));
      await t.pumpAndSettle();
    }
    expect(
      target,
      findsAtLeastNWidgets(1),
      reason: '$target must exist ($name)',
    );
    await t.ensureVisible(target.last);
    await t.pumpAndSettle();
  }

  Future<void> button(String zh, String en, {bool up = false}) async {
    await activate(txt(zh, en), up: up, description: l(zh, en));
  }

  Future<void> activate(
    Finder f, {
    bool up = false,
    required String description,
  }) async {
    await reveal(f, up: up);
    final target = f.hitTestable().last;
    expect(target, findsOneWidget);
    if (reader) {
      final n = t.getSemantics(target);
      expect(
        n.getSemanticsData().hasAction(ui.SemanticsAction.tap),
        true,
        reason: '$description is an accessible action',
      );
      expect(
        t.semantics.simulatedAccessibilityTraversal().any((s) => s.id == n.id),
        true,
        reason: '$description is reachable in accessibility traversal',
      );
      t.semantics.tap(find.semantics.byPredicate((s) => s.id == n.id));
      semanticTaps++;
    } else {
      await t.tap(target);
      touchTaps++;
    }
    await t.pump(const Duration(milliseconds: 400));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pumpAndSettle();

    expect(
      t.takeException(),
      isNull,
      reason: 'no layout/interaction exception in $name',
    );
  }

  Future<void> text(String zh, String en, {bool up = false}) async {
    final target = txt(zh, en);
    await reveal(target, up: up);
    expect(target, findsAtLeastNWidgets(1));
    expect(
      t.renderObject<RenderParagraph>(target.last).didExceedMaxLines,
      false,
      reason: 'Visible text must not be shortened: ${l(zh, en)}',
    );
  }

  Future<void> shot(String key) async => captureG15(t, 'g75-share-$name-$key');
}

void main() {
  for (final english in [false, true]) {
    for (final compact in [false, true]) {
      for (final scale in [1.0, 2.0]) {
        for (final reader in [false, true]) {
          final name =
              '${english ? 'en' : 'zh'}-${compact ? '320' : '430'}-${scale.toInt()}x-${reader ? 'ax' : 'touch'}';
          testWidgets('G75 share UI $name', (t) async {
            final theme = await g15CaptureTheme(t) ?? buildAppTheme();
            t.view.devicePixelRatio = 1;
            t.view.physicalSize = compact
                ? const Size(320, 568)
                : const Size(430, 932);
            t.platformDispatcher.textScaleFactorTestValue = scale;
            t.platformDispatcher.accessibilityFeaturesTestValue =
                FakeAccessibilityFeatures(
                  accessibleNavigation: reader,
                  supportsAnnounce: reader,
                );
            t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
            addTearDown(t.view.reset);
            addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
            addTearDown(
              t.platformDispatcher.clearAccessibilityFeaturesTestValue,
            );
            final semantic = t.ensureSemantics();

            final settings = AppSettings.memory(
              language: english ? AppLanguage.english : AppLanguage.chinese,
            );
            addTearDown(settings.dispose);
            final u = _MatrixUI(t, name, reader, english), service = _Fixture();
            final root = (await t.runAsync(
              () => Directory.systemTemp.createTemp('pg75-share-matrix-'),
            ))!;
            addTearDown(() => root.delete(recursive: true));
            final stores = (await t.runAsync(
              () async => (
                await MallStore.open(
                  root: Directory('${root.path}/owner'),
                  vault: TestVault(),
                  shareCloud: service.owner,
                ),
                await MallStore.open(
                  root: Directory('${root.path}/recipient'),
                  vault: TestVault(),
                  shareCloud: service.recipient,
                ),
              ),
            ))!;
            final links = <String>[];
            const native = MethodChannel('hk.pathguide/mall_invite');
            final messenger = TestDefaultBinaryMessengerBinding
                .instance
                .defaultBinaryMessenger;
            messenger.setMockMethodCallHandler(native, (m) async {
              expectSync(m.method, 'share');
              links.add(m.arguments as String);
              return null;
            });
            addTearDown(() => messenger.setMockMethodCallHandler(native, null));
            await t.pumpWidget(
              MaterialApp(
                theme: theme,
                debugShowCheckedModeBanner: false,
                home: MallSharePage(
                  settings: settings,
                  store: stores.$1,
                  entries: const [],
                  canPublish: true,
                  cloud: service.owner,
                  inviteCodec: _codec,
                ),
              ),
            );
            try {
              await u.button('組員共享', 'Group sharing');
              await u.shot('group');
              await u.button('管理已分享嘅路網', 'Manage maps I shared');
              await u.button('Test Mall，分享版本 4', 'Test Mall, shared version 4');
              await u.button('管理私人邀請', 'Manage private invitations');
              expect(find.byType(MallInviteOwnerPage), findsOneWidget);
              await u.text(
                '建立新邀請嘅設定（不會改動現有邀請）',
                'New invitation settings (do not change the current invitation)',
              );
              await u.shot('new-form');
              // Read the actual server settings, not the defaults of the new form.
              await u.text('現有邀請及權限', 'Current invitation and access');
              await u.text('現有組員：1/8', 'Current members: 1/8');
              await u.text(
                '現有邀請名額：7 位申請人（含拒絕或待批）',
                'Current application limit: 7 (including declined and pending)',
              );
              await u.text(
                '現有邀請：符合權限嘅持碼者可直接加入',
                'Current invitation: eligible code holders can join without further approval',
              );
              await u.text(
                '現有邀請指定收件編號：oldTarget',
                'Current invitation recipient ID: oldTarget',
              );
              await u.text(
                '於 ${service.expiry.toLocal()} 截止',
                'Closes at ${service.expiry.toLocal()}',
              );
              await u.shot('current-metadata');
              await u.reveal(u.txt('停止新加入', 'Stop new applications'));
              expect(
                t
                    .getSemantics(u.txt('停止新加入', 'Stop new applications'))
                    .getSemanticsData()
                    .hasAction(ui.SemanticsAction.tap),
                true,
              );
              await u.reveal(u.txt('批准加入', 'Approve'));
              expect(
                t
                    .getSemantics(u.txt('批准加入', 'Approve'))
                    .getSemanticsData()
                    .hasAction(ui.SemanticsAction.tap),
                true,
              );
              await u.reveal(u.txt('拒絕申請', 'Decline'));
              expect(
                t
                    .getSemantics(u.txt('拒絕申請', 'Decline'))
                    .getSemanticsData()
                    .hasAction(ui.SemanticsAction.tap),
                true,
              );
              // Form fields are independent and begin with their own settings.
              final nameField = find.byKey(
                const ValueKey('mall-invite-owner-name'),
              );
              final uidField = find.byKey(
                const ValueKey('mall-invite-owner-recipient'),
              );
              await u.reveal(nameField, up: true);
              expect(t.widget<TextField>(nameField).controller!.text, isEmpty);
              await u.text('顯示嘅分享者稱呼', 'Sender display name', up: true);
              await u.shot('sender-label');
              await u.reveal(nameField);
              expect(
                t.getSemantics(nameField).getSemanticsData().label,
                contains(u.l('顯示嘅分享者稱呼', 'Sender display name')),
              );
              await t.enterText(nameField, 'New Companion');
              await u.reveal(uidField);
              await u.text(
                '指定收件編號（選填）',
                'Specific recipient ID (optional)',
                up: true,
              );
              await u.shot('recipient-label');
              await u.reveal(uidField);
              expect(
                t.getSemantics(uidField).getSemanticsData().label,
                contains(u.l('指定收件編號（選填）', 'Specific recipient ID (optional)')),
              );
              await t.enterText(uidField, 'newTarget');
              FocusManager.instance.primaryFocus?.unfocus();
              await t.pumpAndSettle();
              // Choose a real dropdown option, never directly set a form field value.
              final limit = find.byWidgetPredicate(
                (w) => w is DropdownButton<int> && w.items?.length == 8,
              );
              await u.text(
                '最多申請人數（含拒絕或待批）',
                'Maximum applications (including declined and pending)',
              );
              await u.shot('capacity-label');
              await u.activate(limit, description: 'application limit');
              await u.button('3', '3');
              final expiry = find.byWidgetPredicate(
                (w) => w is DropdownButton<int> && w.items?.length == 4,
              );
              await u.text('新加入期限', 'Application expiry');
              await u.activate(expiry, description: 'expiry');
              await u.button('不限期', 'No expiry');
              await u.reveal(find.byType(SwitchListTile));
              expect(
                t.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
                true,
              );
              await u.button('建立新私人邀請', 'Create new private invitation');
              expect(service.creates, 0);
              await u.shot('create-confirm');
              await u.button('取消', 'Cancel');
              expect(service.creates, 0);
              await u.text(
                '現有邀請名額：7 位申請人（含拒絕或待批）',
                'Current application limit: 7 (including declined and pending)',
              );
              await u.text(
                '現有邀請指定收件編號：oldTarget',
                'Current invitation recipient ID: oldTarget',
              );
              await u.button(
                '建立新私人邀請',
                'Create new private invitation',
                up: true,
              );
              await u.button('確認建立', 'Create invitation');
              expect(service.creates, 1);
              await u.text(
                '現有邀請名額：3 位申請人（含拒絕或待批）',
                'Current application limit: 3 (including declined and pending)',
              );
              await u.text(
                '現有邀請：每位申請人需要批准',
                'Current invitation: each applicant requires approval',
              );
              await u.text(
                '現有邀請指定收件編號：newTarget',
                'Current invitation recipient ID: newTarget',
              );
              await u.text(
                '現有邀請期限：不限期',
                'Current application expiry: no expiry',
              );
              await u.button('分享連結', 'Share invitation link');
              expect(links, [_codec.link(_token).toString()]);
              await u.reveal(u.txt('顯示 QR Code', 'Show QR code'));
              expect(
                t
                    .getSemantics(u.txt('顯示 QR Code', 'Show QR code'))
                    .getSemanticsData()
                    .hasAction(ui.SemanticsAction.tap),
                true,
              );
              await u.shot('new-link-actions');
              // Recipient receives the exact generated synthetic link on a different
              // encrypted installation: cancel/reopen/submit without a second token.
              final inbox = MallInviteInbox(codec: _codec);
              addTearDown(inbox.dispose);
              expect(inbox.receive(links.single), true);
              final delivery = inbox.take(safeToInterrupt: true)!;
              await t.pumpWidget(
                MaterialApp(
                  key: UniqueKey(),
                  theme: theme,
                  debugShowCheckedModeBanner: false,
                  home: MallSharePage(
                    settings: settings,
                    store: stores.$2,
                    entries: const [],
                    canPublish: false,
                    cloud: service.recipient,
                    inviteCodec: _codec,
                    inviteInbox: inbox,
                    initialDelivery: delivery,
                  ),
                ),
              );
              await t.pumpAndSettle();
              await u.text(
                '收到共享路網：Test Mall',
                'Received shared map: Test Mall',
              );
              await u.text(
                '分享者（自行填寫）：New Companion',
                'Sender (self-entered): New Companion',
              );
              await u.text(
                '分享者帳戶：syntheticOwner',
                'Sender account: syntheticOwner',
              );
              await u.text(
                '3 層 · 2 間店 · 1 個已接駁入口',
                '3 floors · 2 shops · 1 linked entrances',
              );
              await u.button(
                '查看包含嘅目的地（最多32個）',
                'View included destinations (up to 32)',
              );
              await u.text('Book shop', 'Book shop');
              await u.text('Cafe', 'Cafe');
              await u.text(
                '需要分享者批准。批准前不能下載。',
                'The sender must approve you before you can download.',
              );
              await u.text(
                '加入或掃描 QR Code 唔代表你已經到達商場；唔會開始導航。',
                'Joining or scanning a QR code does not confirm your location or start navigation.',
              );
              await u.shot('preview');
              await u.button('取消', 'Cancel');
              expect(service.joins, 0);
              expect(service.previews, 1);
              expect(inbox.hasPending, false);
              expect(inbox.receive(links.single), true);
              await t.pumpAndSettle();
              expect(service.previews, 2);
              await u.button('加入商場導航', 'Join Mall Navigation');
              expect(service.joins, 1);
              await u.text(
                '已提交申請。請等分享者批准，再到「組員共享」接收。',
                'Application sent. Wait for approval, then receive the map via Group sharing.',
              );
              expect((await t.runAsync(stores.$2.list)), isEmpty);
              expect(service.outbound.where((r) => r['op'] == 'get'), isEmpty);
              await u.shot('pending');
              expect(reader ? u.semanticTaps : u.touchTaps, 16);
              debugPrint(
                '[G75-SHARE-MATRIX] $name ax=${u.semanticTaps} touch=${u.touchTaps}',
              );
              expect(t.takeException(), isNull);
            } finally {
              await t.pumpWidget(const SizedBox());
              await t.pumpAndSettle();
              semantic.dispose();
            }
          }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
        }
      }
    }
  }
}
