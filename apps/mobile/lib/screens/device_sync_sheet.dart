import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../protocol/models.dart';
import '../services/ai_model_client.dart';
import '../services/app_logger.dart';
import '../services/app_update_service.dart';
import '../services/desktop_pet_controller.dart';
import '../services/haptic_director.dart';
import '../services/mac_bridge_client.dart';
import '../services/native_bridge.dart';
import '../services/notification_models.dart';
import '../services/sound_models.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/pet_rive_contract.dart';
import '../widgets/pet_stage_view.dart';
import '../widgets/quick_setup_sheet.dart';
import 'settings/about_update_page.dart';
import 'settings/ai_model_settings_page.dart';
import 'settings/diagnostics_lab_page.dart';
import 'settings/mac_bridge_settings_page.dart';
import 'settings/notification_settings_page.dart';
import 'settings/rear_screen_settings_page.dart';
import 'settings/settings_widgets.dart';
import 'settings/sound_settings_page.dart';
import 'settings/xiaomi_band_settings_page.dart';

// 精简设置页（方向 A · 温润极简）
// 一级页仅保留 3 组高频项：宠物与互动 / 设备与协同 / 通知与数据，加底部低权重「诊断与演练」入口；
// 低频配置与硬件校准通过嵌套右滑子页按需展开，不遮挡全局轻语胶囊与成就横幅。
class DeviceSyncSheet extends StatefulWidget {
  const DeviceSyncSheet({
    super.key,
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
    this.onSubpageActiveChanged,
    this.embedded = false,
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
  final ValueChanged<bool>? onSubpageActiveChanged;
  final bool embedded;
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

  @override
  State<DeviceSyncSheet> createState() => _DeviceSyncSheetState();
}

class _DeviceSyncSheetState extends State<DeviceSyncSheet> {
  final GlobalKey<NavigatorState> _nestedNavKey = GlobalKey<NavigatorState>();
  late final ValueNotifier<SettingsViewData> _viewDataNotifier;
  late final _SettingsSubpageObserver _navObserver;
  bool _inSubpage = false;

  SettingsViewData _buildViewData() => SettingsViewData(
        snapshot: widget.snapshot,
        iosLiveActivityEnabled: widget.iosLiveActivityEnabled,
        hapticsEnabled: widget.hapticsEnabled,
        capabilities: widget.capabilities,
        notificationPreferences: widget.notificationPreferences,
        notificationPermission: widget.notificationPermission,
        scheduledNotifications: widget.scheduledNotifications,
        onUpdateNotificationPreferences: widget.onUpdateNotificationPreferences,
        onUpdateCalibration: widget.onUpdateCalibration,
        onToggleIosLiveActivity: widget.onToggleIosLiveActivity,
        onToggleHaptics: widget.onToggleHaptics,
        soundPreferences: widget.soundPreferences,
        onUpdateSoundPreferences: widget.onUpdateSoundPreferences,
        randomActionsEnabled: widget.randomActionsEnabled,
        onToggleRandomActions: widget.onToggleRandomActions,
        onToggleMacBridge: widget.onToggleMacBridge,
        onExportRearScreen: widget.onExportRearScreen,
        onLoadRearScreenStatus: widget.onLoadRearScreenStatus,
        onRequestShizukuPermission: widget.onRequestShizukuPermission,
        onOpenShizukuApp: widget.onOpenShizukuApp,
        onOpenRearScreenSettings: widget.onOpenRearScreenSettings,
        onRestoreRearScreenSlot: widget.onRestoreRearScreenSlot,
        macBridgeConfig: widget.macBridgeConfig,
        macBridgeConnectionState: widget.macBridgeConnectionState,
        macBridgeError: widget.macBridgeError,
        onSaveMacBridgeConfig: widget.onSaveMacBridgeConfig,
        onProbeMacBridge: widget.onProbeMacBridge,
        onFetchMacBridgeDiagnostics: widget.onFetchMacBridgeDiagnostics,
        onRotateMacBridgeToken: widget.onRotateMacBridgeToken,
        onDisconnectMacBridge: widget.onDisconnectMacBridge,
        onSwitchSttProvider: widget.onSwitchSttProvider,
        onRequestNotificationPermission: widget.onRequestNotificationPermission,
        onSendTestNotification: widget.onSendTestNotification,
        onSendBandTestNotification: widget.onSendBandTestNotification,
        onToggleSilentSubtitle: widget.onToggleSilentSubtitle,
        onRenamePet: widget.onRenamePet,
        rivAssetManifest: widget.rivAssetManifest,
        onExportBackupJson: widget.onExportBackupJson,
        onRestoreBackupJson: widget.onRestoreBackupJson,
        onPetTap: widget.onPetTap,
        petFxTrigger: widget.petFxTrigger,
        onFastForwardHours: widget.onFastForwardHours,
        onInjectDemoDecision: widget.onInjectDemoDecision,
        isActive: widget.isActive,
        isDesktopMode: widget.isDesktopMode,
        desktopCoexistenceSupported: widget.desktopCoexistenceSupported,
        desktopMiniMode: widget.desktopMiniMode,
        desktopAlwaysOnTop: widget.desktopAlwaysOnTop,
        desktopPetPreferences: widget.desktopPetPreferences,
        onToggleDesktopMiniMode: widget.onToggleDesktopMiniMode,
        onToggleDesktopAlwaysOnTop: widget.onToggleDesktopAlwaysOnTop,
        onUpdateDesktopPetPreferences: widget.onUpdateDesktopPetPreferences,
        onTeleportDesktopPet: widget.onTeleportDesktopPet,
        onAutoDiscoverLocalBridge: widget.onAutoDiscoverLocalBridge,
        onOpenBridgeConsole: widget.onOpenBridgeConsole,
        onSyncPetSnapshotNow: widget.onSyncPetSnapshotNow,
        onFetchBridgeIntegrations: widget.onFetchBridgeIntegrations,
        onApplyBridgeIntegration: widget.onApplyBridgeIntegration,
        onInstallDesktopService: widget.onInstallDesktopService,
        onUninstallDesktopService: widget.onUninstallDesktopService,
        aiModelConfig: widget.aiModelConfig,
        onSaveAiModelConfig: widget.onSaveAiModelConfig,
        onTestAiModelConfig: widget.onTestAiModelConfig,
        onFetchBridgeAiConfig: widget.onFetchBridgeAiConfig,
        onDiscoverAiProviders: widget.onDiscoverAiProviders,
        onFetchPairingDetails: widget.onFetchPairingDetails,
        onRunBridgeQuickstart: widget.onRunBridgeQuickstart,
        latestUpdateResult: widget.latestUpdateResult,
        onCheckAppUpdate: widget.onCheckAppUpdate,
        onOpenExternalUrl: widget.onOpenExternalUrl,
        debugLogEnabled: widget.debugLogEnabled,
        onToggleDebugLog: widget.onToggleDebugLog,
        onExportDiagnosticBundle: widget.onExportDiagnosticBundle,
        onCopyDiagnosticSummary: widget.onCopyDiagnosticSummary,
        onRevealDiagnosticFile: widget.onRevealDiagnosticFile,
        onClearDiagnosticLogs: widget.onClearDiagnosticLogs,
        onLoadDiagnosticLogs: widget.onLoadDiagnosticLogs,
      );

  @override
  void initState() {
    super.initState();
    _viewDataNotifier = ValueNotifier<SettingsViewData>(_buildViewData());
    _navObserver = _SettingsSubpageObserver(
      onDepthChanged: _handleSubpageDepthChanged,
    );
  }

  @override
  void didUpdateWidget(covariant DeviceSyncSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    _viewDataNotifier.value = _buildViewData();
    // 切离设置 Tab 时自动收起二级子页，确保下次回到设置始终呈现干净一级页
    if (oldWidget.isActive && !widget.isActive && _inSubpage) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.isActive) return;
        _nestedNavKey.currentState?.popUntil((route) => route.isFirst);
      });
    }
  }

  @override
  void dispose() {
    _viewDataNotifier.dispose();
    super.dispose();
  }

  void _handleSubpageDepthChanged(int depth) {
    final nextInSubpage = depth > 1;
    if (nextInSubpage == _inSubpage) return;
    void apply() {
      if (!mounted || _inSubpage == nextInSubpage) return;
      setState(() => _inSubpage = nextInSubpage);
      widget.onSubpageActiveChanged?.call(nextInSubpage);
    }

    // 仅在建树阶段延后至帧末，交互触发的推入/返回立即同步，让底部 Dock 与转场同帧衔接
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => apply());
    } else {
      apply();
    }
  }

  void _pushSubpage(Widget page) {
    _nestedNavKey.currentState?.push(
      _SettingsCupertinoRoute<void>(builder: (_) => page),
    );
  }

  Future<void> _openQuickSetup() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Align(
        alignment: Alignment.bottomCenter,
        child: QuickSetupSheet(
          dataListenable: _viewDataNotifier,
          onOpenConnectorPage: () => _pushSubpage(
            MacBridgeSettingsPage(dataListenable: _viewDataNotifier),
          ),
          onOpenAiModelPage: () => _pushSubpage(
            AiModelSettingsPage(
              dataListenable: _viewDataNotifier,
              onOpenConnectorPage: () => _pushSubpage(
                MacBridgeSettingsPage(dataListenable: _viewDataNotifier),
              ),
            ),
          ),
          onOpenRearScreenPage: () => _pushSubpage(
            RearScreenSettingsPage(dataListenable: _viewDataNotifier),
          ),
          onOpenBandPage: () => _pushSubpage(
            XiaomiBandSettingsPage(dataListenable: _viewDataNotifier),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickSetupHeaderButton() {
    return TextButton.icon(
      key: const ValueKey('settings_quick_setup_entry'),
      onPressed: _openQuickSetup,
      icon: const Icon(Icons.auto_awesome_rounded, size: 13.5),
      label: const Text(
        '一键向导',
        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
      ),
      style: TextButton.styleFrom(
        foregroundColor: DirectionATokens.warmAmber,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }

  Future<void> _showRenameDialog(SettingsViewData data) async {
    final onRename = data.onRenamePet;
    if (onRename == null) return;
    final controller = TextEditingController(text: data.snapshot.pet.name);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: DirectionATokens.canvasPorcelain,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text(
            '修改宠物昵称',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: DirectionATokens.graphiteInk,
            ),
          ),
          content: TextField(
            controller: controller,
            maxLength: 12,
            autofocus: true,
            decoration: InputDecoration(
              hintText: '输入新名字',
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide:
                    const BorderSide(color: DirectionATokens.subtleLine),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide:
                    const BorderSide(color: DirectionATokens.subtleLine),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide:
                    const BorderSide(color: DirectionATokens.graphiteInk),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text(
                '取消',
                style: TextStyle(color: DirectionATokens.mutedStone),
              ),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(controller.text.trim()),
              style: FilledButton.styleFrom(
                backgroundColor: DirectionATokens.graphiteInk,
                shape: const StadiumBorder(),
              ),
              child: const Text('保存'),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (result != null && result.isNotEmpty) {
      onRename(result);
    }
  }

  /// 宠物存档备份导出（自动剥离敏感 Token）与校验恢复对话框
  Future<void> _showBackupRestoreDialog(SettingsViewData data) async {
    final exporter = data.onExportBackupJson;
    final restorer = data.onRestoreBackupJson;
    if (exporter == null && restorer == null) return;

    final pasteCtrl = TextEditingController();
    String? feedback;
    bool busy = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: DirectionATokens.canvasPorcelain,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              title: const Text(
                '存档备份与恢复',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: DirectionATokens.graphiteInk,
                ),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      '包含宠物成长档案、明信片相册、决策历史与语音记录；自动剥离 Mac 密钥，可安心跨机迁移。',
                      style: TextStyle(
                        fontSize: 12,
                        color: DirectionATokens.mutedStone,
                        height: 1.45,
                      ),
                    ),
                    if (exporter != null) ...[
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        key: const ValueKey('backup_copy_json_button'),
                        onPressed: () async {
                          final jsonText = exporter();
                          await Clipboard.setData(
                            ClipboardData(text: jsonText),
                          );
                          setDialogState(() {
                            feedback =
                                '已复制完整存档备份（${(jsonText.length / 1024).toStringAsFixed(1)} KB）到剪贴板';
                          });
                        },
                        icon: const Icon(Icons.copy_rounded, size: 15),
                        label: const Text('复制存档备份'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: DirectionATokens.graphiteInk,
                          side: const BorderSide(
                            color: DirectionATokens.subtleLine,
                          ),
                          shape: const StadiumBorder(),
                          minimumSize: const Size(0, 42),
                        ),
                      ),
                    ],
                    if (restorer != null) ...[
                      const SizedBox(height: 14),
                      TextField(
                        key: const ValueKey('backup_restore_input'),
                        controller: pasteCtrl,
                        minLines: 3,
                        maxLines: 5,
                        decoration: InputDecoration(
                          hintText: '粘贴先前复制的 Pocket Pet 存档内容…',
                          hintStyle: const TextStyle(fontSize: 12),
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: DirectionATokens.subtleLine,
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (feedback != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: DirectionATokens.warmAmberSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          feedback!,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: DirectionATokens.graphiteInk,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text(
                    '关闭',
                    style: TextStyle(color: DirectionATokens.mutedStone),
                  ),
                ),
                if (restorer != null)
                  FilledButton(
                    key: const ValueKey('backup_restore_confirm_button'),
                    onPressed: busy
                        ? null
                        : () async {
                            setDialogState(() {
                              busy = true;
                              feedback = '正在校验并恢复存档…';
                            });
                            final res = await restorer(pasteCtrl.text);
                            if (!dialogContext.mounted) return;
                            if (res.ok) {
                              Navigator.of(dialogContext).pop();
                            } else {
                              setDialogState(() {
                                busy = false;
                                feedback = res.message;
                              });
                            }
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: DirectionATokens.graphiteInk,
                      shape: const StadiumBorder(),
                    ),
                    child: Text(busy ? '恢复中…' : '校验并恢复'),
                  ),
              ],
            );
          },
        );
      },
    );
    pasteCtrl.dispose();
  }

  String _rearScreenSummary(RearScreenCalibration cal) {
    final model = cal.preset == 'mi17promax' ? '17 Pro Max' : '17 Pro';
    return cal.aodEnabled ? '$model · AOD' : model;
  }

  String _bandSummary(NativeDeviceCapabilities caps) {
    if (caps.bandConnectionStatus == 'connected') {
      return caps.bandNodeName ?? '已连接';
    }
    if (caps.bandInterconnectSdkAvailable) {
      return caps.bandConnectionStatus == 'unauthorized'
          ? '手环 9 · 待授权'
          : '手环 9 · 待连接';
    }
    return caps.hasMiFitnessInstalled ? '手环 9 · 提醒就绪' : '手环 9 · 提醒引导';
  }

  ({String text, Color? dotColor, Color? textColor}) _macBridgeSummary(
    SettingsViewData data,
  ) {
    final cfg = data.macBridgeConfig;
    if (cfg == null || !cfg.isConfigured) {
      return (text: '未配对', dotColor: null, textColor: null);
    }
    if (!cfg.enabled) {
      return (text: '已暂停', dotColor: DirectionATokens.mutedStone, textColor: null);
    }
    final connected =
        data.macBridgeConnectionState == MacBridgeConnectionState.connected;
    return (
      text: data.macBridgeConnectionState.label,
      dotColor:
          connected ? DirectionATokens.warmAmber : DirectionATokens.mutedStone,
      textColor: connected ? DirectionATokens.warmAmber : null,
    );
  }

  String _notificationSummary(SettingsViewData data) {
    final perm = data.notificationPermission;
    if (perm == NotificationPermissionStatus.denied ||
        perm == NotificationPermissionStatus.notDetermined) {
      return '未授权';
    }
    final prefs = data.notificationPreferences;
    if (!prefs.enabled) return '已关闭';
    return prefs.quietHoursEnabled ? '已开启 · 免打扰' : '已开启';
  }

  ({String text, Color? dotColor, Color? textColor}) _aiModelSummary(
    SettingsViewData data,
  ) {
    final ai = data.aiModelConfig;
    if (ai.isReady) {
      return (
        text: ai.summaryLabel,
        dotColor: DirectionATokens.warmAmber,
        textColor: DirectionATokens.warmAmber,
      );
    }
    return (text: ai.summaryLabel, dotColor: null, textColor: null);
  }

  Widget _buildAiModelNavRow(SettingsViewData data) {
    final aiSummary = _aiModelSummary(data);
    return SettingsNavRow(
      key: const ValueKey('settings_ai_model_entry'),
      title: 'AI 大模型',
      subtitle: '配置 OpenAI 兼容接口、DeepSeek 或本地 Ollama 对话引擎',
      trailingText: aiSummary.text,
      trailingColor: aiSummary.textColor,
      dotColor: aiSummary.dotColor,
      onTap: () => _pushSubpage(
        AiModelSettingsPage(
          dataListenable: _viewDataNotifier,
          onOpenConnectorPage: () => _pushSubpage(
            MacBridgeSettingsPage(dataListenable: _viewDataNotifier),
          ),
        ),
      ),
    );
  }

  Widget _buildRootPage(BuildContext rootContext) {
    return ValueListenableBuilder<SettingsViewData>(
      valueListenable: _viewDataNotifier,
      builder: (context, data, _) {
        final bottomInset = MediaQuery.paddingOf(context).bottom;
        final isDesktopPlatform = data.isDesktopMode ||
            data.capabilities.platform == 'macos' ||
            data.capabilities.platform == 'windows' ||
            data.capabilities.platform == 'linux';
        final isIosPlatform = !isDesktopPlatform &&
            (data.capabilities.platform == 'ios' ||
                data.capabilities.iosLiveActivitySupported);
        final permission = data.notificationPermission;
        final needsNotificationPermission =
            permission == NotificationPermissionStatus.denied ||
                permission == NotificationPermissionStatus.notDetermined;
        final macSummary = _macBridgeSummary(data);

        final header = Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: SettingsSubpageScaffold.maxContentWidth,
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                22,
                widget.embedded ? 14 : 18,
                22,
                12,
              ),
              child: Text(
                widget.embedded ? '设置' : '设备联动与校准',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontSize: widget.embedded ? 24 : 21,
                    ),
              ),
            ),
          ),
        );

        final scrollBody = SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            4,
            20,
            widget.embedded
                ? (isDesktopPlatform ? 36 + bottomInset : 108 + bottomInset)
                : 28 + bottomInset,
          ),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: SettingsSubpageScaffold.maxContentWidth - 40,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (needsNotificationPermission) ...[
                    SettingsNotificationBanner(
                      key: const ValueKey('settings_notification_banner'),
                      permission: permission,
                      isDesktop: isDesktopPlatform,
                      actionKey: const ValueKey(
                        'settings_request_notification_permission',
                      ),
                      onRequestPermission: () =>
                          data.onRequestNotificationPermission?.call(),
                      onTapCard: () => _pushSubpage(
                        NotificationSettingsPage(
                          dataListenable: _viewDataNotifier,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // 桌面端首屏置顶「AI 连接与协同」：无需下翻即可直接接入 Claude/Codex/Cursor 与配置大模型
                  if (isDesktopPlatform) ...[
                    Row(
                      children: [
                        const Expanded(child: SettingsGroupHeader('AI 连接与协同')),
                        _buildQuickSetupHeaderButton(),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SettingsCard(
                      child: Column(
                        children: [
                          SettingsNavRow(
                            key: const ValueKey('settings_mac_bridge_entry'),
                            title: '桌面连接器',
                            subtitle:
                                '一键接入 Claude / Codex / Cursor 等 AI 工具与跨端同步',
                            trailingText: macSummary.text,
                            trailingColor: macSummary.textColor,
                            dotColor: macSummary.dotColor,
                            onTap: () => _pushSubpage(
                              MacBridgeSettingsPage(
                                dataListenable: _viewDataNotifier,
                              ),
                            ),
                          ),
                          const SettingsDivider(),
                          _buildAiModelNavRow(data),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                  ],

                  // 分组 1 · 宠物与互动
                  const SettingsGroupHeader('宠物与互动'),
                  const SizedBox(height: 8),
                  SettingsCard(
                    child: Column(
                      children: [
                        SettingsNavRow(
                          key: const ValueKey('settings_rename_pet_tile'),
                          title: '宠物昵称',
                          trailingText: data.snapshot.pet.name,
                          trailingColor: DirectionATokens.graphiteInk,
                          onTap: () => _showRenameDialog(data),
                        ),
                        const SettingsDivider(),
                        SettingsSwitchRow(
                          key: const ValueKey('switch_silent_subtitle'),
                          title: '语音静音仅字幕',
                          subtitle: '语音互动仅显示字幕，不外放声音',
                          value: data.snapshot.voice.silentSubtitleOnly,
                          onChanged: (v) =>
                              data.onToggleSilentSubtitle?.call(v),
                        ),
                        const SettingsDivider(),
                        SettingsSwitchRow(
                          key: const ValueKey('switch_haptics_enabled'),
                          title: '触觉反馈',
                          subtitle: isDesktopPlatform
                              ? '抚摸、连击与高危确认时提供触控板轻振反馈'
                              : '抚摸、连击与高危确认时提供线性马达震感',
                          value: data.hapticsEnabled,
                          onChanged: (v) {
                            data.onToggleHaptics(v);
                            if (v) {
                              HapticDirector.instance.play(
                                PetHapticPattern.petTap,
                              );
                            }
                          },
                        ),
                        const SettingsDivider(),
                        SettingsSwitchRow(
                          key: const ValueKey('switch_pet_random_actions'),
                          title: '自主随机动作',
                          subtitle: '待机时自主打哈欠、打盹、哼小曲、东张西望与小踱步',
                          value: data.randomActionsEnabled,
                          activeColor: DirectionATokens.warmAmber,
                          onChanged: data.onToggleRandomActions,
                        ),
                        const SettingsDivider(),
                        SettingsNavRow(
                          key: const ValueKey('settings_sound_entry'),
                          title: '音效反馈',
                          subtitle: '温润窑瓷微声、音量强度与静音免打扰边界',
                          trailingText: data.soundPreferences.summaryLabel,
                          trailingColor: data.soundPreferences.enabled
                              ? DirectionATokens.warmAmber
                              : null,
                          onTap: () => _pushSubpage(
                            SoundSettingsPage(
                              dataListenable: _viewDataNotifier,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),
                  // 分组 2 · 桌面宠物 / 设备与协同（按平台自动裁剪）
                  Row(
                    children: [
                      Expanded(
                        child: SettingsGroupHeader(
                          isDesktopPlatform ? '桌面自由桌宠' : '设备与协同',
                        ),
                      ),
                      if (!isDesktopPlatform) _buildQuickSetupHeaderButton(),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SettingsCard(
                    child: Column(
                      children: [
                        if (isDesktopPlatform) ...[
                          SettingsSwitchRow(
                            key: const ValueKey('switch_desktop_mini_mode'),
                            title: data.desktopCoexistenceSupported
                                ? '桌面自由桌宠（与控制台并存）'
                                : '自由桌宠模式（透明无边框）',
                            subtitle: data.desktopCoexistenceSupported
                                ? '以独立透明浮窗与控制台同时展示，支持跨屏拖拽、自主漫步与右键菜单'
                                : '化为无框透明 QQ 宠物浮于屏幕任意位置，支持跨屏拖拽与右键菜单',
                            value: data.desktopMiniMode,
                            activeColor: DirectionATokens.warmAmber,
                            onChanged: data.onToggleDesktopMiniMode == null
                                ? null
                                : (_) => data.onToggleDesktopMiniMode?.call(),
                          ),
                          const SettingsDivider(),
                          SettingsSwitchRow(
                            key: const ValueKey('switch_desktop_always_on_top'),
                            title: data.desktopCoexistenceSupported
                                ? '桌宠始终置顶'
                                : '窗口始终置顶',
                            subtitle: '让釉丸常浮于其他应用与全屏窗口之上，不错过任何待拍板提醒',
                            value: data.desktopAlwaysOnTop,
                            activeColor: DirectionATokens.warmAmber,
                            onChanged: data.onToggleDesktopAlwaysOnTop,
                          ),
                          const SettingsDivider(),
                          SettingsSwitchRow(
                            key: const ValueKey('switch_desktop_pet_roaming'),
                            title: '桌面自主漫步',
                            subtitle: '釉丸会在当前屏幕自由散步、伸懒腰、探头张望，悬停即停步互动',
                            value: data.desktopPetPreferences.roamingEnabled,
                            activeColor: DirectionATokens.warmAmber,
                            onChanged:
                                data.onUpdateDesktopPetPreferences == null
                                    ? null
                                    : (v) => data.onUpdateDesktopPetPreferences
                                        ?.call(
                                          data.desktopPetPreferences.copyWith(
                                            roamingEnabled: v,
                                          ),
                                        ),
                          ),
                          if (data.desktopPetPreferences.roamingEnabled) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(0, 2, 0, 10),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: SettingsPresetChip(
                                      key: const ValueKey(
                                        'desktop_roam_style_free',
                                      ),
                                      label:
                                          DesktopRoamingStyle.freeScreen.label,
                                      selected: data.desktopPetPreferences
                                              .roamingStyle ==
                                          DesktopRoamingStyle.freeScreen,
                                      onTap: () => data
                                          .onUpdateDesktopPetPreferences
                                          ?.call(
                                            data.desktopPetPreferences.copyWith(
                                              roamingStyle: DesktopRoamingStyle
                                                  .freeScreen,
                                            ),
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: SettingsPresetChip(
                                      key: const ValueKey(
                                        'desktop_roam_style_dock',
                                      ),
                                      label:
                                          DesktopRoamingStyle.dockStroll.label,
                                      selected: data.desktopPetPreferences
                                              .roamingStyle ==
                                          DesktopRoamingStyle.dockStroll,
                                      onTap: () => data
                                          .onUpdateDesktopPetPreferences
                                          ?.call(
                                            data.desktopPetPreferences.copyWith(
                                              roamingStyle: DesktopRoamingStyle
                                                  .dockStroll,
                                            ),
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SettingsDivider(),
                          SettingsSwitchRow(
                            key: const ValueKey(
                              'switch_desktop_pet_follow_cursor',
                            ),
                            title: '目光追随全局鼠标',
                            subtitle: '专注写代码或浏览网页时，釉丸的双眼也会轻轻追随你的光标',
                            value: data.desktopPetPreferences.followCursor,
                            activeColor: DirectionATokens.warmAmber,
                            onChanged:
                                data.onUpdateDesktopPetPreferences == null
                                    ? null
                                    : (v) => data.onUpdateDesktopPetPreferences
                                        ?.call(
                                          data.desktopPetPreferences.copyWith(
                                            followCursor: v,
                                          ),
                                        ),
                          ),
                          const SettingsDivider(),
                          SettingsSwitchRow(
                            key: const ValueKey('switch_desktop_close_to_pet'),
                            title: data.desktopCoexistenceSupported
                                ? '关闭控制台时保留桌面宠物'
                                : '关闭工作台时化为桌宠',
                            subtitle: data.desktopCoexistenceSupported
                                ? '点击控制台红色关闭按钮时，保持釉丸在桌面陪伴'
                                : '点击窗口红色关闭按钮时，自动放出釉丸到桌面陪伴',
                            value:
                                data.desktopPetPreferences.closeWorkbenchToPet,
                            activeColor: DirectionATokens.warmAmber,
                            onChanged:
                                data.onUpdateDesktopPetPreferences == null
                                    ? null
                                    : (v) => data.onUpdateDesktopPetPreferences
                                        ?.call(
                                          data.desktopPetPreferences.copyWith(
                                            closeWorkbenchToPet: v,
                                          ),
                                        ),
                          ),
                          const SettingsDivider(),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Expanded(
                                      child: Text(
                                        '桌宠体型大小',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w500,
                                          color: DirectionATokens.graphiteInk,
                                        ),
                                      ),
                                    ),
                                    if (data.onTeleportDesktopPet != null)
                                      TextButton(
                                        key: const ValueKey(
                                          'desktop_pet_summon_home',
                                        ),
                                        onPressed: () =>
                                            data.onTeleportDesktopPet?.call(
                                              'bottom_right',
                                            ),
                                        style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          minimumSize: Size.zero,
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        child: const Text(
                                          '归位右下角',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: DirectionATokens.warmAmber,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    for (final preset
                                        in DesktopPetScalePreset.values) ...[
                                      Expanded(
                                        child: SettingsPresetChip(
                                          key: ValueKey(
                                            'desktop_pet_scale_${preset.name}',
                                          ),
                                          label: preset.label,
                                          selected: data.desktopPetPreferences
                                                  .scalePreset ==
                                              preset,
                                          onTap: () => data
                                              .onUpdateDesktopPetPreferences
                                              ?.call(
                                                data.desktopPetPreferences
                                                    .copyWith(
                                                  petScale: preset.scale,
                                                ),
                                              ),
                                        ),
                                      ),
                                      if (preset !=
                                          DesktopPetScalePreset.values.last)
                                        const SizedBox(width: 8),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ] else if (isIosPlatform) ...[
                          SettingsSwitchRow(
                            key: const ValueKey('switch_ios_live_activity'),
                            title: '灵动岛与小组件',
                            subtitle: '锁屏展示宠物伴工态与待拍板提醒',
                            value: data.iosLiveActivityEnabled,
                            onChanged: data.onToggleIosLiveActivity,
                          ),
                          const SettingsDivider(),
                          SettingsNavRow(
                            key: const ValueKey('settings_xiaomi_band_entry'),
                            title: '小米手环',
                            trailingText: _bandSummary(data.capabilities),
                            trailingColor:
                                data.capabilities.bandConnectionStatus ==
                                        'connected'
                                    ? DirectionATokens.warmAmber
                                    : null,
                            dotColor: data.capabilities.bandConnectionStatus ==
                                    'connected'
                                ? DirectionATokens.warmAmber
                                : null,
                            onTap: () => _pushSubpage(
                              XiaomiBandSettingsPage(
                                dataListenable: _viewDataNotifier,
                              ),
                            ),
                          ),
                          const SettingsDivider(),
                          SettingsNavRow(
                            key: const ValueKey('settings_mac_bridge_entry'),
                            title: 'Mac 协同',
                            trailingText: macSummary.text,
                            trailingColor: macSummary.textColor,
                            dotColor: macSummary.dotColor,
                            onTap: () => _pushSubpage(
                              MacBridgeSettingsPage(
                                dataListenable: _viewDataNotifier,
                              ),
                            ),
                          ),
                          const SettingsDivider(),
                          _buildAiModelNavRow(data),
                        ] else ...[
                          SettingsNavRow(
                            key: const ValueKey('settings_rear_screen_entry'),
                            title: '小米妙享背屏',
                            trailingText:
                                _rearScreenSummary(data.snapshot.calibration),
                            onTap: () => _pushSubpage(
                              RearScreenSettingsPage(
                                dataListenable: _viewDataNotifier,
                              ),
                            ),
                          ),
                          const SettingsDivider(),
                          SettingsNavRow(
                            key: const ValueKey('settings_xiaomi_band_entry'),
                            title: '小米手环',
                            trailingText: _bandSummary(data.capabilities),
                            trailingColor:
                                data.capabilities.bandConnectionStatus ==
                                        'connected'
                                    ? DirectionATokens.warmAmber
                                    : null,
                            dotColor: data.capabilities.bandConnectionStatus ==
                                    'connected'
                                ? DirectionATokens.warmAmber
                                : null,
                            onTap: () => _pushSubpage(
                              XiaomiBandSettingsPage(
                                dataListenable: _viewDataNotifier,
                              ),
                            ),
                          ),
                          const SettingsDivider(),
                          SettingsNavRow(
                            key: const ValueKey('settings_mac_bridge_entry'),
                            title: 'Mac 协同',
                            trailingText: macSummary.text,
                            trailingColor: macSummary.textColor,
                            dotColor: macSummary.dotColor,
                            onTap: () => _pushSubpage(
                              MacBridgeSettingsPage(
                                dataListenable: _viewDataNotifier,
                              ),
                            ),
                          ),
                          const SettingsDivider(),
                          _buildAiModelNavRow(data),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),
                  // 分组 3 · 通知与数据
                  const SettingsGroupHeader('通知与数据'),
                  const SizedBox(height: 8),
                  SettingsCard(
                    child: Column(
                      children: [
                        SettingsNavRow(
                          key: const ValueKey('settings_notifications_entry'),
                          title: '通知与提醒',
                          trailingText: _notificationSummary(data),
                          trailingColor: needsNotificationPermission
                              ? DirectionATokens.warmAmber
                              : null,
                          onTap: () => _pushSubpage(
                            NotificationSettingsPage(
                              dataListenable: _viewDataNotifier,
                            ),
                          ),
                        ),
                        if (data.onExportBackupJson != null ||
                            data.onRestoreBackupJson != null) ...[
                          const SettingsDivider(),
                          SettingsNavRow(
                            key: const ValueKey('settings_backup_restore_tile'),
                            title: '存档备份与恢复',
                            onTap: () => _showBackupRestoreDialog(data),
                          ),
                        ],
                        const SettingsDivider(),
                        SettingsNavRow(
                          key: const ValueKey('settings_about_update_entry'),
                          title: '关于与检查更新',
                          trailingText: data.latestUpdateResult?.hasUpdate == true
                              ? '发现新版本 v${data.latestUpdateResult!.latestVersion}'
                              : 'v${AppReleaseInfo.currentVersion}',
                          trailingColor: data.latestUpdateResult?.hasUpdate == true
                              ? DirectionATokens.warmAmber
                              : null,
                          dotColor: data.latestUpdateResult?.hasUpdate == true
                              ? DirectionATokens.warmAmber
                              : null,
                          onTap: () => _pushSubpage(
                            AboutUpdatePage(
                              dataListenable: _viewDataNotifier,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),
                  // 底部低视觉权重入口：诊断与演练（收纳 Rive 引擎状态、URI 与本地演练工具）
                  Center(
                    child: TextButton(
                      key: const ValueKey('settings_diagnostics_entry'),
                      onPressed: () => _pushSubpage(
                        DiagnosticsLabPage(dataListenable: _viewDataNotifier),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: DirectionATokens.mutedStone,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '诊断与演练',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          SizedBox(width: 2),
                          Icon(Icons.chevron_right_rounded, size: 15),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        return SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              Expanded(child: scrollBody),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final nestedNavigator = PopScope(
      canPop: !(widget.isActive && _inSubpage),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.isActive && _inSubpage) {
          _nestedNavKey.currentState?.maybePop();
        }
      },
      child: Navigator(
        key: _nestedNavKey,
        observers: [_navObserver],
        onGenerateRoute: (_) => _SettingsCupertinoRoute<void>(
          builder: _buildRootPage,
        ),
      ),
    );

    if (widget.embedded) {
      return nestedNavigator;
    }

    final maxHeight = MediaQuery.of(context).size.height * 0.86;
    return Container(
      height: maxHeight,
      decoration: const BoxDecoration(
        color: DirectionATokens.canvasPorcelain,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: DirectionATokens.subtleLine,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Expanded(child: nestedNavigator),
        ],
      ),
    );
  }
}

// 去掉 CupertinoPageRoute 默认的 0x18000000 灰色遮罩层，避免嵌套 Navigator 在透明瓷白渐变底上染出深灰矩形框
class _SettingsCupertinoRoute<T> extends CupertinoPageRoute<T> {
  _SettingsCupertinoRoute({required super.builder});

  @override
  Color? get barrierColor => null;
}

class _SettingsSubpageObserver extends NavigatorObserver {
  _SettingsSubpageObserver({required this.onDepthChanged});

  final ValueChanged<int> onDepthChanged;
  int _depth = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute) return;
    _depth++;
    onDepthChanged(_depth);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute) return;
    _depth = (_depth - 1).clamp(0, 999);
    onDepthChanged(_depth);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute) return;
    _depth = (_depth - 1).clamp(0, 999);
    onDepthChanged(_depth);
  }
}
