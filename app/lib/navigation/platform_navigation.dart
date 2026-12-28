import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../menu/menu_reader.dart';
import '../platform/app_attestation.dart';
import 'navigation_models.dart';
import 'navigation_facing.dart';
import 'navigation_services.dart';

final _elapsed = Stopwatch()..start();
Duration navigationNow() => _elapsed.elapsed;

Future<bool> _configureNavigationFirebase() async {
  if (Firebase.apps.isNotEmpty) return true;
  const apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  const projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  const appId = String.fromEnvironment('FIREBASE_APP_ID');
  const sender = String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
  if ([apiKey, projectId, appId, sender].any((s) => s.isEmpty)) return false;
  try {
    await Firebase.initializeApp(
      options: const FirebaseOptions(
        apiKey: apiKey,
        projectId: projectId,
        appId: appId,
        messagingSenderId: sender,
      ),
    );
    return true;
  } catch (_) {
    return false;
  }
}

class NativeNavigationServices
    implements
        PlaceSearchService,
        WalkingRouteService,
        AlternativeWalkingRouteService,
        LocationService {
  factory NativeNavigationServices(
    MapProvider provider, {
    MethodChannel? channel,
    bool recordedTrack = false,
  }) {
    final native = channel ?? const MethodChannel('hk.pathguide/navigation');
    return provider == MapProvider.apple && !recordedTrack
        ? _OrdinaryAppleNavigationServices(native)
        : NativeNavigationServices._(provider, native, recordedTrack);
  }

  NativeNavigationServices._(this.provider, this._channel, this.recordedTrack);
  @override
  final MapProvider provider;
  final bool recordedTrack;
  final MethodChannel _channel;
  int _request = 0;
  Future<T?> _invoke<T>(
    String name, [
    Map<String, Object?> args = const {},
  ]) async {
    try {
      return await _channel.invokeMethod<T>(name, {
        'requestId': '${++_request}',
        ...args,
      });
    } on PlatformException catch (e) {
      throw NavigationFailure(e.code, e.message ?? '導航服務暫時不可用，請重試。');
    } on MissingPluginException {
      throw const NavigationFailure('unsupported', '此裝置未提供導航服務，請安裝最新手機版本。');
    }
  }

  @override
  Future<List<Place>> search(String text) async =>
      (await _invoke<List>('searchPlaces', {'query': text}) ?? [])
          .map((p) => Place.fromMap(p as Map))
          .toList();
  @override
  Future<Place> resolve(SavedDestination destination) async {
    if (destination.provider != provider) {
      throw const NavigationFailure('unsupported', '請在此平台重新搜尋目的地。');
    }
    if (provider == MapProvider.apple && destination.applePlace != null) {
      final saved = destination.applePlace!;
      final venue = saved.appleVenueId;
      if (venue == null) return saved; // Legacy map favourite: outdoor only.
      // A saved label/coordinate is not a current map identity. Reuse the
      // provider’s ordinary search, then require the exact saved identifier.
      final fresh = (await search(saved.name))
          .where((p) => p.provider == provider && p.appleVenueId == venue)
          .toList();
      if (fresh.length != 1) {
        throw const NavigationFailure('place_changed', '未能核對收藏地點，請重新搜尋目的地。');
      }
      return fresh.single;
    }
    return Place.fromMap(
      (await _invoke<Map>('resolvePlace', {'id': destination.id}))!,
    );
  }

  @override
  Future<void> cancelSearch() async {
    try {
      await _invoke<void>('cancelSearch');
    } on NavigationFailure {
      /* Cancellation is safe even before native registration. */
    }
  }

  @override
  Future<WalkingRoute> calculate(Coordinate origin, Place destination) async {
    if (provider == MapProvider.apple) {
      return WalkingRoute.fromMap(
        (await _invoke<Map>('calculateRoute', {
          'origin': origin.toMap(),
          'destination': destination.toMap(),
        }))!,
      );
    }
    if (!const bool.fromEnvironment('NAVIGATION_GOOGLE_ENABLED') ||
        !await _configureNavigationFirebase() ||
        !await activateAppAttestation()) {
      throw const NavigationFailure(
        'not_configured',
        'Android 路線服務尚未啟用，請完成 Google 及後端配置。',
      );
    }
    try {
      final response = await FirebaseFunctions.instanceFor(region: 'asia-east2')
          .httpsCallable(
            'computeWalkingRoute',
            options: HttpsCallableOptions(timeout: const Duration(seconds: 20)),
          )
          .call<dynamic>({
            'schemaVersion': 1,
            'requestId': '${++_request}',
            'origin': origin.toMap(),
            'destinationPlaceId': destination.id,
          });
      return WalkingRoute.fromMap(response.data as Map);
    } on FirebaseFunctionsException catch (e) {
      throw NavigationFailure(e.code, switch (e.code) {
        'resource-exhausted' => '路線查詢配額暫時用盡，請稍後重試。',
        'not-found' => '未找到可用的步行路線。',
        'failed-precondition' => 'Android 路線服務尚未配置。',
        _ => '未能取得路線，請檢查網絡或稍後重試。',
      });
    }
  }

  @override
  Future<List<WalkingRoute>> calculateAlternatives(
    Coordinate origin,
    Place destination,
  ) async {
    if (provider != MapProvider.apple) {
      // The Google backend has a singular route contract.
      return [await calculate(origin, destination)];
    }
    final response = await _invoke<List>('calculateRouteAlternatives', {
      'origin': origin.toMap(),
      'destination': destination.toMap(),
    });
    return [
      for (final value in response ?? []) WalkingRoute.fromMap(value as Map),
    ];
  }

  @override
  Future<void> cancelRoute() async {
    try {
      await _invoke<void>('cancelRoute');
    } on NavigationFailure {
      /* No active route request on unsupported devices. */
    }
  }

  static double? _optionalNumber(Object? value) =>
      value is num ? value.toDouble() : null;

  LocationFix _fix(Map m) => LocationFix(
    coordinate: Coordinate.fromMap(m['coordinate'] as Map),
    accuracy: (m['accuracy'] as num).toDouble(),
    receivedAt: navigationNow(),
    ageSeconds: (m['ageSeconds'] as num).toDouble(),
    course: _optionalNumber(m['course']),
    courseAccuracy: _optionalNumber(m['courseAccuracy']),
    sampledAt: m['sampledAtMillis'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            m['sampledAtMillis'] as int,
            isUtc: true,
          ),
    speed: _optionalNumber(m['speed']),
    speedAccuracy: _optionalNumber(m['speedAccuracy']),
  );
  @override
  Future<LocationFix> current() async =>
      _fix((await _invoke<Map>('currentLocation'))!);
  static const _locationEvents = EventChannel(
    'hk.pathguide/navigation/location',
  );
  static int _identity = 0;
  static String? _eventOwner;
  String? _listeningToken, _hardwareToken;

  String _allocate() => '${recordedTrack ? 'track' : 'gps'}-${++_identity}';

  @override
  Stream<LocationFix> get updates {
    if (provider != MapProvider.apple) {
      return _locationEvents.receiveBroadcastStream().map(
        (e) => _fix(e as Map),
      );
    }
    final token = _allocate();
    StreamSubscription<dynamic>? underlying;
    late StreamController<LocationFix> controller;
    void release() {
      if (_eventOwner == token) _eventOwner = null;
      if (_listeningToken == token) _listeningToken = null;
    }

    controller = StreamController<LocationFix>(
      onListen: () {
        // Flutter uses one binary handler per channel name. Never let an old
        // listener's eventual cancel clear another task's new binary handler.
        if (_eventOwner != null) {
          controller.addError(
            const NavigationFailure('busy', '另一個定位任務正在使用定位。'),
          );
          unawaited(controller.close());
          return;
        }
        _eventOwner = _listeningToken = token;
        underlying = _locationEvents
            .receiveBroadcastStream({'navigationSession': token})
            .map((event) => _fix(event as Map))
            .listen(
              controller.add,
              onError: controller.addError,
              onDone: () {
                release();
                unawaited(controller.close());
              },
            );
      },
      onCancel: () {
        // receiveBroadcastStream clears the binary handler before awaiting
        // native cancel. Native checks the same token if that cancel is late.
        final stopped = underlying?.cancel();
        release();
        return stopped;
      },
    );
    return controller.stream;
  }

  String _claimTrackingToken() {
    final listener = _listeningToken;
    if (_eventOwner != null && _eventOwner != listener) {
      throw const NavigationFailure('busy', '另一個定位任務正在使用定位。');
    }
    return _hardwareToken = listener ?? _allocate();
  }

  @override
  Future<void> start() async {
    final token = provider == MapProvider.apple ? _claimTrackingToken() : null;
    try {
      await _invoke<void>('startLocation', {
        'navigationSession': ?token,
        if (recordedTrack) 'recordedTrack': true,
      });
    } catch (_) {
      if (_hardwareToken == token) _hardwareToken = null;
      rethrow;
    }
  }

  @override
  Future<void> stop() async {
    final token = _hardwareToken;
    _hardwareToken = null;
    if (provider == MapProvider.apple && token == null) return;
    try {
      await _invoke<void>('stopLocation', {'navigationSession': ?token});
    } on NavigationFailure {
      /* Safe on unsupported platforms and disposal. */
    }
  }

  @override
  Future<String?> address(Coordinate coordinate) =>
      _invoke<String>('address', {'coordinate': coordinate.toMap()});
  @override
  Future<void> keepAwake(bool enabled) async {
    try {
      await _invoke<void>('keepAwake', {'enabled': enabled});
    } on NavigationFailure {
      /* No wake lock was acquired. */
    }
  }
}

