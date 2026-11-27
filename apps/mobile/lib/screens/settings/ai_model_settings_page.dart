import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/ai_model_client.dart';
import '../../services/mac_bridge_client.dart';
import '../../theme/direction_a_theme.dart';
import 'settings_widgets.dart';

// 二级设置页：AI 大模型连接（OpenAI 兼容接口 / DeepSeek / OpenRouter / 本地 Ollama）
// 无论是否启动桌面连接器均可直接配置并测试；若已连上桌面连接器，保存时自动同步热生效。
class AiModelSettingsPage extends StatefulWidget {
  const AiModelSettingsPage({
    super.key,
    required this.dataListenable,
    this.onOpenConnectorPage,
  });

  final ValueListenable<SettingsViewData> dataListenable;
  final VoidCallback? onOpenConnectorPage;

  @override
  State<AiModelSettingsPage> createState() => _AiModelSettingsPageState();
}

class _AiModelSettingsPageState extends State<AiModelSettingsPage> {
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _apiKeyCtrl;

  bool _enabled = false;
  bool _obscureKey = true;
  bool _testing = false;
  bool _saving = false;
  bool _clearingKey = false;
  bool _discovering = false;
  String? _feedback;
  bool _feedbackIsError = false;
  BridgeAiConfigSummary? _remoteSummary;
  List<DiscoveredAiProvider> _discoveredProviders = const [];

  @override
  void initState() {
    super.initState();
    final cfg = widget.dataListenable.value.aiModelConfig;
    _baseUrlCtrl = TextEditingController(text: cfg.baseUrl);
    _modelCtrl = TextEditingController(text: cfg.model);
    _apiKeyCtrl = TextEditingController(text: cfg.apiKey);
    _enabled = cfg.enabled;
    _refreshBridgeAiSummaryIfConnected();
    // 桌面端自动静默探测本机免 Key 模型（Ollama / LM Studio），有即可一键零配置启用
    final data = widget.dataListenable.value;
    if ((data.isDesktopMode || data.capabilities.platform == 'macos') &&
        data.onDiscoverAiProviders != null) {
      unawaited(_discoverLocalModels(silent: true));
    }
  }

  @override
  void dispose() {
    _baseUrlCtrl.dispose();
    _modelCtrl.dispose();
    _apiKeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshBridgeAiSummaryIfConnected() async {
    final data = widget.dataListenable.value;
    if (data.macBridgeConnectionState != MacBridgeConnectionState.connected) {
      return;
    }
    final fetcher = data.onFetchBridgeAiConfig;
    if (fetcher == null) return;
    final summary = await fetcher();
    if (!mounted || summary == null) return;
    setState(() {
      _remoteSummary = summary;
      // 若本机尚未填写自定义配置，而桌面连接器已通过环境变量或磁盘配好，自动同步地址与模型名方便查看
      if (!data.aiModelConfig.hasValidCredentials && summary.llmReady) {
        if (summary.baseUrl.isNotEmpty) _baseUrlCtrl.text = summary.baseUrl;
        if (summary.model.isNotEmpty) _modelCtrl.text = summary.model;
      }
    });
  }

  AiModelConfig _buildDraft({bool? overrideEnabled}) {
    return AiModelConfig(
      baseUrl: _baseUrlCtrl.text.trim(),
      model: _modelCtrl.text.trim(),
      apiKey: _apiKeyCtrl.text.trim(),
      enabled: overrideEnabled ?? _enabled,
    );
  }

  void _applyPreset(AiModelPreset preset) {
    setState(() {
      _baseUrlCtrl.text = preset.baseUrl;
      _modelCtrl.text = preset.model;
      _feedback = preset.hint;
      _feedbackIsError = false;
    });
  }

  Future<void> _discoverLocalModels({bool silent = false}) async {
    final discover = widget.dataListenable.value.onDiscoverAiProviders;
    if (discover == null || _discovering) return;
    if (!silent) {
      setState(() {
        _discovering = true;
        _feedback = '正在探测本机 Ollama / LM Studio 免 Key 模型…';
        _feedbackIsError = false;
      });
    } else {
      _discovering = true;
    }
    final found = await discover();
    if (!mounted) return;
    setState(() {
      _discovering = false;
      _discoveredProviders = found;
      if (!silent) {
        if (found.isEmpty) {
          _feedback = '未检测到运行中的本机 Ollama / LM Studio，可在下方选择云端服务商并填写 API Key。';
          _feedbackIsError = false;
        } else {
          final first = found.first;
          _feedback = first.hint.isNotEmpty
              ? first.hint
              : '已发现 ${first.label}（${first.recommendedModel}），点下方模型即可一键免 Key 启用。';
          _feedbackIsError = false;
        }
      }
    });
  }

  Future<void> _activateDiscoveredModel(
    SettingsViewData data,
    DiscoveredAiProvider provider,
    String modelName,
  ) async {
    setState(() {
      _baseUrlCtrl.text = provider.baseUrl;
      _modelCtrl.text = modelName;
      if (provider.isLocalService) {
        _apiKeyCtrl.clear();
      }
      _enabled = true;
    });
    await _handleSave(data);
  }

  Future<void> _pasteApiKeyFromClipboard() async {
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final text = clip?.text?.trim() ?? '';
      if (!mounted) return;
      if (text.isEmpty) {
        setState(() {
          _feedback = '剪贴板为空，请先复制 API Key';
          _feedbackIsError = true;
        });
        return;
      }
      setState(() {
        _apiKeyCtrl.text = text;
        _feedback = '已从剪贴板填入 API Key，点击「保存并启用」即可生效';
        _feedbackIsError = false;
      });
    } catch (_) {
      // 忽略测试环境剪贴板异常
    }
  }

