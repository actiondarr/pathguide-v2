import 'package:flutter/material.dart';

enum SavedRouteAction { rename, delete }

/// Separate from the row tap and long press: one clear management control.
class SavedRouteActions extends StatelessWidget {
  const SavedRouteActions({
    super.key,
    required this.name,
    required this.tr,
    required this.onSelected,
    required this.enabled,
    this.allowRename = true,
    this.mall = false,
  });
  final String name;
  final String Function(String, String) tr;
  final ValueChanged<SavedRouteAction> onSelected;
  final bool enabled, allowRename, mall;

  @override
  Widget build(BuildContext context) => PopupMenuButton<SavedRouteAction>(
    enabled: enabled,
    tooltip: tr('管理「$name」：改名或刪除', 'Manage "$name": rename or delete'),
    icon: const Icon(Icons.more_horiz),
    onSelected: onSelected,
    itemBuilder: (_) => [
      PopupMenuItem(
        value: SavedRouteAction.rename,
        enabled: allowRename,
        child: Text(tr('改名「$name」', 'Rename "$name"')),
      ),
      PopupMenuItem(
        value: SavedRouteAction.delete,
        child: Text(
          mall
              ? tr('刪除整個商場「$name」', 'Delete entire mall "$name"')
              : tr('刪除整條路線「$name」', 'Delete entire route "$name"'),
        ),
      ),
    ],
  );
}

Future<String?> askSavedRouteName(
  BuildContext context,
  String name,
  String Function(String, String) tr,
) => showDialog<String>(
  context: context,
  builder: (_) => _SavedRouteNameDialog(name: name, tr: tr),
);

class _SavedRouteNameDialog extends StatefulWidget {
  const _SavedRouteNameDialog({required this.name, required this.tr});
  final String name;
  final String Function(String, String) tr;
  @override
  State<_SavedRouteNameDialog> createState() => _SavedRouteNameDialogState();
}

class _SavedRouteNameDialogState extends State<_SavedRouteNameDialog> {
  late final controller = TextEditingController(text: widget.name);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = widget.tr;
    final name = controller.text.trim();
    return AlertDialog(
      title: Text(tr('改名「${widget.name}」', 'Rename "${widget.name}"')),
      content: TextField(
        controller: controller,
        maxLength: 120,
        decoration: InputDecoration(labelText: tr('新名稱', 'New name')),
        onChanged: (_) => setState(() {}),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: name.isEmpty || name.length > 120 || name == widget.name
              ? null
              : () => Navigator.pop(context, name),
          child: Text(tr('儲存新名稱', 'Save new name')),
        ),
      ],
    );
  }
}