/// The optional capability means a *real Apple acquisition timestamp* is
/// required. Do not advertise it for recording, replay or the Android service.
class _OrdinaryAppleNavigationServices extends NativeNavigationServices
    implements
        NavigationRecoveryLocationService,
        NavigationTokenizedAcquisition,
        NavigationCameraFacingService {
  _OrdinaryAppleNavigationServices(MethodChannel channel)
    : super._(MapProvider.apple, channel, false);

  static int _sessionSequence = 0;

  String? _pendingFix;
  static const _facingEvents = EventChannel('hk.pathguide/navigation/facing');
  static String? _facingEventOwner;
  void Function()? _closeFacing;

  @override
  Stream<CameraFacingReading?> watchCameraFacing(String requestId) {
    final token = _hardwareToken;
    if (token == null || requestId.isEmpty || requestId.length > 128) {
      return Stream<CameraFacingReading?>.value(null);
    }
    final owner = '$token/$requestId';
    StreamSubscription<dynamic>? underlying;
    Timer? deadline;
    int? highestSample;
    late StreamController<CameraFacingReading?> controller;
    void release() {
      if (_facingEventOwner == owner) {
        _facingEventOwner = null;
        _closeFacing = null;
      }
    }

    void stopFacing() {
      if (_facingEventOwner != owner || controller.isClosed) return;
      deadline?.cancel();
      controller.add(null);
      final subscription = underlying;
      underlying =
          null; // close the consumer even if native cancel never replies
      final cancelled = subscription?.cancel();
      release();
      if (cancelled != null) unawaited(cancelled);
      unawaited(controller.close());
    }

    controller = StreamController<CameraFacingReading?>(
      onListen: () {
        if (_facingEventOwner != null || _hardwareToken != token) {
          controller.add(null);
          unawaited(controller.close());
          return;
        }
        _facingEventOwner = owner;
        _closeFacing = stopFacing;
        // MethodChannel listen errors or a hung platform must not leave a
        // permanent owner or an apparently live bearing. Native is bounded
        // at six seconds; this second bound also covers a lost reply.
        deadline = Timer(const Duration(seconds: 7), stopFacing);
        underlying = _facingEvents
            .receiveBroadcastStream({
              'navigationSession': token,
              'requestId': requestId,
            })
            .listen(
              (dynamic event) {
                if (_facingEventOwner != owner ||
                    _hardwareToken != token ||
                    event is! Map ||
                    event['navigationSession'] != token ||
                    event['requestId'] != requestId) {
                  return;
                }
                final degrees = event['degrees'],
                    timestamp = event['sampledAtMillis'];
                if (event['valid'] != true ||
                    event['source'] != 'cameraOpticalTrueNorth' ||
                    degrees is! num ||
                    timestamp is! int ||
                    (highestSample != null && timestamp <= highestSample!)) {
                  controller.add(null);
                  return;
                }
                try {
                  final reading = CameraFacingReading(
                    requestId: requestId,
                    degrees: degrees.toDouble(),
                    sampledAt: DateTime.fromMillisecondsSinceEpoch(
                      timestamp,
                      isUtc: true,
                    ),
                    receivedAt: navigationNow(),
                  );
                  if (!reading.fresh(DateTime.now().toUtc(), navigationNow())) {
                    controller.add(null);
                    return;
                  }
                  highestSample = timestamp;
                  controller.add(reading);
                } catch (_) {
                  controller.add(null);
                }
              },
              onError: (Object _) {
                // Sensor unavailable: do not alter the location subscription.
                if (_facingEventOwner == owner) controller.add(null);
              },
              onDone: () {
                deadline?.cancel();
                underlying = null;
                release();
                unawaited(controller.close());
              },
            );
      },
      onCancel: () {
        deadline?.cancel();
        // Clear the current handler before waiting for platform acknowledgement.
        // The native handler validates the request token on late cancellation.
        final stopped = underlying?.cancel();
        release();
        return stopped;
      },
    );
    return controller.stream;
  }

  @override
  Future<LocationFix> current() async {
    if (_pendingFix != null) {
      throw const NavigationFailure('busy', '正在定位，請稍候。');
    }
    final token = 'fix-${++_sessionSequence}';
    _pendingFix = token;
    try {
      final result = await _invoke<Map>('currentLocation', {
        'fixSession': token,
      });
      if (_pendingFix != token) {
        throw const NavigationFailure('cancelled', '已停止定位。');
      }
      return _fix(result!);
    } finally {
      if (_pendingFix == token) _pendingFix = null;
    }
  }

  @override
  Future<void> setRecoveryMode(bool enabled, {bool refresh = false}) async {
    final token = _hardwareToken;
    if (token == null) return;
    await _invoke<void>('setLocationRecovery', {
      'navigationSession': token,
      'enabled': enabled,
      'refresh': refresh,
    });
  }

  @override
  Future<void> stop() async {
    _closeFacing?.call();
    final token = _hardwareToken;
    final fixToken = _pendingFix;
    _hardwareToken = null;
    _pendingFix = null;
    if (token == null && fixToken == null) return;
    try {
      await _invoke<void>('stopLocation', {
        'navigationSession': ?token,
        'fixSession': ?fixToken,
      });
    } on NavigationFailure {
      // As with other location services, stop is safe on disposal.
    }
  }
}

