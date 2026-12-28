import 'dart:async';

import 'package:flutter/material.dart';
import 'package:cloud_functions/cloud_functions.dart'
    show FirebaseFunctionsException;
import 'package:flutter/services.dart';

import '../route_memory/route_package.dart';
import '../settings/app_settings.dart';
import 'mall_store.dart';
import 'mall_share_cloud.dart';
import 'mall_widgets.dart';
import 'mall_share_invite.dart';
import 'mall_share_invite_page.dart';

/// Only grants access to a document that the user selected in the system picker.
class MallPackageFiles {
  const MallPackageFiles();
  static const _channel = MethodChannel('hk.pathguide/route_storage');
  Future<Uint8List?> pick() =>
      _channel.invokeMethod<Uint8List>('pickMallPackage');
  Future<bool> export(Uint8List bytes) async =>
      await _channel.invokeMethod<bool>('exportMallPackage', {
        'bytes': bytes,
      }) ??
      false;
}

class MallSharePage extends StatefulWidget {
  const MallSharePage({
    super.key,
    required this.settings,
    required this.store,
    required this.entries,
    required this.canPublish,
    this.files = const MallPackageFiles(),
    this.cloud,
    this.initialInvitation,
    this.inviteInbox,
    this.initialDelivery,
    this.inviteCodec = MallInviteLinkCodec.configured,
  });
  final AppSettings settings;
  final MallStore store;
  final List<RouteLibraryEntry> entries;
  final bool canPublish;
  final MallPackageFiles files;
  final MallShareCloud? cloud;
  final String? initialInvitation;
  final MallInviteInbox? inviteInbox;
  final MallInviteDelivery? initialDelivery;
  final MallInviteLinkCodec inviteCodec;

  @override
  State<MallSharePage> createState() => _MallSharePageState();
}

