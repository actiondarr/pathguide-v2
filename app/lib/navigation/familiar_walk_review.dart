import 'package:flutter/material.dart';

import '../outdoor_routes/outdoor_route_page_state.dart';
import '../outdoor_routes/outdoor_route_overview.dart';
import '../outdoor_routes/outdoor_route_store.dart';
import '../outdoor_routes/outdoor_track.dart';

/// Explicit review and local save of a frozen private walk. The caller has
/// already detached its temporary recorder; closing leaves no unsaved copy.
class FamiliarWalkReview extends StatefulWidget {
  const FamiliarWalkReview({
    super.key,
    required this.track,
    required this.english,
    required this.openStore,
  });

  final OutdoorTrack track;
  final bool english;
  final Future<OutdoorRouteStore> Function() openStore;

  @override
  State<FamiliarWalkReview> createState() => _FamiliarWalkReviewState();
}

class _FamiliarWalkReviewState extends State<FamiliarWalkReview> {
  late final _id = OutdoorRouteStore.newId();
  late final _name = TextEditingController(
    text: t('熟路（戶外路段）', 'Familiar walk (outdoor leg)'),
  );
  bool _saving = false;
  String? _error;

  String t(String zh, String en) => widget.english ? en : zh;

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || name.length > 120) {
      setState(
        () => _error = t(
          '請輸入最多 120 字嘅路線名稱。',
          'Enter a route name of up to 120 characters.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final store = await widget.openStore();
      final saved = await store.save(_id, name, widget.track);
      if (mounted) {
        Navigator.of(context).pop(
          saved.document.outdoor?.partiallyReplayable == true
              ? 'partial'
              : saved.published
              ? 'ready'
              : 'draft',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = t('未能確認保存，請重試或略過。', 'Save not confirmed. Retry or skip.');
        });
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        scrollable: true,
        title: Text(t('覆核熟路', 'Review familiar walk')),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              t(
                '只係實際記錄嘅戶外路段，終點唔等於已核實店門。',
                'Only the actual recorded outdoor leg. Its end is not a verified shop door.',
              ),
            ),
            const SizedBox(height: 8),
            Text(outdoorTrackLabel(track, widget.english)),
            const SizedBox(height: 12),
            SizedBox(
              width: 360,
              child: OutdoorRouteOverview(
                track: track,
                english: widget.english,
              ),
            ),
            if (track.partiallyReplayable)
              Text(
                t(
                  '可保存已錄路段，補錄缺段屬自選。',
                  'Recorded segments can be saved; repairing missing sections is optional.',
                ),
              ),
            const SizedBox(height: 12),
            for (final mark in track.marks)
              Text(mark.text ?? t('錄音路標', 'Audio landmark')),
            TextField(
              controller: _name,
              enabled: !_saving,
              maxLength: 120,
              decoration: InputDecoration(labelText: t('路線名稱', 'Route name')),
            ),
            if (_error != null)
              Semantics(liveRegion: true, child: Text(_error!)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: Text(t('略過並清除暫存', 'Skip and discard temporary walk')),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(
              _saving
                  ? t('保存中', 'Saving')
                  : track.replayable
                  ? t('另存熟路', 'Save familiar walk')
                  : t('另存草稿', 'Save as draft'),
            ),
          ),
        ],
      ),
    );
  }
}
