import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../engine/band_projection.dart';
import '../../services/app_logger.dart';
import '../../services/diagnostic_bundle_service.dart';
import '../../theme/direction_a_theme.dart';
import 'diagnostics_log_viewer_page.dart';
import 'settings_widgets.dart';

// 二级设置页：诊断与演练（收纳 Rive 引擎状态、背屏供数通道、排查日志导出与离线/模拟演练工具）
class DiagnosticsLabPage extends StatefulWidget {
  const DiagnosticsLabPage({
    super.key,
    required this.dataListenable,
  });

  final ValueListenable<SettingsViewData> dataListenable;

  @override
  State<DiagnosticsLabPage> createState() => _DiagnosticsLabPageState();
}

class _DiagnosticsLabPageState extends State<DiagnosticsLabPage> {
  final DiagnosticBundleService _fallbackService = DiagnosticBundleService();
  bool _busy = false;
  String? _diagnosticFeedback;
  DiagnosticExportResult? _lastExport;

  DiagnosticBundleContext _fallbackContext(SettingsViewData data) =>
      DiagnosticBundleContext(
        capabilities: data.capabilities,
        snapshot: data.snapshot,
        rivAssetManifest: data.rivAssetManifest,
        bridgeConnectionState: data.macBridgeConnectionState,
        bridgeConfig: data.macBridgeConfig,
        bridgeError: data.macBridgeError,
      );

