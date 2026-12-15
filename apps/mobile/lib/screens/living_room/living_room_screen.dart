import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart' show DatabaseException;

import '../../engine/achievements.dart';
import '../../engine/pet_demo_factory.dart';
import '../../engine/pet_engine.dart';
import '../../engine/promotion_events.dart';
import '../../protocol/growth_catalog.dart';
import '../../protocol/models.dart';
import '../../services/ai_model_client.dart';
import '../../services/app_logger.dart';
import '../../services/app_update_service.dart';
import '../../services/desktop_pet_controller.dart';
import '../../services/desktop_pet_overlay_bridge.dart';
import '../../services/diagnostic_bundle_service.dart';
import '../../services/feedback_choreographer.dart';
import '../../services/haptic_director.dart';
import '../../services/mac_bridge/approval_rule_guard.dart';
import '../../services/mac_bridge_client.dart';
import '../../services/native_bridge.dart';
import '../../services/notification_coordinator.dart';
import '../../services/notification_models.dart';
import '../../services/notification_planner.dart';
import '../../services/pet_autonomy_engine.dart';
import '../../services/sound_director.dart';
import '../../services/sound_models.dart';
import '../../services/stt/stt_config.dart';
import '../../services/stt/stt_coordinator.dart';
import '../../services/stt/stt_model_manager.dart';
import '../../services/voice_timeline.dart';
import '../../storage/pet_backup_codec.dart';
import '../../storage/pet_repository.dart';
import '../../theme/direction_a_theme.dart';
import '../../widgets/achievement_banner_overlay.dart';
import '../../widgets/combo_badge_overlay.dart';
import '../../widgets/desktop_pet_motion_controller.dart';
import '../../widgets/desktop_pet_overlay.dart';
import '../../widgets/desktop_workspace_shell.dart';
import '../../widgets/floating_tab_dock.dart';
import '../../widgets/living_room_sheets.dart';
import '../../widgets/living_room_tab_view.dart';
import '../../widgets/pet_ceramic_painter.dart';
import '../../widgets/pet_rive_contract.dart';
import '../../widgets/pet_stage_view.dart';
import '../../widgets/pet_teleport_portal.dart';
import '../../widgets/postcard_card.dart';
import '../../widgets/promotion_ceremony_overlay.dart';
import '../../widgets/whisper_toast.dart';
import '../decision_inbox_sheet.dart';
import '../device_sync_sheet.dart';
import '../settings/settings_dialogs.dart' show showPetBackupRestoreDialog;
import '../settings/settings_widgets.dart';
import '../settings/stt_settings_page.dart';
import '../shop_sheet.dart';

part 'bridge_sync_coordinator.dart';
part 'desktop_pet_coordinator.dart';
part 'pet_session_coordinator.dart';
part 'settings_diagnostics_coordinator.dart';
part 'voice_decision_coordinator.dart';

/// 主屏客厅视图：70% 瓷白留白 + 磨砂微立体主角 + 底部即时照料栏 + 按需浮现决策预览
class LivingRoomScreen extends StatefulWidget {
  const LivingRoomScreen({super.key});

  @override
  State<LivingRoomScreen> createState() => _LivingRoomScreenState();
}

