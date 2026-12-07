import 'package:flutter/foundation.dart';

import '../../protocol/models.dart';
import '../../services/ai_model_client.dart';
import '../../services/app_logger.dart';
import '../../services/app_update_service.dart';
import '../../services/desktop_pet_controller.dart';
import '../../services/mac_bridge_client.dart';
import '../../services/native_bridge.dart';
import '../../services/notification_models.dart';
import '../../services/sound_models.dart';
import '../../services/stt/stt_config.dart';
import '../../services/stt/stt_model_manager.dart';
import '../../widgets/pet_rive_contract.dart';
import '../../widgets/pet_stage_view.dart';

/// 设置页与二级子页共享的响应式视图快照，避免循环引用与路由状态脱节
class SettingsViewData {
  const SettingsViewData({
    // 宠物与互动
    required this.snapshot,
    required this.hapticsEnabled,
    required this.onToggleHaptics,
    this.soundPreferences = const SoundPreferences(),
    this.onUpdateSoundPreferences,
    this.randomActionsEnabled = true,
    this.onToggleRandomActions,
    this.onToggleSilentSubtitle,
    this.onRenamePet,
    this.rivAssetManifest = PetRivAssetManifest.empty,
    this.onExportBackupJson,
    this.onRestoreBackupJson,
    this.onPetTap,
    this.petFxTrigger,
    this.onFastForwardHours,
    this.onInjectDemoDecision,
    // 通知与提醒
    required this.notificationPreferences,
    required this.notificationPermission,
    required this.scheduledNotifications,
    required this.onUpdateNotificationPreferences,
    this.onRequestNotificationPermission,
    this.onSendTestNotification,
    this.onSendBandTestNotification,
    // 桌面自由桌宠
    this.isActive = true,
    this.isDesktopMode = false,
    this.desktopCoexistenceSupported = false,
    this.desktopMiniMode = false,
    this.desktopAlwaysOnTop = false,
    this.desktopPetPreferences = const DesktopPetPreferences(),
    this.onToggleDesktopMiniMode,
    this.onToggleDesktopAlwaysOnTop,
    this.onUpdateDesktopPetPreferences,
    this.onTeleportDesktopPet,
    // 硬件与手环背屏
    required this.iosLiveActivityEnabled,
    required this.capabilities,
    required this.onUpdateCalibration,
    required this.onToggleIosLiveActivity,
    required this.onExportRearScreen,
    this.onLoadRearScreenStatus,
    this.onRequestShizukuPermission,
    this.onOpenShizukuApp,
    this.onOpenRearScreenSettings,
    this.onRestoreRearScreenSlot,
    // Mac 协同连接器
    required this.onToggleMacBridge,
    this.macBridgeConfig,
    this.macBridgeConnectionState = MacBridgeConnectionState.disconnected,
    this.macBridgeError,
    this.onSaveMacBridgeConfig,
    this.onProbeMacBridge,
    this.onFetchMacBridgeDiagnostics,
    this.onRotateMacBridgeToken,
    this.onDisconnectMacBridge,
    this.onSwitchSttProvider,
    this.onAutoDiscoverLocalBridge,
    this.onOpenBridgeConsole,
    this.onSyncPetSnapshotNow,
    this.onFetchBridgeIntegrations,
    this.onApplyBridgeIntegration,
    this.onInstallDesktopService,
    this.onUninstallDesktopService,
    this.onFetchPairingDetails,
    this.onRunBridgeQuickstart,
    this.onFetchApprovalRules,
    this.onCreateApprovalRule,
    this.onToggleApprovalRule,
    this.onDeleteApprovalRule,
    // AI 大模型
    this.aiModelConfig = const AiModelConfig(),
    this.onSaveAiModelConfig,
    this.onTestAiModelConfig,
    this.onFetchBridgeAiConfig,
    this.onDiscoverAiProviders,
    // 语音识别（STT）
    this.sttConfig = const SttConfig(),
    this.sttModelStatus = SttModelStatus.empty,
    this.sttDownloadProgressListenable,
    this.onSaveSttConfig,
    this.onTestSttConfig,
    this.onDownloadSttModel,
    this.onCancelSttModelDownload,
    this.onDeleteSttModel,
    this.onImportSttModelDir,
    this.onRefreshSttModelStatus,
    this.onFetchBridgeSttConfig,
    // 更新与诊断
    this.latestUpdateResult,
    this.onCheckAppUpdate,
    this.onOpenExternalUrl,
    this.debugLogEnabled = false,
    this.onToggleDebugLog,
    this.onExportDiagnosticBundle,
    this.onCopyDiagnosticSummary,
    this.onRevealDiagnosticFile,
    this.onClearDiagnosticLogs,
    this.onLoadDiagnosticLogs,
  });

