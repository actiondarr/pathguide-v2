import '../settings/app_settings.dart';
import 'app_language.dart';

/// Localize only explicitly recognized, single map maneuver phrases.
/// The road name, opaque instructions and provider notices are not translated
/// or rewritten. The original route and its completion identity stay intact.
/// No geometric inference, spoken movement authority or route parsing lives
/// here; this is only a display/spoken wording template on an existing cue.
String navigationMapInstruction(String original, AppLanguage language) {
  if (language != AppLanguage.english) return original;
  final text = original.trim();
  const exact = {
    '左轉': 'Turn left',
    '右轉': 'Turn right',
    '轉左': 'Turn left',
    '轉右': 'Turn right',
    '直行': 'Continue straight',
  };
  final sentence = exact[text.replaceFirst(RegExp(r'。$'), '')];
  if (sentence != null) return text.endsWith('。') ? '$sentence.' : sentence;

  // Use only the named-onto and along-road templates that we can faithfully
  // express. Do not mistake an embedded second instruction for a place name.
  final clause = RegExp(r'^(左轉進入|右轉進入)(.+?)(。?)$').firstMatch(text);
  final along = RegExp(r'^沿(.+?)前進(。?)$').firstMatch(text);
  bool singleName(String name) =>
      name.trim().isNotEmpty &&
      !RegExp(r'[，,。；;！？!?：:\n\r]|然後|隨即|之後|接着|接著|再轉|再行|繼續|轉左|轉右|左轉|右轉|過馬路')
          .hasMatch(name);
  if (clause != null && singleName(clause[2]!)) {
    final prefix = clause[1] == '左轉進入' ? 'Turn left onto ' : 'Turn right onto ';
    return '$prefix${clause[2]}${clause[3]!.isEmpty ? '' : '.'}';
  }
  if (along != null && singleName(along[1]!)) {
    return 'Continue along ${along[1]}${along[2]!.isEmpty ? '' : '.'}';
  }
  return original;
}

/// Product-owned dynamic navigation wording is formatted directly from
/// structured distance values; recognized provider templates are handled separately.
String navigationNextText(
  String instruction,
  int next,
  int remaining, {
  required bool detailed,
  required AppLanguage language,
}) {
  if (language == AppLanguage.chinese) {
    return '$instruction 距離下一步約 $next 米${detailed ? '，路線剩餘約 $remaining 米' : ''}。';
  }
  return '${appText(instruction, language)} Next step in about $next metres.${detailed ? ' About $remaining metres remaining.' : ''}';
}

String navigationAccuracyText(int metres, AppLanguage language) =>
    language == AppLanguage.chinese
    ? '定位誤差約 $metres 米。'
    : 'Location accuracy: about $metres metres.';

String navigationTurnText(
  int metres,
  String instruction,
  AppLanguage language, {
  bool atManeuver = false,
}) {
  // Only the caller with a current, verified maneuver at the exact route
  // corner may request this wording. A rounded zero or a preview is not
  // evidence. The provider instruction and road/landmark remain intact.
  if (atManeuver && metres == 0) {
    if (language == AppLanguage.chinese) {
      return RegExp(r'^(左轉|右轉|轉左|轉右)').hasMatch(instruction)
          ? '喺呢度$instruction'
          : '喺呢度，$instruction';
    }
    final localized = appText(instruction, language);
    final recognized = RegExp(
      r'^(Turn (?:left|right))(.*)$',
      caseSensitive: false,
    ).firstMatch(localized);
    return recognized == null
        ? 'Here, $localized'
        : '${recognized[1]} here${recognized[2]}';
  }
  return language == AppLanguage.chinese
      ? '約 $metres 米後，$instruction'
      : 'In about $metres metres, ${appText(instruction, language)}';
}

String navigationEstimateText(
  int distance,
  int minutes,
  AppLanguage language,
) => language == AppLanguage.chinese
    ? '全程約 $distance 米，出發預估約 $minutes 分鐘。'
    : 'About $distance metres in total. Initial estimate: $minutes minutes.';

/// An explicit trip confirmation, using only the actual selected place and
/// verified target floor. It is separate from the first movement instruction.
String navigationStartText(
  String name, {
  String? floor,
  required AppLanguage language,
  bool indoor = false,
  bool transfer = false,
}) {
  final target = name.trim();
  final level = floor?.trim() ?? '';
  final destination = [
    if (target.isNotEmpty) target,
    if (level.isNotEmpty) level,
  ].join('，');
  if (language == AppLanguage.chinese) {
    final mode = transfer
        ? '接續室內導航'
        : indoor
        ? '開始室內導航'
        : '開始戶外導航';
    return destination.isEmpty ? '$mode。' : '$mode，目的地：$destination。';
  }
  final mode = transfer
      ? 'Continuing with indoor guidance'
      : indoor
      ? 'Starting indoor guidance'
      : 'Starting outdoor guidance';
  final label = [
    if (target.isNotEmpty) target,
    if (level.isNotEmpty) level,
  ].join(', ');
  return label.isEmpty ? '$mode.' : '$mode. Destination: $label.';
}

String navigationPositionText({
  required String? address,
  required int accuracy,
  required int? remaining,
  required AppLanguage language,
}) {
  final hasAddress = address != null && address.trim().isNotEmpty;
  if (language == AppLanguage.chinese) {
    return '${hasAddress ? address : '已取得目前位置'}。定位誤差約 $accuracy 米。'
        '${remaining == null ? '' : '路線剩餘約 $remaining 米。'}';
  }
  return '${hasAddress ? address : 'Current location obtained'}. '
      'Location accuracy: about $accuracy metres.'
      '${remaining == null ? '' : ' About $remaining metres remaining.'}';
}