class _LivingRoomScreenState extends State<LivingRoomScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  // 核心服务与持久化依赖
  final PetRepository _repository = PetRepository();
  Future<void> _hydrationQueue = Future.value();
  final Set<String> _submittingDecisions = {};
  final Set<String> _demoDecisionIds = {};
  final List<DecisionHistoryEntry> _retryHistory = [];
  PetStoreFailure? _storageFailure;
  bool _retrySnapshotWrite = false;
  final FeedbackChoreographer _choreographer = FeedbackChoreographer();
  late final NotificationCoordinator _notificationCoordinator;
  late final MacBridgeClient _bridgeClient;
  final AiModelClient _aiModelClient = AiModelClient();
  final SttCoordinator _sttCoordinator = SttCoordinator();
  final ValueNotifier<SttModelDownloadProgress?> _sttDownloadProgress =
      ValueNotifier<SttModelDownloadProgress?>(null);
  SttDownloadCancelToken? _sttCancelToken;
  final AppUpdateService _updateService = AppUpdateService();
  final DiagnosticBundleService _diagnosticService = DiagnosticBundleService();

  // 桥接、AI、诊断与系统通知配置状态
  bool _debugLogEnabled = false;
  AiModelConfig _aiModelConfig = const AiModelConfig();
  SttConfig _sttConfig = const SttConfig();
  SttModelStatus _sttModelStatus = SttModelStatus.empty;
  AppUpdateCheckResult? _latestUpdateResult;
  MacBridgeConfig? _bridgeConfig;
  MacBridgeConnectionState _bridgeConnectionState =
      MacBridgeConnectionState.disconnected;
  String? _bridgeError;
  NotificationPreferences _notificationPrefs = const NotificationPreferences();
  SoundPreferences _soundPrefs = const SoundPreferences();
  NotificationPermissionStatus _notificationPermission =
      NotificationPermissionStatus.unsupported;
  List<ScheduledNotificationItem> _scheduledNotifications = const [];
  bool _notificationBaselineReady = false;
  bool _autoPermissionPrompted = false;
  bool _loggedColdStart = false;
  NativeDeviceCapabilities _capabilities = NativeDeviceCapabilities.fallbackWeb;
  PetRivAssetManifest _rivAssetManifest = PetRivAssetManifest.empty;

  // 核心宠物快照、决策历史与页签状态
  late PocketPetSnapshot _snapshot;
  final List<DecisionHistoryEntry> _history = [];
  final List<ActiveAgentInfo> _activeAgents = [];
  List<VoiceTimelineEntry> _voiceTimeline = const [];
  PocketPetTab _currentTab = PocketPetTab.livingRoom;
  bool _settingsInSubpage = false;
  bool _iosLiveActivityEnabled = true;
  bool _hapticsEnabled = true;
  bool _petRandomActionsEnabled = true;
  bool _appInForeground = true;

  // 桌面双窗 / 单窗桌宠与漫步 / 传送门状态
  bool _desktopMiniMode = false;
  bool _desktopPetWindowVisible = false;
  bool _desktopWorkbenchVisible = true;
  bool _hasBootstrappedDualPet = false;
  bool _overlayPushScheduled = false;
  String? _lastPushedOverlaySignature;
  bool _desktopAlwaysOnTop = false;
  bool _desktopStandardAlwaysOnTop = false;
  DesktopPetPreferences _desktopPetPrefs = const DesktopPetPreferences();
  Timer? _livingRoomAutonomyTimer;
  final List<String> _recentAutonomousActionIds = [];
  final math.Random _roamRandom = math.Random();
  late final DesktopPetMotionController _desktopPetMotion;

  // 防抖写盘与远端快照同步状态
  Timer? _tapPersistTimer;
  Timer? _calibrationPersistTimer;
  Timer? _remoteSnapshotSyncTimer;
  String? _lastRemoteSyncedSnapshotJson;
  int _fxSeq = 0;
  ValueNotifier<SettingsViewData>? _quickSetupNotifier;
  ValueNotifier<SettingsViewData>? _sttSettingsNotifier;
  String _clientDeviceId = '';

  // 舞台瞬态动效、晋升演出、未读明信片与成就横幅
  PetFxTrigger? _fxTrigger;
  PetPromotionEvent? _ceremony;
  TravelPostcard? _unreadPostcard;
  PetAchievement? _activeAchievementBanner;
  int _extraAchievementCount = 0;

  /// 同库 part 扩展统一通过该辅助方法触发界面刷新，避免直接调用 @protected setState
  void _updateState(VoidCallback fn) {
    setState(fn);
  }

  bool get _isDesktopHost =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  /// 当前桌面宿主是否支持控制台与独立透明自由桌宠双窗口并存
  bool get _supportsIndependentPetWindow =>
      _isDesktopHost && _capabilities.desktopMultiWindowSupported;

  String get _clientDeviceSource => _isDesktopHost ? 'mac' : 'mobile_app';

  String get _petSyncPlatformTag {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.macOS => 'macos',
      TargetPlatform.windows => 'windows',
      TargetPlatform.linux => 'linux',
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      _ => _isDesktopHost ? 'mac' : 'mobile_app',
    };
  }

  String _formatSyncSourceLabel(String source) => switch (source.trim()) {
        'mac' || 'macos' || 'macos_desktop' => 'macOS 桌面端',
        'windows' => 'Windows 桌面端',
        'linux' => 'Linux 桌面端',
        'android' || 'ios' || 'mobile_app' => '手机主屏',
        _ => '另一端',
      };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _desktopPetMotion = DesktopPetMotionController(
      vsync: this,
      host: DesktopPetMotionHost(
        setWindowScale: NativeBridge.instance.setDesktopPetScale,
        moveWindow: (x, y) => NativeBridge.instance.moveDesktopWindow(x, y),
        beginDrag: NativeBridge.instance.beginDesktopPetDrag,
        endDrag: NativeBridge.instance.endDesktopPetDrag,
        getScreenMetrics: NativeBridge.instance.getDesktopScreenMetrics,
        teleportWindow: NativeBridge.instance.teleportDesktopPet,
      ),
      isActive: () => mounted && _desktopMiniMode,
      canStartRoamLoop: () => mounted && _isDesktopHost && _desktopMiniMode,
      readSnapshot: () => _snapshot,
      readPreferences: () => _desktopPetPrefs,
      readRandomActionsEnabled: () => _petRandomActionsEnabled,
      onInteractionStateChanged: () {
        if (mounted) {
          setState(() {});
        }
      },
      onAutonomousAction: (action) {
        if (!mounted || !_desktopMiniMode || !_petRandomActionsEnabled) {
          return;
        }
        _updateState(() {
          _emitFx(
            action.fxKind,
            caption: action.caption,
            reaction: action.reaction,
            faceOverride: action.face,
            faceDurationMs: action.faceDurationMs,
            showFxOverlay: action.showFxOverlay,
          );
        });
      },
      onShowWhisper: (message) => _showWhisper(message, tone: WhisperTone.calm),
      sharedRecentAutonomousActionIds: _recentAutonomousActionIds,
      random: _roamRandom,
    );
    HapticDirector.instance.enabled = _hapticsEnabled;
    HapticDirector.instance.lastPulse.addListener(_onHapticPulse);
    _choreographer.whisper.addListener(_onWhisperChangedForOverlay);
    SoundDirector.instance.updatePreferences(_soundPrefs);
    SoundDirector.instance.updateNotificationPreferences(_notificationPrefs);
    _notificationCoordinator = NotificationCoordinator();
    _bridgeClient = MacBridgeClient(
      onEvent: _handleMacBridgeEvent,
      onConnectionChanged: _handleMacBridgeConnectionChanged,
    );
    NativeBridge.instance.setNotificationTapHandler(_handleNotificationRoute);
    NativeBridge.instance.setRearActionHandler((actionType) {
      unawaited(_hydrateFromStorage(liveRearActionType: actionType));
    });
    NativeBridge.instance.setDesktopCommandHandler(_handleDesktopCommand);
    NativeBridge.instance.setDesktopPetOverlayEventHandler(
      _handleDesktopPetOverlayEvent,
    );
    NativeBridge.instance.setDesktopCursorLookHandler(
      _desktopPetMotion.handleCursorLook,
    );
    NativeBridge.instance.setDesktopPetHoverHandler(
      _desktopPetMotion.handleHoverChanged,
    );
    NativeBridge.instance.setDesktopPetDragStateHandler(
      _desktopPetMotion.handleDragStateChanged,
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    _snapshot = _buildDefaultSnapshot(now);
    unawaited(_hydrateFromStorage());
    unawaited(_loadRivAssetManifest());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HapticDirector.instance.lastPulse.removeListener(_onHapticPulse);
    _choreographer.whisper.removeListener(_onWhisperChangedForOverlay);
    NativeBridge.instance.setNotificationTapHandler(null);
    NativeBridge.instance.setDesktopCommandHandler(null);
    NativeBridge.instance.setDesktopPetOverlayEventHandler(null);
    NativeBridge.instance.setDesktopCursorLookHandler(null);
    NativeBridge.instance.setDesktopPetHoverHandler(null);
    NativeBridge.instance.setDesktopPetDragStateHandler(null);
    _stopLivingRoomAutonomyLoop();
    _desktopPetMotion.dispose();
    _remoteSnapshotSyncTimer?.cancel();
    _quickSetupNotifier?.dispose();
    _quickSetupNotifier = null;
    _sttSettingsNotifier?.dispose();
    _sttSettingsNotifier = null;
    _sttCancelToken?.cancel();
    _sttCancelToken = null;
    _sttDownloadProgress.dispose();
    unawaited(_sttCoordinator.dispose());
    unawaited(_bridgeClient.dispose());
    // 退出前把尚未合并落盘的连击收益与校准微调立即写入，避免丢最后一轮互动
    _flushPendingPersists();
    _choreographer.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 进入后台前先合并落盘本轮连击收益与校准微调，并暂停客厅随机动作以杜绝后台耗电
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _appInForeground = false;
      _stopLivingRoomAutonomyLoop();
      _flushPendingPersists();
    }
    // 每次从后台或息屏恢复前台时，自动合并小米背屏离线期间写入的动作队列并恢复客厅随机动作
    if (state == AppLifecycleState.resumed) {
      _appInForeground = true;
      unawaited(_hydrateFromStorage());
      _syncLivingRoomAutonomyLoop();
    }
  }

  /// 从主屏等级胶囊打开成长与窑变档案
  Future<void> _openGrowthArchive() => showGrowthArchiveModal(
        context: context,
        readSnapshot: () => _snapshot,
        bridgeClient: _bridgeClient,
        onDispatch: (action, {whisper, tone = WhisperTone.calm}) => _dispatch(
          action,
          whisper: whisper,
          tone: tone,
        ),
        onShowWhisper: (text, {tone = WhisperTone.calm}) => _showWhisper(
          text,
          tone: tone,
        ),
        onReplayCeremony: () => setState(
          () => _ceremony = buildReplayPromotion(_snapshot.pet),
        ),
      );

  /// 打开按需状态与窑变倾向微抽屉
  void _openStatusDetailSheet() => showPetStatusDetailModal(
        context: context,
        snapshot: _snapshot,
        onRecallActivity: () => _handleCareAction(const CancelActivityAction()),
        onOpenShop: () => _selectTab(PocketPetTab.shop),
        onOpenGrowthArchive: () => unawaited(_openGrowthArchive()),
      );

  /// 打开双路语音交互抽屉
  void _openVoiceOverlay() => showVoiceOverlayModal(
        context: context,
        readSnapshot: () => _snapshot,
        sttProvider: _bridgeConfig?.sttProvider ?? 'cloud',
        bridgeConnected:
            _bridgeConnectionState == MacBridgeConnectionState.connected,
        clientDeviceSource: _clientDeviceSource,
        onToggleSilentMode: _handleToggleSilentSubtitle,
        onSubmitUtterance: _handleSubmitVoiceUtterance,
        onCaptureMacVoice: _handleCaptureMacVoice,
        onCapturePhoneVoice: _handleCapturePhoneVoice,
        onStartPcmVoiceRecording: _handleStartPcmVoiceRecording,
        onStopPcmVoiceRecording: _handleStopPcmVoiceRecording,
        onOpenSttSettings: _openSttSettingsFromVoice,
        sttMode: _sttConfig.mode,
        sttStatusLabel: _sttConfig.summaryLabel(
          localModelReady: _sttModelStatus.ready,
        ),
        sttModelReady: _sttModelStatus.ready,
        timeline: _voiceTimeline,
        onClearTimeline: _handleClearVoiceTimeline,
        onShowWhisper: (text, {tone = WhisperTone.calm}) => _showWhisper(
          text,
          tone: tone,
        ),
        onResolveDecision: _handleResolveDecision,
        onDispatch: (action, {whisper, tone = WhisperTone.calm}) => _dispatch(
          action,
          whisper: whisper,
          tone: tone,
        ),
      );

  void _openSttSettingsFromVoice() {
    final notifier = ValueNotifier<SettingsViewData>(
      _buildSettingsViewData(isActive: true),
    );
    _sttSettingsNotifier = notifier;
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => SttSettingsPage(dataListenable: notifier),
          ),
        )
        .whenComplete(() {
          if (_sttSettingsNotifier == notifier) {
            _sttSettingsNotifier = null;
          }
          notifier.dispose();
          unawaited(_handleRefreshSttModelStatus());
        });
  }

  /// 打开桌面端一键开箱向导
  Future<void> _openQuickSetupModal() async {
    final notifier = ValueNotifier<SettingsViewData>(
      _buildSettingsViewData(isActive: true),
    );
    _quickSetupNotifier = notifier;
    await showQuickSetupModal(
      context: context,
      dataListenable: notifier,
      onOpenConnectorPage: () => _selectTab(PocketPetTab.settings),
      onOpenAiModelPage: () => _selectTab(PocketPetTab.settings),
    );
    if (_quickSetupNotifier == notifier) {
      _quickSetupNotifier = null;
    }
    notifier.dispose();
  }

  Widget _wrapDesktopTabContent(Widget child, bool useDesktopWideLayout) {
    if (!useDesktopWideLayout) return child;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final failure = _storageFailure;
    if (failure != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(switch (failure) {
                  PetStoreFailure.invalid => '存档格式异常，已保留原文件。可修复后重试，或用备份替换。',
                  PetStoreFailure.read => '无法读取存档，请检查文件位置和读取权限后重试。',
                  PetStoreFailure.write => '存档未保存，请检查可用空间和写入权限后重试。',
                }),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => _hydrateFromStorage(retry: true),
                  child: const Text('重试'),
                ),
                if (failure == PetStoreFailure.invalid)
                  TextButton(
                    onPressed: () => showPetBackupRestoreDialog(
                      context,
                      onRestoreBackupJson: _handleRestoreBackupJson,
                    ),
                    child: const Text('从备份恢复'),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    // 若侧栏打开着「一键开箱向导」或从语音弹窗跳入「语音识别设置」，实时把最新状态同步给弹窗
    if (_quickSetupNotifier != null) {
      _quickSetupNotifier!.value = _buildSettingsViewData(isActive: true);
    }
    if (_sttSettingsNotifier != null) {
      _sttSettingsNotifier!.value = _buildSettingsViewData(isActive: true);
    }
    // 双窗并存宿主上每次控制台状态变更自动防抖同步至独立透明桌宠浮窗，确保零漂移
    if (_supportsIndependentPetWindow && _desktopPetWindowVisible) {
      _schedulePushDesktopPetOverlayState();
    }

    // 单窗回落宿主（无独立桌宠副窗时）的无边框透明自由桌宠模式
    if (_desktopMiniMode && !_supportsIndependentPetWindow) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: ValueListenableBuilder<WhisperCapsuleState>(
          valueListenable: _choreographer.whisper,
          builder: (context, whisper, _) =>
              ValueListenableBuilder<DesktopPetTeleportState>(
            valueListenable: _desktopPetMotion.teleportState,
            builder: (context, teleportState, _) => DesktopPetOverlayView(
              snapshot: _snapshot,
              preferences: _desktopPetPrefs,
              alwaysOnTop: _desktopAlwaysOnTop,
              nativeHovering: _desktopPetMotion.nativeHovering,
              isDragging: _desktopPetMotion.isDragging,
              dragTiltRadians: _desktopPetMotion.isDragging
                  ? _desktopPetMotion.dragTiltRadians
                  : 0.0,
              dragVelocity: _desktopPetMotion.isDragging
                  ? _desktopPetMotion.dragVelocity
                  : Offset.zero,
              isWalking: false,
              walkPhase: 0.0,
              roamMotionListenable: _desktopPetMotion.roamMotionListenable,
              externalLookOffset: _desktopPetMotion.cursorLookOffset,
              teleportState: teleportState,
              fxTrigger: _fxTrigger,
              whisperMessage: whisper.visible ? whisper.message : null,
              whisperTone: whisper.tone,
              onTapSettled: _handlePetTapSettled,
              onComboMilestone: (count) {
                if (count >= 99 && count % 50 == 0) {
                  _showWhisper(
                    '${_snapshot.pet.name}满格心动 ×$count',
                    tone: WhisperTone.celebrate,
                  );
                }
              },
              onComboEnd: _handleComboEnd,
              onCareAction: _handleDesktopPetCareAction,
              onResolveDecision: _handleResolveDecision,
              onOpenInbox: () {
                _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: true);
                _selectTab(PocketPetTab.inbox);
              },
              onOpenVoice: () {
                _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: true);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _openVoiceOverlay();
                });
              },
              onToggleRoaming: () => _handleUpdateDesktopPetPreferences(
                _desktopPetPrefs.copyWith(
                  roamingEnabled: !_desktopPetPrefs.roamingEnabled,
                ),
                whisper: !_desktopPetPrefs.roamingEnabled
                    ? '开始在屏幕上自由漫步啦~'
                    : '已暂停自主漫步',
              ),
              onExpandWorkbench: () =>
                  unawaited(_handleToggleDesktopMiniMode()),
              onRequestContextMenu: () =>
                  unawaited(_handleOpenDesktopPetContextMenu()),
              onDragStart: _desktopPetMotion.handleDragStart,
              onDragUpdate: _desktopPetMotion.handleDragUpdate,
              onDragEnd: _desktopPetMotion.handleDragEnd,
              onHitRegionsChanged: (rects) => unawaited(
                NativeBridge.instance.setDesktopPetHitRegions(rects),
              ),
              onScaleTransitionComplete:
                  _desktopPetMotion.handleScaleTransitionComplete,
            ),
          ),
        ),
      );
    }

    final screenWidth = MediaQuery.sizeOf(context).width;
    final useDesktopWideLayout =
        (_isDesktopHost || kIsWeb) && !_desktopMiniMode && screenWidth >= 760;
    final hasHighRiskDecision = _snapshot.pendingDecisions.any(
      (d) =>
          d.riskLevel == DecisionRiskLevel.high ||
          d.riskLevel == DecisionRiskLevel.critical,
    );
    // 商场轻提示只在「金币够补紧缺补给」时出现，客厅的照料状态不再挂在商场 Tab 上
    final shopNeedsRestock =
        (_snapshot.inventory.food == 0 && _snapshot.pet.coins >= 25) ||
            (_snapshot.stats.isSick &&
                _snapshot.inventory.medicine == 0 &&
                _snapshot.pet.coins >= 45);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final hasLivingRoomDecisionBar =
        _currentTab == PocketPetTab.livingRoom &&
            _snapshot.pendingDecisions.isNotEmpty;
    final hasLivingRoomPostcard =
        _currentTab == PocketPetTab.livingRoom && _unreadPostcard != null;
    final hideBottomDock =
        useDesktopWideLayout ||
            (_currentTab == PocketPetTab.settings && _settingsInSubpage);
    // 悬浮在底部 Tab 栏正上方；桌面宽屏采用左侧导轨，轻语胶囊贴近窗口底部柔和浮现
    final whisperBottomOffset = bottomInset +
        (useDesktopWideLayout
            ? 24.0
            : (_currentTab == PocketPetTab.livingRoom
                ? 160.0 +
                    (hasLivingRoomDecisionBar ? 84.0 : 0.0) +
                    (hasLivingRoomPostcard ? 72.0 : 0.0)
                : (hideBottomDock ? 24.0 : 90.0)));

    final tabStack = IndexedStack(
      index: _currentTab.index,
      children: [
        LivingRoomTabView(
          snapshot: _snapshot,
          useDesktopWideLayout: useDesktopWideLayout,
          currentTab: _currentTab,
          fxTrigger: _fxTrigger,
          choreographer: _choreographer,
          unreadPostcard: _unreadPostcard,
          bridgeConnectionState: _bridgeConnectionState,
          activeAgents: _activeAgents,
          alwaysOnTop: _supportsIndependentPetWindow
              ? _desktopStandardAlwaysOnTop
              : _desktopAlwaysOnTop,
          petOverlayVisible: _supportsIndependentPetWindow
              ? _desktopPetWindowVisible
              : _desktopMiniMode,
          onOpenSettings: () => _selectTab(PocketPetTab.settings),
          onOpenInbox: () => _selectTab(PocketPetTab.inbox),
          onOpenShop: () => _selectTab(PocketPetTab.shop),
          onOpenGrowthArchive: () => unawaited(_openGrowthArchive()),
          onOpenStatusDetail: _openStatusDetailSheet,
          onPetTapSettled: _handlePetTapSettled,
          onComboMilestone: (count) {
            // 满格与后续每 50 击里程碑给一次轻声提示
            if (count >= 99 && count % 50 == 0) {
              _showWhisper(
                '${_snapshot.pet.name}满格心动 ×$count',
                tone: WhisperTone.celebrate,
                targets: const [LinkageTarget.levelStrip],
              );
            }
          },
          onComboEnd: _handleComboEnd,
          onCollectCoins: () => _dispatch(
            const CollectCoinsAction(),
            whisper: '已收入零钱袋',
          ),
          onCareAction: _handleLivingRoomCare,
          onOpenUnreadPostcard: (card) {
            setState(() => _unreadPostcard = null);
            unawaited(
              PostcardViewerDialog.show(
                context,
                card: card,
                petName: _snapshot.pet.name,
              ),
            );
          },
          onOpenPostcardArchive: () {
            setState(() => _unreadPostcard = null);
            unawaited(_openGrowthArchive());
          },
          onDismissUnreadPostcard: () => setState(() => _unreadPostcard = null),
          onAutoConnectLocal: () => unawaited(
            _handleAutoDiscoverLocalBridge().then((res) {
              if (mounted) {
                _showWhisper(
                  res.message,
                  tone: res.ok ? WhisperTone.sync : WhisperTone.notice,
                );
              }
            }),
          ),
          onOpenConsole: () => unawaited(_handleOpenBridgeConsole()),
          onOpenQuickSetup: () => unawaited(_openQuickSetupModal()),
          onSyncSnapshotNow: () => unawaited(
            _handleSyncPetSnapshotNow().then((res) {
              if (mounted) {
                _showWhisper(
                  res.message,
                  tone: res.ok ? WhisperTone.sync : WhisperTone.notice,
                );
              }
            }),
          ),
          onToggleMiniMode: () => unawaited(_handleToggleDesktopMiniMode()),
          onToggleAlwaysOnTop: () => unawaited(
            _handleToggleDesktopAlwaysOnTop(
              !(_supportsIndependentPetWindow
                  ? _desktopStandardAlwaysOnTop
                  : _desktopAlwaysOnTop),
              target: _supportsIndependentPetWindow ? 'workbench' : null,
            ),
          ),
        ),
        _wrapDesktopTabContent(
          ShopSheet(
            embedded: true,
            snapshot: _snapshot,
            onAction: _handleCareAction,
            onBuyItem: _handleBuyItem,
            onBuyBundle: _handleBuyBundle,
            onFastForwardHours: _handleFastForward,
            onOpenGrowthArchive: _openGrowthArchive,
            onEquipAccessories: _handleShopEquipAccessories,
            onLockedAccessoryTap: _handleLockedAccessoryTap,
            onBuyAccessory: _handleBuyAccessory,
            onBuyAccessoryWithShards: (slot, value) => _handleBuyAccessory(
              slot,
              value,
              currency: accessoryCurrencyKilnShards,
            ),
            onOpenInbox: () => _selectTab(PocketPetTab.inbox),
            onGoLivingRoom: () => _selectTab(PocketPetTab.livingRoom),
          ),
          useDesktopWideLayout,
        ),
        _wrapDesktopTabContent(
          DecisionInboxSheet(
            embedded: true,
            resolvedFromSource: _clientDeviceSource,
            pendingDecisions: _snapshot.pendingDecisions,
            history: _history,
            activeAgents: _activeAgents,
            onResolve: _handleResolveDecision,
            onDismiss: _handleDismissDecision,
            onApproveAndWhitelist:
                _bridgeConnectionState == MacBridgeConnectionState.connected
                    ? _handleApproveAndWhitelist
                    : null,
            onInjectDemo: _handleInjectDemoDecision,
          ),
          useDesktopWideLayout,
        ),
        // 设置页自带嵌套 Navigator 与全幅滚动容器，内部按 780px 居中内容栏，避免外层 ConstrainedBox 裁切转场与滚动热区
        DeviceSyncSheet(
          embedded: true,
          viewData: _buildSettingsViewData(),
          onSubpageActiveChanged: (active) {
            if (!mounted) return;
            if (_settingsInSubpage != active ||
                (active && _activeAchievementBanner != null)) {
              setState(() {
                _settingsInSubpage = active;
                // 进入设置二级子页时温和收起顶部成就横幅，避免遮挡左上角返回按钮
                if (active) {
                  _activeAchievementBanner = null;
                  _extraAchievementCount = 0;
                }
              });
            }
          },
        ),
      ],
    );

    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: DirectionATokens.livingRoomGradient,
        ),
        child: Stack(
          children: [
            // 桌面宽屏模式使用左侧磨砂导轨，手机与迷你桌宠浮窗使用原有底部悬浮 Dock
            if (useDesktopWideLayout)
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DesktopNavigationRail(
                    currentTab: _currentTab,
                    onSelectTab: _selectTab,
                    onVoiceTap: _openVoiceOverlay,
                    pendingDecisionCount: _snapshot.pendingDecisions.length,
                    hasHighRiskDecision: hasHighRiskDecision,
                    shopNeedsRestock: shopNeedsRestock,
                    bridgeConnected: _bridgeConnectionState ==
                        MacBridgeConnectionState.connected,
                    alwaysOnTop: _supportsIndependentPetWindow
                        ? _desktopStandardAlwaysOnTop
                        : _desktopAlwaysOnTop,
                    petOverlayVisible: _supportsIndependentPetWindow
                        ? _desktopPetWindowVisible
                        : _desktopMiniMode,
                    onToggleMiniMode: () =>
                        unawaited(_handleToggleDesktopMiniMode()),
                    onToggleAlwaysOnTop: () => unawaited(
                      _handleToggleDesktopAlwaysOnTop(
                        !(_supportsIndependentPetWindow
                            ? _desktopStandardAlwaysOnTop
                            : _desktopAlwaysOnTop),
                        target:
                            _supportsIndependentPetWindow ? 'workbench' : null,
                      ),
                    ),
                    onOpenConsole: () => unawaited(_handleOpenBridgeConsole()),
                  ),
                  Expanded(child: tabStack),
                ],
              )
            else
              tabStack,

            // 全局轻声反馈 / 线性马达触觉波形微胶囊（独立 ValueListenableBuilder 局部刷新，不重建 4 个 Tab）
            AnimatedPositioned(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              left: 20,
              right: 20,
              bottom: whisperBottomOffset,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ValueListenableBuilder<WhisperCapsuleState>(
                  valueListenable: _choreographer.whisper,
                  builder: (context, whisper, _) => WhisperToast(
                    key: const ValueKey('whisper_toast'),
                    visible: whisper.visible && _ceremony == null,
                    message: whisper.message,
                    revision: whisper.revision,
                    tone: whisper.tone,
                    hapticTimelineMs: whisper.hapticPulse?.pattern.timelineMs,
                    actionLabel: whisper.action?.label,
                    onActionTap: whisper.action?.onTap,
                    durationMs: whisper.durationMs,
                  ),
                ),
              ),
            ),

            // 底部对称悬浮 Tab 栏（移动端与迷你桌宠模式启用；宽屏桌面工作台改由左侧导航轨承载）
            if (!useDesktopWideLayout)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  ignoring: hideBottomDock,
                  child: AnimatedSlide(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    offset:
                        hideBottomDock ? const Offset(0, 1.35) : Offset.zero,
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 180),
                      opacity: hideBottomDock ? 0.0 : 1.0,
                      child: SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                          child: ValueListenableBuilder<LinkagePulseState>(
                            valueListenable: _choreographer.pulse,
                            builder: (context, pulse, _) => FloatingTabDock(
                              currentTab: _currentTab,
                              onSelectTab: _selectTab,
                              onVoiceTap: _openVoiceOverlay,
                              pendingDecisionCount:
                                  _snapshot.pendingDecisions.length,
                              hasHighRiskDecision: hasHighRiskDecision,
                              shopNeedsRestock: shopNeedsRestock,
                              deviceConnected: _snapshot.agentBridge.connected,
                              pulseTarget: pulse.dockTarget,
                              pulseSeq: pulse.dockPulseSeq,
                              pulseHighRisk: pulse.dockHighRisk,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // 顶部「成就达成」温润纪念横幅（任意 Tab 解锁新成就时弹性滑入，内置倒计时轨与上滑关闭）
            if (_activeAchievementBanner != null && _ceremony == null)
              AchievementBannerOverlay(
                achievement: _activeAchievementBanner!,
                extraCount: _extraAchievementCount,
                onTap: () {
                  setState(() {
                    _activeAchievementBanner = null;
                    _extraAchievementCount = 0;
                    _unreadPostcard = null;
                  });
                  unawaited(_openGrowthArchive());
                },
                onDismiss: () {
                  if (!mounted) return;
                  setState(() {
                    _activeAchievementBanner = null;
                    _extraAchievementCount = 0;
                  });
                },
              ),

            // 分幕晋升演出：层级最高，确保盖住底部 Dock 与轻语胶囊
            if (_ceremony != null)
              PromotionCeremonyOverlay(
                key: ValueKey(
                  'ceremony_${_ceremony!.headline}_${_ceremony!.isReplay}',
                ),
                event: _ceremony!,
                petName: _snapshot.pet.name,
                fromPath: _ceremony!.fromEvolutionPath,
                toPath: _ceremony!.evolutionPath,
                toTier: _ceremony!.toTier,
                accessories: _snapshot.pet.accessories,
                onDismiss: () => setState(() => _ceremony = null),
                onOpenArchive: () {
                  setState(() => _ceremony = null);
                  unawaited(_openGrowthArchive());
                },
              ),
          ],
        ),
      ),
    );
  }
}
