import 'outdoor_covered_passage.dart' show OutdoorCoveredAction;

/// Editable words only. No confirmation, fix, image, heading or timestamp can
/// be placed in this type. Never use it to localize or to issue a direction.
class OutdoorCoveredForm {
  const OutdoorCoveredForm(this.name, this.level, this.facing, this.action);
  final String name, level, facing;
  final OutdoorCoveredAction action;

  bool get empty =>
      name.isEmpty &&
      level.isEmpty &&
      facing.isEmpty &&
      action == OutdoorCoveredAction.straight;
  bool get valid =>
      action != OutdoorCoveredAction.exit &&
      [name, level, facing].every(
        (s) =>
            s.runes.length <= 480 &&
            s.length <= 960 &&
            !s.contains(RegExp(r'[\x00-\x1f\x7f]')),
      );
  Map<String, Object> toMap() => {
    'v': 1,
    'name': name,
    'level': level,
    'facing': facing,
    'action': action.name,
  };
  factory OutdoorCoveredForm.fromMap(Map m) {
    if (m.length != 5 ||
        m['v'] != 1 ||
        m['name'] is! String ||
        m['level'] is! String ||
        m['facing'] is! String ||
        m['action'] is! String) {
      throw const FormatException('Invalid unverified form');
    }
    final a = OutdoorCoveredAction.values
        .where((a) => a.name == m['action'])
        .firstOrNull;
    if (a == null) throw const FormatException('Invalid unverified form');
    final value = OutdoorCoveredForm(
      m['name'] as String,
      m['level'] as String,
      m['facing'] as String,
      a,
    );
    if (value.empty || !value.valid) {
      throw const FormatException('Invalid unverified form');
    }
    return value;
  }
}
