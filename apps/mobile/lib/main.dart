import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'engine/achievements.dart';
import 'engine/pet_demo_factory.dart';
import 'engine/pet_engine.dart';
import 'engine/promotion_events.dart';
import 'protocol/growth_catalog.dart';
import 'protocol/models.dart';
import 'screens/decision_inbox_sheet.dart';
import 'screens/device_sync_sheet.dart';
import 'screens/growth_archive_sheet.dart';
import 'screens/settings/settings_widgets.dart';
import 'screens/shop_sheet.dart';
import 'services/ai_model_client.dart';
import 'services/app_logger.dart';
import 'services/app_update_service.dart';
import 'services/desktop_pet_controller.dart';
import 'services/desktop_pet_overlay_bridge.dart';
import 'services/diagnostic_bundle_service.dart';
import 'services/feedback_choreographer.dart';
import 'services/haptic_director.dart';
import 'services/mac_bridge_client.dart';
import 'services/native_bridge.dart';
import 'services/notification_coordinator.dart';
import 'services/notification_models.dart';
import 'services/notification_planner.dart';
import 'services/pet_autonomy_engine.dart';
import 'services/sound_director.dart';
import 'services/sound_models.dart';
import 'services/voice_timeline.dart';
import 'storage/pet_backup_codec.dart';
import 'storage/pet_repository.dart';
import 'theme/direction_a_theme.dart';
import 'widgets/achievement_banner_overlay.dart';
import 'widgets/combo_badge_overlay.dart';
import 'widgets/desktop_pet_overlay.dart';
import 'widgets/desktop_pet_window_app.dart';
import 'widgets/desktop_workspace_shell.dart';
import 'widgets/floating_tab_dock.dart';
import 'widgets/frosted_surface.dart';
import 'widgets/glaze_coin_icon.dart';
import 'widgets/living_room_care_bar.dart';
import 'widgets/living_room_level_strip.dart';
import 'widgets/living_room_overlays.dart';
import 'widgets/pet_ceramic_painter.dart';
import 'widgets/pet_rive_contract.dart';
import 'widgets/pet_roam_motion.dart';
import 'widgets/pet_stage_view.dart';
import 'widgets/pet_status_detail_sheet.dart';
import 'widgets/pet_status_strip.dart';
import 'widgets/pet_teleport_portal.dart';
import 'widgets/postcard_card.dart';
import 'widgets/promotion_ceremony_overlay.dart';
import 'widgets/quick_setup_sheet.dart';
import 'widgets/voice_overlay_sheet.dart';
import 'widgets/whisper_toast.dart';

void main() {
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      AppLogger.instance.installGlobalErrorHandlers(entryName: 'main');
      runApp(const PocketPetApp());
    },
    (error, stack) {
      AppLogger.instance.error(
        'crash',
        '未捕获异步异常 (main)',
        error: error,
        stackTrace: stack,
      );
    },
  );
}

/// macOS 独立无边框透明自由桌宠窗口专属入口（与控制台工作台主窗口完全并存）
@pragma('vm:entry-point')
void desktopPetOverlayMain() {
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      AppLogger.instance.installGlobalErrorHandlers(
        entryName: 'desktop_pet_overlay',
      );
      runApp(const DesktopPetWindowApp());
    },
    (error, stack) {
      AppLogger.instance.error(
        'crash',
        '未捕获异步异常 (desktop_pet_overlay)',
        error: error,
        stackTrace: stack,
      );
    },
  );
}

// Pocket Pet 跨端主屏 App（Android + iOS，方向 A · 温润极简）
class PocketPetApp extends StatelessWidget {
  const PocketPetApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Pocket Pet',
      debugShowCheckedModeBanner: false,
      theme: buildDirectionATheme(),
      home: const LivingRoomScreen(),
    );
  }
}

// 主屏客厅视图：70% 瓷白留白 + 磨砂微立体主角 + 底部即时照料栏 + 按需浮现决策预览
class LivingRoomScreen extends StatefulWidget {
  const LivingRoomScreen({super.key});

  @override
  State<LivingRoomScreen> createState() => _LivingRoomScreenState();
}

