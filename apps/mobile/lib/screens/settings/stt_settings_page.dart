import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/mac_bridge_client.dart';
import '../../services/stt/stt_config.dart';
import '../../services/stt/stt_model_manager.dart';
import '../../theme/direction_a_theme.dart';
import 'settings_widgets.dart';

// 二级设置页：语音识别（STT）
// 支持「内置离线 Sherpa-ONNX (SenseVoice-Small)」「自定义 OpenAI 兼容接口」与「系统原生兜底」三档切换
class SttSettingsPage extends StatefulWidget {
  const SttSettingsPage({
    super.key,
    required this.dataListenable,
  });

  final ValueListenable<SettingsViewData> dataListenable;

  @override
  State<SttSettingsPage> createState() => _SttSettingsPageState();
}

class _SttSettingsPageState extends State<SttSettingsPage> {
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _importDirCtrl;

  late SttMode _mode;
  late String _language;
  late SttModelMirror _mirror;
  bool _obscureKey = true;
  bool _showImportDir = false;
  bool _testing = false;
  bool _saving = false;
  bool _clearingKey = false;
  bool _downloading = false;
  bool _deletingModel = false;
  bool _importingDir = false;
  String? _feedback;
  bool _feedbackIsError = false;
  BridgeSttConfigSummary? _remoteSummary;

  @override
  void initState() {
    super.initState();
    final data = widget.dataListenable.value;
    final cfg = data.sttConfig;
    _mode = cfg.mode;
    _language = cfg.trimmedLanguage;
    _mirror = cfg.modelDownloadMirror;
    _baseUrlCtrl = TextEditingController(text: cfg.customBaseUrl);
    _modelCtrl = TextEditingController(text: cfg.customModel);
    _apiKeyCtrl = TextEditingController(text: cfg.customApiKey);
    _importDirCtrl = TextEditingController(text: cfg.localModelDirOverride);
    unawaited(data.onRefreshSttModelStatus?.call());
    unawaited(_refreshBridgeSttSummaryIfConnected());
  }

  @override
  void dispose() {
    _baseUrlCtrl.dispose();
    _modelCtrl.dispose();
    _apiKeyCtrl.dispose();
    _importDirCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshBridgeSttSummaryIfConnected() async {
    final data = widget.dataListenable.value;
    if (data.macBridgeConnectionState != MacBridgeConnectionState.connected) {
      return;
    }
    final fetcher = data.onFetchBridgeSttConfig;
    if (fetcher == null) return;
    final summary = await fetcher();
    if (!mounted || summary == null) return;
    setState(() => _remoteSummary = summary);
  }

  SttConfig _buildDraft({SttMode? overrideMode}) {
    final current = widget.dataListenable.value.sttConfig;
    return current.copyWith(
      mode: overrideMode ?? _mode,
      language: _language,
      customBaseUrl: _baseUrlCtrl.text.trim(),
      customModel: _modelCtrl.text.trim(),
      customApiKey: _apiKeyCtrl.text.trim(),
      localModelDirOverride: _importDirCtrl.text.trim(),
      modelDownloadMirror: _mirror,
    );
  }

  Future<void> _switchMode(SettingsViewData data, SttMode nextMode) async {
    if (_mode == nextMode) return;
    setState(() {
      _mode = nextMode;
      _feedback = null;
      _feedbackIsError = false;
    });
    final onSave = data.onSaveSttConfig;
    if (onSave == null) return;
    final res = await onSave(_buildDraft(overrideMode: nextMode));
    if (!mounted) return;
    setState(() {
      _feedback = res.message;
      _feedbackIsError = !res.ok;
    });
  }

  Future<void> _switchLanguage(SettingsViewData data, String nextLang) async {
    if (_language == nextLang) return;
    setState(() => _language = nextLang);
    final onSave = data.onSaveSttConfig;
    if (onSave != null) {
      await onSave(_buildDraft());
    }
  }

  Future<void> _switchMirror(SettingsViewData data, SttModelMirror m) async {
    if (_mirror == m) return;
    setState(() => _mirror = m);
    final onSave = data.onSaveSttConfig;
    if (onSave != null) {
      await onSave(_buildDraft());
    }
  }

  void _applyPreset(SttPreset preset) {
    setState(() {
      _baseUrlCtrl.text = preset.baseUrl;
      _modelCtrl.text = preset.model;
      _feedback = preset.hint;
      _feedbackIsError = false;
    });
  }

  Future<void> _pasteApiKeyFromClipboard() async {
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final text = clip?.text?.trim() ?? '';
      if (!mounted) return;
      if (text.isEmpty) {
        setState(() {
          _feedback = '剪贴板为空，请先复制 STT API Key';
          _feedbackIsError = true;
        });
        return;
      }
      setState(() {
        _apiKeyCtrl.text = text;
        _feedback = '已从剪贴板填入 API Key，可点击「测试连通」或「保存并启用」';
        _feedbackIsError = false;
      });
    } catch (_) {}
  }

