part of '../mac_bridge_client.dart';

/// 负责配对密钥轮换、AI 工具生态一键接入、远端大模型热配置、常驻服务管理与一键开箱接口
mixin _MacBridgeSetupApiMixin on _MacBridgeClientBase {
  /// 远程轮换 Mac 桥接 Bearer Token（POST /v1/pairing/rotate），成功后返回新密钥与配对链接
  Future<({String bearerToken, String pairingUri})?> rotateBearerToken() async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null ||
        !cfg.isConfigured ||
        base == null ||
        base.isEmpty) {
      return null;
    }
    try {
      final res = await _transport.request(
        method: 'POST',
        uri: Uri.parse('$base/v1/pairing/rotate'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: '{}',
      );
      if (res.statusCode != 200) return null;
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      final payload = map['payload'] as Map<String, dynamic>?;
      final pairingUri = (map['pairingUri'] as String?)?.trim() ?? '';
      // 兼容标准协议字段 payload.token、历史字段 payload.bearerToken 及 pairingUri 查询参数兜底
      var nextToken = ((payload?['token'] ?? payload?['bearerToken']) as String?)
          ?.trim();
      if ((nextToken == null || nextToken.isEmpty) && pairingUri.isNotEmpty) {
        nextToken = Uri.tryParse(pairingUri)?.queryParameters['token']?.trim();
      }
      if (nextToken == null || nextToken.isEmpty) return null;
      return (bearerToken: nextToken, pairingUri: pairingUri);
    } catch (_) {
      return null;
    }
  }

  /// 拉取全部 AI 工具生态接入状态（GET /v1/integrations）
  Future<List<BridgeIntegrationItem>?> fetchIntegrations() async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return null;
    }
    try {
      final res = await _transport.request(
        method: 'GET',
        uri: Uri.parse('$base/v1/integrations'),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
      );
      if (res.statusCode != 200) return null;
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      final rawList = (map['integrations'] as List<dynamic>?) ?? const [];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(BridgeIntegrationItem.fromJson)
          .toList(growable: false);
    } catch (_) {
      return null;
    }
  }

  /// 一键在桌面连接器端安全合并指定 AI 工具配置（POST /v1/integrations/apply）
  Future<List<BridgeIntegrationItem>?> applyIntegration(String target) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return null;
    }
    try {
      final res = await _transport.request(
        method: 'POST',
        uri: Uri.parse('$base/v1/integrations/apply'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'target': target}),
      );
      if (res.statusCode != 200) return null;
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      final rawList = (map['integrations'] as List<dynamic>?) ?? const [];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(BridgeIntegrationItem.fromJson)
          .toList(growable: false);
    } catch (_) {
      return null;
    }
  }

  /// 拉取桌面连接器当前 AI 大模型配置摘要（GET /v1/ai/config，绝不含明文 Key）
  Future<BridgeAiConfigSummary?> fetchAiConfig() async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return null;
    }
    try {
      final res = await _transport.request(
        method: 'GET',
        uri: Uri.parse('$base/v1/ai/config'),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
      );
      if (res.statusCode != 200) return null;
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      return BridgeAiConfigSummary.tryFromJson(
        map['aiConfig'] as Map<String, dynamic>?,
      );
    } catch (_) {
      return null;
    }
  }

  /// 热更新桌面连接器 AI 大模型配置（PATCH /v1/ai/config）
  Future<({bool ok, String message, BridgeAiConfigSummary? summary})>
      updateAiConfig({
    String? baseUrl,
    String? model,
    String? apiKey,
    bool clearApiKey = false,
  }) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return (ok: false, message: '尚未连接桌面连接器', summary: null);
    }
    try {
      final res = await _transport.request(
        method: 'PATCH',
        uri: Uri.parse('$base/v1/ai/config'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'baseUrl': ?baseUrl,
          'model': ?model,
          if (apiKey != null && apiKey.isNotEmpty) 'apiKey': apiKey,
          if (clearApiKey) 'clearApiKey': true,
        }),
      );
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode != 200) {
        return (
          ok: false,
          message: (map['message'] as String?) ?? '更新 AI 配置失败 (${res.statusCode})',
          summary: null,
        );
      }
      final summary = BridgeAiConfigSummary.tryFromJson(
        map['aiConfig'] as Map<String, dynamic>?,
      );
      return (ok: true, message: '已同步至桌面连接器并热生效', summary: summary);
    } catch (_) {
      return (ok: false, message: '同步 AI 配置到桌面连接器失败', summary: null);
    }
  }

  /// 通过桌面连接器测试 AI 大模型连通性（POST /v1/ai/test）
  Future<({bool ok, String message, int? latencyMs, String? replyPreview})>
      testAiConfig({
    String? baseUrl,
    String? model,
    String? apiKey,
  }) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return (
        ok: false,
        message: '尚未连接桌面连接器',
        latencyMs: null,
        replyPreview: null,
      );
    }
    try {
      final res = await _transport.request(
        method: 'POST',
        uri: Uri.parse('$base/v1/ai/test'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'baseUrl': ?baseUrl,
          'model': ?model,
          if (apiKey != null && apiKey.isNotEmpty) 'apiKey': apiKey,
        }),
        timeout: const Duration(seconds: 12),
      );
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      return (
        ok: (map['ok'] as bool?) ?? false,
        message: (map['message'] as String?) ?? '测试完成',
        latencyMs: (map['latencyMs'] as num?)?.toInt(),
        replyPreview: map['replyPreview'] as String?,
      );
    } catch (_) {
      return (
        ok: false,
        message: '无法通过桌面连接器测试 AI 服务',
        latencyMs: null,
        replyPreview: null,
      );
    }
  }

  /// 拉取桌面连接器当前 STT 配置摘要（GET /v1/stt/config，绝不含明文 Key）
  Future<BridgeSttConfigSummary?> fetchSttConfig() async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return null;
    }
    try {
      final res = await _transport.request(
        method: 'GET',
        uri: Uri.parse('$base/v1/stt/config'),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
      );
      if (res.statusCode != 200) return null;
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      return BridgeSttConfigSummary.tryFromJson(
        map['sttConfig'] as Map<String, dynamic>?,
      );
    } catch (_) {
      return null;
    }
  }

  /// 热更新桌面连接器 STT 配置（PATCH /v1/stt/config）
  Future<({bool ok, String message, BridgeSttConfigSummary? summary})>
      updateSttConfig({
    String? provider,
    String? cloudBaseUrl,
    String? cloudModel,
    String? cloudApiKey,
    bool clearApiKey = false,
    String? language,
  }) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return (ok: false, message: '尚未连接桌面连接器', summary: null);
    }
    try {
      final res = await _transport.request(
        method: 'PATCH',
        uri: Uri.parse('$base/v1/stt/config'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'provider': ?provider,
          'cloudBaseUrl': ?cloudBaseUrl,
          'cloudModel': ?cloudModel,
          'language': ?language,
          if (cloudApiKey != null && cloudApiKey.isNotEmpty)
            'cloudApiKey': cloudApiKey,
          if (clearApiKey) 'clearApiKey': true,
        }),
      );
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode != 200) {
        return (
          ok: false,
          message:
              (map['message'] as String?) ?? '更新 STT 配置失败 (${res.statusCode})',
          summary: null,
        );
      }
      final summary = BridgeSttConfigSummary.tryFromJson(
        map['sttConfig'] as Map<String, dynamic>?,
      );
      return (ok: true, message: '已同步至桌面连接器并热生效', summary: summary);
    } catch (_) {
      return (ok: false, message: '同步 STT 配置到桌面连接器失败', summary: null);
    }
  }

  /// 通过桌面连接器测试自定义 STT 端点连通性（POST /v1/stt/test）
  Future<({bool ok, String message, int? latencyMs})> testSttConfig({
    String? cloudBaseUrl,
    String? cloudModel,
    String? cloudApiKey,
    String? language,
  }) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return (ok: false, message: '尚未连接桌面连接器', latencyMs: null);
    }
    try {
      final res = await _transport.request(
        method: 'POST',
        uri: Uri.parse('$base/v1/stt/test'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'cloudBaseUrl': ?cloudBaseUrl,
          'cloudModel': ?cloudModel,
          'language': ?language,
          if (cloudApiKey != null && cloudApiKey.isNotEmpty)
            'cloudApiKey': cloudApiKey,
        }),
        timeout: const Duration(seconds: 14),
      );
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      return (
        ok: (map['ok'] as bool?) ?? false,
        message: (map['message'] as String?) ?? '测试完成',
        latencyMs: (map['latencyMs'] as num?)?.toInt(),
      );
    } catch (_) {
      return (ok: false, message: '无法通过桌面连接器测试 STT 服务', latencyMs: null);
    }
  }

  /// 获取连接器配对详情与轻量二维码矩阵（GET /v1/pairing），供桌面端内置扫码展示
  Future<BridgePairingDetails?> fetchPairingDetails() async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return null;
    }
    try {
      final res = await _transport.request(
        method: 'GET',
        uri: Uri.parse('$base/v1/pairing'),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
      );
      if (res.statusCode != 200) return null;
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      return BridgePairingDetails.tryFromJson(map);
    } catch (_) {
      return null;
    }
  }

  /// 通过桌面连接器探测本机免 Key 模型服务与环境变量就绪态（GET /v1/ai/discover）
  Future<List<DiscoveredAiProvider>> discoverBridgeAiProviders() async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return const [];
    }
    try {
      final res = await _transport.request(
        method: 'GET',
        uri: Uri.parse('$base/v1/ai/discover'),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
        timeout: const Duration(seconds: 4),
      );
      if (res.statusCode != 200) return const [];
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      final raw = (map['providers'] as List<dynamic>?) ?? const [];
      return raw
          .whereType<Map<String, dynamic>>()
          .map(DiscoveredAiProvider.fromJson)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  /// 一键开箱初始化（POST /v1/quickstart）：仅接入本机已装 AI 工具 + 可选开机自启 + 自动选用本机免 Key 模型
  Future<BridgeQuickstartResult> runQuickstart({
    bool applyDetectedIntegrations = true,
    bool installService = false,
    bool autoSelectLocalAi = true,
  }) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return const BridgeQuickstartResult(
        ok: false,
        message: '尚未连接桌面连接器',
      );
    }
    try {
      final res = await _transport.request(
        method: 'POST',
        uri: Uri.parse('$base/v1/quickstart'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'applyDetectedIntegrations': applyDetectedIntegrations,
          'installService': installService,
          'autoSelectLocalAi': autoSelectLocalAi,
        }),
        timeout: const Duration(seconds: 12),
      );
      if (res.statusCode != 200) {
        return BridgeQuickstartResult(
          ok: false,
          message: '一键配置失败 (${res.statusCode})',
        );
      }
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      final steps = ((map['steps'] as List<dynamic>?) ?? const [])
          .whereType<String>()
          .toList(growable: false);
      final rawIntegrations =
          (map['integrations'] as List<dynamic>?) ?? const [];
      final integrations = rawIntegrations
          .whereType<Map<String, dynamic>>()
          .map(BridgeIntegrationItem.fromJson)
          .toList(growable: false);
      return BridgeQuickstartResult(
        ok: (map['ok'] as bool?) ?? true,
        message: steps.isNotEmpty ? steps.first : '一键开箱配置已完成',
        steps: steps,
        integrations: integrations,
        serviceStatus: BridgeServiceStatus.tryFromJson(
          map['serviceStatus'] as Map<String, dynamic>?,
        ),
        aiConfig: BridgeAiConfigSummary.tryFromJson(
          map['aiConfig'] as Map<String, dynamic>?,
        ),
        pairing: BridgePairingDetails.tryFromJson(
          map['pairing'] as Map<String, dynamic>?,
        ),
        aiAutoConfigured: (map['aiAutoConfigured'] as bool?) ?? false,
      );
    } catch (_) {
      return const BridgeQuickstartResult(
        ok: false,
        message: '一键开箱配置未能完成，请确认桌面连接器在线',
      );
    }
  }

  /// 远程安装/开启桌面连接器开机常驻服务（POST /v1/service/install）
  Future<({bool ok, String message, BridgeServiceStatus? status})>
      installDesktopService() async {
    return _postServiceAction('/v1/service/install', fallbackError: '启用开机自启失败');
  }

  /// 远程卸载桌面连接器开机常驻服务（POST /v1/service/uninstall）
  Future<({bool ok, String message, BridgeServiceStatus? status})>
      uninstallDesktopService() async {
    return _postServiceAction('/v1/service/uninstall', fallbackError: '移除开机自启失败');
  }

  Future<({bool ok, String message, BridgeServiceStatus? status})>
      _postServiceAction(String path, {required String fallbackError}) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return (ok: false, message: '尚未连接桌面连接器', status: null);
    }
    try {
      final res = await _transport.request(
        method: 'POST',
        uri: Uri.parse('$base$path'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: '{}',
      );
      if (res.statusCode != 200) {
        return (ok: false, message: '$fallbackError (${res.statusCode})', status: null);
      }
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      final status = BridgeServiceStatus.tryFromJson(
        map['status'] as Map<String, dynamic>?,
      );
      final ok = (map['ok'] as bool?) ?? true;
      final msg = (map['message'] as String?) ?? (ok ? '操作已完成' : fallbackError);
      return (ok: ok, message: msg, status: status);
    } catch (_) {
      return (ok: false, message: fallbackError, status: null);
    }
  }

  /// 拉取低/中危审批白名单规则列表（GET /v1/approval-rules）
  Future<List<BridgeApprovalRule>?> fetchApprovalRules() async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return null;
    }
    try {
      final res = await _transport.request(
        method: 'GET',
        uri: Uri.parse('$base/v1/approval-rules'),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
      );
      if (res.statusCode != 200) return null;
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      final raw = (map['rules'] as List<dynamic>?) ?? const [];
      return raw
          .whereType<Map<String, dynamic>>()
          .map(BridgeApprovalRule.fromJson)
          .toList(growable: false);
    } catch (_) {
      return null;
    }
  }

  /// 新建低/中危审批白名单规则（POST /v1/approval-rules）
  Future<BridgeApprovalRuleMutationResult> createApprovalRule(
    ApprovalRuleDraft draft,
  ) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return const BridgeApprovalRuleMutationResult(
        ok: false,
        message: '尚未连接桌面连接器',
      );
    }
    try {
      final res = await _transport.request(
        method: 'POST',
        uri: Uri.parse('$base/v1/approval-rules'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(draft.toJson()),
      );
      final map = _tryDecodeJsonMap(res.body);
      if (res.statusCode != 200 && res.statusCode != 201) {
        return BridgeApprovalRuleMutationResult(
          ok: false,
          message:
              (map?['message'] as String?) ?? '规则创建失败 (${res.statusCode})',
        );
      }
      final rawRule = map?['rule'];
      final rule = rawRule is Map<String, dynamic>
          ? BridgeApprovalRule.fromJson(rawRule)
          : null;
      final rules = _parseRuleList(map?['rules']);
      return BridgeApprovalRuleMutationResult(
        ok: true,
        message: '已添加白名单规则',
        rule: rule,
        rules: rules,
      );
    } catch (_) {
      return const BridgeApprovalRuleMutationResult(
        ok: false,
        message: '新增白名单规则失败，请确认连接器在线',
      );
    }
  }

  /// 更新或启停低/中危审批白名单规则（PATCH /v1/approval-rules/:id）
  Future<BridgeApprovalRuleMutationResult> updateApprovalRule(
    String ruleId, {
    bool? enabled,
    String? label,
    String? maxRiskLevel,
    String? source,
    String? cwdPrefix,
    String? commandPrefix,
  }) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return const BridgeApprovalRuleMutationResult(
        ok: false,
        message: '尚未连接桌面连接器',
      );
    }
    try {
      final payload = <String, dynamic>{
        'enabled': ?enabled,
        if (label != null) 'label': label.trim(),
        'maxRiskLevel': ?maxRiskLevel,
        if (source != null) 'source': source.trim(),
        if (cwdPrefix != null) 'cwdPrefix': cwdPrefix.trim(),
        if (commandPrefix != null) 'commandPrefix': commandPrefix.trim(),
      };
      final res = await _transport.request(
        method: 'PATCH',
        uri: Uri.parse(
          '$base/v1/approval-rules/${Uri.encodeComponent(ruleId)}',
        ),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(payload),
      );
      final map = _tryDecodeJsonMap(res.body);
      if (res.statusCode != 200) {
        return BridgeApprovalRuleMutationResult(
          ok: false,
          message:
              (map?['message'] as String?) ?? '更新规则失败 (${res.statusCode})',
        );
      }
      final rawRule = map?['rule'];
      return BridgeApprovalRuleMutationResult(
        ok: true,
        message: '已更新白名单规则',
        rule: rawRule is Map<String, dynamic>
            ? BridgeApprovalRule.fromJson(rawRule)
            : null,
        rules: _parseRuleList(map?['rules']),
      );
    } catch (_) {
      return const BridgeApprovalRuleMutationResult(
        ok: false,
        message: '更新白名单规则失败，请确认连接器在线',
      );
    }
  }

  /// 删除低/中危审批白名单规则（DELETE /v1/approval-rules/:id）
  Future<BridgeApprovalRuleMutationResult> deleteApprovalRule(
    String ruleId,
  ) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return const BridgeApprovalRuleMutationResult(
        ok: false,
        message: '尚未连接桌面连接器',
      );
    }
    try {
      final res = await _transport.request(
        method: 'DELETE',
        uri: Uri.parse(
          '$base/v1/approval-rules/${Uri.encodeComponent(ruleId)}',
        ),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
      );
      final map = _tryDecodeJsonMap(res.body);
      if (res.statusCode != 200) {
        return BridgeApprovalRuleMutationResult(
          ok: false,
          message:
              (map?['message'] as String?) ?? '删除规则失败 (${res.statusCode})',
        );
      }
      return BridgeApprovalRuleMutationResult(
        ok: true,
        message: '已删除白名单规则',
        rules: _parseRuleList(map?['rules']),
      );
    } catch (_) {
      return const BridgeApprovalRuleMutationResult(
        ok: false,
        message: '删除白名单规则失败，请确认连接器在线',
      );
    }
  }

  Map<String, dynamic>? _tryDecodeJsonMap(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  List<BridgeApprovalRule> _parseRuleList(dynamic raw) {
    if (raw is! List<dynamic>) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(BridgeApprovalRule.fromJson)
        .toList(growable: false);
  }
}