  Future<void> _handleExportBundle(SettingsViewData data) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _diagnosticFeedback = null;
    });
    try {
      final res = data.onExportDiagnosticBundle != null
          ? await data.onExportDiagnosticBundle!(includeRemoteBridge: true)
          : await _fallbackService.exportBundleToDevice(
              _fallbackContext(data),
              includeRemoteBridge: true,
              preferShareSheet: true,
            );
      if (!mounted) return;
      setState(() {
        _lastExport = res;
        _diagnosticFeedback = res.message;
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _handleCopySummary(SettingsViewData data) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _diagnosticFeedback = null;
    });
    try {
      if (data.onCopyDiagnosticSummary != null) {
        await data.onCopyDiagnosticSummary!(includeRemoteBridge: true);
      } else {
        await _fallbackService.copySummaryToClipboard(
          _fallbackContext(data),
          includeRemoteBridge: true,
        );
      }
      if (!mounted) return;
      setState(() {
        _diagnosticFeedback = '已复制脱敏排查摘要到剪贴板';
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SettingsViewData>(
      valueListenable: widget.dataListenable,
      builder: (context, data, _) {
        final hasRealMac = data.macBridgeConfig?.isConfigured == true;
        final bandLiteJson = jsonEncode(
          projectBandSnapshot(
            data.snapshot,
            data.snapshot.events.lastTickAt,
          ).toJson(),
        );
        final bandLiteBytes = utf8.encode(bandLiteJson).length;
        final bandBytesOk = bandLiteBytes <= bandSnapshotMaxBytes;
        final debugOn = data.onToggleDebugLog != null
            ? data.debugLogEnabled
            : AppLogger.instance.isDebugEnabled;

        return SettingsSubpageScaffold(
          title: '诊断与演练',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SettingsGroupHeader('运行状态'),
              const SizedBox(height: 8),
              SettingsCard(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      key: const ValueKey('settings_rive_asset_status'),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '宠物渲染引擎',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    color: DirectionATokens.graphiteInk,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  data.rivAssetManifest.statusLabel,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: DirectionATokens.mutedStone,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: data.rivAssetManifest.hasRivAsset
                                  ? DirectionATokens.warmAmberSoft
                                  : DirectionATokens.warmMist,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              data.rivAssetManifest.hasRivAsset
                                  ? 'Rive 就绪'
                                  : '3D 分层',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: data.rivAssetManifest.hasRivAsset
                                    ? DirectionATokens.warmAmber
                                    : DirectionATokens.mutedStone,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SettingsDivider(),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  '背屏供数通道',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    color: DirectionATokens.graphiteInk,
                                  ),
                                ),
                              ),
                              Text(
                                data.capabilities.hasShizukuInstalled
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
                            data.capabilities.providerAuthority,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              color: DirectionATokens.mutedStone,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SettingsDivider(),
                    Padding(
                      key: const ValueKey('settings_band_snapshot_status'),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '小米手环精简快照',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    color: DirectionATokens.graphiteInk,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'UTF-8 载荷 $bandLiteBytes / $bandSnapshotMaxBytes B · ${data.capabilities.bandConnectionStatus}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: DirectionATokens.mutedStone,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: bandBytesOk
                                  ? DirectionATokens.warmAmberSoft
                                  : DirectionATokens.dangerSoft,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              bandBytesOk ? '≤ 1.2 KB' : '超预算',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: bandBytesOk
                                    ? DirectionATokens.warmAmber
                                    : DirectionATokens.dangerCrimson,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),
              const SettingsGroupHeader('排查日志与问题诊断'),
              const SizedBox(height: 8),
              SettingsCard(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ValueListenableBuilder<int>(
                      valueListenable: AppLogger.instance.revision,
                      builder: (context, _, _) {
                        final stats = AppLogger.instance.countSummary();
                        return SettingsNavRow(
                          key: const ValueKey('diagnostics_open_log_viewer'),
                          title: '查看运行日志',
                          subtitle: '自动脱敏 Bearer Token 与 API Key，可实时检索排查',
                          trailingText: stats.errorCount > 0
                              ? '${stats.total} 条 · ${stats.errorCount} 错'
                              : '${stats.total} 条',
                          trailingColor: stats.errorCount > 0
                              ? DirectionATokens.dangerCrimson
                              : null,
                          dotColor: stats.errorCount > 0
                              ? DirectionATokens.dangerCrimson
                              : null,
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => DiagnosticsLogViewerPage(
                                  dataListenable: widget.dataListenable,
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                    const SettingsDivider(),
                    SettingsSwitchRow(
                      key: const ValueKey('switch_debug_log_enabled'),
                      title: '详细调试日志（Debug）',
                      subtitle: '排查偶发连接或同步问题时开启，记录网络与状态机细节',
                      value: debugOn,
                      activeColor: DirectionATokens.warmAmber,
                      onChanged: (v) {
                        if (data.onToggleDebugLog != null) {
                          data.onToggleDebugLog!(v);
                        } else {
                          AppLogger.instance.setDebugEnabled(v);
                          setState(() {});
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            key: const ValueKey('diagnostics_export_bundle_btn'),
                            onPressed:
                                _busy ? null : () => _handleExportBundle(data),
                            style: FilledButton.styleFrom(
                              backgroundColor: DirectionATokens.graphiteInk,
                              foregroundColor: Colors.white,
                              shape: const StadiumBorder(),
                              minimumSize: const Size(0, 42),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                            child: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '导出排查包',
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            key: const ValueKey('diagnostics_copy_summary_btn'),
                            onPressed:
                                _busy ? null : () => _handleCopySummary(data),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: DirectionATokens.charcoalSub,
                              side: const BorderSide(
                                color: DirectionATokens.subtleLine,
                              ),
                              shape: const StadiumBorder(),
                              minimumSize: const Size(0, 42),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                            child: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '复制摘要',
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_diagnosticFeedback != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: DirectionATokens.warmAmberSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _diagnosticFeedback!,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: DirectionATokens.graphiteInk,
                                height: 1.4,
                              ),
                            ),
                            if (_lastExport?.canRevealInExplorer == true &&
                                _lastExport?.filePath != null &&
                                data.onRevealDiagnosticFile != null) ...[
                              const SizedBox(height: 6),
                              TextButton(
                                onPressed: () => data.onRevealDiagnosticFile!(
                                  _lastExport!.filePath!,
                                ),
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  foregroundColor: DirectionATokens.warmAmber,
                                ),
                                child: const Text(
                                  '打开所在目录',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                  ],
                ),
              ),

              if (data.onFastForwardHours != null ||
                  data.onInjectDemoDecision != null ||
                  !hasRealMac) ...[
                const SizedBox(height: 18),
                const SettingsGroupHeader('本地演练'),
                const SizedBox(height: 8),
                SettingsCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!hasRealMac) ...[
                        SettingsSwitchRow(
                          key: const ValueKey('switch_demo_mac_online'),
                          title: '模拟伴工在线状态',
                          subtitle: '未配对真实 Mac 时，切换演示态在线指示',
                          value: data.snapshot.agentBridge.connected,
                          activeColor: DirectionATokens.warmAmber,
                          onChanged: (_) => data.onToggleMacBridge(),
                        ),
                        const SettingsDivider(height: 16),
                      ],
                      if (data.onFastForwardHours != null) ...[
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
                                      data.onFastForwardHours!(hrs),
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
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ),
                              ),
                              if (hrs != 48) const SizedBox(width: 8),
                            ],
                          ],
                        ),
                      ],
                      if (data.onInjectDemoDecision != null) ...[
                        const SizedBox(height: 14),
                        const Text(
                          '模拟 Agent 待拍板推送',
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
                                    data.onInjectDemoDecision!('high_diff'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: DirectionATokens.graphiteInk,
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
                                child: const FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    '高危 Diff',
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
                                key: const ValueKey(
                                  'button_inject_critical_decision',
                                ),
                                onPressed: () =>
                                    data.onInjectDemoDecision!('critical'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor:
                                      DirectionATokens.dangerCrimson,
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
                                child: const FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    '极高危禁批',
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
                                onPressed: () =>
                                    data.onInjectDemoDecision!('choice'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: DirectionATokens.graphiteInk,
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
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
