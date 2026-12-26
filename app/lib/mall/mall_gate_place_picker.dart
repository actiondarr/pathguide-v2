import 'package:flutter/material.dart';

import '../navigation/navigation_models.dart';
import '../navigation/navigation_services.dart';
import 'mall_map.dart';

/// Optional, companion-only pairing. Geometry limits candidates; a human must
/// identify the actual venue. No display name, coordinate or search result
/// rank substitutes for an Apple Maps identifier.
class MallGatePlacePicker extends StatefulWidget {
  const MallGatePlacePicker({
    super.key,
    required this.initialQuery,
    required this.gate,
    required this.service,
    required this.tr,
  });
  final String initialQuery;
  final Coordinate gate;
  final PlaceSearchService service;
  final String Function(String, String) tr;
  @override
  State<MallGatePlacePicker> createState() => _GatePickerState();
}

class _GatePickerState extends State<MallGatePlacePicker> {
  late final _query = TextEditingController(text: widget.initialQuery);
  List<Place> _rows = const [];
  String? _notice;
  bool _busy = false;
  int _generation = 0;
  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.isEmpty || _busy) return;
    final token = ++_generation;
    setState(() {
      _busy = true;
      _notice = null;
      _rows = [];
    });
    try {
      final found = await widget.service.search(query);
      if (!mounted || token != _generation) return;
      final rows = found
          .where(
            (place) =>
                place.provider == MapProvider.apple &&
                MallGate.validVenueId(place.appleVenueId) &&
                place.coordinate.valid &&
                place.coordinate.distanceTo(widget.gate) <=
                    const NavigationRules().linkedEntranceRadius,
          )
          .toList();
      setState(() {
        _rows = rows;
        if (rows.isEmpty) {
          _notice = widget.tr(
            '未有可配對嘅地圖地點。可以唔配對，照樣保存入口。',
            'No eligible map place at this entrance. You can save the entrance without pairing.',
          );
        }
      });
    } catch (_) {
      if (mounted && token == _generation) {
        setState(
          () => _notice = widget.tr(
            '未能搜尋地圖。可再試，或返回保存冇配對嘅入口。',
            'Map search unavailable. Retry, or go back and save the entrance without pairing.',
          ),
        );
      }
    } finally {
      if (mounted && token == _generation) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    ++_generation;
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = widget.tr;
    return AlertDialog(
      scrollable: true,
      title: Text(tr('配對地圖上嘅商場', 'Pair the mall on the map')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr(
              '搜尋會將名稱傳到 Apple 地圖。請只揀你而家身處嘅商場，唔好揀入面嘅店舖或附近車站。唔肯定就返回。',
              'Searching sends the name to Apple Maps. Choose this mall itself, not a shop inside or a nearby station. If unsure, go back.',
            ),
          ),
          TextField(
            controller: _query,
            enabled: !_busy,
            decoration: InputDecoration(
              labelText: tr('地圖上嘅商場名稱', 'Mall name on the map'),
            ),
            onSubmitted: (_) => _search(),
          ),
          TextButton(
            onPressed: _busy ? null : _search,
            child: Text(tr('搜尋 Apple 地圖', 'Search Apple Maps')),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_notice != null)
            Semantics(liveRegion: true, child: Text(_notice!)),
          for (final p in _rows)
            ListTile(
              title: Text(p.name),
              subtitle: Text(p.address),
              onTap: () => Navigator.pop(context, p),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('返回入口', 'Back to entrance')),
        ),
      ],
    );
  }
}
