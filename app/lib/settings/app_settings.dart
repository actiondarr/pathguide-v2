import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tts/announcer.dart' show kMinSpeakScore;

enum AppTask {
  recognition,
  navigation,
  menu,
  routeCamera,
  routeMock,
  landmarkReplay,
  depth,
  visionDiagnostics,
}

enum AppLanguage { chinese, english }

enum SceneDetail { quick, concise, detailed }

/// Only optional guidance context changes; safety cues are always retained.
enum NavigationDetail { concise, detailed }

/// The three user-facing speech rates map to the values expected by
/// `flutter_tts`. The labels deliberately describe relative speed rather than
/// exposing implementation-specific decimal values.
enum SpeechSpeed {
  slow('0.8 倍速', 0.35),
  normal('1 倍速', 0.45),
  fast('1.2 倍速', 0.55);

  const SpeechSpeed(this.label, this.rate);

  final String label;
  final double rate;

  static SpeechSpeed fromStoredRate(double? value) {
    return SpeechSpeed.values.firstWhere(
      (speed) => (speed.rate - (value ?? normal.rate)).abs() < 0.001,
      orElse: () => normal,
    );
  }
}

/// Small app-wide preference controller. Only preferences that are real and
/// already supported by the product live here; future features never write
/// placeholder values to storage.
class AppSettings extends ChangeNotifier {
  AppSettings._({
    required this._preferences,
    SpeechSpeed? speed,
    bool feedback = false,
    SceneDetail sceneDetail = SceneDetail.concise,
    NavigationDetail navigationDetail = NavigationDetail.detailed,
    bool objectSpeech = true,
    bool? navigationRecognition,
    double? speakThreshold,
    AppLanguage language = AppLanguage.chinese,
    Iterable<String> completedIntroductions = const [],
  }) : _feedbackEnabled = feedback,
       // ignore: prefer_initializing_formals
       _sceneDetail = sceneDetail,
       // ignore: prefer_initializing_formals
       _navigationDetail = navigationDetail,
       // ignore: prefer_initializing_formals
       _objectSpeech = objectSpeech,
       // ignore: prefer_initializing_formals
       _navigationRecognition = navigationRecognition,
       _speechSpeed = speed ?? SpeechSpeed.normal,
       // ignore: prefer_initializing_formals
       _language = language,
       _speakThreshold = speakThreshold ?? kMinSpeakScore,
       _completedIntroductions = completedIntroductions.toSet();

  static const String speechRateKey = 'speech_rate';
  static const String speakThresholdKey = 'speak_threshold';
  static const String introductionsKey = 'completed_task_introductions_v1';
  final Set<String> _completedIntroductions;
  bool hasTaskIntroduction(AppTask task) =>
      _completedIntroductions.contains(task.name);

  Future<void> completeTaskIntroduction(AppTask task) async {
    _completedIntroductions.add(task.name);
    // A local preference failure must not prevent starting the chosen task.
    try {
      await _preferences?.setStringList(
        introductionsKey,
        _completedIntroductions.toList(),
      );
    } catch (_) {
      // Keep the choice for this session; show the help again after restart.
    }
  }

  static const String languageKey = 'app_language';
  AppLanguage _language;
  AppLanguage get language => _language;
  Future<void> setLanguage(AppLanguage value) async {
    if (_language == value) return;
    _language = value;
    notifyListeners();
    await _preferences?.setString(languageKey, value.name);
  }

  static const navigationRecognitionKey = 'navigationRecognition';
  bool? _navigationRecognition;
  bool get navigationRecognition => _navigationRecognition ?? true;
  bool recognitionForTrip(bool fallback) => _navigationRecognition ?? fallback;
  bool recognitionSaveFailed = false;
  Future<void> _writes = Future.value();
  int _choice = 0;
  bool _disposed = false;