  // 宠物与互动
  final PocketPetSnapshot snapshot;
  final bool hapticsEnabled;
  final ValueChanged<bool> onToggleHaptics;
  final SoundPreferences soundPreferences;
  final ValueChanged<SoundPreferences>? onUpdateSoundPreferences;
  final bool randomActionsEnabled;
  final ValueChanged<bool>? onToggleRandomActions;
  final ValueChanged<bool>? onToggleSilentSubtitle;
  final ValueChanged<String>? onRenamePet;
  final PetRivAssetManifest rivAssetManifest;
  final String Function()? onExportBackupJson;
  final Future<({bool ok, String message})> Function(String rawJson)?
      onRestoreBackupJson;
  final VoidCallback? onPetTap;
  final PetFxTrigger? petFxTrigger;
  final ValueChanged<int>? onFastForwardHours;
  final ValueChanged<String>? onInjectDemoDecision;

  // 通知与提醒
  final NotificationPreferences notificationPreferences;
  final NotificationPermissionStatus notificationPermission;
  final List<ScheduledNotificationItem> scheduledNotifications;
  final ValueChanged<NotificationPreferences> onUpdateNotificationPreferences;
  final Future<void> Function()? onRequestNotificationPermission;
  final Future<bool> Function()? onSendTestNotification;
  final Future<bool> Function()? onSendBandTestNotification;

  // 桌面自由桌宠
  final bool isActive;
  final bool isDesktopMode;
  final bool desktopCoexistenceSupported;
  final bool desktopMiniMode;
  final bool desktopAlwaysOnTop;
  final DesktopPetPreferences desktopPetPreferences;
  final VoidCallback? onToggleDesktopMiniMode;
  final ValueChanged<bool>? onToggleDesktopAlwaysOnTop;
  final ValueChanged<DesktopPetPreferences>? onUpdateDesktopPetPreferences;
  final ValueChanged<String>? onTeleportDesktopPet;

  // 硬件与手环背屏
  final bool iosLiveActivityEnabled;
  final NativeDeviceCapabilities capabilities;
  final ValueChanged<RearScreenCalibration> onUpdateCalibration;
  final ValueChanged<bool> onToggleIosLiveActivity;
  final Future<RearScreenExportResult> Function(
    RearScreenCalibration calibration, {
    required bool preferShizuku,
    String? slotId,
  }) onExportRearScreen;
  final Future<RearScreenDeployStatus> Function()? onLoadRearScreenStatus;
  final Future<RearScreenDeployStatus> Function()? onRequestShizukuPermission;
  final Future<bool> Function()? onOpenShizukuApp;
  final Future<bool> Function({bool preferAiWallpaperList})?
      onOpenRearScreenSettings;
  final Future<({bool ok, String message, String? errorCode})> Function(
    String slotId,
  )? onRestoreRearScreenSlot;

