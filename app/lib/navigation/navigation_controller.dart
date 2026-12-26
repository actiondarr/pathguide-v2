import 'dart:async';

import 'package:flutter/foundation.dart';

import '../outdoor_routes/outdoor_recorder.dart';
import '../outdoor_routes/outdoor_track.dart';
import '../l10n/navigation_text.dart';
import '../l10n/app_language.dart';
import '../settings/app_settings.dart';

import 'navigation_models.dart';
import 'navigation_services.dart';
import 'route_progress.dart';

class NavigationController extends ChangeNotifier {
  NavigationController({
    required this.searchService,
    required this.routeService,
    required this.location,
    required this.store,
    required this.clock,
    this.rules = const NavigationRules(),
    DateTime Function()? wallClock,
  }) : wallClock = wallClock ?? DateTime.now;
  final PlaceSearchService searchService;
  final WalkingRouteService routeService;
  final LocationService location;
  final DestinationStore store;
  final Duration Function() clock;
  final DateTime Function() wallClock;

  // A private recording is strictly voluntary and in memory. This uses the
  // navigation subscription (never a second location stream or planned line).
  OutdoorRecorder? _familiar;
  DateTime? _familiarConsent;
  Duration? _familiarStart;
  OutdoorRecorder? get familiarRecorder => _familiar;

  bool startFamiliar() {
    if (!walkingTask || session == null || _familiar != null) return false;
    _familiarConsent = wallClock().toUtc();
    _familiarStart = clock();
    _familiar = OutdoorRecorder();
    _changed();
    return true;
  }

  void _observeFamiliar(LocationFix value) {
    final recorder = _familiar;
    final consent = _familiarConsent;
    final started = _familiarStart;
    final sample = value.sampledAt;
    if (recorder == null || consent == null || started == null) return;
    if (sample == null) {
      recorder.unavailable(permission: false);
      return;
    }
    // Never reuse the preview/starting fix or a queued pre-consent sample.
    if (!sample.isAfter(consent) || value.receivedAt < started) return;
    recorder.fix(value, clock(), wallClock().toUtc());
  }

  OutdoorTrack? takeFamiliarForReview() {
    final recorder = _familiar;
    if (recorder == null) return null;
    final track = recorder.finish(clock());
    _clearFamiliar();
    _changed();
    return track;
  }

  void _clearFamiliar() {
    _familiar = null;
    _familiarConsent = null;
    _familiarStart = null;
  }

  void discardFamiliar() {
    _clearFamiliar();
    _changed();
  }

  final NavigationRules rules;
  bool detailedGuidance = true;
  NavigationState state = NavigationState.idle;
  String message = '搜尋香港目的地，或選取此手機收藏。';
  String _lastQuery = '';
  List<Place> results = [];
  List<SavedDestination> favorites = [], recent = [];
  Place? destination;
  WalkingRoute? route;
  List<WalkingRoute> routeCandidates = const [];
  bool _mustMatchPreview = false;
  NavigationSession? session;
  RouteProgress? progress;
  LocationFix? fix;
  LocationFix? _previousWalkingFix, _lastWalkingFix;

  /// Accepted fixes from this continuous walking session only. The UI rechecks
  /// both their age and the specific recorded gate before offering a transfer.
  List<LocationFix> get entranceFixes => [
    ?_previousWalkingFix,
    ?_lastWalkingFix,
  ];
  void _resetEntranceFixes() {
    _previousWalkingFix = null;
    _lastWalkingFix = null;
  }

