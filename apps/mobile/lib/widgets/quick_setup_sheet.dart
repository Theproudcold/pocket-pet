import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../screens/settings/settings_widgets.dart';
import '../services/ai_model_client.dart';
import '../services/mac_bridge_client.dart';
import '../services/notification_models.dart';
import '../theme/direction_a_theme.dart';
import 'pairing_qr_card.dart';

/// 开箱一键就绪向导（方向 A · 温润极简）
/// 桌面端：一键拉起并连接本机连接器 -> 自动接入已装 AI 工具 -> 探测免 Key 本机模型 -> 手机扫码配对；
/// 手机端：一键通知授权 -> 剪贴板自动识别配对码直连电脑 -> 硬件延伸入口直达。
class QuickSetupSheet extends StatefulWidget {
  const QuickSetupSheet({
    super.key,
    required this.dataListenable,
    this.onOpenConnectorPage,
    this.onOpenAiModelPage,
    this.onOpenRearScreenPage,
    this.onOpenBandPage,
  });

  final ValueListenable<SettingsViewData> dataListenable;
  final VoidCallback? onOpenConnectorPage;
  final VoidCallback? onOpenAiModelPage;
  final VoidCallback? onOpenRearScreenPage;
  final VoidCallback? onOpenBandPage;

  @override
  State<QuickSetupSheet> createState() => _QuickSetupSheetState();
}

class _QuickSetupSheetState extends State<QuickSetupSheet> {
  bool _runningAll = false;
  bool _installService = false;
  bool _loadingDetails = false;
  bool _showQr = false;
  String? _statusMessage;
  bool _statusIsError = false;
  List<String> _completedSteps = const [];
  List<BridgeIntegrationItem> _integrations = const [];
  List<DiscoveredAiProvider> _discoveredAi = const [];
  BridgePairingDetails? _pairing;
  MacBridgeConfig? _clipboardPairing;
  bool _clipboardConnecting = false;

  bool _isDesktop(SettingsViewData data) =>
      data.isDesktopMode ||
      data.capabilities.platform == 'macos' ||
      data.capabilities.platform == 'windows' ||
      data.capabilities.platform == 'linux';

  @override
  void initState() {
    super.initState();
    unawaited(_refreshOverview());
  }

  Future<void> _refreshOverview() async {
    final data = widget.dataListenable.value;
    if (_loadingDetails) return;
    setState(() => _loadingDetails = true);

    if (_isDesktop(data)) {
      final connected =
          data.macBridgeConnectionState == MacBridgeConnectionState.connected;
      final futures = await Future.wait<dynamic>([
        if (connected && data.onFetchBridgeIntegrations != null)
          data.onFetchBridgeIntegrations!()
        else
          Future<List<BridgeIntegrationItem>?>.value(null),
        if (connected && data.onFetchPairingDetails != null)
          data.onFetchPairingDetails!()
        else
          Future<BridgePairingDetails?>.value(null),
        if (data.onDiscoverAiProviders != null)
          data.onDiscoverAiProviders!()
        else
          Future<List<DiscoveredAiProvider>>.value(const []),
      ]);
      if (!mounted) return;
      setState(() {
        _loadingDetails = false;
        final list = futures[0] as List<BridgeIntegrationItem>?;
        if (list != null) _integrations = list;
        _pairing = futures[1] as BridgePairingDetails?;
        _discoveredAi = (futures[2] as List<DiscoveredAiProvider>?) ?? const [];
      });
    } else {
      // 手机端：若尚未配对，静默检测剪贴板是否已有 pocketpet://pair 链接
      MacBridgeConfig? detectedClip;
      if (data.macBridgeConnectionState != MacBridgeConnectionState.connected) {
        try {
          final clip = await Clipboard.getData(Clipboard.kTextPlain);
          final text = clip?.text?.trim() ?? '';
          if (text.isNotEmpty) {
            detectedClip = MacBridgeConfig.tryParsePairingInput(text);
          }
        } catch (_) {
          detectedClip = null;
        }
      }
      if (!mounted) return;
      setState(() {
        _loadingDetails = false;
        _clipboardPairing = detectedClip;
      });
    }
  }

