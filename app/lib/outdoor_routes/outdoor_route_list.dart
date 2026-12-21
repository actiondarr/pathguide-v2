import 'package:flutter/material.dart';

import '../route_memory/route_package.dart';
import '../settings/app_settings.dart';
import 'outdoor_replay_page.dart';
import 'outdoor_recording_page.dart';
import 'outdoor_recorder.dart';
import 'outdoor_route_store.dart';

enum OutdoorRouteListMode { all, ready, drafts }

class OutdoorRouteList extends StatefulWidget {
  const OutdoorRouteList({
    super.key,
    required this.settings,
    this.showHeading = true,
    this.openStore,
    this.replayBuilder,
    this.onFinished,
    this.mode = OutdoorRouteListMode.all,
  });
  final AppSettings settings;
  final OutdoorRouteListMode mode;
  final VoidCallback? onFinished;
  final bool showHeading;
  final Widget Function(RouteSnapshot)? replayBuilder;
  final Future<OutdoorRouteStore> Function()? openStore;

  @override
  State<OutdoorRouteList> createState() => _OutdoorRouteListState();
}

class _OutdoorRouteListState extends State<OutdoorRouteList> {
  OutdoorRouteStore? _store;
  List<RouteLibraryEntry> _entries = const [];
  bool _busy = true, _error = false;
  String? _actionError;

  String tr(String zh, String en) =>
      widget.settings.language == AppLanguage.english ? en : zh;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!_busy) setState(() => _busy = true);
    try {
      final store = _store ??=
          await (widget.openStore ?? OutdoorRouteStore.open)();
      final listing = await store.list();
      if (!mounted) return;
      setState(() {
        _entries = switch (widget.mode) {
          OutdoorRouteListMode.all => listing.routes,
          OutdoorRouteListMode.ready =>
            listing.routes
                .where(
                  (entry) =>
                      entry.activeVersion != null || entry.problem != null,
                )
                .toList(),
          OutdoorRouteListMode.drafts =>
            listing.routes
                .where((entry) => entry.draftVersion != null)
                .toList(),
        };
        _error = false;
        _busy = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = true;
          _busy = false;
        });
      }
    }
  }

  Future<void> _open(RouteLibraryEntry entry) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final snapshot = widget.mode == OutdoorRouteListMode.ready
          ? await _store!.store.read(entry.id, version: entry.activeVersion)
          : await _store!.read(entry);
      final outdoor = snapshot.document.outdoor;
      if (!mounted) return;
      if (widget.mode == OutdoorRouteListMode.drafts &&
          outdoor != null &&
          OutdoorRecorder.canResumeDraft(outdoor)) {
        final resume = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(tr('補錄戶外草稿', 'Continue an outdoor draft')),
            content: Text(
              tr(
                '要留喺上次記錄嘅終點，GPS 核對後先可續錄。會另存副本，冇移除舊草稿或補寫之前嘅空缺。',
                'Return to the last recorded point. GPS must verify it before recording. A copy is saved; the original and any past gaps stay unchanged.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(tr('先睇草稿', 'Review draft')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(tr('核對位置並續錄', 'Check position and continue')),
              ),
            ],
          ),
        );
        if (!mounted || resume == null) return;
        if (resume) {
          await Navigator.of(context).push<String>(
            MaterialPageRoute(
              builder: (_) => OutdoorRecordingPage(
                settings: widget.settings,
                openStore: () async => _store!,
                resumeDraft: outdoor,
                resumeName: snapshot.document.name,
              ),
            ),
          );
          if (mounted) await _load();
          return;
        }
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              widget.replayBuilder?.call(snapshot) ??
              OutdoorReplayPage(
                settings: widget.settings,
                snapshot: snapshot,
                onFinished: widget.onFinished,
              ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _actionError = tr('暫時未能開啟呢條路線。', 'Could not open this route.'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(RouteLibraryEntry entry) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('刪除「${entry.name}」？', 'Delete "${entry.name}"?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('刪除', 'Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await _store!.delete(entry);
    } catch (_) {
      if (mounted) {
        setState(
          () => _actionError = tr('暫時未能確認刪除結果。', 'Could not confirm deletion.'),
        );
      }
    } finally {
      if (mounted) await _load();
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.showHeading)
        Semantics(
          header: true,
          child: Text(
            tr('戶外路線', 'Outdoor routes'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
      if (_actionError != null)
        Semantics(liveRegion: true, child: Text(_actionError!)),
      if (_busy && _entries.isEmpty)
        Text(tr('讀取戶外路線中…', 'Loading outdoor routes…'))
      else if (_error) ...[
        Text(
          tr(
            '暫時未能讀取戶外路線。請解鎖裝置再試。',
            'Could not load outdoor routes. Unlock the device and retry.',
          ),
        ),
        OutlinedButton(
          onPressed: _load,
          child: Text(tr('重試讀取戶外路線', 'Retry outdoor routes')),
        ),
      ] else if (_entries.isEmpty)
        Text(
          widget.mode == OutdoorRouteListMode.drafts
              ? tr('未有已保存嘅戶外草稿。', 'No saved outdoor drafts.')
              : tr('未有已保存嘅戶外路線。', 'No saved outdoor routes.'),
        )
      else
        for (final entry in _entries)
          Card(
            child: ListTile(
              title: Text(
                entry.name.isEmpty
                    ? tr('未能讀取名稱', 'Name unavailable')
                    : entry.name,
              ),
              subtitle: Text(
                entry.problem != null
                    ? tr('路線資料未能核對', 'Route data could not be verified')
                    : entry.activeVersion != null &&
                          widget.mode != OutdoorRouteListMode.drafts
                    ? tr(
                        '資料齊備可試行 · 待實地驗證',
                        'Ready to trial · field verification pending',
                      )
                    : tr('草稿', 'Draft'),
              ),
              onTap: _busy || entry.problem != null ? null : () => _open(entry),
              trailing: widget.mode != OutdoorRouteListMode.all
                  ? null
                  : IconButton(
                      tooltip: tr(
                        '刪除戶外路線「${entry.name}」',
                        'Delete outdoor route "${entry.name}"',
                      ),
                      onPressed: _busy ? null : () => _delete(entry),
                      icon: const Icon(Icons.delete_outline),
                    ),
            ),
          ),
    ],
  );
}