  String? announcement;
  int announcementId = 0, _generation = 0;
  bool _disposed = false, _background = false, _started = false;
  int? _calculationGeneration;
  bool get _calculating => _calculationGeneration != null;
  Future<void>? _shutdown;
  Duration? _lastRecalculation;
  StreamSubscription<LocationFix>? _subscription;
  Timer? _staleTimer;
  bool get hasTask =>
      destination != null && (_started || state == NavigationState.paused);
  // A trip may be waiting for GPS, recalculating or awaiting a retry.
  // None of these conditions releases a healthy detector.
  bool get walkingTask =>
      _started &&
      !_background &&
      !_disposed &&
      destination != null &&
      state != NavigationState.paused;
  bool get hasDirection =>
      (state == NavigationState.navigating ||
          state == NavigationState.nearby) &&
      fix?.usable(clock(), rules) == true;
  bool get active =>
      session != null &&
      state != NavigationState.paused &&
      state != NavigationState.failed;
  bool get busy => [
    NavigationState.searching,
    NavigationState.locating,
    NavigationState.calculating,
    NavigationState.rerouting,
  ].contains(state);
  String get locationStatus => locationStatusFor(AppLanguage.chinese);
  String locationStatusFor(AppLanguage language) {
    if (state == NavigationState.paused || state == NavigationState.failed) {
      return appText('定位已停止。', language);
    }
    if (state == NavigationState.locating) {
      return appText('正在取得精確定位。', language);
    }
    final current = fix;
    if (current == null || !current.usable(clock(), rules)) {
      return language == AppLanguage.english
          ? 'There is no reliable current position. Directions are paused. Wait for a new fix, or use Help.'
          : '未有可靠嘅目前位置，方向已暫停。請等新定位，或者使用求助。';
    }
    if (state == NavigationState.locationPoor) {
      return language == AppLanguage.english
          ? 'GPS uncertainty is about ${current.accuracy.round()} metres, not the distance to your destination. Directions are paused until new positions match your route. You can also use Help.'
          : '定位誤差約 ${current.accuracy.round()} 米，唔係距離目的地。方向已暫停。新定位符合路線後會繼續，你亦可以使用求助。';
    }
    return navigationAccuracyText(current.accuracy.round(), language);
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _say(String text) {
    announcement = text;
    announcementId++;
  }

  void _error(Object e) {
    message = e is NavigationFailure ? e.message : '未能完成導航操作，請重試。';
    _say(message);
  }

  bool _valid(int generation) =>
      !_disposed && !_background && generation == _generation;
  Future<void> initialize() async {
    try {
      final data = await store.load();
      if (_disposed) return;
      favorites = data.favorites;
      recent = data.recent;
    } catch (e) {
      if (!_disposed) _error(e);
    }
    _changed();
  }

  void _setDestination(Place? place) {
    if (!identical(destination, place)) _clearFamiliar();
    destination = place;
    _resetEntranceFixes();
    route = null;
    routeCandidates = const [];
    _mustMatchPreview = false;
    progress = null;
    session = null;
  }

  Future<void> rejectDestinationInput(String explanation) async {
    if (hasTask) return;
    ++_generation;
    _calculationGeneration = null;
    _setDestination(null);
    results = [];
    state = NavigationState.idle;
    message = explanation;
    _say(message);
    _changed();
    try {
      await Future.wait([
        routeService.cancelRoute(),
        searchService.cancelSearch(),
      ]);
    } catch (_) {
      // Unsupported or stale requests cannot restore an old preview.
    }
  }

  Future<void> search(String text, {Future<int>? localMatches}) async {
    final query = text.trim();
    if (query.isEmpty || hasTask) return;
    _lastQuery = query;
    final generation = ++_generation;
    _calculationGeneration = null;
    _setDestination(null);
    state = NavigationState.searching;
    results = [];
    message = '正在搜尋目的地。';
    _changed();
    try {
      await routeService.cancelRoute();
      await searchService.cancelSearch();
      if (!_valid(generation)) return;
      final found = await searchService.search(query);
      final count = found.length + (await localMatches ?? 0);
      if (!_valid(generation)) return;
      results = found;
      state = NavigationState.idle;
      message = count == 0 ? '找不到目的地，請修改名稱或地址。' : '找到 $count 個地點，請核對名稱及地址。';
      _say(message);
    } catch (e) {
      final local = await localMatches ?? 0;
      if (_valid(generation)) {
        if (local > 0) {
          state = NavigationState.idle;
          message = '找到 $local 個地點，請核對名稱及地址。';
          _say(message);
        } else {
          state = NavigationState.failed;
          _error(e);
        }
      }
    }
    _changed();
  }

  Future<void> selectSaved(SavedDestination saved) async {
    if (busy || active) return;
    _lastQuery = saved.label;
    final generation = ++_generation;
    state = NavigationState.locating;
    _changed();
    try {
      final place = await searchService.resolve(saved);
      if (_valid(generation)) await select(place);
    } catch (e) {
      if (_valid(generation)) {
        state = NavigationState.failed;
        _error(e);
        _changed();
      }
    }
  }

  Future<void> select(Place place) async {
    if (active) return;
    _lastRecalculation = null;
    _started = false;
    _setDestination(place);
    results = [];
    await _calculate(false);
  }

  Future<void> retryPreview() async {
    if (hasTask || busy) return;
    route = null;
    routeCandidates = const [];
    _mustMatchPreview = false;
    progress = null;
    await _calculate(false);
  }

  bool _linked(Place place) =>
      place.id.startsWith('mall/') || place.id.startsWith('entrance/');

  bool _validRouteFor(WalkingRoute candidate, Place place) =>
      candidate.provider == place.provider &&
      candidate.polyline.length >= 2 &&
      candidate.polyline.every((p) => p.valid) &&
      candidate.steps.isNotEmpty &&
      candidate.steps.every((s) => s.polyline.every((p) => p.valid)) &&
      candidate.distance.isFinite &&
      candidate.distance > 0 &&
      candidate.duration.isFinite &&
      candidate.duration >= 0 &&
      (!_linked(place) ||
          candidate.polyline.last.distanceTo(place.coordinate) <=
              rules.linkedEntranceRadius) &&
      (!place.id.startsWith('coordinate/') ||
          candidate.polyline.last.distanceTo(place.coordinate) <=
              rules.arrivalRadius) &&
      (!place.id.startsWith('coordinate/gap/') ||
          candidate.polyline.last.distanceTo(place.coordinate) <=
              rules.linkedEntranceRadius);

  // Route IDs are provider-query-local. Compare reviewed geometry and
  // instructions conservatively, not response order or an old UUID.
  bool _sameRoute(WalkingRoute reviewed, WalkingRoute fresh) {
    bool samePoints(List<Coordinate> a, List<Coordinate> b) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i].distanceTo(b[i]) > 2) return false;
      }
      return true;
    }

    bool sameText(List<String> a, List<String> b) => listEquals(a, b);
    if (reviewed.provider != fresh.provider ||
        !samePoints(reviewed.polyline, fresh.polyline) ||
        !sameText(reviewed.notices, fresh.notices) ||
        reviewed.steps.length != fresh.steps.length) {
      return false;
    }
    for (var i = 0; i < reviewed.steps.length; i++) {
      final a = reviewed.steps[i], b = fresh.steps[i];
      if (a.instructions != b.instructions ||
          a.notice != b.notice ||
          a.maneuver != b.maneuver ||
          !samePoints(a.polyline, b.polyline)) {
        return false;
      }
    }
    return true;
  }

  Future<List<WalkingRoute>> _candidateRoutes(
    Coordinate origin,
    Place place, {
    required bool alternatives,
  }) async {
    final service = routeService;
    final candidates = alternatives && service is AlternativeWalkingRouteService
        ? await (service as AlternativeWalkingRouteService)
              .calculateAlternatives(origin, place)
        : [await service.calculate(origin, place)];
    final accepted = <WalkingRoute>[];
    for (final candidate in candidates) {
      if (_validRouteFor(candidate, place) &&
          !accepted.any(
            (previous) =>
                previous.id == candidate.id || _sameRoute(previous, candidate),
          )) {
        accepted.add(candidate);
      }
    }
    if (accepted.isEmpty) {
      if (candidates.isNotEmpty &&
          candidates.every((r) => r.provider != place.provider)) {
        throw const NavigationFailure('invalid_data', '路線來源不符，請重新搜尋。');
      }
      if (_linked(place)) {
        throw const NavigationFailure('invalid_data', '步行路線未能到達已錄入口，請重新搜尋。');
      }
      throw const NavigationFailure('no_route', '未取得完整步行路線，請重試。');
    }
    return List.unmodifiable(accepted);
  }

  void _useRoute(WalkingRoute selected, Place place) {
    _resetEntranceFixes();
    route = selected;
    progress = RouteProgress(
      selected,
      place.coordinate,
      rules: rules,
      linkedEntrance: _linked(place),
    );
  }

  void selectRouteCandidate(int index) {
    final place = destination;
    if (state != NavigationState.preview ||
        hasTask ||
        place == null ||
        index < 0 ||
        index >= routeCandidates.length) {
      return;
    }
    _useRoute(routeCandidates[index], place);
    message = '請核對目的地、地址及路線，再開始導航。';
    _changed();
  }

  Future<void> _calculate(bool begin) async {
    final place = destination;
    if (place == null || _calculating || _disposed || _background) return;
    // Every reviewed preview (including a single candidate) remains binding
    // until the first successful start. A retry or background pause must not
    // turn a reviewed route into an unreviewed automatic route choice.
    // An already-started walk can still recalculate after a deviation.
    final reviewed = begin && _mustMatchPreview ? route : null;
    final generation = ++_generation;
    _calculationGeneration = generation;
    state = NavigationState.locating;
    message = '正在取得目前位置。';
    _changed();
    try {
      await _shutdown;
      if (!_valid(generation)) return;
      final current = await location.current();
      if (!_valid(generation)) return;
      if (!current.usable(clock(), rules)) {
        throw const NavigationFailure(
          'location_poor',
          '定位暫時不足，請到較開揚位置重試，並開啟精確定位。',
        );
      }
      fix = current;
      state = NavigationState.calculating;
      message = '正在計算步行路線。';
      _changed();
      final candidates = await _candidateRoutes(
        current.coordinate,
        place,
        alternatives: !begin || reviewed != null,
      );
      if (!_valid(generation)) return;
      routeCandidates = candidates;
      if (!begin) _mustMatchPreview = true;
      var found = candidates.first;
      if (reviewed != null) {
        final matches = candidates
            .where((candidate) => _sameRoute(reviewed, candidate))
            .toList();
        if (matches.length != 1) {
          _useRoute(found, place);
          _started = false;
          _mustMatchPreview = true;
          state = NavigationState.preview;
          message = '路線已更新，請重新核對再開始。';
          _say(message);
          return;
        }
        found = matches.single;
      }
      _useRoute(found, place);
      if (begin) {
        final latest = await location.current();
        if (!_valid(generation)) return;
        if (!latest.usable(clock(), rules)) {
          throw const NavigationFailure('location_poor', '定位暫時不足，請重新定位後開始。');
        }
        if (latest.coordinate.distanceTo(current.coordinate) > 30) {
          throw const NavigationFailure('origin_changed', '計算期間起點已改變，請重新取得路線。');
        }
        fix = latest;
        session = NavigationSession(
          id: generation,
          destination: place,
          route: found,
        );
        state = NavigationState.navigating;
        message = '導航中。';
        _say(progress!.instruction);
        await _listen(generation);
        if (!_valid(generation)) return;
        _mustMatchPreview = false;
        // A saved gate by itself is not the final shop. Do not replay it as
        // an ordinary destination without verified local graph context.
        if (place.id.startsWith('mall/') || place.id.startsWith('entrance/')) {
          return;
        }
        recent.removeWhere((p) => p.matchesPlace(place));
        recent.insert(
          0,
          SavedDestination.fromPlace(
            place,
            place.provider == MapProvider.google
                ? (_lastQuery.isEmpty ? '最近目的地' : _lastQuery)
                : place.name,
          ),
        );
        recent = recent.take(10).toList();
        unawaited(_persist());
      } else {
        state = NavigationState.preview;
        message = '請核對目的地、地址及路線，再開始導航。';
        _say(message);
      }
    } catch (e) {
      if (_valid(generation)) {
        session = null;
        state = NavigationState.failed;
        _error(e);
        await _stopLocation();
      }
    } finally {
      if (_calculationGeneration == generation) _calculationGeneration = null;
      _changed();
    }
  }

  // Always recalculate from a new fix: preview origins and paused sessions can move.
  Future<void> start() {
    if (destination == null || _calculating || _background || _disposed) {
      return Future<void>.value();
    }
    if (state == NavigationState.locationPoor) {
      session = null;
      _shutdown = _stopLocation();
    }
    _started = true;
    return _calculate(true);
  }

  Future<void> _listen(int generation) async {
    await _subscription?.cancel();
    _subscription = location.updates.listen(
      (value) {
        if (!_valid(generation) || session?.id != generation) {
          return;
        }
        if (fix != null && !fix!.usable(clock(), rules)) {
          _resetEntranceFixes();
          progress?.resetEvidence();
        }
        fix = value;
        _observeFamiliar(value);
        _update(value);
      },
      onError: (Object e) {
        if (_valid(generation)) {
          _familiar?.unavailable(permission: false);
          fix = null;
          _resetEntranceFixes();
          state = NavigationState.locationPoor;
          _error(e);
          progress?.resetEvidence();
          _changed();
        }
      },
      onDone: () {
        if (!_valid(generation)) return;
        _familiar?.unavailable(permission: false);
        fix = null;
        _poor();
      },
    );
    await location.start();
    if (!_valid(generation)) {
      await _stopLocation();
      return;
    }
    await location.keepAwake(true);
    if (!_valid(generation)) {
      await location.keepAwake(false);
      return;
    }
    _staleTimer?.cancel();
    _staleTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_valid(generation)) return;
      _familiar?.tick(clock());
      if (fix != null && !fix!.usable(clock(), rules)) {
        _poor();
      }
    });
  }

  void _poor({bool resetEvidence = true}) {
    _resetEntranceFixes();
    if (resetEvidence) progress?.resetEvidence();
    if (state != NavigationState.locationPoor) {
      state = NavigationState.locationPoor;
      message = '定位暫時不足，無法提供下一步。';
      _say(message);
      _changed();
    }
  }

  void _update(LocationFix value) {
    // The first fix can arrive during location.start(), before _calculate returns.
    if (state != NavigationState.navigating &&
        state != NavigationState.nearby &&
        state != NavigationState.locationPoor) {
      return;
    }
    if (!value.usable(clock(), rules)) {
      _poor();
      return;
    }
    final update = progress!.update(value, clock());
    if (update.deviated) {
      unawaited(_reroute());
      return;
    }
    if (update.uncertain) {
      _poor(resetEvidence: false);
      return;
    }
    _previousWalkingFix = _lastWalkingFix;
    _lastWalkingFix = value;
    final wasNearby = state == NavigationState.nearby;
    final recovering = state == NavigationState.locationPoor;
    state = update.nearby ? NavigationState.nearby : NavigationState.navigating;
    message = update.nearby ? '已接近目的地，請確認入口。' : '導航中。';
    if (wasNearby && !update.nearby) {
      _poor();
      return;
    }
    if (!wasNearby && update.message != null) {
      _say(update.message!);
    } else if (recovering) {
      _say('已恢復路線指示。${nextInstruction()}');
    }
    _changed();
  }

  Future<void> _reroute() async {
    if (_lastRecalculation != null &&
        clock() - _lastRecalculation! < rules.recalculateCooldown) {
      _poor(resetEvidence: false);
      return;
    }
    _lastRecalculation = clock();
    final generation = ++_generation;
    state = NavigationState.rerouting;
    _say('可能已偏離路線，正在重新計算。');
    _changed();
    session = null;
    _shutdown = _stopLocation();
    await _shutdown;
    if (!_valid(generation)) return;
    await _calculate(true);
  }

  bool get canConfirmEntrance =>
      state == NavigationState.nearby &&
      session != null &&
      fix?.usable(clock(), rules) == true;

  String nextInstruction({AppLanguage language = AppLanguage.chinese}) {
    if (!hasDirection) {
      return appText('暫時沒有有效的下一步指示，請繼續定位或重試。', language);
    }
    if (state == NavigationState.nearby) {
      return appText('已接近目的地，請確認入口。確認入口後可結束導航。', language);
    }
    final p = progress!;
    if (p.turnPromptFor(language) case final turn?) return turn;
    return navigationNextText(
      p.instruction,
      p.nextDistance.round(),
      p.remaining.round(),
      detailed: detailedGuidance,
      language: language,
    );
  }

  Future<String> currentPosition() async {
    final generation = _generation;
    final current = fix;
    if (current == null || !current.usable(clock(), rules)) {
      return '定位暫時不足，無法確認目前位置。';
    }
    String? address;
    try {
      address = await location
          .address(current.coordinate)
          .timeout(const Duration(seconds: 5), onTimeout: () => null);
    } catch (_) {
      /* Position remains useful without geocoding. */
    }
    if (!_valid(generation) ||
        state == NavigationState.paused ||
        state == NavigationState.failed ||
        fix == null ||
        !current.usable(clock(), rules)) {
      return '定位已變更或導航已暫停，請重新查詢目前位置。';
    }
    return '${address == null || address.trim().isEmpty ? '已取得目前位置' : address}。定位誤差約 ${current.accuracy.round()} 米。${progress == null || state == NavigationState.locationPoor || !detailedGuidance ? '' : '路線剩餘約 ${progress!.remaining.round()} 米。'}';
  }

  Future<void> pause({bool background = false}) async {
    _resetEntranceFixes();
    ++_generation;
    _background = background;
    _calculationGeneration = null;
    final hadTask = destination != null;
    if (hadTask) {
      state = NavigationState.paused;
      message = background ? '已切到背景，導航已暫停。返回後請按繼續導航。' : '導航已暫停。';
    } else {
      state = NavigationState.idle;
      message = '搜尋已取消，可重新輸入目的地。';
    }
    announcement = null;
    announcementId++;
    _shutdown = Future.wait([
      _stopLocation(),
      routeService.cancelRoute(),
      searchService.cancelSearch(),
    ]).then((_) {});
    _changed();
    await _shutdown;
    _changed();
  }

  void foreground() {
    _background = false;
  }

  Future<void> end() async {
    _clearFamiliar();
    await pause();
    _setDestination(null);
    fix = null;
    _started = false;
    state = NavigationState.idle;
    message = '導航已結束。';
    _changed();
  }

  Future<void> _stopLocation() async {
    // If GPS stops for pause, background, failure or reroute, do not bridge
    // the unobserved segment. It can only be reviewed/saved as a draft.
    _familiar?.unavailable(permission: false);
    _staleTimer?.cancel();
    _staleTimer = null;
    final subscription = _subscription;
    _subscription = null;
    // Releasing hardware must not wait for an EventChannel cancellation ack.
    await Future.wait([
      if (subscription != null) subscription.cancel(),
      location.stop(),
      location.keepAwake(false),
    ]);
  }

  Future<void> favorite(String label) async {
    final place = destination;
    if (place == null || label.trim().isEmpty) return;
    await _saveFavorites([
      ...favorites.where((p) => !p.matchesPlace(place)),
      SavedDestination.fromPlace(place, label.trim()),
    ]);
  }

  Future<void> removeFavorite(SavedDestination p) =>
      _saveFavorites(favorites.where((v) => !v.matchesSaved(p)).toList());

  Future<void> _saveFavorites(List<SavedDestination> next) async {
    try {
      await store.save(next, recent);
      if (!_disposed) favorites = next;
    } catch (_) {
      if (!_disposed) {
        message = '地點未能儲存，請重試。';
        _say(message);
      }
    }
    _changed();
  }

  Future<void> renameFavorite(SavedDestination p, String label) async {
    if (label.trim().isEmpty) return;
    final i = favorites.indexOf(p);
    if (i < 0) return;
    favorites[i] = SavedDestination(
      provider: p.provider,
      id: p.id,
      label: label.trim(),
      savedAt: p.savedAt,
      applePlace: p.applePlace,
    );
    await _persist();
    _changed();
  }

  Future<void> clearSaved() async {
    favorites = [];
    recent = [];
    await _persist();
    _changed();
  }

  Future<void> _persist() async {
    try {
      await store.save(favorites, recent);
    } catch (_) {
      if (!_disposed) {
        message = '地點未能儲存，請重試。';
        _changed();
      }
    }
  }

  @override
  void dispose() {
    _clearFamiliar();
    _disposed = true;
    ++_generation;
    unawaited(_stopLocation());
    unawaited(routeService.cancelRoute());
    unawaited(searchService.cancelSearch());
    super.dispose();
  }
}

String destinationQuery(String transcript) => transcript
    .trim()
    .replaceFirst(RegExp(r'^(?:唔該[，,\s]*)?(?:我想去|帶我去|我要去)[，,\s]*'), '')
    .trim();
