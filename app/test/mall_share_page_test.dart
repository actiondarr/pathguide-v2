import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_page.dart';
import 'package:pathguide/mall/mall_store.dart';
import 'package:pathguide/settings/app_settings.dart';

import 'captured_route_store_test.dart' show TestVault;
import 'mall_page_test.dart' show waitFor, tapLabel;
import 'support/mall_fixture.dart';
import 'support/pump_real_io.dart';

void main() {
  testWidgets(
    'manager exports via Files; recipient previews, cancels and saves a separate verified map',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const files = MethodChannel('hk.pathguide/route_storage'),
          landmark = MethodChannel('hk.pathguide/route_landmark');
      Uint8List? exported;
      var fileWrites = 0, analyses = 0;
      messenger.setMockMethodCallHandler(files, (call) async {
        if (call.method == 'exportMallPackage') {
          fileWrites++;
          exported = (call.arguments as Map)['bytes'] as Uint8List;
          return true;
        }
        if (call.method == 'pickMallPackage') {
          return exported;
        }
        throw MissingPluginException();
      });
      messenger.setMockMethodCallHandler(landmark, (call) async {
        if (call.method == 'cancel') return true;
        expect(call.method, 'analyze');
        final args = call.arguments as Map;
        expect(args['includeText'], false);
        final feature = Uint8List.fromList(
          sha256.convert(args['jpeg'] as Uint8List).bytes,
        );
        analyses++;
        return {
          ...args,
          'status': 'ok',
          'feature': feature,
          'text': <String>[],
          'featureSha': sha256.convert(feature).toString(),
          'ocrRevision': 3,
          'manualFloorConfirmationRequired': true,
        };
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(files, null);
        messenger.setMockMethodCallHandler(landmark, null);
      });
      final (parent, store) = (await tester.runAsync(() async {
        final root = await Directory.systemTemp.createTemp('pg71-share-ui-');
        final st = await MallStore.open(root: root, vault: TestVault());
        await st.saveRecording(MallFork().recording);
        return (root, st);
      }))!;
      addTearDown(() => parent.delete(recursive: true));
      await tester.pumpWidget(
        MaterialApp(
          home: MallPage(
            settings: AppSettings.memory(),
            openStore: () async => store,
          ),
        ),
      );
      await waitFor(tester, find.text('分享與接收路網'));
      await tapLabel(tester, '分享與接收路網');
      await tapLabel(tester, '匯出路網去「檔案」');
      await waitFor(tester, find.text('揀要分享嘅路網'));
      await tapLabel(tester, '測試商場');
      expect(find.textContaining('地標相片'), findsOneWidget);
      expect(fileWrites, 0);
      await tapLabel(tester, '揀儲存位置');
      await waitFor(tester, find.text('已匯出路網檔案。'));
      expect(fileWrites, 1);
      await tapLabel(tester, '從「檔案」匯入路網');
      await waitFor(tester, find.text('儲存獨立副本'));
      await tapLabel(tester, '取消');
      expect((await realIoWhilePumping(tester, store.list)).length, 1);
      expect(analyses, 0);
      await tapLabel(tester, '從「檔案」匯入路網');
      await waitFor(tester, find.text('儲存獨立副本'));
      await tapLabel(tester, '儲存獨立副本');
      await waitFor(tester, find.textContaining('可以返回商場導航選用'));
      final entries = await realIoWhilePumping(tester, store.list);
      expect(entries.length, 2);
      expect(entries.map((e) => e.id).toSet().length, 2);
      expect(analyses, 8);
      await tester.pageBack();
      await tester.pump(const Duration(milliseconds: 350));
      await waitFor(
        tester,
        find.text(entries.firstWhere((e) => e.id != MallFork.id).name),
      );
    },
  );
}
