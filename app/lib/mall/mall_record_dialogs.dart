import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../settings/app_settings.dart';
import 'mall_floor_evidence.dart';
import 'mall_map.dart';
import 'mall_recording.dart';
import 'mall_widgets.dart';

enum MallPointKind { start, waypoint, door }

const mallDirectionButtons = [
  (MallDirection.left, '左', 'Left'),
  (MallDirection.straight, '直行', 'Straight'),
  (MallDirection.right, '右', 'Right'),
];

typedef MallPointEntry = ({
  String name,
  String? existingNodeId,
  MallDirection facing,
  MallDoorDetails? door,
});

// Text only. Does not retain selected physical node, side, identity, floor or orientation.
typedef MallPointWords = ({String name, String detail, String aliases});

typedef MallLiftExitEntry = ({
  MallPointEntry point,
  String sign,
  bool manualAttested,
});

class MallLiftExitEvidence {
  const MallLiftExitEvidence({
    required this.group,
    required this.floorLabel,
    required this.photoBytes,
    required this.recognizedLabels,
    required this.initialSign,
  });
  final String group, floorLabel, initialSign;
  final Uint8List photoBytes;
  final List<String> recognizedLabels;
}

// This selection describes a saved orientation, not a turn instruction.
String mallStartFacing(AppSettings settings, MallDirection direction) =>
    switch (direction) {
      MallDirection.left => mallText(
        settings,
        '拍攝方向左邊',
        'Left of the photographed direction',
      ),
      MallDirection.straight => mallText(
        settings,
        '沿拍攝方向',
        'Along the photographed direction',
      ),
      MallDirection.right => mallText(
        settings,
        '拍攝方向右邊',
        'Right of the photographed direction',
      ),
    };

class MallPointDialog extends StatefulWidget {
  const MallPointDialog({
    super.key,
    required this.settings,
    required this.kind,
    required this.nodes,
    required this.shops,
    required this.photoLabels,
    required this.nearbySignLabels,
    this.guidedDoorSide = false,
    this.guidedFloor,
    this.guidedOrigin,
    this.confirmDoorOnSide = false,
    this.doorsToReview,
    this.liftExit,
    this.previousWords,
    this.fallbackName,
    this.suggestFirstLabel = false,
  }) : assert(liftExit == null || kind == MallPointKind.start);
  final AppSettings settings;
  final MallPointKind kind;
  final bool guidedDoorSide, confirmDoorOnSide;
  // Display-only context from the active recording, never location evidence.
  final String? guidedFloor, guidedOrigin;
  final Map<String, String> Function(String shop, String? node)? doorsToReview;
  final MallPointWords? previousWords;
  final String? fallbackName;
  final bool suggestFirstLabel;
  final MallLiftExitEvidence? liftExit;
  final List<MallNode> nodes;
  final List<MallShop> shops;
  final List<String> photoLabels, nearbySignLabels;
  @override
  State<MallPointDialog> createState() => _MallPointDialogState();
}

