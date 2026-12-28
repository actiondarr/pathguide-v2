import 'dart:async';

import 'package:flutter/material.dart';

import '../route_memory/route_package.dart';
import '../settings/app_settings.dart';
import 'mall_map.dart';
import 'mall_recording.dart';
import 'mall_repair_review.dart';
import 'mall_store.dart';
import 'mall_topology_page.dart';
import 'mall_widgets.dart';

/// Only for companions in route management. Historical maps cannot be used
/// as live navigation maps, and selecting an old version just to inspect
/// its contents never writes anything.
class MallHistoryPanel extends StatefulWidget {
  const MallHistoryPanel({
    super.key,
    required this.current,
    required this.settings,
    required this.store,
    required this.onChanged,
    this.onMutationLock,
  });

  final MallSavedMap current;
  final AppSettings settings;
  final MallStore store;
  final ValueChanged<bool>? onMutationLock;
  final FutureOr<void> Function(MallSavedMap) onChanged;

  @override
  State<MallHistoryPanel> createState() => _MallHistoryPanelState();
}

class _MallHistoryPanelState extends State<MallHistoryPanel> {
  List<int>? _versions;
  MallHistoricalMap? _selected;
  bool _open = false, _busy = false, _uncertain = false;
  String? _status;
  int _generation = 0;

  String t(String zh, String en) => mallText(widget.settings, zh, en);

  @override
  void didUpdateWidget(MallHistoryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.current, next = widget.current;
    if (old.map.id != next.map.id ||
        old.version != next.version ||
        old.revision != next.revision ||
        oldWidget.store != widget.store) {
      _generation++;
      _versions = null;
      _selected = null;
      _busy = _open = _uncertain = false;
      _status = null;
    }
  }

  bool _valid(int generation) => mounted && generation == _generation;

  Future<void> _load() async {
    if (_busy || _uncertain) return;
    final generation = _generation;
    final current = widget.current;
    setState(() {
      _open = _busy = true;
      _selected = null;
      _status = null;
    });
    try {
      final values = await widget.store.historicalVersions(current);
      if (!_valid(generation)) return;
      setState(() => _versions = values);
    } catch (_) {
      if (!_valid(generation)) return;
      setState(() {
        _versions = null;
        _status = t(
          '未能核對舊版本。返回管理頁並重新開啟商場。',
          'Old versions could not be verified. Return to management and reopen the mall.',
        );
      });
    } finally {
      if (_valid(generation)) setState(() => _busy = false);
    }
  }

