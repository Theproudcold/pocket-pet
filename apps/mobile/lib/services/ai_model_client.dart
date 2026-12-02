import 'dart:convert';

import '../protocol/models.dart';
import 'app_logger.dart';
import 'mac_bridge_client.dart';
import 'mac_bridge_transport_stub.dart'
    if (dart.library.io) 'mac_bridge_transport_io.dart';

export 'mac_bridge_client.dart' show DiscoveredAiProvider;

/// OpenAI 兼容 AI 大模型连接配置（持久化于本机 app_preferences，严禁导出至存档备份或日志）
class AiModelConfig {
  const AiModelConfig({
    this.baseUrl = 'https://api.openai.com/v1',
    this.model = 'gpt-4o-mini',
    this.apiKey = '',
    this.enabled = false,
  });

  final String baseUrl;
  final String model;
  final String apiKey;
  final bool enabled;

  String get normalizedBaseUrl => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  String get trimmedModel => model.trim();

  String get trimmedApiKey => apiKey.trim();

  /// 判断地址是否为本机回环（如本地 Ollama / LM Studio，允许不填 API Key）
  bool get isLoopback {
    final uri = Uri.tryParse(normalizedBaseUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final host = uri.host.toLowerCase();
    return host == '127.0.0.1' || host == 'localhost' || host == '::1';
  }

  /// 是否已满足发起请求的基本条件（本机回环可免密钥，远程服务必须有 API Key）
  bool get hasValidCredentials =>
      normalizedBaseUrl.isNotEmpty &&
      trimmedModel.isNotEmpty &&
      (trimmedApiKey.isNotEmpty || isLoopback);

  /// 当前是否已启用且可直接用于 AI 对话与意图分流
  bool get isReady => enabled && hasValidCredentials;

  String? get apiKeyMasked {
    final k = trimmedApiKey;
    if (k.isEmpty) return null;
    if (k.length <= 8) return '***';
    return '${k.substring(0, 3)}***${k.substring(k.length - 4)}';
  }

  String get summaryLabel {
    if (isReady) return trimmedModel;
    if (hasValidCredentials && !enabled) return '已暂停';
    return '离线规则';
  }

  AiModelConfig copyWith({
    String? baseUrl,
    String? model,
    String? apiKey,
    bool? enabled,
  }) =>
      AiModelConfig(
        baseUrl: baseUrl ?? this.baseUrl,
        model: model ?? this.model,
        apiKey: apiKey ?? this.apiKey,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson() => {
        'baseUrl': normalizedBaseUrl,
        'model': trimmedModel,
        'apiKey': trimmedApiKey,
        'enabled': enabled,
      };

  factory AiModelConfig.fromJson(Map<String, dynamic> json) => AiModelConfig(
        baseUrl: (json['baseUrl'] as String?)?.trim().isNotEmpty == true
            ? (json['baseUrl'] as String).trim()
            : 'https://api.openai.com/v1',
        model: (json['model'] as String?)?.trim().isNotEmpty == true
            ? (json['model'] as String).trim()
            : 'gpt-4o-mini',
        apiKey: (json['apiKey'] as String?)?.trim() ?? '',
        enabled: (json['enabled'] as bool?) ?? false,
      );

  @override
  bool operator ==(Object other) =>
      other is AiModelConfig &&
      other.baseUrl == baseUrl &&
      other.model == model &&
      other.apiKey == apiKey &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(baseUrl, model, apiKey, enabled);
}

/// 常用 OpenAI 兼容服务预设
class AiModelPreset {
  const AiModelPreset({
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

  static const List<AiModelPreset> catalog = [
    AiModelPreset(
      id: 'deepseek',
      label: 'DeepSeek',
      baseUrl: 'https://api.deepseek.com/v1',
      model: 'deepseek-chat',
      hint: '高性价比中文理解，填写 DeepSeek API Key 即可使用',
    ),
    AiModelPreset(
      id: 'openai',
      label: 'OpenAI',
      baseUrl: 'https://api.openai.com/v1',
      model: 'gpt-4o-mini',
      hint: '标准 OpenAI 接口，响应快且原生支持结构化 JSON',
    ),
    AiModelPreset(
      id: 'qwen',
      label: '通义千问',
      baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
      model: 'qwen-plus',
      hint: '阿里云百炼 OpenAI 兼容接口，中文自然流畅',
    ),
    AiModelPreset(
      id: 'moonshot',
      label: 'Kimi',
      baseUrl: 'https://api.moonshot.cn/v1',
      model: 'moonshot-v1-8k',
      hint: 'Moonshot OpenAI 兼容接口，长文本与中文理解出色',
    ),
    AiModelPreset(
      id: 'openrouter',
      label: 'OpenRouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      model: 'openai/gpt-4o-mini',
      hint: '聚合 Claude / Gemini / GPT 多模型统一入口',
    ),
    AiModelPreset(
      id: 'ollama',
      label: '本地 Ollama',
      baseUrl: 'http://127.0.0.1:11434/v1',
      model: 'qwen2.5:7b',
      hint: '完全离线本机推理，无需 API Key，数据不出本机',
    ),
    AiModelPreset(
      id: 'lmstudio',
      label: 'LM Studio',
      baseUrl: 'http://127.0.0.1:1234/v1',
      model: 'local-model',
      hint: '本机 LM Studio 服务直连，无需 API Key',
    ),
  ];
}

/// AI 模型连通性测试结果
class AiModelTestResult {
  const AiModelTestResult({
    required this.ok,
    required this.message,
    this.latencyMs,
    this.replyPreview,
  });

  final bool ok;
  final String message;
  final int? latencyMs;
  final String? replyPreview;
}

/// OpenAI 兼容直连客户端：
/// 在未启动桌面连接器时，仍可在桌面端与移动端直接调用用户配置的 AI 大模型进行对话与意图理解；
/// 始终严格守住高危 / 极高危审批防误触红线（禁止 AI 或语音自动批准高危操作）。
class AiModelClient {
  AiModelClient({MacBridgeTransport? transport})
      : _transport = transport ?? createDefaultMacBridgeTransport();

  final MacBridgeTransport _transport;

  /// 验证 Base URL 格式是否合法
  static String? validateBaseUrl(String rawUrl) {
    final cleaned = rawUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleaned.isEmpty) return '请填写 AI 接口地址（Base URL）';
    final uri = Uri.tryParse(cleaned);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return '接口地址格式无效，请使用 http:// 或 https:// 开头';
    }
    return null;
  }

  /// 按中文理解与轻量化体验挑选本地模型首推项
  static String pickPreferredLocalModel(List<String> models, String fallback) {
    if (models.isEmpty) return fallback;
    final patterns = [
      RegExp(r'^qwen3', caseSensitive: false),
      RegExp(r'^qwen2\.5', caseSensitive: false),
      RegExp(r'^qwen', caseSensitive: false),
      RegExp(r'^deepseek', caseSensitive: false),
      RegExp(r'^glm', caseSensitive: false),
      RegExp(r'^llama3', caseSensitive: false),
      RegExp(r'^gemma', caseSensitive: false),
      RegExp(r'^mistral', caseSensitive: false),
    ];
    for (final p in patterns) {
      for (final m in models) {
        if (p.hasMatch(m)) return m;
      }
    }
    return models.first;
  }

  /// 直接探测本机免 Key 模型服务（Ollama 11434 / LM Studio 1234），不依赖桌面连接器
  Future<List<DiscoveredAiProvider>> discoverLocalProviders({
    Duration timeout = const Duration(milliseconds: 1400),
  }) async {
    final results = await Future.wait<DiscoveredAiProvider?>([
      _probeLocalOllama(timeout),
      _probeLocalLmStudio(timeout),
    ]);
    return results.whereType<DiscoveredAiProvider>().toList(growable: false);
  }

  Future<DiscoveredAiProvider?> _probeLocalOllama(Duration timeout) async {
    try {
      final res = await _transport.request(
        method: 'GET',
        uri: Uri.parse('http://127.0.0.1:11434/api/tags'),
        headers: const {'Accept': 'application/json'},
        timeout: timeout,
      );
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final rawList = (decoded['models'] as List<dynamic>?) ?? const [];
      final seen = <String>{};
      final models = <String>[];
      final embedRe = RegExp(r'embed|nomic|bge|mxbai', caseSensitive: false);
      for (final item in rawList.whereType<Map<String, dynamic>>()) {
        final name = ((item['name'] ?? item['model']) as String?)?.trim() ?? '';
        if (name.isEmpty || embedRe.hasMatch(name) || !seen.add(name)) continue;
        models.add(name);
      }
      final rec = pickPreferredLocalModel(models, 'qwen2.5:7b');
      return DiscoveredAiProvider(
        id: 'ollama',
        label: '本地 Ollama',
        baseUrl: 'http://127.0.0.1:11434/v1',
        models: models,
        recommendedModel: rec,
        requiresApiKey: false,
        source: 'local_service',
        hint: models.isNotEmpty
            ? '检测到本机 Ollama（${models.length} 个模型），免 API Key 一键直连'
            : '检测到 Ollama 在线，拉取模型后即可免 API Key 使用',
      );
    } catch (_) {
      return null;
    }
  }

  Future<DiscoveredAiProvider?> _probeLocalLmStudio(Duration timeout) async {
    try {
      final res = await _transport.request(
        method: 'GET',
        uri: Uri.parse('http://127.0.0.1:1234/v1/models'),
        headers: const {'Accept': 'application/json'},
        timeout: timeout,
      );
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final rawList = (decoded['data'] as List<dynamic>?) ?? const [];
      final seen = <String>{};
      final models = <String>[];
      final embedRe = RegExp(r'embed', caseSensitive: false);
      for (final item in rawList.whereType<Map<String, dynamic>>()) {
        final id = (item['id'] as String?)?.trim() ?? '';
        if (id.isEmpty || embedRe.hasMatch(id) || !seen.add(id)) continue;
        models.add(id);
      }
      final rec = pickPreferredLocalModel(models, 'local-model');
      return DiscoveredAiProvider(
        id: 'lmstudio',
        label: 'LM Studio',
        baseUrl: 'http://127.0.0.1:1234/v1',
        models: models,
        recommendedModel: rec,
        requiresApiKey: false,
        source: 'local_service',
        hint: models.isNotEmpty
            ? '检测到 LM Studio 已加载 ${models.length} 个模型，免 API Key 一键直连'
            : '检测到 LM Studio 在线，加载模型后即可免 API Key 使用',
      );
    } catch (_) {
      return null;
    }
  }

  /// 发送轻量连通性测试请求（绝不回显或打印 API Key）
  Future<AiModelTestResult> testConnection(AiModelConfig config) async {
    final urlErr = validateBaseUrl(config.baseUrl);
    if (urlErr != null) {
      return AiModelTestResult(ok: false, message: urlErr);
    }
    if (config.trimmedModel.isEmpty) {
      return const AiModelTestResult(ok: false, message: '请填写模型名称');
    }
    if (config.trimmedApiKey.isEmpty && !config.isLoopback) {
      return const AiModelTestResult(
        ok: false,
        message: '远程 AI 接口需要填写 API Key（本机 Ollama 可留空）',
      );
    }

    final sw = Stopwatch()..start();
    try {
      final headers = <String, String>{
        'Content-Type': 'application/json',
        if (config.trimmedApiKey.isNotEmpty)
          'Authorization': 'Bearer ${config.trimmedApiKey}',
      };
      final res = await _transport.request(
        method: 'POST',
        uri: Uri.parse('${config.normalizedBaseUrl}/chat/completions'),
        headers: headers,
        body: jsonEncode({
          'model': config.trimmedModel,
          'max_tokens': 16,
          'temperature': 0,
          'messages': [
            {
              'role': 'system',
              'content': '你是 Pocket Pet 连通性测试助手，请用简短中文回复“已连通”。',
            },
            {'role': 'user', 'content': 'ping'},
          ],
        }),
        timeout: const Duration(seconds: 10),
      );
      sw.stop();
      final latency = sw.elapsedMilliseconds < 1 ? 1 : sw.elapsedMilliseconds;

      if (res.statusCode == 401) {
        return AiModelTestResult(
          ok: false,
          latencyMs: latency,
          message: 'API Key 无效或未授权 (401)',
        );
      }
      if (res.statusCode == 404) {
        return AiModelTestResult(
          ok: false,
          latencyMs: latency,
          message: '未找到接口路径或模型「${config.trimmedModel}」(404)',
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        AppLogger.instance.warn(
          'ai',
          'AI 连通性测试失败',
          fields: {'model': config.trimmedModel, 'statusCode': res.statusCode},
        );
        return AiModelTestResult(
          ok: false,
          latencyMs: latency,
          message: 'AI 服务返回状态码 ${res.statusCode}',
        );
      }

      String? preview;
      try {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final choices = decoded['choices'] as List<dynamic>?;
        final first =
            choices?.isNotEmpty == true ? choices!.first as Map<String, dynamic>? : null;
        final msg = first?['message'] as Map<String, dynamic>?;
        final content = (msg?['content'] as String?)?.trim();
        if (content != null && content.isNotEmpty) {
          preview = content.length > 40 ? '${content.substring(0, 40)}…' : content;
        }
      } catch (_) {
        // 解析预览失败不影响连通性成功判定
      }

      return AiModelTestResult(
        ok: true,
        latencyMs: latency,
        replyPreview: preview ?? '已连通',
        message: '已连通 ${config.trimmedModel}（${latency}ms）',
      );
    } catch (err) {
      sw.stop();
      AppLogger.instance.warn(
        'ai',
        'AI 连通性测试异常',
        error: err,
        fields: {'model': config.trimmedModel},
      );
      final msg = err.toString();
      if (msg.contains('TimeoutException')) {
        return const AiModelTestResult(
          ok: false,
          message: '连接 AI 服务超时（10s），请检查网络或代理设置',
        );
      }
      if (msg.contains('SocketException') || msg.contains('Connection refused')) {
        return const AiModelTestResult(
          ok: false,
          message: '无法连接到目标 AI 接口，请检查地址与本地服务是否运行',
        );
      }
      return AiModelTestResult(ok: false, message: '连接测试失败：$msg');
    }
  }

  /// 直连 OpenAI 兼容模型完成语义意图分流（失败返回 null，由上层平滑回落本地规则）
  Future<VoiceIntentOutcome?> routeUtterance({
    required AiModelConfig config,
    required String utterance,
    required List<PendingDecision> pendingDecisions,
    required String petName,
  }) async {
    final cleaned = utterance.trim();
    if (cleaned.isEmpty || !config.isReady) return null;
    if (validateBaseUrl(config.baseUrl) != null) return null;

    final topDecision = pendingDecisions.isNotEmpty ? pendingDecisions.first : null;
    final systemPrompt = [
      '你是桌面陪伴宠物「$petName」的意图分流器。',
      '请把用户输入分流为两类之一，并仅返回合法 JSON 对象（字段：intent, action, decisionId, optionId, note, replyText）：',
      '1) 当存在 pendingDecisions 且用户在回应当前任务时，返回 intent="decision"，action 取 approve/deny/select/note 之一；',
      '2) 否则返回 intent="pet"，action 取 feed/snack/clean/medicine/work/study/travel/chat 之一。',
      'replyText 必须简洁温润（不超过 36 个汉字），禁止编造不存在的 optionId。',
    ].join('\n');

    final userPrompt = jsonEncode({
      'utterance': cleaned,
      'topDecision': topDecision == null
          ? null
          : {
              'decisionId': topDecision.decisionId,
              'title': topDecision.title,
              'kind': topDecision.kind.wireValue,
              'riskLevel': topDecision.riskLevel.wireValue,
              'options': topDecision.options
                  ?.map((o) => {'id': o.id, 'label': o.label})
                  .toList(growable: false),
            },
    });

    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (config.trimmedApiKey.isNotEmpty)
        'Authorization': 'Bearer ${config.trimmedApiKey}',
    };
    final basePayload = <String, dynamic>{
      'model': config.trimmedModel,
      'temperature': 0.2,
      'messages': [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': userPrompt},
      ],
    };

    try {
      final uri = Uri.parse('${config.normalizedBaseUrl}/chat/completions');
      var res = await _transport.request(
        method: 'POST',
        uri: uri,
        headers: headers,
        body: jsonEncode({
          ...basePayload,
          'response_format': {
            'type': 'json_schema',
            'json_schema': {
              'name': 'pocket_pet_voice_intent',
              'strict': true,
              'schema': {
                'type': 'object',
                'additionalProperties': false,
                'properties': {
                  'intent': {
                    'type': 'string',
                    'enum': ['decision', 'pet'],
                  },
                  'action': {'type': 'string'},
                  'decisionId': {
                    'type': ['string', 'null'],
                  },
                  'optionId': {
                    'type': ['string', 'null'],
                  },
                  'note': {
                    'type': ['string', 'null'],
                  },
                  'replyText': {'type': 'string'},
                },
                'required': [
                  'intent',
                  'action',
                  'decisionId',
                  'optionId',
                  'note',
                  'replyText',
                ],
              },
            },
          },
        }),
        timeout: const Duration(seconds: 15),
      );

      // 兼容 DeepSeek / Ollama / 部分代理不支持 json_schema 的情况
      if (res.statusCode == 400 || res.statusCode == 422) {
        res = await _transport.request(
          method: 'POST',
          uri: uri,
          headers: headers,
          body: jsonEncode(basePayload),
          timeout: const Duration(seconds: 15),
        );
      }

      if (res.statusCode < 200 || res.statusCode >= 300) {
        AppLogger.instance.warn(
          'ai',
          'AI 语音意图分流请求返回非 2xx 状态码，将回落离线规则',
          fields: {'model': config.trimmedModel, 'statusCode': res.statusCode},
        );
        return null;
      }
      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final choices = decoded['choices'] as List<dynamic>?;
      final first =
          choices?.isNotEmpty == true ? choices!.first as Map<String, dynamic>? : null;
      final msg = first?['message'] as Map<String, dynamic>?;
      final content = msg?['content'] as String?;
      if (content == null || content.trim().isEmpty) return null;

      final parsed = _parseOutcome(
        content,
        transcript: cleaned,
        pendingDecisions: pendingDecisions,
      );
      if (parsed == null) return null;
      return _enforceRiskPolicy(parsed, pendingDecisions);
    } catch (err) {
      AppLogger.instance.warn(
        'ai',
        'AI 语音意图分流异常，已回落离线规则',
        error: err,
        fields: {'model': config.trimmedModel},
      );
      return null;
    }
  }

  static String _extractJson(String raw) {
    final trimmed = raw.trim();
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false)
        .firstMatch(trimmed);
    if (fence != null && fence.group(1) != null) {
      return fence.group(1)!.trim();
    }
    final start = trimmed.indexOf('{');
    final end = trimmed.lastIndexOf('}');
    if (start >= 0 && end > start) {
      return trimmed.substring(start, end + 1);
    }
    return trimmed;
  }

  static VoiceIntentOutcome? _parseOutcome(
    String rawContent, {
    required String transcript,
    required List<PendingDecision> pendingDecisions,
  }) {
    try {
      final map = jsonDecode(_extractJson(rawContent)) as Map<String, dynamic>;
      final replyRaw = (map['replyText'] as String?)?.trim();
      final replyText =
          (replyRaw != null && replyRaw.isNotEmpty) ? replyRaw : '收到，已经为你处理。';

      if (map['intent'] == 'decision' && pendingDecisions.isNotEmpty) {
        final reqId = map['decisionId'] as String?;
        final target = pendingDecisions.firstWhere(
          (d) => d.decisionId == reqId,
          orElse: () => pendingDecisions.first,
        );
        final action = map['action'] as String?;
        if (action == 'approve' ||
            action == 'deny' ||
            action == 'select' ||
            action == 'note') {
          final rawOpt = map['optionId'] as String?;
          final validOpt = (rawOpt != null &&
                  (target.options?.any((o) => o.id == rawOpt) ?? false))
              ? rawOpt
              : null;
          final rawNote = (map['note'] as String?)?.trim();
          return VoiceIntentOutcome(
            intent: 'decision',
            action: (action == 'select' && validOpt == null) ? 'note' : action!,
            decisionId: target.decisionId,
            optionId: validOpt,
            note: (rawNote != null && rawNote.isNotEmpty) ? rawNote : transcript,
            replyText: replyText,
            transcript: transcript,
            handledRemotely: false,
          );
        }
      }

      const petActions = {
        'feed',
        'snack',
        'clean',
        'medicine',
        'work',
        'study',
        'travel',
        'chat',
      };
      final rawAction = map['action'] as String?;
      final petAction =
          (rawAction != null && petActions.contains(rawAction)) ? rawAction : 'chat';

      return VoiceIntentOutcome(
        intent: 'pet',
        action: petAction,
        replyText: replyText,
        transcript: transcript,
        handledRemotely: false,
      );
    } catch (_) {
      return null;
    }
  }

  /// 安全守卫：与 mac-bridge / LocalVoiceIntentRouter 保持一致，绝不允许 AI 直接批准或选定高危/极高危任务
  static VoiceIntentOutcome _enforceRiskPolicy(
    VoiceIntentOutcome outcome,
    List<PendingDecision> pendingDecisions,
  ) {
    if (outcome.intent != 'decision' ||
        (outcome.action != 'approve' && outcome.action != 'select')) {
      return outcome;
    }
    PendingDecision? target;
    for (final d in pendingDecisions) {
      if (d.decisionId == outcome.decisionId) {
        target = d;
        break;
      }
    }
    if (target == null) return outcome;
    if (target.riskLevel == DecisionRiskLevel.high ||
        target.riskLevel == DecisionRiskLevel.critical) {
      final guidance = target.riskLevel == DecisionRiskLevel.critical
          ? '该操作属于极高危任务，已记录语音备注，请在信箱审阅 Diff 后手动确认。'
          : '该操作属于高危任务，已记录语音备注，请在信箱长按 1 秒确认。';
      return VoiceIntentOutcome(
        intent: 'decision',
        action: 'note',
        decisionId: target.decisionId,
        note: outcome.note ?? outcome.transcript,
        replyText: guidance,
        transcript: outcome.transcript,
        blockedByRiskPolicy: true,
        handledRemotely: false,
      );
    }
    return outcome;
  }
}
