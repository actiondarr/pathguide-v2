import 'dart:async';

import 'package:flutter/material.dart';

import '../navigation/navigation_models.dart';
import '../route_memory/route_package.dart';
import '../route_memory/recording_storage_check.dart';
import 'outdoor_gap_repair.dart';
import 'outdoor_route_overview.dart';
import 'outdoor_route_page_state.dart';
import 'outdoor_route_store.dart';
import 'outdoor_track.dart';

/// Optional recording by a sighted companion. This screen never provides
/// directions to either gap boundary or starts navigation.
class OutdoorGapRepairPage extends OutdoorRoutePage {
  const OutdoorGapRepairPage({
    super.key,
    required super.settings,
    super.location,
    super.speaker,
    super.clock,
    super.wallClock,
    required this.original,
    required this.leftSegment,
    required this.sourceName,
    this.openStore,
    this.sourceEntry,
    this.sourceSnapshot,
    this.validateSource,
    this.onWriteAttempt,
    this.storageCheck,
  });

  final OutdoorTrack original;
  final int leftSegment;
  final String sourceName;
  final RouteLibraryEntry? sourceEntry;
  final RouteSnapshot? sourceSnapshot;
  final Future<OutdoorRouteStore> Function()? openStore;
  final Future<bool> Function()? validateSource;
  final VoidCallback? onWriteAttempt;
  final Future<void> Function()? storageCheck;

  @override
  State<OutdoorGapRepairPage> createState() => _OutdoorGapRepairPageState();
}