  // Mac 协同连接器
  final VoidCallback onToggleMacBridge;
  final MacBridgeConfig? macBridgeConfig;
  final MacBridgeConnectionState macBridgeConnectionState;
  final String? macBridgeError;
  final Future<void> Function(MacBridgeConfig config)? onSaveMacBridgeConfig;
  final Future<MacBridgeProbeResult> Function(MacBridgeConfig config)?
      onProbeMacBridge;
  final Future<MacBridgeDiagnostics?> Function()? onFetchMacBridgeDiagnostics;
  final Future<({bool ok, String message})> Function()? onRotateMacBridgeToken;
  final Future<void> Function()? onDisconnectMacBridge;
  final ValueChanged<String>? onSwitchSttProvider;
  final Future<({bool ok, String message})> Function()?
      onAutoDiscoverLocalBridge;
  final Future<bool> Function()? onOpenBridgeConsole;
  final Future<({bool ok, String message})> Function()? onSyncPetSnapshotNow;
  final Future<List<BridgeIntegrationItem>?> Function()?
      onFetchBridgeIntegrations;
  final Future<List<BridgeIntegrationItem>?> Function(String target)?
      onApplyBridgeIntegration;
  final Future<({bool ok, String message, BridgeServiceStatus? status})>
      Function()? onInstallDesktopService;
  final Future<({bool ok, String message, BridgeServiceStatus? status})>
      Function()? onUninstallDesktopService;
  final Future<BridgePairingDetails?> Function()? onFetchPairingDetails;
  final Future<BridgeQuickstartResult> Function({bool installService})?
      onRunBridgeQuickstart;
  final Future<List<BridgeApprovalRule>?> Function()? onFetchApprovalRules;
  final Future<BridgeApprovalRuleMutationResult> Function(
    ApprovalRuleDraft draft,
  )? onCreateApprovalRule;
  final Future<BridgeApprovalRuleMutationResult> Function(
    String ruleId,
    bool enabled,
  )? onToggleApprovalRule;
  final Future<BridgeApprovalRuleMutationResult> Function(String ruleId)?
      onDeleteApprovalRule;

  // AI 大模型
  final AiModelConfig aiModelConfig;
  final Future<({bool ok, String message})> Function(
    AiModelConfig config, {
    bool clearApiKey,
  })? onSaveAiModelConfig;
  final Future<AiModelTestResult> Function(AiModelConfig config)?
      onTestAiModelConfig;
  final Future<BridgeAiConfigSummary?> Function()? onFetchBridgeAiConfig;
  final Future<List<DiscoveredAiProvider>> Function()? onDiscoverAiProviders;

  // 语音识别（STT）
  final SttConfig sttConfig;
  final SttModelStatus sttModelStatus;
  final ValueListenable<SttModelDownloadProgress?>?
      sttDownloadProgressListenable;
  final Future<({bool ok, String message})> Function(
    SttConfig config, {
    bool clearApiKey,
  })? onSaveSttConfig;
  final Future<SttTestResult> Function(SttConfig config)? onTestSttConfig;
  final Future<({bool ok, String message})> Function(SttModelMirror mirror)?
      onDownloadSttModel;
  final VoidCallback? onCancelSttModelDownload;
  final Future<void> Function()? onDeleteSttModel;
  final Future<({bool ok, String message})> Function(String dirPath)?
      onImportSttModelDir;
  final Future<void> Function()? onRefreshSttModelStatus;
  final Future<BridgeSttConfigSummary?> Function()? onFetchBridgeSttConfig;

  // 更新与诊断
  final AppUpdateCheckResult? latestUpdateResult;
  final Future<AppUpdateCheckResult> Function()? onCheckAppUpdate;
  final Future<bool> Function(String url)? onOpenExternalUrl;
  final bool debugLogEnabled;
  final Future<void> Function(bool enabled)? onToggleDebugLog;
  final Future<DiagnosticExportResult> Function({bool includeRemoteBridge})?
      onExportDiagnosticBundle;
  final Future<void> Function({bool includeRemoteBridge})?
      onCopyDiagnosticSummary;
  final Future<bool> Function(String filePath)? onRevealDiagnosticFile;
  final Future<void> Function()? onClearDiagnosticLogs;
  final Future<List<AppLogEntry>> Function()? onLoadDiagnosticLogs;
}
