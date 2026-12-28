import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_destination.dart';
import 'package:pathguide/mall/mall_floor_evidence.dart';
import 'package:pathguide/mall/mall_guidance_page.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/navigation/navigation_page.dart';
import 'package:pathguide/settings/app_settings.dart';
import 'package:pathguide/ui/guide_design.dart';
import 'package:pathguide/vision/pilot_frame_capabilities.dart';
import 'package:pathguide/vision/labels.dart';
import 'package:pathguide/vision/platform_vision.dart'
    show dualModelTrialEnabled;

import '../g60_p3_guided_extension_test.dart' show disk;
import '../mall_page_test.dart' show analyzeReply, photoReply;
import '../route_camera_fixture.dart';
import 'g15_capture.dart';
import 'g76_fyp_recorded_route.dart';

typedef FypScene = ({
  String? view,
  String? rival,
  int steps,
  bool stationary,
  List<String> words,
  String health,
  bool expired,
});

/// Only native observations are substituted. The map, stored feature vectors,
/// graph traversal, handoff, camera leases, UI, and speech are actual Dart
/// product paths. No MallNavigation/NavigationController success callback
/// is invoked by this role. GPS denotes a reported observation, not a
/// claim of verified physical progress.
class FypNavigationRole {
  FypNavigationRole(this.recording) : t = recording.t;
  final FypRouteRole recording;
  final WidgetTester t;
  RouteNativeFixture get native => recording.host.native;
  TestDefaultBinaryMessenger get bus => native.messenger;
  static const mapWire = MethodChannel('hk.pathguide/navigation');
  static const locationWire = MethodChannel('hk.pathguide/navigation/location');
  static const facingWire = MethodChannel('hk.pathguide/navigation/facing');
  static const tc = MethodChannel('flutter_tts');
  static const vc = MethodChannel('hk.pathguide/vision');
  static const lm = MethodChannel('hk.pathguide/route_landmark');
  static const menu = MethodChannel('hk.pathguide/menu');
  static const connectivity = MethodChannel(
    'dev.fluttercommunity.plus/connectivity',
  );
  final speech = <MethodCall>[];
  final boundaryFaults = <String>[];
  final speechNetworkPermissions = <Object?>[];
  final axAnnouncements = <String>[];
  final audible = <({String channel, String text, DateTime at})>[];
  final movementWitnesses = <String>[];
  String? currentActionIdentity;
  int outputFloor = 0;

  final providerDestinations = <String>[];
  final providerOrigins = <Coordinate>[];
  final cameraCalls = <String>[];
  final loadedModels = <Map<Object?, Object?>>[];
  final cameraReceipts = <({String? view, int seq, String sha})>[];
  final rejectedImageShas = <String>{};
  final ocrReceipts = <List<String>>[];
  final stages = <String>{};
  final samePositionHolds = <String>[];
  final permittedMoves = <String>[];
  late AppSettings settings;
  bool voiceOverEnabled = false;
  int? firstSuppressedRoutineOutputFloor;
  bool checkedFreshRoutineAfterTurn = false;
  int? lastObjectObservationMs;
  late Directory models;
  late final MallItinerary path = recording.saved.map.itinerary(
    recording.start.id,
    recording.selected.id,
  )!;
  Place get targetPlace => Place(
    provider: MapProvider.apple,
    id: 'mall/${recording.saved.map.id}/${recording.selected.id}/${recording.start.id}',
    name: recording.selected.name,
    address: FypRouteRole.mallName,
    coordinate: FypRouteRole.gate,
  );
  String get targetId => targetPlace.id;
  String get entryView => recording.start.viewId;
  String get destinationDoor => path.walkingSegments.last.endViewId;
  late final String rivalDoor = recording.saved.map
      .itinerary(recording.start.id, recording.rival.id)!
      .walkingSegments
      .last
      .endViewId;
  Uint8List feature(String view) =>
      recording.saved.media[recording.saved.views
          .singleWhere((v) => v.viewId == view)
          .featureSha]!;
  Uint8List image(String view) =>
      recording.saved.media[recording.saved.views
          .singleWhere((v) => v.viewId == view)
          .imageSha]!;
  static Coordinate point(double east, [double north = 0]) =>
      FypRouteRole.point(east, north);
  static final school = point(0, -40);
  static final cornerOne = point(55, -40);
  static final cornerTwo = point(55, 0);
  static final gate = FypRouteRole.gate;
  Coordinate reported = school;
  Coordinate physical = school;
  DateTime? lastGpsTimestamp;
  double? lastPhysicalCourse;
  bool locationSubscribed = false;
  double currentAccuracy = 3;
  int seq = 0,
      comparisons = 0,
      analyses = 0,
      requested = 0,
      steps = 0,
      axTaps = 0;
  int viewEpoch = 1, objectSeq = 0;
  FypScene? next, active;
  String? activeSha;
  int? comparedCaptureRequest;
  Map<String, Object?>? sharedObject;
  bool sceneEnabled = false;
  bool disposed = false;
  bool autoHandoffEntered = false;

  Map<String, Object> fallback({required bool loaded}) {
    if (!dualModelTrialEnabled ||
        loadedModels.isEmpty ||
        loadedModels.last['dualTrialPaths'] == null) {
      return const {};
    }
    return {
      'modelMode': 'mixed10_fallback',
      'supportedClassIds': PilotFrameCapabilities.mixed10.toList(),
      'observedClassIds': loaded
          ? <int>[]
          : PilotFrameCapabilities.mixed10.toList(),
      'modelEvidenceAgeMs': 0,
      if (!loaded) 'observedAtMs': DateTime.now().millisecondsSinceEpoch,
    };
  }

  Map<String, Object> fix(Coordinate pos, double accuracy, {double? course}) =>
      {
        'coordinate': pos.toMap(),
        'accuracy': accuracy,
        'ageSeconds': 0.0,
        'sampledAtMillis': DateTime.now().toUtc().millisecondsSinceEpoch,
        if (course != null) ...{
          'course': course,
          'courseAccuracy': 8.0,
          'speed': 2.0,
          'speedAccuracy': .15,
        },
      };

  WalkingRoute routeFrom(Coordinate origin) {
    // The external map-provider fixture gives only an outdoor route to the
    // already selected and UI-recorded gate. It does not know the indoor graph.
    final planned = [
      origin,
      if (origin.distanceTo(cornerOne) > 1) cornerOne,
      cornerTwo,
      gate,
    ];
    final distance = [
      for (var i = 1; i < planned.length; i++)
        planned[i - 1].distanceTo(planned[i]),
    ].reduce((a, b) => a + b);
    return WalkingRoute(
      provider: MapProvider.apple,
      id: 'g76-external-route-${providerOrigins.length}',
      polyline: planned,
      distance: distance,
      duration: distance / 1.4,
      steps: [
        for (var i = 0; i < planned.length - 1; i++)
          RouteStep(
            instructions: ['沿合成行人通道直行', '左轉進入有蓋通道', '右轉向合成商場入口'][i.clamp(0, 2)],
            polyline: [planned[i], planned[i + 1]],
          ),
      ],
      notices: const ['合成測試路線，非真實地址'],
    );
  }

