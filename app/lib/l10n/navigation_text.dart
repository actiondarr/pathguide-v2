import '../settings/app_settings.dart';
import 'app_language.dart';

/// Product-owned dynamic navigation wording is formatted directly from
/// structured distance values; provider instructions are independently translated.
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
  AppLanguage language,
) => language == AppLanguage.chinese
    ? '約 $metres 米後，$instruction'
    : 'In about $metres metres, ${appText(instruction, language)}';

String navigationEstimateText(
  int distance,
  int minutes,
  AppLanguage language,
) => language == AppLanguage.chinese
    ? '全程約 $distance 米，出發預估約 $minutes 分鐘。'
    : 'About $distance metres in total. Initial estimate: $minutes minutes.';