  Future<void> _handleTest(SettingsViewData data) async {
    final onTest = data.onTestAiModelConfig;
    if (onTest == null || _testing) return;
    final draft = _buildDraft(overrideEnabled: true);
    final urlErr = AiModelClient.validateBaseUrl(draft.baseUrl);
    if (urlErr != null) {
      setState(() {
        _feedback = urlErr;
        _feedbackIsError = true;
      });
      return;
    }
    setState(() {
      _testing = true;
      _feedback = '正在测试 ${draft.trimmedModel} 连通性…';
      _feedbackIsError = false;
    });
    final res = await onTest(draft);
    if (!mounted) return;
    setState(() {
      _testing = false;
      _feedbackIsError = !res.ok;
      _feedback = res.ok && res.replyPreview != null && res.replyPreview!.isNotEmpty
          ? '${res.message} · 回复：「${res.replyPreview}」'
          : res.message;
    });
  }

  Future<void> _handleSave(
    SettingsViewData data, {
    bool clearApiKey = false,
  }) async {
    final onSave = data.onSaveAiModelConfig;
    if (onSave == null || _saving) return;

    final baseUrl = _baseUrlCtrl.text.trim();
    final model = _modelCtrl.text.trim();
    final urlErr = AiModelClient.validateBaseUrl(baseUrl);
    if (urlErr != null) {
      setState(() {
        _feedback = urlErr;
        _feedbackIsError = true;
      });
      return;
    }
    if (model.isEmpty) {
      setState(() {
        _feedback = '请填写模型名称（如 gpt-4o-mini / deepseek-chat / qwen2.5:7b）';
        _feedbackIsError = true;
      });
      return;
    }

    final draft = AiModelConfig(
      baseUrl: baseUrl,
      model: model,
      apiKey: clearApiKey ? '' : _apiKeyCtrl.text.trim(),
      enabled: clearApiKey
          ? (_enabled && AiModelConfig(baseUrl: baseUrl).isLoopback)
          : (_enabled ||
              _apiKeyCtrl.text.trim().isNotEmpty ||
              AiModelConfig(baseUrl: baseUrl).isLoopback),
    );

    setState(() {
      if (clearApiKey) {
        _clearingKey = true;
      } else {
        _saving = true;
      }
      _feedback = null;
    });

    final res = await onSave(draft, clearApiKey: clearApiKey);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _clearingKey = false;
      _enabled = draft.enabled;
      if (clearApiKey) {
        _apiKeyCtrl.clear();
      }
      _feedback = res.message;
      _feedbackIsError = !res.ok;
    });
    if (res.ok) {
      await _refreshBridgeAiSummaryIfConnected();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SettingsViewData>(
      valueListenable: widget.dataListenable,
      builder: (context, data, _) {
        final bridgeConnected =
            data.macBridgeConnectionState == MacBridgeConnectionState.connected;
        final savedCfg = data.aiModelConfig;
        final hasAnyKey = savedCfg.trimmedApiKey.isNotEmpty ||
            (_remoteSummary?.apiKeyConfigured ?? false);
        final activeModelLabel = savedCfg.isReady
            ? savedCfg.trimmedModel
            : (_remoteSummary?.llmReady == true
                ? _remoteSummary!.model
                : '离线规则');
        final isReady =
            savedCfg.isReady || (_remoteSummary?.llmReady ?? false);

        return SettingsSubpageScaffold(
          title: 'AI 大模型',
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: isReady
                  ? DirectionATokens.warmAmberSoft
                  : DirectionATokens.warmMist,
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              isReady ? activeModelLabel : '离线规则',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: isReady
                    ? DirectionATokens.warmAmber
                    : DirectionATokens.mutedStone,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. 启用状态与同步说明
              SettingsCard(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SettingsSwitchRow(
                      key: const ValueKey('switch_ai_model_enabled'),
                      title: '启用 AI 大模型对话与意图理解',
                      subtitle: bridgeConnected
                          ? '已连上桌面连接器：保存后将同步热生效于桌边语音与跨端指令'
                          : '支持桌面端独立直连 OpenAI 兼容接口；关闭或断网时自动回落安全规则',
                      value: _enabled,
                      onChanged: (v) {
                        setState(() => _enabled = v);
                        final onSave = data.onSaveAiModelConfig;
                        if (onSave != null && savedCfg.hasValidCredentials) {
                          unawaited(_handleSave(data));
                        }
                      },
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Container(
                            width: 6.5,
                            height: 6.5,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: bridgeConnected
                                  ? DirectionATokens.warmAmber
                                  : DirectionATokens.mutedStone,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              bridgeConnected
                                  ? (_remoteSummary?.apiKeyConfigured == true
                                      ? '桌面连接器同步中 · 已配密钥 ${_remoteSummary!.apiKeyMasked ?? '***'}'
                                      : '桌面连接器在线 · 保存配置后自动同步写入本机 0600 配置')
                                  : '当前为桌面端直连模式（无需启动连接器即可对话；高危操作仍须手动确认）',
                              style: const TextStyle(
                                fontSize: 11,
                                color: DirectionATokens.mutedStone,
                                height: 1.35,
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
              Row(
                children: [
                  const Expanded(child: SettingsGroupHeader('快速选择服务商')),
                  if (data.onDiscoverAiProviders != null)
                    TextButton.icon(
                      key: const ValueKey('ai_discover_local_button'),
                      onPressed: _discovering
                          ? null
                          : () => _discoverLocalModels(silent: false),
                      icon: const Icon(Icons.radar_rounded, size: 14),
                      label: Text(
                        _discovering ? '探测中…' : '自动探测本机模型',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: DirectionATokens.warmAmber,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (_discoveredProviders.isNotEmpty) ...[
                SettingsCard(
                  key: const ValueKey('ai_discovered_providers_card'),
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '已发现本机免 Key 模型（点击一键启用）',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.warmAmber,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final provider in _discoveredProviders)
                            for (final model in (provider.models.isNotEmpty
                                    ? provider.models.take(4)
                                    : [provider.recommendedModel])
                                .where((m) => m.isNotEmpty))
                              ActionChip(
                                key: ValueKey(
                                  'ai_discovered_${provider.id}_$model',
                                ),
                                backgroundColor: DirectionATokens.warmAmberSoft,
                                side: BorderSide(
                                  color: DirectionATokens.warmAmber
                                      .withValues(alpha: 0.35),
                                ),
                                label: Text(
                                  '${provider.label} · $model',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: DirectionATokens.graphiteInk,
                                  ),
                                ),
                                onPressed: _saving
                                    ? null
                                    : () => _activateDiscoveredModel(
                                          data,
                                          provider,
                                          model,
                                        ),
                              ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              SettingsCard(
                padding: const EdgeInsets.all(14),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in AiModelPreset.catalog)
                      SizedBox(
                        width: 112,
                        child: SettingsPresetChip(
                          key: ValueKey('ai_preset_${preset.id}'),
                          label: preset.label,
                          selected: _baseUrlCtrl.text
                                  .trim()
                                  .replaceAll(RegExp(r'/+$'), '') ==
                              preset.baseUrl,
                          onTap: () => _applyPreset(preset),
                        ),
                      ),
                  ],
                ),
              ),

              const SizedBox(height: 18),
              const SettingsGroupHeader('接口与密钥配置'),
              const SizedBox(height: 8),
              SettingsCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: const ValueKey('ai_base_url_input'),
                      controller: _baseUrlCtrl,
                      decoration: InputDecoration(
                        labelText: '接口地址（OpenAI 兼容 Base URL）',
                        hintText: 'https://api.openai.com/v1',
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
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
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const ValueKey('ai_model_name_input'),
                      controller: _modelCtrl,
                      decoration: InputDecoration(
                        labelText: '模型名称（Model）',
                        hintText: 'gpt-4o-mini / deepseek-chat / qwen2.5:7b',
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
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
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const ValueKey('ai_api_key_input'),
                      controller: _apiKeyCtrl,
                      obscureText: _obscureKey,
                      decoration: InputDecoration(
                        labelText: 'API Key',
                        hintText: _remoteSummary?.apiKeyConfigured == true &&
                                _apiKeyCtrl.text.isEmpty
                            ? '连接器已保存 ${_remoteSummary!.apiKeyMasked ?? '***'}（留空保持不变）'
                            : 'sk-...（本机 Ollama 可留空）',
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        suffixIcon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              key: const ValueKey('ai_api_key_paste_button'),
                              onPressed: _pasteApiKeyFromClipboard,
                              style: TextButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                minimumSize: const Size(0, 32),
                              ),
                              child: const Text(
                                '粘贴',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: DirectionATokens.warmAmber,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: _obscureKey ? '显示密钥' : '隐藏密钥',
                              onPressed: () =>
                                  setState(() => _obscureKey = !_obscureKey),
                              icon: Icon(
                                _obscureKey
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                size: 18,
                                color: DirectionATokens.mutedStone,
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
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'API Key 仅保存在本机数据库与 0600 权限配置文件中，存档备份与运行日志均会自动剥离密钥。',
                      style: TextStyle(
                        fontSize: 11,
                        color: DirectionATokens.mutedStone,
                        height: 1.4,
                      ),
                    ),
                    if (_feedback != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        key: const ValueKey('ai_model_feedback_box'),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: _feedbackIsError
                              ? DirectionATokens.dangerSoft
                              : DirectionATokens.warmAmberSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _feedback!,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: _feedbackIsError
                                ? DirectionATokens.dangerCrimson
                                : DirectionATokens.graphiteInk,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        if (data.onTestAiModelConfig != null) ...[
                          Expanded(
                            child: OutlinedButton(
                              key: const ValueKey('ai_model_test_button'),
                              onPressed:
                                  _testing ? null : () => _handleTest(data),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: DirectionATokens.charcoalSub,
                                side: const BorderSide(
                                  color: DirectionATokens.subtleLine,
                                ),
                                shape: const StadiumBorder(),
                                minimumSize: const Size(0, 42),
                              ),
                              child: Text(_testing ? '测试中…' : '测试连通'),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: FilledButton(
                            key: const ValueKey('ai_model_save_button'),
                            onPressed:
                                _saving ? null : () => _handleSave(data),
                            style: FilledButton.styleFrom(
                              backgroundColor: DirectionATokens.graphiteInk,
                              shape: const StadiumBorder(),
                              minimumSize: const Size(0, 42),
                            ),
                            child: Text(_saving ? '保存中…' : '保存并启用'),
                          ),
                        ),
                      ],
                    ),
                    if (hasAnyKey) ...[
                      const SizedBox(height: 6),
                      TextButton(
                        key: const ValueKey('ai_model_clear_key_button'),
                        onPressed: _clearingKey
                            ? null
                            : () => _handleSave(data, clearApiKey: true),
                        child: Text(
                          _clearingKey ? '清除中…' : '清除已保存的 API Key',
                          style: const TextStyle(
                            fontSize: 12,
                            color: DirectionATokens.dangerCrimson,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              if (widget.onOpenConnectorPage != null) ...[
                const SizedBox(height: 18),
                const SettingsGroupHeader('AI 编程工具协同'),
                const SizedBox(height: 8),
                SettingsCard(
                  child: SettingsNavRow(
                    key: const ValueKey('ai_page_open_connector_entry'),
                    title: '接入 Claude / Codex / Cursor 等 Agent',
                    subtitle: '前往桌面连接器一键合并 Hooks 与 MCP 配置，让釉丸实时伴工并接管审批',
                    trailingText: bridgeConnected ? '已连线' : '去配置',
                    trailingColor: bridgeConnected
                        ? DirectionATokens.warmAmber
                        : null,
                    dotColor: bridgeConnected
                        ? DirectionATokens.warmAmber
                        : null,
                    onTap: widget.onOpenConnectorPage,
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