class _MallPointDialogState extends State<MallPointDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(
    text: widget.previousWords?.name ?? _suggestName(),
  );
  // A floor sign identifies a floor, not the exit landmark. Never turn it
  // into the name of the physical exit. Every suggestion stays editable;
  // actual pairing still requires the fresh photo and fixed sign below.
  String? _suggestName() {
    final exit = widget.liftExit;
    if (exit == null) {
      final labels = widget.photoLabels.where(MallMap.validLabel).toSet();
      if (labels.length == 1) return labels.single;
      // Manual recording retains its editable OCR suggestion. Guided
      // recording requires a unique label, never a guessed destination.
      if (widget.suggestFirstLabel && labels.isNotEmpty) return labels.first;
      return widget.kind == MallPointKind.door ? null : widget.fallbackName;
    }
    final names = widget.photoLabels.where(
      (s) => !MallFloorEvidence.sameFloorLabel(exit.floorLabel, s),
    );
    return names.length == 1 ? names.single : widget.fallbackName;
  }

  late final _detail = TextEditingController(
    text: widget.previousWords?.detail,
  );
  late final _aliases = TextEditingController(
    text: widget.previousWords?.aliases,
  );
  late String _floorSign = widget.liftExit?.initialSign.trim() ?? '';
  bool _manualAttested = false;
  bool get _readsFloorSign =>
      MallFloorEvidence.reads(_floorSign, widget.liftExit!.recognizedLabels);
  bool get _liftReady =>
      widget.liftExit == null ||
      (MallMap.validLabel(_floorSign) && (_readsFloorSign || _manualAttested));
  static const _new = 'new';
  String _node = _new, _shop = _new;
  final _reviewedDoors = <String, bool>{};
  Map<String, String> get _previousDoors => _shop == _new
      ? {}
      : widget.doorsToReview?.call(_shop, _node == _new ? null : _node) ?? {};
  MallDirection _facing = MallDirection.straight;
  MallSide? _side;
  bool get _start => widget.kind == MallPointKind.start;
  bool get _door => widget.kind == MallPointKind.door;
  String t(String zh, String en) => mallText(widget.settings, zh, en);

  @override
  void dispose() {
    for (final controller in [_name, _detail, _aliases]) {
      controller.dispose();
    }
    super.dispose();
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    bool required = true,
    String? hint,
  }) => TextFormField(
    controller: controller,
    decoration: InputDecoration(labelText: label, hintText: hint),
    maxLength: 120,
    validator: (value) => required && !MallMap.validLabel(value!.trim())
        ? t('請填寫', 'Required')
        : null,
  );

  bool _submitted = false;
  void _submit() {
    if (_submitted || !_form.currentState!.validate()) return;
    final name = _name.text.trim();
    if (!_liftReady) return;
    _submitted = true;
    final MallPointEntry entry = (
      name: name,
      facing: _facing,
      existingNodeId: _node == _new ? null : _node,
      door: !_door
          ? null
          : MallDoorDetails(
              name: name,
              side: _side!,
              detail: _detail.text.trim(),
              aliases: _aliases.text
                  .split(RegExp('[,，、]'))
                  .map((value) => value.trim())
                  .where((value) => value.isNotEmpty)
                  .toSet()
                  .toList(),
              existingShopId: _shop == _new ? null : _shop,
              reviewedOldDoors: {
                for (final key in _previousDoors.keys)
                  if (_reviewedDoors.containsKey(key))
                    key: _reviewedDoors[key]!,
              },
            ),
    );
    if (widget.liftExit == null) {
      Navigator.pop(context, entry);
    } else {
      Navigator.pop(context, (
        point: entry,
        sign: _floorSign,
        manualAttested: _manualAttested,
      ));
    }
  }

  Widget _directSide() => FormField<MallSide>(
    validator: (value) =>
        value == null ? t('請揀入口一側', 'Choose the entrance side') : null,
    builder: (field) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t(
            '保持你行過嚟嗰個方向。店門喺你邊一邊？',
            'Keep facing the way you approached. Which side is the actual door on?',
          ),
        ),
        Text(
          widget.confirmDoorOnSide
              ? t(
                  '請核對以上店名同資料。揀實際店門喺邊一側，就會確認記低呢個目的地。',
                  'Check the shop name and details above. Choose the actual entrance side to confirm and record this destination.',
                )
              : t('入口位於行走方向嘅邊一側', 'Entrance side as you approached'),
        ),
        const SizedBox(height: 8),
        for (final side in MallSide.values)
          Semantics(
            selected: field.value == side,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 48),
                backgroundColor: field.value == side
                    ? Theme.of(context).colorScheme.secondaryContainer
                    : null,
              ),
              onPressed: () {
                field.didChange(side);
                setState(() => _side = side);
                if (widget.confirmDoorOnSide) _submit();
              },
              child: Text(
                widget.confirmDoorOnSide
                    ? t(
                        '確認：${mallSide(widget.settings, side)}',
                        'Confirm: ${mallSide(widget.settings, side)}',
                      )
                    : mallSide(widget.settings, side),
                semanticsLabel: t(
                  widget.confirmDoorOnSide
                      ? '確認目的地，入口：${mallSide(widget.settings, side)}'
                      : '入口：${mallSide(widget.settings, side)}',
                  widget.confirmDoorOnSide
                      ? 'Confirm destination, entrance: ${mallSide(widget.settings, side)}'
                      : 'Entrance: ${mallSide(widget.settings, side)}',
                ),
              ),
            ),
          ),
        if (field.hasError)
          Text(
            field.errorText!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
  );

  List<Widget> _liftFields(MallLiftExitEvidence evidence) => [
    Text(t('同一組升降機：${evidence.group}', 'Same lift group: ${evidence.group}')),
    Text(
      t(
        '請核對固定樓層牌及實際面向：${evidence.floorLabel}。唔好用按鈕或估計樓層。',
        'Check the actual fixed floor sign and facing: ${evidence.floorLabel}. Do not use buttons or guess the floor.',
      ),
    ),
    Semantics(
      label: t('今次拍攝嘅升降機出口相片', 'Newly captured lift exit photo'),
      image: true,
      child: ExcludeSemantics(
        child: Image.memory(
          evidence.photoBytes,
          height: 144,
          fit: BoxFit.contain,
        ),
      ),
    ),
    TextFormField(
      initialValue: _floorSign,
      maxLength: 120,
      onChanged: (value) => setState(() {
        _floorSign = value.trim();
        _manualAttested = false;
      }),
      decoration: InputDecoration(
        labelText: t('現場樓層牌文字', 'Text on the floor sign at this location'),
      ),
    ),
    if (MallMap.validLabel(_floorSign) && !_readsFloorSign) ...[
      Text(
        t(
          '相片文字未能自動核實。只有親眼睇清楚相片內嘅固定樓層牌先可以確認，否則取消重拍。',
          'The sign was not read automatically. Confirm only if you can clearly see the fixed floor sign in the photo; otherwise cancel and retake.',
        ),
      ),
      CheckboxListTile(
        value: _manualAttested,
        onChanged: (value) => setState(() => _manualAttested = value == true),
        title: Text(
          t(
            '我已親眼核實相片內固定樓層牌及面向',
            'I visually verified the fixed floor sign and facing in this photo',
          ),
        ),
      ),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final nodes = widget.nodes;
    final shops = widget.shops;
    final exit = widget.liftExit;
    final compact =
        MediaQuery.sizeOf(context).width <= 360 &&
        MediaQuery.textScalerOf(context).scale(16) >= 24;
    return AlertDialog(
      title: exit != null
          ? Text(
              compact
                  ? t('升降機出口', 'Lift exit')
                  : t(
                      '確認同一組升降機 ${exit.group} 嘅出口及面向',
                      'Confirm the exit and facing for lift ${exit.group}',
                    ),
              semanticsLabel: t(
                '確認同一組升降機 ${exit.group} 嘅出口及面向',
                'Confirm the exit and facing for lift ${exit.group}',
              ),
            )
          : Text(switch (widget.kind) {
              MallPointKind.start => t('確認起點', 'Confirm starting point'),
              MallPointKind.waypoint => t('確認分叉', 'Confirm junction'),
              MallPointKind.door => t('確認目的地資料', 'Confirm destination details'),
            }),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.guidedFloor case final level?) ...[
              Text(t('核對樓層：$level。', 'Check the floor: $level.')),
              Text(switch (widget.kind) {
                MallPointKind.start => t(
                  '核對相片係商場入口定室內起點、現場名稱同面向。入口如需戶外接駁，稍後另核實定位。資料唔啱請取消。',
                  'Check whether the photo is a mall entrance or indoor start, its actual name and facing. Verify an outdoor entrance link separately. Cancel if anything differs.',
                ),
                MallPointKind.waypoint when widget.guidedOrigin != null => t(
                  '你啱啱係咪由「${widget.guidedOrigin}」行到呢個分叉或地標？保持行近時嘅面向，核對位置名稱。',
                  'Did you approach this junction or landmark from “${widget.guidedOrigin}”? Keep facing the way you approached and check the place name.',
                ),
                MallPointKind.waypoint => t(
                  '呢度係咪啱啱由上一段行到嘅分叉或地標？核對位置名稱，再揀下一段方向。',
                  'Is this the junction or landmark you just approached? Check its name before choosing the next direction.',
                ),
                MallPointKind.door => t(
                  '保持你行過嚟嗰個方向。核對店名，再揀店門喺你左邊、正前方定右邊。',
                  'Keep facing the way you approached. Check the shop name, then choose whether the door is on your left, directly ahead or right.',
                ),
              }),
            ],
            if (nodes.isNotEmpty)
              DropdownButtonFormField<String>(
                initialValue: _node,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: t(
                    '重用本層位置或新增',
                    'Use a saved place on this floor or add one',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: _new,
                    child: Text(t('新位置', 'New position')),
                  ),
                  for (final node in nodes)
                    DropdownMenuItem(value: node.id, child: Text(node.name)),
                ],
                onChanged: (value) => setState(() => _node = value!),
              ),
            if (!_door && _node == _new) ...[
              _PhotoNameOptions(
                settings: widget.settings,
                photoLabels: exit == null
                    ? widget.photoLabels
                    : widget.photoLabels
                          .where(
                            (v) => !MallFloorEvidence.sameFloorLabel(
                              exit.floorLabel,
                              v,
                            ),
                          )
                          .toList(),
                onSelected: (label) => _name.text = label,
              ),
              if (widget.liftExit != null && _name.text.isEmpty)
                Text(
                  t(
                    '請填出口附近可認得嘅地標。樓層牌只用嚟核對樓層。',
                    'Name a landmark near this exit. The floor sign only confirms the floor.',
                  ),
                ),
              if (widget.fallbackName != null)
                Text(
                  t(
                    '名稱可以改。建議名稱唔代表已核對位置。',
                    'You can edit the name. A suggested name does not verify the place.',
                  ),
                ),
              _field(
                _name,
                _start ? t('起點名稱', 'Start name') : t('位置名稱', 'Position name'),
                hint: _start
                    ? t('例如 A 入口內側', 'For example, inside entrance A')
                    : null,
              ),
            ],
            if (_start) ...[
              Text(
                t(
                  '起步前要面向相片嘅邊一邊？呢度唔係揀下一步點行。',
                  'Which way should you face at the start, relative to the photo? This is not your next walking direction.',
                ),
              ),
              const SizedBox(height: 8),
              SegmentedButton<MallDirection>(
                style: SegmentedButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 8,
                  ),
                ),
                showSelectedIcon: false,
                segments: [
                  for (final (direction, zh, en) in mallDirectionButtons)
                    ButtonSegment(
                      value: direction,
                      label: Text(
                        t(zh, en),
                        textAlign: TextAlign.center,
                        semanticsLabel: mallStartFacing(
                          widget.settings,
                          direction,
                        ),
                      ),
                    ),
                ],
                selected: {_facing},
                onSelectionChanged: (value) =>
                    setState(() => _facing = value.single),
              ),
            ],
            if (_door) ...[
              if (shops.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue: _shop,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: t(
                      '重用本層店舖或新增',
                      'Use a saved shop on this floor or add one',
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: _new,
                      child: Text(t('新目的地', 'New destination')),
                    ),
                    for (final shop in shops)
                      DropdownMenuItem(
                        value: shop.id,
                        child: Text(
                          shop.detail.isEmpty
                              ? shop.name
                              : '${shop.name} · ${shop.detail}',
                        ),
                      ),
                  ],
                  onChanged: (id) {
                    final shop = shops
                        .where((shop) => shop.id == id)
                        .firstOrNull;
                    setState(() {
                      _shop = id!;
                      _reviewedDoors.clear();
                      _name.text =
                          shop?.name ?? widget.photoLabels.firstOrNull ?? '';
                      _detail.text = shop?.detail ?? '';
                      _aliases.text = shop?.aliases.join(', ') ?? '';
                    });
                  },
                ),
              for (final door in _previousDoors.entries)
                DropdownButtonFormField<bool>(
                  key: ValueKey('mall-door-review-${door.key}'),
                  isExpanded: true,
                  decoration: InputDecoration(
                    label: Text(
                      t(
                        '核對舊店門：${door.value}',
                        'Check old shop entrance: ${door.value}',
                      ),
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: true,
                      child: Text(
                        t('已核實仍是這間店入口', 'Verified: still an entrance'),
                      ),
                    ),
                    DropdownMenuItem(
                      value: false,
                      child: Text(
                        t('已核實不再是這間店入口', 'Verified: no longer an entrance'),
                      ),
                    ),
                  ],
                  onChanged: (v) =>
                      setState(() => _reviewedDoors[door.key] = v!),
                  validator: (v) => v == null
                      ? t(
                          '請現場核對，或取消保留原資料。',
                          'Check on site, or cancel and keep the original.',
                        )
                      : null,
                ),
              if (_previousDoors.isNotEmpty)
                Text(
                  t(
                    '只更改店舖入口連結，保留原路段、相片及舊版。如通道亦已封閉，請在「管理定向路段」核實並封閉。',
                    'Only shop links change. Original passages, photos and history remain. If a passage itself is closed, verify it in Manage directed passages.',
                  ),
                ),
              if (_shop == _new)
                _PhotoNameOptions(
                  settings: widget.settings,
                  photoLabels: widget.photoLabels,
                  nearbyLabels: widget.nearbySignLabels,
                  nameKind: _PhotoNameKind.destination,
                  onSelected: (label) => _name.text = label,
                ),
              _field(_name, t('目的地名稱', 'Destination name')),
              _field(
                _detail,
                t('舖號或附近路標', 'Unit or nearby landmark'),
                required: false,
              ),
              _field(
                _aliases,
                t('別名，用逗號分隔', 'Aliases, separated by commas'),
                required: false,
              ),
              if (widget.guidedDoorSide)
                _directSide()
              else
                DropdownButtonFormField<MallSide>(
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: t(
                      '入口位於行走方向嘅邊一側',
                      'Entrance side as you approached',
                    ),
                  ),
                  items: [
                    for (final side in MallSide.values)
                      DropdownMenuItem(
                        value: side,
                        child: Text(mallSide(widget.settings, side)),
                      ),
                  ],
                  onChanged: (value) => _side = value,
                  validator: (value) => value == null
                      ? t('請揀入口一側', 'Choose the entrance side')
                      : null,
                ),
            ],
            if (widget.previousWords != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  t(
                    '已帶回上次輸入的文字。請按今次新相片重新核對位置。',
                    'Previous text restored. Check the actual location against the new photo.',
                  ),
                ),
              ),
            if (exit != null) ..._liftFields(exit),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        if (!widget.confirmDoorOnSide || _side != null)
          FilledButton(
            onPressed: _liftReady ? _submit : null,
            child: exit != null
                ? Text(
                    compact
                        ? t('確認出口', 'Confirm exit')
                        : t('確認出口樓層及面向', 'Confirm exit floor and facing'),
                    semanticsLabel: t(
                      '確認出口樓層及面向',
                      'Confirm exit floor and facing',
                    ),
                  )
                : Text(
                    _door
                        ? t('確認目的地', 'Confirm destination')
                        : t('確認記低', 'Confirm and record'),
                  ),
          ),
      ],
    );
  }
}