  // Apply immediately, serialize disk writes and report only the last choice.
  Future<void> setNavigationRecognition(bool value) {
    final choice = ++_choice;
    _navigationRecognition = value;
    recognitionSaveFailed = false;
    _writes = _writes.then((_) async {
      if (choice != _choice) return;
      try {
        if (await _preferences?.setBool(navigationRecognitionKey, value) !=
            false) {
          return;
        }
      } catch (_) {
        // Keep the new choice in memory for this session.
      }
      if (choice == _choice && !_disposed) {
        recognitionSaveFailed = true;
        notifyListeners();
      }
    });
    notifyListeners();
    return _writes;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  bool _feedbackEnabled, _objectSpeech;
  SceneDetail _sceneDetail;
  NavigationDetail _navigationDetail;
  NavigationDetail get navigationDetail => _navigationDetail;
  bool get detailedNavigation => _navigationDetail == NavigationDetail.detailed;
  static const navigationDetailKey = 'navigation_detail_v1';
  bool navigationDetailSaveFailed = false;
  Future<void> _detailWrites = Future.value();
  int _detailChoice = 0;

  Future<void> setNavigationDetail(NavigationDetail value) {
    final choice = ++_detailChoice;
    _navigationDetail = value;
    navigationDetailSaveFailed = false;
    _detailWrites = _detailWrites.then((_) async {
      if (choice != _detailChoice) return;
      try {
        if (await _preferences?.setString(navigationDetailKey, value.name) !=
            false) {
          return;
        }
      } catch (_) {
        // Keep the choice for this session if local storage fails.
      }
      if (choice == _detailChoice && !_disposed) {
        navigationDetailSaveFailed = true;
        notifyListeners();
      }
    });
    notifyListeners();
    return _detailWrites;
  }

  bool get feedbackEnabled => _feedbackEnabled;
  bool get objectSpeech => _objectSpeech;
  SceneDetail get sceneDetail => _sceneDetail;

  Future<void> setFeedbackEnabled(bool enabled) async {
    _feedbackEnabled = enabled;
    notifyListeners();
    await _preferences?.setBool('feedbackEnabled', enabled);
  }

  Future<void> setObjectSpeech(bool enabled) async {
    _objectSpeech = enabled;
    notifyListeners();
    await _preferences?.setBool('objectSpeech', enabled);
  }

  Future<void> setSceneDetail(SceneDetail detail) async {
    _sceneDetail = detail;
    notifyListeners();
    await _preferences?.setString('sceneDetail', detail.name);
  }

  // IDs only: no images, coordinates, or route trajectories in preferences.
  List<String>? _indoorFavorites, _indoorRecent;
  List<String> get indoorFavorites => List.unmodifiable(
    _indoorFavorites ??=
        _preferences?.getStringList('indoor_favorites_v1') ?? [],
  );
  List<String> get indoorRecent => List.unmodifiable(
    _indoorRecent ??= _preferences?.getStringList('indoor_recent_v1') ?? [],
  );

  Future<void> rememberIndoorDestination(
    String key, {
    bool favorite = false,
  }) async {
    final old = favorite ? indoorFavorites : indoorRecent;
    final next = [key, ...old.where((value) => value != key)].take(20).toList();
    if (favorite) {
      _indoorFavorites = next;
    } else {
      _indoorRecent = next;
    }
    await _persistIndoorList(favorite, next);
  }

  Future<void> forgetIndoorFavorite(String key) async {
    final next = indoorFavorites.where((value) => value != key).toList();
    _indoorFavorites = next;
    await _persistIndoorList(true, next);
  }

  Future<void> _persistIndoorList(bool favorite, List<String> values) async {
    try {
      await _preferences?.setStringList(
        favorite ? 'indoor_favorites_v1' : 'indoor_recent_v1',
        values,
      );
    } catch (_) {
      // This optional local shortcut never blocks navigation.
    }
  }

  List<String>? _linkedFavorites, _linkedRecent;
  List<String> get linkedFavorites => List.unmodifiable(
    _linkedFavorites ??=
        _preferences?.getStringList('linked_shop_favorites_v1') ?? [],
  );
  List<String> get linkedRecent => List.unmodifiable(
    _linkedRecent ??=
        _preferences?.getStringList('linked_shop_recent_v1') ?? [],
  );

  Future<void> rememberLinkedDestination(
    String key, {
    required bool favorite,
  }) async {
    final old = favorite ? linkedFavorites : linkedRecent;
    final next = [key, ...old.where((value) => value != key)].take(10).toList();
    if (favorite) {
      _linkedFavorites = next;
    } else {
      _linkedRecent = next;
    }
    await _persistLinkedList(favorite, next);
  }

  Future<void> forgetLinkedFavorite(String key) async {
    final next = linkedFavorites.where((value) => value != key).toList();
    _linkedFavorites = next;
    await _persistLinkedList(true, next);
  }

  Future<void> clearLinkedDestinations() async {
    _linkedFavorites = [];
    _linkedRecent = [];
    await Future.wait([
      _persistLinkedList(true, []),
      _persistLinkedList(false, []),
    ]);
  }

  Future<void> _persistLinkedList(bool favorite, List<String> values) async {
    try {
      await _preferences?.setStringList(
        favorite ? 'linked_shop_favorites_v1' : 'linked_shop_recent_v1',
        values,
      );
    } catch (_) {
      // A shortcut failing to save must not block the route.
    }
  }

  // Local stable route IDs only. Both lists share one atomic preference record.
  static const outdoorShortcutsKey = 'outdoor_route_shortcuts_v1';
  List<String>? _outdoorFavorites, _outdoorRecent;
  Future<void> _outdoorShortcutWrites = Future.value();

  static bool _validOutdoorRouteId(String id) =>
      RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(id);

  void _loadOutdoorShortcuts() {
    if (_outdoorFavorites != null) return;
    _outdoorFavorites = [];
    _outdoorRecent = [];
    try {
      final raw = _preferences?.getString(outdoorShortcutsKey);
      if (raw == null) return;
      final data = jsonDecode(raw);
      if (data is! Map || data['schema'] != 1) return;
      List<String> ids(Object? value) => value is List
          ? value
                .whereType<String>()
                .where(_validOutdoorRouteId)
                .toSet()
                .toList()
          : [];
      _outdoorFavorites = ids(data['favorites']);
      _outdoorRecent = ids(data['recent']);
    } catch (_) {
      // Corrupt optional metadata does not affect saved route data.
    }
  }

  List<String> get outdoorRouteFavorites {
    _loadOutdoorShortcuts();
    return List.unmodifiable(_outdoorFavorites!);
  }

  List<String> get outdoorRouteRecent {
    _loadOutdoorShortcuts();
    return List.unmodifiable(_outdoorRecent!);
  }

  Future<bool> _updateOutdoorShortcuts(
    ({List<String> favorites, List<String> recent}) Function(
      List<String>,
      List<String>,
    )
    update,
  ) {
    var saved = false;
    final job = _outdoorShortcutWrites.then((_) async {
      _loadOutdoorShortcuts();
      final oldFavorites = _outdoorFavorites!, oldRecent = _outdoorRecent!;
      final next = update(oldFavorites, oldRecent);
      if (listEquals(oldFavorites, next.favorites) &&
          listEquals(oldRecent, next.recent)) {
        saved = true;
        return;
      }
      try {
        saved =
            await _preferences?.setString(
              outdoorShortcutsKey,
              jsonEncode({
                'schema': 1,
                'favorites': next.favorites,
                'recent': next.recent,
              }),
            ) ??
            true;
        if (saved) {
          _outdoorFavorites = next.favorites;
          _outdoorRecent = next.recent;
        }
      } catch (_) {
        // A preference failure cannot change or prevent route recording/replay.
      }
    });
    _outdoorShortcutWrites = job;
    return job.then((_) => saved);
  }

  Future<bool> setOutdoorRouteFavorite(String id, bool favorite) {
    if (!_validOutdoorRouteId(id)) return Future.value(false);
    return _updateOutdoorShortcuts(
      (favorites, recent) => (
        favorites: favorite
            ? [id, ...favorites.where((value) => value != id)]
            : favorites.where((value) => value != id).toList(),
        recent: recent,
      ),
    );
  }

  /// Only call on confirmed arrival, not selection, start, pause or end early.
  Future<bool> recordCompletedOutdoorRoute(String id) {
    if (!_validOutdoorRouteId(id)) return Future.value(false);
    return _updateOutdoorShortcuts(
      (favorites, recent) => (
        favorites: favorites,
        recent: [id, ...recent.where((value) => value != id)],
      ),
    );
  }

  Future<bool> forgetOutdoorRouteMetadata(String id) => _updateOutdoorShortcuts(
    (favorites, recent) => (
      favorites: favorites.where((value) => value != id).toList(),
      recent: recent.where((value) => value != id).toList(),
    ),
  );

  /// Call only after successful full catalog listing, not the filtered list
  /// or a failed read. Blocked/draft routes retain metadata while present.
  Future<bool> retainOutdoorRouteMetadata(Set<String> presentIds) =>
      _updateOutdoorShortcuts(
        (favorites, recent) => (
          favorites: favorites.where(presentIds.contains).toList(),
          recent: recent.where(presentIds.contains).toList(),
        ),
      );

  final SharedPreferences? _preferences;
  SpeechSpeed _speechSpeed;
  double _speakThreshold;

  double get speakThreshold => _speakThreshold;

  Future<void> setSpeakThreshold(double value) async {
    if (!value.isFinite) return;
    final next = value.clamp(0.05, 0.95);
    if (next == _speakThreshold) return;
    _speakThreshold = next;
    notifyListeners();
    await _preferences?.setDouble(speakThresholdKey, next);
  }

  /// Test and preview fallback. Production uses [load], which persists values.
  factory AppSettings.memory({
    SpeechSpeed speed = SpeechSpeed.normal,
    AppLanguage language = AppLanguage.chinese,
  }) => AppSettings._(preferences: null, speed: speed, language: language);

  static Future<AppSettings> load() async {
    final preferences = await SharedPreferences.getInstance();
    return AppSettings._(
      preferences: preferences,
      feedback: preferences.getBool('feedbackEnabled') ?? false,
      sceneDetail: SceneDetail.values.firstWhere(
        (detail) => detail.name == preferences.getString('sceneDetail'),
        orElse: () => SceneDetail.concise,
      ),
      navigationDetail: NavigationDetail.values.firstWhere(
        (detail) => detail.name == preferences.getString(navigationDetailKey),
        orElse: () => NavigationDetail.detailed,
      ),
      navigationRecognition: preferences.getBool(navigationRecognitionKey),
      objectSpeech: preferences.getBool('objectSpeech') ?? true,
      completedIntroductions:
          preferences.getStringList(introductionsKey) ?? const [],
      language: preferences.getString(languageKey) == 'english'
          ? AppLanguage.english
          : AppLanguage.chinese,
      speed: SpeechSpeed.fromStoredRate(preferences.getDouble(speechRateKey)),
      speakThreshold: _restoreSpeakThreshold(
        preferences.getDouble(speakThresholdKey),
      ),
    );
  }

  static double _restoreSpeakThreshold(double? value) =>
      value != null && value.isFinite
      ? value.clamp(0.05, 0.95)
      : kMinSpeakScore;

  SpeechSpeed get speechSpeed => _speechSpeed;

  Future<void> setSpeechSpeed(SpeechSpeed next) async {
    if (next == _speechSpeed) return;
    _speechSpeed = next;
    notifyListeners();
    // The change remains useful for this session if storage ever fails.
    await _preferences?.setDouble(speechRateKey, next.rate);
  }
}
