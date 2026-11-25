import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../engine/band_projection.dart';
import '../../theme/direction_a_theme.dart';
import 'settings_widgets.dart';

// 二级设置页：诊断与演练（收纳 Rive 引擎状态、背屏供数通道与离线/模拟演练工具）
class DiagnosticsLabPage extends StatelessWidget {
  const DiagnosticsLabPage({
    super.key,
    required this.dataListenable,
  });

  final ValueListenable<SettingsViewData> dataListenable;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SettingsViewData>(
      valueListenable: dataListenable,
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
