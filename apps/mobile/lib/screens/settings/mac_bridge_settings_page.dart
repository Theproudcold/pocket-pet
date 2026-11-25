import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/mac_bridge_client.dart';
import '../../theme/direction_a_theme.dart';
import 'settings_widgets.dart';

// 二级设置页：Mac 协同（整合未配对快速连接与已配对状态管理、语音转写引擎与连接自检）
class MacBridgeSettingsPage extends StatefulWidget {
  const MacBridgeSettingsPage({
    super.key,
    required this.dataListenable,
  });

  final ValueListenable<SettingsViewData> dataListenable;

  @override
  State<MacBridgeSettingsPage> createState() => _MacBridgeSettingsPageState();
}

class _MacBridgeSettingsPageState extends State<MacBridgeSettingsPage> {
  final TextEditingController _pairCtrl = TextEditingController();
  late final TextEditingController _urlCtrl;
  late final TextEditingController _tsCtrl;
  late final TextEditingController _tokenCtrl;

  bool _editingConfig = false;
  bool _manualExpanded = false;
  bool _probing = false;
  String? _probeFeedback;
  bool _checkingDiagnostics = false;
  MacBridgeDiagnostics? _lastDiagnostics;
  String? _diagnosticsError;
  bool _rotatingToken = false;
  String? _rotateFeedback;

  @override
  void initState() {
    super.initState();
    final cfg = widget.dataListenable.value.macBridgeConfig;
    _urlCtrl = TextEditingController(text: cfg?.baseUrl ?? '');
    _tsCtrl = TextEditingController(text: cfg?.tailscaleUrl ?? '');
    _tokenCtrl = TextEditingController(text: cfg?.bearerToken ?? '');
  }