class _OutdoorGapRepairPageState
    extends OutdoorRoutePageState<OutdoorGapRepairPage>
    with RecordingStorageCheck<OutdoorGapRepairPage> {
  OutdoorGapRepairSession? _session;
  OutdoorTrack? _copy;
  final _id = OutdoorRouteStore.newId();
  final _name = TextEditingController();
  bool _active = false,
      _saving = false,
      _confirming = false,
      _outcomeUnconfirmed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    beginStorageCheck();
    final suffix = tr('（補錄）', ' (repair)');
    var prefix = '';
    for (final character in widget.sourceName.characters) {
      if (prefix.length + character.length + suffix.length > 120) break;
      prefix += character;
    }
    _name.text = widget.sourceSnapshot == null
        ? prefix + suffix
        : widget.sourceName;
  }

  @override
  Future<void> Function()? get injectedStorageCheck =>
      widget.sourceEntry != null
      ? checkDeviceRecordingStorage
      : widget.storageCheck;
  @override
  String? recordingStorageReason(Object error) => error is OutdoorVersionLimit
      ? tr(
          '呢條路線已儲存 ${error.limit} 個版本，已達上限。未開始補錄；所有版本保留。',
          'This route already has ${error.limit} versions, its limit. Recording has not started. All versions are retained.',
        )
      : null;
  @override
  Future<void> checkDeviceRecordingStorage() async {
    final store = await (widget.openStore ?? OutdoorRouteStore.open)();
    await (widget.storageCheck ?? store.store.checkRecordingStorage)();
    final entry = widget.sourceEntry, snapshot = widget.sourceSnapshot;
    if (entry != null && snapshot != null) {
      await store.checkRevisionRoom(entry, snapshot);
    }
  }

  @override
  void recordingStorageReady() {}
  @override
  String storageText(String zh, String en) => tr(zh, en);

  String get _status => switch (_session?.phase) {
    OutdoorGapRepairPhase.waitingStart => tr(
      '請由同行者自行到達缺口前一段嘅最後已錄點，停低等兩個新鮮精確定位。未開始錄製。',
      'Companion: reach the last recorded point before the gap independently and stand still for two fresh precise fixes. Recording has not started.',
    ),
    OutdoorGapRepairPhase.recording => tr(
      '起點證據已核對，錄製中。由同行者自行沿安全實際路線到下一段起點，停低等兩個新鮮精確定位。',
      'Start evidence checked. Recording. The companion must independently walk a safe actual route to the next section start and stand still for two fresh precise fixes.',
    ),
    OutdoorGapRepairPhase.ready =>
      _copy == null
          ? tr(
              '補錄超出本機記錄限制，原路線未改。',
              'The repair exceeds recording limits. The original is unchanged.',
            )
          : tr(
              widget.sourceSnapshot != null
                  ? '已錄得獨立補錄路段及兩端定位證據。確認後保存新版本；原版本保留。'
                  : '已錄得獨立補錄路段及兩端定位證據。確認後另存副本；仍需在重行時重新核對各路段。',
              widget.sourceSnapshot != null
                  ? 'Recorded an independent bridge and endpoint checks. Save a new version; the original remains.'
                  : 'An independent bridge and both endpoint checks were recorded. Save a separate copy after review; replay still rechecks each section.',
            ),
    OutdoorGapRepairPhase.failed => tr(
      '未能取得連續實錄或足夠兩端定位證據。今次唔會接合或覆寫原路線；可以重新嘗試。',
      'Continuous recorded or endpoint evidence was insufficient. No join or overwrite will occur; you may retry.',
    ),
    null => tr(
      '準備好先開始補錄，原路線會保持不變。',
      'Start only when ready; the original route stays unchanged.',
    ),
  };

  void _start() {
    if (_active ||
        _saving ||
        !canRecord ||
        !foreground ||
        !OutdoorGapRepairSession.canRepair(
          widget.original,
          widget.leftSegment,
        )) {
      return;
    }
    setState(() {
      _error = null;
      _copy = null;
      _session = OutdoorGapRepairSession(
        source: widget.original,
        leftSegment: widget.leftSegment,
      );
      _active = true;
    });
    unawaited(setLocating(true, restart: true));
    unawaited(say(_status));
  }

  void _update(VoidCallback action) {
    final session = _session;
    if (!_active || session == null || !mounted) return;
    final previous = session.phase;
    action();
    if (previous == session.phase) return;
    setState(() {
      if (session.phase == OutdoorGapRepairPhase.ready) {
        _active = false;
        try {
          _copy = session.repairedCopy();
        } catch (_) {
          _copy = null;
        }
      }
      if (session.phase == OutdoorGapRepairPhase.failed) _active = false;
    });
    if (!_active) unawaited(setLocating(false));
    unawaited(say(_status));
  }

  @override
  void onFix(LocationFix fix) =>
      _update(() => _session!.fix(fix, now, wallTime));

  @override
  void onPulse() => _update(() => _session!.tick(now));

  void _interrupt() {
    if (!_active || _session == null) return;
    _session!.interrupt();
    setState(() {
      _active = false;
      _copy = null;
    });
    unawaited(setLocating(false));
    unawaited(say(_status));
  }

  @override
  void onLocationError(bool permission) {
    _interrupt();
    if (mounted) {
      setState(
        () => _error = permission
            ? tr('請先允許精確定位再重新嘗試。', 'Allow precise location before retrying.')
            : tr('定位中斷，請重新嘗試。', 'Location interrupted. Retry.'),
      );
    }
  }

  @override
  void onForegroundChanged(bool enabled) {
    if (!enabled) _interrupt();
  }

  Future<void> _save() async {
    final repaired = _copy, name = _name.text.trim();
    if (repaired == null || _saving) return;
    if (name.isEmpty || name.length > 120) {
      setState(
        () => _error = tr(
          '請輸入最多 120 字嘅副本名稱。',
          'Enter a copy name of up to 120 characters.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final store = await (widget.openStore ?? OutdoorRouteStore.open)();
      if (widget.sourceSnapshot == null &&
          widget.validateSource != null &&
          !await widget.validateSource!()) {
        if (mounted) {
          setState(() {
            _saving = false;
            _error = tr(
              '原路線已改動，無法核對今次儲存。請返列表核對；錄製內容仍在今頁。',
              'Source changed. The save cannot be verified. Check the list; recording remains on this page.',
            );
          });
        }
        return;
      }
      final entry = widget.sourceEntry, source = widget.sourceSnapshot;
      widget.onWriteAttempt?.call();
      final snapshot = entry != null && source != null
          ? await store.saveRevision(entry, source, repaired, name: name)
          : await store.save(_id, name, repaired);
      if (!mounted) return;
      Navigator.pop(context, snapshot.document.id);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _outcomeUnconfirmed = true;
          _error = tr(
            '未能確認儲存結果。今次補錄仍喺本頁。重試同一份記錄，或返列表核對目前版本。',
            'Save result not confirmed. Evidence remains here. Retry the same recording, or check the current version in the list.',
          );
        });
      }
    }
  }

  Future<void> _back() async {
    if (_saving || _confirming) return;
    if (_active || _copy != null) {
      _confirming = true;
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _outcomeUnconfirmed
                ? tr('離開並核對版本？', 'Leave and check the version?')
                : tr('離開並放棄今次補錄？', 'Leave and discard this repair?'),
          ),
          content: Text(
            _outcomeUnconfirmed
                ? tr(
                    '儲存結果未能確認。離開後請在列表核對版本；舊記錄唔會被刪除。',
                    'The save result is unknown. Check the version in the list after leaving. Prior records will not be deleted.',
                  )
                : tr('已保存嘅原路線保持不變。', 'The saved source route stays unchanged.'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('返回補錄', 'Return to repair')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                _outcomeUnconfirmed
                    ? tr('離開並核對', 'Leave and check')
                    : tr('放棄補錄', 'Discard repair'),
              ),
            ),
          ],
        ),
      );
      _confirming = false;
      if (discard != true || !mounted) return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final canRepair = OutdoorGapRepairSession.canRepair(
      widget.original,
      widget.leftSegment,
    );
    final left = widget.leftSegment + 1;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('選擇性補錄缺口', 'Optional gap repair')),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: tr('返回', 'Back'),
            onPressed: _saving ? null : _back,
          ),
        ),
        body: SafeArea(
          child: !canRecord
              ? storageCheckBody()
              : ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Text(
                      widget.sourceName,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      tr(
                        '原路段 $left 至 ${left + 1} 嘅缺口',
                        'Gap between original segments $left and ${left + 1}',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      tr(
                        '只供同行者自選補錄。未錄段不會提供導航指引；不要依賴地圖紅色缺口標記穿越障礙或道路。',
                        'Optional companion recording. No recorded directions are provided across an unrecorded gap. Do not use gap map markers as instructions to cross obstacles or roads.',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Semantics(liveRegion: true, child: Text(_status)),
                    if (!canRepair)
                      Text(
                        tr(
                          '缺口太短或原有定位不足，暫不允許自動或人工接合；可以另錄獨立路線。',
                          'Boundary evidence is insufficient or the gap is short. No joining is allowed; record a separate route instead.',
                        ),
                      ),
                    if (_copy == null && _error != null)
                      Semantics(liveRegion: true, child: Text(_error!)),
                    if (!_active && _copy == null && canRepair)
                      FilledButton(
                        onPressed: foreground ? _start : null,
                        child: Text(
                          tr('開始核對並補錄', 'Start verification and recording'),
                        ),
                      ),
                    if (_active)
                      OutlinedButton(
                        onPressed: _interrupt,
                        child: Text(tr('停止今次補錄', 'Stop this repair recording')),
                      ),
                    if (_copy == null)
                      OutdoorRouteOverview(
                        track: widget.original,
                        english: english,
                      )
                    else ...[
                      Semantics(
                        header: true,
                        child: Text(
                          _outcomeUnconfirmed
                              ? tr(
                                  '檢查新舊路線（儲存結果待核對）',
                                  'Compare recordings (save not confirmed)',
                                )
                              : tr(
                                  '檢查新舊路線（未儲存）',
                                  'Compare recordings (not saved)',
                                ),
                        ),
                      ),
                      Text(
                        tr(
                          '原路線：${widget.original.gapRepairs.length} 段已補錄；今次新錄：${_copy!.gapRepairs.length - widget.original.gapRepairs.length} 段。請核對兩端、方向及圖示；此頁只供覆核。',
                          'Original: ${widget.original.gapRepairs.length} recorded repairs; added: ${_copy!.gapRepairs.length - widget.original.gapRepairs.length}. Check both ends, direction and preview. This page is for review only.',
                        ),
                      ),
                      ExpansionTile(
                        title: Text(
                          tr(
                            '查看今次補錄前嘅路線',
                            'View original recording before repair',
                          ),
                        ),
                        children: [
                          OutdoorRouteOverview(
                            track: widget.original,
                            english: english,
                          ),
                        ],
                      ),
                      OutdoorRouteOverview(track: _copy!, english: english),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _name,
                        maxLength: 120,
                        enabled: !_saving && widget.sourceSnapshot == null,
                        decoration: InputDecoration(
                          labelText: widget.sourceSnapshot != null
                              ? tr('原路線名稱', 'Original route name')
                              : tr('另存路線副本名稱', 'Route copy name'),
                        ),
                      ),
                      if (_error != null)
                        Semantics(liveRegion: true, child: Text(_error!)),
                      FilledButton(
                        onPressed: _saving ? null : _save,
                        child: Text(
                          widget.sourceSnapshot != null
                              ? tr('確認並保存新版本', 'Confirm and save new version')
                              : tr('確認並另存副本', 'Confirm and save a copy'),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }
}
