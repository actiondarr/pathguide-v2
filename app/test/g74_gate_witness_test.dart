import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_camera.dart';
import 'package:pathguide/mall/mall_gate_witness.dart';
import 'package:pathguide/mall/mall_map.dart';
import 'package:pathguide/mall/mall_navigation.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/navigation/navigation_models.dart';
import 'package:pathguide/route_memory/route_observation_source.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'support/mall_fixture.dart';

class _Camera extends MallCamera {
  final data = RouteKeyframe(Uint8List(0), 10, 10, {});
  @override
  bool running = true;
  @override
  bool viewBlocked = false;
  @override
  int generation = 1;
  @override
  Duration now = Duration.zero;
  late String selected;
  String? rival;
  List<String> words = [];
  bool nativeCurrent = true;
  bool priorObservation = false;
  Completer<bool>? gate;
  int seq = 0;
  int captured = 0;
  @override
  Future<
    ({MallObservation observation, String? walkingStatus, RouteKeyframe frame})?
  >
  observe(
    Map<String, Uint8List> references, {
    required Map<String, Uint8List> entranceImages,
    required bool hasSigns,
    bool verifyingFloor = false,
    bool Function(Iterable<String>)? rejectFloorEvidence,
  }) async {
    expect(verifyingFloor, isTrue);
    expect(entranceImages.keys, [selected]);
    expect(references.length, greaterThan(1));
    return (
      frame: data,
      walkingStatus: 'available',
      observation: MallObservation(
        sequence: priorObservation ? seq : ++seq,
        capturedAt: Duration(milliseconds: captured),
        distances: {
          for (final k in references.keys)
            k: k == selected
                ? 1
                : k == rival
                ? 1.5
                : 20,
        },
        alignedEntranceView: selected,
        stationarySample: seq.toDouble(),
        text: words,
      ),
    );
  }

  @override
  Future<bool> observationStillCurrent(
    RouteKeyframe frame,
    Duration capturedAt,
  ) async => (await gate?.future ?? true) && nativeCurrent;
  Future<bool> at(int ms, MallGateWitness w) {
    captured = ms;
    now = Duration(milliseconds: ms);
    return w.sample();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('G74 two independent entrance frames; no destination or directions; expiry, ambiguity, floor, lifecycle and camera generation fail closed', () async {
    final folder = await Directory.systemTemp.createTemp('g74-witness-');
    addTearDown(() => folder.delete(recursive: true));
    final f = MallFork();
    f.recording.continueFrom(f.start.id);
    f.recording.connectGate(
      MallGate(
        f.start.id,
        const Coordinate(22.3, 114.1),
        accuracy: 3,
        stepFree: true,
      ),
    );
    final store = await MallStore.open(root: folder, vault: TestVault());
    final saved = await store.saveRecording(f.recording);
    final camera = _Camera()..selected = f.start.viewId;
    addTearDown(camera.dispose);
    bool task = true;
    final w = MallGateWitness(
      saved: saved,
      startId: f.start.id,
      camera: camera,
      contextCurrent: () => task,
    );
    expect(await camera.at(100, w), false);
    expect(w.status, MallGateCheckStatus.needFreshView);
    camera.words = ['L3'];
    expect(await camera.at(200, w), false);
    expect(w.status, MallGateCheckStatus.floorConflict);
    camera.words = [];
    expect(await camera.at(300, w), false);
    camera.rival = f.corridor.endViewId;
    expect(await camera.at(400, w), false);
    expect(w.status, MallGateCheckStatus.entranceUnverified);
    expect(w.current, isFalse);
    camera.rival = null;
    expect(await camera.at(500, w), false);
    camera.priorObservation = true;
    expect(await camera.at(600, w), false);
    camera.priorObservation = false;
    expect(await camera.at(700, w), false);
    expect(await camera.at(1000, w), true);
    expect(w.remainingValidity, const Duration(milliseconds: 1700));
    camera.now = const Duration(milliseconds: 2700);
    expect(w.current, true);
    expect(w.remainingValidity, Duration.zero);
    camera.now += const Duration(microseconds: 1);
    expect(w.remainingValidity, isNull);
    camera.now = const Duration(milliseconds: 2701);
    expect(w.current, false);
    expect(
      await camera.at(2800, w),
      true,
    ); // Previous 1000ms frame remains independently current.
    camera.generation++;
    expect(w.current, false);
    expect(await camera.at(3000, w), false);
    expect(
      await camera.at(3100, w),
      false,
    ); // First admissible frame after reset.
    expect(await camera.at(3200, w), true);
    camera.gate = Completer<bool>();
    final pending = camera.at(3300, w);
    task = false;
    w.reset();
    task = true;
    camera.gate!.complete(true);
    expect(await pending, false);
    camera.gate = null;
    expect(await camera.at(3400, w), false);
    expect(await camera.at(3500, w), true);
    task = false;
    expect(w.current, false);
    task = true;
    expect(w.current, false);
    expect(await camera.at(3540, w), false);
    expect(await camera.at(3570, w), true);
    camera.nativeCurrent = false;
    expect(await camera.at(3600, w), false);
    expect(w.current, false);
    expect(
      () => MallGateWitness(
        saved: saved,
        startId: f.corridor.id,
        camera: camera,
        contextCurrent: () => true,
      ),
      throwsFormatException,
    );
  });
}
