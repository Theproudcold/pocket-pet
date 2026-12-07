/// 语音转文字（STT）模式枚举
enum SttMode {
  localSherpa('local_sherpa', '内置离线'),
  customOpenAi('custom_openai', '自定义接口'),
  systemNative('system_native', '系统原生');

  const SttMode(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static SttMode fromWire(String? raw) {
    for (final mode in SttMode.values) {
      if (mode.wireValue == raw) return mode;
    }
    return SttMode.localSherpa;
  }
}

/// 离线模型下载镜像源
enum SttModelMirror {
  modelscope('modelscope', '国内镜像 (ModelScope)'),
  huggingface('huggingface', '官方源 (HuggingFace)');

  const SttModelMirror(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static SttModelMirror fromWire(String? raw) {
    for (final m in SttModelMirror.values) {
      if (m.wireValue == raw) return m;
    }
    return SttModelMirror.modelscope;
  }
}

/// 自定义 OpenAI 兼容 STT 服务商预设
class SttPreset {
  const SttPreset({
    required this.id,
    required this.label,
    required this.baseUrl,
    required this.model,
    required this.hint,
  });

  final String id;
  final String label;
  final String baseUrl;
  final String model;
  final String hint;

  static const List<SttPreset> catalog = [
    SttPreset(
      id: 'siliconflow',
      label: '硅基流动',
      baseUrl: 'https://api.siliconflow.cn/v1',
      model: 'FunAudioLLM/SenseVoiceSmall',
      hint: '国内直连低延迟，OpenAI 兼容接口，中英混说准确',
    ),
    SttPreset(
      id: 'groq',
      label: 'Groq',
      baseUrl: 'https://api.groq.com/openai/v1',
      model: 'whisper-large-v3-turbo',
      hint: 'Groq Whisper-large-v3-turbo 极速推理，填写 Groq API Key',
    ),
    SttPreset(
      id: 'openai',
      label: 'OpenAI',
      baseUrl: 'https://api.openai.com/v1',
      model: 'whisper-1',
      hint: '标准 OpenAI /audio/transcriptions 接口',
    ),
    SttPreset(
      id: 'local_server',
      label: '本机服务',
      baseUrl: 'http://127.0.0.1:8000/v1',
      model: 'Systran/faster-whisper-small',
      hint: '自建 Speaches / faster-whisper-server，本机回环免 API Key',
    ),
  ];
}

/// 跨端语音识别配置（sensitive customApiKey 独立存于原生加密仓，严禁进备份/日志）
class SttConfig {
  const SttConfig({
    this.mode = SttMode.localSherpa,
    this.language = 'auto',
    this.customBaseUrl = 'https://api.siliconflow.cn/v1',
    this.customModel = 'FunAudioLLM/SenseVoiceSmall',
    this.customApiKey = '',
    this.localModelDirOverride = '',
    this.modelDownloadMirror = SttModelMirror.modelscope,
  });

  final SttMode mode;
  final String language;
  final String customBaseUrl;
  final String customModel;
  final String customApiKey;
  final String localModelDirOverride;
  final SttModelMirror modelDownloadMirror;

  String get normalizedBaseUrl =>
      customBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  String get trimmedModel => customModel.trim();

  String get trimmedApiKey => customApiKey.trim();

  String get trimmedLanguage =>
      language.trim().isEmpty ? 'auto' : language.trim();

  String get trimmedModelDirOverride => localModelDirOverride.trim();

