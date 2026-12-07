import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/mac_bridge_client.dart';
import '../../theme/direction_a_theme.dart';
import '../../widgets/pairing_qr_card.dart';
import 'approval_rules_section.dart';
import 'settings_widgets.dart';

// 二级设置页：桌面连接器 / Mac 协同（配对、本机一键直连、Web 控制中心、AI 工具接入、开机常驻守护、语音引擎与连接自检）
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
  bool _discoveringLocal = false;
  String? _probeFeedback;
  bool _checkingDiagnostics = false;
  MacBridgeDiagnostics? _lastDiagnostics;
  String? _diagnosticsError;
  bool _rotatingToken = false;
  String? _rotateFeedback;

  bool _loadingIntegrations = false;
  String? _applyingTarget;
  List<BridgeIntegrationItem>? _integrations;
  String? _integrationsFeedback;
  bool _showOtherIntegrations = false;

  bool _loadingPairing = false;
  bool _showPairingQr = false;
  BridgePairingDetails? _pairingDetails;
  MacBridgeConfig? _clipboardCandidate;

  bool _serviceBusy = false;
  String? _serviceFeedback;
  BridgeServiceStatus? _serviceStatus;

  bool _syncingPet = false;
  String? _syncFeedback;

  bool _isDesktopData(SettingsViewData data) =>
      data.isDesktopMode ||
      data.capabilities.platform == 'macos' ||
      data.capabilities.platform == 'windows' ||
      data.capabilities.platform == 'linux';

  @override
  void initState() {
    super.initState();
    final data = widget.dataListenable.value;
    final cfg = data.macBridgeConfig;
    _urlCtrl = TextEditingController(text: cfg?.baseUrl ?? '');
    _tsCtrl = TextEditingController(text: cfg?.tailscaleUrl ?? '');
    _tokenCtrl = TextEditingController(text: cfg?.bearerToken ?? '');
    widget.dataListenable.addListener(_handleDataChanged);
    if (data.macBridgeConnectionState == MacBridgeConnectionState.connected) {
      unawaited(_loadIntegrations(data));
      if (_isDesktopData(data)) {
        unawaited(_loadPairingDetails(data));
      }
    } else if (!_isDesktopData(data) && (cfg == null || !cfg.isConfigured)) {
      unawaited(_probeClipboardForPairing());
    }
  }

  void _handleDataChanged() {
    if (!mounted) return;
    final data = widget.dataListenable.value;
    if (data.macBridgeConnectionState == MacBridgeConnectionState.connected) {
      if (_integrations == null && !_loadingIntegrations) {
        unawaited(_loadIntegrations(data));
      }
      if (_isDesktopData(data) &&
          _pairingDetails == null &&
          !_loadingPairing &&
          data.onFetchPairingDetails != null) {
        unawaited(_loadPairingDetails(data));
      }
    }
  }

  Future<void> _probeClipboardForPairing() async {
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final text = clip?.text?.trim() ?? '';
      if (text.isEmpty || !mounted) return;
      final parsed = MacBridgeConfig.tryParsePairingInput(text);
      if (parsed != null && mounted) {
        setState(() => _clipboardCandidate = parsed);
      }
    } catch (_) {
      // 忽略剪贴板权限或测试环境异常
    }
  }

  Future<void> _loadPairingDetails(SettingsViewData data) async {
    final fetcher = data.onFetchPairingDetails;
    if (fetcher == null || _loadingPairing) return;
    _loadingPairing = true;
    final details = await fetcher();
    if (!mounted) return;
    setState(() {
      _loadingPairing = false;
      if (details != null) {
        _pairingDetails = details;
      }
    });
  }

  @override
  void dispose() {
    widget.dataListenable.removeListener(_handleDataChanged);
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
      _probeFeedback = '已解析配对信息，点击「连接桌面连接器」即可建立协同';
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
          '轮换后，桌面连接器会立即吊销旧密钥并断开其他已连接的旧设备；本机将自动保存新密钥并无缝重连。是否继续？',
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

  Future<void> _handleAutoDiscover(SettingsViewData data) async {
    final fn = data.onAutoDiscoverLocalBridge;
    if (fn == null || _discoveringLocal) return;
    setState(() {
      _discoveringLocal = true;
      _probeFeedback = '正在自动检测并拉起本机桌面连接器…';
    });
    final res = await fn();
    if (!mounted) return;
    setState(() {
      _discoveringLocal = false;
      _probeFeedback = res.message;
      if (res.ok) {
        _editingConfig = false;
        _syncControllersFromConfig(widget.dataListenable.value.macBridgeConfig);
      }
    });
  }

  Future<void> _connectWithParsedConfig(
    SettingsViewData data,
    MacBridgeConfig parsed,
  ) async {
    final onSave = data.onSaveMacBridgeConfig;
    if (onSave == null) return;
    _urlCtrl.text = parsed.baseUrl;
    _tsCtrl.text = parsed.tailscaleUrl ?? '';
    _tokenCtrl.text = parsed.bearerToken;
    await onSave(parsed);
    if (!mounted) return;
    setState(() {
      _editingConfig = false;
      _clipboardCandidate = null;
      _probeFeedback = null;
    });
  }

  Future<void> _loadIntegrations(SettingsViewData data) async {
    final fn = data.onFetchBridgeIntegrations;
    if (fn == null || _loadingIntegrations) return;
    setState(() {
      _loadingIntegrations = true;
      _integrationsFeedback = null;
    });
    final list = await fn();
    if (!mounted) return;
    setState(() {
      _loadingIntegrations = false;
      if (list == null) {
        _integrationsFeedback = '未能读取 AI 工具接入列表，请确认连接器在线';
      } else {
        _integrations = list;
      }
    });
  }

  Future<void> _applyIntegration(SettingsViewData data, String target) async {
    final fn = data.onApplyBridgeIntegration;
    if (fn == null || _applyingTarget != null) return;
    setState(() {
      _applyingTarget = target;
      _integrationsFeedback = null;
    });
    final list = await fn(target);
    if (!mounted) return;
    setState(() {
      _applyingTarget = null;
      if (list == null) {
        _integrationsFeedback = '合并配置失败，请确认连接器在线且有权限写入配置目录';
      } else {
        _integrations = list;
        _integrationsFeedback = target == 'detected'
            ? '已安全接入本机已安装的 AI 工具并生成 .bak 备份（未污染未装目录）'
            : (target == 'all'
                ? '已安全合并全部 AI 工具配置并生成 .bak 备份'
                : '已安全合并 $target 配置并生成 .bak 备份');
      }
    });
  }

  Widget _buildPairingForm(SettingsViewData data, {required bool isReEdit}) {
    final isDesktop = data.isDesktopMode ||
        data.capabilities.platform == 'macos' ||
        data.capabilities.platform == 'windows' ||
        data.capabilities.platform == 'linux';

    return SettingsCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            isReEdit ? '修改连接配置' : (isDesktop ? '连接桌面连接器' : '连接你的 Mac'),
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: DirectionATokens.graphiteInk,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            isDesktop
                ? '点下方按钮即可自动启动并连上本机桌面连接器（无需打开终端）；连线后可一键接入本机已安装的 AI 工具并扫码配对手机。'
                : '在电脑端打开 Pocket Pet 桌面版或控制中心，扫码或复制配对链接后点下方按钮即可一键直连。',
            style: const TextStyle(
              fontSize: 12,
              color: DirectionATokens.mutedStone,
              height: 1.45,
            ),
          ),
          if (!isDesktop && _clipboardCandidate != null && !isReEdit) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('mac_bridge_clipboard_quick_pair_button'),
              onPressed: () =>
                  _connectWithParsedConfig(data, _clipboardCandidate!),
              icon: const Icon(Icons.bolt_rounded, size: 16),
              label: Text(
                '检测到剪贴板配对码 · 一键连接 (${_clipboardCandidate!.normalizedBaseUrl})',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: DirectionATokens.warmAmber,
                shape: const StadiumBorder(),
                minimumSize: const Size(0, 42),
              ),
            ),
          ],
          if (data.onAutoDiscoverLocalBridge != null) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('mac_bridge_auto_discover_button'),
              onPressed: _discoveringLocal
                  ? null
                  : () => _handleAutoDiscover(data),
              icon: const Icon(Icons.bolt_rounded, size: 16),
              label: Text(
                _discoveringLocal ? '正在启动并连接本机连接器…' : '一键启动并连接本机连接器',
              ),
              style: FilledButton.styleFrom(
                backgroundColor: DirectionATokens.warmAmber,
                shape: const StadiumBorder(),
                minimumSize: const Size(0, 42),
              ),
            ),
          ],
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
                          _probeFeedback = '剪贴板为空，请先复制连接器输出的配对链接';
                        });
                        return;
                      }
                      _pairCtrl.text = text;
                      final parsed = MacBridgeConfig.tryParsePairingInput(text);
                      if (parsed != null &&
                          !isReEdit &&
                          data.onSaveMacBridgeConfig != null) {
                        await _connectWithParsedConfig(data, parsed);
                      } else {
                        _applyPairingCode(text);
                      }
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                    ),
                    child: Text(
                      isReEdit ? '粘贴' : '粘贴直连',
                      style: const TextStyle(
                        fontSize: 12,
                        color: DirectionATokens.warmAmber,
                        fontWeight: FontWeight.w600,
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
                        color: DirectionATokens.charcoalSub,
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
                labelText: '局域网 / 本机地址',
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
                  child: Text(
                    isReEdit
                        ? '保存并重连'
                        : (isDesktop ? '连接桌面连接器' : '连接 Mac'),
                  ),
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
    final effectiveServiceStatus =
        _serviceStatus ?? _lastDiagnostics?.serviceStatus;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 4),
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
                title: '启用桌面连接器协同',
                subtitle: cfg.enabled
                    ? '实时同步 Agent 待拍板任务、跨端宠物快照与桌边语音收音'
                    : '已暂停连线，当前为离线独立养宠模式',
                value: cfg.enabled,
                activeColor: DirectionATokens.warmAmber,
                onChanged: (_) => data.onToggleMacBridge(),
              ),
              if (data.onOpenBridgeConsole != null ||
                  data.onSyncPetSnapshotNow != null) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (data.onOpenBridgeConsole != null)
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('mac_bridge_open_console_button'),
                          onPressed: () async {
                            await data.onOpenBridgeConsole?.call();
                          },
                          icon: const Icon(Icons.open_in_browser_rounded, size: 15),
                          label: const Text(
                            'Web 控制中心',
                            style: TextStyle(fontSize: 12),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: DirectionATokens.graphiteInk,
                            side: const BorderSide(
                              color: DirectionATokens.subtleLine,
                            ),
                            shape: const StadiumBorder(),
                            minimumSize: const Size(0, 36),
                          ),
                        ),
                      ),
                    if (data.onOpenBridgeConsole != null &&
                        data.onSyncPetSnapshotNow != null)
                      const SizedBox(width: 8),
                    if (data.onSyncPetSnapshotNow != null)
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('mac_bridge_sync_snapshot_button'),
                          onPressed: _syncingPet
                              ? null
                              : () async {
                                  setState(() {
                                    _syncingPet = true;
                                    _syncFeedback = null;
                                  });
                                  final res =
                                      await data.onSyncPetSnapshotNow!();
                                  if (!mounted) return;
                                  setState(() {
                                    _syncingPet = false;
                                    _syncFeedback = res.message;
                                  });
                                },
                          icon: const Icon(Icons.sync_rounded, size: 15),
                          label: Text(
                            _syncingPet ? '同步中…' : '同步宠物快照',
                            style: const TextStyle(fontSize: 12),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: DirectionATokens.warmAmber,
                            side: BorderSide(
                              color: DirectionATokens.warmAmber
                                  .withValues(alpha: 0.45),
                            ),
                            shape: const StadiumBorder(),
                            minimumSize: const Size(0, 36),
                          ),
                        ),
                      ),
                  ],
                ),
                if (_syncFeedback != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _syncFeedback!,
                    style: const TextStyle(
                      fontSize: 11,
                      color: DirectionATokens.charcoalSub,
                    ),
                  ),
                ],
              ],
              if (_isDesktopData(data) &&
                  connected &&
                  data.onFetchPairingDetails != null) ...[
                const SizedBox(height: 8),
                const SettingsDivider(height: 8),
                InkWell(
                  key: const ValueKey('mac_bridge_toggle_qr_button'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    setState(() => _showPairingQr = !_showPairingQr);
                    if (_showPairingQr && _pairingDetails == null) {
                      unawaited(_loadPairingDetails(data));
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.qr_code_2_rounded,
                          size: 16,
                          color: DirectionATokens.warmAmber,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            '手机扫码配对（内嵌二维码）',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: DirectionATokens.graphiteInk,
                            ),
                          ),
                        ),
                        Icon(
                          _showPairingQr
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: DirectionATokens.mutedStone,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showPairingQr) ...[
                  const SizedBox(height: 4),
                  if (_pairingDetails != null)
                    PairingQrCard(pairing: _pairingDetails!)
                  else
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        _loadingPairing ? '正在生成手机配对二维码…' : '暂未获取到配对二维码，请确认连接器在线',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: DirectionATokens.mutedStone,
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                ],
              ],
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
                      label: '本地离线',
                      selected: cfg.sttProvider == 'mlx_whisper',
                      onTap: () =>
                          data.onSwitchSttProvider?.call('mlx_whisper'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                '云端/自定义接口地址、模型、密钥及内置离线模型可在「设置 → 语音识别」统一配置并热同步；本地离线可通过 mlx-whisper 在电脑端完成转写。',
                style: TextStyle(
                  fontSize: 11.5,
                  color: DirectionATokens.mutedStone,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),

        if (data.onFetchBridgeIntegrations != null) ...[
          const SizedBox(height: 18),
          const SettingsGroupHeader('AI 工具一键接入'),
          const SizedBox(height: 8),
          Builder(
            builder: (context) {
              final allTools = _integrations;
              final hasInstalledSignal =
                  allTools != null && allTools.any((e) => e.installed);
              final primaryTools = allTools == null
                  ? const <BridgeIntegrationItem>[]
                  : (hasInstalledSignal
                      ? allTools
                          .where((e) => e.installed || e.configured)
                          .toList(growable: false)
                      : allTools);
              final otherTools = allTools == null || !hasInstalledSignal
                  ? const <BridgeIntegrationItem>[]
                  : allTools
                      .where((e) => !e.installed && !e.configured)
                      .toList(growable: false);
              final detectedAutoCount = allTools == null
                  ? 0
                  : allTools
                      .where((e) => e.autoConfigurable && e.installed)
                      .length;

              Widget buildToolRow(BridgeIntegrationItem item) {
                final badgeText = item.configured
                    ? '已接入'
                    : (item.installed ? '本机已安装' : '未配置');
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    item.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: DirectionATokens.graphiteInk,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: item.configured
                                        ? DirectionATokens.warmAmberSoft
                                        : DirectionATokens.warmMist,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Text(
                                    badgeText,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: item.configured
                                          ? DirectionATokens.warmAmber
                                          : (item.installed
                                              ? DirectionATokens.graphiteInk
                                              : DirectionATokens.mutedStone),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: DirectionATokens.mutedStone,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (item.autoConfigurable &&
                          data.onApplyBridgeIntegration != null) ...[
                        const SizedBox(width: 8),
                        OutlinedButton(
                          key: ValueKey('mac_bridge_apply_${item.id}'),
                          onPressed: _applyingTarget != null
                              ? null
                              : () => _applyIntegration(data, item.id),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: DirectionATokens.graphiteInk,
                            side: const BorderSide(
                              color: DirectionATokens.subtleLine,
                            ),
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            minimumSize: const Size(0, 30),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            _applyingTarget == item.id
                                ? '处理中…'
                                : (item.configured ? '重合并' : '接入'),
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              }

              return SettingsCard(
                key: const ValueKey('mac_bridge_integrations_card'),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '管理本机 AI 工具配置',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: DirectionATokens.graphiteInk,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                hasInstalledSignal
                                    ? '已自动识别本机安装工具，安全合并并生成 .bak 备份'
                                    : '安全合并并自动 .bak 备份，绝不写入明文密钥',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: DirectionATokens.mutedStone,
                                ),
                              ),
                            ],
                          ),
                        ),
                        OutlinedButton(
                          key: const ValueKey(
                            'mac_bridge_load_integrations_button',
                          ),
                          onPressed: _loadingIntegrations
                              ? null
                              : () => _loadIntegrations(data),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: DirectionATokens.graphiteInk,
                            side: const BorderSide(
                              color: DirectionATokens.subtleLine,
                            ),
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 6,
                            ),
                            minimumSize: const Size(0, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            _loadingIntegrations
                                ? '读取中…'
                                : (allTools == null ? '检测工具' : '刷新'),
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
                        if (allTools != null &&
                            data.onApplyBridgeIntegration != null) ...[
                          const SizedBox(width: 6),
                          if (detectedAutoCount > 0)
                            FilledButton(
                              key: const ValueKey(
                                'mac_bridge_apply_detected_integrations',
                              ),
                              onPressed: _applyingTarget != null
                                  ? null
                                  : () => _applyIntegration(data, 'detected'),
                              style: FilledButton.styleFrom(
                                backgroundColor: DirectionATokens.warmAmber,
                                shape: const StadiumBorder(),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 6,
                                ),
                                minimumSize: const Size(0, 32),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                _applyingTarget == 'detected'
                                    ? '写入中…'
                                    : '接入已装 ($detectedAutoCount)',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            )
                          else
                            FilledButton(
                              key: const ValueKey(
                                'mac_bridge_apply_all_integrations',
                              ),
                              onPressed: _applyingTarget != null
                                  ? null
                                  : () => _applyIntegration(data, 'all'),
                              style: FilledButton.styleFrom(
                                backgroundColor: DirectionATokens.graphiteInk,
                                shape: const StadiumBorder(),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 6,
                                ),
                                minimumSize: const Size(0, 32),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                _applyingTarget == 'all' ? '写入中…' : '全部接入',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            ),
                        ],
                      ],
                    ),
                    if (allTools != null) ...[
                      const SizedBox(height: 10),
                      for (var i = 0; i < primaryTools.length; i++) ...[
                        if (i > 0) const SettingsDivider(height: 6),
                        buildToolRow(primaryTools[i]),
                      ],
                      if (otherTools.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        InkWell(
                          key: const ValueKey(
                            'mac_bridge_toggle_other_integrations',
                          ),
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => setState(
                            () => _showOtherIntegrations =
                                !_showOtherIntegrations,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '查看其他 ${otherTools.length} 个兼容工具',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: DirectionATokens.mutedStone,
                                    ),
                                  ),
                                ),
                                Icon(
                                  _showOtherIntegrations
                                      ? Icons.keyboard_arrow_up_rounded
                                      : Icons.keyboard_arrow_down_rounded,
                                  size: 16,
                                  color: DirectionATokens.mutedStone,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (_showOtherIntegrations) ...[
                          for (var i = 0; i < otherTools.length; i++) ...[
                            if (i > 0) const SettingsDivider(height: 6),
                            buildToolRow(otherTools[i]),
                          ],
                        ],
                      ],
                    ],
                    if (_integrationsFeedback != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _integrationsFeedback!,
                        style: const TextStyle(
                          fontSize: 11,
                          color: DirectionATokens.charcoalSub,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ],

        if (data.onFetchApprovalRules != null)
          ApprovalRulesSection(
            bridgeConnected: data.macBridgeConnectionState ==
                MacBridgeConnectionState.connected,
            onFetchRules: data.onFetchApprovalRules!,
            onCreateRule: data.onCreateApprovalRule,
            onToggleRule: data.onToggleApprovalRule,
            onDeleteRule: data.onDeleteApprovalRule,
          ),

        if (data.onInstallDesktopService != null &&
            data.onUninstallDesktopService != null) ...[
          const SizedBox(height: 18),
          const SettingsGroupHeader('开机常驻守护'),
          const SizedBox(height: 8),
          SettingsCard(
            key: const ValueKey('mac_bridge_service_card'),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  effectiveServiceStatus?.summaryLabel ??
                      '支持 macOS launchd / Linux systemd / Windows 开机静默自启',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: DirectionATokens.graphiteInk,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey('mac_bridge_service_install_btn'),
                        onPressed: _serviceBusy
                            ? null
                            : () async {
                                setState(() {
                                  _serviceBusy = true;
                                  _serviceFeedback = null;
                                });
                                final res =
                                    await data.onInstallDesktopService!();
                                if (!mounted) return;
                                setState(() {
                                  _serviceBusy = false;
                                  _serviceStatus = res.status;
                                  _serviceFeedback = res.message;
                                });
                              },
                        style: FilledButton.styleFrom(
                          backgroundColor: DirectionATokens.graphiteInk,
                          shape: const StadiumBorder(),
                          minimumSize: const Size(0, 36),
                        ),
                        child: Text(
                          _serviceBusy ? '处理中…' : '启用开机自启',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        key: const ValueKey('mac_bridge_service_uninstall_btn'),
                        onPressed: _serviceBusy
                            ? null
                            : () async {
                                setState(() {
                                  _serviceBusy = true;
                                  _serviceFeedback = null;
                                });
                                final res =
                                    await data.onUninstallDesktopService!();
                                if (!mounted) return;
                                setState(() {
                                  _serviceBusy = false;
                                  _serviceStatus = res.status;
                                  _serviceFeedback = res.message;
                                });
                              },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: DirectionATokens.charcoalSub,
                          side: const BorderSide(
                            color: DirectionATokens.subtleLine,
                          ),
                          shape: const StadiumBorder(),
                          minimumSize: const Size(0, 36),
                        ),
                        child: const Text(
                          '移除开机自启',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_serviceFeedback != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _serviceFeedback!,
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
                                      if (diag?.serviceStatus != null) {
                                        _serviceStatus = diag!.serviceStatus;
                                      }
                                      if (diag == null) {
                                        _diagnosticsError =
                                            '未能拉取自检信息，请确认桌面连接器在线且密钥有效';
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
                            '节点 ${_lastDiagnostics!.bridgeId} (${_lastDiagnostics!.platform}) · 在线端 ${_lastDiagnostics!.connectedClients} · 活跃 Agent ${_lastDiagnostics!.activeAgentCount} · 待办 ${_lastDiagnostics!.pendingDecisionCount}\n'
                            '桌面麦：${_lastDiagnostics!.canCaptureMacMic ? _lastDiagnostics!.recorderBackend : '未就绪'} · STT：${_lastDiagnostics!.sttProvider} · LLM：${_lastDiagnostics!.llmConfigured ? '已配 Key' : '离线规则兜底'}\n'
                            '已接入 Agent：${_lastDiagnostics!.configuredAgentsSummary}'
                            '${_lastDiagnostics!.hasPetSnapshot ? '\n宠物快照同步：rev.${_lastDiagnostics!.petSnapshotRevision}' : ''}',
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
                      _integrations = null;
                      _serviceStatus = null;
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
        final isDesktop = data.isDesktopMode ||
            data.capabilities.platform == 'macos' ||
            data.capabilities.platform == 'windows' ||
            data.capabilities.platform == 'linux';

        return SettingsSubpageScaffold(
          title: isDesktop ? '桌面连接器' : 'Mac 协同',
          child: (configured && !_editingConfig)
              ? _buildConnectedView(data, cfg)
              : _buildPairingForm(data, isReEdit: configured),
        );
      },
    );
  }
}