  Future<void> setup({bool voiceOver = false}) async {
    voiceOverEnabled = voiceOver;
    settings = AppSettings.memory();
    addTearDown(settings.dispose);
    await settings.setNavigationRecognition(true);
    await settings.setObjectSpeech(true);
    models = Directory('${recording.host.root.path}/model-fixture')
      ..createSync(recursive: true);
    final exactAssets = <String, ByteData>{
      for (final ext in ['json', 'tflite'])
        'assets/models/detector.$ext': ByteData.sublistView(
          File('assets/models/detector.$ext').readAsBytesSync(),
        ),
    };
    for (final name
        in dualModelTrialEnabled
            ? ['yolo26s-pathguide', 'yolo26n-coco']
            : <String>[]) {
      for (final ext in ['json', 'tflite']) {
        final key = 'assets/models/$name.$ext';
        exactAssets[key] = ByteData.sublistView(File(key).readAsBytesSync());
      }
    }
    for (final key in [
      'assets/models/detector.json',
      'assets/models/detector.tflite',
      ...exactAssets.keys,
    ]) {
      rootBundle.evict(key);
    }
    bus.setMockMessageHandler('flutter/assets', (message) {
      final key = const StringCodec().decodeMessage(message);
      return exactAssets[key] == null
          ? bus.delegate.send('flutter/assets', message)
          : SynchronousFuture<ByteData?>(exactAssets[key]);
    });
    bus.setMockMethodCallHandler(tc, (call) async {
      speech.add(call);
      if (call.method == 'speak') {
        audible.add((
          channel: 'TTS',
          text: call.arguments.toString(),
          at: DateTime.now(),
        ));
        debugPrintSynchronously('G76-TTS ${call.arguments}');
        scheduleMicrotask(() {
          for (final event in ['speak.onStart', 'speak.onComplete']) {
            bus.handlePlatformMessage(
              tc.name,
              const StandardMethodCodec().encodeMethodCall(MethodCall(event)),
              (_) {},
            );
          }
        });
      }
      if (call.method == 'getLanguages') return ['zh-HK', 'yue-HK'];
      return 1;
    });
    bus.setMockDecodedMessageHandler(SystemChannels.accessibility, (
      event,
    ) async {
      if (event is Map && event['type'] == 'announce') {
        final words = (event['data'] as Map)['message'] as String;
        axAnnouncements.add(words);
        audible.add((channel: 'AX', text: words, at: DateTime.now()));

        debugPrintSynchronously('G76-AX-ANNOUNCE $words');
      }
      return null;
    });
    t.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(
          accessibleNavigation: voiceOver,
          supportsAnnounce: true,
        );
    bus.setMockMethodCallHandler(vc, (call) async {
      cameraCalls.add(call.method);
      if (call.method == 'loadModel') {
        loadedModels.add(Map<Object?, Object?>.from(call.arguments as Map));
      }
      if (call.method == 'setSceneObservation') {
        sceneEnabled = (call.arguments as Map)['enabled'] == true;
        return {'enabled': sceneEnabled, 'epoch': 1, 'motionAvailable': true};
      }
      return switch (call.method) {
        'startPreview' => {'started': true},
        'modelDir' => models.path,
        'loadModel' => {
          ...fallback(loaded: true),
          'loaded': true,
          'classes': 10,
          'inputSize': 640,
        },
        'status' => {'ready': true, 'sceneObservationEnabled': sceneEnabled},
        _ => null,
      };
    });
    for (final wire in [
      const MethodChannel('hk.pathguide/vision/frame'),
      const MethodChannel('hk.pathguide/vision/scene'),
      facingWire,
    ]) {
      bus.setMockMethodCallHandler(wire, (_) async => null);
    }
    bus.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (_) async => null,
    );
    bus.setMockMethodCallHandler(connectivity, (_) async => ['none']);
    bus.setMockMethodCallHandler(menu, (call) async {
      if (call.method == 'listenMenuQuery') {
        speechNetworkPermissions.add((call.arguments as Map)['allowNetwork']);
        return {'outcome': 'finalText', 'text': FypRouteRole.destination};
      }
      return null;
    });
    bus.setMockMethodCallHandler(mapWire, (call) async {
      if (call.method == 'searchPlaces') return <Object>[];
      if (call.method == 'currentLocation') {
        return fix(reported, currentAccuracy);
      }
      if (call.method == 'calculateRoute' ||
          call.method == 'calculateRouteAlternatives') {
        final args = call.arguments as Map;
        final id = (args['destination'] as Map)['id'] as String;
        if (id != targetId) {
          boundaryFaults.add('Changed destination $id, expected $targetId');
        }
        if (Coordinate.fromMap(
              (args['destination'] as Map)['coordinate'] as Map,
            ).distanceTo(gate) >=
            .05) {
          boundaryFaults.add(
            'Map provider request did not retain recorded gate',
          );
        }
        providerDestinations.add(id);
        final origin = Coordinate.fromMap(args['origin'] as Map);
        providerOrigins.add(origin);
        final external = routeFrom(origin);
        return call.method == 'calculateRouteAlternatives'
            ? [external.toMap()]
            : external.toMap();
      }
      return null;
    });
    bus.setMockMethodCallHandler(locationWire, (call) async {
      if (call.method == 'listen') locationSubscribed = true;
      if (call.method == 'cancel') locationSubscribed = false;
      return null;
    });
    native.startObjects = (args) {
      sharedObject = Map<String, Object?>.from(args);
      return {
        'loaded': true,
        'classes': 10,
        'inputSize': 640,
        if (dualModelTrialEnabled) ...{
          'modelMode': 'mixed10_fallback',
          'supportedClassIds': PilotFrameCapabilities.mixed10.toList(),
          'observedClassIds': <int>[],
        },
      };
    };
    native.changeCapture = (incoming) {
      requested++;
      final scene = next;
      if (scene == null) return {'status': 'no_frame'};
      next = null;
      active = scene;
      final data = photoReply(
        incoming,
        scene.view == null ? recording.host.grid : image(scene.view!),
        ++seq,
        steps: scene.steps,
      );
      activeSha = data['sha256'] as String;
      final header = data['header'] as Map;
      if (scene.stationary) {
        header['stationaryHostSeconds'] = 100.0 + seq - .05;
      } else {
        header.remove('stationaryHostSeconds');
      }
      header['cameraHealth'] = scene.health;
      header['viewEpoch'] = viewEpoch;
      debugPrintSynchronously(
        'G76-CAMERA-RAW seq=$seq epoch=$viewEpoch health=${scene.health} steps=${scene.steps} stationary=${scene.stationary} capturedHost=${header['capturedHostSeconds']} nativeNowHost=${header['nativeNowHostSeconds']} inputAgeMs=${scene.expired ? 2001 : header['ageMs']}',
      );
      if (scene.expired) {
        header['ageMs'] = 2001.0;
        header['capturedHostSeconds'] =
            (header['nativeNowHostSeconds'] as num).toDouble() - 2.001;
        header.remove('stationaryHostSeconds');
        rejectedImageShas.add(activeSha!);
      }
      return data;
    };
    bus.setMockMethodCallHandler(lm, (call) async {
      if (call.method == 'cancel') return null;
      final args = Map<String, Object?>.from(call.arguments as Map);
      final scene = active!;
      if (call.method == 'analyze') {
        if (args['inputSha'] != activeSha) {
          boundaryFaults.add('Analyzer received different JPEG identity');
        }
        if (rejectedImageShas.contains(activeSha)) {
          boundaryFaults.add('Expired JPEG reached analyzer');
        }
        analyses++;
        if (args['includeText'] != false) ocrReceipts.add(scene.words);
        return analyzeReply(
          args,
          scene.view == null
              ? Uint8List.fromList([255, 0, 2])
              : feature(scene.view!),
          text: scene.words,
        );
      }
      if (call.method != 'compare') {
        boundaryFaults.add('Unexpected landmark call ${call.method}');
      }
      final query = args['query'] as Uint8List;
      if (!listEquals(
        query,
        scene.view == null
            ? Uint8List.fromList([255, 0, 2])
            : feature(scene.view!),
      )) {
        boundaryFaults.add(
          'Comparison did not contain the feature belonging to the actually captured view',
        );
      }
      if (rejectedImageShas.contains(activeSha)) {
        boundaryFaults.add('Expired JPEG reached compare');
      }
      comparisons++;
      comparedCaptureRequest = requested;
      cameraReceipts.add((view: scene.view, seq: seq, sha: activeSha!));
      return {
        ...args,
        'status': 'ok',
        'distances': [
          for (final v in (args['references'] as List).cast<Uint8List>())
            listEquals(v, query) && scene.view != null
                ? 2.0
                : scene.rival != null && listEquals(v, feature(scene.rival!))
                ? 3.0
                : 20.0,
        ],
      };
    });
    addTearDown(() {
      bus.setMockMethodCallHandler(SystemChannels.platform_views, null);
      bus.setMockMessageHandler('flutter/assets', null);
      bus.setMockDecodedMessageHandler(SystemChannels.accessibility, null);
      for (final ch in [
        tc,
        vc,
        menu,
        mapWire,
        lm,
        locationWire,
        facingWire,
        connectivity,
        const MethodChannel('hk.pathguide/vision/frame'),
        const MethodChannel('hk.pathguide/vision/scene'),
      ]) {
        bus.setMockMethodCallHandler(ch, null);
      }
      t.platformDispatcher.clearAccessibilityFeaturesTestValue();
    });
    await recording.mountShell(settings);
  }

  Future<void> pumpUntil(
    bool Function() condition, {
    Duration budget = const Duration(seconds: 8),
    String reason = 'UI operation',
  }) async {
    final elapsed = Stopwatch()..start();
    while (!condition() && elapsed.elapsed < budget) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(condition(), isTrue, reason: '$reason: ${visible()}');
  }

  String visible() => find
      .byType(Text)
      .evaluate()
      .map((e) => (e.widget as Text).data)
      .whereType<String>()
      .join(' | ');
  GuideStatus? card({required bool indoor}) {
    final page = indoor
        ? find.byType(MallGuidancePage)
        : find.byType(NavigationPage);
    final f = find.descendant(
      of: page,
      matching: find.byWidgetPredicate(
        (w) => w is GuideStatus && w.navigationCard,
      ),
    );
    if (f.evaluate().length != 1) return null;
    return t.widget<GuideStatus>(f);
  }

  String instruction({required bool indoor}) {
    final c = card(indoor: indoor);
    expect(
      c,
      isNotNull,
      reason: 'Current foreground guidance card: ${visible()}',
    );
    return c!.semanticMessage ?? c.message;
  }

  bool has(String value) => find.text(value).evaluate().isNotEmpty;
  bool pendingStop(String message) => [
    '請停低',
    '請企定',
    '保持原位',
    '保持原地',
    '等候重新',
    '方向提示已停',
    '方向提示已暫停',
    '步行提示已停',
    '暫停方向',
    '方向已停',
    '未確認行走方向',
    '未能確認行走方向',
    '定位暫時不足',
    'Stop.',
    'Stand still',
    'Directions paused',
  ].any(message.contains);
  bool walkingText(String message) => [
    '直行',
    '繼續行',
    '繼續前進',
    '向前行',
    '沿行人路向前',
    '沿通道向前',
    '前行',
    '喺呢度左轉',
    '喺呢度右轉',
    '沿目前路線前進',
    '準備左轉',
    '準備右轉',
  ].any(message.contains);
  bool assistedText(String message) =>
      message.contains('同行者先核對現場安全') &&
      message.contains('安全先由佢帶你行') &&
      message.contains('App未提供任何行走方向');

  /// No internal navigation state or mere button existence can authorize
  /// movement: classify only the current actually spoken user action.
  String? action(String message) {
    if (assistedText(message)) return 'assisted';
    if (pendingStop(message)) return 'hold';
    final left = message.contains('左轉'), right = message.contains('右轉');
    if (left || right) {
      final distance = RegExp(r'(?:約|大約)\s*(\d+)\s*米後').firstMatch(message);
      final remaining = distance == null
          ? null
          : int.tryParse(distance.group(1)!);
      // A nonzero next-turn distance is only preparation. An explicit
      // zero metre current turn without "prepare" is a turn at this position.
      final preparing =
          message.contains('準備') ||
          message.contains('前面') ||
          (remaining != null && remaining > 0);
      return '${preparing ? "prepare-" : ""}${left ? "left" : "right"}';
    }
    if (walkingText(message)) return 'straight';
    return null;
  }

  String identityFor(String cue) {
    final act = action(cue) ?? 'unknown';
    if (act == 'left' || act == 'right' || act.startsWith('prepare-')) {
      final named = recording.saved.map.nodes.values.where(
        (n) => cue.contains(n.name),
      );
      if (named.isNotEmpty) return '$act@${named.first.name}';
    }
    return act;
  }

  void updateCue({required bool indoor, int? since}) {
    final c = card(indoor: indoor);
    final next = identityFor(c == null ? '' : c.semanticMessage ?? c.message);
    if (currentActionIdentity != next) {
      currentActionIdentity = next;
      // A different direction or a stop revokes all older utterances. A
      // same-direction unrevoked straight passage may reuse its witness.
      outputFloor = since ?? audible.length;
    }
  }

  bool heardAssistedPermission() =>
      action(
        audible
                .skip(outputFloor)
                .where((w) => action(w.text) != null)
                .lastOrNull
                ?.text ??
            '',
      ) ==
      'assisted';
  bool screenPermitsOutdoor(String cue) {
    final kind = action(cue);
    return kind != null && kind != 'hold';
  }

  ({String channel, String text, DateTime at})? matchingWitness(String cue) {
    final kind = action(cue);
    if (kind == null || kind == 'hold') return null;
    final latest = audible
        .skip(outputFloor)
        .where((w) => action(w.text) != null)
        .lastOrNull;
    if (latest == null || action(latest.text) != kind) return null;
    if (kind == 'assisted' && !assistedText(latest.text)) return null;
    return latest;
  }

  Future<void> requireAudibleMovement({
    required bool indoor,
    String? claimedTurn,
  }) async {
    updateCue(indoor: indoor);
    var cue = instruction(indoor: indoor);
    final wanted = action(cue);
    expect(wanted, isNotNull, reason: 'No walking action in live status $cue');
    expect(wanted, isNot('hold'), reason: 'App requires stop: $cue');
    if (indoor) {
      expect(
        wanted,
        isNot('assisted'),
        reason: 'Indoor requires recorded walking cue',
      );
    }
    if (claimedTurn != null && wanted != 'assisted') {
      expect(
        wanted,
        claimedTurn,
        reason: 'Physical turn needs its current action, not a preview',
      );
    }
    var witness = matchingWitness(cue);
    if (witness == null) {
      final replay = find.bySemanticsLabel(
        wanted == 'assisted' ? '重聽目前狀態' : '重聽下一步',
      );
      expect(
        replay,
        findsOneWidget,
        reason:
            'Current voice instruction must be recoverable via actual replay',
      );
      outputFloor = audible.length;
      await activate(replay);
      await pumpUntil(
        () => matchingWitness(cue) != null,
        budget: const Duration(seconds: 3),
        reason: 'Replay must submit current action to TTS or AX',
      );
      updateCue(indoor: indoor);
      cue = instruction(indoor: indoor);
      expect(
        action(cue),
        wanted,
        reason: 'Do not move if cue changed during replay',
      );
      witness = matchingWitness(cue);
    }
    expect(
      witness,
      isNotNull,
      reason: 'No current spoken or accessibility-announced walking cue',
    );
    movementWitnesses.add(
      '${witness!.channel} ${witness.at.toIso8601String()} ${witness.text} => $cue',
    );
    debugPrintSynchronously('G76-MOVE-WITNESS ${movementWitnesses.last}');
  }

  Future<void> activate(Finder f) async {
    await pumpUntil(() => f.evaluate().isNotEmpty, reason: 'AX target $f');
    await t.ensureVisible(f.first);
    await t.pump(const Duration(milliseconds: 350));
    final target = t.getSemantics(f.first);
    final data = target.getSemanticsData();
    expect(
      t.semantics.simulatedAccessibilityTraversal().any(
        (n) => n.id == target.id,
      ),
      isTrue,
    );
    expect(
      data.hasAction(ui.SemanticsAction.tap),
      isTrue,
      reason: 'AX actual action ${data.label}',
    );
    expect(data.label.isNotEmpty || data.tooltip.isNotEmpty, isTrue);
    t.semantics.tap(find.semantics.byPredicate((n) => n.id == target.id));
    axTaps++;
    debugPrintSynchronously('G76-AX-TAP ${data.label} | ${data.tooltip}');
    await t.pump(const Duration(milliseconds: 400));
  }

  Future<void> label(String text) async {
    final literal = find.text(text);
    final semantic = find.bySemanticsLabel(text);
    await pumpUntil(
      () => literal.evaluate().isNotEmpty || semantic.evaluate().isNotEmpty,
      reason: 'Accessible label $text',
    );
    await activate(literal.evaluate().isNotEmpty ? literal : semantic);
  }

  Future<void> checkpoint(String key) async {
    expect(t.takeException(), isNull);
    expect(
      boundaryFaults,
      isEmpty,
      reason: 'Actual MethodChannel contract violations',
    );
    stages.add(key);
    final current = card(
      indoor: find.byType(MallGuidancePage).evaluate().isNotEmpty,
    );
    if (current != null) {
      final wanted = current.semanticMessage ?? current.message;
      final labels = t.semantics
          .simulatedAccessibilityTraversal()
          .map((n) => n.getSemanticsData().label)
          .toList();
      expect(
        labels.any((l) => l.contains(wanted)),
        isTrue,
        reason: 'D15 current full direction/status must be available to accessibility traversal',
      );
    }
    await captureG15(
      t,
      'g76-b-${recording.compact ? "compact" : "normal"}-$key',
    );
    for (final n in t.semantics.simulatedAccessibilityTraversal()) {
      final d = n.getSemanticsData();
      if (d.label.isNotEmpty || d.tooltip.isNotEmpty) {
        debugPrintSynchronously('G76-AX $key ${d.label} | ${d.tooltip}');
      }
    }
    debugPrintSynchronously(
      'G76-B-CHECK $key steps=$steps compare=$comparisons ${visible()}',
    );
  }

  Future<void> noDirection(String expected, {required bool indoor}) async {
    final cue = card(indoor: indoor) == null
        ? visible()
        : instruction(indoor: indoor);
    expect(
      pendingStop(cue) || !walkingText(cue),
      isTrue,
      reason: 'Unsafe current direction at $expected: $cue',
    );
    expect(find.bySemanticsLabel('重聽下一步'), findsNothing);
    final before = steps;
    await checkpoint(expected);
    expect(steps, before);
  }

  Future<void> openSearch({bool indoor = false}) async {
    await label('路線導航');
    if (has('開始前')) await label('開始');
    await label(indoor ? '商場導航' : '搜尋目的地');
    if (!indoor && has('講出目的地')) {
      await label('講出目的地');
    } else {
      final inputs = find.byType(TextField);
      await pumpUntil(
        () => inputs.evaluate().isNotEmpty,
        reason: 'Actual search field',
      );
      final input = inputs.first;
      // A synthetic accessibility keyboard enters the query; no direct
      // search method is called and no destination is preseeded.
      await t.enterText(input, FypRouteRole.destination);
      await t.testTextInput.receiveAction(TextInputAction.search);
    }
    if (!indoor && speechNetworkPermissions.isNotEmpty) {
      expect(speechNetworkPermissions, everyElement(false));
    }
    final shopLabel = MallDestination(
      recording.saved,
      recording.selected,
    ).label;
    await pumpUntil(() => has(shopLabel), reason: 'Same saved shop search');
    await checkpoint(
      indoor
          ? 'indoor-search-same-saved-shop'
          : 'D20-new-app-search-same-saved-shop',
    );
    await label(shopLabel);
  }

  Future<void> gps(
    Coordinate pos, {
    double accuracy = 3,
    double? course,
    bool physicalMove = false,
  }) async {
    if (physicalMove) {
      final cue = instruction(indoor: false);
      expect(
        screenPermitsOutdoor(cue),
        isTrue,
        reason:
            'D14 refuses physical walk when app has not authorized it: $cue',
      );
      expect(course, isNotNull);
      expect(pos.distanceTo(physical), greaterThan(.05));
      String? claimedTurn;
      if (lastPhysicalCourse != null) {
        final change = (course! - lastPhysicalCourse! + 540) % 360 - 180;
        if (change.abs() > 45 && !assistedText(cue)) {
          claimedTurn = change < 0 ? 'left' : 'right';
        }
      }
      await requireAudibleMovement(indoor: false, claimedTurn: claimedTurn);
      if (assistedText(cue)) {
        debugPrintSynchronously(
          'G76-COMPANION-ASSIST external safe-passage check; app cue=$cue',
        );
      }
      permittedMoves.add('GPS $cue');
    } else {
      expect(
        course,
        isNull,
        reason: 'A stopped person cannot supply motion course',
      );
    }
    final metres = pos.distanceTo(reported);
    final previous = lastGpsTimestamp;
    final interval = Duration(milliseconds: (metres / 2.5 * 1000).ceil() + 80);
    if (previous != null) {
      final delay = previous.add(interval).difference(DateTime.now());
      if (delay > Duration.zero) {
        await t.runAsync(() => Future<void>.delayed(delay));
      }
    }
    if (physicalMove) {
      final cue = instruction(indoor: false);
      expect(
        screenPermitsOutdoor(cue),
        isTrue,
        reason: 'App revoked permission during real-time wait: $cue',
      );
      await requireAudibleMovement(indoor: false);
      physical = pos;
      lastPhysicalCourse = course;
    } else {
      samePositionHolds.add('GPS ${physical.toMap()}');
    }
    expect(
      locationSubscribed,
      isTrue,
      reason: 'Never feed a closed location stream',
    );
    reported = pos;
    currentAccuracy = accuracy;
    lastGpsTimestamp = DateTime.now();
    debugPrintSynchronously(
      'G76-GPS-EVIDENCE at=${lastGpsTimestamp!.toIso8601String()} raw=${reported.toMap()} physical=${physical.toMap()} physicalMove=$physicalMove measuredCourse=$course accuracy=$accuracy',
    );

    final sinceOutput = audible.length;
    ServicesBinding.instance.channelBuffers.push(
      locationWire.name,
      const StandardMethodCodec().encodeSuccessEnvelope(
        fix(pos, accuracy, course: course),
      ),
      (_) {},
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    updateCue(indoor: false, since: sinceOutput);
  }

  Future<void> stationaryGps({double accuracy = 3}) async {
    await gps(physical, accuracy: accuracy);
  }

  Future<void> movementEvidenceAfterHold(Coordinate to, double course) async {
    // Recheck current visible instruction. A companion-only permission is
    // different from independent turn authorization and never faked.
    for (
      var attempt = 0;
      attempt < 3 && !screenPermitsOutdoor(instruction(indoor: false));
      attempt++
    ) {
      // Remain physically stopped while waiting for an explicit conditional
      // assistance instruction. Every GPS observation is stationary.
      await stationaryGps();
      await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
      await t.pump();
    }
    var cue = instruction(indoor: false);
    if (assistedText(cue) && !heardAssistedPermission() && has('重聽目前狀態')) {
      await label('重聽目前狀態');
      await t.pump(const Duration(milliseconds: 100));
      cue = instruction(indoor: false);
    }
    if (!screenPermitsOutdoor(cue)) {
      await checkpoint('D14-outdoor-movement-not-authorized');
      fail(
        'D14 outdoor start/recovery cannot be obeyed: $cue. No GPS movement was injected.',
      );
    }
    await gps(to, course: course, physicalMove: true);
  }

  Future<void> walkToGate({bool weakGps = true}) async {
    await openSearch();
    final startButton = find.byKey(const ValueKey('outdoor-preview-start'));
    await pumpUntil(
      () => startButton.evaluate().isNotEmpty,
      reason: 'Outdoor reviewed route',
    );
    expect(providerDestinations, isNotEmpty);
    await checkpoint('outdoor-preview-selected-store');
    await activate(
      find.descendant(of: startButton, matching: find.byType(FilledButton)),
    );
    await pumpUntil(
      () => locationSubscribed && card(indoor: false) != null,
      reason: 'GPS listening',
    );
    await stationaryGps(accuracy: 55);
    await stationaryGps(accuracy: 55);
    await noDirection('D02-poor-initial-GPS', indoor: false);
    await stationaryGps();
    await stationaryGps();
    await noDirection(
      'D02-two-stationary-still-no-body-direction',
      indoor: false,
    );
    // This MUST red on a product that commands "stand still" but only
    // recovers after movement. Do not silently use g72's pre-authorized
    // course samples.
    await movementEvidenceAfterHold(point(2, -40), 90);
    await movementEvidenceAfterHold(point(4, -40), 90);
    for (var x = 8; x < 55; x += 4) {
      await gps(point(x.toDouble(), -40), course: 90, physicalMove: true);
    }
    await gps(cornerOne, course: 90, physicalMove: true);
    await checkpoint('D08-first-outdoor-turn');
    // Model the transition to the new physical heading at the corner.
    for (var north = -36; north <= 0; north += 4) {
      if (weakGps && north == -20) {
        await stationaryGps(accuracy: 65);
        await noDirection('D03-covered-GPS-stop', indoor: false);
        await stationaryGps();
        await stationaryGps();
        await movementEvidenceAfterHold(point(55, north.toDouble()), 0);
      } else {
        await gps(point(55, north.toDouble()), course: 0, physicalMove: true);
      }
    }
    await checkpoint('D03-recovered-and-second-turn');
    for (var x = 59; x <= 139; x += 4) {
      if (!locationSubscribed) break;
      if (x >= 124 && pendingStop(instruction(indoor: false))) break;
      await gps(point(x.toDouble()), course: 90, physicalMove: true);
    }
    if (locationSubscribed && physical.distanceTo(gate) > .05) {
      // Once the app tells the user that entrance checking is under way,
      // stay at the last physical position. Do not keep walking to the pin.
      final cue = instruction(indoor: false);
      if (!pendingStop(cue)) await gps(gate, course: 90, physicalMove: true);
    }
    if (locationSubscribed) await stationaryGps();
    if (locationSubscribed) await stationaryGps();
    await pumpUntil(
      () => find.byType(MallGuidancePage).evaluate().isNotEmpty,
      reason: 'Actual auto handoff only',
    );
    final indoor = t.widget<MallGuidancePage>(find.byType(MallGuidancePage));
    expect(indoor.saved.map.id, recording.saved.map.id);
    expect(indoor.saved.revision, recording.saved.revision);
    expect(indoor.shopId, recording.selected.id);
    expect(indoor.startId, recording.start.id);
    expect(indoor.entranceProofCurrent, isNotNull);
    expect(indoor.entranceProofCurrent!.call(), isTrue);
    expect(locationSubscribed, isFalse);
    expect(reported.distanceTo(physical), lessThan(.05));
    expect(physical.distanceTo(gate), lessThanOrEqualTo(12));
    debugPrintSynchronously(
      'G76-HANDOFF exact-sealed map=${indoor.saved.map.id} revision=${indoor.saved.revision} shop=${indoor.shopId} entry=${indoor.startId} remainingPhysicalMetres=${physical.distanceTo(gate)}',
    );
    autoHandoffEntered = true;
    await checkpoint('D05-auto-entry-check-selected-store-retained');
  }

  Future<void> openIndoorOnly() async {
    await openSearch(indoor: true);
    // This is an explicitly chosen indoor-only role, not a fake outdoor
    // handoff. Stay still while the actual recorded entrance is confirmed.
    await label('開始導航');
    await pumpUntil(
      () => find.byType(MallGuidancePage).evaluate().isNotEmpty,
      reason: 'Recorded indoor trip',
    );
    final indoor = t.widget<MallGuidancePage>(find.byType(MallGuidancePage));
    expect(indoor.saved.map.id, recording.saved.map.id);
    expect(indoor.saved.revision, recording.saved.revision);
    expect(indoor.shopId, recording.selected.id);
    expect(
      indoor.automaticStart || indoor.startId == recording.start.id,
      isTrue,
    );
    await pumpUntil(
      () => card(indoor: true) != null,
      reason: 'Active mall camera',
    );
  }

  Future<void> observe(
    String? view, {
    int advance = 0,
    bool still = true,
    String? similar,
    List<String> words = const ['地下'],
    String health = 'clear',
    bool expired = false,
    bool compare = true,
    bool ocrNegative = false,
    bool requireSettledCompare = false,
  }) async {
    final before = steps;
    if (advance > 0) {
      final cue = instruction(indoor: true);
      expect(
        pendingStop(cue),
        isFalse,
        reason: 'D14: stop before adding steps at $view: $cue',
      );
      expect(
        walkingText(cue),
        isTrue,
        reason: 'D14: no current walking instruction at $view: $cue',
      );
      await requireAudibleMovement(indoor: true);
      permittedMoves.add('INDOOR $before->${before + advance} $cue');
      debugPrintSynchronously(
        'G76-ROLE-WALK $view $before->${before + advance} $cue',
      );
      steps += advance;
    } else {
      expect(still, isTrue);
      samePositionHolds.add('INDOOR $view steps=$steps');
      debugPrintSynchronously('G76-ROLE-STOP $view steps=$steps');
    }
    final sinceOutput = audible.length;
    final preCompare = comparisons,
        preAnalyses = analyses,
        preRequested = requested;
    next = (
      view: view,
      rival: similar,
      steps: steps,
      stationary: still,
      words: words,
      health: health,
      expired: expired,
    );
    await t.pump(const Duration(milliseconds: 801));
    await pumpUntil(
      () => requested > preRequested && next == null,
      reason: 'Actual camera capture request',
    );
    if (compare) {
      await pumpUntil(
        () => comparisons > preCompare,
        reason: 'Actual landmark comparison; not a queued frame',
      );
      expect(cameraReceipts.last.view, view);
      expect(cameraReceipts.last.sha, activeSha);
      expect(cameraReceipts.last.seq, seq);
      expect(rejectedImageShas, isNot(contains(activeSha)));
      expect(comparedCaptureRequest, isNotNull);
      // Wait for the actual comparison plus publication/checking to finish.
      // A terminal page may stay mounted or stop the camera; neither permits
      // simply assuming that compare means success.
      final deadline = Stopwatch()..start();
      while (requested <= comparedCaptureRequest! &&
          deadline.elapsed < const Duration(milliseconds: 700)) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await t.pump(const Duration(milliseconds: 16));
      }
      if (requireSettledCompare) {
        expect(
          requested,
          greaterThan(comparedCaptureRequest!),
          reason: 'The previous compare+store+publication must finish and start the next actual capture',
        );
      }
    } else if (ocrNegative) {
      await pumpUntil(
        () => analyses > preAnalyses,
        reason: 'Floor contradiction requires actual OCR analysis',
      );
      expect(
        ocrReceipts,
        contains(words),
        reason: 'Wrong floor text must be returned on an actual OCR request',
      );
      await t.pump(const Duration(milliseconds: 801));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await t.pump();
    } else {
      // A rejected raw input must never become a Vision analysis or compare.
      await t.pump(const Duration(milliseconds: 801));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
      expect(analyses, preAnalyses);
      expect(comparisons, preCompare);
    }
    if (advance == 0) expect(steps, before);
    updateCue(indoor: true, since: sinceOutput);
    debugPrintSynchronously(
      'G76-SCENE-ACK view=$view seq=$seq steps=$steps compared=${comparisons - preCompare} health=$health output=${visible()}',
    );
  }

  Future<void> verifyEntrance({bool wrongFirst = true}) async {
    await pumpUntil(
      () => card(indoor: true) != null,
      reason: 'Entrance checking state',
    );
    if (wrongFirst) {
      await observe(entryView, similar: path.walkingSegments.first.endViewId);
      await noDirection(
        autoHandoffEntered
            ? 'D06-similar-entry-rejected'
            : 'indoor-only-similar-entry-rejected',
        indoor: true,
      );
    }
    await observe(entryView);
    await noDirection(
      autoHandoffEntered
          ? 'D05-first-image-not-entry-authority'
          : 'indoor-only-first-image-not-entry-authority',
      indoor: true,
    );
    await observe(entryView);
    expect(walkingText(instruction(indoor: true)), isTrue);
    expect(pendingStop(instruction(indoor: true)), isFalse);
    await checkpoint(
      autoHandoffEntered
          ? 'D05-two-fresh-entry-views-authorized'
          : 'indoor-only-two-fresh-entry-views-authorized',
    );
  }

  Future<void> injectObject({int ageMs = 0, int classId = 7}) async {
    await pumpUntil(
      () => sharedObject != null && native.current != null,
      reason: 'Shared recognition owner',
    );
    await pumpUntil(
      () => has('等候最新辨識畫面') || has('辨識畫面已過期') || has('物件辨識運作中'),
      reason: 'Actual recognition session initialization before native object receipt',
    );
    final owner = sharedObject!;
    expect(owner['session'], native.current!['session']);
    while (lastObjectObservationMs != null &&
        DateTime.now().millisecondsSinceEpoch <= lastObjectObservationMs!) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    final capturedMs = DateTime.now().millisecondsSinceEpoch - ageMs;
    if (ageMs == 0) lastObjectObservationMs = capturedMs;
    ServicesBinding.instance.channelBuffers.push(
      RouteNativeFixture.events.name,
      const StandardMethodCodec().encodeSuccessEnvelope({
        ...native.current!,
        'status': 'objects',
        'objectId': owner['objectId'],
        'sequence': ++objectSeq,
        'rotationDegrees': 90,
        'observedAtMs': capturedMs,
        'frameWidth': 1280,
        'frameHeight': 720,
        'inferenceMs': 0.0,
        if (dualModelTrialEnabled) ...{
          'modelMode': 'mixed10_fallback',
          'supportedClassIds': PilotFrameCapabilities.mixed10.toList(),
          'observedClassIds': PilotFrameCapabilities.mixed10.toList(),
          'modelEvidenceAgeMs': 0,
        },
        'detections': [
          {'id': classId, 'score': .95, 'cx': .25, 'cy': .5, 'w': .1, 'h': .1},
        ],
      }),
      (_) {},
    );
    await t.pump(const Duration(milliseconds: 30));
  }

  bool routineDoorSpeech(String text) =>
      RegExp(r'畫面(?:左邊|中間|右邊)，門(?:$|[、。])').hasMatch(text);
  bool urgentPedestrianSpeech(String text) =>
      RegExp(r'畫面(?:左邊|中間|右邊)，行人(?:$|[、。])').hasMatch(text);
  bool alertSpeech(String text, String name) =>
      RegExp('畫面(?:左邊|中間|右邊)，${RegExp.escape(name)}(?:\$|[、。])').hasMatch(text);

  Future<void> suppressRoutineAtTurn(String stage) async {
    final label = kLabels.singleWhere((l) => l.id == 18);
    expect(label.priority, 'P1');
    expect(label.announced, isTrue);
    expect(PilotFrameCapabilities.mixed10, contains(label.id));
    final cue = instruction(indoor: true), before = audible.length;
    await injectObject(classId: label.id);
    expect(find.text('物件辨識運作中'), findsOneWidget);
    expect(find.textContaining('畫面左邊，門'), findsWidgets);
    expect(instruction(indoor: true), cue);
    expect(
      audible.skip(before).any((v) => routineDoorSpeech(v.text)),
      isFalse,
      reason: 'An observed P1 routine must not speak over prepare/turn',
    );
    firstSuppressedRoutineOutputFloor ??= before;
    debugPrintSynchronously(
      'G76-D16-P1-SUPPRESSED $stage exact label=${label.id}/${label.nameZh}/${label.priority} visible=true cue=$cue',
    );
  }

  Future<void> preserveUrgentAndReplayCurrentTurn(
    String turn, {
    required int classId,
  }) async {
    final label = kLabels.singleWhere((l) => l.id == classId);
    expect(label.priority, 'P0');
    expect(label.announced, isTrue);
    expect(PilotFrameCapabilities.mixed10, contains(label.id));
    final cue = instruction(indoor: true);
    if (classId != 6) {
      final previous = audible
          .where((v) => urgentPedestrianSpeech(v.text))
          .lastOrNull;
      // The second turn may follow the first in under the unmodified five
      // second per-class/region cooldown. Verify that the same person is
      // still not repeated, then use a different genuinely supported P0.
      if (previous != null &&
          DateTime.now().difference(previous.at) <
              const Duration(milliseconds: 4500)) {
        final beforeRepeated = audible.length;
        await injectObject(classId: 6);
        expect(find.textContaining('畫面左邊，行人'), findsWidgets);
        expect(
          audible
              .skip(beforeRepeated)
              .any((v) => urgentPedestrianSpeech(v.text)),
          isFalse,
          reason: 'Current same-class same-region cooldown must be preserved',
        );
        expect(instruction(indoor: true), cue);
        debugPrintSynchronously(
          'G76-D16-P0-COOLDOWN-PRESERVED new frame in ${DateTime.now().difference(previous.at).inMilliseconds}ms',
        );
      }
    }
    final before = audible.length;
    await injectObject(classId: label.id);
    expect(find.text('物件辨識運作中'), findsOneWidget);
    expect(find.textContaining('畫面左邊，${label.nameZh}'), findsWidgets);
    if (!voiceOverEnabled) {
      await pumpUntil(
        () =>
            audible.skip(before).any((v) => alertSpeech(v.text, label.nameZh)),
        budget: const Duration(seconds: 2),
        reason: 'Eligible new P0 is not prohibited by the routine-turn gate',
      );
      // Independent of walking/render duration between C and E, prove the
      // original same-region five-second cooldown using an immediate fresh
      // repeated observation after this actual submitted P0. The fixture's
      // native TTS has already posted its onStart/onComplete events.
      final submitted = audible
          .skip(before)
          .lastWhere((v) => alertSpeech(v.text, label.nameZh));
      await t.pump(const Duration(milliseconds: 80));
      final repeatedBefore = audible.length;
      await injectObject(classId: label.id);
      expect(
        DateTime.now().difference(submitted.at),
        lessThan(const Duration(seconds: 5)),
      );
      expect(find.textContaining('畫面左邊，${label.nameZh}'), findsWidgets);
      expect(
        audible
            .skip(repeatedBefore)
            .any((v) => alertSpeech(v.text, label.nameZh)),
        isFalse,
        reason: 'Fresh repeated P0 in same region must respect actual cooldown',
      );
      debugPrintSynchronously(
        'G76-D16-P0-LOCAL-COOLDOWN ${label.id} elapsedMs=${DateTime.now().difference(submitted.at).inMilliseconds}',
      );
    }
    expect(instruction(indoor: true), cue);
    expect(audible.skip(before).any((v) => routineDoorSpeech(v.text)), isFalse);
    debugPrintSynchronously(
      'G76-D16-P0-PRESERVED ${label.id}/${label.nameZh}/${label.priority} audible=${audible.skip(before).map((v) => v.text).join(" | ")}',
    );
    final beforeReplay = audible.length;
    await activate(find.bySemanticsLabel('重聽下一步'));
    await pumpUntil(
      () => audible.skip(beforeReplay).any((v) => action(v.text) == turn),
      budget: const Duration(seconds: 3),
      reason: 'Critical current turn must still be available as actual replay',
    );
    expect(instruction(indoor: true), cue);
    debugPrintSynchronously(
      'G76-D16-CURRENT-TURN-REPLAY ${audible.skip(beforeReplay).map((v) => v.text).join(" | ")}',
    );
  }

  Future<void> freshRoutineAfterTurn() async {
    final beforeSuppression = firstSuppressedRoutineOutputFloor;
    if (beforeSuppression == null || checkedFreshRoutineAfterTurn) return;
    final cue = instruction(indoor: true);
    if (action(cue) != 'straight') return;
    expect(
      audible.skip(beforeSuppression).any((v) => routineDoorSpeech(v.text)),
      isFalse,
      reason: 'Suppressed pre-turn P1 cannot be delivered late after direction changes',
    );
    final before = audible.length;
    await injectObject(classId: 18);
    expect(find.text('物件辨識運作中'), findsOneWidget);
    expect(find.textContaining('畫面左邊，門'), findsWidgets);
    // VO may reserve the screen reader cue; in either case the P1 visual and
    // critical accessible direction remain available. Default TTS must
    // submit a genuinely new routine after the legal turn.
    if (!voiceOverEnabled) {
      await pumpUntil(
        () => audible.skip(before).any((v) => routineDoorSpeech(v.text)),
        budget: const Duration(seconds: 2),
        reason: 'Fresh eligible P1 speech resumes only after verified turn completion',
      );
    }
    expect(instruction(indoor: true), cue);
    checkedFreshRoutineAfterTurn = true;
    debugPrintSynchronously(
      'G76-D16-FRESH-P1-AFTER-TURN audible=${audible.skip(before).map((v) => v.text).join(" | ")}',
    );
    await checkpoint('D16-new-routine-after-confirmed-turn');
  }

  Future<void> walkSegment(
    int index, {
    bool terminal = false,
    bool exerciseObjectAtTurn = true,
  }) async {
    final edge = path.walkingSegments[index];
    for (final ref in edge.intermediateViewIds) {
      await observe(ref, advance: 3, still: false);
      expect(find.text('完成導航'), findsNothing);
    }
    await observe(edge.approachViewId, advance: 3, still: false);
    if (exerciseObjectAtTurn) await freshRoutineAfterTurn();
    if (index + 1 < path.walkingSegments.length) {
      final turn = recording.saved.map.turn(
        edge.id,
        path.walkingSegments[index + 1].id,
      );
      if (turn == MallDirection.left || turn == MallDirection.right) {
        final name = turn == MallDirection.left ? '左轉' : '右轉';
        expect(instruction(indoor: true), contains(name));
        expect(
          instruction(indoor: true),
          anyOf(contains('準備'), contains('就到'), contains('前面')),
        );
        if (exerciseObjectAtTurn) await suppressRoutineAtTurn('prepare-$index');
        await checkpoint('D08-prepare-$index-$name');
      }
    }
    await observe(edge.endViewId, advance: 3, still: terminal);
    if (terminal) {
      expect(find.text('完成導航'), findsNothing);
      await observe(edge.endViewId);
      await pumpUntil(() => has('完成導航'), reason: 'Two current door proofs');
      expect(
        find.textContaining('已到 ${recording.selected.name}'),
        findsWidgets,
      );
    } else {
      final nextTurn = recording.saved.map.turn(
        edge.id,
        path.walkingSegments[index + 1].id,
      );
      if (nextTurn == MallDirection.left || nextTurn == MallDirection.right) {
        final name = nextTurn == MallDirection.left ? '左轉' : '右轉';
        final cue = instruction(indoor: true);
        expect(cue, contains(name));
        expect(cue, isNot(contains('準備')));
        expect(pendingStop(cue), isFalse);
        // Independent route-safety episodes do not inject unrelated object
        // events. D16 remains mandatory in the uninterrupted role.
        if (exerciseObjectAtTurn) {
          await suppressRoutineAtTurn('turn-$index');
          await preserveUrgentAndReplayCurrentTurn(
            nextTurn == MallDirection.left ? 'left' : 'right',
            classId: nextTurn == MallDirection.left ? 24 : 6,
          );
        }
        await checkpoint('D08-actual-turn-$index-$name');
      } else {
        // A stationary role is allowed to wait, but never manufactures
        // movement to recover an indefinite straight-landmark pause.
        if (pendingStop(instruction(indoor: true)) ||
            !walkingText(instruction(indoor: true))) {
          for (var i = 0; i < 3; i++) {
            await observe(edge.endViewId);
          }
        }
        final cue = instruction(indoor: true);
        expect(
          pendingStop(cue),
          isFalse,
          reason:
              'D07 ordinary landmark must not require unauthorized movement: $cue',
        );
        expect(
          walkingText(cue),
          isTrue,
          reason: 'D07 current walking action missing',
        );
        await checkpoint('D07-straight-landmark-$index');
      }
    }
  }

  Future<void> normalIndoor() async {
    await verifyEntrance();
    // Verify live recognition belongs to this same route-camera, not another
    // preview. It must not replace the verified navigation card.
    final before = instruction(indoor: true);
    await injectObject();
    expect(instruction(indoor: true), before);
    expect(find.text('物件辨識運作中'), findsOneWidget);
    await checkpoint('D16-shared-recognition-and-direction');
    for (var index = 0; index < path.walkingSegments.length; index++) {
      await walkSegment(
        index,
        terminal: index == path.walkingSegments.length - 1,
      );
    }
    expect(checkedFreshRoutineAfterTurn, isTrue);
    expect(providerDestinations.every((id) => id == targetId), isTrue);
    await checkpoint(
      autoHandoffEntered
          ? 'D01-verified-destination-door'
          : 'indoor-only-verified-destination-door',
    );
    // A fresh arrived state can be followed by a deliberate completion.
    // Keep the completion case separate from the delayed-proof negative.
    await label('完成導航');
    await pumpUntil(
      () => find.byType(MallGuidancePage).evaluate().isEmpty,
      reason: 'Actual completion',
    );
    await checkpoint(
      autoHandoffEntered ? 'D01-finished' : 'indoor-only-finished',
    );
    expect(recording.host.cloud, isEmpty);
  }

  Future<void> replayHeld(String id) async {
    final speechBefore = speech.length, axBefore = axAnnouncements.length;
    final beforeAudible = audible.length;
    final replay = find.bySemanticsLabel('重聽目前狀態');
    if (replay.evaluate().isNotEmpty) {
      await activate(replay);
      await pumpUntil(
        () => audible.length > beforeAudible,
        budget: const Duration(seconds: 3),
        reason: 'Actual accessibility announcement or TTS must repeat the current hold',
      );
    }
    final actual = [
      ...speech
          .skip(speechBefore)
          .where((c) => c.method == 'speak')
          .map((c) => c.arguments.toString()),
      ...axAnnouncements.skip(axBefore),
    ];
    debugPrintSynchronously('G76-REPLAY-HELD $id ${actual.join(" | ")}');
    expect(
      actual.any((m) => walkingText(m) && !pendingStop(m)),
      isFalse,
      reason: 'Replay cannot submit a previous withdrawn direction',
    );
    await noDirection(id, indoor: true);
  }

  Future<void> enterThroughRecordedStart() async {
    await openIndoorOnly();
    await verifyEntrance(wrongFirst: false);
  }

  Future<void> reachFirstJunction() async {
    await enterThroughRecordedStart();
    for (var i = 0; i < 3; i++) {
      await walkSegment(i, exerciseObjectAtTurn: false);
    }
    expect(instruction(indoor: true), contains('右轉'));
  }

  Future<void> oldForkCounterexample() async {
    await reachFirstJunction();
    final oldFork = path.walkingSegments[2].endViewId;
    final rightPassage = path.walkingSegments[3];
    await observe(rightPassage.approachViewId, advance: 3, still: false);
    expect(walkingText(instruction(indoor: true)), isTrue);
    final before = steps;
    // This can be seeing the previous fork again after turning the camera,
    // not proof of where the person is or of further walking.
    await observe(oldFork);
    await replayHeld('D09-old-fork-withdraws-straight');
    expect(steps, before);
    await observe(oldFork);
    // Two old-fork images still do not establish the true current incoming
    // path. Do not grant a new right turn just because a geometrically old
    // feature matches twice. Remain stopped until an explicit lawful anchor.
    expect(steps, before);
    await replayHeld('D09-second-old-fork-image-still-holds');
  }

  Future<void> adjacentAnchorRecovery() async {
    await enterThroughRecordedStart();
    final edge = path.walkingSegments.first;
    // Follow the actual audible walking cue to the recorded approach. Then
    // the person reaches an ambiguous view while walking under that still
    // valid cue. An unrecognised scene must cause a real hold, not progress.
    await observe(edge.approachViewId, advance: 3, still: false);
    await observe(null, advance: 3, still: false);
    final before = steps;
    await replayHeld('D10-adjacent-first-unmatched-hold');
    await observe(edge.endViewId);
    expect(steps, before);
    await replayHeld('D10-adjacent-first-stationary-view-hold');
    // A second independent fresh view of precisely the adjacent ordinary
    // anchor may restore direction with no further physical steps.
    await observe(edge.endViewId);
    expect(steps, before);
    final cue = instruction(indoor: true);
    expect(action(cue), 'straight');
    await requireAudibleMovement(indoor: true);
    await checkpoint('D10-adjacent-two-stationary-views-recovered');
    await walkSegment(1, exerciseObjectAtTurn: false);
    await checkpoint('D10-adjacent-resumed-correct-segment');
  }

  Future<void> skippedAnchorCounterexample() async {
    await reachFirstJunction();
    // Physical user had a valid right-turn cue and moved once. The new
    // sensor photo looks like a later location without its approach or
    // incoming proof. Never walk farther to manufacture a successful recheck.
    final skipped = path.walkingSegments[4].endViewId;
    await observe(skipped, advance: 3, still: false);
    final before = steps;
    await noDirection('D10-unexpected-later-anchor-hold', indoor: true);
    await observe(skipped);
    expect(steps, before);
    expect(find.text('完成導航'), findsNothing);
    await noDirection('D10-stationary-recheck-not-skipped-turn', indoor: true);
  }

  Future<void> occlusionAndWrongFloor() async {
    await enterThroughRecordedStart();
    await walkSegment(0, exerciseObjectAtTurn: false);
    final anchor = path.walkingSegments[0].endViewId;
    final before = steps;
    viewEpoch++;
    await observe(anchor, health: 'lowDetail', compare: false);
    await noDirection('D11-occluded-direction-withdrawn', indoor: true);
    viewEpoch++;
    // Health has its own two-frame gate. On the second healthy image the
    // actual page increments poseEpoch / evidenceAfter. Its in-flight
    // comparison receipt cannot be a witness for the new positioning scope.
    await observe(anchor, compare: false);
    await noDirection('D11-first-health-image-still-holds', indoor: true);
    await observe(anchor);
    await noDirection('D11-second-health-image-new-scope-holds', indoor: true);
    // These are the two independent stationary pose observations acquired
    // AFTER that newly opened scope. No added steps. The first must hold.
    await observe(anchor);
    await noDirection('D11-first-new-pose-still-holds', indoor: true);
    await observe(anchor);
    expect(steps, before);
    expect(
      pendingStop(instruction(indoor: true)),
      isFalse,
      reason: 'D11 second independent new-scope pose must recover',
    );
    expect(
      action(instruction(indoor: true)),
      'straight',
      reason: 'D11 recovery must offer an explicit lawful walking action',
    );
    await requireAudibleMovement(indoor: true);
    await checkpoint('D11-recovered-without-new-steps');
    await walkSegment(1, exerciseObjectAtTurn: false);
  }

  Future<void> wrongFloorCounterexample() async {
    await enterThroughRecordedStart();
    await walkSegment(0, exerciseObjectAtTurn: false);
    final anchor = path.walkingSegments[0].endViewId;
    final before = steps;
    // Use actual wall time, not a fabricated fresh sample or extended TTL.
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2050)),
    );
    final priorOcr = ocrReceipts.length;
    final floor =
        recording.saved.map.nodes[path.walkingSegments.first.toId]!.floorId;
    expect(
      MallFloorEvidence.conflicts(recording.saved.map, floor, const ['L9']),
      isTrue,
      reason: 'L9 is a physical floor contradiction for this real map',
    );
    // The original test returned as soon as the OCR channel had called back;
    // that is not yet the completed map/pose publication. This is a normal
    // successful compare with contradictory OCR. Await the actual capture +
    // compare + next poll as in all positive scenes, not a timer guess.
    await observe(
      anchor,
      words: const ['L9'],
      ocrNegative: true,
      requireSettledCompare: true,
    );
    expect(ocrReceipts.skip(priorOcr), contains(const ['L9']));
    expect(
      instruction(indoor: true),
      contains('樓層資料唔一致，正在重新確認'),
      reason: 'This must be a specific fresh floor contradiction, not generic expiry',
    );
    await replayHeld('D12-actually-read-wrong-floor-stops');
    expect(steps, before);
  }

  Future<void> backgroundRecovery() async {
    await enterThroughRecordedStart();
    await walkSegment(0, exerciseObjectAtTurn: false);
    final anchor = path.walkingSegments[0].endViewId;
    final before = steps;
    final beforeStops = native.calls.where((c) => c == 'stop').length;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(state);
      await t.pump();
    }
    expect(
      native.calls.where((c) => c == 'stop').length,
      greaterThan(beforeStops),
    );
    await noDirection('D17-background-return-no-retained-cue', indoor: true);
    if (has('重新定位並繼續')) {
      await label('重新定位並繼續');
    } else if (has('繼續室內導航')) {
      await label('繼續室內導航');
    } else if (has('重新定位')) {
      await label('重新定位');
    }
    await pumpUntil(
      () => card(indoor: true) != null,
      reason: 'Actual camera resumed',
    );
    await observe(anchor);
    await noDirection('D17-first-new-stationary-photo', indoor: true);
    await observe(anchor);
    expect(steps, before);
    expect(pendingStop(instruction(indoor: true)), isFalse);
    expect(walkingText(instruction(indoor: true)), isTrue);
    await requireAudibleMovement(indoor: true);
    await checkpoint('D17-new-evidence-restored-current-direction');
    await walkSegment(1, exerciseObjectAtTurn: false);
  }

  Future<void> similarDoorCounterexample() async {
    await enterThroughRecordedStart();
    for (var i = 0; i < path.walkingSegments.length - 1; i++) {
      await walkSegment(i, exerciseObjectAtTurn: false);
    }
    final edge = path.walkingSegments.last;
    await observe(edge.approachViewId, advance: 3, still: false);
    await observe(edge.endViewId, advance: 3, similar: rivalDoor);
    final before = steps;
    expect(find.text('完成導航'), findsNothing);
    await observe(edge.endViewId, similar: rivalDoor);
    expect(steps, before);
    expect(find.text('完成導航'), findsNothing);
    expect(find.textContaining('已到 ${recording.selected.name}'), findsNothing);
    await noDirection(
      'D13-two-ambiguous-real-recorded-doors-rejected',
      indoor: true,
    );
  }

  Future<void> expiredArrivalCounterexample() async {
    await enterThroughRecordedStart();
    for (var index = 0; index < path.walkingSegments.length; index++) {
      await walkSegment(
        index,
        terminal: index == path.walkingSegments.length - 1,
        exerciseObjectAtTurn: false,
      );
    }
    final terminalProof = cameraReceipts.last;
    await checkpoint('D18-initial-current-door-proof');
    final stepsBefore = steps;
    // No new camera observations during this genuine delay. The proof
    // cannot be made current by touching a completion control.
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5300)),
    );
    await t.pump(const Duration(milliseconds: 801));
    await t.pump();
    expect(cameraReceipts.last, terminalProof);
    expect(steps, stepsBefore);
    final finish = find.text('完成導航');
    if (finish.evaluate().isNotEmpty) {
      // A stale control can be present transiently; pressing it must not
      // publish verified completion. A manual cancel remains different.
      await activate(finish);
      await t.pump(const Duration(milliseconds: 400));
      expect(
        find.byType(MallGuidancePage),
        findsOneWidget,
        reason: 'Expired arrival did not authorize Finish',
      );
    }
    expect(find.textContaining('已到 ${recording.selected.name}'), findsNothing);
    await checkpoint('D18-stale-door-no-verified-completion');
  }

  Future<void> replanCounterexample() async {
    await openSearch();
    final startButton = find.byKey(const ValueKey('outdoor-preview-start'));
    await pumpUntil(
      () => startButton.evaluate().isNotEmpty,
      reason: 'Outdoor reviewed route',
    );
    await activate(
      find.descendant(of: startButton, matching: find.byType(FilledButton)),
    );
    await pumpUntil(
      () => locationSubscribed && card(indoor: false) != null,
      reason: 'Active route',
    );
    await stationaryGps();
    await stationaryGps();
    final original = providerDestinations.length;
    final stoppedAt = physical;
    // An external GPS disagreement is independent of a person's movement.
    // Inject repeated stationary samples at the disputed synthetic point;
    // no course, speed or physical steps, even while the system rechecks.
    final disputed = point(0, 20);
    debugPrintSynchronously(
      'G76-GPS-FAULT raw disagreement only; physical user stayed at ${stoppedAt.toMap()}',
    );
    for (var i = 0; i < 5 && providerDestinations.length == original; i++) {
      if (!locationSubscribed) break;
      await gps(disputed);
      expect(physical.toMap(), stoppedAt.toMap());
      if (providerDestinations.length == original) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(seconds: 3)),
        );
        await t.pump();
      }
    }
    await pumpUntil(
      () => providerDestinations.length > original,
      budget: const Duration(seconds: 7),
      reason: 'D04 bounded replan from actual discrepant GPS',
    );
    expect(providerDestinations.every((id) => id == targetId), isTrue);
    expect(providerOrigins.last.distanceTo(disputed), lessThan(.05));
    expect(physical.toMap(), stoppedAt.toMap());
    expect(find.bySemanticsLabel('重聽下一步'), findsNothing);
    await checkpoint('D04-replan-same-shop-no-invented-movement');
  }

  Future<void> closeEpisode() async {
    debugPrintSynchronously('G76-EPISODE-CLOSE shell');
    await recording.host.close();
    final previous = recording.saved;
    debugPrintSynchronously('G76-EPISODE-CLOSE reopened storage');
    await recording.host.reopen();
    // SerialQueue can retain a pending task in the widget zone. Use the
    // existing bounded disk helper to let real and widget-zone work progress.
    // Reopening must never replace the actual encrypted publication.
    final fresh = await disk(
      t,
      () => recording.host.store.readCurrent(previous.map.id),
    );
    expect(fresh.map.toMap(), previous.map.toMap());
    expect(fresh.version, previous.version);
    expect(fresh.revision, previous.revision);
    expect(
      fresh.views.map((v) => v.toMap()).toList(),
      previous.views.map((v) => v.toMap()).toList(),
    );
    expect(fresh.media.keys.toSet(), previous.media.keys.toSet());
    for (final key in fresh.media.keys) {
      expect(listEquals(fresh.media[key], previous.media[key]), isTrue);
    }
    recording.saved = fresh;
    expect(recording.host.cloud, isEmpty);
    debugPrintSynchronously(
      'G76-EPISODE-CLOSE exact same encrypted publication',
    );
  }
}
