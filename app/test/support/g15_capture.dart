import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:pathguide/ui/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';

const g15CaptureFolder = String.fromEnvironment('PATHGUIDE_G15_CAPTURE');
var _fontsReady = false;

Future<ThemeData?> g15CaptureTheme(
  WidgetTester tester, {
  bool measureRealLayout = false,
}) async {
  // Flutter's default test font (Ahem) uses same-width square glyphs.
  // For an actual viewport-fit assertion use readable system font metrics,
  // independently of whether we're also saving a screenshot.
  if (g15CaptureFolder.isEmpty && !measureRealLayout) return null;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(430, 932);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final theme = buildAppTheme();
  final snapshotFont = Platform.isMacOS
      ? '/System/Library/Fonts/STHeiti Light.ttc'
      : Platform.isLinux
      ? '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc'
      : null;
  if (snapshotFont == null || !File(snapshotFont).existsSync()) {
    if (measureRealLayout) {
      throw StateError(
        'Viewport-fit validation requires the local CJK system font: $snapshotFont',
      );
    }
    return theme;
  }
  if (!_fontsReady) {
    await tester.runAsync(() async {
      final font = FontLoader('G15Snapshot')
        ..addFont(File(snapshotFont).readAsBytes().then(ByteData.sublistView));
      await font.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    });
    _fontsReady = true;
  }
  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: 'G15Snapshot'),
    primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: 'G15Snapshot'),
  );
}

/// Actual Flutter render of the running widget test. Native camera/phone
/// content injected by the test remains labeled as fixture evidence.
Future<void> captureG15(WidgetTester tester, String label) async {
  const folder = g15CaptureFolder;
  if (folder.isEmpty) return;
  await tester.pump();
  final view = tester.binding.renderViews.single;
  final layer = view.debugLayer;
  if (layer is! OffsetLayer) {
    throw StateError('Cannot obtain Flutter render layer');
  }
  await tester.runAsync(() async {
    final image = await layer
        .toImage(Offset.zero & view.size)
        .timeout(const Duration(seconds: 8));
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw StateError('Could not encode Flutter frame');
      await Directory(folder).create(recursive: true);
      await File('$folder/$label.png').writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