class AndroidSpeechInput implements SpeechInputService {
  AndroidSpeechInput() {
    _channel.setMethodCallHandler((call) async {
      final m = call.arguments as Map?;
      if (m?['requestId'] != _id) return;
      if (call.method == 'speechPartial') {
        _partial?.call(m?['text'] as String? ?? '');
      }
      if (call.method == 'speechPhase') {
        _phase?.call(MenuSpeechPhase.values.byName(m?['phase'] as String));
      }
    });
  }
  final _channel = const MethodChannel('hk.pathguide/speech');
  int _id = 0;
  static int _sequence = 0;
  void Function(String)? _partial;
  void Function(MenuSpeechPhase)? _phase;
  @override
  Future<MenuSpeechResult> listen({
    required bool allowNetwork,
    required void Function(String) onPartial,
    required void Function(MenuSpeechPhase) onPhase,
  }) async {
    _partial = onPartial;
    _phase = onPhase;
    onPhase(MenuSpeechPhase.preparing);
    try {
      return MenuSpeechResult.fromMap(
        await _channel.invokeMapMethod('listen', {
          'requestId': _id = ++_sequence,
          'allowNetwork': allowNetwork,
        }),
      );
    } on PlatformException catch (e) {
      throw MenuFailure(e.message ?? '未能收音，請用文字搜尋。', code: e.code);
    } on MissingPluginException {
      throw const MenuFailure('此裝置未提供語音輸入，請用文字搜尋。');
    }
  }

