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
import '../mall/mall_draft_journal.dart';
import '../mall/mall_store.dart';
import '../mall/mall_share_page.dart';
import '../mall/mall_share_invite.dart';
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
    this.navigationMallStore,
    this.recordingMallJournal,
    this.recordingPreview,
    this.inviteInbox,
  });

  final AppSection initialSection;
  final SourceMode initialVisionMode;
  final MallInviteInbox? inviteInbox;
  final AppSettings settings;
  final Future<OutdoorRouteStore> Function()? openOutdoorStore;
  final DestinationStore? destinationStore;

  /// Null in the app. Widget journeys can use an isolated, real saved graph.
  @visibleForTesting
  final Future<MallStore> Function()? navigationMallStore;
  @visibleForTesting
  final Future<MallDraftJournal> Function()? recordingMallJournal;
  @visibleForTesting
  final WidgetBuilder? recordingPreview;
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
  void initState() {
    super.initState();
    widget.inviteInbox?.addListener(_inviteChanged);
  }

  void _inviteChanged() {
    if (mounted) setState(() {});
  }

  bool _inviteOpening = false;
  bool get _safeInvite =>
      mounted &&
      _section == AppSection.home &&
      !_accountVisible &&
      !_menuVisible &&
      !_graphVisible &&
      !_depthVisible &&
      !_routeMemoryVisible &&
      !_navigationTask &&
      ModalRoute.of(context)?.isCurrent == true;
  Future<void> _maybeOpenInvite() async {
    final inbox = widget.inviteInbox;
    if (inbox == null || _inviteOpening || !inbox.hasPending || !_safeInvite) {
      return;
    }
    _inviteOpening = true;
    MallInviteDelivery? delivery;
    try {
      final store =
          await (widget.navigationMallStore?.call() ?? MallStore.open());
      if (!_safeInvite) return;
      delivery = inbox.take(safeToInterrupt: true);
      if (delivery == null) return;
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => MallSharePage(
            settings: widget.settings,
            store: store,
            entries: const [],
            canPublish: false,
            inviteInbox: inbox,
            initialDelivery: delivery,
            inviteCodec: inbox.codec,
          ),
        ),
      );
    } catch (_) {
      /* User can still use the invitation paste action. */
    } finally {
      _inviteOpening = false;
      if (delivery != null) {
        inbox.complete(delivery);
        if (mounted && inbox.hasPending) setState(() {});
      }
    }
  }

  @override
  void dispose() {
    widget.inviteInbox?.removeListener(_inviteChanged);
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
                          ? 'Familiar Routes'
                          : '熟悉路線',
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
            loadDrafts: () async {
              final journal =
                  await (widget.recordingMallJournal?.call() ??
                      MallDraftJournal.open());
              final indoor = (await journal.list()).length;
              final store =
                  await (widget.openOutdoorStore?.call() ??
                      OutdoorRouteStore.open());
              final outdoor = (await store.list()).routes
                  .where((r) => r.problem == null && r.draftVersion != null)
                  .length;
              return (indoor: indoor, outdoor: outdoor);
            },
            onAddDestination: () =>
                _openMallManagement(task: MallCompanionTask.extend),
            onCheckMall: () =>
                _openMallManagement(task: MallCompanionTask.check),
            onUpdateMall: () =>
                _openMallManagement(task: MallCompanionTask.update),
            onRecordOutdoor: _openOutdoorRecorder,
            onRecordIndoor: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => MallPage(
                  settings: widget.settings,
                  management: true,
                  managementHeading: MallManagementHeading.record,
                  offerNewRecording: true,
                  openStore: widget.navigationMallStore,
                  openJournal: widget.recordingMallJournal,
                  previewBuilder: widget.recordingPreview,
                ),
              ),
            ),
            onManageOutdoor: () =>
                _openOutdoorLibrary(mode: OutdoorRouteListMode.all),
            onManageMall: _openMallManagement,
            onShareMall: () => _openMallSharing(context),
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

  Future<void> _openMallSharing(BuildContext requestContext) async {
    try {
      final store =
          await (widget.navigationMallStore?.call() ?? MallStore.open());
      final entries = await store.list();
      if (!mounted ||
          !requestContext.mounted ||
          ModalRoute.of(requestContext)?.isCurrent != true) {
        return;
      }
      await Navigator.of(requestContext).push<void>(
        MaterialPageRoute(
          builder: (_) => MallSharePage(
            settings: widget.settings,
            store: store,
            entries: entries,
            canPublish: true,
          ),
        ),
      );
    } catch (_) {
      if (mounted && requestContext.mounted) {
        ScaffoldMessenger.of(requestContext).showSnackBar(
          SnackBar(
            content: Text(
              widget.settings.language == AppLanguage.english
                  ? 'Could not read saved maps. Retry to share or receive a map.'
                  : '未能讀取已錄路網。請重試分享或接收。',
            ),
          ),
        );
      }
    }
  }

  void _openMallManagement({
    MallManagementFocus focus = MallManagementFocus.all,
    MallCompanionTask? task,
  }) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => MallPage(
        settings: widget.settings,
        managementFocus: focus,
        openStore: widget.navigationMallStore,
        openJournal: widget.recordingMallJournal,
        previewBuilder: widget.recordingPreview,
        companionTask: task,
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
        openStore: widget.navigationMallStore,
        onFinished: _finishAndGoHome,
      ),
    ),
  );

  Future<MallPlan?> _chooseIndoor() => Navigator.of(context).push<MallPlan>(
    MaterialPageRoute(
      builder: (_) => MallPage(settings: widget.settings, planning: true),
    ),
  );

  Future<void> _continueIndoor(MallPlan? plan, bool recognize) async {
    // The outdoor page pauses and retains its destination before invoking
    // this explicitly requested independent indoor trip. Do not replace
    // that controller, even if the indoor picker is cancelled or finished.
    if (!mounted || _section != AppSection.outdoor || !_navigationTask) return;
    final originalRoute = ModalRoute.of(context);
    if (originalRoute == null || !originalRoute.isCurrent) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => MallPage(
          settings: widget.settings,
          initialPlan: plan,
          fromOutdoor: true,
          recognize: recognize,
          onFinished: () {
            if (mounted) {
              Navigator.of(context)
                  .popUntil((route) => identical(route, originalRoute));
            }
          },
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
      onHelp: () => showUsageGuide(context, settings: widget.settings),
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
      openMallStore: widget.navigationMallStore,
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
    if (widget.inviteInbox?.hasPending == true && _safeInvite) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_maybeOpenInvite());
      });
    }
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
                          Text(
                            RecognitionCopy(settings.language).speedHint,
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

  String t(String zh, String en) =>
      settings.language == AppLanguage.english ? en : zh;
  String onOff(bool value) => value ? t('開啟', 'On') : t('關閉', 'Off');
  void _open(String title, List<Widget> Function(BuildContext) contents) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeContext) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SafeArea(
            child: AnimatedBuilder(
              animation: settings,
              builder: (context, _) => SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: contents(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _language() async {
    final value = await showModalBottomSheet<AppLanguage>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final lang in AppLanguage.values)
                ListTile(
                  title: Text(
                    lang == AppLanguage.english ? 'English' : '繁體中文（香港）',
                  ),
                  selected: settings.language == lang,
                  trailing: settings.language == lang
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.pop(ctx, lang),
                ),
            ],
          ),
        ),
      ),
    );
    if (value != null) await settings.setLanguage(value);
  }

  void _feedback() {
    _open(
      t('問題回饋', 'Feedback'),
      (ctx) => [
        _NativeSettingsSection(
          title: t('本機回饋記錄', 'Local feedback'),
          children: [
            SwitchListTile(
              key: const ValueKey('settings-feedback-toggle'),
              title: Text(t('記錄回饋', 'Record feedback')),
              subtitle: Text(
                t(
                  '開啟後暫留最近 45 秒事件。撳「記錄回饋」先會儲存一份。',
                  'Keeps up to 45 seconds of recent events. Tap Record feedback to save a copy.',
                ),
              ),
              value: settings.feedbackEnabled,
              onChanged: settings.setFeedbackEnabled,
            ),
          ],
        ),
        const SizedBox(height: 14),
        _NativeSettingsSection(
          title: t('已儲存資料', 'Saved items'),
          children: [
            _row(
              'settings-feedback-saved',
              t('待處理回饋', 'Saved feedback'),
              () => Navigator.of(ctx).push<void>(
                MaterialPageRoute(
                  builder: (_) => FeedbackPage(settings: settings),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          t(
            '只存喺呢部手機，唔會自動送出。',
            'Saved on this phone only. Nothing is sent automatically.',
          ),
        ),
        const SizedBox(height: 8),
        Text(
          t(
            '已儲存嘅回饋可能包括位置。你可以覆核或刪除。關閉記錄唔會刪除已儲存嘅回饋。你可先覆核匿名紀錄，再自己複製；複製唔等於送出。',
            'Saved feedback may include location. You can review or delete it. Turning recording off does not delete saved feedback. You can review and copy an anonymous record yourself. Copying does not send it.',
          ),
        ),
      ],
    );
  }

  void _privacy() {
    _open(
      t('私隱保障', 'Privacy'),
      (_) => [
        for (final item in [
          (
            t('即時物件辨識', 'Live recognition'),
            t(
              '基本物件辨識喺手機處理，唔會儲存或上傳普通辨識畫面。沒有播報唔等於安全。繼續使用白杖或平常嘅助行工具。',
              'Basic detection runs on this phone. Ordinary recognition frames are not saved or uploaded. Silence does not mean the way is clear. Keep using your usual mobility aid, such as a white cane.',
            ),
          ),
          (
            t('已錄路線同收藏', 'Recorded routes and favourites'),
            t(
              '錄路時收集嘅定位、已確認相片同地標會隨路線加密保存喺手機。收藏只存喺本機。普通地圖搜尋及計劃步行路線要連網，地圖服務會處理搜尋地點或路線起終點。',
              'Recorded locations, confirmed photos and landmarks are stored with the encrypted route on this phone. Favourites stay on this phone. Map search and walking directions need a connection; the map service processes the place query or route endpoints.',
            ),
          ),
          (
            t('雲端 AI 同離線讀字', 'Cloud AI and offline reading'),
            t(
              '有網絡時，按「送出」或「AI 讀相片」先會傳送相關問題、有限對話內容及已加入嘅相片。可能計入額度。冇網絡時可在手機讀相片文字。場景描述如已配置，要你同意及開啟後，先會按需要傳相片；改資訊量唔會啟用 AI。助手語音輸入只填草稿；如裝置未能離線聽寫，App 會先問你是否使用 Apple 網上聽寫。',
              'When online, Send or Read photo with AI shares relevant questions, limited conversation context and attached photos. This may use your allowance. Photo text can be read on this phone offline. If configured, scene description sends frames as needed only after you consent and enable it. Changing detail does not activate AI. Assistant dictation only fills a draft. If offline dictation is unavailable, the app asks before using Apple online dictation.',
            ),
          ),
          (
            t('帳戶同緊急聯絡人', 'Account and emergency contact'),
            t(
              '基本辨識唔需要登入。已配置帳戶服務時，登入及緊急聯絡資料由 Firebase 保存。聯絡資料唔作模型訓練。個人模型相片要另外同意及配置。',
              'Basic recognition does not require sign-in. When the account service is configured, Firebase stores sign-in and emergency contact information. Contacts are not used for model training. Personal-model photos require separate configuration and consent.',
            ),
          ),
          (
            t('問題回饋', 'Feedback'),
            t(
              '回饋係自選。今版已儲存嘅回饋留喺本機。覆核時可查看有冇位置、相片或語音備註，再決定保留或刪除。',
              'Feedback is optional. Saved feedback stays on this phone in this version. Review whether it includes locations, photos or voice notes before choosing to keep or delete it.',
            ),
          ),
        ]) ...[
          Semantics(
            header: true,
            child: Text(
              item.$1,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: 4),
          Text(item.$2),
          const SizedBox(height: 18),
        ],
      ],
    );
  }

  bool get _sceneConfigured =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.iOS &&
      const bool.fromEnvironment("SCENE_DESCRIPTION_ENABLED");
  void _scene() {
    final copy = RecognitionCopy(settings.language);
    final configured = _sceneConfigured;
    _open(
      copy.sceneDetail,
      (ctx) => [
        Text(
          configured
              ? t(
                  '此版本已配置場景描述。仍要服務可用同取得你同意先可用。',
                  'This version is configured for scene description. It still requires an available service and your consent.',
                )
              : t(
                  '此版本未啟用場景描述。你可以預設資訊量。',
                  'Scene description is not enabled in this version. You can still set a detail preference.',
                ),
        ),
        const SizedBox(height: 8),
        Text(
          t(
            '呢個設定只改描述長短。唔會啟用服務、影相或傳相。',
            'This changes the length of a description. It does not enable the service, take a photo or send one.',
          ),
        ),
        const SizedBox(height: 12),
        for (final detail in SceneDetail.values)
          ListTile(
            key: ValueKey('settings-scene-${detail.name}'),
            title: Text(copy.detailChoice(detail)),
            selected: settings.sceneDetail == detail,
            trailing: settings.sceneDetail == detail
                ? const Icon(Icons.check)
                : null,
            onTap: () async {
              await settings.setSceneDetail(detail);
              if (ctx.mounted) Navigator.pop(ctx);
            },
          ),
      ],
    );
  }

  List<Widget> _accountRows() {
    final account = AccountScope.of(context);
    final contact = account.contact;
    return [
      if (contact != null && !account.deletionPending) ...[
        Semantics(
          button: true,
          enabled: account.canCallContact,
          excludeSemantics: true,
          onTap: account.canCallContact ? account.callContact : null,
          label: t(
            "聯絡 ${contact.name}，電話 ${contact.phone}，開啟系統撥號",
            "Contact ${contact.name}, ${contact.phone}, open the system dialler",
          ),
          child: ListTile(
            key: const ValueKey("call-emergency-contact"),
            minTileHeight: 50,
            title: Text(t("聯絡緊急聯絡人", "Call emergency contact")),
            subtitle: Text(contact.name),
            trailing: const Icon(Icons.phone_outlined),
            enabled: account.canCallContact,
            onTap: account.canCallContact ? account.callContact : null,
          ),
        ),
        if (account.message?.contains("撥號") ?? false)
          Semantics(liveRegion: true, child: AppText(account.message!)),
      ],
      _row(
        "manage-account",
        t("帳號與緊急聯絡人", "Account and emergency contact"),
        widget.onAccount!,
      ),
    ];
  }

  Widget _row(
    String key,
    String title,
    VoidCallback onTap, {
    String? value,
    String? semantics,
  }) {
    final large = MediaQuery.textScalerOf(context).scale(16) > 22;
    final trailing = const Icon(
      Icons.chevron_right_rounded,
      color: AppColors.textMuted,
      size: 22,
    );
    final tile = ListTile(
      key: ValueKey(key),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      minTileHeight: 50,
      title: Text(title),
      subtitle: large && value != null ? Text(value) : null,
      trailing: !large && value != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(value, style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(width: 3),
                trailing,
              ],
            )
          : trailing,
      onTap: onTap,
    );
    return semantics == null
        ? MergeSemantics(child: tile)
        : Semantics(
            button: true,
            label: semantics,
            excludeSemantics: true,
            onTap: onTap,
            child: tile,
          );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: AnimatedBuilder(
        animation: settings,
        builder: (context, _) {
          final copy = RecognitionCopy(settings.language);
          return SingleChildScrollView(
            key: const ValueKey('settings-page'),
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (widget.onBack != null)
                      IconButton(
                        tooltip: context.tr('返回首頁'),
                        onPressed: widget.onBack,
                        icon: const Icon(Icons.arrow_back),
                      ),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: AppText(
                          '設定',
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _NativeSettingsSection(
                  title: t('使用偏好', 'Preferences'),
                  children: [
                    _row(
                      'app-language',
                      t('語言', 'Language'),
                      _language,
                      value: t('繁體中文（香港）', 'English'),
                    ),
                    _row(
                      'speech-speed-row',
                      copy.speed,
                      () => _showSpeechSpeedPicker(context),
                      value: context.tr(settings.speechSpeed.label),
                      semantics: t(
                        '播報速度，目前為 ${settings.speechSpeed.label}',
                        'Speech speed, currently ${context.tr(settings.speechSpeed.label)}',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _NativeSettingsSection(
                  title: t('語音及辨識', 'Speech and recognition'),
                  children: [
                    SwitchListTile(
                      key: const ValueKey('settings-object-speech'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      title: Text(copy.objects),
                      subtitle: Text(
                        t(
                          '即時辨識同導航都適用。冇播報唔代表安全。',
                          'For recognition and navigation. Silence does not mean the way is clear.',
                        ),
                      ),
                      value: settings.objectSpeech,
                      onChanged: settings.setObjectSpeech,
                    ),
                    SwitchListTile(
                      key: const ValueKey('settings-walking-recognition'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                      ),
                      title: Text(copy.navigation),
                      subtitle: Text(
                        t(
                          '關閉仍保留導航提示同定位相機。',
                          'Turning this off keeps directions and the positioning camera.',
                        ),
                      ),
                      value: settings.navigationRecognition,
                      onChanged: settings.setNavigationRecognition,
                    ),
                    if (!settings.objectSpeech ||
                        !settings.navigationRecognition)
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          copy.blockedSpeech(
                            objectsOn: settings.objectSpeech,
                            navigationOn: settings.navigationRecognition,
                          )!,
                        ),
                      ),
                    _row(
                      'settings-scene-row',
                      copy.sceneDetail,
                      _scene,
                      value: _sceneConfigured
                          ? t(
                              '預設：${copy.detailChoice(settings.sceneDetail)}',
                              'Preset: ${copy.detailChoice(settings.sceneDetail)}',
                            )
                          : t('未啟用', 'Not enabled'),
                    ),
                  ],
                ),
                if (widget.onAccount != null) ...[
                  const SizedBox(height: 10),
                  _NativeSettingsSection(
                    title: t('帳戶及安全', 'Account and safety'),
                    children: _accountRows(),
                  ),
                ],
                const SizedBox(height: 10),
                _NativeSettingsSection(
                  title: t('資料與支援', 'Data and support'),
                  children: [
                    if (widget.onLocalRoutes != null)
                      _row(
                        'settings-routes-row',
                        t('錄路及管理（同行者）', 'Record & manage routes (companion)'),
                        widget.onLocalRoutes!,
                      ),
                    _row(
                      'settings-feedback-row',
                      t('問題回饋', 'Feedback'),
                      _feedback,
                      value: onOff(settings.feedbackEnabled),
                    ),
                    _row(
                      'settings-guide-row',
                      context.tr('使用教學'),
                      () => showUsageGuide(context, settings: settings),
                    ),
                    _row('settings-privacy-row', context.tr('私隱保障'), _privacy),
                    if (widget.onDeveloperTesting != null)
                      _row(
                        'settings-developer-row',
                        context.tr('開發測試'),
                        widget.onDeveloperTesting!,
                      ),
                  ],
                ),
              ],
            ),
          );
        },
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
          child: Semantics(
            header: true,
            child: AppText(
              title,
              style: const TextStyle(
                color: AppColors.textMuted,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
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
