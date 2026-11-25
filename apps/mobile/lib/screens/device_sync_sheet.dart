import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../services/haptic_director.dart';
import '../services/mac_bridge_client.dart';
import '../services/native_bridge.dart';
import '../services/notification_models.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/frosted_surface.dart';
import '../widgets/pet_stage_view.dart';

// 设置与设备联动中心（支持嵌入「设置」一级 Tab 页或作为抽屉弹出）
// 分组：硬件延伸 / Mac 协同与语音 AI / 通知与提醒 / 体验与宠物档案 / 本地演练（默认折叠）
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
    required this.onToggleMacBridge,
    required this.onExportRearScreen,
    this.macBridgeConfig,
    this.macBridgeConnectionState = MacBridgeConnectionState.disconnected,
    this.macBridgeError,
    this.onSaveMacBridgeConfig,
    this.onProbeMacBridge,
    this.onDisconnectMacBridge,
    this.onSwitchSttProvider,
    this.onRequestNotificationPermission,
    this.onSendTestNotification,
    this.onToggleSilentSubtitle,
    this.onRenamePet,
    this.onPetTap,
    this.petFxTrigger,
    this.onFastForwardHours,
    this.onInjectDemoDecision,
    this.embedded = false,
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
  final Future<void> Function()? onDisconnectMacBridge;
  final ValueChanged<String>? onSwitchSttProvider;
  final Future<void> Function()? onRequestNotificationPermission;
  final Future<bool> Function()? onSendTestNotification;
  final ValueChanged<bool>? onToggleSilentSubtitle;
  final ValueChanged<String>? onRenamePet;
  final VoidCallback? onPetTap;
  final PetFxTrigger? petFxTrigger;
  final ValueChanged<int>? onFastForwardHours;
  final ValueChanged<String>? onInjectDemoDecision;
  final bool embedded;

  @override
  State<DeviceSyncSheet> createState() => _DeviceSyncSheetState();
}

class _DeviceSyncSheetState extends State<DeviceSyncSheet> {
  late RearScreenCalibration _cal;
  late bool _iosLiveActivity;
  late bool _haptics;
  late bool _macConnected;
  late bool _silentSubtitle;
  bool _exporting = false;
  bool _devToolsExpanded = false;
  RearScreenExportResult? _lastExport;

  @override
  void initState() {
    super.initState();
    _cal = widget.snapshot.calibration;
    _iosLiveActivity = widget.iosLiveActivityEnabled;
    _haptics = widget.hapticsEnabled;
    _macConnected = widget.snapshot.agentBridge.connected;
    _silentSubtitle = widget.snapshot.voice.silentSubtitleOnly;
  }