class _LivingRoomScreenState extends State<LivingRoomScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  final PetRepository _repository = PetRepository();
  final FeedbackChoreographer _choreographer = FeedbackChoreographer();
  late final NotificationCoordinator _notificationCoordinator;
  late final MacBridgeClient _bridgeClient;
  final AiModelClient _aiModelClient = AiModelClient();
  final AppUpdateService _updateService = AppUpdateService();
  final DiagnosticBundleService _diagnosticService = DiagnosticBundleService();
  bool _debugLogEnabled = false;
  AiModelConfig _aiModelConfig = const AiModelConfig();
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
  bool _desktopMiniMode = false;
  bool _desktopPetWindowVisible = false;
  bool _desktopWorkbenchVisible = true;
  bool _hasBootstrappedDualPet = false;
  bool _overlayPushScheduled = false;
  String? _lastPushedOverlaySignature;
  bool _desktopAlwaysOnTop = false;
  bool _desktopStandardAlwaysOnTop = false;
  DesktopPetPreferences _desktopPetPrefs = const DesktopPetPreferences();
  bool _desktopPetHovering = false;
  bool _desktopPetDragging = false;
  bool _desktopNativeDragActive = false;
  double _desktopPetDragTilt = 0.0;
  Offset _desktopPetDragVelocity = Offset.zero;
  Offset _desktopCursorLookOffset = Offset.zero;
  Timer? _livingRoomAutonomyTimer;
  Timer? _desktopRoamPauseTimer;
  late final DesktopPetRoamDriver _desktopRoamDriver;
  int _strollSeq = 0;
  final List<String> _recentAutonomousActionIds = [];
  final math.Random _roamRandom = math.Random();
  late final AnimationController _teleportAnimController;
  final ValueNotifier<DesktopPetTeleportState> _teleportState =
      ValueNotifier<DesktopPetTeleportState>(DesktopPetTeleportState.idle);
  int _teleportSessionId = 0;
  String _teleportTargetAnchor = 'bottom_right';
  bool _teleportMidCueFired = false;
  double? _nativePetWindowScale;
  double? _pendingNativeShrinkScale;
  Timer? _desktopScaleShrinkFallbackTimer;
  Timer? _tapPersistTimer;
  Timer? _calibrationPersistTimer;
  Timer? _remoteSnapshotSyncTimer;
  String? _lastRemoteSyncedSnapshotJson;
  int _fxSeq = 0;
  ValueNotifier<SettingsViewData>? _quickSetupNotifier;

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

  String _clientDeviceId = '';
  PetFxTrigger? _fxTrigger;
  PetPromotionEvent? _ceremony;
  TravelPostcard? _unreadPostcard;
  PetAchievement? _activeAchievementBanner;
  int _extraAchievementCount = 0;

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
    _stopDesktopRoamLoop();
    _desktopRoamDriver.dispose();
    _cancelPendingDesktopScaleShrink();
    _cancelDesktopTeleport();
    _teleportAnimController.dispose();
    _teleportState.dispose();
    _remoteSnapshotSyncTimer?.cancel();
    _quickSetupNotifier?.dispose();
    _quickSetupNotifier = null;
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

  void _onHapticPulse() {
    final pulse = HapticDirector.instance.lastPulse.value;
    if (pulse == null || !mounted || _ceremony != null) return;
    _choreographer.handleHapticPulse(pulse);
  }

  void _emitFx(
    PetFxKind kind, {
    String? caption,
    PetReactionKind? reaction,
    PetFaceOverride? faceOverride,
    int faceDurationMs = 1050,
    bool showFxOverlay = true,
  }) {
    _fxSeq++;
    _fxTrigger = PetFxTrigger(
      kind: kind,
      id: _fxSeq,
      caption: caption,
      reaction: reaction,
      faceOverride: faceOverride,
      faceDurationMs: faceDurationMs,
      showFxOverlay: showFxOverlay,
    );
  }

  /// 对比前后快照：统一检测晋升演出、新签发明信片与新解锁轻成就（所有状态跃迁共享）
  void _maybeDetectPromotion(PocketPetSnapshot next) {
    final event = detectPetPromotion(_snapshot.pet, next.pet);
    if (event != null) {
      _ceremony = event;
      _choreographer.dismissWhisper();
      _choreographer.emitPulse(
        const [LinkageTarget.levelStrip],
        isLevelUp: true,
      );
    }

    if (next.postcards.length > _snapshot.postcards.length) {
      _unreadPostcard = next.postcards.last;
      HapticDirector.instance.play(PetHapticPattern.coinDrop);
      SoundDirector.instance.play(PetSoundCue.coinDrop);
      _emitFx(PetFxKind.coinReward, caption: '带回新明信片');
      _choreographer.emitPulse(const [LinkageTarget.levelStrip]);
    }

    final newlyUnlocked = detectNewlyUnlockedAchievements(_snapshot, next);
    if (newlyUnlocked.isNotEmpty) {
      _activeAchievementBanner = newlyUnlocked.first;
      _extraAchievementCount = newlyUnlocked.length - 1;
      _choreographer.emitPulse(
        const [LinkageTarget.levelStrip],
        isLevelUp: true,
      );
      if (event == null) {
        HapticDirector.instance.play(PetHapticPattern.levelUp);
        SoundDirector.instance.play(PetSoundCue.levelUp);
        _emitFx(PetFxKind.coinReward, caption: '成就达成');
      }
    }
  }

  /// 从主屏等级胶囊打开成长与窑变档案
  Future<void> _openGrowthArchive() async {
    CompanionSummary? remoteCompanionSummary;
    var requestedCompanionSummary = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          if (!requestedCompanionSummary) {
            requestedCompanionSummary = true;
            unawaited(
              _bridgeClient.fetchCompanionSummary().then((summary) {
                if (summary == null || !sheetContext.mounted) return;
                setSheetState(() {
                  remoteCompanionSummary = summary;
                });
              }),
            );
          }
          return GrowthArchiveSheet(
            snapshot: _snapshot,
            companionSummary: remoteCompanionSummary,
            onEquipAccessories: (head, face, neck) {
              _dispatch(
                EquipAccessoriesAction(head: head, face: face, neck: neck),
              );
              setSheetState(() {});
            },
            onSwitchEvolutionPath: (path) {
              if (_snapshot.pet.ascensionTier < 2) {
                _showWhisper('LV.20 器灵后才可免费窑变重塑');
                return;
              }
              _dispatch(
                SwitchEvolutionPathAction(path),
                whisper: '已完成窑变重塑 · ${GrowthCatalog.pathName(path)}',
              );
              setSheetState(() {});
            },
            onEarlySwitchEvolutionPath: (path) {
              if (_snapshot.pet.stage != PetStage.adult) {
                _showWhisper('成年后才可进行窑变重塑');
                return;
              }
              if (_snapshot.pet.kilnShards < earlyEvolutionSwitchShards) {
                final deficit =
                    earlyEvolutionSwitchShards - _snapshot.pet.kilnShards;
                _showWhisper(
                  '提前窑变重塑还差 $deficit 枚青釉窑晶',
                  tone: WhisperTone.notice,
                );
                return;
              }
              _dispatch(
                SwitchEvolutionPathAction(path, payWithShards: true),
                whisper:
                    '已消耗 $earlyEvolutionSwitchShards 窑晶重塑为 ${GrowthCatalog.pathName(path)}',
                tone: WhisperTone.celebrate,
              );
              setSheetState(() {});
            },
            onReplayCeremony: () {
              Navigator.of(sheetContext).pop();
              setState(() => _ceremony = buildReplayPromotion(_snapshot.pet));
            },
          );
        },
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _teleportAnimController = AnimationController(
      vsync: this,
      duration: TeleportPortalTimeline.departDuration,
    )..addListener(_onTeleportAnimTick);
    _desktopRoamDriver = DesktopPetRoamDriver(
      vsync: this,
      canContinueMoving: () =>
          mounted &&
          _desktopMiniMode &&
          _desktopPetPrefs.roamingEnabled &&
          !_desktopPetDragging &&
          !_desktopPetHovering &&
          !_teleportState.value.isActive &&
          _snapshot.pendingDecisions.isEmpty,
      canContinueBraking: () =>
          mounted &&
          _desktopMiniMode &&
          !_desktopPetDragging &&
          !_teleportState.value.isActive,
      onMoveWindow: (x, y) =>
          unawaited(NativeBridge.instance.moveDesktopWindow(x, y)),
      onSettled: ({required bool arrivedNaturally}) {
        if (!mounted || !_desktopMiniMode) return;
        if (arrivedNaturally) {
          _strollSeq++;
          if (_strollSeq.isEven) {
            _triggerDesktopIdleBeat(avoidWander: true);
          }
          _syncDesktopRoamLoop();
        } else if (!_desktopPetHovering &&
            !_desktopPetDragging &&
            _desktopPetPrefs.roamingEnabled) {
          _syncDesktopRoamLoop(initialDelaySec: 8);
        }
      },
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
    NativeBridge.instance.setDesktopCursorLookHandler(_handleDesktopCursorLook);
    NativeBridge.instance.setDesktopPetHoverHandler(_handleDesktopPetHover);
    NativeBridge.instance.setDesktopPetDragStateHandler(
      _handleDesktopPetDragState,
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    _snapshot = _buildDefaultSnapshot(now);
    unawaited(_hydrateFromStorage());
    unawaited(_loadRivAssetManifest());
  }

  Future<void> _loadRivAssetManifest() async {
    final manifest = await PetRivAssetManifest.loadFromBundle();
    if (!mounted) return;
    setState(() {
      _rivAssetManifest = manifest;
    });
  }

  PocketPetSnapshot _buildDefaultSnapshot(int now) {
    final initial = createInitialSnapshot(now);
    // 首次开箱内置 1 条贴近真实工作流的演示待拍板；持久化落盘后以真实存档为准
    final withDemo = initial.copyWith(
      agentBridge: AgentBridgeStatus(
        connected: true,
        activeCount: 1,
        currentTaskSummary: 'Codex · 正在构建发布包',
        earnedCoinsThisSession: 20,
        updatedAt: now,
      ),
      pendingDecisions: [createDemoDecision('high_diff', now)],
    );
    return withDemo.copyWith(expression: deriveExpression(withDemo));
  }

  Future<void> _hydrateFromStorage({String? liveRearActionType}) async {
    // 并行拉取无依赖的硬件能力、本地存档、偏好、配对配置与通知权限，压缩冷启动与回前台耗时
    final capsFuture = NativeBridge.instance.getDeviceCapabilities();
    final hydratedFuture = _repository.hydrate(
      DateTime.now().millisecondsSinceEpoch,
      fallbackBuilder: _buildDefaultSnapshot,
    );
    final prefsFuture = _repository.loadNotificationPreferences();
    final soundPrefsFuture = _repository.loadSoundPreferences();
    final desktopPetPrefsFuture = _repository.loadDesktopPetPreferences();
    final randomActionsFuture = _repository.loadRandomActionsEnabled();
    final bridgeCfgFuture = _repository.loadMacBridgeConfig();
    final aiModelCfgFuture = _repository.loadAiModelConfig();
    final voiceTimelineFuture = _repository.loadVoiceTimeline();
    final permissionFuture = _notificationCoordinator.refreshPermissionStatus();
    final initialRouteFuture =
        NativeBridge.instance.consumeInitialNotificationRoute();
    final deviceIdFuture =
        _repository.loadOrCreateDeviceId(_petSyncPlatformTag);
    final logDirFuture = NativeBridge.instance.getAppLogDirectory();
    final debugLogFuture = _repository.loadDebugLogEnabled();

    final caps = await capsFuture;
    final hydrated = await hydratedFuture;
    final prefs = await prefsFuture;
    final soundPrefs = await soundPrefsFuture;
    final desktopPetPrefs = await desktopPetPrefsFuture;
    final randomActionsEnabled = await randomActionsFuture;
    final bridgeCfg = await bridgeCfgFuture;
    final aiModelCfg = await aiModelCfgFuture;
    final voiceTimeline = await voiceTimelineFuture;
    final permission = await permissionFuture;
    final initialRoute = await initialRouteFuture;
    final deviceId = await deviceIdFuture;
    final nativeLogDir = await logDirFuture;
    final debugLogEnabled = await debugLogFuture;
    final resolvedLogDir =
        nativeLogDir ?? await _repository.resolveFallbackAppLogDirectory();
    if (resolvedLogDir != null) {
      AppLogger.instance.initializeFileSink(directoryPath: resolvedLogDir);
    }
    AppLogger.instance.setDebugEnabled(debugLogEnabled);
    if (!mounted) return;
    _clientDeviceId = deviceId;
    if (!_loggedColdStart) {
      _loggedColdStart = true;
      AppLogger.instance.info(
        'app',
        '状态水合就绪',
        fields: {
          'platform': caps.platform,
          'mergedRearActions': hydrated.mergedRearActionCount,
          'bridgeConfigured': bridgeCfg?.isConfigured ?? false,
          'bandStatus': caps.bandConnectionStatus,
        },
      );
    }
    SoundDirector.instance.updateNotificationPreferences(prefs);
    SoundDirector.instance.updatePreferences(soundPrefs);
    setState(() {
      _capabilities = caps;
      _debugLogEnabled = debugLogEnabled;
      // 冷启动 / 回前台与背屏动作合并后，跨阶段变化需补播晋升演出
      _maybeDetectPromotion(hydrated.snapshot);
      _snapshot = hydrated.snapshot;
      _history
        ..clear()
        ..addAll(hydrated.history);
      _notificationPrefs = prefs;
      _soundPrefs = soundPrefs;
      _desktopPetPrefs = desktopPetPrefs;
      _petRandomActionsEnabled = randomActionsEnabled;
      _notificationPermission = permission;
      _bridgeConfig = bridgeCfg;
      _aiModelConfig = aiModelCfg;
      _voiceTimeline = voiceTimeline;
      if (hydrated.mergedRearActionCount > 0 || liveRearActionType != null) {
        final hardwareName =
            hydrated.hasBandResolvedDecision ? '小米手环' : '背屏';
        final (fxKind, caption) = switch (liveRearActionType) {
          'feed' => (PetFxKind.feed, '$hardwareName喂食 +30'),
          'clean' => (PetFxKind.clean, '$hardwareName清洁'),
          'medicine' => (PetFxKind.heal, '$hardwareName用药 +40'),
          'collect_coins' => (PetFxKind.coinReward, '$hardwareName金币入袋'),
          'resolve_decision' => (PetFxKind.coinReward, '$hardwareName已拍板'),
          _ => (PetFxKind.tap, '$hardwareName互动 +3 EXP'),
        };
        _emitFx(fxKind, caption: caption);
      }
    });
    if (bridgeCfg != null && bridgeCfg.isConfigured) {
      unawaited(
        NativeBridge.instance.saveBridgeCredentials(
          baseUrl: bridgeCfg.normalizedBaseUrl,
          bearerToken: bridgeCfg.bearerToken,
        ),
      );
      if (bridgeCfg.enabled &&
          _bridgeConnectionState == MacBridgeConnectionState.disconnected) {
        if (_isDesktopHost &&
            (bridgeCfg.normalizedBaseUrl.contains('127.0.0.1') ||
                bridgeCfg.normalizedBaseUrl.contains('localhost'))) {
          unawaited(_autoBootstrapDesktopBridge(existingCfg: bridgeCfg));
        } else {
          unawaited(_bridgeClient.connect(bridgeCfg));
        }
      }
    } else if (_isDesktopHost) {
      // 桌面版首次打开未手动配对时，零终端命令后台自动检测/拉起本机连接器并建连
      unawaited(_autoBootstrapDesktopBridge());
    }
    if (_isDesktopHost) {
      unawaited(
        NativeBridge.instance.syncDesktopPetNativeConfig(
          followCursor: desktopPetPrefs.followCursor,
          closeWorkbenchToPet: desktopPetPrefs.closeWorkbenchToPet,
          roamingEnabled: desktopPetPrefs.roamingEnabled,
          petAlwaysOnTop: desktopPetPrefs.petAlwaysOnTop,
        ),
      );
      // macOS 双窗口并存宿主：冷启动按用户上次开关状态自动放出独立桌宠，与控制台工作台同时可见
      if (caps.desktopMultiWindowSupported && !_hasBootstrappedDualPet) {
        _hasBootstrappedDualPet = true;
        if (desktopPetPrefs.petWindowVisible) {
          setState(() => _desktopPetWindowVisible = true);
          unawaited(
            NativeBridge.instance.setDesktopPetVisible(
              visible: true,
              petScale: desktopPetPrefs.petScale,
              petAlwaysOnTop: desktopPetPrefs.petAlwaysOnTop,
            ),
          );
          _pushDesktopPetOverlayStateNow(force: true);
        }
      } else if (caps.desktopMultiWindowSupported && _desktopPetWindowVisible) {
        _schedulePushDesktopPetOverlayState();
      }
    }
    _syncLivingRoomAutonomyLoop();
    // 背屏离线拍板回流后幂等补发给 Mac 桥接，防止网络抖动丢回执
    for (final resolution in hydrated.resolvedRearDecisions) {
      unawaited(_bridgeClient.sendDecisionResolution(resolution));
    }
    // 冷启动 / 回前台只重排计划，不追发存量待办，避免一打开 App 就弹窗
    await _syncNotifications(emitNewDecisionAlerts: false);
    if (initialRoute != null && initialRoute.isNotEmpty) {
      _handleNotificationRoute(initialRoute);
    }
    // 首次进入且尚未询问过系统通知权限时，主动弹出系统授权框
    if (!_autoPermissionPrompted &&
        prefs.enabled &&
        permission == NotificationPermissionStatus.notDetermined) {
      _autoPermissionPrompted = true;
      await _handleRequestNotificationPermission(silentIfDismissed: true);
    }
    if (hydrated.mergedRearActionCount > 0) {
      final careKey = switch (liveRearActionType) {
        'feed' => 'feed',
        'snack' => 'snack',
        'clean' => 'clean',
        'medicine' => 'medicine',
        _ => null,
      };
      final syncSource =
          hydrated.hasBandResolvedDecision ? '小米手环' : '背屏';
      _showWhisper(
        '已同步$syncSource离线互动 ×${hydrated.mergedRearActionCount}',
        tone: WhisperTone.sync,
        targets: [
          LinkageTarget.statusBadge,
          LinkageTarget.levelStrip,
          if (careKey != null) LinkageTarget.careBar,
        ],
        careActionKey: careKey,
      );
    }
  }

  bool _scheduledListEquals(
    List<ScheduledNotificationItem> a,
    List<ScheduledNotificationItem> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id || a[i].triggerAtMs != b[i].triggerAtMs) {
        return false;
      }
    }
    return true;
  }

  Future<void> _syncNotifications({bool emitNewDecisionAlerts = true}) async {
    // 首次同步只登记基线，绝不因开箱演示待办在启动瞬间弹窗
    final allowEmit = emitNewDecisionAlerts && _notificationBaselineReady;
    await _notificationCoordinator.syncWithSnapshot(
      _snapshot,
      _notificationPrefs,
      emitNewDecisionAlerts: allowEmit,
    );
    _notificationBaselineReady = true;
    if (!mounted) return;
    final latest = _notificationCoordinator.lastScheduled;
    if (!_scheduledListEquals(_scheduledNotifications, latest)) {
      setState(() {
        _scheduledNotifications = latest;
      });
    }
  }

  void _persistSnapshot({bool pushToBridge = true}) {
    unawaited(_repository.saveSnapshot(_snapshot));
    // 仅在 iOS 平台下序列化并同步灵动岛/小组件，避免 Android 端重复 JSON 编解码
    if (_iosLiveActivityEnabled &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS) {
      unawaited(
        NativeBridge.instance.syncIosLiveActivity(
          enabled: true,
          snapshot: _snapshot,
        ),
      );
    }
    if (pushToBridge) {
      _scheduleRemoteSnapshotSync();
    }
    unawaited(_syncNotifications());
  }

  /// 连上桌面连接器时防抖同步本端宠物快照，实现手机主屏 <-> 连接器 <-> 桌面版双向陪伴
  void _scheduleRemoteSnapshotSync({bool force = false}) {
    if (_bridgeConnectionState != MacBridgeConnectionState.connected) return;
    _remoteSnapshotSyncTimer?.cancel();
    _remoteSnapshotSyncTimer = Timer(const Duration(milliseconds: 600), () {
      _remoteSnapshotSyncTimer = null;
      if (!mounted ||
          _bridgeConnectionState != MacBridgeConnectionState.connected) {
        return;
      }
      final encoded = jsonEncode(_snapshot.toJson());
      if (!force && encoded == _lastRemoteSyncedSnapshotJson) return;
      _lastRemoteSyncedSnapshotJson = encoded;
      unawaited(
        _bridgeClient.syncPetSnapshot(
          _snapshot,
          source: _petSyncPlatformTag,
          deviceId: _clientDeviceId.isEmpty ? null : _clientDeviceId,
          force: force,
        ),
      );
    });
  }

  /// 语义安全合并来自另一端（手机主屏 / 桌面版）的最新宠物快照：
  /// 保留离线新增明信片/成就/连击并经 settleState 归一化，同时跳过同设备回显与无差异推送防止乒乓循环。
  bool _applyRemotePetSnapshot(
    RemotePetSnapshotRecord remote, {
    required bool announce,
  }) {
    if (remote.deviceId != null &&
        remote.deviceId!.isNotEmpty &&
        _clientDeviceId.isNotEmpty &&
        remote.deviceId == _clientDeviceId) {
      return false;
    }

    final merged = mergeRemoteSnapshot(_snapshot, remote.snapshot);
    final mergedKey = canonicalPetSyncKey(merged);
    if (mergedKey == canonicalPetSyncKey(_snapshot)) {
      return false;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final settled = settleState(merged, now);
    final encoded = jsonEncode(settled.toJson());
    if (encoded == _lastRemoteSyncedSnapshotJson) return false;

    final remoteNeedsMergedPush =
        mergedKey != canonicalPetSyncKey(remote.snapshot);
    if (!remoteNeedsMergedPush) {
      _lastRemoteSyncedSnapshotJson = encoded;
    }

    setState(() {
      _maybeDetectPromotion(settled);
      _snapshot = settled;
    });
    _persistSnapshot(pushToBridge: false);
    if (remoteNeedsMergedPush) {
      _scheduleRemoteSnapshotSync();
    }
    if (announce) {
      final fromLabel = _formatSyncSourceLabel(remote.source);
      _showWhisper(
        '已同步$fromLabel宠物进度 · ${settled.pet.name} LV.${settled.pet.level}',
        tone: WhisperTone.sync,
        targets: const [LinkageTarget.statusBadge, LinkageTarget.levelStrip],
      );
    }
    return true;
  }

  void _onWhisperChangedForOverlay() {
    if (!mounted ||
        !_supportsIndependentPetWindow ||
        !_desktopPetWindowVisible) {
      return;
    }
    _schedulePushDesktopPetOverlayState();
  }

  void _schedulePushDesktopPetOverlayState() {
    if (!_supportsIndependentPetWindow ||
        !_desktopPetWindowVisible ||
        _overlayPushScheduled) {
      return;
    }
    _overlayPushScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _overlayPushScheduled = false;
      if (!mounted ||
          !_supportsIndependentPetWindow ||
          !_desktopPetWindowVisible) {
        return;
      }
      _pushDesktopPetOverlayStateNow();
    });
  }

  void _pushDesktopPetOverlayStateNow({bool force = false}) {
    if (!_supportsIndependentPetWindow || !_desktopPetWindowVisible) return;
    final whisper = _choreographer.whisper.value;
    final payload = DesktopPetOverlayStatePayload(
      snapshot: _snapshot,
      preferences: _desktopPetPrefs,
      alwaysOnTop: _desktopPetPrefs.petAlwaysOnTop,
      workbenchVisible: _desktopWorkbenchVisible,
      randomActionsEnabled: _petRandomActionsEnabled,
      hapticsEnabled: _hapticsEnabled,
      soundPreferences: _soundPrefs,
      notificationPreferences: _notificationPrefs,
      whisperMessage: whisper.visible ? whisper.message : null,
      whisperTone: whisper.tone,
      whisperRevision: whisper.revision,
      fxTrigger: _fxTrigger,
    );
    final signature = jsonEncode(payload.toJson());
    if (!force && signature == _lastPushedOverlaySignature) return;
    _lastPushedOverlaySignature = signature;
    unawaited(NativeBridge.instance.pushDesktopPetOverlayState(payload));
  }

  void _setDesktopPetWindowVisible(
    bool visible, {
    required bool syncNativeWindow,
    bool announce = true,
  }) {
    final prevVisible = _desktopPetWindowVisible;
    final nextPrefs = _desktopPetPrefs.copyWith(petWindowVisible: visible);
    setState(() {
      _desktopPetWindowVisible = visible;
      _desktopPetPrefs = nextPrefs;
      if (visible) {
        _lastPushedOverlaySignature = null;
      }
    });
    unawaited(_repository.saveDesktopPetPreferences(nextPrefs));
    if (syncNativeWindow) {
      unawaited(
        NativeBridge.instance.setDesktopPetVisible(
          visible: visible,
          petScale: nextPrefs.petScale,
          petAlwaysOnTop: nextPrefs.petAlwaysOnTop,
        ),
      );
    }
    if (visible) {
      _pushDesktopPetOverlayStateNow(force: true);
      if (announce && !prevVisible) {
        _showWhisper(
          '自由桌宠已放出，可与控制台同时使用~ 拖我可放到屏幕任意位置',
          tone: WhisperTone.calm,
        );
      }
    } else if (announce && prevVisible) {
      _showWhisper('已收起桌面自由桌宠', tone: WhisperTone.calm);
    }
  }

  /// 处理独立透明桌宠副引擎回传的用户交互事件（拍拍、照料、拍板、打开控制台/信箱/语音等）
  void _handleDesktopPetOverlayEvent(DesktopPetOverlayEvent event) {
    if (!mounted) return;
    switch (event) {
      case DesktopPetOverlayReadyEvent():
        _lastPushedOverlaySignature = null;
        if (_desktopPetWindowVisible) {
          _pushDesktopPetOverlayStateNow(force: true);
        }
      case DesktopPetOverlayTapSettledEvent(comboCount: final combo):
        _handlePetTapSettled(combo);
      case DesktopPetOverlayComboMilestoneEvent(count: final count):
        if (count >= 99 && count % 50 == 0) {
          _showWhisper(
            '${_snapshot.pet.name}满格心动 ×$count',
            tone: WhisperTone.celebrate,
            targets: const [LinkageTarget.levelStrip],
          );
        }
      case DesktopPetOverlayComboEndEvent(finalCount: final finalCount):
        _handleComboEnd(finalCount);
      case DesktopPetOverlayCareActionEvent(action: final action):
        _handleDesktopPetCareAction(action);
      case DesktopPetOverlayResolveDecisionEvent(
        decisionId: final decisionId,
        resolution: final resolution,
      ):
        PendingDecision? target;
        for (final d in _snapshot.pendingDecisions) {
          if (d.decisionId == decisionId) {
            target = d;
            break;
          }
        }
        if (target != null) {
          _handleResolveDecision(target, resolution);
        }
      case DesktopPetOverlayOpenWorkbenchEvent():
        setState(() => _desktopWorkbenchVisible = true);
        unawaited(NativeBridge.instance.showDesktopWorkbench());
      case DesktopPetOverlayOpenInboxEvent():
        setState(() => _desktopWorkbenchVisible = true);
        unawaited(NativeBridge.instance.showDesktopWorkbench());
        _selectTab(PocketPetTab.inbox);
      case DesktopPetOverlayOpenVoiceEvent():
        setState(() => _desktopWorkbenchVisible = true);
        unawaited(NativeBridge.instance.showDesktopWorkbench());
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openVoiceOverlay();
        });
      case DesktopPetOverlayToggleRoamingEvent():
        _handleUpdateDesktopPetPreferences(
          _desktopPetPrefs.copyWith(
            roamingEnabled: !_desktopPetPrefs.roamingEnabled,
          ),
          whisper: !_desktopPetPrefs.roamingEnabled
              ? '开始在屏幕上自由漫步啦~'
              : '已暂停自主漫步',
        );
      case DesktopPetOverlayRequestContextMenuEvent():
        unawaited(_handleOpenDesktopPetContextMenu());
      case DesktopPetOverlayHidePetEvent():
        _setDesktopPetWindowVisible(
          false,
          syncNativeWindow: true,
          announce: true,
        );
    }
  }

  /// 响应 macOS 顶部菜单栏、关闭窗口与原生 QQ 宠物右键菜单指令
  void _handleDesktopCommand(String command) {
    if (!mounted) return;
    switch (command) {
      case 'pet_visible_on':
        if (_supportsIndependentPetWindow) {
          _setDesktopPetWindowVisible(
            true,
            syncNativeWindow: false,
            announce: false,
          );
        } else {
          _applyDesktopPetModeLocal(enabled: true, syncNativeWindow: false);
        }
      case 'pet_visible_off':
        if (_supportsIndependentPetWindow) {
          _setDesktopPetWindowVisible(
            false,
            syncNativeWindow: false,
            announce: false,
          );
        } else {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: false);
        }
      case 'workbench_shown':
        setState(() => _desktopWorkbenchVisible = true);
      case 'workbench_hidden':
        setState(() => _desktopWorkbenchVisible = false);
      case 'open_workbench':
        setState(() => _desktopWorkbenchVisible = true);
        if (!_supportsIndependentPetWindow && _desktopMiniMode) {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: false);
        }
      case 'window_mode_pet':
      case 'window_mode_mini':
        if (_supportsIndependentPetWindow) {
          _setDesktopPetWindowVisible(
            true,
            syncNativeWindow: false,
            announce: false,
          );
        } else {
          _applyDesktopPetModeLocal(enabled: true, syncNativeWindow: false);
        }
      case 'window_mode_standard':
        if (_supportsIndependentPetWindow) {
          setState(() => _desktopWorkbenchVisible = true);
        } else {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: false);
        }
      case 'pet_always_on_top_on':
        setState(() {
          _desktopPetPrefs = _desktopPetPrefs.copyWith(petAlwaysOnTop: true);
          if (!_supportsIndependentPetWindow && _desktopMiniMode) {
            _desktopAlwaysOnTop = true;
          }
        });
        unawaited(_repository.saveDesktopPetPreferences(_desktopPetPrefs));
        _schedulePushDesktopPetOverlayState();
      case 'pet_always_on_top_off':
        setState(() {
          _desktopPetPrefs = _desktopPetPrefs.copyWith(petAlwaysOnTop: false);
          if (!_supportsIndependentPetWindow && _desktopMiniMode) {
            _desktopAlwaysOnTop = false;
          }
        });
        unawaited(_repository.saveDesktopPetPreferences(_desktopPetPrefs));
        _schedulePushDesktopPetOverlayState();
      case 'workbench_always_on_top_on':
        setState(() {
          _desktopStandardAlwaysOnTop = true;
          _desktopAlwaysOnTop = true;
        });
      case 'workbench_always_on_top_off':
        setState(() {
          _desktopStandardAlwaysOnTop = false;
          _desktopAlwaysOnTop = false;
        });
      case 'always_on_top_on':
        setState(() {
          _desktopAlwaysOnTop = true;
          if (_desktopMiniMode) {
            _desktopPetPrefs = _desktopPetPrefs.copyWith(petAlwaysOnTop: true);
          } else {
            _desktopStandardAlwaysOnTop = true;
          }
        });
        unawaited(_repository.saveDesktopPetPreferences(_desktopPetPrefs));
      case 'always_on_top_off':
        setState(() {
          _desktopAlwaysOnTop = false;
          if (_desktopMiniMode) {
            _desktopPetPrefs = _desktopPetPrefs.copyWith(petAlwaysOnTop: false);
          } else {
            _desktopStandardAlwaysOnTop = false;
          }
        });
        unawaited(_repository.saveDesktopPetPreferences(_desktopPetPrefs));
      case 'pet_roam_on':
        _handleUpdateDesktopPetPreferences(
          _desktopPetPrefs.copyWith(roamingEnabled: true),
          whisper: '桌宠自主漫步已开启',
        );
      case 'pet_roam_off':
        _handleUpdateDesktopPetPreferences(
          _desktopPetPrefs.copyWith(roamingEnabled: false),
          whisper: '已暂停自主漫步，会乖乖待在这里',
        );
      case 'pet_follow_cursor_on':
        _handleUpdateDesktopPetPreferences(
          _desktopPetPrefs.copyWith(followCursor: true),
          whisper: '目光会跟着你的光标走喔',
        );
      case 'pet_follow_cursor_off':
        _handleUpdateDesktopPetPreferences(
          _desktopPetPrefs.copyWith(followCursor: false),
          whisper: '已关闭全局目光追随',
        );
      case 'pet_feed':
        _handleDesktopPetCareAction(const FeedAction());
      case 'pet_snack':
        _handleDesktopPetCareAction(const SnackAction());
      case 'pet_clean':
        _handleDesktopPetCareAction(const CleanAction());
      case 'pet_medicine':
        _handleDesktopPetCareAction(const MedicineAction());
      case 'pet_collect_coins':
        _handleDesktopPetCareAction(const CollectCoinsAction());
      case 'pet_activity_cancel':
        _handleCareAction(const CancelActivityAction());
      case 'open_inbox':
        if (!_supportsIndependentPetWindow && _desktopMiniMode) {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: true);
        }
        _selectTab(PocketPetTab.inbox);
      case 'open_settings':
        if (!_supportsIndependentPetWindow && _desktopMiniMode) {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: true);
        }
        _selectTab(PocketPetTab.settings);
      case 'open_voice':
        if (!_supportsIndependentPetWindow && _desktopMiniMode) {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: true);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openVoiceOverlay();
        });
      case 'open_archive':
        if (!_supportsIndependentPetWindow && _desktopMiniMode) {
          _applyDesktopPetModeLocal(enabled: false, syncNativeWindow: true);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_openGrowthArchive());
        });
      case 'open_console':
        unawaited(_handleOpenBridgeConsole());
      default:
        if (command.startsWith('pet_roam_style:')) {
          final raw = command.substring('pet_roam_style:'.length);
          final style = DesktopRoamingStyle.fromWire(raw);
          _handleUpdateDesktopPetPreferences(
            _desktopPetPrefs.copyWith(
              roamingEnabled: true,
              roamingStyle: style,
            ),
            whisper: '漫步方式：${style.label}',
          );
        } else if (command.startsWith('pet_scale:')) {
          final parsed = double.tryParse(
            command.substring('pet_scale:'.length),
          );
          if (parsed != null) {
            final preset = DesktopPetScalePreset.fromScale(parsed);
            _handleUpdateDesktopPetPreferences(
              _desktopPetPrefs.copyWith(petScale: preset.scale),
              whisper: '桌宠体型已调整为${preset.label}',
            );
          }
        } else if (command.startsWith('pet_teleport:')) {
          final anchor = command.substring('pet_teleport:'.length);
          _handleTeleportDesktopPet(anchor);
        } else if (command.startsWith('pet_teleport_arrive:')) {
          final anchor = command.substring('pet_teleport_arrive:'.length);
          _handleTeleportDesktopPet(anchor, arriveOnly: true);
        } else if (command.startsWith('pet_trick:')) {
          _performDesktopPetTrick(command.substring('pet_trick:'.length));
        } else if (command.startsWith('pet_activity:')) {
          _startDesktopPetActivity(command.substring('pet_activity:'.length));
        }
    }
  }

  void _handleDesktopCursorLook(double nx, double ny) {
    if (!mounted || !_desktopMiniMode || !_desktopPetPrefs.followCursor) return;
    final next = Offset(
      (nx.clamp(-1.0, 1.0)) * 5.8,
      (ny.clamp(-1.0, 1.0)) * 4.2,
    );
    if ((next - _desktopCursorLookOffset).distance < 0.25) return;
    setState(() => _desktopCursorLookOffset = next);
  }

  void _handleDesktopPetHover(bool hovering) {
    if (!mounted || !_desktopMiniMode) return;
    if (_desktopPetHovering == hovering) return;
    setState(() {
      _desktopPetHovering = hovering;
    });
    if (hovering) {
      _desktopRoamPauseTimer?.cancel();
      _desktopRoamPauseTimer = null;
      _desktopRoamDriver.interruptAndBrake();
    } else if (_desktopPetPrefs.roamingEnabled && !_desktopPetDragging) {
      _syncDesktopRoamLoop(initialDelaySec: 8);
    }
  }

  void _handleDesktopPetDragState(
    bool dragging,
    double tilt,
    double vx,
    double vy,
  ) {
    if (!mounted) return;
    if (!dragging) {
      _completeDesktopPetDrag(notifyNative: false);
      return;
    }
    _desktopRoamDriver.stopImmediately();
    setState(() {
      _desktopPetDragging = true;
      _desktopNativeDragActive = true;
      _desktopPetDragTilt = tilt.clamp(-0.34, 0.34);
      _desktopPetDragVelocity = Offset(
        vx.clamp(-80.0, 80.0),
        vy.clamp(-80.0, 80.0),
      );
    });
  }

  void _handleDesktopPetDragStart() {
    if (!_desktopMiniMode || _teleportState.value.isActive) return;
    _stopDesktopRoamLoop();
    setState(() {
      _desktopPetDragging = true;
      _desktopNativeDragActive = false;
      _desktopPetDragTilt = 0.0;
      _desktopPetDragVelocity = Offset.zero;
    });
    HapticDirector.instance.play(PetHapticPattern.petTap);
    _showWhisper('拎起来啦~ 拖到屏幕任意位置放手', tone: WhisperTone.calm);
    unawaited(
      NativeBridge.instance.beginDesktopPetDrag().then((started) {
        if (!mounted || !_desktopPetDragging) return;
        _desktopNativeDragActive = started;
      }),
    );
  }

  void _handleDesktopPetDragUpdate(Offset delta) {
    if (!_desktopPetDragging || _desktopNativeDragActive) return;
    final nextVel = Offset(
      (_desktopPetDragVelocity.dx * 0.55 + delta.dx * 0.45).clamp(-80.0, 80.0),
      (_desktopPetDragVelocity.dy * 0.55 + delta.dy * 0.45).clamp(-80.0, 80.0),
    );
    final nextTilt = (nextVel.dx * 0.017).clamp(-0.34, 0.34);
    setState(() {
      _desktopPetDragVelocity = nextVel;
      _desktopPetDragTilt = nextTilt;
    });
  }

  void _handleDesktopPetDragEnd() {
    _completeDesktopPetDrag(notifyNative: true);
  }

  void _completeDesktopPetDrag({required bool notifyNative}) {
    final wasDragging = _desktopPetDragging;
    _desktopNativeDragActive = false;
    if (!wasDragging) return;
    setState(() {
      _desktopPetDragging = false;
      _desktopPetDragTilt = 0.0;
      _desktopPetDragVelocity = Offset.zero;
    });
    if (notifyNative) {
      unawaited(NativeBridge.instance.endDesktopPetDrag());
    }
    if (_desktopMiniMode) {
      HapticDirector.instance.play(PetHapticPattern.petTap);
      SoundDirector.instance.play(PetSoundCue.petTap);
      _showWhisper('安家在这里啦~', tone: WhisperTone.calm);
      _syncDesktopRoamLoop(initialDelaySec: 14);
    }
  }

  void _recordAutonomousActionId(String id) {
    _recentAutonomousActionIds.remove(id);
    _recentAutonomousActionIds.add(id);
    while (_recentAutonomousActionIds.length > 4) {
      _recentAutonomousActionIds.removeAt(0);
    }
  }

  void _performDesktopPetTrick(String trickKey) {
    final action = trickKey == 'random'
        ? PetAutonomyEngine.pickRandomTrick(
            random: _roamRandom,
            recentIds: _recentAutonomousActionIds,
          )
        : (PetAutonomyEngine.findById(trickKey) ??
              PetAutonomyEngine.trickCatalog.first);
    _recordAutonomousActionId(action.id);
    final cue = switch (action.reaction) {
      PetReactionKind.dance ||
      PetReactionKind.roll ||
      PetReactionKind.twirl => PetSoundCue.petCombo,
      PetReactionKind.toss => PetSoundCue.coinDrop,
      _ => PetSoundCue.petTap,
    };
    SoundDirector.instance.play(cue);
    HapticDirector.instance.play(PetHapticPattern.petTap);
    setState(() {
      _emitFx(
        action.fxKind,
        caption: action.caption,
        reaction: action.reaction,
        faceOverride: action.face,
        faceDurationMs: action.faceDurationMs,
        showFxOverlay: action.showFxOverlay,
      );
    });
    _showWhisper(action.whisper, tone: WhisperTone.calm);
  }

  void _startDesktopPetActivity(String kind) {
    switch (kind) {
      case 'work':
        _handleCareAction(
          const StartActivityAction(
            activityType: PetActivityType.working,
            label: '咖啡馆安静打工中',
            durationHours: 2,
          ),
        );
      case 'study':
        _handleCareAction(
          const StartActivityAction(
            activityType: PetActivityType.studying,
            label: '窗边安静学习中',
            durationHours: 2,
          ),
        );
      case 'travel':
        _handleCareAction(
          const StartActivityAction(
            activityType: PetActivityType.traveling,
            label: '轻装出门小旅行',
            durationHours: 3,
          ),
        );
    }
  }

  /// 桌宠浮窗上的照料入口：缺货时在气泡温和提醒，不强行切走桌宠形态
  void _handleDesktopPetCareAction(PetAction action) {
    final (outOfStock, hint) = switch (action) {
      FeedAction() => (_snapshot.inventory.food <= 0, '正餐用完啦，点「工作台」去商场补货~'),
      SnackAction() => (_snapshot.inventory.snack <= 0, '零食吃光啦，点「工作台」去商场补货~'),
      MedicineAction() => (
        _snapshot.inventory.medicine <= 0,
        '药剂用完啦，点「工作台」去商场补货~',
      ),
      _ => (false, ''),
    };
    if (outOfStock) {
      _showWhisper(hint, tone: WhisperTone.notice);
      return;
    }
    _handleCareAction(action);
  }

  Future<void> _handleOpenDesktopPetContextMenu() async {
    final pet = _snapshot.pet;
    final stats = _snapshot.stats;
    final summary =
        '${pet.name} · LV.${pet.level} · 饱食 ${stats.hunger}% · 心情 ${stats.mood}% · ${pet.coins} 釉币';
    await NativeBridge.instance.showDesktopPetContextMenu({
      'summary': summary,
      'foodCount': _snapshot.inventory.food,
      'snackCount': _snapshot.inventory.snack,
      'medicineCount': _snapshot.inventory.medicine,
      'poopCount': _snapshot.events.poopCount,
      'coinDrop': _snapshot.events.coinDrop,
      'isSick': stats.isSick,
      'isBusyActivity': _snapshot.activity.type != PetActivityType.idle,
      'activityLabel': _snapshot.activity.label ?? '',
      'roamingEnabled': _desktopPetPrefs.roamingEnabled,
      'roamingStyle': _desktopPetPrefs.roamingStyle.wireValue,
      'followCursorEnabled': _desktopPetPrefs.followCursor,
      'alwaysOnTop': _supportsIndependentPetWindow
          ? _desktopPetPrefs.petAlwaysOnTop
          : _desktopAlwaysOnTop,
      'scale': _desktopPetPrefs.petScale,
      'pendingDecisionCount': _snapshot.pendingDecisions.length,
    });
  }

  void _applyDesktopPetModeLocal({
    required bool enabled,
    required bool syncNativeWindow,
  }) {
    setState(() {
      _desktopMiniMode = enabled;
      if (enabled) {
        _currentTab = PocketPetTab.livingRoom;
        _desktopAlwaysOnTop = _desktopPetPrefs.petAlwaysOnTop;
      } else {
        _desktopAlwaysOnTop = _desktopStandardAlwaysOnTop;
        _desktopPetHovering = false;
        _desktopPetDragging = false;
        _desktopNativeDragActive = false;
        _desktopPetDragTilt = 0.0;
        _desktopPetDragVelocity = Offset.zero;
        _desktopCursorLookOffset = Offset.zero;
      }
    });
    if (syncNativeWindow) {
      unawaited(
        NativeBridge.instance.setDesktopWindowMode(
          enabled ? DesktopWindowMode.pet : DesktopWindowMode.standard,
          petScale: _desktopPetPrefs.petScale,
          petAlwaysOnTop: _desktopPetPrefs.petAlwaysOnTop,
        ),
      );
    }
    _cancelPendingDesktopScaleShrink();
    _nativePetWindowScale = _desktopPetPrefs.scalePreset.scale;
    if (enabled) {
      _stopLivingRoomAutonomyLoop();
      _syncDesktopRoamLoop(initialDelaySec: 8);
      _showWhisper(
        '到桌面上陪你啦~ 拖我可放到屏幕任意位置，右键打开菜单',
        tone: WhisperTone.calm,
      );
    } else {
      _cancelDesktopTeleport();
      _stopDesktopRoamLoop();
      _syncLivingRoomAutonomyLoop(initialDelaySec: 9);
      _showWhisper('已展开桌面工作台', tone: WhisperTone.calm);
    }
  }

  Future<void> _handleToggleDesktopMiniMode() async {
    if (_supportsIndependentPetWindow) {
      _setDesktopPetWindowVisible(
        !_desktopPetWindowVisible,
        syncNativeWindow: true,
        announce: true,
      );
      return;
    }
    final nextPet = !_desktopMiniMode;
    _applyDesktopPetModeLocal(enabled: nextPet, syncNativeWindow: true);
  }

  Future<void> _handleToggleDesktopAlwaysOnTop(
    bool enabled, {
    String? target,
  }) async {
    if (_supportsIndependentPetWindow) {
      final effectiveTarget = target ?? 'workbench';
      if (effectiveTarget == 'pet') {
        setState(() {
          _desktopPetPrefs = _desktopPetPrefs.copyWith(petAlwaysOnTop: enabled);
        });
        unawaited(_repository.saveDesktopPetPreferences(_desktopPetPrefs));
        await NativeBridge.instance.setDesktopAlwaysOnTop(
          enabled,
          target: 'pet',
        );
        _schedulePushDesktopPetOverlayState();
        if (!mounted) return;
        _showWhisper(
          enabled ? '桌宠已始终置顶，浮于其他应用之上' : '已取消桌宠始终置顶',
          tone: WhisperTone.calm,
        );
        return;
      }
      setState(() {
        _desktopStandardAlwaysOnTop = enabled;
        _desktopAlwaysOnTop = enabled;
      });
      await NativeBridge.instance.setDesktopAlwaysOnTop(
        enabled,
        target: 'workbench',
      );
      if (!mounted) return;
      _showWhisper(
        enabled ? '控制台已始终置顶' : '已取消控制台置顶',
        tone: WhisperTone.calm,
      );
      return;
    }

    setState(() {
      _desktopAlwaysOnTop = enabled;
      if (_desktopMiniMode) {
        _desktopPetPrefs = _desktopPetPrefs.copyWith(petAlwaysOnTop: enabled);
      } else {
        _desktopStandardAlwaysOnTop = enabled;
      }
    });
    unawaited(_repository.saveDesktopPetPreferences(_desktopPetPrefs));
    await NativeBridge.instance.setDesktopAlwaysOnTop(enabled);
    if (!mounted) return;
    _showWhisper(
      enabled ? '已始终置顶，浮于其他应用之上' : '已取消窗口置顶',
      tone: WhisperTone.calm,
    );
  }

  void _cancelPendingDesktopScaleShrink() {
    _desktopScaleShrinkFallbackTimer?.cancel();
    _desktopScaleShrinkFallbackTimer = null;
    _pendingNativeShrinkScale = null;
  }

  void _flushPendingDesktopScaleShrink() {
    final pendingScale = _pendingNativeShrinkScale;
    _desktopScaleShrinkFallbackTimer?.cancel();
    _desktopScaleShrinkFallbackTimer = null;
    _pendingNativeShrinkScale = null;
    if (pendingScale == null) return;
    _nativePetWindowScale = pendingScale;
    unawaited(NativeBridge.instance.setDesktopPetScale(pendingScale));
  }

  /// 协调原生透明窗口与 Flutter 缩放动画时序：
  /// 放大时立刻扩窗防裁切；缩小时先保持大画布播完弹性缩小动画，再静默收窗实现 0px 跳变。
  void _scheduleDesktopPetScaleWindowSync({
    required DesktopPetScalePreset prevPreset,
    required DesktopPetScalePreset nextPreset,
  }) {
    if (!_desktopMiniMode) {
      _cancelPendingDesktopScaleShrink();
      _nativePetWindowScale = nextPreset.scale;
      unawaited(NativeBridge.instance.setDesktopPetScale(nextPreset.scale));
      return;
    }

    HapticDirector.instance.play(PetHapticPattern.petTap);
    SoundDirector.instance.play(PetSoundCue.petTap);
    if (_desktopRoamDriver.isActive) {
      _stopDesktopRoamLoop();
    }

    final currentWindowScale = _nativePetWindowScale ?? prevPreset.scale;
    if (nextPreset.scale > currentWindowScale + 0.001) {
      _cancelPendingDesktopScaleShrink();
      _nativePetWindowScale = nextPreset.scale;
      unawaited(NativeBridge.instance.setDesktopPetScale(nextPreset.scale));
      return;
    }
    if (nextPreset.scale < currentWindowScale - 0.001) {
      _desktopScaleShrinkFallbackTimer?.cancel();
      _pendingNativeShrinkScale = nextPreset.scale;
      _desktopScaleShrinkFallbackTimer = Timer(
        DesktopPetScaleTransition.duration + const Duration(milliseconds: 140),
        _flushPendingDesktopScaleShrink,
      );
      return;
    }
    _cancelPendingDesktopScaleShrink();
  }

  void _handleDesktopScaleTransitionComplete(
    DesktopPetScalePreset settledPreset,
  ) {
    final pendingScale = _pendingNativeShrinkScale;
    if (pendingScale != null &&
        (pendingScale - settledPreset.scale).abs() < 0.001) {
      _flushPendingDesktopScaleShrink();
    }
  }

  void _handleUpdateDesktopPetPreferences(
    DesktopPetPreferences next, {
    String? whisper,
  }) {
    final prev = _desktopPetPrefs;
    if (prev == next) return;
    setState(() {
      _desktopPetPrefs = next;
      if (!next.followCursor) {
        _desktopCursorLookOffset = Offset.zero;
      }
      if (!next.roamingEnabled) {
        _desktopRoamDriver.stopImmediately();
      }
    });
    unawaited(_repository.saveDesktopPetPreferences(next));
    unawaited(
      NativeBridge.instance.syncDesktopPetNativeConfig(
        followCursor: next.followCursor,
        closeWorkbenchToPet: next.closeWorkbenchToPet,
        roamingEnabled: next.roamingEnabled,
        petAlwaysOnTop: next.petAlwaysOnTop,
      ),
    );
    if ((prev.petScale - next.petScale).abs() > 0.001) {
      if (_supportsIndependentPetWindow) {
        if (_desktopPetWindowVisible) {
          // 双窗并存时由独立桌宠浮窗自身编排「放大先扩窗、缩小后缩窗」动画时序
          HapticDirector.instance.play(PetHapticPattern.petTap);
          SoundDirector.instance.play(PetSoundCue.petTap);
        } else {
          unawaited(
            NativeBridge.instance.setDesktopPetScale(next.scalePreset.scale),
          );
        }
      } else {
        _scheduleDesktopPetScaleWindowSync(
          prevPreset: prev.scalePreset,
          nextPreset: next.scalePreset,
        );
      }
    }
    if (_supportsIndependentPetWindow) {
      _schedulePushDesktopPetOverlayState();
    } else if (next.roamingEnabled || _petRandomActionsEnabled) {
      _syncDesktopRoamLoop(initialDelaySec: next.roamingEnabled ? 4 : 9);
    } else {
      _stopDesktopRoamLoop();
    }
    if (whisper != null && whisper.isNotEmpty) {
      _showWhisper(whisper, tone: WhisperTone.calm);
    }
  }

  void _handleToggleRandomActions(bool enabled) {
    if (_petRandomActionsEnabled == enabled) return;
    setState(() => _petRandomActionsEnabled = enabled);
    unawaited(_repository.saveRandomActionsEnabled(enabled));
    if (_desktopMiniMode) {
      _syncDesktopRoamLoop(initialDelaySec: 7);
    } else {
      _syncLivingRoomAutonomyLoop(initialDelaySec: 6);
    }
    _showWhisper(
      enabled ? '已开启自主随机动作，待机时会自己玩耍喔' : '已关闭自主随机动作，保持安静陪伴',
      tone: WhisperTone.calm,
    );
  }

  void _stopLivingRoomAutonomyLoop() {
    _livingRoomAutonomyTimer?.cancel();
    _livingRoomAutonomyTimer = null;
  }

  /// 移动端与桌面工作台客厅统一自主随机动作循环：
  /// 仅在前台且停留在客厅时低频自然触发，绝不修改状态机数值、绝不打断用户连击互动。
  void _syncLivingRoomAutonomyLoop({int? initialDelaySec}) {
    final shouldRun =
        _petRandomActionsEnabled &&
        _appInForeground &&
        !_desktopMiniMode &&
        _currentTab == PocketPetTab.livingRoom;
    if (!shouldRun) {
      _stopLivingRoomAutonomyLoop();
      return;
    }
    _livingRoomAutonomyTimer?.cancel();
    final delaySec = initialDelaySec ?? (7 + _roamRandom.nextInt(7));
    _livingRoomAutonomyTimer = Timer(Duration(seconds: delaySec), () {
      if (!mounted ||
          !_petRandomActionsEnabled ||
          !_appInForeground ||
          _desktopMiniMode ||
          _currentTab != PocketPetTab.livingRoom) {
        return;
      }
      if (_ceremony == null) {
        _triggerLivingRoomRandomAction();
      }
      _syncLivingRoomAutonomyLoop();
    });
  }

  void _triggerLivingRoomRandomAction() {
    final action = PetAutonomyEngine.pickNext(
      snapshot: _snapshot,
      random: _roamRandom,
      recentIds: _recentAutonomousActionIds,
    );
    _recordAutonomousActionId(action.id);
    setState(() {
      _emitFx(
        action.fxKind,
        caption: action.caption,
        reaction: action.reaction,
        faceOverride: action.face,
        faceDurationMs: action.faceDurationMs,
        showFxOverlay: action.showFxOverlay,
      );
    });
  }

  String _teleportAnchorLabel(String anchor) {
    return switch (anchor) {
      'top_left' => '左上角',
      'top_right' => '右上角',
      'bottom_left' => '左下角',
      'center' => '屏幕正中',
      _ => '右下角',
    };
  }

  void _onTeleportAnimTick() {
    final current = _teleportState.value;
    if (current.phase != DesktopPetTeleportPhase.departing &&
        current.phase != DesktopPetTeleportPhase.arriving) {
      return;
    }
    final progress = _teleportAnimController.value;
    _teleportState.value = DesktopPetTeleportState(
      phase: current.phase,
      progress: progress,
      portalSide: current.portalSide,
      targetAnchor: current.targetAnchor,
    );
    if (!_teleportMidCueFired) {
      if (current.phase == DesktopPetTeleportPhase.departing &&
          progress >= 0.44) {
        _teleportMidCueFired = true;
        SoundDirector.instance.play(PetSoundCue.careClean);
      } else if (current.phase == DesktopPetTeleportPhase.arriving &&
          progress >= 0.64) {
        _teleportMidCueFired = true;
        SoundDirector.instance.play(PetSoundCue.petTap);
        HapticDirector.instance.play(PetHapticPattern.petTap);
      }
    }
  }

  void _cancelDesktopTeleport() {
    _teleportSessionId++;
    _teleportMidCueFired = false;
    if (_teleportAnimController.isAnimating) {
      _teleportAnimController.stop(canceled: true);
    }
    if (_teleportState.value.isActive) {
      _teleportState.value = DesktopPetTeleportState.idle;
    }
  }

  void _handleTeleportDesktopPet(String anchor, {bool arriveOnly = false}) {
    if (_supportsIndependentPetWindow) {
      if (!_desktopPetWindowVisible) {
        _setDesktopPetWindowVisible(
          true,
          syncNativeWindow: true,
          announce: false,
        );
      } else {
        _pushDesktopPetOverlayStateNow();
      }
      unawaited(
        NativeBridge.instance.triggerDesktopPetTeleport(
          anchor,
          arriveOnly: arriveOnly,
        ),
      );
      return;
    }
    if (!_desktopMiniMode) {
      _applyDesktopPetModeLocal(enabled: true, syncNativeWindow: true);
    }
    // 若门已打开且宠物正准备钻入，连续换目标时只需刷新落地锚点，避免门面闪烁重启
    if (!arriveOnly &&
        _teleportState.value.phase == DesktopPetTeleportPhase.departing) {
      _teleportTargetAnchor = anchor;
      return;
    }
    _stopDesktopRoamLoop();
    _flushPendingDesktopScaleShrink();
    if (_desktopPetDragging) {
      _desktopPetDragging = false;
      _desktopNativeDragActive = false;
      _desktopPetDragTilt = 0.0;
      _desktopPetDragVelocity = Offset.zero;
      unawaited(NativeBridge.instance.endDesktopPetDrag());
    }
    unawaited(_runDesktopTeleportSequence(anchor, arriveOnly: arriveOnly));
  }

  Future<void> _runDesktopTeleportSequence(
    String anchor, {
    required bool arriveOnly,
  }) async {
    _cancelDesktopTeleport();
    final sessionId = ++_teleportSessionId;
    _teleportTargetAnchor = anchor;

    bool isSessionValid() =>
        mounted && sessionId == _teleportSessionId && _desktopMiniMode;

    double departSide;
    if (!arriveOnly) {
      final metrics = await NativeBridge.instance.getDesktopScreenMetrics();
      if (!isSessionValid()) return;

      Offset? curOrigin;
      Offset? dstOrigin;
      if (metrics != null) {
        curOrigin = Offset(metrics.windowFrame.x, metrics.windowFrame.y);
        dstOrigin = DesktopPetRoamPlanner.computeAnchorOrigin(
          anchor: _teleportTargetAnchor,
          windowSize: Size(
            metrics.windowFrame.width,
            metrics.windowFrame.height,
          ),
          screenVisibleFrame: metrics.screenVisibleFrame,
        );
      }
      departSide = TeleportPortalTimeline.resolveDepartSide(
        anchor: _teleportTargetAnchor,
        currentOrigin: curOrigin,
        targetOrigin: dstOrigin,
      );

      // 第一幕：在宠物面前裂开窑光传送门，宠物注视蓄力后纵身跃入，门收拢闭合
      SoundDirector.instance.play(PetSoundCue.syncPulse);
      HapticDirector.instance.play(PetHapticPattern.petTap);
      _teleportMidCueFired = false;
      _teleportState.value = DesktopPetTeleportState(
        phase: DesktopPetTeleportPhase.departing,
        progress: 0.0,
        portalSide: departSide,
        targetAnchor: _teleportTargetAnchor,
      );
      _teleportAnimController.duration = TeleportPortalTimeline.departDuration;
      try {
        await _teleportAnimController.forward(from: 0.0).orCancel;
      } on TickerCanceled {
        return;
      }
      if (!isSessionValid()) return;

      // 幕间无痕迁移：宠物与入口门完全不可见时瞬移窗口至目标锚点
      final destination = _teleportTargetAnchor;
      _teleportState.value = DesktopPetTeleportState(
        phase: DesktopPetTeleportPhase.transit,
        progress: 0.0,
        portalSide: -departSide,
        targetAnchor: destination,
      );
      await NativeBridge.instance.teleportDesktopPet(
        destination,
        animated: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 36));
      if (!isSessionValid()) return;
    } else {
      departSide = TeleportPortalTimeline.resolveDepartSide(
        anchor: _teleportTargetAnchor,
      );
    }

    // 第二幕：在目标位置开启出口传送门（动量连贯位于来向侧），宠物跃出落地后门闭合
    final arriveSide = -departSide;
    SoundDirector.instance.play(PetSoundCue.syncPulse);
    _teleportMidCueFired = false;
    _teleportState.value = DesktopPetTeleportState(
      phase: DesktopPetTeleportPhase.arriving,
      progress: 0.0,
      portalSide: arriveSide,
      targetAnchor: _teleportTargetAnchor,
    );
    _teleportAnimController.duration = TeleportPortalTimeline.arriveDuration;
    try {
      await _teleportAnimController.forward(from: 0.0).orCancel;
    } on TickerCanceled {
      return;
    }
    if (!isSessionValid()) return;

    _teleportState.value = DesktopPetTeleportState.idle;
    _syncDesktopRoamLoop(initialDelaySec: 12);
    _showWhisper(
      '穿过传送门来到${_teleportAnchorLabel(_teleportTargetAnchor)}啦~',
      tone: WhisperTone.calm,
    );
  }

  void _stopDesktopRoamLoop() {
    _desktopRoamPauseTimer?.cancel();
    _desktopRoamPauseTimer = null;
    _desktopRoamDriver.stopImmediately();
  }

  void _syncDesktopRoamLoop({int? initialDelaySec}) {
    final canRoam = _desktopPetPrefs.roamingEnabled;
    final canIdleAct = _petRandomActionsEnabled;
    if (!_isDesktopHost || !_desktopMiniMode || (!canRoam && !canIdleAct)) {
      _stopDesktopRoamLoop();
      return;
    }
    _desktopRoamPauseTimer?.cancel();
    final delaySec =
        initialDelaySec ??
        DesktopPetRoamPlanner.selectNextRoamDelaySec(
          snapshot: _snapshot,
          random: _roamRandom,
        );
    _desktopRoamPauseTimer = Timer(Duration(seconds: delaySec), () {
      if (!mounted || !_desktopMiniMode) return;
      final roamNow = _desktopPetPrefs.roamingEnabled;
      final actNow = _petRandomActionsEnabled;
      if (!roamNow && !actNow) return;

      if (_desktopPetDragging ||
          _desktopPetHovering ||
          _teleportState.value.isActive ||
          _desktopRoamDriver.isActive ||
          _snapshot.pendingDecisions.isNotEmpty) {
        _syncDesktopRoamLoop(initialDelaySec: 8);
        return;
      }
      // 生病时不乱跑，但仍可做轻柔的随机提醒小动作
      if (_snapshot.stats.isSick) {
        if (actNow) {
          _triggerDesktopIdleBeat();
        }
        _syncDesktopRoamLoop(initialDelaySec: 12);
        return;
      }
      // 开启漫步时：62% 跨屏漫步 + 38% 原地随机表演；关闭漫步时：原地继续随机小动作
      if (roamNow && (!actNow || _roamRandom.nextDouble() < 0.62)) {
        unawaited(_startDesktopStroll());
      } else if (actNow) {
        _triggerDesktopIdleBeat();
        _syncDesktopRoamLoop();
      } else {
        _syncDesktopRoamLoop();
      }
    });
  }

  void _triggerDesktopIdleBeat({bool avoidWander = false}) {
    if (!mounted || !_desktopMiniMode || !_petRandomActionsEnabled) return;
    final recentIds = avoidWander
        ? [..._recentAutonomousActionIds, 'wander']
        : _recentAutonomousActionIds;
    final action = PetAutonomyEngine.pickNext(
      snapshot: _snapshot,
      random: _roamRandom,
      recentIds: recentIds,
    );
    _recordAutonomousActionId(action.id);
    setState(() {
      _emitFx(
        action.fxKind,
        caption: action.caption,
        reaction: action.reaction,
        faceOverride: action.face,
        faceDurationMs: action.faceDurationMs,
        showFxOverlay: action.showFxOverlay,
      );
    });
    if (_desktopPetPrefs.showIdleWhispers) {
      _showWhisper(action.whisper, tone: WhisperTone.calm);
    }
  }

  Future<void> _startDesktopStroll() async {
    final metrics = await NativeBridge.instance.getDesktopScreenMetrics();
    if (!mounted ||
        !_desktopMiniMode ||
        !_desktopPetPrefs.roamingEnabled ||
        _desktopPetDragging ||
        _desktopPetHovering ||
        _teleportState.value.isActive ||
        _snapshot.pendingDecisions.isNotEmpty) {
      return;
    }
    if (metrics == null) {
      // 无原生显示器宿主（例如无头测试环境）退化为原地生动小动作
      _triggerDesktopIdleBeat();
      _syncDesktopRoamLoop();
      return;
    }

    _desktopRoamDriver.startStroll(
      metrics: metrics,
      snapshot: _snapshot,
      style: _desktopPetPrefs.roamingStyle,
      random: _roamRandom,
    );
  }

  /// 桌面端冷启动后台静默自举：若连接器未运行则自动拉起，已有配置或新配置就绪即自动建连
  Future<void> _autoBootstrapDesktopBridge({MacBridgeConfig? existingCfg}) async {
    final launch = await NativeBridge.instance.ensureLocalBridgeRunning();
    if (!mounted) return;
    if (launch.ok && launch.config != null) {
      final cfg = MacBridgeConfig(
        baseUrl: launch.config!.baseUrl,
        bearerToken: launch.config!.bearerToken,
        bridgeId: launch.config!.bridgeId ?? existingCfg?.bridgeId,
        sttProvider: existingCfg?.sttProvider ?? 'cloud',
        enabled: true,
      );
      await _handleSaveMacBridgeConfig(cfg);
      return;
    }
    if (existingCfg != null && existingCfg.enabled) {
      await _bridgeClient.connect(existingCfg);
      return;
    }
    final discovered = await NativeBridge.instance.readLocalBridgeConfig();
    if (discovered != null && mounted) {
      final autoCfg = MacBridgeConfig(
        baseUrl: discovered.baseUrl,
        bearerToken: discovered.bearerToken,
        bridgeId: discovered.bridgeId,
        enabled: true,
      );
      await _handleSaveMacBridgeConfig(autoCfg);
    }
  }

  Future<({bool ok, String message})> _handleAutoDiscoverLocalBridge() async {
    final launch = await NativeBridge.instance.ensureLocalBridgeRunning();
    if (launch.ok && launch.config != null) {
      final cfg = MacBridgeConfig(
        baseUrl: launch.config!.baseUrl,
        bearerToken: launch.config!.bearerToken,
        bridgeId: launch.config!.bridgeId,
        enabled: true,
      );
      await _handleSaveMacBridgeConfig(cfg);
      return (
        ok: true,
        message: launch.started
            ? '已自动启动并连接本机桌面连接器（${launch.config!.baseUrl}）'
            : '已自动连接本机桌面连接器（${launch.config!.baseUrl}）',
      );
    }
    final discovered = await NativeBridge.instance.readLocalBridgeConfig();
    if (discovered != null) {
      final cfg = MacBridgeConfig(
        baseUrl: discovered.baseUrl,
        bearerToken: discovered.bearerToken,
        bridgeId: discovered.bridgeId,
        enabled: true,
      );
      await _handleSaveMacBridgeConfig(cfg);
      return (
        ok: true,
        message: '已读取配置并连接本机桌面连接器（${discovered.baseUrl}）',
      );
    }
    return (
      ok: false,
      message: launch.message.isNotEmpty
          ? launch.message
          : '未能自动启动本机连接器，可在终端运行一次 `pnpm quickstart`',
    );
  }

  /// 探测本机免 Key AI 模型（Ollama / LM Studio）与连接器侧环境变量就绪态
  Future<List<DiscoveredAiProvider>> _handleDiscoverAiProviders() async {
    final results = <DiscoveredAiProvider>[];
    final seenIds = <String>{};
    if (_bridgeConnectionState == MacBridgeConnectionState.connected) {
      final fromBridge = await _bridgeClient.discoverBridgeAiProviders();
      for (final item in fromBridge) {
        if (seenIds.add(item.id)) results.add(item);
      }
    }
    if (_isDesktopHost) {
      final direct = await _aiModelClient.discoverLocalProviders();
      for (final item in direct) {
        if (seenIds.add(item.id)) results.add(item);
      }
    }
    return results;
  }

  /// 一键开箱初始化：先确保本机连接器在线，再调用 POST /v1/quickstart 接入已装 AI 工具并同步免 Key 本地模型
  Future<BridgeQuickstartResult> _handleRunBridgeQuickstart({
    bool installService = false,
  }) async {
    if (_bridgeConnectionState != MacBridgeConnectionState.connected) {
      final auto = await _handleAutoDiscoverLocalBridge();
      if (!auto.ok) {
        return BridgeQuickstartResult(ok: false, message: auto.message);
      }
    }
    final res = await _bridgeClient.runQuickstart(
      applyDetectedIntegrations: true,
      installService: installService,
      autoSelectLocalAi: !_aiModelConfig.isReady,
    );
    if (res.ok &&
        res.aiAutoConfigured &&
        res.aiConfig != null &&
        res.aiConfig!.llmReady &&
        !_aiModelConfig.isReady &&
        mounted) {
      final autoAi = AiModelConfig(
        baseUrl: res.aiConfig!.baseUrl,
        model: res.aiConfig!.model,
        apiKey: '',
        enabled: true,
      );
      setState(() => _aiModelConfig = autoAi);
      unawaited(_repository.saveAiModelConfig(autoAi));
    }
    return res;
  }

  SettingsViewData _buildQuickSetupViewData() => SettingsViewData(
        snapshot: _snapshot,
        iosLiveActivityEnabled: _iosLiveActivityEnabled,
        hapticsEnabled: _hapticsEnabled,
        capabilities: _capabilities,
        notificationPreferences: _notificationPrefs,
        notificationPermission: _notificationPermission,
        scheduledNotifications: _scheduledNotifications,
        onUpdateNotificationPreferences: _handleUpdateNotificationPreferences,
        onRequestNotificationPermission: _handleRequestNotificationPermission,
        onUpdateCalibration: _handleUpdateCalibration,
        onToggleIosLiveActivity: _handleToggleIosLiveActivity,
        onToggleHaptics: _handleToggleHaptics,
        onToggleMacBridge: _handleToggleMacBridge,
        onExportRearScreen: (cal, {required preferShizuku, slotId}) =>
            _repository.exportRearScreenPackage(
              cal,
              preferShizuku: preferShizuku,
              slotId: slotId,
            ),
        isDesktopMode: _isDesktopHost,
        macBridgeConfig: _bridgeConfig,
        macBridgeConnectionState: _bridgeConnectionState,
        macBridgeError: _bridgeError,
        onSaveMacBridgeConfig: _handleSaveMacBridgeConfig,
        onAutoDiscoverLocalBridge: _isDesktopHost
            ? _handleAutoDiscoverLocalBridge
            : null,
        onFetchBridgeIntegrations: _bridgeClient.fetchIntegrations,
        onApplyBridgeIntegration: _bridgeClient.applyIntegration,
        onFetchPairingDetails: _bridgeClient.fetchPairingDetails,
        onRunBridgeQuickstart: _isDesktopHost
            ? _handleRunBridgeQuickstart
            : null,
        aiModelConfig: _aiModelConfig,
        onSaveAiModelConfig: _handleSaveAiModelConfig,
        onTestAiModelConfig: _handleTestAiModelConfig,
        onFetchBridgeAiConfig: _bridgeClient.fetchAiConfig,
        onDiscoverAiProviders: _handleDiscoverAiProviders,
        debugLogEnabled: _debugLogEnabled,
        onToggleDebugLog: _handleToggleDebugLog,
        onExportDiagnosticBundle: _handleExportDiagnosticBundle,
        onCopyDiagnosticSummary: _handleCopyDiagnosticSummary,
        onRevealDiagnosticFile: _handleRevealDiagnosticFile,
        onClearDiagnosticLogs: _handleClearDiagnosticLogs,
        onLoadDiagnosticLogs: _handleLoadDiagnosticLogs,
      );

  Future<void> _openQuickSetupModal() async {
    final notifier = ValueNotifier<SettingsViewData>(_buildQuickSetupViewData());
    _quickSetupNotifier = notifier;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Align(
        alignment: Alignment.bottomCenter,
        child: QuickSetupSheet(
          dataListenable: notifier,
          onOpenConnectorPage: () => _selectTab(PocketPetTab.settings),
          onOpenAiModelPage: () => _selectTab(PocketPetTab.settings),
        ),
      ),
    );
    if (_quickSetupNotifier == notifier) {
      _quickSetupNotifier = null;
    }
    notifier.dispose();
  }

  Future<bool> _handleOpenBridgeConsole() async {
    final url = _bridgeClient.consoleUrl ?? 'http://127.0.0.1:18765/console';
    final opened = await NativeBridge.instance.openExternalUrl(url);
    if (!mounted) return opened;
    if (opened) {
      _showWhisper('已在浏览器打开连接器控制中心', tone: WhisperTone.sync);
    } else {
      _showWhisper('请在浏览器访问 $url', tone: WhisperTone.notice);
    }
    return opened;
  }

  Future<AppUpdateCheckResult> _handleCheckAppUpdate() async {
    final platformName = switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      TargetPlatform.macOS => 'macos',
      TargetPlatform.windows => 'windows',
      TargetPlatform.linux => 'linux',
      TargetPlatform.fuchsia => 'unknown',
    };
    final result = await _updateService.checkForUpdate(platform: platformName);
    if (mounted) {
      setState(() => _latestUpdateResult = result);
    }
    return result;
  }

  Future<bool> _handleOpenExternalUrl(String url) async {
    return NativeBridge.instance.openExternalUrl(url);
  }

  DiagnosticBundleContext _buildDiagnosticContext() => DiagnosticBundleContext(
        capabilities: _capabilities,
        snapshot: _snapshot,
        rivAssetManifest: _rivAssetManifest,
        bridgeConnectionState: _bridgeConnectionState,
        bridgeConfig: _bridgeConfig,
        bridgeError: _bridgeError,
        clientDeviceId: _clientDeviceId,
        fetchRemoteBridgeBundle:
            _bridgeConnectionState == MacBridgeConnectionState.connected
                ? _bridgeClient.fetchDiagnosticExport
                : null,
      );

  Future<void> _handleToggleDebugLog(bool enabled) async {
    if (mounted) {
      setState(() => _debugLogEnabled = enabled);
    }
    AppLogger.instance.setDebugEnabled(enabled);
    await _repository.saveDebugLogEnabled(enabled);
    if (_bridgeConnectionState == MacBridgeConnectionState.connected) {
      unawaited(
        _bridgeClient.setRemoteLogLevel(enabled ? 'debug' : 'info'),
      );
    }
  }

  Future<DiagnosticExportResult> _handleExportDiagnosticBundle({
    bool includeRemoteBridge = true,
  }) async {
    return _diagnosticService.exportBundleToDevice(
      _buildDiagnosticContext(),
      includeRemoteBridge: includeRemoteBridge,
      preferShareSheet: defaultTargetPlatform == TargetPlatform.iOS,
    );
  }

  Future<void> _handleCopyDiagnosticSummary({
    bool includeRemoteBridge = true,
  }) async {
    await _diagnosticService.copySummaryToClipboard(
      _buildDiagnosticContext(),
      includeRemoteBridge: includeRemoteBridge,
    );
  }

  Future<bool> _handleRevealDiagnosticFile(String filePath) async {
    return NativeBridge.instance.revealFileInExplorer(filePath);
  }

  Future<void> _handleClearDiagnosticLogs() async {
    await AppLogger.instance.clear();
    await NativeBridge.instance.clearNativeLogs();
  }

  Future<List<AppLogEntry>> _handleLoadDiagnosticLogs() async {
    final results = await Future.wait<Object?>([
      AppLogger.instance.listEntries(limit: 200, includePersisted: true),
      NativeBridge.instance.readNativeLogs(limit: 120),
    ]);
    final flutterEntries = results[0] as List<AppLogEntry>;
    final rawNative = results[1] as List<Map<String, dynamic>>;
    final merged = List<AppLogEntry>.from(flutterEntries);
    for (final raw in rawNative) {
      final parsed = AppLogEntry.tryFromJson(raw);
      if (parsed != null) {
        merged.add(parsed);
      }
    }
    merged.sort((a, b) => b.ts.compareTo(a.ts));
    return merged;
  }

  Future<({bool ok, String message})> _handleSyncPetSnapshotNow() async {
    if (_bridgeConnectionState != MacBridgeConnectionState.connected) {
      return (ok: false, message: '桌面连接器尚未连线');
    }
    final remote = await _bridgeClient.fetchRemotePetSnapshot();
    var localChanged = false;
    if (remote != null) {
      final merged = mergeRemoteSnapshot(_snapshot, remote.snapshot);
      final mergedKey = canonicalPetSyncKey(merged);
      localChanged = mergedKey != canonicalPetSyncKey(_snapshot);
      final remoteNeedsUpdate =
          mergedKey != canonicalPetSyncKey(remote.snapshot);
      if (localChanged) {
        _applyRemotePetSnapshot(remote, announce: false);
      }
      if (localChanged && !remoteNeedsUpdate) {
        return (
          ok: true,
          message: '已拉取最新跨端宠物存档（LV.${_snapshot.pet.level}）',
        );
      }
    }
    final pushed = await _bridgeClient.syncPetSnapshot(
      _snapshot,
      source: _petSyncPlatformTag,
      deviceId: _clientDeviceId.isEmpty ? null : _clientDeviceId,
      preferHttp: true,
    );
    if (pushed) {
      _lastRemoteSyncedSnapshotJson = jsonEncode(_snapshot.toJson());
      return (
        ok: true,
        message: localChanged
            ? '已双向合并并同步「${_snapshot.pet.name}」最新进度'
            : '已将「${_snapshot.pet.name}」最新进度同步至连接器',
      );
    }
    return (ok: false, message: '同步失败，请检查桌面连接器连通性');
  }

  void _handleUpdateNotificationPreferences(NotificationPreferences prefs) {
    if (prefs == _notificationPrefs) return;
    final turningOn = !_notificationPrefs.enabled && prefs.enabled;
    setState(() => _notificationPrefs = prefs);
    SoundDirector.instance.updateNotificationPreferences(prefs);
    unawaited(_repository.saveNotificationPreferences(prefs));
    // 偏好变更只重排计划并清理失效通知，不追发存量待办
    unawaited(_syncNotifications(emitNewDecisionAlerts: false));
    // 用户重新开启总开关时若尚未获系统授权，主动拉起权限申请
    if (turningOn &&
        (_notificationPermission ==
                NotificationPermissionStatus.notDetermined ||
            _notificationPermission == NotificationPermissionStatus.denied)) {
      unawaited(_handleRequestNotificationPermission());
    }
  }

  void _handleUpdateSoundPreferences(SoundPreferences prefs) {
    if (prefs == _soundPrefs) return;
    setState(() => _soundPrefs = prefs);
    SoundDirector.instance.updatePreferences(prefs);
    unawaited(_repository.saveSoundPreferences(prefs));
  }

  Future<void> _handleRequestNotificationPermission({
    bool silentIfDismissed = false,
  }) async {
    final before = _notificationPermission;
    final status = await _notificationCoordinator.requestPermission();
    if (!mounted) return;
    setState(() => _notificationPermission = status);
    if (status == NotificationPermissionStatus.granted) {
      _showWhisper(
        '系统通知权限已开启',
        tone: WhisperTone.sync,
        targets: const [LinkageTarget.dockSettings],
      );
    } else if (!silentIfDismissed) {
      _showWhisper(
        before == NotificationPermissionStatus.denied
            ? '请在系统通知设置中允许 Pocket Pet 发送通知'
            : '未获得通知权限，可在设置中随时开启',
        tone: WhisperTone.notice,
      );
    }
    await _syncNotifications(emitNewDecisionAlerts: false);
  }

  Future<bool> _handleSendTestNotification() async {
    final outcome = await _notificationCoordinator
        .sendTestNotificationWithPermissionCheck(_snapshot.pet.name);
    if (!mounted) return outcome.delivered;
    setState(() {
      _notificationPermission = outcome.permission;
      if (outcome.delivered) {
        _emitFx(PetFxKind.syncPulse, caption: '通知已就绪');
      }
    });
    if (outcome.delivered) {
      _showWhisper(
        '测试通知已发送，请查看通知栏',
        tone: WhisperTone.sync,
        targets: const [LinkageTarget.statusBadge, LinkageTarget.dockSettings],
      );
    } else if (outcome.permission == NotificationPermissionStatus.denied ||
        outcome.permission == NotificationPermissionStatus.notDetermined) {
      _showWhisper(
        '未开启系统通知权限，请在弹窗或系统设置中允许通知',
        tone: WhisperTone.notice,
      );
    } else {
      _showWhisper(
        '测试通知未送达，请先开启系统通知权限',
        tone: WhisperTone.notice,
      );
    }
    return outcome.delivered;
  }

  /// 面向小米手环 9 的高优震动提醒测试（走 pocket_pet_decisions 渠道，避免静默渠道被穿戴端过滤）
  Future<bool> _handleSendBandTestNotification() async {
    final outcome = await _notificationCoordinator
        .sendBandTestNotificationWithPermissionCheck(_snapshot.pet.name);
    if (!mounted) return outcome.delivered;
    setState(() {
      _notificationPermission = outcome.permission;
      if (outcome.delivered) {
        _emitFx(PetFxKind.syncPulse, caption: '手环测试已发出');
      }
    });
    if (outcome.delivered) {
      _showWhisper(
        '已走高优渠道发送手环提醒，请看手环是否震动',
        tone: WhisperTone.sync,
        targets: const [LinkageTarget.statusBadge, LinkageTarget.dockSettings],
      );
    } else {
      _showWhisper(
        '未开启系统通知权限，请先允许 Pocket Pet 发送通知',
        tone: WhisperTone.notice,
      );
    }
    return outcome.delivered;
  }

  /// 系统通知与扫码 Deep Link 路由：支持 pocketpet://pair 一键配对与 Tab 跳转
  void _handleNotificationRoute(String route) {
    // 处理完立即清空原生暂存路由，避免「即时回传 + 冷启动消费」重复投递
    unawaited(NativeBridge.instance.consumeInitialNotificationRoute());
    if (!mounted) return;

    if (route.startsWith('pocketpet://pair')) {
      final parsed = MacBridgeConfig.tryParsePairingInput(route);
      if (parsed != null) {
        _showWhisper(
          '正在配对并连接 Mac 协同桥接…',
          tone: WhisperTone.sync,
          targets: const [LinkageTarget.statusBadge, LinkageTarget.dockSettings],
        );
        unawaited(_handleSaveMacBridgeConfig(parsed));
      } else {
        _showWhisper('配对链接格式无效，请重新扫码', tone: WhisperTone.notice);
      }
      return;
    }

    final target = NotificationPlanner.parseNotificationRoute(route);
    if (target == null) return;

    // 温和照料提醒统一落地客厅：回到主角舞台即可直接喂食 / 清洁 / 用药
    final tab = switch (target.kind) {
      NotificationRouteKind.inbox => PocketPetTab.inbox,
      NotificationRouteKind.care => PocketPetTab.livingRoom,
      NotificationRouteKind.livingRoom => PocketPetTab.livingRoom,
    };
    setState(() {
      _currentTab = tab;
      if (tab == PocketPetTab.livingRoom) {
        _emitFx(PetFxKind.syncPulse, caption: '回来啦');
      }
    });
    final petName = _snapshot.pet.name;
    final hint = switch (target.kind) {
      NotificationRouteKind.inbox =>
        target.decisionId == null ? '已回到决策信箱' : '已为你定位到待拍板决策',
      NotificationRouteKind.care => '已回到客厅，看看$petName吧',
      NotificationRouteKind.livingRoom => '欢迎回到$petName身边',
    };
    _showWhisper(
      hint,
      tone: target.kind == NotificationRouteKind.inbox
          ? WhisperTone.decision
          : WhisperTone.sync,
      targets: target.kind == NotificationRouteKind.inbox
          ? const [LinkageTarget.dockInbox, LinkageTarget.decisionBar]
          : const [LinkageTarget.statusBadge],
    );
  }

  void _showWhisper(
    String text, {
    WhisperTone tone = WhisperTone.calm,
    WhisperAction? action,
    Duration? duration,
    Iterable<LinkageTarget> targets = const [],
    String? careActionKey,
    bool isLevelUp = false,
  }) {
    // 晋升仪式进行期间不以底部胶囊抢镜
    if (_ceremony != null) return;
    final wrappedAction = action == null
        ? null
        : WhisperAction(
            label: action.label,
            onTap: () {
              _choreographer.dismissWhisper();
              action.onTap();
            },
          );
    _choreographer.showWhisper(
      text,
      tone: tone,
      action: wrappedAction,
      duration: duration,
      targets: targets,
      careActionKey: careActionKey,
      isLevelUp: isLevelUp,
    );
  }

  String? _careActionKeyFor(PetAction action) => switch (action) {
        FeedAction() => 'feed',
        SnackAction() => 'snack',
        CleanAction() => 'clean',
        MedicineAction() => 'medicine',
        _ => null,
      };

  void _dispatch(
    PetAction action, {
    String? whisper,
    WhisperTone tone = WhisperTone.calm,
    bool emitTapFx = false,
    bool persist = true,
  }) {
    final prevLevel = _snapshot.pet.level;
    final prevExp = _snapshot.pet.exp;
    final prevCoins = _snapshot.pet.coins;
    final prevKilnShards = _snapshot.pet.kilnShards;
    final prevTravelStamps = _snapshot.pet.travelStamps;
    final prevOwnedCount = _snapshot.pet.ownedAccessories.length;
    final prevOwnedCoasterCount = _snapshot.pet.ownedCoasters.length;
    final prevFood = _snapshot.inventory.food;
    final prevSnack = _snapshot.inventory.snack;
    final prevMedicine = _snapshot.inventory.medicine;
    final next = applyAction(
      _snapshot,
      action,
      DateTime.now().millisecondsSinceEpoch,
    );

    final careKey = _careActionKeyFor(action);
    var careSucceeded = false;

    setState(() {
      _maybeDetectPromotion(next);
      _snapshot = next;
      if (next.pet.level > prevLevel) {
        HapticDirector.instance.play(PetHapticPattern.levelUp);
        SoundDirector.instance.play(PetSoundCue.levelUp);
        _emitFx(PetFxKind.levelUp, caption: '升级 LV.${next.pet.level}');
      } else {
        switch (action) {
          case FeedAction():
            if (next.inventory.food < prevFood) {
              careSucceeded = true;
              HapticDirector.instance.play(PetHapticPattern.careFeed);
              SoundDirector.instance.play(PetSoundCue.careFeed);
              _emitFx(PetFxKind.feed, caption: '+30 饱食');
            } else {
              HapticDirector.instance.play(PetHapticPattern.decisionDeny);
              SoundDirector.instance.play(PetSoundCue.decisionDeny);
            }
          case SnackAction():
            if (next.inventory.snack < prevSnack) {
              careSucceeded = true;
              HapticDirector.instance.play(PetHapticPattern.careFeed);
              SoundDirector.instance.play(PetSoundCue.careFeed);
              _emitFx(PetFxKind.feed, caption: '+15 心情');
            } else {
              HapticDirector.instance.play(PetHapticPattern.decisionDeny);
              SoundDirector.instance.play(PetSoundCue.decisionDeny);
            }
          case CleanAction():
            careSucceeded = true;
            HapticDirector.instance.play(PetHapticPattern.careClean);
            SoundDirector.instance.play(PetSoundCue.careClean);
            _emitFx(PetFxKind.clean, caption: '焕然一新');
          case MedicineAction():
            if (next.inventory.medicine < prevMedicine) {
              careSucceeded = true;
              HapticDirector.instance.play(PetHapticPattern.careFeed);
              SoundDirector.instance.play(PetSoundCue.careFeed);
              _emitFx(PetFxKind.heal, caption: '+40 健康');
            } else {
              HapticDirector.instance.play(PetHapticPattern.decisionDeny);
              SoundDirector.instance.play(PetSoundCue.decisionDeny);
            }
          case CollectCoinsAction():
            HapticDirector.instance.play(PetHapticPattern.coinDrop);
            SoundDirector.instance.play(PetSoundCue.coinDrop);
            _emitFx(PetFxKind.coinReward, caption: '金币入袋');
          case ClaimDailyCheckInAction():
            if (next.pet.coins > prevCoins) {
              HapticDirector.instance.play(PetHapticPattern.coinDrop);
              SoundDirector.instance.play(PetSoundCue.coinDrop);
              _emitFx(
                PetFxKind.coinReward,
                caption: '+${next.pet.coins - prevCoins} 金币',
              );
            }
          case ClaimAchievementRewardAction():
            if (next.pet.coins > prevCoins) {
              HapticDirector.instance.play(PetHapticPattern.coinDrop);
              SoundDirector.instance.play(PetSoundCue.coinDrop);
              _emitFx(
                PetFxKind.coinReward,
                caption: '+${next.pet.coins - prevCoins} 金币',
              );
            }
          case BuyAccessoryAction():
            if (next.pet.ownedAccessories.length > prevOwnedCount) {
              HapticDirector.instance.play(PetHapticPattern.coinDrop);
              SoundDirector.instance.play(PetSoundCue.coinDrop);
              _emitFx(PetFxKind.coinReward, caption: '解锁新配饰');
            }
          case RedeemStampItemAction():
            if (next.pet.travelStamps < prevTravelStamps) {
              HapticDirector.instance.play(PetHapticPattern.coinDrop);
              SoundDirector.instance.play(PetSoundCue.coinDrop);
              _emitFx(PetFxKind.coinReward, caption: '邮戳兑换完成');
            }
          case UseKilnTeaAction():
            if (next.pet.kilnShards < prevKilnShards ||
                next.pet.exp > prevExp) {
              HapticDirector.instance.play(PetHapticPattern.careFeed);
              SoundDirector.instance.play(PetSoundCue.careFeed);
              _emitFx(
                PetFxKind.feed,
                caption: '+${next.pet.exp - prevExp} 经验',
              );
            }
          case ClaimWeeklyJournalAction():
            if (next.pet.weeklyRewardClaimed &&
                next.pet.coins > prevCoins) {
              HapticDirector.instance.play(PetHapticPattern.levelUp);
              SoundDirector.instance.play(PetSoundCue.levelUp);
              _emitFx(PetFxKind.coinReward, caption: '本周窑晶匣入袋');
            }
          case BuyCoasterAction():
            if (next.pet.ownedCoasters.length > prevOwnedCoasterCount) {
              HapticDirector.instance.play(PetHapticPattern.coinDrop);
              SoundDirector.instance.play(PetSoundCue.coinDrop);
              _emitFx(PetFxKind.dressUp, caption: '已换上新茶托');
            }
          case EquipCoasterAction():
            HapticDirector.instance.play(PetHapticPattern.petTap);
            SoundDirector.instance.play(PetSoundCue.petTap);
            _emitFx(PetFxKind.dressUp, caption: '茶托已切换');
          case PetTapAction():
            if (emitTapFx) {
              HapticDirector.instance.play(PetHapticPattern.petTap);
              SoundDirector.instance.play(PetSoundCue.petTap);
              final gained = next.pet.exp - prevExp;
              _emitFx(
                PetFxKind.tap,
                caption: gained > 0 ? '+$gained EXP' : '心情 +6',
              );
            }
          default:
            break;
        }
      }
    });

    final linkedTargets = <LinkageTarget>[
      if (careSucceeded && careKey != null) LinkageTarget.careBar,
      if (next.pet.level > prevLevel || next.pet.exp > prevExp)
        LinkageTarget.levelStrip,
    ];
    final effectiveTone = next.pet.level > prevLevel
        ? WhisperTone.celebrate
        : (action is CollectCoinsAction ||
                action is ClaimDailyCheckInAction ||
                action is ClaimAchievementRewardAction
            ? WhisperTone.celebrate
            : tone);

    if (next.pet.level > prevLevel) {
      final levelBonus = computeLevelUpBonus(prevLevel, next.pet.level);
      final rewardNote = levelBonus.coins > 0 || levelBonus.kilnShards > 0
          ? ' · 贺礼 +${levelBonus.coins}釉币 +${levelBonus.kilnShards}窑晶'
          : '';
      _showWhisper(
        '${next.pet.name}升到 LV.${next.pet.level} 了$rewardNote',
        tone: WhisperTone.celebrate,
        action: WhisperAction(label: '档案', onTap: _openGrowthArchive),
        targets: linkedTargets,
        careActionKey: careKey,
        isLevelUp: true,
      );
    } else if (whisper != null) {
      _showWhisper(
        whisper,
        tone: effectiveTone,
        targets: linkedTargets,
        careActionKey: careKey,
      );
    } else if (linkedTargets.isNotEmpty) {
      _choreographer.emitPulse(linkedTargets, careActionKey: careKey);
    }
    if (persist) {
      _persistSnapshot();
    } else {
      _scheduleTapPersist();
    }
    // 用户刚刚主动互动过，顺延下一次客厅随机动作，避免抢戏打断手感
    if (!_desktopMiniMode && _currentTab == PocketPetTab.livingRoom) {
      _syncLivingRoomAutonomyLoop(initialDelaySec: 11);
    }
  }

  /// 连击结算回调：前 3 击与里程碑逐次结算 pet_tap，落盘统一合并延迟
  void _handlePetTapSettled(int comboCount) {
    // 单次轻点不算「连击」，仅在 ×2 起携带 comboCount，避免把历史最高连击记成 1
    final countedCombo =
        comboCount >= kComboBadgeMinCount ? comboCount : null;
    // 先记录派发前的历史纪录，用于判断本次是否为「刷新纪录的里程碑」
    final prevMaxCombo = _snapshot.pet.maxTapCombo;
    final bonusCoins = countedCombo != null && countedCombo > prevMaxCombo
        ? (tapComboMilestoneCoins[countedCombo] ?? 0)
        : 0;
    _dispatch(
      PetTapAction(comboCount: countedCombo),
      whisper: switch (comboCount) {
        1 => '${_snapshot.pet.name}蹭了蹭你 · 心情 +6',
        _ when bonusCoins > 0 => '连击 ×$comboCount · 金币 +$bonusCoins',
        _ => null,
      },
      tone: bonusCoins > 0 ? WhisperTone.celebrate : WhisperTone.calm,
      persist: false,
    );
    if (bonusCoins > 0) {
      // 克制的暖琥珀金币飘字，与庆祝动效分层，不叠加新色块
      _emitFx(PetFxKind.coinReward, caption: '+$bonusCoins 金币');
    }
  }

  /// 一轮连击结束：仅在刷新历史最高纪录且尚未结算时补一次 pet_tap，落盘纪录
  void _handleComboEnd(int finalCount) {
    if (finalCount < kComboBadgeMinCount) return;
    if (finalCount <= _snapshot.pet.maxTapCombo) return;
    _dispatch(
      PetTapAction(comboCount: finalCount),
      whisper: '连击新纪录 ×$finalCount',
      tone: WhisperTone.celebrate,
    );
  }

  /// 高频连点期间合并落盘：停手约 450ms 后统一持久化，避免每击写盘与通知重排
  void _scheduleTapPersist() {
    _tapPersistTimer?.cancel();
    _tapPersistTimer = Timer(const Duration(milliseconds: 450), () {
      _tapPersistTimer = null;
      _persistSnapshot();
    });
  }

  /// 校准滑块防抖落盘：拖动 offsetX/offsetY 期间不每像素写盘与重排闹钟
  void _scheduleCalibrationPersist() {
    _calibrationPersistTimer?.cancel();
    _calibrationPersistTimer = Timer(const Duration(milliseconds: 220), () {
      _calibrationPersistTimer = null;
      _persistSnapshot();
    });
  }

  /// 立即冲刷尚未合并落盘的连击收益与校准微调（切 Tab、退后台、退出页面时调用）
  void _flushPendingPersists() {
    var shouldPersist = false;
    if (_tapPersistTimer != null) {
      _tapPersistTimer!.cancel();
      _tapPersistTimer = null;
      shouldPersist = true;
    }
    if (_calibrationPersistTimer != null) {
      _calibrationPersistTimer!.cancel();
      _calibrationPersistTimer = null;
      shouldPersist = true;
    }
    if (shouldPersist) {
      _persistSnapshot();
    }
  }

  void _handleResolveDecision(
    PendingDecision decision,
    DecisionResolution resolution,
  ) {
    final entry = DecisionHistoryEntry.fromResolution(
      decision: decision,
      resolution: resolution,
    );

    setState(() {
      final prevLevel = _snapshot.pet.level;
      final next = applyAction(
        _snapshot,
        ResolveDecisionAction(resolution),
        DateTime.now().millisecondsSinceEpoch,
      );
      _maybeDetectPromotion(next);
      _snapshot = next;
      _history.insert(0, entry);
      if (resolution.outcome == 'denied') {
        HapticDirector.instance.play(PetHapticPattern.decisionDeny);
        SoundDirector.instance.play(PetSoundCue.decisionDeny);
      } else if (_snapshot.pet.level > prevLevel) {
        HapticDirector.instance.play(PetHapticPattern.levelUp);
        SoundDirector.instance.play(PetSoundCue.levelUp);
        _emitFx(PetFxKind.levelUp, caption: '升级 LV.${_snapshot.pet.level}');
      } else if (resolution.outcome != 'deferred') {
        HapticDirector.instance.play(PetHapticPattern.coinDrop);
        SoundDirector.instance.play(PetSoundCue.coinDrop);
        _emitFx(PetFxKind.coinReward, caption: '+20 金币');
      }
    });
    unawaited(_repository.appendDecisionHistory(entry));
    unawaited(_bridgeClient.sendDecisionResolution(resolution));
    _persistSnapshot();

    final hint = switch (resolution.outcome) {
      'approved' => '已批准执行 · ${_snapshot.pet.name}获得 +20 金币',
      'denied' => '已拒绝操作 · 已同步回传电脑端',
      'selected' => '已选定方案 · ${_snapshot.pet.name}获得 +20 金币',
      _ => '已延后处理',
    };
    final rewarded =
        resolution.outcome == 'approved' || resolution.outcome == 'selected';
    _showWhisper(
      hint,
      tone: rewarded ? WhisperTone.celebrate : WhisperTone.notice,
      targets: rewarded
          ? const [LinkageTarget.levelStrip, LinkageTarget.dockInbox]
          : const [LinkageTarget.dockInbox],
    );
  }

  void _handleBuyItem(ShopItemKind item, [int quantity = 1]) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final result = purchaseShopItem(
      _snapshot,
      unitPrice: item.price,
      quantity: quantity,
      applyInventory: (inv, qty) => switch (item) {
        ShopItemKind.food => inv.copyWith(food: inv.food + qty),
        ShopItemKind.snack => inv.copyWith(snack: inv.snack + qty),
        ShopItemKind.medicine => inv.copyWith(medicine: inv.medicine + qty),
      },
      nowMs: now,
    );

    setState(() {
      _maybeDetectPromotion(result.snapshot);
      _snapshot = result.snapshot;
    });

    if (!result.purchased) {
      final deficit = result.totalCost - result.snapshot.pet.coins;
      _showWhisper(
        '金币还差 $deficit 枚，去外出打工赚一点吧',
        tone: WhisperTone.notice,
        targets: const [LinkageTarget.dockShop],
      );
      _persistSnapshot();
      return;
    }

    HapticDirector.instance.play(PetHapticPattern.coinDrop);
    SoundDirector.instance.play(PetSoundCue.coinDrop);
    final stats = result.snapshot.stats;
    final needsCareNow = switch (item) {
      ShopItemKind.food => stats.hunger <= 70,
      ShopItemKind.snack => stats.mood <= 65,
      ShopItemKind.medicine => stats.isSick || stats.health <= 75,
    };
    final qtySuffix = quantity > 1 ? ' ×$quantity' : '';
    _showWhisper(
      '已购入 ${item.title}$qtySuffix',
      tone: WhisperTone.celebrate,
      action: needsCareNow
          ? WhisperAction(
              label: item == ShopItemKind.medicine ? '回客厅用药' : '回客厅喂它',
              onTap: () => _selectTab(PocketPetTab.livingRoom),
            )
          : null,
      targets: const [LinkageTarget.dockShop],
    );
    _persistSnapshot();
  }

  void _handleBuyBundle(ShopBundleKind bundle) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final result = purchaseShopItem(
      _snapshot,
      unitPrice: bundle.price,
      quantity: 1,
      applyInventory: (inv, _) => inv.copyWith(
        food: inv.food + bundle.foodCount,
        snack: inv.snack + bundle.snackCount,
        medicine: inv.medicine + bundle.medicineCount,
      ),
      nowMs: now,
    );

    setState(() {
      _maybeDetectPromotion(result.snapshot);
      _snapshot = result.snapshot;
    });

    if (!result.purchased) {
      final deficit = result.totalCost - result.snapshot.pet.coins;
      _showWhisper(
        '金币还差 $deficit 枚，去暖灶签到或打工赚一点吧',
        tone: WhisperTone.notice,
        targets: const [LinkageTarget.dockShop],
      );
      _persistSnapshot();
      return;
    }

    HapticDirector.instance.play(PetHapticPattern.coinDrop);
    SoundDirector.instance.play(PetSoundCue.coinDrop);
    _showWhisper(
      '已购入 ${bundle.title} · 立省 ${bundle.savedCoins} 金币',
      tone: WhisperTone.celebrate,
      action: WhisperAction(
        label: '回客厅照料',
        onTap: () => _selectTab(PocketPetTab.livingRoom),
      ),
      targets: const [LinkageTarget.dockShop],
    );
    _persistSnapshot();
  }

  void _handleBuyAccessory(
    String slot,
    int value, {
    String currency = accessoryCurrencyCoins,
  }) {
    final key = '$slot:$value';
    final rule = accessoryShopCatalog[key];
    if (rule == null) return;
    final slotIndex = switch (slot) {
      'head' => 0,
      'face' => 1,
      _ => 2,
    };
    final name = GrowthCatalog.accessoryName(slotIndex, value);
    final beforeOwned = _snapshot.pet.ownedAccessories.contains(key);

    if (beforeOwned || _snapshot.pet.ascensionTier >= rule.requiredTier) {
      _showWhisper('$name 已解锁，轻触配饰即可试戴');
      return;
    }
    if (currency == accessoryCurrencyKilnShards) {
      if (_snapshot.pet.kilnShards < rule.shardPrice) {
        final deficit = rule.shardPrice - _snapshot.pet.kilnShards;
        _showWhisper(
          '购入 $name 还差 $deficit 窑晶',
          tone: WhisperTone.notice,
        );
        return;
      }
    } else if (_snapshot.pet.coins < rule.price) {
      final deficit = rule.price - _snapshot.pet.coins;
      _showWhisper(
        '购入 $name 还差 $deficit 金币',
        tone: WhisperTone.notice,
      );
      return;
    }

    _dispatch(BuyAccessoryAction(slot: slot, value: value, currency: currency));

    // 购入成功后，若已破壳且佩戴槽位未满 2 件，顺手自动试戴让反馈更即时
    final canAutoEquip = _snapshot.pet.stage != PetStage.egg &&
        _snapshot.pet.accessories.equippedCount < 2;
    if (canAutoEquip) {
      _dispatch(
        EquipAccessoriesAction(
          head: slotIndex == 0 ? value : null,
          face: slotIndex == 1 ? value : null,
          neck: slotIndex == 2 ? value : null,
        ),
        whisper: '已购入 $name 并为你试戴',
        tone: WhisperTone.celebrate,
      );
    } else {
      _showWhisper(
        '已购入 $name，随时可在配饰馆试戴',
        tone: WhisperTone.celebrate,
      );
    }
  }

  void _handleShopEquipAccessories(int? head, int? face, int? neck) {
    final before = _snapshot.pet.accessories;
    final caption = _describeAccessoryToggle(before, head, face, neck);
    final equippedNew =
        (head != null && head > 0) ||
        (face != null && face > 0) ||
        (neck != null && neck > 0);
    _dispatch(
      EquipAccessoriesAction(head: head, face: face, neck: neck),
      whisper: caption,
    );
    if (equippedNew) {
      setState(() => _emitFx(PetFxKind.dressUp, caption: caption));
    }
    HapticDirector.instance.play(
      equippedNew ? PetHapticPattern.petCombo : PetHapticPattern.petTap,
    );
    SoundDirector.instance.play(
      equippedNew ? PetSoundCue.petCombo : PetSoundCue.petTap,
    );
  }

  String _describeAccessoryToggle(
    PetAccessories before,
    int? head,
    int? face,
    int? neck,
  ) {
    if (head != null) {
      return head == 0
          ? '已卸下 ${GrowthCatalog.accessoryName(0, before.head)}'
          : '已试戴 ${GrowthCatalog.accessoryName(0, head)}';
    }
    if (face != null) {
      return face == 0
          ? '已卸下 ${GrowthCatalog.accessoryName(1, before.face)}'
          : '已试戴 ${GrowthCatalog.accessoryName(1, face)}';
    }
    if (neck != null) {
      return neck == 0
          ? '已卸下 ${GrowthCatalog.accessoryName(2, before.neck)}'
          : '已试戴 ${GrowthCatalog.accessoryName(2, neck)}';
    }
    return '已更新配饰';
  }

  void _handleLockedAccessoryTap(String accessoryName, int requiredTier) {
    final hint = GrowthCatalog.tierLevelHints[
        requiredTier.clamp(0, GrowthCatalog.tierLevelHints.length - 1)];
    _showWhisper(
      '$accessoryName 需达到 $hint 解锁',
      tone: WhisperTone.notice,
      action: WhisperAction(label: '成长档案', onTap: _openGrowthArchive),
    );
  }

  void _handleFastForward(int hours) {
    setState(() {
      final next = settleState(
        _snapshot,
        _snapshot.events.lastTickAt + hours * 3600000,
      );
      // 离线挂机补播：日程完成或跨过门槛时同样弹出晋升演出
      _maybeDetectPromotion(next);
      _snapshot = next;
    });
    _showWhisper(
      '已按时间戳结算离线 $hours 小时',
      tone: WhisperTone.sync,
      targets: const [LinkageTarget.levelStrip],
    );
    _persistSnapshot();
  }

  void _selectTab(PocketPetTab tab) {
    if (_currentTab == tab) return;
    // 离开当前 Tab 前把连击收益与校准微调合并落盘，连击会话由 PetStageView 自动复位
    _flushPendingPersists();
    setState(() => _currentTab = tab);
    _syncLivingRoomAutonomyLoop();
  }

  void _handleInjectDemoDecision(String kind) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final demo = createDemoDecision(kind, now);
    final isHighRisk = demo.riskLevel == DecisionRiskLevel.high ||
        demo.riskLevel == DecisionRiskLevel.critical;
    setState(() {
      final next = _snapshot.copyWith(
        pendingDecisions: [demo, ..._snapshot.pendingDecisions],
      );
      _snapshot = next.copyWith(expression: deriveExpression(next));
      _emitFx(
        isHighRisk ? PetFxKind.highRiskAlert : PetFxKind.alert,
        caption: isHighRisk ? '高危待拍板' : '等你拍板',
      );
    });
    HapticDirector.instance.play(
      isHighRisk ? PetHapticPattern.holdTickStrong : PetHapticPattern.petTap,
    );
    SoundDirector.instance.play(
      isHighRisk ? PetSoundCue.decisionHighRisk : PetSoundCue.decisionArrive,
    );
    _showWhisper(
      '收到来自 ${demo.source} 的待拍板请求',
      tone: isHighRisk ? WhisperTone.highRisk : WhisperTone.decision,
      action: WhisperAction(
        label: isHighRisk ? '去审阅' : '去拍板',
        onTap: () => _selectTab(PocketPetTab.inbox),
      ),
      targets: const [LinkageTarget.decisionBar, LinkageTarget.dockInbox],
    );
    _persistSnapshot();
  }

  void _handleCareAction(PetAction action) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final msg = switch (action) {
      FeedAction() =>
        _snapshot.inventory.food > 0 ? '喂食完成 · 饱食 +30' : '食物用完了，去商场补货吧',
      SnackAction() =>
        _snapshot.inventory.snack > 0 ? '吃下小零食 · 心情 +15' : '零食已经吃光了，去商场补货吧',
      CleanAction() =>
        _snapshot.events.poopCount > 0 ||
                _snapshot.stats.hygiene <= cleanExpHygieneThreshold
            ? '已经焕然一新'
            : '毛发本来就很干净，轻刷了一下',
      MedicineAction() =>
        _snapshot.inventory.medicine > 0 ? '服药休息中 · 健康 +40' : '药剂用完了，去商场补货吧',
      CollectCoinsAction() =>
        _snapshot.events.coinDrop > 0
            ? '拾取 +${_snapshot.events.coinDrop} 金币入袋'
            : null,
      ClaimDailyCheckInAction() => () {
          final preview = previewDailyCheckIn(_snapshot.pet, nowMs);
          if (!preview.canClaimToday) return '今日暖灶已签过啦';
          final shardSuffix = preview.reward.kilnShards > 0
              ? ' · +${preview.reward.kilnShards} 窑晶'
              : '';
          final snackSuffix = preview.reward.snack > 0
              ? ' · 附赠小零食 ×${preview.reward.snack}'
              : '';
          return '连签第 ${preview.nextStreak} 天 · +${preview.reward.coins} 金币$shardSuffix$snackSuffix';
        }(),
      ClaimAchievementRewardAction(achievementId: final id) => () {
          final bundle = achievementRewardBundles[id];
          final badge = evaluateAchievements(_snapshot)
              .where((b) => b.id == id)
              .firstOrNull;
          if (badge == null || !badge.claimable || bundle == null) return null;
          final shardPart =
              bundle.kilnShards > 0 ? ' +${bundle.kilnShards} 窑晶' : '';
          final stampPart =
              bundle.travelStamps > 0 ? ' +${bundle.travelStamps} 邮戳' : '';
          return '已领「${badge.title}」赏金 · +${bundle.coins} 金币$shardPart$stampPart';
        }(),
      RedeemStampItemAction(itemId: final id) => () {
          final item = stampShopCatalog[id];
          if (item == null || _snapshot.pet.travelStamps < item.costStamps) {
            return '旅途邮戳不足，先安排一次出游吧';
          }
          return '已兑换 ${item.title} · ${item.subtitle}';
        }(),
      UseKilnTeaAction() => _snapshot.pet.kilnShards >= kilnTeaCostShards
          ? '饮下窑火灵感茶 · 经验 +${scaleExpByStats(kilnTeaBaseExp, _snapshot.stats)} · 心情 +$kilnTeaMoodBonus'
          : '青釉窑晶不足（需 $kilnTeaCostShards 枚）',
      ClaimWeeklyJournalAction() => () {
          final journal = previewWeeklyJournal(_snapshot.pet, nowMs);
          if (!journal.canClaim) return '本周手札三项任务齐备后可领窑晶匣';
          return '已领本周窑晶匣 · +$weeklyJournalRewardCoins 金币 +$weeklyJournalRewardShards 窑晶 +$weeklyJournalRewardStamps 邮戳';
        }(),
      BuyCoasterAction(coasterId: final id) => () {
          final rule = coasterCatalog[id];
          if (rule == null) return null;
          return '已收藏并陈列「${rule.title}」';
        }(),
      EquipCoasterAction(coasterId: final id) => () {
          final rule = coasterCatalog[id];
          if (rule == null) return null;
          return '客厅底座已切换为「${rule.title}」';
        }(),
      StartActivityAction(label: final label) => label ?? '日程已开始',
      CancelActivityAction() => '已提前召回${_snapshot.pet.name}',
      _ => null,
    };
    _dispatch(action, whisper: msg);
  }

  /// 客厅照料栏入口：补给耗尽时不死灰静默，轻声提示后顺滑切到商场补货
  void _handleLivingRoomCare(PetAction action) {
    final (outOfStock, restockHint) = switch (action) {
      FeedAction() => (_snapshot.inventory.food <= 0, '温热主食已用完，去商场补货'),
      SnackAction() => (_snapshot.inventory.snack <= 0, '琥珀小零食吃光了，去商场补货'),
      MedicineAction() => (_snapshot.inventory.medicine <= 0, '恢复药剂已用完，去商场补货'),
      _ => (false, ''),
    };
    if (outOfStock) {
      _showWhisper(
        restockHint,
        tone: WhisperTone.notice,
        targets: const [LinkageTarget.dockShop],
      );
      _selectTab(PocketPetTab.shop);
      return;
    }
    _handleCareAction(action);
  }

  void _handleUpdateCalibration(RearScreenCalibration cal) {
    setState(() => _snapshot = _snapshot.copyWith(calibration: cal));
    _scheduleCalibrationPersist();
  }

  void _handleToggleIosLiveActivity(bool enabled) {
    setState(() => _iosLiveActivityEnabled = enabled);
    unawaited(
      NativeBridge.instance.syncIosLiveActivity(
        enabled: enabled,
        snapshot: _snapshot,
      ),
    );
  }

  void _handleToggleHaptics(bool enabled) {
    setState(() {
      _hapticsEnabled = enabled;
      HapticDirector.instance.enabled = enabled;
    });
    if (enabled) {
      HapticDirector.instance.play(PetHapticPattern.petTap);
    }
  }

  void _handleMacBridgeConnectionChanged(
    MacBridgeConnectionState state,
    String? error,
  ) {
    if (error != null && error.isNotEmpty) {
      AppLogger.instance.warn(
        'bridge',
        'Mac 桥接状态切换：${state.name}',
        fields: {'error': error},
      );
    } else {
      AppLogger.instance.info('bridge', 'Mac 桥接状态切换：${state.name}');
    }
    if (!mounted) return;
    setState(() {
      _bridgeConnectionState = state;
      _bridgeError = error;
      if (state != MacBridgeConnectionState.connected) {
        _activeAgents.clear();
      }
      if (_bridgeConfig != null && _bridgeConfig!.isConfigured) {
        final connected = state == MacBridgeConnectionState.connected;
        final next = _snapshot.copyWith(
          agentBridge: AgentBridgeStatus(
            connected: connected,
            activeCount: connected ? _snapshot.agentBridge.activeCount : 0,
            currentTaskSummary: connected
                ? _snapshot.agentBridge.currentTaskSummary
                : null,
            earnedCoinsThisSession:
                _snapshot.agentBridge.earnedCoinsThisSession,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        _snapshot = next.copyWith(expression: deriveExpression(next));
      }
    });
    if (state == MacBridgeConnectionState.connected) {
      setState(() => _emitFx(PetFxKind.syncPulse, caption: '已连线 Mac'));
      SoundDirector.instance.play(PetSoundCue.syncPulse);
      _showWhisper(
        '已连线 Mac 协同桥接',
        tone: WhisperTone.sync,
        targets: const [LinkageTarget.statusBadge, LinkageTarget.dockSettings],
      );
      unawaited(_syncRemoteHistoryAndAgents());
    }
    _persistSnapshot();
  }

  /// 拉取并按 decisionId 去重合并 Mac 端决策历史与当前活跃 Agent 列表
  Future<void> _syncRemoteHistoryAndAgents() async {
    final remote = await _bridgeClient.fetchDecisionHistory(limit: 30);
    if (remote == null || !mounted) return;
    final added = _mergeRemoteResolutions(remote.resolutions);
    setState(() {
      _activeAgents
        ..clear()
        ..addAll(remote.activeAgents);
    });
    for (final entry in added) {
      unawaited(_repository.appendDecisionHistory(entry));
    }
  }

  List<DecisionHistoryEntry> _mergeRemoteResolutions(
    List<RemoteDecisionHistoryItem> items,
  ) {
    if (items.isEmpty) return const [];
    final existingIds = _history.map((e) => e.decision.decisionId).toSet();
    final newlyAdded = <DecisionHistoryEntry>[];
    for (final item in items) {
      if (existingIds.contains(item.decision.decisionId)) continue;
      final entry = DecisionHistoryEntry.fromResolution(
        decision: item.decision,
        resolution: item.resolution,
      );
      existingIds.add(item.decision.decisionId);
      newlyAdded.add(entry);
    }
    if (newlyAdded.isNotEmpty) {
      _history
        ..addAll(newlyAdded)
        ..sort((a, b) => b.resolvedAt.compareTo(a.resolvedAt));
      if (_history.length > 50) {
        _history.removeRange(50, _history.length);
      }
    }
    return newlyAdded;
  }

  void _handleMacBridgeEvent(MacBridgeEvent event) {
    if (!mounted) return;
    switch (event) {
      case MacBridgeStateSyncedEvent():
        final mergedHistory = _mergeRemoteResolutions(event.recentResolutions);
        setState(() {
          if (_bridgeConfig != null) {
            _bridgeConfig = _bridgeConfig!.copyWith(
              sttProvider: event.sttProvider,
            );
          }
          _activeAgents
            ..clear()
            ..addAll(event.activeAgents);
          final next = _snapshot.copyWith(
            agentBridge: event.agentBridge,
            pendingDecisions: event.pendingDecisions,
            voice: VoiceState(
              status: event.voice.status,
              route: event.voice.route,
              silentSubtitleOnly: event.silentSubtitleOnly,
              transcript: event.voice.transcript,
              replyText: event.voice.replyText,
              updatedAt: event.voice.updatedAt,
            ),
          );
          _snapshot = next.copyWith(expression: deriveExpression(next));
        });
        for (final entry in mergedHistory) {
          unawaited(_repository.appendDecisionHistory(entry));
        }
        final remotePet = event.petSnapshot;
        if (remotePet != null) {
          final applied = _applyRemotePetSnapshot(remotePet, announce: true);
          if (!applied) {
            _persistSnapshot(pushToBridge: false);
            final merged = mergeRemoteSnapshot(_snapshot, remotePet.snapshot);
            if (canonicalPetSyncKey(merged) !=
                canonicalPetSyncKey(remotePet.snapshot)) {
              _scheduleRemoteSnapshotSync();
            }
          }
        } else {
          _persistSnapshot();
        }

      case MacBridgePetSnapshotEvent(record: final record):
        _applyRemotePetSnapshot(record, announce: true);

      case MacBridgeDecisionCreatedEvent(decision: final decision):
        final isHighRisk = decision.riskLevel == DecisionRiskLevel.high ||
            decision.riskLevel == DecisionRiskLevel.critical;
        setState(() {
          final existing = _snapshot.pendingDecisions
              .where((d) => d.decisionId != decision.decisionId)
              .toList();
          final next = _snapshot.copyWith(
            pendingDecisions: [decision, ...existing],
          );
          _snapshot = next.copyWith(expression: deriveExpression(next));
          _emitFx(
            isHighRisk ? PetFxKind.highRiskAlert : PetFxKind.alert,
            caption: isHighRisk ? '高危待拍板' : '等你拍板',
          );
        });
        HapticDirector.instance.play(
          isHighRisk
              ? PetHapticPattern.holdTickStrong
              : PetHapticPattern.petTap,
        );
        SoundDirector.instance.play(
          isHighRisk
              ? PetSoundCue.decisionHighRisk
              : PetSoundCue.decisionArrive,
        );
        _showWhisper(
          '收到 ${decision.source} 待拍板：${decision.title}',
          tone: isHighRisk ? WhisperTone.highRisk : WhisperTone.decision,
          action: WhisperAction(
            label: isHighRisk ? '去审阅' : '去拍板',
            onTap: () => _selectTab(PocketPetTab.inbox),
          ),
          targets: const [LinkageTarget.decisionBar, LinkageTarget.dockInbox],
        );
        _persistSnapshot();

      case MacBridgeDecisionResolvedEvent(
        decision: final decision,
        resolution: final resolution,
        deferredForMainScreen: final deferredForMainScreen,
      ):
        if (deferredForMainScreen) {
          _showWhisper(
            '背屏已将「${decision.title}」转回主屏审阅',
            tone: WhisperTone.decision,
            action: WhisperAction(
              label: '去审阅',
              onTap: () => _selectTab(PocketPetTab.inbox),
            ),
            targets: const [
              LinkageTarget.statusBadge,
              LinkageTarget.decisionBar,
              LinkageTarget.dockInbox,
            ],
          );
          return;
        }
        final stillPending = _snapshot.pendingDecisions.any(
          (d) => d.decisionId == resolution.decisionId,
        );
        if (!stillPending) return;
        final entry = DecisionHistoryEntry.fromResolution(
          decision: decision,
          resolution: resolution,
        );
        setState(() {
          final next = applyAction(
            _snapshot,
            ResolveDecisionAction(resolution),
            DateTime.now().millisecondsSinceEpoch,
          );
          _maybeDetectPromotion(next);
          _snapshot = next;
          _history.insert(0, entry);
        });
        unawaited(_repository.appendDecisionHistory(entry));
        _persistSnapshot();

      case MacBridgeDecisionExpiredEvent(decisionId: final id):
        setState(() {
          final next = _snapshot.copyWith(
            pendingDecisions: _snapshot.pendingDecisions
                .where((d) => d.decisionId != id)
                .toList(),
          );
          _snapshot = next.copyWith(expression: deriveExpression(next));
        });
        _persistSnapshot();

      case MacBridgeAgentStatusEvent(
        agentBridge: final status,
        activeAgents: final agents,
      ):
        setState(() {
          if (agents != null) {
            _activeAgents
              ..clear()
              ..addAll(agents);
          }
          final next = _snapshot.copyWith(agentBridge: status);
          _snapshot = next.copyWith(expression: deriveExpression(next));
        });
        _persistSnapshot();

      case MacBridgeVoiceStateEvent(voice: final voice, intent: final intent):
        setState(() {
          final next = _snapshot.copyWith(voice: voice);
          _snapshot = next.copyWith(expression: deriveExpression(next));
        });
        if (intent != null && intent.intent == 'pet') {
          _applyPetVoiceAction(intent.action, replyText: intent.replyText);
        } else {
          _persistSnapshot();
        }
    }
  }

  void _applyPetVoiceAction(String action, {String? replyText}) {
    switch (action) {
      case 'feed':
        _dispatch(const FeedAction(), whisper: replyText ?? '口头照料：已喂食正餐');
      case 'snack':
        _dispatch(const SnackAction(), whisper: replyText ?? '口头照料：已递上小零食');
      case 'clean':
        _dispatch(const CleanAction(), whisper: replyText ?? '口头照料：客厅已清理');
      case 'medicine':
        _dispatch(const MedicineAction(), whisper: replyText ?? '口头照料：已轻声服药');
      case 'work':
        _dispatch(
          const StartActivityAction(
            activityType: PetActivityType.working,
            label: '咖啡馆安静打工中',
            durationHours: 2,
          ),
          whisper: replyText ?? '口头日程：开始 2 小时打工',
        );
      case 'study':
        _dispatch(
          const StartActivityAction(
            activityType: PetActivityType.studying,
            label: '窗边安静学习中',
            durationHours: 2,
          ),
          whisper: replyText ?? '口头日程：开始 2 小时学习',
        );
      case 'travel':
        _dispatch(
          const StartActivityAction(
            activityType: PetActivityType.traveling,
            label: '轻装出门小旅行',
            durationHours: 3,
          ),
          whisper: replyText ?? '口头日程：开始小旅行',
        );
      default:
        if (replyText != null && replyText.isNotEmpty) {
          _showWhisper(replyText);
        }
        _persistSnapshot();
    }
  }

  Future<void> _handleSaveMacBridgeConfig(MacBridgeConfig config) async {
    setState(() => _bridgeConfig = config);
    await _repository.saveMacBridgeConfig(config);
    await NativeBridge.instance.saveBridgeCredentials(
      baseUrl: config.normalizedBaseUrl,
      bearerToken: config.bearerToken,
    );
    await _bridgeClient.connect(config);
  }

  Future<void> _handleDisconnectMacBridge() async {
    await _bridgeClient.disconnect();
    await _repository.saveMacBridgeConfig(null);
    await NativeBridge.instance.saveBridgeCredentials(
      baseUrl: '',
      bearerToken: '',
    );
    if (!mounted) return;
    setState(() {
      _bridgeConfig = null;
      _bridgeError = null;
      final next = _snapshot.copyWith(
        agentBridge: AgentBridgeStatus(
          connected: false,
          activeCount: 0,
          earnedCoinsThisSession: _snapshot.agentBridge.earnedCoinsThisSession,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      _snapshot = next.copyWith(expression: deriveExpression(next));
    });
    _showWhisper('已解除 Mac 桥接配对');
    _persistSnapshot();
  }

  void _handleSwitchSttProvider(String provider) {
    final normalized = provider == 'mlx_whisper' ? 'mlx_whisper' : 'cloud';
    final nextCfg =
        (_bridgeConfig ??
                const MacBridgeConfig(
                  baseUrl: '',
                  bearerToken: '',
                  enabled: false,
                ))
            .copyWith(sttProvider: normalized);
    setState(() => _bridgeConfig = nextCfg);
    unawaited(_repository.saveMacBridgeConfig(nextCfg));
    unawaited(_bridgeClient.updateVoiceConfig(sttProvider: normalized));
    _showWhisper(
      normalized == 'mlx_whisper'
          ? '已切换为 Mac 本地 mlx-whisper 离线转写'
          : '已切换为云端 Whisper API 转写',
    );
  }

  Future<({bool ok, String message})> _handleSaveAiModelConfig(
    AiModelConfig config, {
    bool clearApiKey = false,
  }) async {
    final nextConfig = clearApiKey ? config.copyWith(apiKey: '') : config;
    setState(() => _aiModelConfig = nextConfig);
    await _repository.saveAiModelConfig(nextConfig);

    if (_bridgeConnectionState == MacBridgeConnectionState.connected) {
      final synced = await _bridgeClient.updateAiConfig(
        baseUrl: nextConfig.normalizedBaseUrl,
        model: nextConfig.trimmedModel,
        apiKey: clearApiKey ? null : nextConfig.trimmedApiKey,
        clearApiKey: clearApiKey,
      );
      if (synced.ok) {
        _showWhisper(
          clearApiKey
              ? '已清除 AI 密钥并同步桌面连接器'
              : '已保存 AI 模型 ${nextConfig.trimmedModel} 并同步连接器',
          tone: WhisperTone.sync,
        );
        return (
          ok: true,
          message: clearApiKey
              ? '已清除本地与桌面连接器中的 API Key'
              : '已保存并同步至桌面连接器（${nextConfig.trimmedModel}）',
        );
      }
      return (
        ok: true,
        message: '本机配置已保存（桌面连接器同步未完成：${synced.message}）',
      );
    }

    _showWhisper(
      clearApiKey
          ? '已清除本机 AI 密钥'
          : (nextConfig.isReady
              ? '已启用直连 AI 模型 · ${nextConfig.trimmedModel}'
              : '已保存 AI 模型配置'),
      tone: WhisperTone.sync,
    );
    return (
      ok: true,
      message: clearApiKey
          ? '已清除本机 API Key'
          : (nextConfig.isReady
              ? '已保存并启用桌面直连 AI（${nextConfig.trimmedModel}）'
              : '已保存配置（启用开关后生效）'),
    );
  }

  Future<AiModelTestResult> _handleTestAiModelConfig(
    AiModelConfig config,
  ) async {
    if (_bridgeConnectionState == MacBridgeConnectionState.connected) {
      final res = await _bridgeClient.testAiConfig(
        baseUrl: config.normalizedBaseUrl,
        model: config.trimmedModel,
        apiKey: config.trimmedApiKey.isEmpty ? null : config.trimmedApiKey,
      );
      return AiModelTestResult(
        ok: res.ok,
        message: res.message,
        latencyMs: res.latencyMs,
        replyPreview: res.replyPreview,
      );
    }
    return _aiModelClient.testConnection(config);
  }

  Future<VoiceIntentOutcome> _resolveVoiceUtteranceOutcome(
    String text, {
    required String route,
  }) async {
    final connected =
        _bridgeConnectionState == MacBridgeConnectionState.connected;
    if (connected) {
      return _bridgeClient.submitVoiceText(
        text: text,
        pendingDecisions: _snapshot.pendingDecisions,
        petName: _snapshot.pet.name,
        route: route,
      );
    }
    // 未连上桌面连接器但本机已启用 AI 大模型时，直接走 OpenAI 兼容接口并严守高危红线
    if (_aiModelConfig.isReady) {
      final directOutcome = await _aiModelClient.routeUtterance(
        config: _aiModelConfig,
        utterance: text,
        pendingDecisions: _snapshot.pendingDecisions,
        petName: _snapshot.pet.name,
      );
      if (directOutcome != null) {
        return directOutcome;
      }
    }
    return MacBridgeClient.routeVoiceLocally(
      utterance: text,
      pendingDecisions: _snapshot.pendingDecisions,
      petName: _snapshot.pet.name,
    );
  }

  Future<VoiceIntentOutcome> _handleSubmitVoiceUtterance(String text) async {
    final connected =
        _bridgeConnectionState == MacBridgeConnectionState.connected;
    final route = connected ? 'mac_mic' : 'phone_mic';
    final outcome = await _resolveVoiceUtteranceOutcome(text, route: route);
    _applyVoiceOutcome(outcome, route: route);
    return outcome;
  }

  Future<VoiceIntentOutcome?> _handleCaptureMacVoice() async {
    final outcome = await _bridgeClient.captureMacVoice(
      durationSec: 4,
      petName: _snapshot.pet.name,
    );
    if (outcome != null) {
      _applyVoiceOutcome(outcome, route: 'mac_mic');
    }
    return outcome;
  }

  /// 离桌本机原生语音直采（Android RecognizerIntent / iOS SFSpeechRecognizer）
  Future<({VoiceIntentOutcome? outcome, String? message})>
      _handleCapturePhoneVoice() async {
    final captured = await NativeBridge.instance.capturePhoneVoice(
      prompt: _snapshot.pendingDecisions.isNotEmpty
          ? '请说出决策意见或选择方案'
          : '和${_snapshot.pet.name}说点什么吧',
      maxDurationSec: 4,
    );
    if (!captured.ok || captured.transcript.isEmpty) {
      return (outcome: null, message: captured.message);
    }
    final outcome = await _resolveVoiceUtteranceOutcome(
      captured.transcript,
      route: 'phone_mic',
    );
    _applyVoiceOutcome(outcome, route: 'phone_mic');
    return (outcome: outcome, message: null);
  }

  /// 静默撤销一条尚未拍板的待办（不触发批准/拒绝，不发放金币，并同步通知 Mac 桥接消除背屏/手环待办）
  void _handleDismissDecision(PendingDecision decision) {
    final existed = _snapshot.pendingDecisions.any(
      (d) => d.decisionId == decision.decisionId,
    );
    if (!existed) return;
    setState(() {
      final next = _snapshot.copyWith(
        pendingDecisions: _snapshot.pendingDecisions
            .where((d) => d.decisionId != decision.decisionId)
            .toList(),
      );
      _snapshot = next.copyWith(expression: deriveExpression(next));
    });
    _persistSnapshot();
    unawaited(_bridgeClient.dismissDecision(decision.decisionId));
    _showWhisper('已忽略「${decision.title}」');
  }

  /// 远程轮换 Mac 桥接 Bearer Token，并自动落盘到本机安全存储后无缝重连
  Future<({bool ok, String message})> _handleRotateMacBridgeToken() async {
    final current = _bridgeConfig;
    if (current == null || !current.isConfigured) {
      return (ok: false, message: '尚未配置 Mac 协同连接');
    }
    final rotated = await _bridgeClient.rotateBearerToken();
    if (rotated == null) {
      return (ok: false, message: '密钥轮换失败，请确认 Mac 桥接在线且当前密钥有效');
    }
    final nextConfig = current.copyWith(
      bearerToken: rotated.bearerToken,
      enabled: true,
    );
    await _handleSaveMacBridgeConfig(nextConfig);
    return (
      ok: true,
      message: '密钥已轮换并自动重连，其他旧设备需重新扫码配对',
    );
  }

  void _openStatusDetailSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PetStatusDetailSheet(
        snapshot: _snapshot,
        onRecallActivity: () => _handleCareAction(const CancelActivityAction()),
        onOpenShop: () => _selectTab(PocketPetTab.shop),
        onOpenGrowthArchive: () => unawaited(_openGrowthArchive()),
      ),
    );
  }

  void _handleClearVoiceTimeline() {
    setState(() => _voiceTimeline = const []);
    unawaited(_repository.saveVoiceTimeline(const []));
  }

  String _handleExportBackupJson() {
    return PetBackupCodec.encode(
      snapshot: _snapshot,
      history: _history,
      voiceTimeline: _voiceTimeline,
    );
  }

  Future<({bool ok, String message})> _handleRestoreBackupJson(
    String rawJson,
  ) async {
    try {
      final backup = PetBackupCodec.decode(
        rawJson,
        settleAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      await _repository.replaceAllFromBackup(backup);
      if (!mounted) return (ok: true, message: '已恢复存档');
      setState(() {
        _snapshot = backup.snapshot;
        _history
          ..clear()
          ..addAll(backup.history);
        _voiceTimeline = backup.voiceTimeline;
        _unreadPostcard = null;
      });
      await _syncNotifications(emitNewDecisionAlerts: false);
      _showWhisper('已恢复「${backup.snapshot.pet.name}」LV.${backup.snapshot.pet.level} 存档');
      _scheduleRemoteSnapshotSync(force: true);
      return (ok: true, message: '存档恢复成功');
    } on FormatException catch (e) {
      AppLogger.instance.warn('backup', '存档备份格式校验失败', error: e);
      return (ok: false, message: e.message);
    } catch (err, st) {
      AppLogger.instance.error(
        'backup',
        '存档恢复失败',
        error: err,
        stackTrace: st,
      );
      return (ok: false, message: '恢复存档失败，请确认备份内容完整无误。');
    }
  }

  /// 统一回写语音意图分流结果（文本输入、Mac 麦与本机麦实采共用），关闭静音字幕时触发原生 TTS
  void _applyVoiceOutcome(
    VoiceIntentOutcome outcome, {
    required String route,
  }) {
    if (!mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = VoiceTimelineEntry(
      id: 'voice-$now',
      route: route,
      transcript: outcome.transcript,
      replyText: outcome.replyText,
      intent: outcome.intent,
      action: outcome.action,
      timestampMs: now,
      blockedByRiskPolicy: outcome.blockedByRiskPolicy,
    );
    final updatedTimeline = appendVoiceTimelineEntry(_voiceTimeline, entry);

    setState(() {
      _voiceTimeline = updatedTimeline;
      final next = _snapshot.copyWith(
        voice: VoiceState(
          status: 'idle',
          route: route,
          silentSubtitleOnly: _snapshot.voice.silentSubtitleOnly,
          transcript: outcome.transcript,
          replyText: outcome.replyText,
          updatedAt: now,
        ),
      );
      _snapshot = next.copyWith(expression: deriveExpression(next));
    });
    unawaited(_repository.saveVoiceTimeline(updatedTimeline));

    if (!_snapshot.voice.silentSubtitleOnly &&
        outcome.replyText.trim().isNotEmpty) {
      NativeBridge.instance.speakText(outcome.replyText);
    }

    if (outcome.intent == 'pet') {
      _applyPetVoiceAction(outcome.action, replyText: outcome.replyText);
    } else if (outcome.intent == 'decision' && !outcome.handledRemotely) {
      // 离线本地规则命中低/中风险审批或方案选择时，直接结算本端待办
      if (outcome.decisionId != null &&
          (outcome.action == 'approve' ||
              outcome.action == 'deny' ||
              outcome.action == 'select')) {
        PendingDecision? target;
        for (final d in _snapshot.pendingDecisions) {
          if (d.decisionId == outcome.decisionId) {
            target = d;
            break;
          }
        }
        if (target != null) {
          final resolvedOutcome = switch (outcome.action) {
            'approve' => 'approved',
            'deny' => 'denied',
            _ => 'selected',
          };
          _handleResolveDecision(
            target,
            DecisionResolution(
              decisionId: target.decisionId,
              outcome: resolvedOutcome,
              selectedOptionId: outcome.optionId,
              voiceNote: outcome.note ?? outcome.transcript,
              resolvedFrom: _clientDeviceSource,
              resolvedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
        }
      } else {
        _showWhisper(
          outcome.replyText,
          tone: outcome.blockedByRiskPolicy
              ? WhisperTone.highRisk
              : WhisperTone.decision,
          targets: const [LinkageTarget.dockVoice],
        );
        _persistSnapshot();
      }
    } else {
      _showWhisper(
        outcome.replyText,
        tone: WhisperTone.calm,
        targets: const [LinkageTarget.dockVoice],
      );
      _persistSnapshot();
    }
  }

  void _handleToggleMacBridge() {
    final cfg = _bridgeConfig;
    if (cfg != null && cfg.isConfigured) {
      final enable = !cfg.enabled;
      final updated = cfg.copyWith(enabled: enable);
      setState(() => _bridgeConfig = updated);
      unawaited(_repository.saveMacBridgeConfig(updated));
      if (enable) {
        unawaited(_bridgeClient.connect(updated));
      } else {
        unawaited(_bridgeClient.disconnect());
      }
      return;
    }

    final nextConnected = !_snapshot.agentBridge.connected;
    setState(() {
      final next = _snapshot.copyWith(
        agentBridge: AgentBridgeStatus(
          connected: nextConnected,
          activeCount: nextConnected ? 1 : 0,
          currentTaskSummary: nextConnected ? 'Codex · 正在构建发布包' : null,
          earnedCoinsThisSession: _snapshot.agentBridge.earnedCoinsThisSession,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      _snapshot = next.copyWith(expression: deriveExpression(next));
    });
    _persistSnapshot();
  }

  void _handleToggleSilentSubtitle(bool silent) {
    setState(() {
      _snapshot = _snapshot.copyWith(
        voice: VoiceState(
          status: _snapshot.voice.status,
          route: _snapshot.voice.route,
          silentSubtitleOnly: silent,
          transcript: _snapshot.voice.transcript,
          replyText: _snapshot.voice.replyText,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    });
    unawaited(_bridgeClient.updateVoiceConfig(silentSubtitleOnly: silent));
    _persistSnapshot();
  }

  void _handleRenamePet(String rawName) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty || trimmed == _snapshot.pet.name) return;
    setState(() {
      _snapshot = _snapshot.copyWith(
        pet: _snapshot.pet.copyWith(name: trimmed),
      );
    });
    _showWhisper('已改名为 $trimmed');
    _persistSnapshot();
  }

  void _openVoiceOverlay() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VoiceOverlaySheet(
        snapshot: _snapshot,
        sttProvider: _bridgeConfig?.sttProvider ?? 'cloud',
        bridgeConnected:
            _bridgeConnectionState == MacBridgeConnectionState.connected,
        onToggleSilentMode: _handleToggleSilentSubtitle,
        onSubmitUtterance: _handleSubmitVoiceUtterance,
        onCaptureMacVoice: _handleCaptureMacVoice,
        onCapturePhoneVoice: _handleCapturePhoneVoice,
        timeline: _voiceTimeline,
        onClearTimeline: _handleClearVoiceTimeline,
        onSimulatedCommand: (kind, spoken) {
          if (kind == 'approve_top' && _snapshot.pendingDecisions.isNotEmpty) {
            final top = _snapshot.pendingDecisions.first;
            // 安全红线：高危/极高危严禁通过语音快捷模拟绕过手动确认
            if (top.riskLevel == DecisionRiskLevel.high ||
                top.riskLevel == DecisionRiskLevel.critical) {
              _showWhisper(
                top.riskLevel == DecisionRiskLevel.critical
                    ? '极高危任务禁止语音直批，请前往信箱审阅 Diff 后确认'
                    : '高危任务禁止语音直批，请前往信箱长按 1 秒确认',
              );
              return;
            }
            _handleResolveDecision(
              top,
              DecisionResolution(
                decisionId: top.decisionId,
                outcome: top.kind == DecisionKind.choice
                    ? 'selected'
                    : 'approved',
                selectedOptionId: top.options?.first.id,
                voiceNote: spoken,
                resolvedFrom: _clientDeviceSource,
                resolvedAt: DateTime.now().millisecondsSinceEpoch,
              ),
            );
          } else if (kind == 'feed') {
            _dispatch(const FeedAction(), whisper: '口头照料：已喂食正餐');
          } else if (kind == 'work') {
            _dispatch(
              const StartActivityAction(
                activityType: PetActivityType.working,
                label: '咖啡馆安静打工中',
                durationHours: 2,
              ),
              whisper: '口头日程：开始 2 小时打工',
            );
          }
        },
      ),
    );
  }

  String _statusHeadline() {
    if (_snapshot.pendingDecisions.isNotEmpty) {
      return '正在等你拍板 · 状态饱满';
    }
    if (_snapshot.stats.isSick) {
      return '有点虚弱 · 需要轻声照料';
    }
    if (_snapshot.agentBridge.connected &&
        _snapshot.agentBridge.activeCount > 0) {
      return '正在帮你盯进度 · 状态饱满';
    }
    if (_snapshot.activity.type != PetActivityType.idle) {
      return _snapshot.activity.label ?? '外出日程进行中';
    }
    if (_snapshot.stats.hunger <= 35) {
      return '肚子咕咕叫了 · 想吃顿热饭';
    }
    return '今天很安静 · 状态饱满';
  }

  Widget _buildLivingRoomTab(
    BuildContext context, {
    required bool useDesktopWideLayout,
  }) {
    final topDecision = _snapshot.pendingDecisions.isNotEmpty
        ? _snapshot.pendingDecisions.first
        : null;
    // 客厅微事件区只保留金币拾取；喂食 / 清洁 / 用药统一收敛到下方照料栏
    final hasCoinDrop = _snapshot.events.coinDrop > 0;

    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final bottomPadding =
        useDesktopWideLayout ? 24.0 + bottomInset : 92.0 + bottomInset;

    final mainStage = SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(22, 14, 22, bottomPadding),
        child: Column(
          children: [
            // 1. 极简顶部栏（大量留白 + 可点击设备联动状态胶囊，支持连线/背屏回流脉冲）
            Row(
              children: [
                Expanded(
                  child: Text(
                    _snapshot.pet.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
                const SizedBox(width: 12),
                ValueListenableBuilder<LinkagePulseState>(
                  valueListenable: _choreographer.pulse,
                  builder: (context, pulse, _) => LivingRoomStatusBadge(
                    connected: _snapshot.agentBridge.connected,
                    pulseSeq: pulse.statusBadgeSeq,
                    onTap: () => _selectTab(PocketPetTab.settings),
                  ),
                ),
              ],
            ),

            // 2. 70% 主角留白舞台（自适应矮屏与大字号，防垂直溢出）
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final stageSize = (constraints.maxHeight * 0.56).clamp(
                    156.0,
                    244.0,
                  );
                  return SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight,
                      ),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              PetStageView(
                                expression: _snapshot.expression,
                                stage: _snapshot.pet.stage,
                                evolutionPath: _snapshot.pet.evolutionPath,
                                ascensionTier: _snapshot.pet.ascensionTier,
                                accessories: _snapshot.pet.accessories,
                                equippedCoaster: _snapshot.pet.equippedCoaster,
                                fxTrigger: _fxTrigger,
                                size: stageSize,
                                isActive:
                                    _currentTab == PocketPetTab.livingRoom,
                                onTapSettled: _handlePetTapSettled,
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
                              ),

                              // 微事件区仅保留金币拾取胶囊（常态无事件时完全隐身）
                              if (hasCoinDrop) ...[
                                const SizedBox(height: 8),
                                ActionChip(
                                  backgroundColor:
                                      DirectionATokens.warmAmberSoft,
                                  side: BorderSide.none,
                                  avatar: const GlazeCoinIcon(size: 15),
                                  label: Text(
                                    '拾取 +${_snapshot.events.coinDrop} 金币',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: DirectionATokens.warmAmber,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  onPressed: () => _dispatch(
                                    const CollectCoinsAction(),
                                    whisper: '已收入零钱袋',
                                  ),
                                ),
                              ],

                              const SizedBox(height: 14),
                              // 状态文案随宠物情绪与待办变化平滑过渡
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 240),
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                transitionBuilder: (child, anim) =>
                                    FadeTransition(
                                      opacity: anim,
                                      child: SlideTransition(
                                        position: Tween<Offset>(
                                          begin: const Offset(0, 0.16),
                                          end: Offset.zero,
                                        ).animate(anim),
                                        child: child,
                                      ),
                                    ),
                                child: GestureDetector(
                                  key: const ValueKey(
                                    'living_room_status_trigger',
                                  ),
                                  onTap: _openStatusDetailSheet,
                                  behavior: HitTestBehavior.opaque,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 3,
                                    ),
                                    child: Text(
                                      _statusHeadline(),
                                      key: ValueKey(_statusHeadline()),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                        color: DirectionATokens.graphiteInk,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              // 客厅等级条（成长胶囊卡）直达成长与窑变档案，并与 EXP / 升级 / 成就联动脉冲
                              ValueListenableBuilder<LinkagePulseState>(
                                valueListenable: _choreographer.pulse,
                                builder: (context, pulse, _) =>
                                    LivingRoomLevelStrip(
                                      key: const ValueKey(
                                        'growth_level_capsule',
                                      ),
                                      level: _snapshot.pet.level,
                                      exp: _snapshot.pet.exp,
                                      stage: _snapshot.pet.stage,
                                      evolutionPath:
                                          _snapshot.pet.evolutionPath,
                                      ascensionTier:
                                          _snapshot.pet.ascensionTier,
                                      expMultiplierPercent:
                                          resolveExpMultiplierPercent(
                                            _snapshot.stats,
                                          ),
                                      pulseSeq: pulse.levelStripSeq,
                                      isLevelUpPulse:
                                          pulse.levelStripIsLevelUp,
                                      onTap: _openGrowthArchive,
                                    ),
                              ),
                              const SizedBox(height: 8),
                              // 客厅极简图标化四维状态条（饱食 / 清洁 / 心情 / 健康，轻触可直达商场补给）
                              PetStatusStrip(
                                stats: _snapshot.stats,
                                variant: PetStatusStripVariant.livingRoom,
                                onTap: () => _selectTab(PocketPetTab.shop),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

            // 2.5 按需浮现的客厅「新明信片到达」互动信封卡（平滑展开折叠，点击直达成长档案相册）
            AnimatedSize(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                switchInCurve: Curves.easeOutBack,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.18),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                ),
                child: _unreadPostcard == null
                    ? const SizedBox.shrink(key: ValueKey('postcard_empty'))
                    : Padding(
                        key: ValueKey('postcard_${_unreadPostcard!.id}'),
                        padding: const EdgeInsets.only(bottom: 8),
                        child: GestureDetector(
                          key: const ValueKey('living_room_postcard_banner'),
                          onTap: () {
                            final card = _unreadPostcard!;
                            setState(() => _unreadPostcard = null);
                            unawaited(
                              PostcardViewerDialog.show(
                                context,
                                card: card,
                                petName: _snapshot.pet.name,
                              ),
                            );
                          },
                          child: FrostedSurface(
                            borderRadius: 20,
                            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                            opacity: 0.9,
                            child: Row(
                              children: [
                                PostcardMiniThumbnail(
                                  destinationId: _unreadPostcard!.destinationId,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '带回新明信片 · ${_unreadPostcard!.title}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: DirectionATokens.graphiteInk,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        _unreadPostcard!.note,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: DirectionATokens.mutedStone,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: () {
                                    setState(() => _unreadPostcard = null);
                                    unawaited(_openGrowthArchive());
                                  },
                                  behavior: HitTestBehavior.opaque,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: DirectionATokens.warmAmberSoft,
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: const Text(
                                      '相册',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: DirectionATokens.warmAmber,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                GestureDetector(
                                  onTap: () =>
                                      setState(() => _unreadPostcard = null),
                                  behavior: HitTestBehavior.opaque,
                                  child: const Padding(
                                    padding: EdgeInsets.all(4),
                                    child: Icon(
                                      Icons.close_rounded,
                                      size: 15,
                                      color: DirectionATokens.mutedStone,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
            ),

            // 3. 客厅即时照料栏（单行低权重磨砂胶囊，与语音/背屏/手触照料同步脉冲回应）
            ValueListenableBuilder<LinkagePulseState>(
              valueListenable: _choreographer.pulse,
              builder: (context, pulse, _) => LivingRoomCareBar(
                stats: _snapshot.stats,
                inventory: _snapshot.inventory,
                poopCount: _snapshot.events.poopCount,
                pulseActionKey: pulse.careActionKey,
                pulseSeq: pulse.careBarSeq,
                onAction: _handleLivingRoomCare,
              ),
            ),
            const SizedBox(height: 6),

            // 4. 按需浮现的克制毛玻璃决策预览条（平滑滑入弹性落位 + 新决策到达脉冲呼应）
            ValueListenableBuilder<LinkagePulseState>(
              valueListenable: _choreographer.pulse,
              builder: (context, pulse, _) => LivingRoomDecisionPreviewBar(
                decision: topDecision,
                pulseSeq: pulse.decisionBarSeq,
                highRiskPulse: pulse.decisionBarHighRisk,
                onTap: () => _selectTab(PocketPetTab.inbox),
              ),
            ),
          ],
        ),
      ),
    );

    final showDesktopSidebar =
        useDesktopWideLayout && MediaQuery.sizeOf(context).width >= 880;
    if (!showDesktopSidebar) {
      return mainStage;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: mainStage),
        DesktopCompanionSidebar(
          snapshot: _snapshot,
          connectionState: _bridgeConnectionState,
          activeAgents: _activeAgents,
          alwaysOnTop: _supportsIndependentPetWindow
              ? _desktopStandardAlwaysOnTop
              : _desktopAlwaysOnTop,
          petOverlayVisible: _supportsIndependentPetWindow
              ? _desktopPetWindowVisible
              : _desktopMiniMode,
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
          onOpenInbox: () => _selectTab(PocketPetTab.inbox),
          onOpenSettings: () => _selectTab(PocketPetTab.settings),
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
      ],
    );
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
    // 若侧栏打开着「一键开箱向导」，实时把最新连接态与 AI 配置同步给弹窗
    if (_quickSetupNotifier != null) {
      _quickSetupNotifier!.value = _buildQuickSetupViewData();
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
            valueListenable: _teleportState,
            builder: (context, teleportState, _) => DesktopPetOverlayView(
              snapshot: _snapshot,
              preferences: _desktopPetPrefs,
              alwaysOnTop: _desktopAlwaysOnTop,
              nativeHovering: _desktopPetHovering,
              isDragging: _desktopPetDragging,
              dragTiltRadians: _desktopPetDragging
                  ? _desktopPetDragTilt
                  : 0.0,
              dragVelocity: _desktopPetDragging
                  ? _desktopPetDragVelocity
                  : Offset.zero,
              isWalking: false,
              walkPhase: 0.0,
              roamMotionListenable: _desktopRoamDriver.frameListenable,
              externalLookOffset: _desktopCursorLookOffset,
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
            onDragStart: _handleDesktopPetDragStart,
            onDragUpdate: _handleDesktopPetDragUpdate,
            onDragEnd: _handleDesktopPetDragEnd,
              onHitRegionsChanged: (rects) => unawaited(
                NativeBridge.instance.setDesktopPetHitRegions(rects),
              ),
              onScaleTransitionComplete: _handleDesktopScaleTransitionComplete,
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
    final whisperBottomOffset =
        bottomInset +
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
        _buildLivingRoomTab(
          context,
          useDesktopWideLayout: useDesktopWideLayout,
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
            onInjectDemo: _handleInjectDemoDecision,
          ),
          useDesktopWideLayout,
        ),
        // 设置页自带嵌套 Navigator 与全幅滚动容器，内部按 780px 居中内容栏，避免外层 ConstrainedBox 裁切转场与滚动热区
        DeviceSyncSheet(
          embedded: true,
          isActive: _currentTab == PocketPetTab.settings,
          isDesktopMode: _isDesktopHost,
          desktopCoexistenceSupported: _supportsIndependentPetWindow,
          desktopMiniMode: _supportsIndependentPetWindow
              ? _desktopPetWindowVisible
              : _desktopMiniMode,
          desktopAlwaysOnTop: _supportsIndependentPetWindow
              ? _desktopPetPrefs.petAlwaysOnTop
              : _desktopAlwaysOnTop,
          desktopPetPreferences: _desktopPetPrefs,
          onToggleDesktopMiniMode: _isDesktopHost
              ? () => unawaited(_handleToggleDesktopMiniMode())
              : null,
          onToggleDesktopAlwaysOnTop: _isDesktopHost
              ? (v) => unawaited(
                  _handleToggleDesktopAlwaysOnTop(
                    v,
                    target: _supportsIndependentPetWindow ? 'pet' : null,
                  ),
                )
              : null,
          onUpdateDesktopPetPreferences: _isDesktopHost
              ? (prefs) => _handleUpdateDesktopPetPreferences(prefs)
              : null,
          onTeleportDesktopPet: _isDesktopHost
              ? _handleTeleportDesktopPet
              : null,
          onAutoDiscoverLocalBridge: _isDesktopHost
              ? _handleAutoDiscoverLocalBridge
              : null,
          onOpenBridgeConsole: _handleOpenBridgeConsole,
          onSyncPetSnapshotNow: _handleSyncPetSnapshotNow,
          onFetchBridgeIntegrations: _bridgeClient.fetchIntegrations,
          onApplyBridgeIntegration: _bridgeClient.applyIntegration,
          onInstallDesktopService: _bridgeClient.installDesktopService,
          onUninstallDesktopService: _bridgeClient.uninstallDesktopService,
          aiModelConfig: _aiModelConfig,
          onSaveAiModelConfig: _handleSaveAiModelConfig,
          onTestAiModelConfig: _handleTestAiModelConfig,
          onFetchBridgeAiConfig: _bridgeClient.fetchAiConfig,
          onDiscoverAiProviders: _handleDiscoverAiProviders,
          onFetchPairingDetails: _bridgeClient.fetchPairingDetails,
          onRunBridgeQuickstart: _isDesktopHost
              ? _handleRunBridgeQuickstart
              : null,
          latestUpdateResult: _latestUpdateResult,
          onCheckAppUpdate: _handleCheckAppUpdate,
          onOpenExternalUrl: _handleOpenExternalUrl,
          debugLogEnabled: _debugLogEnabled,
          onToggleDebugLog: _handleToggleDebugLog,
          onExportDiagnosticBundle: _handleExportDiagnosticBundle,
          onCopyDiagnosticSummary: _handleCopyDiagnosticSummary,
          onRevealDiagnosticFile: _handleRevealDiagnosticFile,
          onClearDiagnosticLogs: _handleClearDiagnosticLogs,
          onLoadDiagnosticLogs: _handleLoadDiagnosticLogs,
          snapshot: _snapshot,
          iosLiveActivityEnabled: _iosLiveActivityEnabled,
          hapticsEnabled: _hapticsEnabled,
          capabilities: _capabilities,
          notificationPreferences: _notificationPrefs,
          notificationPermission: _notificationPermission,
          scheduledNotifications: _scheduledNotifications,
          onUpdateNotificationPreferences: _handleUpdateNotificationPreferences,
          onRequestNotificationPermission: _handleRequestNotificationPermission,
          onSendTestNotification: _handleSendTestNotification,
          onSendBandTestNotification: _handleSendBandTestNotification,
          onUpdateCalibration: _handleUpdateCalibration,
          onToggleIosLiveActivity: _handleToggleIosLiveActivity,
          onToggleHaptics: _handleToggleHaptics,
          soundPreferences: _soundPrefs,
          onUpdateSoundPreferences: _handleUpdateSoundPreferences,
          randomActionsEnabled: _petRandomActionsEnabled,
          onToggleRandomActions: _handleToggleRandomActions,
          onToggleMacBridge: _handleToggleMacBridge,
          macBridgeConfig: _bridgeConfig,
          macBridgeConnectionState: _bridgeConnectionState,
          macBridgeError: _bridgeError,
          onSaveMacBridgeConfig: _handleSaveMacBridgeConfig,
          onProbeMacBridge: _bridgeClient.probe,
          onFetchMacBridgeDiagnostics: _bridgeClient.fetchDiagnostics,
          onRotateMacBridgeToken: _handleRotateMacBridgeToken,
          onDisconnectMacBridge: _handleDisconnectMacBridge,
          onSwitchSttProvider: _handleSwitchSttProvider,
          onToggleSilentSubtitle: _handleToggleSilentSubtitle,
          onRenamePet: _handleRenamePet,
          rivAssetManifest: _rivAssetManifest,
          onExportBackupJson: _handleExportBackupJson,
          onRestoreBackupJson: _handleRestoreBackupJson,
          onPetTap: () => _dispatch(
            const PetTapAction(),
            whisper: '${_snapshot.pet.name}蹭了蹭你 · 心情 +6',
          ),
          petFxTrigger: _fxTrigger,
          onFastForwardHours: _handleFastForward,
          onInjectDemoDecision: _handleInjectDemoDecision,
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
          onExportRearScreen: (cal, {required preferShizuku, slotId}) =>
              _repository.exportRearScreenPackage(
                cal,
                preferShizuku: preferShizuku,
                slotId: slotId,
              ),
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
                    bridgeConnected:
                        _bridgeConnectionState ==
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
                        target: _supportsIndependentPetWindow
                            ? 'workbench'
                            : null,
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
                  offset: hideBottomDock ? const Offset(0, 1.35) : Offset.zero,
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