enum _PhotoNameKind { position, destination, shop }

class _PhotoNameOptions extends StatelessWidget {
  const _PhotoNameOptions({
    required this.settings,
    required this.photoLabels,
    required this.onSelected,
    this.nameKind = _PhotoNameKind.position,
    this.nearbyLabels = const [],
  });

  final AppSettings settings;
  final List<String> photoLabels, nearbyLabels;
  final ValueChanged<String> onSelected;
  final _PhotoNameKind nameKind;

  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => mallText(settings, zh, en);
    final alternatives = {...photoLabels.skip(1), ...nearbyLabels}
      ..remove(photoLabels.firstOrNull);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          photoLabels.isEmpty
              ? t(
                  '相片未讀到文字，可以手動輸入。',
                  'No text was read. You can enter a name manually.',
                )
              : t(
                  '已填入相片讀到嘅文字，請核對。',
                  'Check the name filled in from the photo.',
                ),
        ),
        if (alternatives.isNotEmpty)
          Wrap(
            spacing: 8,
            children: [
              for (final label in alternatives.take(4))
                ActionChip(
                  label: Text(switch (nameKind) {
                    _PhotoNameKind.position => t(
                      '用「$label」做位置名稱',
                      'Use “$label” as position name',
                    ),
                    _PhotoNameKind.destination => t(
                      '用「$label」做目的地名稱',
                      'Use “$label” as destination name',
                    ),
                    _PhotoNameKind.shop => t(
                      '用「$label」做店名',
                      'Use “$label” as shop name',
                    ),
                  }),
                  onPressed: () => onSelected(label),
                ),
            ],
          ),
      ],
    );
  }
}

