import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../protocol/models.dart';
import '../services/app_update_service.dart';
import '../services/desktop_pet_controller.dart';
import '../services/haptic_director.dart';
import '../services/mac_bridge_client.dart';
import '../services/native_bridge.dart';
import '../services/notification_models.dart';
import '../services/stt/stt_config.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/quick_setup_sheet.dart';
import 'settings/about_update_page.dart';
import 'settings/ai_model_settings_page.dart';
import 'settings/diagnostics_lab_page.dart';
import 'settings/mac_bridge_settings_page.dart';
import 'settings/notification_settings_page.dart';
import 'settings/rear_screen_settings_page.dart';
import 'settings/settings_dialogs.dart';
import 'settings/settings_widgets.dart';
import 'settings/sound_settings_page.dart';
import 'settings/stt_settings_page.dart';
import 'settings/xiaomi_band_settings_page.dart';

// 精简设置页（方向 A · 温润极简）
// 一级页仅保留 3 组高频项：宠物与互动 / 设备与协同 / 通知与数据，加底部低权重「诊断与演练」入口；
// 低频配置与硬件校准通过嵌套右滑子页按需展开，不遮挡全局轻语胶囊与成就横幅。
class DeviceSyncSheet extends StatefulWidget {
  const DeviceSyncSheet({
    super.key,
    required this.viewData,
    this.embedded = false,
    this.onSubpageActiveChanged,
  });

  final SettingsViewData viewData;
  final bool embedded;
  final ValueChanged<bool>? onSubpageActiveChanged;

  @override
  State<DeviceSyncSheet> createState() => _DeviceSyncSheetState();
}

class _DeviceSyncSheetState extends State<DeviceSyncSheet> {
  final GlobalKey<NavigatorState> _nestedNavKey = GlobalKey<NavigatorState>();
  late final ValueNotifier<SettingsViewData> _viewDataNotifier;
  late final _SettingsSubpageObserver _navObserver;
  bool _inSubpage = false;

  @override
  void initState() {
    super.initState();
    _viewDataNotifier = ValueNotifier<SettingsViewData>(widget.viewData);
    _navObserver = _SettingsSubpageObserver(
      onDepthChanged: _handleSubpageDepthChanged,
    );
  }

  @override
  void didUpdateWidget(covariant DeviceSyncSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    _viewDataNotifier.value = widget.viewData;
    // 切离设置 Tab 时自动收起二级子页，确保下次回到设置始终呈现干净一级页
    if (oldWidget.viewData.isActive &&
        !widget.viewData.isActive &&
        _inSubpage) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.viewData.isActive) return;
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

  String _rearScreenSummary(RearScreenCalibration cal) {
    final model = cal.preset == 'mi17promax' ? '17 Pro Max' : '17 Pro';
    return '$model · ${cal.styleMode.label}';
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

  ({String text, Color? dotColor, Color? textColor}) _sttSummary(
    SettingsViewData data,
  ) {
    final cfg = data.sttConfig;
    final label = cfg.summaryLabel(localModelReady: data.sttModelStatus.ready);
    final active =
        (cfg.mode == SttMode.localSherpa && data.sttModelStatus.ready) ||
            (cfg.mode == SttMode.customOpenAi && cfg.hasValidCustomCredentials);
    return (
      text: label,
      dotColor: active ? DirectionATokens.warmAmber : null,
      textColor: active ? DirectionATokens.warmAmber : null,
    );
  }

  Widget _buildSttNavRow(SettingsViewData data) {
    final summary = _sttSummary(data);
    return SettingsNavRow(
      key: const ValueKey('settings_stt_entry'),
      title: '语音识别',
      subtitle: '内置离线 SenseVoice 模型或自定义 OpenAI 兼容语音转文字',
      trailingText: summary.text,
      trailingColor: summary.textColor,
      dotColor: summary.dotColor,
      onTap: () => _pushSubpage(
        SttSettingsPage(dataListenable: _viewDataNotifier),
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
                          const SettingsDivider(),
                          _buildSttNavRow(data),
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
                          onTap: () {
                            final onRename = data.onRenamePet;
                            if (onRename == null) return;
                            showPetRenameDialog(
                              context,
                              currentName: data.snapshot.pet.name,
                              onRename: onRename,
                            );
                          },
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
                          const SettingsDivider(),
                          _buildSttNavRow(data),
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
                          const SettingsDivider(),
                          _buildSttNavRow(data),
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
                            onTap: () => showPetBackupRestoreDialog(
                              context,
                              onExportBackupJson: data.onExportBackupJson,
                              onRestoreBackupJson: data.onRestoreBackupJson,
                            ),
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
      canPop: !(widget.viewData.isActive && _inSubpage),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.viewData.isActive && _inSubpage) {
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