class _MallSharePageState extends State<MallSharePage>
    with WidgetsBindingObserver {
  MallInviteDelivery? _delivery;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.inviteInbox?.addListener(_inviteChanged);
    _delivery = widget.initialDelivery;
    final initial = widget.initialInvitation;
    if (initial != null && _delivery == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _run(() => _receiveInvitation(initial));
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (mounted) {
      setState(() => _foreground = state == AppLifecycleState.resumed);
    }
  }

  void _inviteChanged() {
    if (mounted) setState(() {});
  }

  bool get _canPresentInvite =>
      mounted &&
      _foreground &&
      !_busy &&
      widget.inviteInbox != null &&
      ModalRoute.of(context)?.isCurrent == true;

  Future<void> _presentInvite() async {
    final inbox = widget.inviteInbox;
    if (inbox == null || !_canPresentInvite) return;
    final delivery = _delivery ?? inbox.take(safeToInterrupt: true);
    if (delivery == null) return;
    _delivery = delivery;
    try {
      await _run(() => _receiveInvitation(delivery.code));
    } finally {
      if (identical(_delivery, delivery)) _delivery = null;
      if (mounted) setState(() {});
      inbox.complete(delivery);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.inviteInbox?.removeListener(_inviteChanged);
    final delivery = _delivery;
    _delivery = null;
    if (delivery != null) {
      final inbox = widget.inviteInbox;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => inbox?.complete(delivery),
      );
    }
    super.dispose();
  }

  bool _busy = false;
  String? _message;
  String t(String zh, String en) => mallText(widget.settings, zh, en);
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on FormatException {
      if (mounted) {
        _message = t(
          '路網包未能核對。請使用完整、相容嘅 .pgmall 檔案，或者重新下載。',
          'Map package could not be verified. Select a complete, compatible .pgmall file or download it again.',
        );
      }
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        _message = switch (e.code) {
          'unavailable' || 'deadline-exceeded' => t(
            '而家連唔到共享服務，未能核對網上資料。手機已儲存嘅資料仍然保留。請稍後重試。',
            'Cannot reach the sharing service to check online data. Saved data remains on this iPhone. Try again later.',
          ),
          'resource-exhausted' => t(
            '暫時已達網上分享嘅用量或儲存上限。請稍後再試。',
            'An online sharing or storage limit was reached. Try again later.',
          ),
          'permission-denied' || 'unauthenticated' => t(
            '呢個帳號未獲准。請核對登入帳號，或者請同行者確認收件編號。',
            'This account is not authorized. Check your sign-in or ask the companion to verify your recipient ID.',
          ),
          'already-exists' || 'aborted' || 'failed-precondition' => t(
            '網上資料或帳號狀態已有更改。請重新開啟共享名單後再試。',
            'The share or account state changed. Reopen the sharing list and try again.',
          ),
          'not-found' || 'unimplemented' => t(
            '暫時搵唔到呢份共享路網或共享服務。請核對資料，或改用「檔案」接收離線副本。',
            'The share or service is not available. Check the details or receive an offline copy using Files.',
          ),
          _ => t(
            '未能確認網上操作結果。請重新開啟共享名單核對。',
            'Could not verify the online result. Reopen the sharing list to check.',
          ),
        };
      }
    } on PlatformException catch (e) {
      if (mounted) {
        _message = e.code == 'mall_share_file'
            ? t(
                '未能讀取或儲存路網檔案。請揀有效嘅 .pgmall 檔案，並檢查可用空間。',
                'Could not read or save the map file. Choose a valid .pgmall file and check free space.',
              )
            : t(
                '未能核實操作結果。請檢查連線，再重新開啟組員共享核對。',
                'Could not verify the result. Check your connection and reopen group sharing.',
              );
      }
    } on MallSharedAccessFailure catch (e) {
      if (mounted) {
        _message = switch (e.access) {
          MallSnapshotAccess.noAccess => t(
            '呢個帳號冇權限使用呢份共享路網。請核對帳號，或請同行者重新分享。',
            'This account cannot use the shared map. Check the account or ask the companion to share it again.',
          ),
          MallSnapshotAccess.newerVersion => t(
            '路網已有更新，未有儲存舊版本。請重新接收最新版本。',
            'The map changed. The old version was not saved. Receive the latest version.',
          ),
          _ => t(
            '未能連線核對共享路網。請檢查網絡同登入帳號，再重試。',
            'Could not verify this shared map online. Check the connection and account, then retry.',
          ),
        };
      }
    } on RouteStoreFailure catch (e) {
      if (mounted) {
        _message = switch (e.problem) {
          RouteProblem.conflict => t(
            '副本已存在、唔係較新版本，或路網已更改。請返回核對現有路網。',
            'The copy already exists, is not newer, or the map changed. Review the current maps.',
          ),
          RouteProblem.capacity => t(
            '未有足夠空間匯入。請檢查可用空間。',
            'Not enough room to import. Check available storage.',
          ),
          _ => t(
            '未能核對路網。請重新開啟已錄路網，再試一次。',
            'Could not verify the map. Reopen your saved maps and retry.',
          ),
        };
      }
    } catch (_) {
      if (mounted) {
        _message = t(
          '未能完成。請核對所選檔案、可用空間或連線，再重試。',
          'Could not finish. Check the selected file, free space or connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body, String button) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: Text(title),
            content: Text(body),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(t('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(button),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<RouteLibraryEntry?> _choose() async {
    final entries = (await widget.store.list())
        .where(
          (e) => e.problem == null && !e.isCloudShare && !e.sharedUnavailable,
        )
        .toList();
    if (!mounted) return null;
    if (entries.isEmpty) {
      _message = t(
        '未有可分享嘅路網。請先儲存一個商場路網。',
        'No saved maps to share. Save a mall map first.',
      );
      return null;
    }
    return showDialog<RouteLibraryEntry>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(t('揀要分享嘅路網', 'Choose a map to share')),
        children: [
          for (final entry in entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, entry),
              child: Text(entry.name),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('取消', 'Cancel')),
          ),
        ],
      ),
    );
  }

  String get _contents => t(
    '檔案包括商場地標相片、店舖名稱及已錄嘅入口位置。唔包括帳戶或私人設定。只同信任嘅人分享。對方儲存咗嘅副本無法遙距收回。',
    'Includes landmark photos, shop names and recorded entrances. Account details and private settings are not included. Only share with someone you trust. A saved copy cannot be taken back remotely.',
  );

  Future<void> _export() async {
    final entry = await _choose();
    if (entry == null || !mounted) return;
    if (!await _confirm(
      t('匯出「${entry.name}」？', 'Export “${entry.name}”?'),
      _contents,
      t('揀儲存位置', 'Choose save location'),
    )) {
      return;
    }
    if (!mounted) return;
    final bytes = await widget.store.exportShared(entry.id);
    if (!mounted) return;
    final saved = await widget.files.export(bytes);
    if (mounted) {
      _message = saved
          ? t('已匯出路網檔案。', 'Map file exported.')
          : t('已取消匯出。', 'Export cancelled.');
    }
  }

  Future<void> _review(
    Uint8List bytes, {
    String? accountUid,
    MallCloudShare? cloudShare,
  }) async {
    final p = await widget.store.previewSharedAsync(bytes);
    if (!mounted) return;
    final ok = await _confirm(
      t('匯入「${p.name}」？', 'Import “${p.name}”?'),
      t(
            '來源版本 ${p.version}。有 ${p.floorCount} 層、${p.shopCount} 間店、${p.viewCount} 張地標相片。只匯入你信任嘅來源。儲存為獨立副本，唔會覆蓋現有路網，亦唔會開始導航。',
            'Source version ${p.version}. ${p.floorCount} floors, ${p.shopCount} shops, ${p.viewCount} landmark photos. Only import from a source you trust. Saves a separate copy without replacing any map or starting navigation.',
          ) +
          (cloudShare == null
              ? t(
                  ' 呢份檔案可以離線用，唔會自動收到更新。如果係同一來源嘅較新版本，舊匯入副本會保留，但唔再用來導航。檔名同檔案校驗碼唔能夠證明係邊個發出。',
                  ' This offline file does not update itself. If it is a newer version from the same source, the old imported copy is kept but cannot be used for navigation. A filename or checksum does not prove who sent it.',
                )
              : t(
                  ' 每次開啟共享路網都要連線核對版本同權限。離線、已撤回或版本過舊時唔可以用舊副本開始導航。',
                  ' Opening a shared map requires an online version and access check. An offline, revoked or outdated copy cannot start navigation.',
                )),
      t('儲存獨立副本', 'Save separate copy'),
    );
    if (!ok || !mounted || (accountUid != null && !_sameAccount(accountUid))) {
      return;
    }
    final saved = await widget.store.importShared(
      bytes,
      confirmedDigest: p.digest,
      cloudOwnerUid: cloudShare?.ownerUid,
      cloudShareId: cloudShare?.shareId,
      cloudVersion: cloudShare?.version,
    );
    if (mounted) {
      _message = t(
        '已儲存「${saved.map.name}」。可以返回商場導航選用。',
        'Saved “${saved.map.name}”. Go back to Mall Navigation to use it.',
      );
    }
  }

  Future<void> _import() async {
    final bytes = await widget.files.pick();
    if (!mounted) return;
    if (bytes == null) {
      _message = t('已取消匯入。', 'Import cancelled.');
      return;
    }
    await _review(bytes);
  }

  late final MallShareCloud _cloud = widget.cloud ?? MallShareCloud();
  bool _sameAccount(String uid) => mounted && _cloud.currentUid == uid;

  Future<T?> _select<T>(String title, List<({String label, T value})> options) {
    if (!mounted) return Future.value(null);
    return showDialog<T>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(title),
        children: [
          for (final option in options)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, option.value),
              child: Text(option.label),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('取消', 'Cancel')),
          ),
        ],
      ),
    );
  }

  Future<List<String>?> _recipientIds(String uid, List<String> existing) async {
    var input = existing.join('\n');
    return showDialog<List<String>>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, refresh) {
          final ids = input
              .trim()
              .split(RegExp(r'[\s,，]+'))
              .where((s) => s.isNotEmpty)
              .toSet()
              .toList();
          final valid =
              ids.isNotEmpty &&
              ids.length <= 8 &&
              !ids.contains(uid) &&
              ids.every((s) => RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(s));
          return AlertDialog(
            scrollable: true,
            title: Text(t('指定收件組員', 'Choose recipients')),
            content: TextFormField(
              initialValue: existing.join('\n'),
              maxLength: 1031,
              maxLines: 3,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: t(
                  '組員收件編號，每行一個，最多八個',
                  'Recipient IDs, one per line, up to eight',
                ),
              ),
              onChanged: (v) => refresh(() => input = v),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(t('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: valid ? () => Navigator.pop(dialog, ids) : null,
                child: Text(t('核對收件人', 'Review recipients')),
              ),
            ],
          );
        },
      ),
    );
  }

  String _version(MallCloudShare share) => t(
    '${share.label}，分享版本 ${share.version}',
    '${share.label}, shared version ${share.version}',
  );
  Future<MallCloudShare?> _chooseCloud(
    String uid, {
    required bool owner,
  }) async {
    final all = await _cloud.listShares();
    if (!_sameAccount(uid)) return null;
    final visible = all
        .where((s) => owner ? s.ownerUid == uid : s.ownerUid != uid)
        .toList();
    if (visible.isEmpty) {
      _message = owner
          ? t('你未有已分享嘅路網。', 'You have not shared a map yet.')
          : t(
              '暫時冇組員分享路網俾你。可以將你嘅收件編號交俾同行者。',
              'No maps have been shared with you. Give your recipient ID to a companion.',
            );
      return null;
    }
    return _select(t('揀一份共享路網', 'Choose a shared map'), [
      for (final s in visible) (label: _version(s), value: s),
    ]);
  }

  bool get _onlineAvailable =>
      widget.cloud != null ||
      const bool.fromEnvironment('MALL_SHARE_CLOUD_ENABLED');
  Future<void> _openInviteOwner(MallCloudShare share) async {
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MallInviteOwnerPage(
          settings: widget.settings,
          cloud: _cloud,
          share: share,
          codec: widget.inviteCodec,
        ),
      ),
    );
  }

  Future<void> _receiveInvitation([String? initial]) async {
    if (!_onlineAvailable || _cloud.currentUid == null) {
      _message = t(
        '網上邀請需要啟用服務同 Google 登入。請喺設定登入，再貼上邀請連結或邀請碼。',
        'Online invitations need the enabled service and Google sign-in. Sign in in Settings, then paste the invitation link or code.',
      );
      return;
    }
    final uid = _cloud.currentUid!;
    var input = initial ?? '';
    if (initial == null) {
      final result = await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
          scrollable: true,
          title: Text(t('貼上邀請', 'Paste invitation')),
          content: TextFormField(
            initialValue: input,
            autocorrect: false,
            enableSuggestions: false,
            maxLength: 400,
            decoration: InputDecoration(
              labelText: t('邀請連結或邀請碼', 'Invitation link or code'),
            ),
            onChanged: (v) => input = v,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: Text(t('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(d, input),
              child: Text(t('核對邀請', 'Verify invitation')),
            ),
          ],
        ),
      );
      if (result == null || !_sameAccount(uid)) return;
      input = result;
    }
    String code;
    try {
      code = widget.inviteCodec.parse(input);
    } on FormatException {
      _message = t(
        '唔係有效嘅 PathGuide 私人邀請。請核對連結或邀請碼。',
        'This is not a valid PathGuide invitation. Check the link or code.',
      );
      return;
    }
    final preview = await _cloud.previewInvite(code);
    if (!mounted || !_sameAccount(uid)) return;
    final title = t(
      '收到共享路網：${preview.share.label}',
      'Received shared map: ${preview.share.label}',
    );
    final confirm = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t(
                '分享者（自行填寫）：${preview.ownerLabel}',
                'Sender (self-entered): ${preview.ownerLabel}',
              ),
            ),
            Text(
              t(
                '分享者帳戶：${preview.share.ownerUid}',
                'Sender account: ${preview.share.ownerUid}',
              ),
            ),
            Text(
              t(
                '${preview.floorCount} 層 · ${preview.shopCount} 間店 · ${preview.entranceCount} 個已接駁入口',
                '${preview.floorCount} floors · ${preview.shopCount} shops · ${preview.entranceCount} linked entrances',
              ),
            ),
            if (preview.shopNames.isNotEmpty)
              ExpansionTile(
                title: Text(
                  t('查看包含嘅目的地（最多32個）', 'View included destinations (up to 32)'),
                ),
                children: [
                  for (final n in preview.shopNames) ListTile(title: Text(n)),
                ],
              ),
            Text(
              preview.state == 'joined'
                  ? t(
                      '你已經加入，可以下載路網。',
                      'You already joined and may download the map.',
                    )
                  : preview.requiresApproval
                  ? t(
                      '需要分享者批准。批准前不能下載。',
                      'The sender must approve you before you can download.',
                    )
                  : t(
                      '加入後仍需下載及核對路網。',
                      'After joining, download and verify the map.',
                    ),
            ),
            Text(
              t(
                '加入或掃描 QR Code 唔代表你已經到達商場；唔會開始導航。',
                'Joining or scanning a QR code does not confirm your location or start navigation.',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(
              preview.state == 'joined'
                  ? t('下載路網', 'Download map')
                  : t('加入商場導航', 'Join Mall Navigation'),
            ),
          ),
        ],
      ),
    );
    if (confirm != true || !_sameAccount(uid)) return;
    final state = await _cloud.joinInvite(code, preview);
    if (!_sameAccount(uid)) return;
    if (state == 'pending') {
      _message = t(
        '已提交申請。請等分享者批准，再到「組員共享」接收。',
        'Application sent. Wait for approval, then receive the map via Group sharing.',
      );
      return;
    }
    // Resolve using the normal online list and package checks. The preview
    // may not mint access or authorize a version that has since changed.
    final all = await _cloud.listShares();
    if (!_sameAccount(uid)) return;
    final current = all
        .where(
          (s) =>
              s.shareId == preview.share.shareId &&
              s.ownerUid == preview.share.ownerUid,
        )
        .firstOrNull;
    if (current == null ||
        current.version != preview.share.version ||
        current.digest != preview.share.digest) {
      _message = t(
        '路網或權限有變更。未有下載，請重新核對共享名單。',
        'Map or access changed. Nothing downloaded. Recheck the sharing list.',
      );
      return;
    }
    final bytes = await _cloud.download(current);
    if (!_sameAccount(uid)) return;
    await _review(bytes, accountUid: uid, cloudShare: current);
  }

  Future<void> _openCloud() async {
    if (widget.cloud == null &&
        !const bool.fromEnvironment('MALL_SHARE_CLOUD_ENABLED')) {
      _message = t(
        '呢個測試版本未啟用網上分享。仍然可以用「檔案」收發路網。',
        'Online sharing is not enabled in this build. You can still exchange maps using Files.',
      );
      return;
    }
    final uid = _cloud.currentUid;
    if (uid == null) {
      _message = t(
        '共用路網需要已啟用嘅服務同 Google 登入。請喺「設定」檢查帳號，或者用「檔案」匯入。',
        'Online sharing needs an enabled service and a signed-in Google account. Check your account in Settings, or import a file.',
      );
      return;
    }
    final act = await _select(t('組員共享', 'Group sharing'), [
      (label: t('接收組員分享嘅路網', 'Receive a shared map'), value: 'receive'),
      (label: t('貼上私人邀請', 'Paste private invitation'), value: 'invite'),
      if (widget.canPublish)
        (
          label: t('建立路網私人邀請', 'Create a map invitation'),
          value: 'invite-publish',
        ),
      (label: t('查看我嘅收件編號', 'Show my recipient ID'), value: 'id'),
      if (widget.canPublish)
        (label: t('分享新路網俾組員', 'Share a new map'), value: 'publish'),
      if (widget.canPublish)
        (label: t('管理已分享嘅路網', 'Manage maps I shared'), value: 'manage'),
    ]);
    if (!_sameAccount(uid)) return;
    if (act == 'invite') {
      await _receiveInvitation();
      return;
    }
    if (act == 'invite-publish') {
      await _publish(uid, inviteOnly: true);
      return;
    }
    if (act == 'id') {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          scrollable: true,
          title: Text(t('我嘅收件編號', 'My recipient ID')),
          content: SelectableText(uid),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: Text(t('完成', 'Done')),
            ),
            FilledButton(
              onPressed: () async {
                if (!_sameAccount(uid)) {
                  Navigator.pop(d);
                  return;
                }
                await Clipboard.setData(ClipboardData(text: uid));
                if (d.mounted) Navigator.pop(d);
              },
              child: Text(t('複製編號', 'Copy ID')),
            ),
          ],
        ),
      );
      return;
    }
    if (act == 'publish') {
      await _publish(uid);
      return;
    }
    if (act != 'receive' && act != 'manage') return;
    final share = await _chooseCloud(uid, owner: act == 'manage');
    if (share == null || !_sameAccount(uid)) return;
    if (act == 'receive') {
      final bytes = await _cloud.download(share);
      if (!_sameAccount(uid)) return;
      await _review(bytes, accountUid: uid, cloudShare: share);
      return;
    }
    final operation = await _select(_version(share), [
      (label: t('上載已修改版本', 'Publish an updated version'), value: 'update'),
      (label: t('管理私人邀請', 'Manage private invitations'), value: 'invite'),
      (label: t('更改可下載嘅組員', 'Change who can download'), value: 'change'),
      (label: t('停止所有組員下載', 'Stop all member downloads'), value: 'revoke'),
    ]);
    if (!_sameAccount(uid)) return;
    if (operation == 'invite') {
      await _openInviteOwner(share);
      return;
    }
    if (operation == 'update') {
      await _publish(uid, previous: share);
      return;
    }
    if (operation != 'change' && operation != 'revoke') return;
    final ids = operation == 'revoke'
        ? <String>[]
        : await _recipientIds(uid, share.recipientUids);
    if (ids == null || !_sameAccount(uid)) return;
    final ok = await _confirm(
      ids.isEmpty
          ? t('停止分享「${share.label}」？', 'Stop sharing “${share.label}”?')
          : t('更改可下載嘅組員？', 'Change recipients?'),
      (ids.isEmpty
              ? ''
              : t(
                  '可下載編號：\n${ids.join('\n')}\n',
                  'IDs with access:\n${ids.join('\n')}\n',
                )) +
          t(
            '改動後會重新核對下載及使用權。冇權限嘅組員唔可以再用受控副本開始導航。之前儲存嘅資料唔會被遙距刪除。',
            'Access will be checked again for downloading and opening the controlled map. Removed members cannot start navigation with it. Previously saved files will not be deleted remotely.',
          ),
      ids.isEmpty ? t('停止下載', 'Stop downloads') : t('確認更改', 'Confirm change'),
    );
    if (!ok || !_sameAccount(uid)) return;
    await _cloud.setRecipients(share, ids);
    if (_sameAccount(uid)) {
      _message = ids.isEmpty
          ? t('已停止之後嘅組員下載。', 'Future member downloads have been stopped.')
          : t('已更新可下載嘅組員。', 'Recipient access updated.');
    }
  }

  Future<void> _publish(
    String uid, {
    MallCloudShare? previous,
    bool inviteOnly = false,
  }) async {
    final entry = await _choose();
    if (entry == null || !_sameAccount(uid)) return;
    final ids = inviteOnly
        ? <String>[]
        : previous != null
        ? previous.recipientUids
        : await _recipientIds(uid, const []);
    if (ids == null || !_sameAccount(uid)) return;
    if (!await _confirm(
      t('分享「${entry.name}」？', 'Share “${entry.name}”?'),
      t(
            '只准以下組員下載：\n${ids.isEmpty ? '暫無組員' : ids.join('\n')}\n',
            'Only these members may download:\n${ids.isEmpty ? 'No members yet' : ids.join('\n')}\n',
          ) +
          t(
            '會上載商場地標相片、店名及已錄入口位置，唔會上載帳戶設定。取消授權會阻止之後下載及開啟受控路網，但唔會遙距刪除對方已存嘅資料。',
            'This uploads landmark photos, shop names and recorded entrances, not account settings. Revoking access stops future downloads and opening the controlled map. It does not erase previously saved data.',
          ),
      previous == null
          ? t('確認上載同分享', 'Upload and share')
          : t('上載新版本', 'Publish update'),
    )) {
      return;
    }
    if (!_sameAccount(uid)) return;
    final bytes = await widget.store.exportShared(entry.id);
    if (!_sameAccount(uid)) return;
    if (bytes.length > MallShareCloud.maxBytes) {
      _message = t(
        '路網超出網上分享上限，未有上載。可以改用「檔案」，唔需要刪減相片。',
        'Map exceeds the online limit. Nothing uploaded. Use Files instead; no photos need to be removed.',
      );
      return;
    }
    if (previous != null) {
      final next = await widget.store.previewSharedAsync(bytes);
      if (!_sameAccount(uid)) return;
      if (previous.sourceId != next.sourceId ||
          previous.sourceRevision >= next.revision) {
        _message = t(
          '唔係同一個路網嘅較新版本。原有分享不變。',
          'This is not a newer revision of the same map. The share is unchanged.',
        );
        return;
      }
    }
    if (!_sameAccount(uid)) return;
    final result = await _cloud.publish(
      bytes: bytes,
      label: entry.name,
      recipientUids: ids,
      previous: previous,
    );
    if (_sameAccount(uid)) {
      if (inviteOnly) {
        await _openInviteOwner(result);
        return;
      }
      _message = t(
        '已與指定組員分享「${result.label}」，版本 ${result.version}。',
        'Shared “${result.label}”, version ${result.version}, with the selected recipients.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_canPresentInvite &&
        (_delivery != null || widget.inviteInbox?.hasPending == true)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_presentInvite());
      });
    }
    return PopScope(
      canPop: true,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.canPublish
                ? t('分享與接收路網', 'Share and receive maps')
                : t('接收商場路網', 'Receive a mall map'),
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Semantics(
                header: true,
                child: Text(
                  t('用路網檔案', 'Via a map file'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              FilledButton.icon(
                onPressed: _busy ? null : () => _run(_import),
                icon: const Icon(Icons.file_open_outlined),
                label: Text(t('從「檔案」匯入路網', 'Import a map from Files')),
              ),
              if (widget.canPublish)
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _run(_export),
                  icon: const Icon(Icons.save_alt),
                  label: Text(t('匯出路網去「檔案」', 'Export a map to Files')),
                ),
              const Divider(),
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _run(_openCloud),
                icon: const Icon(Icons.group_outlined),
                label: Text(t('組員共享', 'Group sharing')),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _run(_receiveInvitation),
                icon: const Icon(Icons.link),
                label: Text(t('貼上邀請連結或邀請碼', 'Paste invitation link or code')),
              ),
              if (_busy)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    t(
                      '處理中。已確認嘅儲存或分享可能喺返回後完成。',
                      'Working. A save or share you confirmed may finish after you leave.',
                    ),
                  ),
                ),
              if (_message != null)
                Semantics(liveRegion: true, child: Text(_message!)),
            ],
          ),
        ),
      ),
    );
  }
}
