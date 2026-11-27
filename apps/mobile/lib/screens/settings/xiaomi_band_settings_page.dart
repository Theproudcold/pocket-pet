import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/native_bridge.dart';
import '../../services/notification_models.dart';
import '../../theme/direction_a_theme.dart';
import 'settings_widgets.dart';

// 二级设置页：小米手环联动（方向 A · 温润极简）
// 聚焦小米手环 9 胶囊跑道屏（192×490）：提供 L0 全系腕上提醒 2 步引导，
// 以及 L1 Vela Interconnect 实时状态、互联授权、精简快照同步与 AstroBox 侧载指引导出。
class XiaomiBandSettingsPage extends StatefulWidget {
  const XiaomiBandSettingsPage({
    super.key,
    required this.dataListenable,
    this.onFetchBandStatus,
    this.onRequestBandAuth,
    this.onSyncBandSnapshot,
    this.onExportBandBundle,
    this.onOpenMiFitness,
  });

  final ValueListenable<SettingsViewData> dataListenable;
  final Future<BandBridgeStatus> Function()? onFetchBandStatus;
  final Future<BandBridgeStatus> Function()? onRequestBandAuth;
  final Future<BandBridgeStatus> Function()? onSyncBandSnapshot;
  final Future<BandSideloadExportResult> Function()? onExportBandBundle;
  final Future<bool> Function()? onOpenMiFitness;

  @override
  State<XiaomiBandSettingsPage> createState() => _XiaomiBandSettingsPageState();
}

class _XiaomiBandSettingsPageState extends State<XiaomiBandSettingsPage> {
  BandBridgeStatus? _bandStatus;
  bool _busyInterconnect = false;
  bool _busyExport = false;
  String? _feedbackMessage;

  @override
  void initState() {
    super.initState();
    _initInitialBandStatus();
  }

  void _initInitialBandStatus() {
    final caps = widget.dataListenable.value.capabilities;
    if (caps.platform == 'android') {
      _bandStatus = BandBridgeStatus(
        status: caps.bandConnectionStatus,
        sdkAvailable: caps.bandInterconnectSdkAvailable,
        connected: caps.bandConnectionStatus == 'connected',
        nodeName: caps.bandNodeName,
      );
      _refreshBandStatus(silent: true);
    }
  }

