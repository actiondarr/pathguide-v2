import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../settings/app_settings.dart';
import 'mall_share_cloud.dart';
import 'mall_share_invite.dart';
import 'mall_widgets.dart';

class MallInviteOwnerPage extends StatefulWidget {
  const MallInviteOwnerPage({
    super.key,
    required this.settings,
    required this.cloud,
    required this.share,
    this.codec = MallInviteLinkCodec.configured,
  });
  final AppSettings settings;
  final MallShareCloud cloud;
  final MallCloudShare share;
  final MallInviteLinkCodec codec;
  @override
  State<MallInviteOwnerPage> createState() => _OwnerState();
}

class _OwnerState extends State<MallInviteOwnerPage>
    with WidgetsBindingObserver {
  late MallCloudShare share = widget.share;
  final _name = TextEditingController(), _uid = TextEditingController();
  int _max = 1, _hours = 24;
  bool _approval = true, _busy = false;
  MallInviteManagement? _current;
  String? _code, _notice;
  Uint8List? _qr;
  static const _platform = MethodChannel('hk.pathguide/mall_invite');
  String t(String zh, String en) => mallText(widget.settings, zh, en);
  StreamSubscription<String?>? _account;
  int _generation = 0;
  bool _foreground = true, _verified = false, _accountLost = false;
  bool get _same => mounted && widget.cloud.currentUid == widget.share.ownerUid;
  bool _live(int generation) =>
      mounted &&
      _foreground &&
      !_accountLost &&
      _same &&
      _generation == generation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _account = widget.cloud.accountChanges.listen((uid) {
      if (uid != widget.share.ownerUid || !_same) _loseAccount();
    }, onError: (Object _) => _loseAccount());
    if (!_same) {
      _accountLost = true;
    } else {
      _run(_refresh, verifying: true);
    }
  }

  void _clearPrivateState() {
    _generation++;
    _verified = false;
    _busy = false;
    _current = null;
    _code = null;
    _qr = null;
    _notice = null;
    _name.clear();
    _uid.clear();
    _max = 1;
    _hours = 24;
    _approval = true;
  }

  void _loseAccount() {
    if (!mounted) return;
    setState(() {
      _accountLost = true;
      _clearPrivateState();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state != AppLifecycleState.resumed) {
      // Hide and invalidate all private content before the app is backgrounded.
      if (_foreground) {
        setState(() {
          _foreground = false;
          _clearPrivateState();
        });
      }
      if (!_same) _loseAccount();
      return;
    }
    if (!_same) {
      _loseAccount();
      return;
    }
    if (_foreground || _accountLost) return;
    setState(() => _foreground = true);
    _run(_refresh, verifying: true);
  }

  @override
  void dispose() {
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_account?.cancel());
    _name.dispose();
    _uid.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<void> Function(int) work, {
    bool verifying = false,
  }) async {
    if (!_same) {
      _loseAccount();
      return;
    }
    if (_busy || !_foreground || _accountLost || (!_verified && !verifying)) {
      return;
    }
    final generation = _generation;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await work(generation);
      if (_live(generation) && verifying) _verified = true;
    } catch (_) {
      if (!_live(generation)) return;
      // An unavailable current permission cannot expose cached owner data.
      _clearPrivateState();
      _notice = t(
        '未能確認邀請或權限。請核對帳號、網絡，再重新開啟共享名單。',
        'Could not verify the invitation or access. Check your account and connection, then reopen the sharing list.',
      );
      if (mounted) setState(() {});
    } finally {
      if (_live(generation)) setState(() => _busy = false);
      if (mounted && !_same) _loseAccount();
    }
  }

  Future<void> _refresh(int generation) async {
    final all = await widget.cloud.listShares();
    if (!_live(generation)) return;
    final fresh = all.firstWhere(
      (s) =>
          s.shareId == widget.share.shareId &&
          s.ownerUid == widget.share.ownerUid,
    );
    final info = await widget.cloud.manageInvite(fresh);
    if (!_live(generation)) return;
    share = fresh;
    _current = info;
  }

  Future<void> _make(int generation) async {
    final name = _name.text.trim(), uid = _uid.text.trim();
    if (name.isEmpty ||
        name.length > 80 ||
        (uid.isNotEmpty && !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(uid))) {
      _notice = t(
        '請輸入分享者稱呼及有效收件編號（如適用）。',
        'Enter a sender name and valid recipient ID, if used.',
      );
      return;
    }
    final agreed = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        scrollable: true,
        title: Text(t('建立新私人邀請？', 'Create a new private invitation?')),
        content: Text(
          t(
            '舊邀請及等待批准嘅申請將失效。已加入嘅組員繼續有權限。收到連結者需登入並核對權限。',
            'An old invitation and pending applications will stop working. Existing members retain access. Recipients must sign in and pass permission checks.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(t('確認建立', 'Create invitation')),
          ),
        ],
      ),
    );
    if (agreed != true || !_live(generation)) return;
    final result = await widget.cloud.createInvite(
      share,
      maxApplicants: _max,
      expiresInHours: _hours == 0 ? null : _hours,
      requiresApproval: _approval,
      ownerLabel: name,
      allowedUid: uid.isEmpty ? null : uid,
    );
    if (!_live(generation)) return;
    _current = result.management;
    _code = result.code;
    _qr = null;
    _notice = t(
      '已建立私人邀請。請只交俾你信任嘅人。',
      'Private invitation created. Share only with people you trust.',
    );
  }

  Future<void> _close(int generation) async {
    final info = _current;
    if (info == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        scrollable: true,
        title: Text(t('停止新加入？', 'Stop new applications?')),
        content: Text(
          t(
            '現有組員不變。舊邀請同待批申請將不可用。撤回已加入組員請用路網權限管理。',
            'Existing members stay authorized. The old invitation and pending applications cannot be used. Remove members from map access management.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(t('確認停止', 'Stop accepting')),
          ),
        ],
      ),
    );
    if (ok != true || !_live(generation)) return;
    await widget.cloud.closeInvite(share, info.id);
    if (!_live(generation)) return;
    _code = null;
    _qr = null;
    await _refresh(generation);
  }

  Future<void> _decide(int generation, String applicant, bool allow) async {
    final info = _current;
    if (info == null) return;
    final changed = await widget.cloud.decideInvite(
      share,
      info.id,
      applicant,
      allow: allow,
    );
    if (!_live(generation)) return;
    share = changed;
    await _refresh(generation);
  }

  // InputDecorator's inline label truncates long English labels at large
  // system text sizes. Keep the complete label readable above its control,
  // and attach that same label to the accessible control instead of making
  // the screen reader announce two copies.
  Widget _formControl(String label, Widget control) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(child: Text(label, softWrap: true)),
        Semantics(label: label, child: control),
      ],
    ),
  );

  Uri? get _link => _code != null && widget.codec.configuredHost
      ? widget.codec.link(_code!)
      : null;
  @override
  Widget build(BuildContext context) {
    if (!_same || _accountLost || !_foreground || !_verified) {
      final changed = !_same || _accountLost;
      return Scaffold(
        appBar: AppBar(title: Text(t('私人邀請', 'Private invitations'))),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  changed
                      ? t(
                          '帳號已更改。請返回共享名單重新開啟。',
                          'Account changed. Return to the sharing list and reopen.',
                        )
                      : _notice ??
                            t('正在重新核對共享權限。', 'Rechecking sharing access.'),
                ),
              ),
              if (!changed && _foreground && _notice != null)
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _run(_refresh, verifying: true),
                  child: Text(t('重試核對', 'Retry verification')),
                ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(t('私人邀請', 'Private invitations'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(share.label, style: Theme.of(context).textTheme.titleLarge),
            Text(
              t(
                '分享版本 ${share.version}，最多八位組員。邀請到期只停止新加入，不會撤回已加入嘅組員。',
                'Shared version ${share.version}, up to eight members. Invitation expiry stops new applications, not existing member access.',
              ),
            ),
            Semantics(
              header: true,
              child: Text(
                t(
                  '建立新邀請嘅設定（不會改動現有邀請）',
                  'New invitation settings (do not change the current invitation)',
                ),
              ),
            ),
            _formControl(
              t('顯示嘅分享者稱呼', 'Sender display name'),
              TextField(
                key: const ValueKey('mall-invite-owner-name'),
                enabled: !_busy,
                controller: _name,
                maxLength: 80,
              ),
            ),
            _formControl(
              t('指定收件編號（選填）', 'Specific recipient ID (optional)'),
              TextField(
                key: const ValueKey('mall-invite-owner-recipient'),
                enabled: !_busy,
                controller: _uid,
                autocorrect: false,
                enableSuggestions: false,
                maxLength: 128,
              ),
            ),
            _formControl(
              t(
                '最多申請人數（含拒絕或待批）',
                'Maximum applications (including declined and pending)',
              ),
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: _max,
                items: [
                  for (var n = 1; n <= 8; n++)
                    DropdownMenuItem(value: n, child: Text('$n')),
                ],
                onChanged: _busy ? null : (n) => setState(() => _max = n!),
              ),
            ),
            _formControl(
              t('新加入期限', 'Application expiry'),
              DropdownButtonFormField<int>(
                // Selected value and icon must fit even with larger system text.
                isExpanded: true,
                initialValue: _hours,
                items: [
                  DropdownMenuItem(value: 1, child: Text(t('1 小時', '1 hour'))),
                  DropdownMenuItem(value: 24, child: Text(t('1 日', '1 day'))),
                  DropdownMenuItem(value: 168, child: Text(t('7 日', '7 days'))),
                  DropdownMenuItem(
                    value: 0,
                    child: Text(t('不限期', 'No expiry')),
                  ),
                ],
                onChanged: _busy ? null : (h) => setState(() => _hours = h!),
              ),
            ),
            SwitchListTile(
              value: _approval,
              title: Text(t('每位申請人需要我批准', 'Approve each applicant')),
              subtitle: Text(
                t(
                  '關閉後，符合權限嘅持碼者可直接加入。',
                  'If off, eligible code holders can join without further approval.',
                ),
              ),
              onChanged: _busy ? null : (v) => setState(() => _approval = v),
            ),
            FilledButton(
              onPressed: _busy ? null : () => _run(_make),
              child: Text(t('建立新私人邀請', 'Create new private invitation')),
            ),
            const Divider(),
            Semantics(
              header: true,
              child: Text(t('現有邀請及權限', 'Current invitation and access')),
            ),
            Text(
              t(
                '現有組員：${share.recipientUids.length}/8',
                'Current members: ${share.recipientUids.length}/8',
              ),
            ),
            if (_current == null) Text(t('未有現有邀請', 'No current invitation')),
            if (_current != null) ...[
              Text(
                _current!.open
                    ? t(
                        '邀請仍可用（視乎期限及名額）',
                        'Invitation open, subject to expiry and capacity',
                      )
                    : t('已停止新加入', 'New applications closed'),
              ),
              Text(
                t(
                  '現有邀請名額：${_current!.maxApplicants} 位申請人（含拒絕或待批）',
                  'Current application limit: ${_current!.maxApplicants} (including declined and pending)',
                ),
              ),
              Text(
                _current!.requiresApproval
                    ? t(
                        '現有邀請：每位申請人需要批准',
                        'Current invitation: each applicant requires approval',
                      )
                    : t(
                        '現有邀請：符合權限嘅持碼者可直接加入',
                        'Current invitation: eligible code holders can join without further approval',
                      ),
              ),
              Text(
                _current!.allowedUid != null
                    ? t(
                        '現有邀請指定收件編號：${_current!.allowedUid}',
                        'Current invitation recipient ID: ${_current!.allowedUid}',
                      )
                    : t(
                        '現有邀請：不限指定收件編號',
                        'Current invitation: no specific recipient ID',
                      ),
              ),
              if (_current!.expiresAt == null)
                Text(t('現有邀請期限：不限期', 'Current application expiry: no expiry')),
              if (_current!.expiresAt case final expiry?)
                Text(
                  t(
                    '於 ${expiry.toLocal()} 截止',
                    'Closes at ${expiry.toLocal()}',
                  ),
                ),
              if (_current!.open)
                OutlinedButton(
                  onPressed: _busy ? null : () => _run(_close),
                  child: Text(t('停止新加入', 'Stop new applications')),
                ),
              for (final applicant in _current!.applications) ...[
                Text(
                  '${applicant.uid} · ${switch (applicant.state) {
                    'pending' => t('待批准', 'Pending'),
                    'joined' => t('已加入', 'Joined'),
                    _ => t('已拒絕', 'Declined'),
                  }}',
                ),
                if (applicant.state == 'pending' && _current!.open)
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(
                                (generation) =>
                                    _decide(generation, applicant.uid, true),
                              ),
                        child: Text(t('批准加入', 'Approve')),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(
                                (generation) =>
                                    _decide(generation, applicant.uid, false),
                              ),
                        child: Text(t('拒絕申請', 'Decline')),
                      ),
                    ],
                  ),
              ],
            ],
            if (_current != null && _code == null)
              Text(
                t(
                  '為保障私隱，返回前景或重新開啟頁面後唔會再顯示原邀請碼。之前已分享嘅邀請仍受現有權限限制；只有建立新邀請先至換碼。',
                  'For privacy, the old code is not shown after reopening or returning to the app. Previously shared links remain subject to current access; creating a new invitation replaces the code.',
                ),
              ),
            if (_code != null && _same) ...[
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _run((generation) async {
                        await Clipboard.setData(ClipboardData(text: _code!));
                        if (_live(generation)) {
                          _notice = t('已複製邀請碼。', 'Invitation code copied.');
                        }
                      }),
                child: Text(t('複製邀請碼', 'Copy invitation code')),
              ),
              if (_link case final link?) ...[
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run((generation) async {
                          await Clipboard.setData(
                            ClipboardData(text: link.toString()),
                          );
                          if (_live(generation)) {
                            _notice = t('已複製分享連結。', 'Invitation link copied.');
                          }
                        }),
                  child: Text(t('複製分享連結', 'Copy invitation link')),
                ),
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run((generation) async {
                          await _platform.invokeMethod<void>(
                            'share',
                            link.toString(),
                          );
                        }),
                  child: Text(t('分享連結', 'Share invitation link')),
                ),
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run((generation) async {
                          final bytes = await _platform.invokeMethod<Uint8List>(
                            'qr',
                            link.toString(),
                          );
                          if (bytes == null || bytes.isEmpty) {
                            throw StateError('QR unavailable');
                          }
                          if (_live(generation)) _qr = bytes;
                        }),
                  child: Text(t('顯示 QR Code', 'Show QR code')),
                ),
                if (_qr case final image?)
                  Semantics(
                    label: t(
                      '邀請連結 QR Code，亦可用上面嘅複製連結。',
                      'Invitation link QR code. You can also copy the link above.',
                    ),
                    image: true,
                    child: Image.memory(
                      image,
                      excludeFromSemantics: true,
                      fit: BoxFit.contain,
                      width: 240,
                      height: 240,
                    ),
                  ),
              ] else
                Text(
                  t(
                    '目前未設定分享網站網域。只可複製邀請碼，不能產生連結或 QR Code。',
                    'No invitation website domain configured. You can copy the code, but links and QR codes are unavailable.',
                  ),
                ),
            ],
            if (_busy)
              Semantics(liveRegion: true, child: Text(t('正在處理。', 'Working.'))),
            if (_notice != null)
              Semantics(liveRegion: true, child: Text(_notice!)),
          ],
        ),
      ),
    );
  }
}
