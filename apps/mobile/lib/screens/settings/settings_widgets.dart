import 'package:flutter/material.dart';

import '../../protocol/models.dart';
import '../../services/ai_model_client.dart';
import '../../services/app_logger.dart';
import '../../services/app_update_service.dart';
import '../../services/desktop_pet_controller.dart';
import '../../services/mac_bridge_client.dart';
import '../../services/native_bridge.dart';
import '../../services/notification_models.dart';
import '../../services/sound_models.dart';
import '../../theme/direction_a_theme.dart';
import '../../widgets/frosted_surface.dart';
import '../../widgets/pet_rive_contract.dart';
import '../../widgets/pet_stage_view.dart';

// 设置页与二级子页共享的响应式视图快照，避免循环引用与路由状态脱节
class SettingsViewData {
  const SettingsViewData({
    required this.snapshot,
    required this.iosLiveActivityEnabled,
    required this.hapticsEnabled,
    required this.capabilities,
    required this.notificationPreferences,
    required this.notificationPermission,
    required this.scheduledNotifications,
    required this.onUpdateNotificationPreferences,
    required this.onUpdateCalibration,
    required this.onToggleIosLiveActivity,
    required this.onToggleHaptics,
    this.soundPreferences = const SoundPreferences(),
    this.onUpdateSoundPreferences,
    this.randomActionsEnabled = true,
    this.onToggleRandomActions,
    required this.onToggleMacBridge,
    required this.onExportRearScreen,
    this.onLoadRearScreenStatus,
    this.onRequestShizukuPermission,
    this.onOpenShizukuApp,
    this.onOpenRearScreenSettings,
    this.onRestoreRearScreenSlot,
    this.macBridgeConfig,
    this.macBridgeConnectionState = MacBridgeConnectionState.disconnected,
    this.macBridgeError,
    this.onSaveMacBridgeConfig,
    this.onProbeMacBridge,
    this.onFetchMacBridgeDiagnostics,
    this.onRotateMacBridgeToken,
    this.onDisconnectMacBridge,
    this.onSwitchSttProvider,
    this.onRequestNotificationPermission,
    this.onSendTestNotification,
    this.onSendBandTestNotification,
    this.onToggleSilentSubtitle,
    this.onRenamePet,
    this.rivAssetManifest = PetRivAssetManifest.empty,
    this.onExportBackupJson,
    this.onRestoreBackupJson,
    this.onPetTap,
    this.petFxTrigger,
    this.onFastForwardHours,
    this.onInjectDemoDecision,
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
    this.onAutoDiscoverLocalBridge,
    this.onOpenBridgeConsole,
    this.onSyncPetSnapshotNow,
    this.onFetchBridgeIntegrations,
    this.onApplyBridgeIntegration,
    this.onInstallDesktopService,
    this.onUninstallDesktopService,
    this.aiModelConfig = const AiModelConfig(),
    this.onSaveAiModelConfig,
    this.onTestAiModelConfig,
    this.onFetchBridgeAiConfig,
    this.onDiscoverAiProviders,
    this.onFetchPairingDetails,
    this.onRunBridgeQuickstart,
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

  final PocketPetSnapshot snapshot;
  final bool iosLiveActivityEnabled;
  final bool hapticsEnabled;
  final NativeDeviceCapabilities capabilities;
  final NotificationPreferences notificationPreferences;
  final NotificationPermissionStatus notificationPermission;
  final List<ScheduledNotificationItem> scheduledNotifications;
  final ValueChanged<NotificationPreferences> onUpdateNotificationPreferences;
  final ValueChanged<RearScreenCalibration> onUpdateCalibration;
  final ValueChanged<bool> onToggleIosLiveActivity;
  final ValueChanged<bool> onToggleHaptics;
  final SoundPreferences soundPreferences;
  final ValueChanged<SoundPreferences>? onUpdateSoundPreferences;
  final bool randomActionsEnabled;
  final ValueChanged<bool>? onToggleRandomActions;
  final VoidCallback onToggleMacBridge;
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
  final Future<void> Function()? onRequestNotificationPermission;
  final Future<bool> Function()? onSendTestNotification;
  final Future<bool> Function()? onSendBandTestNotification;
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
  final AiModelConfig aiModelConfig;
  final Future<({bool ok, String message})> Function(
    AiModelConfig config, {
    bool clearApiKey,
  })? onSaveAiModelConfig;
  final Future<AiModelTestResult> Function(AiModelConfig config)?
      onTestAiModelConfig;
  final Future<BridgeAiConfigSummary?> Function()? onFetchBridgeAiConfig;
  final Future<List<DiscoveredAiProvider>> Function()? onDiscoverAiProviders;
  final Future<BridgePairingDetails?> Function()? onFetchPairingDetails;
  final Future<BridgeQuickstartResult> Function({bool installService})?
      onRunBridgeQuickstart;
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

// 设置分组小标题
class SettingsGroupHeader extends StatelessWidget {
  const SettingsGroupHeader(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: DirectionATokens.mutedStone,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

// 统一瓷白微透卡片容器
class SettingsCard extends StatelessWidget {
  const SettingsCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    this.opacity = 0.92,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return FrostedSurface(
      borderRadius: 22,
      padding: padding,
      opacity: opacity,
      useBackdropBlur: false,
      child: child,
    );
  }
}

// 克制内部分隔线
class SettingsDivider extends StatelessWidget {
  const SettingsDivider({super.key, this.height = 8});

  final double height;

  @override
  Widget build(BuildContext context) {
    return Divider(
      color: DirectionATokens.subtleLine,
      height: height,
      thickness: 0.8,
    );
  }
}

// 一级与二级页通用单行导航条目（标题 + 可选副标题 + 右侧摘要与箭头）
class SettingsNavRow extends StatelessWidget {
  const SettingsNavRow({
    super.key,
    required this.title,
    this.subtitle,
    this.trailingText,
    this.trailingColor,
    this.dotColor,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final String? trailingText;
  final Color? trailingColor;
  final Color? dotColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: DirectionATokens.graphiteInk,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: DirectionATokens.mutedStone,
                        height: 1.35,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 148),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (dotColor != null) ...[
                    Container(
                      width: 6.5,
                      height: 6.5,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (trailingText != null && trailingText!.isNotEmpty)
                    Flexible(
                      child: Text(
                        trailingText!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: trailingColor ?? DirectionATokens.mutedStone,
                        ),
                      ),
                    ),
                  const SizedBox(width: 2),
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: DirectionATokens.mutedStone,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// 简洁自适应开关行（统一使用方向 A 唯一暖琥珀强调色，避免同卡内黑白/琥珀混杂）
class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.activeColor = DirectionATokens.warmAmber,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color activeColor;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      activeTrackColor: activeColor,
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: DirectionATokens.graphiteInk,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              style: const TextStyle(
                fontSize: 11.5,
                color: DirectionATokens.mutedStone,
                height: 1.35,
              ),
            ),
      value: value,
      onChanged: onChanged,
    );
  }
}

// 单行防溢出的分段选择胶囊
class SettingsPresetChip extends StatelessWidget {
  const SettingsPresetChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
        decoration: BoxDecoration(
          color: selected
              ? DirectionATokens.graphiteInk
              : DirectionATokens.warmMist,
          borderRadius: BorderRadius.circular(14),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : DirectionATokens.charcoalSub,
            ),
          ),
        ),
      ),
    );
  }
}

