import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../ui/app_theme.dart';
import 'outdoor_recorder.dart';
import 'outdoor_track.dart';

/// A background map driven by the recorder's filtered observations.
class OutdoorRecordingMap extends StatefulWidget {
  const OutdoorRecordingMap({
    super.key,
    required this.recorder,
    required this.english,
  });

  final OutdoorRecorder recorder;
  final bool english;
  static const viewType = 'hk.pathguide/outdoor-recording/map';

  @override
  State<OutdoorRecordingMap> createState() => _OutdoorRecordingMapState();
}

class _OutdoorRecordingMapState extends State<OutdoorRecordingMap> {
  MethodChannel? _channel;
  bool _browsing = false;
  OutdoorPoint? _position;
  int _pointCount = -1;
  OutdoorMark? _lastMark;
  bool? _english;

  @override
  void didUpdateWidget(OutdoorRecordingMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync({bool initial = false}) {
    final channel = _channel;
    if (channel == null) return;
    final recorder = widget.recorder;
    final position = recorder.currentPosition;
    final lastMark = recorder.marks.lastOrNull;
    final changes = <String, Object?>{
      if (initial || position != _position)
        'position': position == null
            ? null
            : {...position.coordinate.toMap(), 'accuracy': position.accuracy},
      if (initial || recorder.pointCount != _pointCount)
        'segments': [
          for (final segment in recorder.recordedSegments)
            [for (final coordinate in segment) coordinate.toMap()],
        ],
      if (initial || lastMark != _lastMark || widget.english != _english)
        'marks': [
          for (final mark in recorder.marks)
            {
              ...mark.point.coordinate.toMap(),
              'label': widget.english ? mark.kind.en : mark.kind.zh,
            },
        ],
    };
    if (changes.isEmpty) return;
    _pointCount = recorder.pointCount;
    _lastMark = lastMark;
    _position = position;
    _english = widget.english;
    channel.invokeMethod<void>('update', changes);
  }

  @override
  Widget build(BuildContext context) {
    final position = widget.recorder.currentPosition;
    final coordinate = position?.coordinate;
    final en = widget.english;
    final String label;
    if (coordinate == null) {
      label = en ? 'Map. Current location unavailable.' : '地圖，目前位置未能確認。';
    } else {
      final lat = coordinate.latitude.toStringAsFixed(5);
      final lon = coordinate.longitude.toStringAsFixed(5);
      final metres = position!.accuracy.round();
      label = en
          ? 'Current location. Latitude $lat, longitude $lon. GPS accuracy $metres metres.'
          : '目前位置，緯度 $lat，經度 $lon。GPS 定位精度 $metres 米。';
    }
    final native =
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS &&
        widget.recorder.pointCount > 0;
    return Stack(
      fit: StackFit.expand,
      children: [
        Semantics(
          container: true,
          image: true,
          label: label,
          excludeSemantics: true,
          child: ColoredBox(
            color: AppColors.surfaceRaised,
            child: native
                ? Listener(
                    onPointerDown: (_) {
                      final channel = _channel;
                      if (!_browsing && channel != null) {
                        setState(() => _browsing = true);
                        channel.invokeMethod<void>('update', {
                          'cameraAction': 'browse',
                        });
                      }
                    },
                    child: UiKitView(
                      viewType: OutdoorRecordingMap.viewType,
                      gestureRecognizers: {
                        Factory<OneSequenceGestureRecognizer>(
                          EagerGestureRecognizer.new,
                        ),
                      },
                      onPlatformViewCreated: (id) {
                        if (!mounted) return;
                        _channel = MethodChannel(
                          '${OutdoorRecordingMap.viewType}/$id',
                        );
                        _sync(initial: true);
                      },
                    ),
                  )
                : const SizedBox.expand(),
          ),
        ),
        if (native && _browsing)
          Align(
            alignment: Alignment.centerRight,
            child: Material(
              color: AppColors.surface,
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: en ? 'Follow current location' : '跟隨目前位置',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: position == null
                    ? null
                    : () {
                        setState(() => _browsing = false);
                        _channel?.invokeMethod<void>('update', {
                          'cameraAction': 'follow',
                        });
                      },
                icon: const Icon(Icons.my_location),
              ),
            ),
          ),
      ],
    );
  }
}
