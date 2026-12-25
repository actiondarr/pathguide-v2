import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart';
import 'package:pathguide/route_memory/route_landmark_client.dart';
import 'package:pathguide/mall/mall_navigation.dart';
import 'package:pathguide/route_memory/route_observation_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('hk.pathguide/route_landmark');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  test(
    'analysis binds the image hash and versions to returned feature bytes',
    () async {
      final image = File('test/fixtures/route_camera/keyframe-8x4.jpg')
          .readAsBytesSync();
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = Map<String, Object?>.from(call.arguments as Map);
        final feature = Uint8List.fromList([1, 2, 3]);
        return {
          ...args,
          'status': 'ok',
          'feature': feature,
          'featureSha': sha256.convert(feature).toString(),
          'text': <String>[],
          'ocrRevision': 3,
          'languages': ['en-US'],
          'manualFloorConfirmationRequired': true,
        };
      });
      final c = RouteLandmarkClient();
      final value = await c.analyze(RouteKeyframe(image, 8, 4, const {}));
      expect(value.feature, [1, 2, 3]);
      expect(value.imageSha, sha256.convert(image).toString());
      c.dispose();
    },
  );
  test(
    'cancel rejects late response and binds cancel to exact active identity',
    () async {
      final gate = Completer<Object?>();
      final entered = Completer<void>();
      String? active, cancelled;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final a = Map<String, Object?>.from(call.arguments as Map);
        if (call.method == 'cancel') {
          cancelled = a['requestId'] as String;
          return null;
        }
        active = a['requestId'] as String;
        entered.complete();
        return gate.future;
      });
      final c = RouteLandmarkClient();
      final pending = c.compare(Uint8List.fromList([1]), [
        Uint8List.fromList([2]),
      ]);
      final check = expectLater(
        pending,
        throwsA(
          isA<LandmarkFailure>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      await entered.future;
      await c.cancel();
      expect(cancelled, active);
      gate.complete({'requestId': active});
      await check;
      c.dispose();
    },
  );
  test('empty and oversized features never reach native comparison', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      calls++;
      return null;
    });
    final client = RouteLandmarkClient();
    addTearDown(client.dispose);
    final good = Uint8List.fromList([1]);
    final invalid = throwsA(
      isA<LandmarkFailure>().having((e) => e.code, 'code', 'invalid'),
    );
    for (final bad in [Uint8List(0), Uint8List(65537)]) {
      await expectLater(client.compare(bad, [good]), invalid);
      await expectLater(client.compare(good, [good, bad]), invalid);
    }
    expect(calls, 0);
  });
  test(
    'malformed and partial distance vectors cannot produce a match',
    () async {
      final c = RouteLandmarkClient();
      for (final distances in [
        <Object>[],
        <Object>[-1],
        <Object>[double.nan],
        <Object>[1, 2],
      ]) {
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => {
            ...Map<String, Object?>.from(call.arguments as Map),
            'status': 'ok',
            'distances': distances,
          },
        );
        await expectLater(
          c.compare(Uint8List.fromList([1]), [
            Uint8List.fromList([2]),
          ]),
          throwsA(isA<LandmarkFailure>()),
        );
      }
      c.dispose();
    },
  );
  test(
    'wrong response identity and unsupported revision are rejected',
    () async {
      final c = RouteLandmarkClient();
      for (final change in [
        {'requestId': 'another'},
        {'featureRevision': 'unknown'},
        {'preprocessRevision': 'unknown'},
        {'inputSha': 'wrong'},
      ]) {
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => {
            ...Map<String, Object?>.from(call.arguments as Map),
            'status': 'ok',
            'distances': [0],
            ...change,
          },
        );
        await expectLater(
          c.compare(Uint8List.fromList([1]), [
            Uint8List.fromList([2]),
          ]),
          throwsA(isA<LandmarkFailure>()),
        );
      }
      c.dispose();
    },
  );
  test(
    'cancel acknowledgement cannot block lifecycle shutdown indefinitely',
    () async {
      final entered = Completer<void>(),
          reply = Completer<Object?>(),
          cancelReply = Completer<Object?>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'cancel') return cancelReply.future;
        entered.complete();
        return reply.future;
      });
      final c = RouteLandmarkClient();
      final pending = c.compare(Uint8List.fromList([1]), [
        Uint8List.fromList([2]),
      ]);
      final checked = expectLater(pending, throwsA(isA<LandmarkFailure>()));
      await entered.future;
      await c.cancel().timeout(const Duration(seconds: 1));
      reply.complete(null);
      await checked;
      cancelReply.complete(null);
      c.dispose();
    },
  );
  Map<String, Uint8List> mallRefs(int count) => {
    for (var i = 0; i < count; i++)
      'floor-${i ~/ 64}-view-$i': Uint8List.fromList([i]),
  };

  test(
    'M2 same immutable live feature compares both full batches globally',
    () async {
      final client = RouteLandmarkClient();
      addTearDown(client.dispose);
      final query = Uint8List.fromList([240, 3]);
      final refs = mallRefs(128);
      final expectedHash = sha256.convert(query).toString();
      final counts = <int>[], hashes = <String>[], requestIds = <String>{};
      var checks = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final a = Map<String, Object?>.from(call.arguments as Map);
        final values = (a['references'] as List).cast<Uint8List>();
        counts.add(values.length);
        hashes.add(a['inputSha'] as String);
        requestIds.add(a['requestId'] as String);
        expect(a['query'], [240, 3]);
        return {
          ...a,
          'status': 'ok',
          'distances': values
              .map(
                (v) => v[0] == 0
                    ? 3.0
                    : v[0] == 127
                    ? 3.5
                    : 20.0,
              )
              .toList(),
        };
      });
      final result = await client.compareMallGlobal(
        query,
        refs,
        isCurrent: () async {
          if (++checks == 1) {
            // Caller modifications after start cannot change the captured feature,
            // reference order or rival set.
            query[0] = 1;
            refs.values.last[0] = 1;
            refs.remove(refs.keys.first);
          }
          return true;
        },
      );
      expect(counts, [64, 64]);
      expect(requestIds.length, 2);
      expect(hashes, [expectedHash, expectedHash]);
      expect(checks, 3);
      expect(result.length, 128);
      expect(result['floor-0-view-0'], 3.0);
      expect(result['floor-1-view-127'], 3.5);
      // The second-floor rival must prevent first-batch false localization.
      expect(MallNavigation.matchViews(result, result.keys), (null, true));
      expect(() => result.clear(), throwsUnsupportedError);
    },
  );

  test('M2 mall bounds and non-mall cap are independent', () async {
    final client = RouteLandmarkClient();
    addTearDown(client.dispose);
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final a = Map<String, Object?>.from(call.arguments as Map);
      calls++;
      final count = (a['references'] as List).length;
      return {...a, 'status': 'ok', 'distances': List.filled(count, 1.0)};
    });
    final query = Uint8List.fromList([1]);
    final invalid = throwsA(
      isA<LandmarkFailure>().having((e) => e.code, 'code', 'invalid'),
    );
    await expectLater(
      client.compareMallGlobal(
        query,
        mallRefs(129),
        isCurrent: () async => true,
      ),
      invalid,
    );
    await expectLater(
      client.compare(query, mallRefs(65).values.toList()),
      invalid,
    );
    expect(calls, 0);
    expect(
      (await client.compareMallGlobal(
        query,
        mallRefs(65),
        isCurrent: () async => true,
      )).length,
      65,
    );
    expect(calls, 2);
    expect(
      (await client.compare(query, mallRefs(64).values.toList())).length,
      64,
    );
    expect(calls, 3);
  });

  for (final expiresAfter in [1, 2, 3]) {
    test(
      'M2 stale view or lease at checkpoint $expiresAfter returns no partial map',
      () async {
        final client = RouteLandmarkClient();
        addTearDown(client.dispose);
        var checks = 0, calls = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          final a = Map<String, Object?>.from(call.arguments as Map);
          calls++;
          return {
            ...a,
            'status': 'ok',
            'distances': List.filled((a['references'] as List).length, 1.0),
          };
        });
        await expectLater(
          client.compareMallGlobal(
            Uint8List.fromList([1]),
            mallRefs(128),
            isCurrent: () async => ++checks < expiresAfter,
          ),
          throwsA(
            isA<LandmarkFailure>().having((e) => e.code, 'code', 'stale'),
          ),
        );
        expect(calls, expiresAfter - 1);
      },
    );
  }

  test(
    'M2 failure or malformed second batch discards whole observation',
    () async {
      for (final broken in ['failed', 'partial', 'nan', 'wrongIdentity']) {
        final client = RouteLandmarkClient();
        var calls = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          final a = Map<String, Object?>.from(call.arguments as Map);
          final n = (a['references'] as List).length;
          if (++calls == 2) {
            return {
              ...a,
              'status': broken == 'failed' ? 'invalid' : 'ok',
              'distances': broken == 'partial'
                  ? <double>[]
                  : List.filled(n, broken == 'nan' ? double.nan : 1.0),
              if (broken == 'wrongIdentity') 'requestId': 'another-batch',
            };
          }
          return {...a, 'status': 'ok', 'distances': List.filled(n, 1.0)};
        });
        await expectLater(
          client.compareMallGlobal(
            Uint8List.fromList([1]),
            mallRefs(65),
            isCurrent: () async => true,
          ),
          throwsA(isA<LandmarkFailure>()),
        );
        expect(calls, 2);
        client.dispose();
      }
    },
  );

  test('M2 cancellation between batches cannot start a new batch or interleave compare', () async {
    final client = RouteLandmarkClient();
    addTearDown(client.dispose);
    var calls = 0, checks = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final a = Map<String, Object?>.from(call.arguments as Map);
      calls++;
      return {
        ...a,
        'status': 'ok',
        'distances': List.filled((a['references'] as List).length, 1.0),
      };
    });
    final query = Uint8List.fromList([1]);
    await expectLater(
      client.compareMallGlobal(
        query,
        mallRefs(128),
        isCurrent: () async {
          if (++checks == 2) {
            await expectLater(
              client.compare(query, [query]),
              throwsA(
                isA<LandmarkFailure>().having((e) => e.code, 'code', 'busy'),
              ),
            );
            await client.cancel();
          }
          return true;
        },
      ),
      throwsA(
        isA<LandmarkFailure>().having((e) => e.code, 'code', 'cancelled'),
      ),
    );
    expect(calls, 1);
    expect(await client.compare(query, [query]), [1.0]);
  });
}