  Future<void> _inspect(int version) async {
    if (_busy || _uncertain) return;
    final generation = _generation;
    final current = widget.current;
    setState(() {
      _busy = true;
      _selected = null;
      _status = null;
    });
    try {
      final old = await widget.store.readHistorical(current, version);
      if (!mounted ||
          !_valid(generation) ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => MallTopologyPage(
            map: old.map,
            settings: widget.settings,
            historicalVersion: old.version,
          ),
        ),
      );
      if (_valid(generation)) setState(() => _selected = old);
    } catch (_) {
      if (!_valid(generation)) return;
      setState(() {
        _status = t(
          '未能核對舊記錄及相片，唔可以回退到呢個版本。',
          'The old recording and its photos could not be verified. This version cannot be restored.',
        );
      });
    } finally {
      if (_valid(generation)) setState(() => _busy = false);
    }
  }

  List<String> _impact(MallHistoricalMap target) {
    final current = widget.current.map, projected = _restoredMap(target.map);
    final result = <String>[];
    for (final shop in current.shops.values) {
      final next = projected.shops[shop.id];
      if (next == null) {
        result.add(
          t('店舖不再出現：${shop.name}', 'Shop no longer listed: ${shop.name}'),
        );
        continue;
      }
      for (final door in shop.entrances.keys.where(
        (id) => !next.entrances.containsKey(id),
      )) {
        result.add(
          t(
            '不再使用嘅店門：${shop.name} · ${current.anchorNode(door)!.name}',
            'Door no longer selected: ${shop.name} · ${current.anchorNode(door)!.name}',
          ),
        );
      }
    }
    for (final entry in current.lifts.entries) {
      final lift = entry.value;
      if (lift.exitId != null &&
          projected.lifts[entry.key]?.exitId != lift.exitId) {
        result.add(
          t(
            '升降機接續會改變：${lift.group}',
            'Changed paired lift connection: ${lift.group}',
          ),
        );
      }
    }
    final removed = current.segments.keys
        .where((id) => !projected.segments.containsKey(id))
        .length;
    final retained = current.segments.values
        .where((s) => s.blocked && projected.segments[s.id]?.blocked == true)
        .length;
    result.add(
      t(
        '不再使用嘅原有路段：$removed。保留嘅封路：$retained。',
        'Previous passages no longer used: $removed. Retained closures: $retained.',
      ),
    );
    return result;
  }

  Future<void> _restore(MallHistoricalMap target) async {
    if (_busy ||
        _uncertain ||
        (target.unrepresentableClosures(widget.current).isNotEmpty ||
            target.retiredDoorConflicts.isNotEmpty ||
            target.doorHistoryIncomplete)) {
      return;
    }
    final generation = _generation;
    final current = widget.current;
    setState(() => _busy = true);
    widget.onMutationLock?.call(true);
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(
            t('回退到版本 ${target.version}？', 'Restore version ${target.version}?'),
          ),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in _impact(target)) Text(line),
              Text(
                t(
                  '版本 ${current.version} 同所有原有記錄會保留。現時封閉嘅路段唔會重新開放。依舊路網開嘅未發布草稿將不能直接續錄。原草稿及相片會保留，可留作唯讀核對副本，再從目前路網重新錄。舊記錄須現場核對。',
                  'Version ${current.version} and all original recordings will remain. Currently closed passages will not reopen. Unpublished drafts based on the current revision cannot resume after a restore. Keep the original photos and draft as a review copy, then record against the selected map. Verify the old recording on site.',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(t('取消', 'Cancel')),
            ),
            FilledButton(
              key: const ValueKey('mall-history-confirm'),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(t('確認回退', 'Confirm restore')),
            ),
          ],
        ),
      );
      if (!_valid(generation) || accepted != true) return;
      final restored = await widget.store.rollback(current, target.version);
      if (!mounted || !_valid(generation)) return;
      setState(() {
        _versions = null;
        _selected = null;
        _open = false;
        _status = null;
      });
      final message = t(
        '已回退到版本 ${restored.version}。現時封閉路段已保留。',
        'Version ${restored.version} restored. Current closures retained.',
      );
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      widget.onMutationLock?.call(false);
      await widget.onChanged(restored);
    } on MallRollbackRetiredDoorConflict {
      if (!_valid(generation)) return;
      setState(
        () => _status = t(
          '舊版本會復用已核實不再使用嘅店門。未有回退；已保留舊記錄供查閱。',
          'The old version would reinstate a retired shop entrance. Restore was blocked. History remains available.',
        ),
      );
    } on MallRollbackClosureConflict {
      if (!_valid(generation)) return;
      setState(
        () => _status = t(
          '舊版本缺少現時封閉嘅路段。未有回退，原版本保持不變。',
          'The old version lacks a currently closed passage. No restore was made; the current version is unchanged.',
        ),
      );
    } catch (error) {
      if (!_valid(generation)) return;
      setState(() {
        // Do not report failure as "unchanged" when a commit can have an
        // uncertain outcome. Require a fresh management read before retrying.
        _uncertain = true;
        _status =
            error is RouteStoreFailure &&
                error.problem == RouteProblem.outcomeUnknown
            ? t(
                '未能確認回退結果。返回管理頁並重新開啟商場，核對目前版本後先再操作。',
                'The restore result could not be confirmed. Return to management and reopen the mall to check the current version before retrying.',
              )
            : t(
                '未能完成回退。返回管理頁並重新開啟商場，核對目前版本及封閉路段。',
                'Restore could not be completed. Return to management and reopen the mall to verify the current version and closures.',
              );
      });
    } finally {
      if (_valid(generation)) {
        setState(() => _busy = false);
        widget.onMutationLock?.call(_uncertain);
      }
    }
  }

  MallMap _restoredMap(MallMap old) {
    var projected = old;
    for (final s in widget.current.map.segments.values.where(
      (s) => s.blocked,
    )) {
      if (projected.segments.containsKey(s.id)) {
        projected = projected.withPassageStatus(s.id, blocked: true);
      }
    }
    return projected;
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    final missing = selected?.unrepresentableClosures(widget.current) ?? {};
    final retired = selected == null
        ? const <String>{}
        : selected.retiredDoorConflicts;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(t('路網版本記錄', 'Map version history')),
            ),
            Text(
              t(
                '目前使用版本 ${widget.current.version}',
                'Current version ${widget.current.version}',
              ),
            ),
            OutlinedButton(
              key: const ValueKey('mall-history-open'),
              onPressed: _busy || _uncertain
                  ? null
                  : () {
                      if (_open) {
                        setState(() {
                          _open = false;
                          _selected = null;
                          _versions = null;
                          _status = null;
                        });
                      } else {
                        _load();
                      }
                    },
              child: Text(
                _open
                    ? t('收起版本記錄', 'Hide version history')
                    : t('查看舊版本', 'View old versions'),
              ),
            ),
            if (_busy)
              Semantics(
                liveRegion: true,
                child: Text(t('核對記錄中…', 'Checking recordings…')),
              ),
            if (_status != null)
              Semantics(liveRegion: true, child: Text(_status!)),
            if (_open && _versions != null) ...[
              Text(
                t(
                  '舊版本只供查閱，唔代表現場目前可通行。',
                  'Old versions are for review, not proof of current access.',
                ),
              ),
              if (_versions!.isEmpty)
                Text(t('未有可回退嘅舊版本。', 'No restorable old versions.')),
              for (final version in _versions!)
                OutlinedButton(
                  key: ValueKey('mall-history-view-$version'),
                  onPressed: _busy || _uncertain
                      ? null
                      : () => _inspect(version),
                  child: Text(t('查看版本 $version', 'View version $version')),
                ),
            ],
            if (selected != null) ...[
              if (selected.latestPhotoAt case final time?)
                Text(
                  t(
                    '最近參照相片記錄時間：${time.toLocal()}（並非版本發布日期）',
                    'Latest reference photo: ${time.toLocal()} (not a publication date)',
                  ),
                ),
              if (selected.latestPhotoAt == null)
                Text(t('舊版本未有可核實嘅日期。', 'No verified date for this version.')),
              Text(
                t(
                  '已查看版本 ${selected.version}。若回退，現時封閉路段仍然保留。',
                  'Version ${selected.version} reviewed. A restore will retain current closures.',
                ),
              ),
              if (selected.doorHistoryIncomplete)
                Text(
                  t(
                    '部分較新版本未能讀取。未能核對舊店門，不能回退。原記錄仍可查閱。',
                    'Some newer history is unavailable. The earlier shop entrance cannot be verified. Restore is blocked; the recording is still available for review.',
                  ),
                ),
              if (retired.isNotEmpty)
                Text(
                  t(
                    '舊版本會重新啟用已核實不再用嘅店門，唔可以回退。',
                    'The old version would reinstate a retired shop entrance. Restore is blocked.',
                  ),
                ),
              if (missing.isEmpty &&
                  retired.isEmpty &&
                  !selected.doorHistoryIncomplete)
                MallJourneyChanges(
                  before: widget.current.map,
                  after: _restoredMap(selected.map),
                  settings: widget.settings,
                ),
              if (missing.isNotEmpty)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    t(
                      '舊版本缺少 ${missing.length} 條現時封閉路段，唔可以回退。',
                      'The old version lacks ${missing.length} currently closed passages and cannot be restored.',
                    ),
                  ),
                ),
              FilledButton(
                key: ValueKey('mall-history-restore-${selected.version}'),
                onPressed:
                    _busy ||
                        _uncertain ||
                        missing.isNotEmpty ||
                        retired.isNotEmpty ||
                        selected.doorHistoryIncomplete
                    ? null
                    : () => _restore(selected),
                child: Text(
                  t(
                    '回退到版本 ${selected.version}',
                    'Restore version ${selected.version}',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
