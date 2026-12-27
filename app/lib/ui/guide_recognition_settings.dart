import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../settings/app_settings.dart';
import '../settings/recognition_copy.dart';
import 'guide_design.dart';

/// Shared runtime preferences only. Opening or closing never starts a camera,
/// calls a service, or replays a navigation cue.
class GuideRecognitionSettingsAction extends StatefulWidget {
  const GuideRecognitionSettingsAction({
    super.key,
    required this.settings,
    this.tripRecognition,
    this.onTripRecognitionChanged,
    this.sessionSpeech,
    this.onSessionSpeechChanged,
    this.sessionControls,
    this.onOpen,
    this.onClose,
    this.asMenuItem = false,
    required this.sceneConfigured,
  });
  final AppSettings settings;
  final bool Function()? tripRecognition;
  final VoidCallback? onTripRecognitionChanged;
  final bool Function()? sessionSpeech;
  final ValueChanged<bool>? onSessionSpeechChanged;
  final WidgetBuilder? sessionControls;
  final VoidCallback? onOpen, onClose;
  final bool sceneConfigured, asMenuItem;
  @override
  State<GuideRecognitionSettingsAction> createState() =>
      _GuideRecognitionSettingsActionState();
}

class _GuideRecognitionSettingsActionState
    extends State<GuideRecognitionSettingsAction> {
  final _button = GlobalKey();
  final _focus = FocusNode();
  bool _opened = false;
  String t(String zh, String en) =>
      widget.settings.language == AppLanguage.english ? en : zh;
  Future<void> _open() async {
    if (_opened) return;
    _opened = true;
    final settings = widget.settings;
    final copy = RecognitionCopy(settings.language);
    final route = ModalBottomSheetRoute<void>(
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        top: false,
        child: FractionallySizedBox(
          heightFactor: .88,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Semantics(
                  header: true,
                  child: Text(
                    t('辨識設定', 'Recognition settings'),
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                ),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: settings,
                  builder: (_, _) => StatefulBuilder(
                    builder: (_, refresh) {
                      final blocked = copy.blockedSpeech(
                        objectsOn: settings.objectSpeech,
                        sessionOn: widget.sessionSpeech?.call(),
                        navigationOn: widget.tripRecognition?.call(),
                      );
                      return ListView(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        children: [
                          if (widget.sessionSpeech != null)
                            SwitchListTile(
                              key: const ValueKey('runtime-session-speech'),
                              title: Text(copy.session),
                              subtitle: Text(copy.sessionHint),
                              value: widget.sessionSpeech!(),
                              onChanged: widget.onSessionSpeechChanged == null
                                  ? null
                                  : (value) {
                                      widget.onSessionSpeechChanged!(value);
                                      refresh(() {});
                                    },
                            ),
                          if (widget.tripRecognition != null)
                            SwitchListTile(
                              key: const ValueKey('runtime-trip-recognition'),
                              title: Text(copy.navigation),
                              subtitle: Text(copy.navigationHint),
                              value: widget.tripRecognition!(),
                              onChanged: widget.onTripRecognitionChanged == null
                                  ? null
                                  : (value) {
                                      settings.setNavigationRecognition(value);
                                      widget.onTripRecognitionChanged!();
                                    },
                            ),
                          if (settings.recognitionSaveFailed &&
                              widget.tripRecognition != null)
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                t(
                                  '未能儲存。今次選擇會保留至關閉程式。',
                                  'Could not save. This choice applies until you close the app.',
                                ),
                              ),
                            ),
                          SwitchListTile(
                            key: const ValueKey('runtime-object-speech'),
                            title: Text(copy.objects),
                            subtitle: Text(copy.objectsHint),
                            value: settings.objectSpeech,
                            onChanged: settings.setObjectSpeech,
                          ),
                          if (blocked != null)
                            Semantics(
                              key: const ValueKey('runtime-speech-blocked'),
                              liveRegion: true,
                              child: Text(blocked),
                            ),
                          if (widget.sessionControls != null)
                            widget.sessionControls!(ctx),
                          Text(
                            copy.speed,
                            style: Theme.of(ctx).textTheme.titleMedium,
                          ),
                          Text(copy.speedHint),
                          RadioGroup<SpeechSpeed>(
                            groupValue: settings.speechSpeed,
                            onChanged: (value) {
                              if (value != null) settings.setSpeechSpeed(value);
                            },
                            child: Column(
                              children: [
                                for (final (speed, zh, en) in const [
                                  (SpeechSpeed.slow, '0.8 倍速', '0.8×'),
                                  (SpeechSpeed.normal, '1 倍速', '1×'),
                                  (SpeechSpeed.fast, '1.2 倍速', '1.2×'),
                                ])
                                  RadioListTile(
                                    value: speed,
                                    title: Text(t(zh, en)),
                                  ),
                              ],
                            ),
                          ),
                          Text(
                            copy.sceneDetail,
                            style: Theme.of(ctx).textTheme.titleMedium,
                          ),
                          Text(
                            widget.sceneConfigured
                                ? t(
                                    '只設定日後描述嘅資訊量；仍需相機就緒及服務可用，唔會喺呢度發出請求。',
                                    'Sets detail for future descriptions only; camera readiness and service access are required. No request is sent here.',
                                  )
                                : t(
                                    '目前版本或裝置未啟用場景描述；可保留偏好，唔會開啟服務。',
                                    'Scene descriptions are not enabled on this build or device. Your preference is retained without enabling the service.',
                                  ),
                          ),
                          RadioGroup<SceneDetail>(
                            groupValue: settings.sceneDetail,
                            onChanged: (value) {
                              if (value != null) settings.setSceneDetail(value);
                            },
                            child: Column(
                              children: [
                                for (final detail in SceneDetail.values)
                                  RadioListTile(
                                    value: detail,
                                    title: Text(copy.detailChoice(detail)),
                                  ),
                              ],
                            ),
                          ),
                          ListTile(
                            title: Text(t('碰撞預警', 'Collision warnings')),
                            subtitle: Text(
                              t(
                                '本畫面未有可靠嘅碰撞量測。',
                                'Reliable collision measurements are unavailable here.',
                              ),
                            ),
                          ),
                          ListTile(
                            title: Text(t('路面通行提示', 'Surface guidance')),
                            subtitle: Text(
                              t(
                                '本畫面未能可靠判斷路面通行。',
                                'Reliable surface accessibility is unavailable here.',
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton(
                  key: const ValueKey('runtime-recognition-done'),
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(t('完成', 'Done')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    widget.onOpen?.call();
    try {
      await Navigator.of(context).push(route);
      await route.completed;
    } finally {
      _opened = false;
      if (mounted) widget.onClose?.call();
    }
    if (!mounted) return;
    _focus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && MediaQuery.accessibleNavigationOf(context)) {
        _button.currentContext?.findRenderObject()?.sendSemanticsEvent(
          const FocusSemanticEvent(),
        );
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final compact =
        MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(16) > 22;
    if (widget.asMenuItem) {
      return OutlinedButton.icon(
        key: _button,
        focusNode: _focus,
        onPressed: _open,
        icon: const Icon(Icons.tune),
        label: Text(t('辨識設定', 'Recognition settings')),
      );
    }
    return GuideRoundAction(
      key: _button,
      focusNode: _focus,
      icon: Icons.tune,
      label: t('辨識設定', 'Recognition settings'),
      visibleLabel: compact ? t('辨識設定', 'Settings') : null,
      onPressed: _open,
    );
  }
}
