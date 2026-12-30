import 'mall_map.dart';

/// Existing floor-sign vocabulary, shared by ordinary stationary localization,
/// replan and each explicitly paired lift. OCR of a sign is never a location.
class MallFloorEvidence {
  const MallFloorEvidence._();

  static String _surface(String text) => String.fromCharCodes(
    text.runes.map((r) => r >= 0xff01 && r <= 0xff5e ? r - 0xfee0 : r),
  ).trim().toUpperCase();

  static String _normal(String text) =>
      _surface(text).replaceAll(RegExp(r'\s+'), '');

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

  static final _fullWidth = RegExp(r'[！-～]');

  // Preserve the original token boundaries for contradiction checks. Scan
  // normalized text as well only when OCR actually emitted full-width glyphs.
  static Iterable<String> _vetoTerms(
    Iterable<String> lines,
    Set<String> mentions,
  ) sync* {
    yield* mentions;
    yield* _terms(lines.where(_fullWidth.hasMatch).map(_surface));
  }

  // Reads one complete sign, not a floor-code substring or a token found inside
  // a brand. Keep only normal spacing within a floor expression, never join
  // separated digits/words to manufacture a match.
  static final _floorWithSpaces = RegExp(
    r'^(?:GROUND\s+FLOOR|G\s*/\s*F|(?:LEVEL|[LFB])\s*[0-9]{1,3}(?:\s*(?:/\s*F|F|樓|層))?|(?:第\s*)?(?:[0-9]{1,3}|[一二兩三四五六七八九十零〇]{1,3})\s*(?:/\s*F|F|樓|層))$',
  );
  // Custom map naming remains unrestricted. Only a recognisable physical
  // level designation may supply positive evidence from an exact OCR match.
  static final _namedLevel = RegExp(
    r'^(?:[UL]G[0-9]{0,2}|M(?:/F)?|R/?F|MEZZANINE|ROOF|上層|中層|下層|閣樓|平台層|地庫|天台)$',
  );
  static bool _wholeSign(String line, String expected, String? expectedKey) {
    if (line.isEmpty) return false;
    if (expectedKey == null) {
      return line == expected && _namedLevel.hasMatch(line);
    }
    if (line.contains(RegExp(r'\s')) && !_floorWithSpaces.hasMatch(line)) {
      return false;
    }
    return _key(line) == expectedKey;
  }

  static const _exit =
      r'(?:[A-Z][0-9]{0,2}\s*出口|出口\s*[A-Z][0-9]{0,2}|EXIT\s+[A-Z][0-9]{0,2})';
  static final _exitLabel = RegExp('^$_exit\$');
  static final _adjacentExit = RegExp('^$_exit\\s+|\\s+$_exit\$');
  static final _currentFloor = RegExp(
    r'^(?:CURRENT FLOOR|CURRENT LEVEL|目前樓層|所在樓層|現時樓層)\s*:\s*(.+)$',
  );

  static bool reads(String floorSign, Iterable<String> text) {
    final expected = _surface(floorSign);
    if (expected.isEmpty) return false;
    final expectedKey = _key(expected);
    final observations = text.toList(growable: false);
    // Positive proof is a subset of previously recognised evidence. A newly
    // understood sign format must not silently grant an extra navigation cue.
    final mentions = _terms(observations);
    if (!mentions.contains(_normal(expected)) &&
        (expectedKey == null || !mentions.any((m) => _key(m) == expectedKey))) {
      return false;
    }
    if (_vetoTerms(observations, mentions).any((word) {
      final key = _key(word);
      return key != null && key != expectedKey;
    })) {
      return false;
    }
    var witnessed = false;
    for (final raw in observations.expand((s) => s.split(RegExp(r'[\r\n]+')))) {
      final line = _surface(raw);
      if (line.isEmpty || _exitLabel.hasMatch(line)) continue;
      // A neighbouring complete exit label can be a separate observation or
      // part of the same line. An instruction to go to an exit is not a label.
      final sign = line.replaceFirst(_adjacentExit, '');
      final label = _currentFloor.firstMatch(sign)?.group(1) ?? sign;
      if (_wholeSign(label, expected, expectedKey)) {
        witnessed = true;
        continue;
      }
      // A single line can repeat one designation in two languages. Every
      // component must mean that same floor: e.g. "G/F 地下", not "500 G".
      final parts = label.split(RegExp(r'[\s,、;|]+'));
      if (parts.length > 1 &&
          parts.every((part) => _wholeSign(part, expected, expectedKey))) {
        witnessed = true;
        continue;
      }
      // Native OCR supplies strings without boxes or sign provenance. Do not
      // detach G from 500 on a neighbouring line, or L7 from a direction,
      // directory, advertisement or ambiguous context. Missing proof is not
      // a contrary floor, and does not clear an earlier contradiction.
      return false;
    }
    return witnessed;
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
    // Keep vetoes broader than positive witnesses, including mentions inside
    // mixed-language or fullwidth directory text.
    final lines = text.toList(growable: false);
    final words = _vetoTerms(lines, _terms(lines)).toSet();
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