  /// 判断地址是否为本机回环（如本机 faster-whisper / speaches，允许免 API Key）
  bool get isLoopback {
    final uri = Uri.tryParse(normalizedBaseUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final host = uri.host.toLowerCase();
    return host == '127.0.0.1' || host == 'localhost' || host == '::1';
  }

  /// 自定义接口是否已具备可发起请求的基本凭据
  bool get hasValidCustomCredentials =>
      validateBaseUrl(normalizedBaseUrl) == null &&
      trimmedModel.isNotEmpty &&
      (trimmedApiKey.isNotEmpty || isLoopback);

  String? get apiKeyMasked {
    final k = trimmedApiKey;
    if (k.isEmpty) return null;
    if (k.length <= 8) return '***';
    return '${k.substring(0, 3)}***${k.substring(k.length - 4)}';
  }

  String summaryLabel({required bool localModelReady}) {
    switch (mode) {
      case SttMode.localSherpa:
        return localModelReady ? '内置离线 · 就绪' : '内置离线 · 待下载';
      case SttMode.customOpenAi:
        return hasValidCustomCredentials
            ? (trimmedModel.isNotEmpty ? trimmedModel : '自定义接口')
            : '自定义 · 待配置';
      case SttMode.systemNative:
        return '系统原生';
    }
  }

  static String? validateBaseUrl(String rawUrl) {
    final cleaned = rawUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleaned.isEmpty) return '请填写语音识别接口地址（Base URL）';
    final uri = Uri.tryParse(cleaned);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return '接口地址格式无效，请使用 http:// 或 https:// 开头';
    }
    return null;
  }

  SttConfig copyWith({
    SttMode? mode,
    String? language,
    String? customBaseUrl,
    String? customModel,
    String? customApiKey,
    String? localModelDirOverride,
    SttModelMirror? modelDownloadMirror,
  }) =>
      SttConfig(
        mode: mode ?? this.mode,
        language: language ?? this.language,
        customBaseUrl: customBaseUrl ?? this.customBaseUrl,
        customModel: customModel ?? this.customModel,
        customApiKey: customApiKey ?? this.customApiKey,
        localModelDirOverride:
            localModelDirOverride ?? this.localModelDirOverride,
        modelDownloadMirror: modelDownloadMirror ?? this.modelDownloadMirror,
      );

  Map<String, dynamic> toJson() => {
        'mode': mode.wireValue,
        'language': trimmedLanguage,
        'customBaseUrl': normalizedBaseUrl,
        'customModel': trimmedModel,
        'customApiKey': trimmedApiKey,
        'localModelDirOverride': trimmedModelDirOverride,
        'modelDownloadMirror': modelDownloadMirror.wireValue,
      };

  factory SttConfig.fromJson(Map<String, dynamic> json) {
    final baseUrl = (json['customBaseUrl'] as String?)?.trim();
    final model = (json['customModel'] as String?)?.trim();
    final lang = (json['language'] as String?)?.trim();
    return SttConfig(
      mode: SttMode.fromWire(json['mode'] as String?),
      language: (lang != null && lang.isNotEmpty) ? lang : 'auto',
      customBaseUrl: (baseUrl != null && baseUrl.isNotEmpty)
          ? baseUrl
          : 'https://api.siliconflow.cn/v1',
      customModel: (model != null && model.isNotEmpty)
          ? model
          : 'FunAudioLLM/SenseVoiceSmall',
      customApiKey: (json['customApiKey'] as String?)?.trim() ?? '',
      localModelDirOverride:
          (json['localModelDirOverride'] as String?)?.trim() ?? '',
      modelDownloadMirror:
          SttModelMirror.fromWire(json['modelDownloadMirror'] as String?),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SttConfig &&
      other.mode == mode &&
      other.language == language &&
      other.customBaseUrl == customBaseUrl &&
      other.customModel == customModel &&
      other.customApiKey == customApiKey &&
      other.localModelDirOverride == localModelDirOverride &&
      other.modelDownloadMirror == modelDownloadMirror;

  @override
  int get hashCode => Object.hash(
        mode,
        language,
        customBaseUrl,
        customModel,
        customApiKey,
        localModelDirOverride,
        modelDownloadMirror,
      );
}

/// 自定义 STT 接口连通测试结果
class SttTestResult {
  const SttTestResult({
    required this.ok,
    required this.message,
    this.latencyMs,
  });

  final bool ok;
  final String message;
  final int? latencyMs;
}

/// 统一 STT 语音转写输出
class SttTranscribeResult {
  const SttTranscribeResult({
    required this.ok,
    this.text = '',
    this.providerLabel = '',
    this.errorCode,
    this.message = '',
    this.durationMs = 0,
  });

  final bool ok;
  final String text;
  final String providerLabel;
  final String? errorCode;
  final String message;
  final int durationMs;
}