  @override
  void didUpdateWidget(covariant DeviceSyncSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.snapshot.calibration != widget.snapshot.calibration) {
      _cal = widget.snapshot.calibration;
    }
    if (oldWidget.iosLiveActivityEnabled != widget.iosLiveActivityEnabled) {
      _iosLiveActivity = widget.iosLiveActivityEnabled;
    }
    if (oldWidget.hapticsEnabled != widget.hapticsEnabled) {
      _haptics = widget.hapticsEnabled;
    }
    if (oldWidget.snapshot.agentBridge.connected !=
        widget.snapshot.agentBridge.connected) {
      _macConnected = widget.snapshot.agentBridge.connected;
    }
    if (oldWidget.snapshot.voice.silentSubtitleOnly !=
        widget.snapshot.voice.silentSubtitleOnly) {
      _silentSubtitle = widget.snapshot.voice.silentSubtitleOnly;
    }
  }

  Future<void> _showRenameDialog() async {
    final onRename = widget.onRenamePet;
    if (onRename == null) return;
    final controller = TextEditingController(text: widget.snapshot.pet.name);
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
                borderSide: const BorderSide(color: DirectionATokens.subtleLine),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: DirectionATokens.subtleLine),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: DirectionATokens.graphiteInk),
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

  Future<void> _showMacPairingDialog() async {
    final onSave = widget.onSaveMacBridgeConfig;
    if (onSave == null) return;
    final current = widget.macBridgeConfig;
    final pairCtrl = TextEditingController();
    final urlCtrl = TextEditingController(text: current?.baseUrl ?? '');
    final tsCtrl = TextEditingController(text: current?.tailscaleUrl ?? '');
    final tokenCtrl = TextEditingController(text: current?.bearerToken ?? '');
    String? probeFeedback;
    bool probing = false;

    final saved = await showDialog<MacBridgeConfig>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            void applyPairingCode(String raw) {
              final parsed = MacBridgeConfig.tryParsePairingInput(raw);
              if (parsed == null) {
                setDialogState(() {
                  probeFeedback = '未识别配对码，请粘贴 pocketpet://pair?... 或 JSON';
                });
                return;
              }
              urlCtrl.text = parsed.baseUrl;
              tsCtrl.text = parsed.tailscaleUrl ?? '';
              tokenCtrl.text = parsed.bearerToken;
              setDialogState(() {
                probeFeedback = '已解析 Mac 配对信息，点击「保存并连线」即可建立连接';
              });
            }

            MacBridgeConfig buildDraft() => MacBridgeConfig(
                  baseUrl: urlCtrl.text.trim(),
                  tailscaleUrl: tsCtrl.text.trim().isEmpty
                      ? null
                      : tsCtrl.text.trim(),
                  bearerToken: tokenCtrl.text.trim(),
                  bridgeId: current?.bridgeId,
                  sttProvider: current?.sttProvider ?? 'cloud',
                  enabled: true,
                );

            return AlertDialog(
              backgroundColor: DirectionATokens.canvasPorcelain,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              title: const Text(
                '配对 Mac 协同桥接',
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
                      '在 Mac 终端运行 pnpm dev:bridge 后，粘贴配对链接即可自动填充局域网与 Tailscale 私网凭据。',
                      style: TextStyle(
                        fontSize: 12,
                        color: DirectionATokens.mutedStone,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const ValueKey('mac_pair_code_input'),
                      controller: pairCtrl,
                      decoration: InputDecoration(
                        hintText: '粘贴 pocketpet://pair?... 或配对 JSON',
                        hintStyle: const TextStyle(fontSize: 12),
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        suffixIcon: TextButton(
                          onPressed: () => applyPairingCode(pairCtrl.text),
                          child: const Text(
                            '解析',
                            style: TextStyle(
                              fontSize: 12,
                              color: DirectionATokens.warmAmber,
                            ),
                          ),
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: DirectionATokens.subtleLine,
                          ),
                        ),
                      ),
                      onSubmitted: applyPairingCode,
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const ValueKey('mac_base_url_input'),
                      controller: urlCtrl,
                      decoration: InputDecoration(
                        labelText: '局域网地址 (LAN URL)',
                        hintText: 'http://192.168.1.x:18765',
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: tsCtrl,
                      decoration: InputDecoration(
                        labelText: 'Tailscale 备用地址（可选）',
                        hintText: 'http://100.x.x.x:18765',
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const ValueKey('mac_token_input'),
                      controller: tokenCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: 'Bearer Token',
                        hintText: 'pp_...',
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                    if (probeFeedback != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: DirectionATokens.warmAmberSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          probeFeedback!,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: DirectionATokens.graphiteInk,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                if (current != null &&
                    current.isConfigured &&
                    widget.onDisconnectMacBridge != null)
                  TextButton(
                    onPressed: () async {
                      Navigator.of(dialogContext).pop();
                      await widget.onDisconnectMacBridge?.call();
                    },
                    child: const Text(
                      '解除配对',
                      style: TextStyle(color: DirectionATokens.dangerCrimson),
                    ),
                  ),
                if (widget.onProbeMacBridge != null)
                  TextButton(
                    onPressed: probing
                        ? null
                        : () async {
                            setDialogState(() {
                              probing = true;
                              probeFeedback = '正在检测 Mac 桥接连通性…';
                            });
                            final res = await widget.onProbeMacBridge!(
                              buildDraft(),
                            );
                            setDialogState(() {
                              probing = false;
                              probeFeedback = res.message;
                            });
                          },
                    child: const Text(
                      '测试连通',
                      style: TextStyle(color: DirectionATokens.charcoalSub),
                    ),
                  ),
                FilledButton(
                  key: const ValueKey('mac_pair_save_button'),
                  onPressed: () {
                    final draft = buildDraft();
                    if (!draft.isConfigured) {
                      setDialogState(() {
                        probeFeedback = '请先填写局域网地址与 Bearer Token';
                      });
                      return;
                    }
                    Navigator.of(dialogContext).pop(draft);
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: DirectionATokens.graphiteInk,
                    shape: const StadiumBorder(),
                  ),
                  child: const Text('保存并连线'),
                ),
              ],
            );
          },
        );
      },
    );

    pairCtrl.dispose();
    urlCtrl.dispose();
    tsCtrl.dispose();
    tokenCtrl.dispose();
    if (saved != null) {
      await onSave(saved);
    }
  }

  Future<void> _triggerExport({required bool preferShizuku}) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    final res = await widget.onExportRearScreen(
      _cal,
      preferShizuku: preferShizuku,
    );
    if (!mounted) return;
    setState(() {
      _exporting = false;
      _lastExport = res;
    });
    HapticDirector.instance.play(
      res.success ? PetHapticPattern.careClean : PetHapticPattern.decisionDeny,
    );
  }

  void _applyCalibration(RearScreenCalibration next) {
    setState(() => _cal = next);
    widget.onUpdateCalibration(next);
  }

  String _clockNow() {
    final now = DateTime.now();
    return '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }

  void _updateNotificationPrefs(NotificationPreferences next) {
    widget.onUpdateNotificationPreferences(next);
  }

  String _scheduleSummaryText() {
    final scheduled = widget.scheduledNotifications;
    if (scheduled.isEmpty) return '当前状态饱满，暂无待发提醒';
    final next = scheduled.reduce(
      (a, b) => a.triggerAtMs <= b.triggerAtMs ? a : b,
    );
    final time = DateTime.fromMillisecondsSinceEpoch(next.triggerAtMs);
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    final label = switch (next.channel) {
      NotificationChannelKind.decisions => '待拍板决策',
      NotificationChannelKind.activity => '挂机日程',
      NotificationChannelKind.care => '温和照料',
    };
    return '已预约 ${scheduled.length} 条 · 下次：$label $hh:$mm';
  }

  Widget _buildNotificationGroup() {
    final prefs = widget.notificationPreferences;
    final permission = widget.notificationPermission;
    final granted = permission == NotificationPermissionStatus.granted;
    final unsupported =
        permission == NotificationPermissionStatus.unsupported;
    final statusLabel = switch (permission) {
      NotificationPermissionStatus.granted => '已开启权限',
      NotificationPermissionStatus.denied ||
      NotificationPermissionStatus.notDetermined =>
        '未授权',
      NotificationPermissionStatus.unsupported => 'Web 预览',
    };
    final statusColor =
        granted ? DirectionATokens.warmAmber : DirectionATokens.mutedStone;

    final needsPermission = !granted && !unsupported;
    final actionLabel =
        permission == NotificationPermissionStatus.denied ? '去系统设置' : '申请权限';

    return FrostedSurface(
      borderRadius: 22,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      opacity: 0.92,
      child: Column(
        children: [
          if (needsPermission)
            Container(
              key: const ValueKey('notification_permission_banner'),
              margin: const EdgeInsets.only(top: 6, bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: DirectionATokens.warmAmberSoft,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '尚未开启系统通知权限',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.graphiteInk,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          '开启后才能在锁屏与通知栏收到提醒',
                          style: TextStyle(
                            fontSize: 11,
                            color: DirectionATokens.charcoalSub,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  GestureDetector(
                    key: const ValueKey('button_request_notification_permission'),
                    onTap: () =>
                        widget.onRequestNotificationPermission?.call(),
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
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 2),
              child: Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: statusColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '系统通知 · $statusLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: statusColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          SwitchListTile.adaptive(
            key: const ValueKey('switch_notifications_enabled'),
            contentPadding: EdgeInsets.zero,
            activeTrackColor: DirectionATokens.warmAmber,
            title: const Text(
              '开启通知提醒',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
            ),
            subtitle: const Text(
              '只在决策到达、日程完成与照料偏低时轻声提醒',
              style: TextStyle(fontSize: 11.5),
            ),
            value: prefs.enabled,
            onChanged: (v) => _updateNotificationPrefs(
              prefs.copyWith(enabled: v),
            ),
          ),
          if (prefs.enabled) ...[
            const Divider(color: DirectionATokens.subtleLine, height: 8),
            _NotificationToggleTile(
              tileKey: const ValueKey('switch_decision_alerts'),
              title: '待拍板决策提醒',
              subtitle: '新待办即时提醒，高危仍需主屏长按确认',
              value: prefs.decisionAlertsEnabled,
              onChanged: (v) => _updateNotificationPrefs(
                prefs.copyWith(decisionAlertsEnabled: v),
              ),
            ),
            _NotificationToggleTile(
              tileKey: const ValueKey('switch_activity_alerts'),
              title: '挂机日程完成提醒',
              subtitle: '打工、学习、出游结束时通知',
              value: prefs.activityAlertsEnabled,
              onChanged: (v) => _updateNotificationPrefs(
                prefs.copyWith(activityAlertsEnabled: v),
              ),
            ),
            _NotificationToggleTile(
              tileKey: const ValueKey('switch_care_alerts'),
              title: '温和照料关怀提醒',
              subtitle: '饱食或清洁偏低时轻声提醒，不频繁打扰',
              value: prefs.careAlertsEnabled,
              onChanged: (v) => _updateNotificationPrefs(
                prefs.copyWith(careAlertsEnabled: v),
              ),
            ),
            _NotificationToggleTile(
              tileKey: const ValueKey('switch_quiet_hours'),
              title: '夜间免打扰（23:00 – 08:00）',
              subtitle: '免打扰期间顺延关怀与日程提醒',
              value: prefs.quietHoursEnabled,
              onChanged: (v) => _updateNotificationPrefs(
                prefs.copyWith(quietHoursEnabled: v),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: DirectionATokens.warmMist.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  _scheduleSummaryText(),
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: DirectionATokens.mutedStone,
                    height: 1.4,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  key: const ValueKey('button_test_notification'),
                  onPressed: () => widget.onSendTestNotification?.call(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: DirectionATokens.charcoalSub,
                    side: const BorderSide(color: DirectionATokens.subtleLine),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    minimumSize: const Size(0, 42),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    needsPermission ? '授权并发送测试通知' : '发送测试通知',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final header = Padding(
      padding: EdgeInsets.fromLTRB(22, widget.embedded ? 14 : 18, 22, 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              widget.embedded ? '设置' : '设备联动与校准',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontSize: widget.embedded ? 24 : 21,
                  ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '${_cal.canvasWidth} × ${_cal.canvasHeight}',
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              color: DirectionATokens.mutedStone,
            ),
          ),
        ],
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
                  const _SettingsGroupHeader('硬件延伸 · 背屏与灵动岛'),
                  const SizedBox(height: 8),
                  // 1:1 比例小米 17 Pro 妙享背屏实时微缩预览
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(34),
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF323130), Color(0xFF171615), Color(0xFF0A0A0A)],
                      ),
                      boxShadow: DirectionATokens.softCardShadow,
                    ),
                    child: AspectRatio(
                      aspectRatio: _cal.canvasWidth / _cal.canvasHeight,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(28),
                        child: ColoredBox(
                          color: Colors.black,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final w = constraints.maxWidth;
                              final h = constraints.maxHeight;
                              final cutoutW = w * (_cal.cutoutWidth / _cal.canvasWidth);
                              final safeLeft =
                                  (cutoutW + _cal.offsetX * 0.6).clamp(cutoutW * 0.85, w * 0.52);
                              final availableRightW = math.max(80.0, w - safeLeft - 12);
                              final petSize = math.min(h * 0.72, availableRightW * 0.56);
                              return Stack(
                                children: [
                                  // 左侧双摄哑光隐形示意
                                  Positioned(
                                    left: cutoutW * 0.17,
                                    top: h * 0.12,
                                    child: _MiniLens(size: h * 0.32),
                                  ),
                                  Positioned(
                                    left: cutoutW * 0.17,
                                    bottom: h * 0.12,
                                    child: _MiniLens(size: h * 0.32),
                                  ),
                                  // 右侧安全区实时宠物与时钟
                                  Positioned(
                                    left: safeLeft,
                                    top: _cal.offsetY * 0.6,
                                    right: 12,
                                    bottom: 8,
                                    child: Row(
                                      children: [
                                        PetStageView(
                                          expression: widget.snapshot.expression,
                                          stage: widget.snapshot.pet.stage,
                                          evolutionPath:
                                              widget.snapshot.pet.evolutionPath,
                                          ascensionTier:
                                              widget.snapshot.pet.ascensionTier,
                                          accessories:
                                              widget.snapshot.pet.accessories,
                                          fxTrigger: widget.petFxTrigger,
                                          isDarkCanvas: true,
                                          size: petSize,
                                          onTap: () => widget.onPetTap?.call(),
                                        ),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.end,
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              FittedBox(
                                                fit: BoxFit.scaleDown,
                                                alignment:
                                                    Alignment.centerRight,
                                                child: Text(
                                                  _clockNow(),
                                                  maxLines: 1,
                                                  softWrap: false,
                                                  style: TextStyle(
                                                    color:
                                                        const Color(0xFFF5F3EF),
                                                    fontSize: (h * 0.22)
                                                        .clamp(22.0, 56.0),
                                                    fontWeight: FontWeight.w300,
                                                    letterSpacing: -1.5,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                widget.snapshot.pet.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: Color(0xFF8B857E),
                                                  fontSize: 11,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),
                  FrostedSurface(
                    borderRadius: 22,
                    padding: const EdgeInsets.all(16),
                    opacity: 0.92,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '小米 17 Pro 妙享背屏校准',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.graphiteInk,
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          '机型、偏移微调与 AOD 开关调整后自动实时同步至背屏',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: _PresetChip(
                                label: '17 Pro (904×572)',
                                selected: _cal.preset == 'mi17pro',
                                onTap: () => _applyCalibration(
                                  RearScreenCalibration.mi17Pro,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _PresetChip(
                                label: '17 Pro Max (976×596)',
                                selected: _cal.preset == 'mi17promax',
                                onTap: () => _applyCalibration(
                                  const RearScreenCalibration(
                                    preset: 'mi17promax',
                                    canvasWidth: 976,
                                    canvasHeight: 596,
                                    cutoutWidth: 296,
                                    cornerRadius: 96,
                                    offsetX: 0,
                                    offsetY: 0,
                                    aodEnabled: true,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        _OffsetSlider(
                          label: '水平避让微调 (offsetX)',
                          value: _cal.offsetX,
                          onChanged: (v) => _applyCalibration(
                            RearScreenCalibration(
                              preset: _cal.preset,
                              canvasWidth: _cal.canvasWidth,
                              canvasHeight: _cal.canvasHeight,
                              cutoutWidth: _cal.cutoutWidth,
                              cornerRadius: _cal.cornerRadius,
                              offsetX: v,
                              offsetY: _cal.offsetY,
                              aodEnabled: _cal.aodEnabled,
                            ),
                          ),
                        ),
                        _OffsetSlider(
                          label: '垂直避让微调 (offsetY)',
                          value: _cal.offsetY,
                          onChanged: (v) => _applyCalibration(
                            RearScreenCalibration(
                              preset: _cal.preset,
                              canvasWidth: _cal.canvasWidth,
                              canvasHeight: _cal.canvasHeight,
                              cutoutWidth: _cal.cutoutWidth,
                              cornerRadius: _cal.cornerRadius,
                              offsetX: _cal.offsetX,
                              offsetY: v,
                              aodEnabled: _cal.aodEnabled,
                            ),
                          ),
                        ),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          activeTrackColor: DirectionATokens.graphiteInk,
                          title: const Text(
                            'AOD 息屏低亮线稿与 ±6px 防烧屏',
                            style: TextStyle(fontSize: 13.5),
                          ),
                          value: _cal.aodEnabled,
                          onChanged: (enabled) => _applyCalibration(
                            RearScreenCalibration(
                              preset: _cal.preset,
                              canvasWidth: _cal.canvasWidth,
                              canvasHeight: _cal.canvasHeight,
                              cutoutWidth: _cal.cutoutWidth,
                              cornerRadius: _cal.cornerRadius,
                              offsetX: _cal.offsetX,
                              offsetY: _cal.offsetY,
                              aodEnabled: enabled,
                            ),
                          ),
                        ),
                        const Divider(color: DirectionATokens.subtleLine, height: 16),
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                '供数通道',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: DirectionATokens.charcoalSub,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              widget.capabilities.hasShizukuInstalled
                                  ? 'Shizuku 已安装'
                                  : '免 Root 导出就绪',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: DirectionATokens.warmAmber,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          widget.capabilities.providerAuthority,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: _exporting
                                    ? null
                                    : () => _triggerExport(preferShizuku: false),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: DirectionATokens.graphiteInk,
                                  side: const BorderSide(
                                    color: DirectionATokens.subtleLine,
                                  ),
                                  shape: const StadiumBorder(),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  minimumSize: const Size(0, 42),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    _exporting ? '打包中…' : '导出 MAML 包',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: const TextStyle(fontSize: 12.5),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FilledButton(
                                onPressed: _exporting
                                    ? null
                                    : () => _triggerExport(preferShizuku: true),
                                style: FilledButton.styleFrom(
                                  backgroundColor: DirectionATokens.graphiteInk,
                                  shape: const StadiumBorder(),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  minimumSize: const Size(0, 42),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    widget.capabilities.hasShizukuInstalled
                                        ? 'Shizuku 直写'
                                        : 'Shizuku 检测写入',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: const TextStyle(fontSize: 12.5),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              final ok = await NativeBridge.instance
                                  .openRearScreenSettings();
                              if (!context.mounted) return;
                              if (!ok) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('请在小米 17 Pro 真机使用直达妙享背屏设置'),
                                    duration: Duration(seconds: 2),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.open_in_new_rounded, size: 15),
                            label: const Text(
                              '直达小米妙享背屏设置页',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: DirectionATokens.charcoalSub,
                              side: const BorderSide(
                                color: DirectionATokens.subtleLine,
                              ),
                              shape: const StadiumBorder(),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              minimumSize: const Size(0, 42),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        ),
                        if (_lastExport != null) ...[
                          const SizedBox(height: 10),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: _lastExport!.success
                                  ? DirectionATokens.warmAmberSoft
                                  : DirectionATokens.dangerSoft,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _lastExport!.message,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: DirectionATokens.graphiteInk,
                                    height: 1.45,
                                  ),
                                ),
                                if (_lastExport!.outputPath.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    '输出目录：${_lastExport!.outputPath}',
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11,
                                      color: DirectionATokens.mutedStone,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),
                  FrostedSurface(
                    borderRadius: 22,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    opacity: 0.92,
                    child: SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      activeTrackColor: DirectionATokens.graphiteInk,
                      title: const Text(
                        'iOS 灵动岛与 WidgetKit 伴工同步',
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                      ),
                      subtitle: const Text(
                        '锁屏实时展示宠物伴工态与待拍板徽标',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      value: _iosLiveActivity,
                      onChanged: (v) {
                        setState(() => _iosLiveActivity = v);
                        widget.onToggleIosLiveActivity(v);
                      },
                    ),
                  ),

                  const SizedBox(height: 20),
                  const _SettingsGroupHeader('Mac 协同与语音 AI'),
                  const SizedBox(height: 8),
                  FrostedSurface(
                    borderRadius: 22,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    opacity: 0.92,
                    child: Column(
                      children: [
                        InkWell(
                          key: const ValueKey('mac_bridge_pairing_tile'),
                          borderRadius: BorderRadius.circular(14),
                          onTap: _showMacPairingDialog,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Mac 桥接配对（局域网 / Tailscale）',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w500,
                                          color: DirectionATokens.graphiteInk,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        widget.macBridgeConfig?.isConfigured == true
                                            ? '${widget.macBridgeConnectionState.label} · ${widget.macBridgeConfig!.normalizedBaseUrl}'
                                            : '未配对 · 点击粘贴配对码接入真实 Agent',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: widget.macBridgeConnectionState ==
                                                  MacBridgeConnectionState.connected
                                              ? DirectionATokens.warmAmber
                                              : DirectionATokens.mutedStone,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: DirectionATokens.mutedStone,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (widget.macBridgeError != null &&
                            widget.macBridgeConnectionState ==
                                MacBridgeConnectionState.reconnecting)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                widget.macBridgeError!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: DirectionATokens.warmAmber,
                                ),
                              ),
                            ),
                          ),
                        const Divider(color: DirectionATokens.subtleLine, height: 8),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          activeTrackColor: DirectionATokens.warmAmber,
                          title: const Text(
                            'Mac 协同桥接（伴工连线状态）',
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                          ),
                          subtitle: Text(
                            _macConnected
                                ? '已连线 · 桌边优先 Mac 麦与实时决策同步'
                                : '未连接 · 当前离线独立养宠模式',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          value: _macConnected,
                          onChanged: (_) {
                            setState(() => _macConnected = !_macConnected);
                            widget.onToggleMacBridge();
                          },
                        ),
                        const Divider(color: DirectionATokens.subtleLine, height: 8),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          activeTrackColor: DirectionATokens.graphiteInk,
                          title: const Text(
                            '办公静音仅字幕',
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                          ),
                          subtitle: const Text(
                            '语音互动仅弹出实时字幕，不外放播报',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          value: _silentSubtitle,
                          onChanged: (v) {
                            setState(() => _silentSubtitle = v);
                            widget.onToggleSilentSubtitle?.call(v);
                          },
                        ),
                        const Divider(color: DirectionATokens.subtleLine, height: 8),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '语音转写引擎（可插拔 STT）',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: DirectionATokens.graphiteInk,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: _PresetChip(
                                      label: '云端 Whisper API',
                                      selected:
                                          (widget.macBridgeConfig?.sttProvider ??
                                                  'cloud') ==
                                              'cloud',
                                      onTap: () =>
                                          widget.onSwitchSttProvider?.call('cloud'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _PresetChip(
                                      label: 'Mac 本地 mlx-whisper',
                                      selected:
                                          widget.macBridgeConfig?.sttProvider ==
                                              'mlx_whisper',
                                      onTap: () => widget.onSwitchSttProvider
                                          ?.call('mlx_whisper'),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),
                  const _SettingsGroupHeader('通知与提醒'),
                  const SizedBox(height: 8),
                  _buildNotificationGroup(),

                  const SizedBox(height: 20),
                  const _SettingsGroupHeader('体验与宠物档案'),
                  const SizedBox(height: 8),
                  FrostedSurface(
                    borderRadius: 22,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    opacity: 0.92,
                    child: Column(
                      children: [
                        InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: _showRenameDialog,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                              children: [
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '宠物昵称',
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w500,
                                          color: DirectionATokens.graphiteInk,
                                        ),
                                      ),
                                      SizedBox(height: 2),
                                      Text(
                                        '同步显示在主屏客厅与小米背屏表盘',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: DirectionATokens.mutedStone,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 110),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          widget.snapshot.pet.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: DirectionATokens.graphiteInk,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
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
                        ),
                        const Divider(color: DirectionATokens.subtleLine, height: 8),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          activeTrackColor: DirectionATokens.graphiteInk,
                          title: const Text(
                            '触觉线性马达反馈（分级节奏）',
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                          ),
                          subtitle: const Text(
                            '抚摸轻弹 / 连戳双跳 / 高危蓄力渐强刻度',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          value: _haptics,
                          onChanged: (v) {
                            setState(() => _haptics = v);
                            widget.onToggleHaptics(v);
                          },
                        ),
                        if (_haptics)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () => HapticDirector.instance
                                        .play(PetHapticPattern.petCombo),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: DirectionATokens.charcoalSub,
                                      side: const BorderSide(
                                        color: DirectionATokens.subtleLine,
                                      ),
                                      shape: const StadiumBorder(),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 10,
                                      ),
                                      minimumSize: const Size(0, 40),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: const FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        '试震：连戳撒娇',
                                        maxLines: 1,
                                        softWrap: false,
                                        style: TextStyle(fontSize: 12),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () => HapticDirector.instance
                                        .play(PetHapticPattern.holdConfirm),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: DirectionATokens.charcoalSub,
                                      side: const BorderSide(
                                        color: DirectionATokens.subtleLine,
                                      ),
                                      shape: const StadiumBorder(),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 10,
                                      ),
                                      minimumSize: const Size(0, 40),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: const FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        '试震：高危锁定',
                                        maxLines: 1,
                                        softWrap: false,
                                        style: TextStyle(fontSize: 12),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),

                  if (widget.onFastForwardHours != null ||
                      widget.onInjectDemoDecision != null) ...[
                    const SizedBox(height: 20),
                    FrostedSurface(
                      borderRadius: 22,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      opacity: 0.88,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => setState(
                              () => _devToolsExpanded = !_devToolsExpanded,
                            ),
                            child: Row(
                              children: [
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '本地演练',
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: DirectionATokens.graphiteInk,
                                        ),
                                      ),
                                      SizedBox(height: 2),
                                      Text(
                                        '离线时间快进与模拟 Mac Agent 待拍板推送',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: DirectionATokens.mutedStone,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Icon(
                                  _devToolsExpanded
                                      ? Icons.keyboard_arrow_up_rounded
                                      : Icons.keyboard_arrow_down_rounded,
                                  color: DirectionATokens.mutedStone,
                                ),
                              ],
                            ),
                          ),
                          if (_devToolsExpanded) ...[
                            if (widget.onFastForwardHours != null) ...[
                              const Divider(
                                color: DirectionATokens.subtleLine,
                                height: 22,
                              ),
                              const Text(
                                '离线时间戳快进',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: DirectionATokens.mutedStone,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  for (final hrs in const [4, 12, 48]) ...[
                                    Expanded(
                                      child: OutlinedButton(
                                        onPressed: () =>
                                            widget.onFastForwardHours!(hrs),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor:
                                              DirectionATokens.charcoalSub,
                                          side: const BorderSide(
                                            color: DirectionATokens.subtleLine,
                                          ),
                                          shape: const StadiumBorder(),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 10,
                                          ),
                                          minimumSize: const Size(0, 40),
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            hrs == 48 ? '+48h 虚弱' : '+${hrs}h',
                                            maxLines: 1,
                                            softWrap: false,
                                            style:
                                                const TextStyle(fontSize: 12),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (hrs != 48) const SizedBox(width: 8),
                                  ],
                                ],
                              ),
                            ],
                            if (widget.onInjectDemoDecision != null) ...[
                              const SizedBox(height: 14),
                              const Text(
                                '模拟 Mac Agent 待拍板推送',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: DirectionATokens.mutedStone,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: () =>
                                          widget.onInjectDemoDecision!(
                                        'high_diff',
                                      ),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor:
                                            DirectionATokens.graphiteInk,
                                        side: const BorderSide(
                                          color: DirectionATokens.subtleLine,
                                        ),
                                        shape: const StadiumBorder(),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 10,
                                        ),
                                        minimumSize: const Size(0, 40),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: const FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          '高危 Diff 审批',
                                          maxLines: 1,
                                          softWrap: false,
                                          style: TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: () =>
                                          widget.onInjectDemoDecision!(
                                        'choice',
                                      ),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor:
                                            DirectionATokens.graphiteInk,
                                        side: const BorderSide(
                                          color: DirectionATokens.subtleLine,
                                        ),
                                        shape: const StadiumBorder(),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 10,
                                        ),
                                        minimumSize: const Size(0, 40),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: const FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          '3 选 1 方案',
                                          maxLines: 1,
                                          softWrap: false,
                                          style: TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
    );

    if (widget.embedded) {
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
    }

    final maxHeight = MediaQuery.of(context).size.height * 0.86;

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: const BoxDecoration(
        color: DirectionATokens.canvasPorcelain,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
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
          header,
          Flexible(child: scrollBody),
        ],
      ),
    );
  }
}

class _SettingsGroupHeader extends StatelessWidget {
  const _SettingsGroupHeader(this.text);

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

class _NotificationToggleTile extends StatelessWidget {
  const _NotificationToggleTile({
    required this.tileKey,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final Key tileKey;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile.adaptive(
      key: tileKey,
      contentPadding: EdgeInsets.zero,
      activeTrackColor: DirectionATokens.warmAmber,
      title: Text(
        title,
        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
      ),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 11.5)),
      value: value,
      onChanged: onChanged,
    );
  }
}

class _MiniLens extends StatelessWidget {
  const _MiniLens({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF0A0A0A),
        border: Border.all(color: const Color(0xFF1F1E1D), width: 1.5),
      ),
      child: Center(
        child: Container(
          width: size * 0.56,
          height: size * 0.56,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              center: Alignment(-0.3, -0.3),
              colors: [Color(0xFF232120), Color(0xFF080808)],
            ),
          ),
        ),
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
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
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? DirectionATokens.graphiteInk : DirectionATokens.warmMist,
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
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : DirectionATokens.charcoalSub,
            ),
          ),
        ),
      ),
    );
  }
}

class _OffsetSlider extends StatelessWidget {
  const _OffsetSlider({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: DirectionATokens.mutedStone,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${value >= 0 ? '+' : ''}$value px',
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: DirectionATokens.graphiteInk,
              ),
            ),
          ],
        ),
        Slider(
          value: value.toDouble(),
          min: -16,
          max: 16,
          divisions: 32,
          activeColor: DirectionATokens.graphiteInk,
          inactiveColor: DirectionATokens.warmMist,
          onChanged: (v) => onChanged(v.round()),
        ),
      ],
    );
  }
}
