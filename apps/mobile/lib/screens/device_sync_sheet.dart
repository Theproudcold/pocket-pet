import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../protocol/models.dart';
import '../services/haptic_director.dart';
import '../services/mac_bridge_client.dart';
import '../services/native_bridge.dart';
import '../services/notification_models.dart';
import '../services/sound_models.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/pet_rive_contract.dart';
import '../widgets/pet_stage_view.dart';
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
    required this.onToggleMacBridge,
    required this.onExportRearScreen,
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
  final VoidCallback onToggleMacBridge;
  final Future<RearScreenExportResult> Function(
    RearScreenCalibration calibration, {
    required bool preferShizuku,
  }) onExportRearScreen;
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
        onToggleMacBridge: widget.onToggleMacBridge,
        onExportRearScreen: widget.onExportRearScreen,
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
      CupertinoPageRoute<void>(builder: (_) => page),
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

  Widget _buildRootPage(BuildContext rootContext) {
    return ValueListenableBuilder<SettingsViewData>(
      valueListenable: _viewDataNotifier,
      builder: (context, data, _) {
        final bottomInset = MediaQuery.paddingOf(context).bottom;
        final isIosPlatform = data.capabilities.platform == 'ios' ||
            data.capabilities.iosLiveActivitySupported;
        final permission = data.notificationPermission;
        final needsNotificationPermission =
            permission == NotificationPermissionStatus.denied ||
                permission == NotificationPermissionStatus.notDetermined;
        final macSummary = _macBridgeSummary(data);

        final header = Padding(
          padding: EdgeInsets.fromLTRB(22, widget.embedded ? 14 : 18, 22, 12),
          child: Text(
            widget.embedded ? '设置' : '设备联动与校准',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontSize: widget.embedded ? 24 : 21,
                ),
          ),
        );

        final scrollBody = SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            4,
            20,
            widget.embedded ? 108 + bottomInset : 28 + bottomInset,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (needsNotificationPermission) ...[
                SettingsNotificationBanner(
                  key: const ValueKey('settings_notification_banner'),
                  permission: permission,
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
                      onChanged: (v) => data.onToggleSilentSubtitle?.call(v),
                    ),
                    const SettingsDivider(),
                    SettingsSwitchRow(
                      key: const ValueKey('switch_haptics_enabled'),
                      title: '触觉反馈',
                      subtitle: '抚摸、连击与高危确认时提供线性马达震感',
                      value: data.hapticsEnabled,
                      onChanged: (v) {
                        data.onToggleHaptics(v);
                        if (v) {
                          HapticDirector.instance.play(PetHapticPattern.petTap);
                        }
                      },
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
                        SoundSettingsPage(dataListenable: _viewDataNotifier),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),
              // 分组 2 · 设备与协同（按平台自动裁剪，只显示当前平台相关延伸）
              const SettingsGroupHeader('设备与协同'),
              const SizedBox(height: 8),
              SettingsCard(
                child: Column(
                  children: [
                    if (isIosPlatform)
                      SettingsSwitchRow(
                        key: const ValueKey('switch_ios_live_activity'),
                        title: '灵动岛与小组件',
                        subtitle: '锁屏展示宠物伴工态与待拍板提醒',
                        value: data.iosLiveActivityEnabled,
                        onChanged: data.onToggleIosLiveActivity,
                      )
                    else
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
                          data.capabilities.bandConnectionStatus == 'connected'
                              ? DirectionATokens.warmAmber
                              : null,
                      dotColor:
                          data.capabilities.bandConnectionStatus == 'connected'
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
        onGenerateRoute: (_) => CupertinoPageRoute<void>(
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
