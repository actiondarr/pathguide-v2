import 'mall_map.dart';

/// Existing floor-sign vocabulary, shared by ordinary stationary localization,
/// replan and each explicitly paired lift. OCR of a sign is never a location.
class MallFloorEvidence {
  const MallFloorEvidence._();

  static String _normal(String text) => String.fromCharCodes(
    text.runes.map((r) => r >= 0xff01 && r <= 0xff5e ? r - 0xfee0 : r),
  ).trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');

  static String? _key(String text) {
    final token = _normal(text);
    if (const {
      'G',
      'GF',
      'G/F',
      'GROUND',
      'GROUNDFLOOR',
      '地下',
      '地面',
    }.contains(token)) {
      return '0';
    }
    final chinese = RegExp(r'^(?:第)?([一二兩三四五六七八九十零〇]{1,3})(?:樓|層)$')
        .firstMatch(token);
    if (chinese != null) {
      const digits = {
        '零': 0,
        '〇': 0,
        '一': 1,
        '二': 2,
        '兩': 2,
        '三': 3,
        '四': 4,
        '五': 5,
        '六': 6,
        '七': 7,
        '八': 8,
        '九': 9,
      };
      final marks = chinese[1]!;
      if (marks.length == 1 && digits.containsKey(marks)) {
        return digits[marks]!.toString();
      }
      final pieces = marks.split('十');
      if (pieces.length == 2 &&
          pieces.every(
            (p) => p.length <= 1 && (p.isEmpty || digits.containsKey(p)),
          )) {
        return ((pieces[0].isEmpty ? 1 : digits[pieces[0]]!) * 10 +
                (pieces[1].isEmpty ? 0 : digits[pieces[1]]!))
            .toString();
      }
    }
    final basement = RegExp(r'^B([0-9]{1,3})(?:/F|F|樓|層)?$').firstMatch(token);
    if (basement != null) return '-${int.parse(basement[1]!)}';
    final above = RegExp(
      r'^(?:(?:L|F|LEVEL)([0-9]{1,3})(?:/F|F|樓|層)?|(?:第)?([0-9]{1,3})(?:/F|F|樓|層))$',
    ).firstMatch(token);
    return above == null ? null : int.parse((above[1] ?? above[2])!).toString();
  }

  /// Shared vocabulary for explicit floor selection; prevents recording a
  /// second floor when G, 地下 or equivalent labels denote the same level.
  static bool sameFloorLabel(String a, String b) {
    final left = _normal(a), right = _normal(b);
    if (left == right) return true;
    final key = _key(left);
    return key != null && key == _key(right);
  }

  static Set<String> _terms(Iterable<String> lines) => {
    for (final line in lines) ...[
      _normal(line),
      ...RegExp(
        r'(?<![A-Za-z0-9])(?:(?:LEVEL|L|F|B)\s*[0-9]{1,3}(?:\s*/\s*F|樓|層)?|(?:第)?[0-9]{1,3}\s*(?:樓|層|/\s*F|F)|(?:第)?[一二兩三四五六七八九十零〇]{1,3}(?:樓|層)|G\s*/\s*F)(?![A-Za-z0-9])',
        caseSensitive: false,
      ).allMatches(line).map((m) => _normal(m[0]!)),
      ...line
          .split(RegExp(r'[\s,，、;；|]+'))
          .map(_normal)
          .where((part) => _key(part) != null),
    ],
  }..remove('');

  static bool reads(String floorSign, Iterable<String> text) {
    final expected = _normal(floorSign);
    if (expected.isEmpty) return false;
    final expectedKey = _key(expected);
    final terms = _terms(text);
    return terms.contains(expected) ||
        (expectedKey != null && terms.any((word) => _key(word) == expectedKey));
  }

  static bool conflicts(
    MallMap map,
    String floorId,
    Iterable<String> text, {
    String? verifiedFloorSign,
  }) {
    final expected = map.floors[floorId];
    if (expected == null) return true;
    final labelKey = _key(expected.label) ?? _key(expected.id);
    final signKey = verifiedFloorSign == null ? null : _key(verifiedFloorSign);
    // A paired lift can carry an explicit physical floor sign even when a
    // companion gave the floor a custom label. Contradictory recorded keys
    // fail closed rather than choosing one of them.
    if (labelKey != null && signKey != null && labelKey != signKey) return true;
    final expectedKey = signKey ?? labelKey;
    final words = _terms(text);
    if (map.floors.values.any(
      (floor) =>
          floor.id != floorId &&
          (words.contains(_normal(floor.label)) ||
              (_key(floor.label) != null &&
                  words.any((token) => _key(token) == _key(floor.label)))),
    )) {
      return true;
    }
    return words.any(
      (token) =>
          _key(token) != null &&
          (expectedKey == null
              ? token != _normal(expected.label)
              : _key(token) != expectedKey),
    );
  }
}