  Future<void> _handleTestCustom(SettingsViewData data) async {
    final onTest = data.onTestSttConfig;
    if (onTest == null || _testing) return;
    final draft = _buildDraft(overrideMode: SttMode.customOpenAi);
    setState(() {
      _testing = true;
      _feedback = '正在测试 ${draft.trimmedModel} 语音转写连通性…';
      _feedbackIsError = false;
    });
    final res = await onTest(draft);
    if (!mounted) return;
    setState(() {
      _testing = false;
      _feedback = res.message;
      _feedbackIsError = !res.ok;
    });
  }

  Future<void> _handleSaveCustom(
    SettingsViewData data, {
    bool clearApiKey = false,
  }) async {
    final onSave = data.onSaveSttConfig;
    if (onSave == null || _saving || _clearingKey) return;
    final draft = _buildDraft(overrideMode: _mode);
    if (!clearApiKey && _mode == SttMode.customOpenAi) {
      final urlErr = SttConfig.validateBaseUrl(draft.customBaseUrl);
      if (urlErr != null) {
        setState(() {
          _feedback = urlErr;
          _feedbackIsError = true;
        });
        return;
      }
      if (draft.trimmedModel.isEmpty) {
        setState(() {
          _feedback = '请填写 STT 模型名称';
          _feedbackIsError = true;
        });
        return;
      }
      if (draft.trimmedApiKey.isEmpty &&
          !draft.isLoopback &&
          !(_remoteSummary?.hasApiKey ?? false)) {
        setState(() {
          _feedback = '远程 STT 接口需要填写 API Key（本机自建服务可留空）';
          _feedbackIsError = true;
        });
        return;
      }
    }

    setState(() {
      if (clearApiKey) {
        _clearingKey = true;
      } else {
        _saving = true;
      }
      _feedback = null;
      _feedbackIsError = false;
    });

    final res = await onSave(draft, clearApiKey: clearApiKey);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _clearingKey = false;
      if (clearApiKey) {
        _apiKeyCtrl.clear();
      }
      _feedback = res.message;
      _feedbackIsError = !res.ok;
    });
    if (res.ok) {
      await _refreshBridgeSttSummaryIfConnected();
    }
  }

  Future<void> _handleDownloadModel(SettingsViewData data) async {
    final downloader = data.onDownloadSttModel;
    if (downloader == null || _downloading) return;
    setState(() {
      _downloading = true;
      _feedback = '正在准备下载 SenseVoice-Small int8 离线模型…';
      _feedbackIsError = false;
    });
    final res = await downloader(_mirror);
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _feedback = res.message;
      _feedbackIsError = !res.ok;
    });
  }

  Future<void> _handleDeleteModel(SettingsViewData data) async {
    final deleter = data.onDeleteSttModel;
    if (deleter == null || _deletingModel) return;
    setState(() => _deletingModel = true);
    await deleter();
    if (!mounted) return;
    setState(() {
      _deletingModel = false;
      _feedback = '已删除本地离线模型并释放磁盘空间';
      _feedbackIsError = false;
    });
  }

  Future<void> _handleImportDir(SettingsViewData data) async {
    final importer = data.onImportSttModelDir;
    if (importer == null || _importingDir) return;
    final dirPath = _importDirCtrl.text.trim();
    if (dirPath.isEmpty) {
      setState(() {
        _feedback = '请先填写包含 model.int8.onnx 与 tokens.txt 的目录路径';
        _feedbackIsError = true;
      });
      return;
    }
    setState(() => _importingDir = true);
    final res = await importer(dirPath);
    if (!mounted) return;
    setState(() {
      _importingDir = false;
      _feedback = res.message;
      _feedbackIsError = !res.ok;
    });
  }

  Future<void> _handleClearImportDir(SettingsViewData data) async {
    _importDirCtrl.clear();
    final onSave = data.onSaveSttConfig;
    if (onSave != null) {
      final res = await onSave(_buildDraft().copyWith(localModelDirOverride: ''));
      if (!mounted) return;
      setState(() {
        _feedback = res.message;
        _feedbackIsError = !res.ok;
      });
    }
    await data.onRefreshSttModelStatus?.call();
  }

  Widget _buildLanguageRow(SettingsViewData data) {
    const langs = [
      (id: 'auto', label: '自动 (中英混说)'),
      (id: 'zh', label: '中文优先'),
      (id: 'en', label: '英文优先'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '识别语种偏好',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: DirectionATokens.charcoalSub,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (var i = 0; i < langs.length; i++) ...[
              Expanded(
                child: SettingsPresetChip(
                  key: ValueKey('stt_lang_${langs[i].id}'),
                  label: langs[i].label,
                  selected: _language == langs[i].id,
                  onTap: () => _switchLanguage(data, langs[i].id),
                ),
              ),
              if (i < langs.length - 1) const SizedBox(width: 8),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildFeedbackBanner() {
    if (_feedback == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        key: const ValueKey('stt_feedback_box'),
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
    );
  }

  Widget _buildLocalSherpaSection(SettingsViewData data) {
    final status = data.sttModelStatus;
    final progressListenable = data.sttDownloadProgressListenable;
    final isDownloading = _downloading;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsGroupHeader('内置离线引擎（Sherpa-ONNX）'),
        const SizedBox(height: 8),
        SettingsCard(
          padding: const EdgeInsets.all(16),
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
                          SenseVoiceModelSpec.displayName,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.graphiteInk,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          '全离线推理 · 支持中英混说、自动标点与代码指令 · 约 226 MB',
                          style: TextStyle(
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
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: status.ready
                          ? DirectionATokens.warmAmberSoft
                          : DirectionATokens.warmMist,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      status.ready
                          ? '已就绪 · ${status.formattedSizeMb}'
                          : '待下载',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: status.ready
                            ? DirectionATokens.warmAmber
                            : DirectionATokens.mutedStone,
                      ),
                    ),
                  ),
                ],
              ),
              if (status.directoryPath.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  status.isCustomDirectory
                      ? '自定义模型目录：${status.directoryPath}'
                      : '存储位置：${status.directoryPath}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: DirectionATokens.mutedStone,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (!status.ready) ...[
                const Text(
                  '下载源选择',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: DirectionATokens.charcoalSub,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: SettingsPresetChip(
                        key: const ValueKey('stt_mirror_modelscope'),
                        label: '国内镜像 (ModelScope)',
                        selected: _mirror == SttModelMirror.modelscope,
                        onTap: () =>
                            _switchMirror(data, SttModelMirror.modelscope),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SettingsPresetChip(
                        key: const ValueKey('stt_mirror_huggingface'),
                        label: '官方源 (HuggingFace)',
                        selected: _mirror == SttModelMirror.huggingface,
                        onTap: () =>
                            _switchMirror(data, SttModelMirror.huggingface),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              if (isDownloading) ...[
                if (progressListenable != null)
                  ValueListenableBuilder<SttModelDownloadProgress?>(
                    valueListenable: progressListenable,
                    builder: (context, progress, _) {
                      final frac = progress?.fraction;
                      final pct =
                          frac != null ? '${(frac * 100).round()}%' : '准备中…';
                      final receivedMb = ((progress?.receivedBytes ?? 0) /
                              (1024 * 1024))
                          .toStringAsFixed(1);
                      final totalMb = ((progress?.totalBytes ??
                                  SenseVoiceModelSpec.totalExpectedBytes) /
                              (1024 * 1024))
                          .toStringAsFixed(0);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LinearProgressIndicator(
                            value: frac,
                            backgroundColor: DirectionATokens.warmMist,
                            color: DirectionATokens.warmAmber,
                            minHeight: 6,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${progress?.stageLabel ?? '正在下载…'} · $receivedMb / $totalMb MB ($pct)',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: DirectionATokens.charcoalSub,
                            ),
                          ),
                        ],
                      );
                    },
                  )
                else
                  const LinearProgressIndicator(
                    backgroundColor: DirectionATokens.warmMist,
                    color: DirectionATokens.warmAmber,
                    minHeight: 6,
                  ),
                const SizedBox(height: 10),
                OutlinedButton(
                  key: const ValueKey('stt_cancel_download_button'),
                  onPressed: data.onCancelSttModelDownload,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: DirectionATokens.charcoalSub,
                    side: const BorderSide(color: DirectionATokens.subtleLine),
                    shape: const StadiumBorder(),
                    minimumSize: const Size(0, 40),
                  ),
                  child: const Text('取消下载'),
                ),
              ] else if (!status.ready) ...[
                FilledButton.icon(
                  key: const ValueKey('stt_download_model_button'),
                  onPressed: data.onDownloadSttModel == null
                      ? null
                      : () => _handleDownloadModel(data),
                  icon: const Icon(Icons.download_rounded, size: 16),
                  label: const Text('一键下载离线模型（~226 MB · SHA-256 校验）'),
                  style: FilledButton.styleFrom(
                    backgroundColor: DirectionATokens.graphiteInk,
                    shape: const StadiumBorder(),
                    minimumSize: const Size(0, 42),
                  ),
                ),
              ] else ...[
                Row(
                  children: [
                    if (status.isCustomDirectory)
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _handleClearImportDir(data),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: DirectionATokens.charcoalSub,
                            side: const BorderSide(
                              color: DirectionATokens.subtleLine,
                            ),
                            shape: const StadiumBorder(),
                            minimumSize: const Size(0, 40),
                          ),
                          child: const Text('切回默认内置目录'),
                        ),
                      )
                    else
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('stt_delete_model_button'),
                          onPressed: _deletingModel ||
                                  data.onDeleteSttModel == null
                              ? null
                              : () => _handleDeleteModel(data),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 16,
                            color: DirectionATokens.dangerCrimson,
                          ),
                          label: Text(
                            _deletingModel ? '清理中…' : '删除离线模型释放空间',
                            style: const TextStyle(
                              color: DirectionATokens.dangerCrimson,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(
                              color: DirectionATokens.dangerCrimson
                                  .withValues(alpha: 0.35),
                            ),
                            shape: const StadiumBorder(),
                            minimumSize: const Size(0, 40),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              const SettingsDivider(height: 8),
              const SizedBox(height: 8),
              _buildLanguageRow(data),
              const SizedBox(height: 12),
              InkWell(
                key: const ValueKey('stt_toggle_import_dir'),
                borderRadius: BorderRadius.circular(10),
                onTap: () => setState(() => _showImportDir = !_showImportDir),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '高级 · 手动导入本地模型目录',
                          style: TextStyle(
                            fontSize: 12,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                      ),
                      Icon(
                        _showImportDir
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: DirectionATokens.mutedStone,
                      ),
                    ],
                  ),
                ),
              ),
              if (_showImportDir) ...[
                const SizedBox(height: 6),
                TextField(
                  key: const ValueKey('stt_import_dir_input'),
                  controller: _importDirCtrl,
                  decoration: InputDecoration(
                    labelText: '本地模型文件夹绝对路径',
                    hintText: '需包含 model.int8.onnx（或 model.onnx）与 tokens.txt',
                    filled: true,
                    fillColor: Colors.white,
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  key: const ValueKey('stt_import_dir_button'),
                  onPressed: _importingDir || data.onImportSttModelDir == null
                      ? null
                      : () => _handleImportDir(data),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: DirectionATokens.graphiteInk,
                    side: const BorderSide(color: DirectionATokens.subtleLine),
                    shape: const StadiumBorder(),
                    minimumSize: const Size(0, 38),
                  ),
                  child: Text(_importingDir ? '校验导入中…' : '校验并导入目录'),
                ),
              ],
              _buildFeedbackBanner(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCustomOpenAiSection(SettingsViewData data) {
    final bridgeConnected =
        data.macBridgeConnectionState == MacBridgeConnectionState.connected;
    final savedCfg = data.sttConfig;
    final hasAnyKey = savedCfg.trimmedApiKey.isNotEmpty ||
        (_remoteSummary?.hasApiKey ?? false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsGroupHeader('快速选择兼容服务'),
        const SizedBox(height: 8),
        SettingsCard(
          padding: const EdgeInsets.all(14),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in SttPreset.catalog)
                SizedBox(
                  width: 112,
                  child: SettingsPresetChip(
                    key: ValueKey('stt_preset_${preset.id}'),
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
        const SettingsGroupHeader('自定义 OpenAI 兼容接口'),
        const SizedBox(height: 8),
        SettingsCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (bridgeConnected) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    _remoteSummary?.hasApiKey == true
                        ? '桌面连接器已连线 · 连接器已配置密钥 ${_remoteSummary!.apiKeyMasked ?? '***'}，保存后同步生效'
                        : '桌面连接器已连线 · 保存自定义 STT 后将同步至桌面连接器并热生效',
                    style: const TextStyle(
                      fontSize: 11,
                      color: DirectionATokens.warmAmber,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
              TextField(
                key: const ValueKey('stt_base_url_input'),
                controller: _baseUrlCtrl,
                decoration: InputDecoration(
                  labelText: '接口地址（Base URL）',
                  hintText: 'https://api.siliconflow.cn/v1',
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
                key: const ValueKey('stt_model_name_input'),
                controller: _modelCtrl,
                decoration: InputDecoration(
                  labelText: '模型名称（Model）',
                  hintText: 'FunAudioLLM/SenseVoiceSmall / whisper-1',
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
                key: const ValueKey('stt_api_key_input'),
                controller: _apiKeyCtrl,
                obscureText: _obscureKey,
                decoration: InputDecoration(
                  labelText: 'STT API Key',
                  hintText: 'sk-...（本机回环服务可留空）',
                  filled: true,
                  fillColor: Colors.white,
                  isDense: true,
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        key: const ValueKey('stt_api_key_paste_button'),
                        onPressed: _pasteApiKeyFromClipboard,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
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
              const SizedBox(height: 12),
              _buildLanguageRow(data),
              const SizedBox(height: 8),
              const Text(
                'STT 密钥独立加密存入本机安全仓（Keystore / Keychain / DPAPI），不与对话模型混用，也不会进入存档备份或日志。',
                style: TextStyle(
                  fontSize: 11,
                  color: DirectionATokens.mutedStone,
                  height: 1.4,
                ),
              ),
              _buildFeedbackBanner(),
              const SizedBox(height: 14),
              Row(
                children: [
                  if (data.onTestSttConfig != null) ...[
                    Expanded(
                      child: OutlinedButton(
                        key: const ValueKey('stt_test_button'),
                        onPressed:
                            _testing ? null : () => _handleTestCustom(data),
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
                      key: const ValueKey('stt_save_button'),
                      onPressed:
                          _saving ? null : () => _handleSaveCustom(data),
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
                  key: const ValueKey('stt_clear_key_button'),
                  onPressed: _clearingKey
                      ? null
                      : () => _handleSaveCustom(data, clearApiKey: true),
                  child: Text(
                    _clearingKey ? '清除中…' : '清除已保存的 STT Key',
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
      ],
    );
  }

  Widget _buildSystemNativeSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsGroupHeader('系统原生语音识别（可选兜底）'),
        const SizedBox(height: 8),
        SettingsCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Android 将唤起系统 RecognizerIntent，iOS 将调用 SFSpeechRecognizer。\n'
                '注意：部分国行 Android ROM 未预装语音识别服务时可能不可用；macOS / Windows 桌面端不支持系统原生语音通道。日常使用推荐上方「内置离线」或「自定义接口」。',
                style: TextStyle(
                  fontSize: 12,
                  color: DirectionATokens.charcoalSub,
                  height: 1.5,
                ),
              ),
              _buildFeedbackBanner(),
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
        final cfg = data.sttConfig;
        final statusLabel = _mode == SttMode.localSherpa
            ? (data.sttModelStatus.ready ? '离线就绪' : '待下载')
            : (_mode == SttMode.customOpenAi
                ? (cfg.hasValidCustomCredentials ? '已配置' : '待配置')
                : '系统原生');
        final isReady = (_mode == SttMode.localSherpa &&
                data.sttModelStatus.ready) ||
            (_mode == SttMode.customOpenAi && cfg.hasValidCustomCredentials);

        return SettingsSubpageScaffold(
          title: '语音识别',
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: isReady
                  ? DirectionATokens.warmAmberSoft
                  : DirectionATokens.warmMist,
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              statusLabel,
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
              const SettingsGroupHeader('识别引擎模式'),
              const SizedBox(height: 8),
              SettingsCard(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    for (var i = 0; i < SttMode.values.length; i++) ...[
                      Expanded(
                        child: SettingsPresetChip(
                          key: ValueKey('stt_mode_${SttMode.values[i].wireValue}'),
                          label: SttMode.values[i].label,
                          selected: _mode == SttMode.values[i],
                          onTap: () => _switchMode(data, SttMode.values[i]),
                        ),
                      ),
                      if (i < SttMode.values.length - 1)
                        const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 18),
              if (_mode == SttMode.localSherpa)
                _buildLocalSherpaSection(data)
              else if (_mode == SttMode.customOpenAi)
                _buildCustomOpenAiSection(data)
              else
                _buildSystemNativeSection(),
            ],
          ),
        );
      },
    );
  }
}
