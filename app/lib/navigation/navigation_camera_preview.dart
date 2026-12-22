import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../settings/app_settings.dart';

import '../overlay/box_painter.dart';
import '../vision/detection.dart';
import '../vision/recognition_session.dart';
import '../vision/vision_preview.dart';

class NavigationCameraPreview extends StatelessWidget {
  const NavigationCameraPreview({
    super.key,
    required this.session,
    this.preview,
  });

  final RecognitionSession session;
  final Widget? preview;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) => Stack(
      fit: StackFit.expand,
      children: [
        preview ?? const VisionPreview(),
        if (session.source != null && session.frame != null)
          CustomPaint(
            painter: DetectionBoxPainter(
              mapped: mapDetectionsToScreen(
                detections: session.frame?.detections ?? [],
                fit: DisplayFit.contain(
                  frame: session.source!.frameSize,
                  view: constraints.biggest,
                ),
              ),
              showLabels: false,
            ),
          ),
      ],
    ),
  );
}

/// The switch is the trip preference. The status reports actual availability.
class WalkingRecognitionControls extends StatelessWidget {
  const WalkingRecognitionControls({
    super.key,
    required this.session,
    required this.settings,
    required this.enabled,
    required this.onChanged,
    this.title = '導航時辨識',
  });
  final RecognitionSession session;
  final AppSettings settings;
  final bool enabled;
  final ValueChanged<bool>? onChanged;
  final String title;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (_, _) => _controls(context),
  );

  Widget _controls(BuildContext context) {
    String tr(String text) => appText(text, settings.language);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          title: Text(tr(title)),
          value: enabled,
          onChanged: onChanged == null
              ? null
              : (value) {
                  settings.setNavigationRecognition(value);
                  onChanged!(value);
                },
          subtitle: Text(tr('導航提示優先；辨識結果不排隊。')),
        ),
        if (settings.recognitionSaveFailed)
          Semantics(
            liveRegion: true,
            child: Text(
              settings.language == AppLanguage.english
                  ? 'Could not save. This choice applies until you close the app.'
                  : '未能儲存。今次選擇會保留至關閉程式。',
            ),
          ),
        if (enabled) ...[
          Text(
            tr(
              session.ready && session.frame == null
                  ? '正在等候物件辨識畫面。'
                  : session.status,
            ),
          ),
          if (session.failureNotice != null)
            OutlinedButton(onPressed: session.retry, child: Text(tr('重試物件辨識'))),
          TextButton.icon(
            icon: Icon(
              settings.objectSpeech ? Icons.volume_up : Icons.volume_off,
            ),
            onPressed: () => settings.setObjectSpeech(!settings.objectSpeech),
            label: Text(tr(settings.objectSpeech ? '關閉物件播報' : '開啟物件播報')),
          ),
        ],
      ],
    );
  }
}

/// Available even when object recognition is off or unsupported.
class NavigationDetailControl extends StatelessWidget {
  const NavigationDetailControl({super.key, required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (_, _) {
      final english = settings.language == AppLanguage.english;
      String t(String zh, String en) => english ? en : zh;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(header: true, child: Text(t('導航播報詳略', 'Guidance detail'))),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final detail in NavigationDetail.values)
                ChoiceChip(
                  label: Text(
                    detail == NavigationDetail.concise
                        ? t('精簡導航', 'Concise guidance')
                        : t('詳細導航', 'Detailed guidance'),
                  ),
                  selected: settings.navigationDetail == detail,
                  onSelected: (_) => settings.setNavigationDetail(detail),
                ),
            ],
          ),
          Text(
            t(
              '所有轉彎、樓層、停低及重新定位提示都會保留。',
              'Turn, floor, stop and position recovery cues are always retained.',
            ),
          ),
          if (settings.navigationDetailSaveFailed)
            Semantics(
              liveRegion: true,
              child: Text(
                t(
                  '未能儲存。今次選擇會保留至關閉程式。',
                  'Could not save. This choice applies until you close the app.',
                ),
              ),
            ),
        ],
      );
    },
  );
}
