import 'dart:async';

import '../l10n/app_language.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../settings/app_settings.dart';
import '../settings/recognition_copy.dart';
import '../feedback/feedback_page.dart';
import 'app_theme.dart';
import 'demo_page.dart';
import 'task_home_page.dart';
import 'usage_guide.dart';
import 'developer_testing_page.dart';
import 'task_introduction.dart';
import '../route_memory/route_capture_page.dart';
import '../account/account_ui.dart';
import '../chat/chat_page.dart';
import '../mall/mall_page.dart';
import '../navigation/navigation_page.dart';
import '../navigation/navigation_hub_page.dart';
import '../navigation/destination_store.dart';
import '../navigation/navigation_models.dart';
import '../navigation/navigation_services.dart';
import '../outdoor_routes/outdoor_recording_page.dart';
import '../outdoor_routes/outdoor_route_list.dart';
import '../outdoor_routes/outdoor_route_store.dart';
import '../outdoor_routes/outdoor_track.dart';
import '../route_memory/route_package.dart';
import '../indoor/graph_replay_page.dart';
import '../depth/depth_page.dart';
import '../route_memory/route_memory_contract.dart';
import '../route_memory/route_memory_mock_page.dart';

enum AppSection {
  home,
  explore,
  navigation,
  outdoor,
  settings,
  developer,
  visionDiagnostics,
}