  @override
  void dispose() {
    _pairCtrl.dispose();
    _urlCtrl.dispose();
    _tsCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  void _syncControllersFromConfig(MacBridgeConfig? cfg) {
    _urlCtrl.text = cfg?.baseUrl ?? '';
    _tsCtrl.text = cfg?.tailscaleUrl ?? '';
    _tokenCtrl.text = cfg?.bearerToken ?? '';
  }

  void _applyPairingCode(String raw) {
    final parsed = MacBridgeConfig.tryParsePairingInput(raw);
    if (parsed == null) {
      setState(() {
        _probeFeedback = '未识别配对链接，请粘贴 pocketpet://pair?... 或配对 JSON';
      });
      return;
    }
    _urlCtrl.text = parsed.baseUrl;
    _tsCtrl.text = parsed.tailscaleUrl ?? '';
    _tokenCtrl.text = parsed.bearerToken;
    setState(() {
      _probeFeedback = '已解析配对信息，点击「连接 Mac」即可建立协同';
    });
  }

  MacBridgeConfig _buildDraft(MacBridgeConfig? current) => MacBridgeConfig(
        baseUrl: _urlCtrl.text.trim(),
        tailscaleUrl: _tsCtrl.text.trim().isEmpty ? null : _tsCtrl.text.trim(),
        bearerToken: _tokenCtrl.text.trim(),
        bridgeId: current?.bridgeId,
        sttProvider: current?.sttProvider ?? 'cloud',
        enabled: true,
      );

  Future<void> _confirmAndRotateToken(SettingsViewData data) async {
    final onRotate = data.onRotateMacBridgeToken;
    if (onRotate == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: DirectionATokens.canvasPorcelain,
        title: const Text('轮换配对密钥'),
        content: const Text(
          '轮换后，Mac 端会立即吊销旧密钥并断开其他已连接的旧设备；本机将自动保存新密钥并无缝重连。是否继续？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('mac_bridge_rotate_confirm'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: DirectionATokens.warmAmber,
            ),
            child: const Text('确认轮换'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _rotatingToken = true;
      _rotateFeedback = null;
    });
    final res = await onRotate();
    if (!mounted) return;
    setState(() {
      _rotatingToken = false;
      _rotateFeedback = res.message;
      if (res.ok) {
        _syncControllersFromConfig(widget.dataListenable.value.macBridgeConfig);
      }
    });
  }

  Future<void> _savePairing(SettingsViewData data) async {
    final onSave = data.onSaveMacBridgeConfig;
    if (onSave == null) return;
    final draft = _buildDraft(data.macBridgeConfig);
    if (!draft.isConfigured) {
      setState(() {
        _manualExpanded = true;
        _probeFeedback = '请先粘贴配对链接，或展开手动填写局域网地址与密钥';
      });
      return;
    }
    await onSave(draft);
    if (!mounted) return;
    setState(() {
      _editingConfig = false;
      _probeFeedback = null;
    });
  }

  Widget _buildPairingForm(SettingsViewData data, {required bool isReEdit}) {
    return SettingsCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            isReEdit ? '修改连接配置' : '连接你的 Mac',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: DirectionATokens.graphiteInk,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            '在 Mac 终端启动桥接服务后，复制配对链接粘贴到下方即可自动完成配对。',
            style: TextStyle(
              fontSize: 12,
              color: DirectionATokens.mutedStone,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('mac_pair_code_input'),
            controller: _pairCtrl,
            decoration: InputDecoration(
              hintText: '粘贴 pocketpet://pair?... 配对链接',
              hintStyle: const TextStyle(fontSize: 12.5),
              filled: true,
              fillColor: Colors.white,
              isDense: true,
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    key: const ValueKey('mac_pair_paste_clipboard'),
                    onPressed: () async {
                      final clip =
                          await Clipboard.getData(Clipboard.kTextPlain);
                      final text = clip?.text?.trim() ?? '';
                      if (text.isEmpty) {
                        setState(() {
                          _probeFeedback = '剪贴板为空，请先复制 Mac 输出的配对链接';
                        });
                        return;
                      }
                      _pairCtrl.text = text;
                      _applyPairingCode(text);
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                    ),
                    child: const Text(
                      '粘贴',
                      style: TextStyle(
                        fontSize: 12,
                        color: DirectionATokens.charcoalSub,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _applyPairingCode(_pairCtrl.text),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                    ),
                    child: const Text(
                      '解析',
                      style: TextStyle(
                        fontSize: 12,
                        color: DirectionATokens.warmAmber,
                      ),
                    ),
                  ),
                ],
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(
                  color: DirectionATokens.subtleLine,
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(
                  color: DirectionATokens.subtleLine,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(
                  color: DirectionATokens.graphiteInk,
                ),
              ),
            ),
            onSubmitted: _applyPairingCode,
          ),
          const SizedBox(height: 8),
          InkWell(
            key: const ValueKey('mac_manual_fields_toggle'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _manualExpanded = !_manualExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '手动填写地址与密钥',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: DirectionATokens.mutedStone,
                      ),
                    ),
                  ),
                  Icon(
                    _manualExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: DirectionATokens.mutedStone,
                  ),
                ],
              ),
            ),
          ),
          if (_manualExpanded) ...[
            const SizedBox(height: 6),
            TextField(
              key: const ValueKey('mac_base_url_input'),
              controller: _urlCtrl,
              decoration: InputDecoration(
                labelText: '局域网地址',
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
              controller: _tsCtrl,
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
              controller: _tokenCtrl,
              obscureText: true,
              decoration: InputDecoration(
                labelText: '配对密钥（Token）',
                hintText: 'pp_...',
                filled: true,
                fillColor: Colors.white,
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ],
          if (_probeFeedback != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: DirectionATokens.warmAmberSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _probeFeedback!,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: DirectionATokens.graphiteInk,
                  height: 1.4,
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              if (data.onProbeMacBridge != null) ...[
                Expanded(
                  child: OutlinedButton(
                    onPressed: _probing
                        ? null
                        : () async {
                            setState(() {
                              _probing = true;
                              _probeFeedback = '正在检测连通性…';
                            });
                            final res = await data.onProbeMacBridge!(
                              _buildDraft(data.macBridgeConfig),
                            );
                            if (!mounted) return;
                            setState(() {
                              _probing = false;
                              _probeFeedback = res.message;
                            });
                          },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: DirectionATokens.charcoalSub,
                      side: const BorderSide(
                        color: DirectionATokens.subtleLine,
                      ),
                      shape: const StadiumBorder(),
                      minimumSize: const Size(0, 42),
                    ),
                    child: Text(_probing ? '检测中…' : '测试连通'),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: FilledButton(
                  key: const ValueKey('mac_pair_save_button'),
                  onPressed: () => _savePairing(data),
                  style: FilledButton.styleFrom(
                    backgroundColor: DirectionATokens.graphiteInk,
                    shape: const StadiumBorder(),
                    minimumSize: const Size(0, 42),
                  ),
                  child: Text(isReEdit ? '保存并重连' : '连接 Mac'),
                ),
              ),
            ],
          ),
          if (isReEdit) ...[
            const SizedBox(height: 6),
            TextButton(
              onPressed: () => setState(() {
                _editingConfig = false;
                _probeFeedback = null;
              }),
              child: const Text(
                '取消修改',
                style: TextStyle(color: DirectionATokens.mutedStone),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildConnectedView(SettingsViewData data, MacBridgeConfig cfg) {
    final connected =
        data.macBridgeConnectionState == MacBridgeConnectionState.connected;
    final statusColor = connected
        ? DirectionATokens.warmAmber
        : DirectionATokens.mutedStone;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 4),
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
                        '${data.macBridgeConnectionState.label} · ${cfg.normalizedBaseUrl}',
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
              if (data.macBridgeError != null &&
                  data.macBridgeConnectionState ==
                      MacBridgeConnectionState.reconnecting)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    data.macBridgeError!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      color: DirectionATokens.warmAmber,
                    ),
                  ),
                ),
              SettingsSwitchRow(
                key: const ValueKey('switch_mac_bridge_enabled'),
                title: '启用 Mac 协同',
                subtitle: cfg.enabled
                    ? '实时同步 Agent 待拍板任务与桌边语音收音'
                    : '已暂停连线，当前为离线独立养宠模式',
                value: cfg.enabled,
                activeColor: DirectionATokens.warmAmber,
                onChanged: (_) => data.onToggleMacBridge(),
              ),
            ],
          ),
        ),

        const SizedBox(height: 18),
        const SettingsGroupHeader('语音识别引擎'),
        const SizedBox(height: 8),
        SettingsCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: SettingsPresetChip(
                      label: '云端识别',
                      selected: cfg.sttProvider != 'mlx_whisper',
                      onTap: () => data.onSwitchSttProvider?.call('cloud'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SettingsPresetChip(
                      label: 'Mac 本地离线',
                      selected: cfg.sttProvider == 'mlx_whisper',
                      onTap: () =>
                          data.onSwitchSttProvider?.call('mlx_whisper'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                '云端识别响应快；Mac 本地离线通过 mlx-whisper 在电脑端完成转写，语音不出局域网。',
                style: TextStyle(
                  fontSize: 11.5,
                  color: DirectionATokens.mutedStone,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 18),
        const SettingsGroupHeader('连接管理'),
        const SizedBox(height: 8),
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (data.onFetchMacBridgeDiagnostics != null) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              '连接自检',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: DirectionATokens.graphiteInk,
                              ),
                            ),
                          ),
                          OutlinedButton(
                            key: const ValueKey(
                              'mac_bridge_diagnostics_button',
                            ),
                            onPressed: _checkingDiagnostics
                                ? null
                                : () async {
                                    setState(() {
                                      _checkingDiagnostics = true;
                                      _diagnosticsError = null;
                                    });
                                    final diag = await data
                                        .onFetchMacBridgeDiagnostics!();
                                    if (!mounted) return;
                                    setState(() {
                                      _checkingDiagnostics = false;
                                      _lastDiagnostics = diag;
                                      if (diag == null) {
                                        _diagnosticsError =
                                            '未能拉取自检信息，请确认 Mac 桥接在线且密钥有效';
                                      }
                                    });
                                  },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: DirectionATokens.graphiteInk,
                              side: const BorderSide(
                                color: DirectionATokens.subtleLine,
                              ),
                              shape: const StadiumBorder(),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              minimumSize: const Size(0, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              _checkingDiagnostics ? '检测中…' : '一键自检',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ),
                        ],
                      ),
                      if (_lastDiagnostics != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          key: const ValueKey('mac_bridge_diagnostics_card'),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: DirectionATokens.warmMist
                                .withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '节点 ${_lastDiagnostics!.bridgeId} · 在线端 ${_lastDiagnostics!.connectedClients} · 活跃 Agent ${_lastDiagnostics!.activeAgentCount} · 待办 ${_lastDiagnostics!.pendingDecisionCount}\n'
                            'Mac 麦：${_lastDiagnostics!.canCaptureMacMic ? _lastDiagnostics!.recorderBackend : '未就绪'} · STT：${_lastDiagnostics!.sttProvider} · LLM：${_lastDiagnostics!.llmConfigured ? '已配 Key' : '离线规则兜底'}\n'
                            '已接入 Agent：${_lastDiagnostics!.configuredAgentsSummary}',
                            style: const TextStyle(
                              fontSize: 11,
                              height: 1.45,
                              color: DirectionATokens.charcoalSub,
                            ),
                          ),
                        ),
                      ] else if (_diagnosticsError != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          _diagnosticsError!,
                          style: const TextStyle(
                            fontSize: 11,
                            color: DirectionATokens.dangerCrimson,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SettingsDivider(),
              ],
              SettingsNavRow(
                title: '修改配对配置',
                onTap: () {
                  _syncControllersFromConfig(cfg);
                  setState(() {
                    _editingConfig = true;
                    _manualExpanded = true;
                    _probeFeedback = null;
                  });
                },
              ),
              if (data.onRotateMacBridgeToken != null) ...[
                const SettingsDivider(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '轮换配对密钥',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: DirectionATokens.graphiteInk,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  '吊销旧配对码并自动更新本机密钥',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: DirectionATokens.mutedStone,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton(
                            key: const ValueKey(
                              'mac_bridge_rotate_token_button',
                            ),
                            onPressed: _rotatingToken
                                ? null
                                : () => _confirmAndRotateToken(data),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: DirectionATokens.warmAmber,
                              side: BorderSide(
                                color: DirectionATokens.warmAmber
                                    .withValues(alpha: 0.45),
                              ),
                              shape: const StadiumBorder(),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              minimumSize: const Size(0, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              _rotatingToken ? '轮换中…' : '立即轮换',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ),
                        ],
                      ),
                      if (_rotateFeedback != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          _rotateFeedback!,
                          key: const ValueKey('mac_bridge_rotate_feedback'),
                          style: const TextStyle(
                            fontSize: 11,
                            color: DirectionATokens.charcoalSub,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (data.onDisconnectMacBridge != null) ...[
                const SettingsDivider(),
                InkWell(
                  key: const ValueKey('mac_bridge_disconnect_button'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () async {
                    await data.onDisconnectMacBridge?.call();
                    if (!mounted) return;
                    _syncControllersFromConfig(null);
                    setState(() {
                      _lastDiagnostics = null;
                      _diagnosticsError = null;
                      _editingConfig = false;
                    });
                  },
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      '解除配对',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: DirectionATokens.dangerCrimson,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SettingsViewData>(
      valueListenable: widget.dataListenable,
      builder: (context, data, _) {
        final cfg = data.macBridgeConfig;
        final configured = cfg != null && cfg.isConfigured;

        return SettingsSubpageScaffold(
          title: 'Mac 协同',
          child: (configured && !_editingConfig)
              ? _buildConnectedView(data, cfg)
              : _buildPairingForm(data, isReEdit: configured),
        );
      },
    );
  }
}