  Future<void> _runDesktopOneClick(SettingsViewData data) async {
    if (_runningAll) return;
    setState(() {
      _runningAll = true;
      _statusMessage = '正在执行一键开箱配置…';
      _statusIsError = false;
      _completedSteps = const [];
    });

    final steps = <String>[];
    var bridgeConnected =
        data.macBridgeConnectionState == MacBridgeConnectionState.connected;

    // 1. 若连接器尚未连线，先自动拉起并连上本机桌面连接器
    if (!bridgeConnected && data.onAutoDiscoverLocalBridge != null) {
      final res = await data.onAutoDiscoverLocalBridge!();
      if (!mounted) return;
      steps.add(res.message);
      bridgeConnected = res.ok;
      if (!res.ok) {
        setState(() {
          _runningAll = false;
          _statusIsError = true;
          _statusMessage = res.message;
          _completedSteps = steps;
        });
        return;
      }
    }

    // 2. 调用连接器一站式开箱接口（接入已装 AI 工具 + 可选开机自启 + 自动启用免 Key 本地模型）
    if (data.onRunBridgeQuickstart != null) {
      final quick = await data.onRunBridgeQuickstart!(
        installService: _installService,
      );
      if (!mounted) return;
      steps.addAll(quick.steps);
      setState(() {
        _runningAll = false;
        _statusIsError = !quick.ok;
        _statusMessage = quick.ok
            ? (quick.steps.isNotEmpty ? quick.steps.join('；') : quick.message)
            : quick.message;
        _completedSteps = steps;
        if (quick.integrations.isNotEmpty) {
          _integrations = quick.integrations;
        }
        if (quick.pairing != null) {
          _pairing = quick.pairing;
        }
      });
      return;
    }

    // 兜底：若未注入 onRunBridgeQuickstart，直接尝试应用已检测 AI 工具
    if (data.onApplyBridgeIntegration != null) {
      final list = await data.onApplyBridgeIntegration!('detected');
      if (!mounted) return;
      if (list != null) {
        _integrations = list;
        steps.add('已安全合并本机已安装的 AI 工具配置');
      }
    }
    setState(() {
      _runningAll = false;
      _statusIsError = false;
      _statusMessage = steps.isNotEmpty ? steps.join('；') : '桌面协同已就绪';
      _completedSteps = steps;
    });
  }