/// Main product shell. Outgoing tasks are disposed before another task opens.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    this.initialSection = AppSection.home,
    this.initialVisionMode = SourceMode.camera,
    required this.settings,
    this.openOutdoorStore,
    this.outdoorReplayBuilder,
    this.destinationStore,
  });

  final AppSection initialSection;
  final SourceMode initialVisionMode;
  final AppSettings settings;
  final Future<OutdoorRouteStore> Function()? openOutdoorStore;
  final DestinationStore? destinationStore;
  final Widget Function(RouteSnapshot, OutdoorReplayDirection, bool)?
  outdoorReplayBuilder;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late AppSection _section = widget.initialSection;

  bool _accountVisible = false;
  bool _menuVisible = false;
  bool _graphVisible = false;
  bool _depthVisible = false;
  bool _routeMemoryVisible = false;
  final _routeMemory = RouteMemoryController();

  @override
  void dispose() {
    _routeMemory.dispose();
    super.dispose();
  }

  bool _navigationTask = false, _confirmingNavigationExit = false;
  SavedDestination? _initialMapFavourite;
  late final DestinationStore _destinationStore =
      widget.destinationStore ?? SecureDestinationStore();

  void _openMapFavourite(SavedDestination item) {
    if (_section != AppSection.navigation) return;
    _initialMapFavourite = item;
    unawaited(_select(AppSection.outdoor));
  }

  Future<void> _select(AppSection section) async {
    if (_section == section &&
        !_accountVisible &&
        !_menuVisible &&
        !_graphVisible &&
        !_depthVisible &&
        !_routeMemoryVisible) {
      return;
    }
    if (_section == AppSection.outdoor &&
        _navigationTask &&
        section != _section) {
      if (_confirmingNavigationExit) return;
      setState(() => _confirmingNavigationExit = true);
      final leave = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const AppText('結束導航並離開？'),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const AppText('繼續導航'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const AppText('確認結束'),
            ),
          ],
        ),
      );
      if (mounted) setState(() => _confirmingNavigationExit = false);
      if (leave != true || !mounted) return;
    }
    _navigationTask = false;
    if (section != AppSection.outdoor) _initialMapFavourite = null;
    _routeMemory.pause();
    setState(() {
      _section = section;
      _accountVisible = false;
      _menuVisible = false;
      _graphVisible = false;
      _depthVisible = false;
      _routeMemoryVisible = false;
    });
  }

  bool _openingTask = false;
  Future<void> _openTask(AppTask task, VoidCallback open) async {
    if (_openingTask) return;
    _openingTask = true;
    try {
      if (!widget.settings.hasTaskIntroduction(task)) {
        final proceed = await showTaskIntroduction(context, task);
        if (proceed != true || !mounted) return;
        await widget.settings.completeTaskIntroduction(task);
      }
      if (mounted) open();
    } finally {
      _openingTask = false;
    }
  }

  int _favouriteHubRefresh = 0;

  Future<void> _openOutdoorLibrary({
    OutdoorRouteListMode mode = OutdoorRouteListMode.ready,
    bool startFavoritesImmediately = false,
  }) => Navigator.of(context)
      .push<void>(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(
              title: mode == OutdoorRouteListMode.drafts
                  ? Text(
                      widget.settings.language == AppLanguage.english
                          ? 'Outdoor drafts'
                          : '戶外草稿',
                    )
                  : mode == OutdoorRouteListMode.ready
                  ? Text(
                      widget.settings.language == AppLanguage.english
                          ? 'Follow a familiar route'
                          : '照熟路行',
                    )
                  : const AppText('已錄戶外路線'),
            ),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  OutdoorRouteList(
                    settings: widget.settings,
                    showHeading: false,
                    onSearchDestination: () {
                      Navigator.of(context).pop();
                      unawaited(_select(AppSection.outdoor));
                    },
                    mode: mode,
                    startFavoritesImmediately: startFavoritesImmediately,
                    onFinished: _finishAndGoHome,
                    openStore: widget.openOutdoorStore,
                    directionalReplayBuilder: widget.outdoorReplayBuilder,
                  ),
                ],
              ),
            ),
          ),
        ),
      )
      .then<void>((_) {
        if (mounted) setState(() => _favouriteHubRefresh++);
      });

  bool get _outdoorTracksSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<void> _openOutdoorRecorder() async {
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => OutdoorRecordingPage(settings: widget.settings),
      ),
    );
    if (mounted && message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _openRouteManagement() => Navigator.of(context)
      .push<void>(
        MaterialPageRoute(
          builder: (context) => RouteManagementPage(
            settings: widget.settings,
            onRecordOutdoor: _openOutdoorRecorder,
            onRecordIndoor: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => MallPage(
                  settings: widget.settings,
                  management: true,
                  managementHeading: MallManagementHeading.record,
                ),
              ),
            ),
            onManageOutdoor: () =>
                _openOutdoorLibrary(mode: OutdoorRouteListMode.all),
            onManageMall: _openMallManagement,
            onManageFloorLift: () =>
                _openMallManagement(focus: MallManagementFocus.floorsAndLifts),
            onOutdoorDrafts: () =>
                _openOutdoorLibrary(mode: OutdoorRouteListMode.drafts),
            onIndoorDrafts: () =>
                _openMallManagement(focus: MallManagementFocus.drafts),
          ),
        ),
      )
      .then<void>((_) {
        if (mounted) setState(() => _favouriteHubRefresh++);
      });

  void _openMallManagement({
    MallManagementFocus focus = MallManagementFocus.all,
  }) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => MallPage(
        settings: widget.settings,
        managementFocus: focus,
        managementHeading: switch (focus) {
          MallManagementFocus.all => MallManagementHeading.maps,
          MallManagementFocus.floorsAndLifts =>
            MallManagementHeading.floorsAndLifts,
          MallManagementFocus.drafts => MallManagementHeading.drafts,
        },
      ),
    ),
  );

  void _openIndoorNavigation() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => MallPage(
        settings: widget.settings,
        management: false,
        onFinished: _finishAndGoHome,
      ),
    ),
  );

  Future<MallPlan?> _chooseIndoor() => Navigator.of(context).push<MallPlan>(
    MaterialPageRoute(
      builder: (_) => MallPage(settings: widget.settings, planning: true),
    ),
  );

  void _continueIndoor(MallPlan? plan, bool recognize) {
    if (!mounted || _section != AppSection.outdoor || _navigationTask) return;
    _select(AppSection.navigation);
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => MallPage(
          settings: widget.settings,
          initialPlan: plan,
          fromOutdoor: true,
          recognize: recognize,
          onFinished: _finishAndGoHome,
        ),
      ),
    );
  }

  void _finishAndGoHome() {
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _navigationTask = false;
    unawaited(_select(AppSection.home));
  }

  void _openAccount() => setState(() => _accountVisible = true);

  Widget _page() => switch (_section) {
    AppSection.home => TaskHomePage(
      onExplore: () =>
          _openTask(AppTask.recognition, () => _select(AppSection.explore)),
      onNavigation: () =>
          _openTask(AppTask.navigation, () => _select(AppSection.navigation)),
      onSettings: () => _select(AppSection.settings),
      onHelp: () => showUsageGuide(context),
      onMenu: () => setState(() {
        _menuVisible = true;
      }),
    ),
    AppSection.explore => DemoPage(
      initialMode: widget.initialVisionMode,
      settings: widget.settings,
      onBack: () => _select(AppSection.home),
    ),
    AppSection.navigation => NavigationHubPage(
      settings: widget.settings,
      onOutdoor: () => _select(AppSection.outdoor),
      onFamiliar: _outdoorTracksSupported
          ? () => _openOutdoorLibrary(startFavoritesImmediately: true)
          : null,
      favouriteShortcuts: _outdoorTracksSupported
          ? OutdoorRouteList(
              key: ValueKey(('favourite-hub-shortcut', _favouriteHubRefresh)),
              settings: widget.settings,
              showHeading: false,
              mode: OutdoorRouteListMode.ready,
              favoriteShortcutLimit: 3,
              recentShortcutLimit: 2,
              startFavoritesImmediately: true,
              onFinished: _finishAndGoHome,
              openStore: widget.openOutdoorStore,
              directionalReplayBuilder: widget.outdoorReplayBuilder,
            )
          : null,
      mapFavouriteShortcuts:
          !kIsWeb &&
              (defaultTargetPlatform == TargetPlatform.iOS ||
                  defaultTargetPlatform == TargetPlatform.android)
          ? MapFavouriteShortcuts(
              settings: widget.settings,
              store: _destinationStore,
              provider: defaultTargetPlatform == TargetPlatform.android
                  ? MapProvider.google
                  : MapProvider.apple,
              onSelected: _openMapFavourite,
            )
          : null,
      onIndoor: _outdoorTracksSupported ? _openIndoorNavigation : null,
      onManage: _outdoorTracksSupported ? _openRouteManagement : null,
      onBack: () => _select(AppSection.home),
    ),
    AppSection.outdoor => NavigationPage(
      settings: widget.settings,
      initialSavedDestination: _initialMapFavourite,
      destinationStore: _destinationStore,
      chooseIndoor: _outdoorTracksSupported ? _chooseIndoor : null,
      onIndoor: _outdoorTracksSupported ? _continueIndoor : null,
      onRecordedRoutes: _outdoorTracksSupported ? _openOutdoorLibrary : null,
      onFinished: _finishAndGoHome,
      onTaskChanged: (active) => _navigationTask = active,
      speechSuspended: _confirmingNavigationExit,
      onBack: () => _select(AppSection.navigation),
    ),
    AppSection.settings => SettingsPage(
      onAccount: _openAccount,
      onBack: () => _select(AppSection.home),
      onDeveloperTesting: () => _select(AppSection.developer),
      onLocalRoutes: _outdoorTracksSupported ? _openRouteManagement : null,
      settings: widget.settings,
    ),
    AppSection.developer => DeveloperTestingPage(
      onBack: () => _select(AppSection.settings),
      onCamera: () => _openTask(
        AppTask.routeCamera,
        () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (routeContext) => RouteCapturePage(
              settings: widget.settings,
              onBack: () => Navigator.of(routeContext).pop(),
            ),
          ),
        ),
      ),
      onRouteMock: () => _openTask(
        AppTask.routeMock,
        () => setState(() => _routeMemoryVisible = true),
      ),
      onReplay: () => _openTask(
        AppTask.landmarkReplay,
        () => setState(() => _graphVisible = true),
      ),
      onDepth: () =>
          _openTask(AppTask.depth, () => setState(() => _depthVisible = true)),
      onVisionDiagnostics: () => _openTask(
        AppTask.visionDiagnostics,
        () => _select(AppSection.visionDiagnostics),
      ),
    ),
    AppSection.visionDiagnostics => DemoPage(
      initialMode: widget.initialVisionMode,
      settings: widget.settings,
      developerControls: true,
      onBack: () => _select(AppSection.developer),
    ),
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // Dispose the outgoing camera immediately. An AnimatedSwitcher would
      // keep it alive (and potentially speaking) during its exit animation.
      body: KeyedSubtree(
        key: ValueKey(
          _routeMemoryVisible
              ? 'route-memory-mock'
              : _depthVisible
              ? 'depth'
              : _graphVisible
              ? 'graph-replay'
              : _menuVisible
              ? 'menu'
              : _accountVisible
              ? 'account'
              : _section,
        ),
        child: _routeMemoryVisible
            ? RouteMemoryMockPage(
                controller: _routeMemory,
                settings: widget.settings,
                onBack: () => setState(() => _routeMemoryVisible = false),
              )
            : _depthVisible
            ? DepthPage(
                settings: widget.settings,
                onBack: () => setState(() => _depthVisible = false),
              )
            : _graphVisible
            ? GraphReplayPage(
                settings: widget.settings,
                onBack: () => setState(() => _graphVisible = false),
              )
            : _menuVisible
            ? ChatPage(
                settings: widget.settings,
                onBack: () => setState(() => _menuVisible = false),
              )
            : _accountVisible
            ? AccountPage(onBack: () => setState(() => _accountVisible = false))
            : _page(),
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    this.onAccount,
    super.key,
    this.onBack,
    this.onDeveloperTesting,
    this.onLocalRoutes,
    required this.settings,
  });

  final VoidCallback? onLocalRoutes;
  final VoidCallback? onBack;
  final VoidCallback? onDeveloperTesting;
  final AppSettings settings;
  final VoidCallback? onAccount;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AppSettings get settings => widget.settings;
  Future<void> _showSpeechSpeedPicker(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .82,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  key: const ValueKey('speech-speed-scroll'),
                  child: AnimatedBuilder(
                    animation: settings,
                    builder: (context, _) => Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Semantics(
                            header: true,
                            child: AppText(
                              '播報速度',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          const SizedBox(height: 6),
                          AppText(
                            '只會調整粵語播報的速度；不會改變音量或音調。',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 12),
                          for (final speed in SpeechSpeed.values)
                            _SpeechSpeedChoice(
                              speed: speed,
                              selected: settings.speechSpeed == speed,
                              language: settings.language,
                              onTap: () async {
                                await settings.setSpeechSpeed(speed);
                                if (sheetContext.mounted) {
                                  Navigator.of(sheetContext).pop();
                                }
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: TextButton(
                  key: const ValueKey('speech-speed-close'),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () => Navigator.of(sheetContext).pop(),
                  child: const AppText('關閉'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: AnimatedBuilder(
        animation: settings,
        builder: (context, _) => ListView(
          key: const ValueKey('settings-page'),
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 28),
          children: <Widget>[
            Row(
              children: [
                if (widget.onBack != null)
                  IconButton(
                    tooltip: context.tr('返回首頁'),
                    onPressed: widget.onBack,
                    icon: const Icon(Icons.arrow_back),
                  ),
                Expanded(
                  child: AppText(
                    '設定',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
                PopupMenuButton<AppLanguage>(
                  key: const ValueKey('app-language'),
                  tooltip: context.tr('語言 / Language'),
                  icon: const Icon(Icons.language),
                  initialValue: settings.language,
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: AppLanguage.chinese,
                      child: Text('繁體中文（香港）'),
                    ),
                    PopupMenuItem(
                      value: AppLanguage.english,
                      child: Text('English'),
                    ),
                  ],
                  onSelected: settings.setLanguage,
                ),
              ],
            ),
            const SizedBox(height: 6),
            AppText(
              '調整語言及語速，查看帳號、教學和私隱。',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () => showUsageGuide(context),
              icon: const Icon(Icons.help_outline),
              label: const AppText('使用教學'),
            ),
            const SizedBox(height: 16),
            _NativeSettingsSection(
              title: '語音及辨識',
              children: <Widget>[
                _NativeSettingsRow(
                  key: const ValueKey<String>('speech-speed-row'),
                  icon: Icons.volume_up_rounded,
                  title: '播報速度',
                  value: settings.speechSpeed.label,
                  semanticLabel: settings.language == AppLanguage.english
                      ? 'Speech speed, currently ${context.tr(settings.speechSpeed.label)}'
                      : '播報速度，目前為 ${settings.speechSpeed.label}',
                  onTap: () => _showSpeechSpeedPicker(context),
                ),
                SwitchListTile(
                  key: const ValueKey('settings-object-speech'),
                  title: Text(RecognitionCopy(settings.language).objects),
                  subtitle: Text(
                    RecognitionCopy(settings.language).objectsHint,
                  ),
                  value: settings.objectSpeech,
                  onChanged: settings.setObjectSpeech,
                ),
                SwitchListTile(
                  key: const ValueKey('settings-walking-recognition'),
                  title: Text(RecognitionCopy(settings.language).navigation),
                  subtitle: Text(
                    RecognitionCopy(settings.language).navigationHint,
                  ),
                  value: settings.navigationRecognition,
                  onChanged: settings.setNavigationRecognition,
                ),
                ListTile(
                  title: Text(RecognitionCopy(settings.language).sceneDetail),
                  subtitle: DropdownButton<SceneDetail>(
                    isExpanded: true,
                    value: settings.sceneDetail,
                    onChanged: (value) {
                      if (value != null) {
                        unawaited(settings.setSceneDetail(value));
                      }
                    },
                    items: [
                      for (final detail in SceneDetail.values)
                        DropdownMenuItem(
                          value: detail,
                          child: Text(
                            RecognitionCopy(settings.language)
                                .detailChoice(detail),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (widget.onAccount != null) ...[
              const SizedBox(height: 16),
              _NativeSettingsSection(
                title: '帳戶及緊急聯絡人',
                children: [AccountEntry(onManage: widget.onAccount!)],
              ),
            ],
            if (widget.onLocalRoutes != null) ...[
              const SizedBox(height: 16),
              _NativeSettingsSection(
                title: '本機資料',
                children: [
                  ListTile(
                    onTap: widget.onLocalRoutes,
                    leading: const Icon(Icons.folder_outlined),
                    title: Text(
                      settings.language == AppLanguage.english
                          ? 'Record & manage routes (companion)'
                          : '錄路及管理（同行者）',
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Semantics(header: true, child: const AppText('問題回饋')),
            SwitchListTile(
              title: Text(
                settings.language == AppLanguage.english
                    ? 'Record feedback'
                    : '記錄回饋',
              ),
              subtitle: Text(
                settings.language == AppLanguage.english
                    ? 'Keep a short local event history. Save a clip with one tap.'
                    : '只喺本機短暫保留事件，可以一撳記低。',
              ),
              value: settings.feedbackEnabled,
              onChanged: settings.setFeedbackEnabled,
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => FeedbackPage(settings: settings),
                ),
              ),
              child: Text(
                settings.language == AppLanguage.english
                    ? 'Saved feedback'
                    : '待處理回饋',
              ),
            ),
            const _NativeSettingsSection(
              title: '私隱',
              children: <Widget>[
                _NativeSettingsRow(
                  icon: Icons.shield_outlined,
                  title: '私隱保障',
                  value: '辨識在裝置處理',
                  semanticLabel:
                      '私隱保障，基本辨識在裝置處理；場景模式使用雲端分析；登入與聯絡資料由 Firebase 保存',
                  detail: '基本辨識不儲存或上傳畫面。若裝置提供場景模式，經你同意並開啟後，App 會在需要更新描述時取相上傳作雲端分析。個人模型照片須另行配置及同意；聯絡資料不加入訓練。',
                ),
              ],
            ),
            if (widget.onDeveloperTesting != null) ...[
              const SizedBox(height: 24),
              OutlinedButton.icon(
                onPressed: widget.onDeveloperTesting,
                icon: const Icon(Icons.science_outlined),
                label: const AppText('開發測試'),
              ),
              const AppText('相機試驗、合成樣例及診斷工具；不提供室內導航。'),
            ],
          ],
        ),
      ),
    );
  }
}

class _SpeechSpeedChoice extends StatelessWidget {
  const _SpeechSpeedChoice({
    required this.speed,
    required this.selected,
    required this.language,
    required this.onTap,
  });

  final SpeechSpeed speed;
  final bool selected;
  final AppLanguage language;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: language == AppLanguage.english
          ? 'Speech speed ${context.tr(speed.label)}${selected ? ', selected' : ''}'
          : '播報速度 ${speed.label}${selected ? '，已選取' : ''}',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected
            ? AppColors.primary.withValues(alpha: 0.13)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: AppText(
                      speed.label,
                      style: const TextStyle(
                        color: AppColors.text,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (selected)
                    const Icon(
                      Icons.check_rounded,
                      color: AppColors.primary,
                      semanticLabel: '已選取',
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NativeSettingsSection extends StatelessWidget {
  const _NativeSettingsSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: AppText(
            title,
            style: const TextStyle(
              color: AppColors.textMuted,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Material(
          color: AppColors.surface,
          shape: RoundedRectangleBorder(
            side: const BorderSide(color: AppColors.border),
            borderRadius: BorderRadius.circular(18),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: <Widget>[
              for (var index = 0; index < children.length; index++) ...<Widget>[
                if (index > 0)
                  const Padding(
                    padding: EdgeInsets.only(left: 49),
                    child: Divider(height: 1, color: AppColors.border),
                  ),
                children[index],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _NativeSettingsRow extends StatelessWidget {
  const _NativeSettingsRow({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    required this.semanticLabel,
    this.detail,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String value;
  final String semanticLabel;
  final String? detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final interactive = onTap != null;
    return Semantics(
      button: interactive,
      label: context.tr(semanticLabel),
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Icon(icon, color: AppColors.primary, size: 21),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 5,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        AppText(
                          title,
                          style: const TextStyle(
                            color: AppColors.text,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (detail != null) ...<Widget>[
                          const SizedBox(height: 3),
                          AppText(
                            detail!,
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 12,
                              height: 1.3,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    flex: 4,
                    child: AppText(
                      value,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        color: value == '開發中'
                            ? AppColors.warning
                            : AppColors.textMuted,
                        fontSize: 15,
                        height: 1.2,
                      ),
                    ),
                  ),
                  if (interactive) ...<Widget>[
                    const SizedBox(width: 3),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.textMuted,
                      size: 25,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