  @override
  Future<void> cancel() async {
    _id = ++_sequence;
    try {
      await _channel.invokeMethod<void>('cancel');
    } catch (_) {}
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
  }
}

class NavigationPlatform {
  NavigationPlatform({
    required this.services,
    required this.speech,
    required this.map,
  });
  final NativeNavigationServices services;
  final SpeechInputService speech;
  final Widget Function(WalkingRoute?, Place?) map;
  factory NavigationPlatform.create() {
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final provider = android ? MapProvider.google : MapProvider.apple;
    return NavigationPlatform(
      services: NativeNavigationServices(provider),
      speech: android
          ? AndroidSpeechInput()
          : MenuSpeechInput(NativeMenuReader()),
      map: (route, place) =>
          NavigationMap(provider: provider, route: route, destination: place),
    );
  }
}

class NavigationMap extends StatelessWidget {
  const NavigationMap({
    super.key,
    required this.provider,
    this.route,
    this.destination,
  });
  final MapProvider provider;
  final WalkingRoute? route;
  final Place? destination;
  @override
  Widget build(BuildContext context) {
    if (route != null && route!.provider != provider) {
      return const Text('地圖與路線來源不符。');
    }
    final params = <String, Object?>{
      'route': route?.toMap(),
      'destination': destination?.toMap(),
    };
    final map = kIsWeb
        ? const Text('請使用手機版本查看地圖。')
        : switch (defaultTargetPlatform) {
            TargetPlatform.iOS => UiKitView(
              viewType: 'hk.pathguide/navigation/map',
              creationParams: params,
              creationParamsCodec: const StandardMessageCodec(),
            ),
            TargetPlatform.android => AndroidView(
              viewType: 'hk.pathguide/navigation/map',
              creationParams: params,
              creationParamsCodec: const StandardMessageCodec(),
            ),
            _ => const Text('請使用手機版本查看地圖。'),
          };
    // Route changes recreate the view with a fresh overlay. Map gestures are optional.
    return SizedBox(
      height: 220,
      child: KeyedSubtree(
        key: ValueKey(route?.id ?? destination?.id),
        child: Semantics(
          label:
              '${provider == MapProvider.google ? 'Google Maps' : 'Apple 地圖'} 路線地圖；文字指示及操作在地圖下方。',
          child: ExcludeSemantics(child: map),
        ),
      ),
    );
  }
}