// 统一通知未授权提示横幅（支持一级页顶部与通知二级页复用，避免 Key 冲突）
class SettingsNotificationBanner extends StatelessWidget {
  const SettingsNotificationBanner({
    super.key,
    required this.permission,
    this.isDesktop = false,
    this.actionKey,
    this.onRequestPermission,
    this.onTapCard,
  });

  final NotificationPermissionStatus permission;
  final bool isDesktop;
  final Key? actionKey;
  final VoidCallback? onRequestPermission;
  final VoidCallback? onTapCard;

  @override
  Widget build(BuildContext context) {
    final actionLabel =
        permission == NotificationPermissionStatus.denied ? '去系统设置' : '申请权限';
    final subtitleText = isDesktop
        ? '开启后才能在系统通知中心收到待拍板与照料提醒'
        : '开启后才能在锁屏与通知栏收到提醒';

    return GestureDetector(
      onTap: onTapCard,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: DirectionATokens.warmAmberSoft,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: DirectionATokens.warmAmber.withValues(alpha: 0.16),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '尚未开启系统通知权限',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: DirectionATokens.graphiteInk,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitleText,
                    style: const TextStyle(
                      fontSize: 11,
                      color: DirectionATokens.charcoalSub,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            GestureDetector(
              key: actionKey,
              onTap: onRequestPermission,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: DirectionATokens.graphiteInk,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  actionLabel,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: DirectionATokens.canvasTop,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// 二级设置子页通用壳层（全幅瓷白渐变基底 + 宽屏 780px 居中内容栏 + 顶栏返回键）
class SettingsSubpageScaffold extends StatelessWidget {
  const SettingsSubpageScaffold({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
  });

  final String title;
  final Widget child;
  final Widget? trailing;

  static const double maxContentWidth = 780;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Material(
      type: MaterialType.transparency,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: DirectionATokens.livingRoomGradient,
        ),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: maxContentWidth),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 10, 20, 8),
                    child: Row(
                      children: [
                        IconButton(
                          key: const ValueKey('settings_subpage_back'),
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(
                            Icons.arrow_back_ios_new_rounded,
                            size: 18,
                            color: DirectionATokens.graphiteInk,
                          ),
                          tooltip: '返回设置',
                        ),
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w600,
                              color: DirectionATokens.graphiteInk,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),
                        if (trailing != null) ...[
                          const SizedBox(width: 8),
                          trailing!,
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(20, 6, 20, 32 + bottomInset),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: maxContentWidth - 40,
                      ),
                      child: child,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