  Future<void> _connectFromClipboard(SettingsViewData data) async {
    final onSave = data.onSaveMacBridgeConfig;
    if (onSave == null || _clipboardConnecting) return;
    setState(() {
      _clipboardConnecting = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    var parsed = _clipboardPairing;
    if (parsed == null) {
      try {
        final clip = await Clipboard.getData(Clipboard.kTextPlain);
        final text = clip?.text?.trim() ?? '';
        parsed = MacBridgeConfig.tryParsePairingInput(text);
      } catch (_) {
        parsed = null;
      }
    }
    if (!mounted) return;
    if (parsed == null) {
      setState(() {
        _clipboardConnecting = false;
        _statusIsError = true;
        _statusMessage = '剪贴板中未检测到 pocketpet://pair 配对链接，请先在电脑端复制配对链接。';
      });
      return;
    }
    await onSave(parsed);
    if (!mounted) return;
    setState(() {
      _clipboardConnecting = false;
      _clipboardPairing = null;
      _statusIsError = false;
      _statusMessage = '已通过剪贴板配对码连接电脑（${parsed!.normalizedBaseUrl}）';
    });
  }

  Future<void> _enableDiscoveredLocalAi(
    SettingsViewData data,
    DiscoveredAiProvider provider,
  ) async {
    final onSave = data.onSaveAiModelConfig;
    if (onSave == null) return;
    setState(() {
      _statusMessage = '正在启用 ${provider.label} (${provider.recommendedModel})…';
      _statusIsError = false;
    });
    final res = await onSave(
      AiModelConfig(
        baseUrl: provider.baseUrl,
        model: provider.recommendedModel,
        apiKey: '',
        enabled: true,
      ),
    );
    if (!mounted) return;
    setState(() {
      _statusIsError = !res.ok;
      _statusMessage = res.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SettingsViewData>(
      valueListenable: widget.dataListenable,
      builder: (context, data, _) {
        final isDesktop = _isDesktop(data);
        final connected =
            data.macBridgeConnectionState == MacBridgeConnectionState.connected;
        final installedTools = _integrations
            .where((item) => item.installed || item.configured)
            .toList(growable: false);
        final configuredTools = installedTools
            .where((item) => item.configured)
            .toList(growable: false);
        final localAi = _discoveredAi
            .where((p) => p.isLocalService && p.models.isNotEmpty)
            .firstOrNull;
        final aiReady = data.aiModelConfig.isReady;
        final notifGranted =
            data.notificationPermission == NotificationPermissionStatus.granted;

        final maxHeight = MediaQuery.sizeOf(context).height * 0.86;
        return Container(
          key: const ValueKey('quick_setup_sheet'),
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: maxHeight,
          ),
          decoration: const BoxDecoration(
            color: DirectionATokens.canvasPorcelain,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 10),
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: DirectionATokens.subtleLine,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 14, 14, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '开箱一键就绪',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: DirectionATokens.graphiteInk,
                                letterSpacing: -0.2,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              '零终端命令快速配好协同与对话，其余偏好保持默认即可',
                              style: TextStyle(
                                fontSize: 12,
                                color: DirectionATokens.mutedStone,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('quick_setup_close_button'),
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: DirectionATokens.mutedStone,
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (isDesktop) ...[
                          _QuickStepCard(
                            step: '1',
                            title: '本机桌面连接器',
                            subtitle: connected
                                ? '已自动连线（${data.macBridgeConfig?.normalizedBaseUrl ?? '127.0.0.1'}）'
                                : '自动后台启动并连线，无需手动打开终端',
                            done: connected,
                            trailing: connected
                                ? null
                                : TextButton(
                                    onPressed: _runningAll
                                        ? null
                                        : () => _runDesktopOneClick(data),
                                    child: const Text(
                                      '启动并连接',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: DirectionATokens.warmAmber,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                          ),
                          const SizedBox(height: 10),
                          _QuickStepCard(
                            step: '2',
                            title: 'AI 编程工具协同',
                            subtitle: !connected
                                ? '连上连接器后将自动识别 Claude / Codex / Cursor 等已装工具'
                                : installedTools.isEmpty
                                    ? '暂未检测到本机已装工具，可在连接器页按需手动接入'
                                    : configuredTools.length ==
                                            installedTools.length
                                        ? '已接入全部检测到的工具（${configuredTools.map((e) => e.name).join(' / ')}）'
                                        : '检测到 ${installedTools.map((e) => e.name).join(' / ')}，仅合并已装工具并自动 .bak 备份',
                            done: connected &&
                                installedTools.isNotEmpty &&
                                configuredTools.length == installedTools.length,
                            trailing: widget.onOpenConnectorPage == null
                                ? null
                                : TextButton(
                                    onPressed: () {
                                      Navigator.of(context).pop();
                                      widget.onOpenConnectorPage?.call();
                                    },
                                    child: const Text(
                                      '详情',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: DirectionATokens.mutedStone,
                                      ),
                                    ),
                                  ),
                          ),
                          const SizedBox(height: 10),
                          _QuickStepCard(
                            step: '3',
                            title: 'AI 对话大脑（可选）',
                            subtitle: aiReady
                                ? '已启用 ${data.aiModelConfig.trimmedModel}'
                                : localAi != null
                                    ? '已发现本机免 Key 模型 ${localAi.label} · ${localAi.recommendedModel}'
                                    : '不填密钥也可直接养宠与审批；按需填写 API Key 即可解锁自由对话',
                            done: aiReady,
                            trailing: (!aiReady && localAi != null)
                                ? TextButton(
                                    key: const ValueKey(
                                      'quick_setup_enable_local_ai',
                                    ),
                                    onPressed: () =>
                                        _enableDiscoveredLocalAi(data, localAi),
                                    child: const Text(
                                      '免 Key 启用',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: DirectionATokens.warmAmber,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  )
                                : (widget.onOpenAiModelPage == null
                                    ? null
                                    : TextButton(
                                        onPressed: () {
                                          Navigator.of(context).pop();
                                          widget.onOpenAiModelPage?.call();
                                        },
                                        child: Text(
                                          aiReady ? '调整' : '去配置',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: DirectionATokens.mutedStone,
                                          ),
                                        ),
                                      )),
                          ),
                          const SizedBox(height: 10),
                          SettingsCard(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 4,
                            ),
                            child: SettingsSwitchRow(
                              key: const ValueKey(
                                'quick_setup_install_service_switch',
                              ),
                              title: '同时启用连接器开机静默自启',
                              subtitle: '下次开机自动保持在线，手机与 Agent 随时直连',
                              value: _installService,
                              onChanged: (v) =>
                                  setState(() => _installService = v),
                            ),
                          ),
                          if (connected && _pairing != null) ...[
                            const SizedBox(height: 10),
                            InkWell(
                              key: const ValueKey('quick_setup_toggle_qr'),
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => setState(() => _showQr = !_showQr),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 6,
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.qr_code_2_rounded,
                                      size: 16,
                                      color: DirectionATokens.warmAmber,
                                    ),
                                    const SizedBox(width: 6),
                                    const Expanded(
                                      child: Text(
                                        '展开手机扫码配对二维码',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w500,
                                          color: DirectionATokens.graphiteInk,
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      _showQr
                                          ? Icons.keyboard_arrow_up_rounded
                                          : Icons.keyboard_arrow_down_rounded,
                                      size: 18,
                                      color: DirectionATokens.mutedStone,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (_showQr) ...[
                              const SizedBox(height: 6),
                              PairingQrCard(pairing: _pairing!, compact: true),
                            ],
                          ],
                        ] else ...[
                          // 手机端极简 3 步开箱
                          _QuickStepCard(
                            step: '1',
                            title: '系统通知提醒',
                            subtitle: notifGranted
                                ? '已开启通知权限，待拍板与照料提醒会及时送达'
                                : '开启后不错过 AI 审批请求与手环震动转发',
                            done: notifGranted,
                            trailing: notifGranted
                                ? null
                                : TextButton(
                                    key: const ValueKey(
                                      'quick_setup_mobile_notif_btn',
                                    ),
                                    onPressed: () => data
                                        .onRequestNotificationPermission
                                        ?.call(),
                                    child: const Text(
                                      '一键开启',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: DirectionATokens.warmAmber,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                          ),
                          const SizedBox(height: 10),
                          _QuickStepCard(
                            step: '2',
                            title: '连接电脑端协同（可选）',
                            subtitle: connected
                                ? '已连接 ${data.macBridgeConfig?.normalizedBaseUrl ?? 'Mac'}'
                                : _clipboardPairing != null
                                    ? '已检测到剪贴板配对码（${_clipboardPairing!.normalizedBaseUrl}），点右侧直接配对'
                                    : '在电脑端打开 Pocket Pet 复制配对链接，再点「剪贴板直连」即可',
                            done: connected,
                            trailing: connected
                                ? null
                                : TextButton(
                                    key: const ValueKey(
                                      'quick_setup_clipboard_pair_btn',
                                    ),
                                    onPressed: _clipboardConnecting
                                        ? null
                                        : () => _connectFromClipboard(data),
                                    child: Text(
                                      _clipboardConnecting
                                          ? '连接中…'
                                          : (_clipboardPairing != null
                                              ? '一键直连'
                                              : '剪贴板直连'),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: DirectionATokens.warmAmber,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                          ),
                          const SizedBox(height: 10),
                          _QuickStepCard(
                            step: '3',
                            title: data.capabilities.platform == 'ios'
                                ? '灵动岛与桌面小组件'
                                : '小米妙享背屏 / 小米手环',
                            subtitle: data.capabilities.platform == 'ios'
                                ? (data.iosLiveActivityEnabled
                                    ? '已开启锁屏灵动岛与小组件同步'
                                    : '开启后可在锁屏随时查看釉丸状态与待拍板')
                                : '默认零配置即可手机主屏养宠，可随时一键写入背屏或开启手环提醒',
                            done: data.capabilities.platform == 'ios'
                                ? data.iosLiveActivityEnabled
                                : false,
                            trailing: data.capabilities.platform == 'ios'
                                ? TextButton(
                                    onPressed: () =>
                                        data.onToggleIosLiveActivity(
                                      !data.iosLiveActivityEnabled,
                                    ),
                                    child: Text(
                                      data.iosLiveActivityEnabled
                                          ? '已开启'
                                          : '开启',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: DirectionATokens.warmAmber,
                                      ),
                                    ),
                                  )
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (widget.onOpenRearScreenPage != null)
                                        TextButton(
                                          onPressed: () {
                                            Navigator.of(context).pop();
                                            widget.onOpenRearScreenPage?.call();
                                          },
                                          child: const Text(
                                            '背屏',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color:
                                                  DirectionATokens.charcoalSub,
                                            ),
                                          ),
                                        ),
                                      if (widget.onOpenBandPage != null)
                                        TextButton(
                                          onPressed: () {
                                            Navigator.of(context).pop();
                                            widget.onOpenBandPage?.call();
                                          },
                                          child: const Text(
                                            '手环',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: DirectionATokens.warmAmber,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                          ),
                        ],
                        if (_statusMessage != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            key: const ValueKey('quick_setup_feedback_box'),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: _statusIsError
                                  ? DirectionATokens.dangerSoft
                                  : DirectionATokens.warmAmberSoft,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _statusMessage!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: _statusIsError
                                        ? DirectionATokens.dangerCrimson
                                        : DirectionATokens.graphiteInk,
                                    height: 1.45,
                                  ),
                                ),
                                if (_completedSteps.length > 1) ...[
                                  const SizedBox(height: 4),
                                  for (final step in _completedSteps)
                                    Text(
                                      '· $step',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: DirectionATokens.charcoalSub,
                                        height: 1.4,
                                      ),
                                    ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        if (isDesktop)
                          FilledButton.icon(
                            key: const ValueKey('quick_setup_run_all_button'),
                            onPressed: _runningAll
                                ? null
                                : () => _runDesktopOneClick(data),
                            icon: Icon(
                              _runningAll
                                  ? Icons.hourglass_top_rounded
                                  : Icons.auto_awesome_rounded,
                              size: 16,
                            ),
                            label: Text(
                              _runningAll ? '正在一键配置…' : '一键全部就绪',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: DirectionATokens.warmAmber,
                              foregroundColor: Colors.white,
                              shape: const StadiumBorder(),
                              minimumSize: const Size(0, 44),
                            ),
                          )
                        else
                          FilledButton(
                            key: const ValueKey('quick_setup_done_button'),
                            onPressed: () => Navigator.of(context).pop(),
                            style: FilledButton.styleFrom(
                              backgroundColor: DirectionATokens.graphiteInk,
                              shape: const StadiumBorder(),
                              minimumSize: const Size(0, 44),
                            ),
                            child: const Text(
                              '完成并开始陪伴',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _QuickStepCard extends StatelessWidget {
  const _QuickStepCard({
    required this.step,
    required this.title,
    required this.subtitle,
    required this.done,
    this.trailing,
  });

  final String step;
  final String title;
  final String subtitle;
  final bool done;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done
                  ? DirectionATokens.warmAmber
                  : DirectionATokens.warmMist,
            ),
            child: done
                ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
                : Text(
                    step,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: DirectionATokens.charcoalSub,
                    ),
                  ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: DirectionATokens.graphiteInk,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: DirectionATokens.mutedStone,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 6),
            trailing!,
          ],
        ],
      ),
    );
  }
}