  Future<void> _refreshBandStatus({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _busyInterconnect = true;
        _feedbackMessage = null;
      });
    }
    final status = widget.onFetchBandStatus != null
        ? await widget.onFetchBandStatus!()
        : await NativeBridge.instance.getBandBridgeStatus();
    if (!mounted) return;
    setState(() {
      _bandStatus = status;
      _busyInterconnect = false;
      if (!silent) {
        _feedbackMessage = _describeStatusFeedback(status);
      }
    });
  }

  Future<void> _handleAuthOrSync() async {
    if (_busyInterconnect) return;
    setState(() {
      _busyInterconnect = true;
      _feedbackMessage = null;
    });
    final current = _bandStatus;
    final status = (current != null && current.connected)
        ? (widget.onSyncBandSnapshot != null
            ? await widget.onSyncBandSnapshot!()
            : await NativeBridge.instance.syncBandSnapshotNow())
        : (widget.onRequestBandAuth != null
            ? await widget.onRequestBandAuth!()
            : await NativeBridge.instance.requestBandAuth());
    if (!mounted) return;
    setState(() {
      _bandStatus = status;
      _busyInterconnect = false;
      _feedbackMessage = status.sent
          ? '已将最新精简快照（≤ 1.2 KB）同步至${status.nodeName ?? '小米手环'}。'
          : _describeStatusFeedback(status);
    });
  }

  Future<void> _handleExportSideload() async {
    if (_busyExport) return;
    setState(() {
      _busyExport = true;
      _feedbackMessage = null;
    });
    late final BandSideloadExportResult result;
    if (widget.onExportBandBundle != null) {
      result = await widget.onExportBandBundle!();
    } else {
      final manifestJson = await rootBundle.loadString(
        'assets/band/manifest.json',
      );
      Uint8List? rpkBytes;
      try {
        final data = await rootBundle.load('assets/band/pocket-pet-band.rpk');
        if (data.lengthInBytes > 0) {
          rpkBytes = data.buffer.asUint8List();
        }
      } catch (_) {
        rpkBytes = null;
      }
      result = await NativeBridge.instance.exportBandSideloadBundle(
        manifestJson: manifestJson,
        rpkBytes: rpkBytes,
      );
    }
    if (!mounted) return;
    setState(() {
      _busyExport = false;
      _feedbackMessage = result.message;
    });
  }

  Future<void> _handleSendBandTest(
    SettingsViewData data,
    bool needsPermission,
  ) async {
    if (needsPermission) {
      await data.onRequestNotificationPermission?.call();
      return;
    }
    final handler =
        data.onSendBandTestNotification ?? data.onSendTestNotification;
    final delivered = await handler?.call() ?? false;
    if (!mounted) return;
    setState(() {
      _feedbackMessage = delivered
          ? '已通过高优决策渠道发送手环震动测试，请查看手环是否弹窗；若未震动，请在「小米运动健康」确认已开启 Pocket Pet 通知转发，并关闭手机锁屏亮屏屏蔽选项。'
          : '发送未成功，请先确认系统已授予 Pocket Pet 通知权限。';
    });
  }

  Future<void> _handleOpenMiFitness() async {
    final opened = widget.onOpenMiFitness != null
        ? await widget.onOpenMiFitness!()
        : await NativeBridge.instance.openMiFitnessApp();
    if (!mounted) return;
    if (!opened) {
      setState(() {
        _feedbackMessage = '未能直接打开「小米运动健康」，请手动前往应用开启通知转发。';
      });
    }
  }

  String _describeStatusFeedback(BandBridgeStatus status) {
    if (status.lastError != null && status.lastError!.trim().isNotEmpty) {
      return status.lastError!;
    }
    return switch (status.status) {
      'connected' => '已连接 ${status.nodeName ?? '小米手环'}，双向互联通道就绪。',
      'unauthorized' => '已发现小米手环，请在「小米运动健康」批准设备互联授权。',
      'disconnected' => '暂未检测到已连接的小米手环，请确认蓝牙与小米运动健康在线。',
      _ => BandBridgeStatus.sdkUnavailable.lastError!,
    };
  }

  ({String label, Color color}) _interconnectBadge(
    bool isAndroid,
    BandBridgeStatus? status,
  ) {
    if (!isAndroid) {
      return (label: '仅 Android 支持', color: DirectionATokens.mutedStone);
    }
    if (status == null) {
      return (label: '检测中', color: DirectionATokens.mutedStone);
    }
    return switch (status.status) {
      'connected' => (
          label: '已连 · ${status.nodeName ?? '小米手环'}',
          color: DirectionATokens.warmAmber,
        ),
      'unauthorized' => (label: '待授权', color: DirectionATokens.warmAmber),
      'disconnected' => (label: '未连接手环', color: DirectionATokens.charcoalSub),
      _ => (label: '待集成 SDK', color: DirectionATokens.mutedStone),
    };
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SettingsViewData>(
      valueListenable: widget.dataListenable,
      builder: (context, data, _) {
        final caps = data.capabilities;
        final isAndroid = caps.platform == 'android';
        final miFitnessReady = caps.hasMiFitnessInstalled;
        final permission = data.notificationPermission;
        final notifGranted = permission == NotificationPermissionStatus.granted;
        final notifEnabled = data.notificationPreferences.enabled;
        final needsPermission =
            permission == NotificationPermissionStatus.denied ||
                permission == NotificationPermissionStatus.notDetermined;

        final l0Ready = notifGranted && notifEnabled;
        final bandStatus = _bandStatus;
        final badge = _interconnectBadge(isAndroid, bandStatus);
        final interconnectConnected = bandStatus?.connected == true;

        return SettingsSubpageScaffold(
          title: '小米手环',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶部状态概览卡片
              SettingsCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: l0Ready
                                ? DirectionATokens.warmAmber
                                : DirectionATokens.mutedStone,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l0Ready ? '腕上提醒通道就绪' : '待开启腕上提醒',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: DirectionATokens.graphiteInk,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: DirectionATokens.warmMist,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: const Text(
                            '手环 9 优先',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: DirectionATokens.charcoalSub,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      isAndroid
                          ? (miFitnessReady
                              ? '已检测到「小米运动健康」，开启本应用消息通知转发后，决策与照料提醒会立即镜像至手环震动。'
                              : '未检测到「小米运动健康」（com.mi.health），请确认手机已安装并配对小米手环。')
                          : 'iOS 配对小米手环时，请在「小米运动健康」App 通知管理中开启 Pocket Pet 转发；腕上通知为单向震动提醒。',
                      style: const TextStyle(
                        fontSize: 12,
                        color: DirectionATokens.mutedStone,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),
              const SettingsGroupHeader('路线 A · L0 腕上强提醒（默认推荐 · 零侧载）'),
              const SizedBox(height: 8),
              SettingsCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _BandStepRow(
                      step: '1',
                      title: '保持本应用系统通知与待拍板提醒开启',
                      detail: '全程走官方小米运动健康连接、零侧载且绝不掉绑定；高优决策提醒会立即震动手环，且不在通知栏暴露命令与 Diff 明文。',
                    ),
                    const SizedBox(height: 12),
                    const _BandStepRow(
                      step: '2',
                      title: '在「小米运动健康」中勾选 Pocket Pet',
                      detail: '路径：设备 → 消息通知 → App 通知提醒 → 开启 Pocket Pet。',
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            key: const ValueKey('button_band_test_notification'),
                            onPressed: () =>
                                _handleSendBandTest(data, needsPermission),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: DirectionATokens.graphiteInk,
                              side: const BorderSide(
                                color: DirectionATokens.subtleLine,
                              ),
                              shape: const StadiumBorder(),
                              minimumSize: const Size(0, 42),
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                needsPermission ? '授权通知并测试' : '发送手环提醒测试',
                                maxLines: 1,
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ),
                        ),
                        if (isAndroid && miFitnessReady) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton(
                              key: const ValueKey('button_open_mi_fitness'),
                              onPressed: _handleOpenMiFitness,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: DirectionATokens.graphiteInk,
                                side: const BorderSide(
                                  color: DirectionATokens.subtleLine,
                                ),
                                shape: const StadiumBorder(),
                                minimumSize: const Size(0, 42),
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                              ),
                              child: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '打开小米运动健康',
                                  maxLines: 1,
                                  style: TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),
              const SettingsGroupHeader('路线 B · 小米手环 9 Vela 双向交互（可选进阶）'),
              const SizedBox(height: 8),
              SettingsCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Interconnect 互联通道',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: DirectionATokens.graphiteInk,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            badge.label,
                            key: const ValueKey('band_interconnect_status_label'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: badge.color,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '支持小米手环 9 胶囊屏（192 × 490）查看釉丸姿态、轻触抚摸/喂食、普通拍板、高危两段错位确认（4 秒自动复位）与遥控 Mac 麦收音；极高危操作强制回主屏审阅。',
                      style: TextStyle(
                        fontSize: 12,
                        color: DirectionATokens.mutedStone,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: DirectionATokens.warmMist.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        '可选极客通道（同包名 com.pocketpet.pocket_pet_mobile）：通过 AstroBox 侧载 .rpk。切勿在手环点「连接新手机」或解绑小米运动健康——仅强行停止小米运动健康、用同账号 AuthKey 覆盖装包后重开即可无损回连。',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: DirectionATokens.charcoalSub,
                          height: 1.4,
                        ),
                      ),
                    ),
                    if (isAndroid) ...[
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              key: const ValueKey('button_band_auth_or_sync'),
                              onPressed:
                                  _busyInterconnect ? null : _handleAuthOrSync,
                              style: FilledButton.styleFrom(
                                backgroundColor: DirectionATokens.graphiteInk,
                                foregroundColor: DirectionATokens.canvasTop,
                                shape: const StadiumBorder(),
                                minimumSize: const Size(0, 42),
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  _busyInterconnect
                                      ? '处理中…'
                                      : (interconnectConnected
                                          ? '立即同步快照'
                                          : '检测并授权手环'),
                                  maxLines: 1,
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton(
                              key: const ValueKey('button_band_export_sideload'),
                              onPressed:
                                  _busyExport ? null : _handleExportSideload,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: DirectionATokens.graphiteInk,
                                side: const BorderSide(
                                  color: DirectionATokens.subtleLine,
                                ),
                                shape: const StadiumBorder(),
                                minimumSize: const Size(0, 42),
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  _busyExport ? '导出中…' : '导出侧载指引',
                                  maxLines: 1,
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (_feedbackMessage != null &&
                        _feedbackMessage!.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        key: const ValueKey('band_feedback_banner'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: DirectionATokens.warmAmberSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _feedbackMessage!,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: DirectionATokens.graphiteInk,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _BandStepRow extends StatelessWidget {
  const _BandStepRow({
    required this.step,
    required this.title,
    required this.detail,
  });

  final String step;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: DirectionATokens.warmAmberSoft,
            shape: BoxShape.circle,
          ),
          child: Text(
            step,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: DirectionATokens.warmAmber,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: DirectionATokens.graphiteInk,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                detail,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: DirectionATokens.mutedStone,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