class MallSignNameDialog extends StatefulWidget {
  const MallSignNameDialog({
    super.key,
    required this.settings,
    required this.sign,
    required this.duringRecording,
  });
  final AppSettings settings;
  final MallSignDraft sign;
  final bool duringRecording;
  @override
  State<MallSignNameDialog> createState() => _MallSignNameDialogState();
}

class _MallSignNameDialogState extends State<MallSignNameDialog> {
  late final _value = TextEditingController(text: widget.sign.suggestion);
  String t(String zh, String en) => mallText(widget.settings, zh, en);

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(t('覆核店名', 'Review sign name')),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.sign.confirmedName == null)
          _PhotoNameOptions(
            settings: widget.settings,
            photoLabels: widget.sign.capture.recognizedLabels,
            nameKind: _PhotoNameKind.shop,
            onSelected: (label) => setState(() => _value.text = label),
          ),
        TextField(
          controller: _value,
          maxLength: 120,
          decoration: InputDecoration(labelText: t('店名', 'Shop name')),
          onChanged: (_) => setState(() {}),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(
          widget.duringRecording
              ? t('稍後覆核', 'Review later')
              : t('取消', 'Cancel'),
        ),
      ),
      FilledButton(
        onPressed: MallMap.validLabel(_value.text.trim())
            ? () => Navigator.pop(context, _value.text.trim())
            : null,
        child: Text(t('採用店名', 'Use this name')),
      ),
    ],
  );
}
