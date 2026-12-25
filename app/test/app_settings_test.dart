import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('recorded route shortcut metadata persists, orders and removes only the specified ID', () async {
    final settings = await AppSettings.load();
    expect(settings.outdoorRouteFavorites, isEmpty);
    expect(settings.outdoorRouteRecent, isEmpty);
    expect(await settings.setOutdoorRouteFavorite('bad id', true), isFalse);
    await Future.wait([
      settings.setOutdoorRouteFavorite('a', true),
      settings.setOutdoorRouteFavorite('b', true),
      settings.recordCompletedOutdoorRoute('a'),
      settings.recordCompletedOutdoorRoute('c'),
      settings.recordCompletedOutdoorRoute('a'),
    ]);
    final reopened = await AppSettings.load();
    expect(reopened.outdoorRouteFavorites, ['b', 'a']);
    expect(reopened.outdoorRouteRecent, ['a', 'c']);
    await reopened.forgetOutdoorRouteMetadata('a');
    expect(reopened.outdoorRouteFavorites, ['b']);
    expect(reopened.outdoorRouteRecent, ['c']);
    await reopened.retainOutdoorRouteMetadata({'b'});
    final finalSettings = await AppSettings.load();
    expect(finalSettings.outdoorRouteFavorites, ['b']);
    expect(finalSettings.outdoorRouteRecent, isEmpty);
  });

  test(
    'guidance detail, object mute and recognition restore independently',
    () async {
      final settings = await AppSettings.load();
      expect(settings.navigationDetail, NavigationDetail.detailed);
      await settings.setObjectSpeech(false);
      await settings.setNavigationRecognition(false);
      await Future.wait([
        settings.setNavigationDetail(NavigationDetail.concise),
        settings.setNavigationDetail(NavigationDetail.detailed),
        settings.setNavigationDetail(NavigationDetail.concise),
      ]);
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final restored = await AppSettings.load();
      expect(restored.navigationDetail, NavigationDetail.concise);
      expect(restored.objectSpeech, isFalse);
      expect(restored.recognitionForTrip(true), isFalse);
      await restored.setNavigationRecognition(true);
      final reopened = await AppSettings.load();
      expect(reopened.navigationDetail, NavigationDetail.concise);
      expect(reopened.objectSpeech, isFalse);
      expect(reopened.navigationRecognition, isTrue);
    },
  );

  test('speech speed defaults to one times speed', () async {
    final settings = await AppSettings.load();

    expect(settings.speechSpeed, SpeechSpeed.normal);
    expect(settings.speechSpeed.label, '1 倍速');
    expect(settings.speechSpeed.rate, 0.45);
  });

  test(
    'speech speed is restored after a new settings controller is loaded',
    () async {
      final settings = await AppSettings.load();
      await settings.setSpeechSpeed(SpeechSpeed.fast);

      final restored = await AppSettings.load();
      expect(restored.speechSpeed, SpeechSpeed.fast);
      expect(restored.speechSpeed.rate, 0.55);
    },
  );
  test('speech threshold persists independently of speech speed', () async {
    final settings = await AppSettings.load();
    expect(settings.speakThreshold, 0.70);
    await settings.setSpeakThreshold(0.45);
    final restored = await AppSettings.load();
    expect(restored.speakThreshold, 0.45);
    expect(restored.speechSpeed, SpeechSpeed.normal);
    await restored.setSpeakThreshold(double.nan);
    expect(restored.speakThreshold, 0.45);
  });
  test('completed task help persists independently for each task', () async {
    final settings = await AppSettings.load();
    expect(settings.hasTaskIntroduction(AppTask.menu), isFalse);
    await settings.completeTaskIntroduction(AppTask.menu);
    final restored = await AppSettings.load();
    expect(restored.hasTaskIntroduction(AppTask.menu), isTrue);
    expect(restored.hasTaskIntroduction(AppTask.recognition), isFalse);
    expect(restored.speechSpeed, SpeechSpeed.normal);
  });
}
