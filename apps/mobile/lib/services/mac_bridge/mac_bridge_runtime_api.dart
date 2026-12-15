part of '../mac_bridge_client.dart';

/// 负责决策回执/撤单、双路语音请求、跨端宠物快照同步、伴工复盘与远端运行态诊断接口
mixin _MacBridgeRuntimeApiMixin on _MacBridgeClientBase {
  /// 探测目标 Mac 桥接地址与 Bearer Token 是否连通有效
  Future<MacBridgeProbeResult> probe(MacBridgeConfig config) async {
    if (!config.isConfigured) {
      return const MacBridgeProbeResult(
        ok: false,
        message: '请填写完整的桥接地址与 Bearer Token',
      );
    }

    Object? lastErr;
    for (final base in _candidateBaseUrls(config)) {
      try {
        final res = await _transport.request(
          method: 'GET',
          uri: Uri.parse('$base/v1/state'),
          headers: {'Authorization': 'Bearer ${config.bearerToken}'},
        );
        if (res.statusCode == 200) {
          final map = jsonDecode(res.body) as Map<String, dynamic>;
          final voiceCfg = map['voiceConfig'] as Map<String, dynamic>?;
          return MacBridgeProbeResult(
            ok: true,
            message: '已连通 Mac 桥接服务',
            activeBaseUrl: base,
            bridgeId: map['bridgeId'] as String?,
            sttProvider: voiceCfg?['sttProvider'] as String?,
          );
        }
        if (res.statusCode == 401) {
          return const MacBridgeProbeResult(
            ok: false,
            message: 'Bearer Token 校验失败，请重新核对配对码',
          );
        }
        if (res.statusCode == 403) {
          return const MacBridgeProbeResult(
            ok: false,
            message: '仅允许同一局域网或 Tailscale 私网接入',
          );
        }
        lastErr = '服务返回状态码 ${res.statusCode}';
      } catch (err) {
        lastErr = err;
      }
    }
    return MacBridgeProbeResult(ok: false, message: _friendlyError(lastErr));
  }

  /// 回传决策拍板结果（优先 WebSocket，断连时降级 HTTP POST 幂等补发）
  Future<bool> sendDecisionResolution(DecisionResolution resolution) async {
    final cfg = _config;
    if (cfg == null || !cfg.isConfigured || !cfg.enabled) return false;

    if (_ws != null && _state == MacBridgeConnectionState.connected) {
      try {
        _ws!.send(
          jsonEncode({
            'type': 'resolve_decision',
            'resolution': resolution.toJson(),
          }),
        );
        return true;
      } catch (_) {
        // 降级为 HTTP POST
      }
    }

    final response = await _postResolution(resolution);
    if (response?.statusCode == 200) return true;
    final existing = _readResolution(response);
    return existing != null && existing.decisionId == resolution.decisionId &&
        existing.outcome == resolution.outcome &&
        existing.selectedOptionId == resolution.selectedOptionId &&
        existing.resolvedFrom == resolution.resolvedFrom &&
        existing.resolvedAt == resolution.resolvedAt;
  }

  /// 操作界面只看权威回执。WebSocket 写入成功不能证明 Mac 已消费。
  Future<DecisionResolution?> confirmDecision(
    PendingDecision decision, DecisionResolution resolution,
  ) async {
    final reply = await _postResolution(resolution, expiresAt: decision.expiresAt);
    final result = _readResolution(reply);
    if (result == null || result.decisionId != decision.decisionId ||
        result.resolvedAt < decision.createdAt || result.resolvedAt >= decision.expiresAt ||
        !const {'mac','mobile_app','band','rearscreen'}.contains(result.resolvedFrom) ||
        !const {'approved','denied','selected','deferred'}.contains(result.outcome) ||
        (result.outcome == 'approved' && decision.kind != DecisionKind.approval) ||
        (result.outcome == 'selected' && (decision.kind != DecisionKind.choice ||
          !(decision.options?.any((o) => o.id == result.selectedOptionId) ?? false)))) {
      return null;
    }
    return result;
  }

  DecisionResolution? _readResolution(BridgeHttpResponse? reply) {
    if (reply == null || !const {200,409}.contains(reply.statusCode)) return null;
    try {
      final body = jsonDecode(reply.body) as Map<String, dynamic>;
      final record = body['record'];
      final raw = reply.statusCode == 409
          ? body['existingResolution']
          : (body['ok'] == true && record is Map ? record['resolution'] : null);
      return raw is Map<String, dynamic> ? DecisionResolution.fromJson(raw) : null;
    } on Object {
      return null;
    }
  }

  Future<BridgeHttpResponse?> _postResolution(DecisionResolution resolution, {int? expiresAt}) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || !cfg.enabled || base == null || base.isEmpty) return null;
    try {
      return await _transport.request(
        method: 'POST',
        uri: Uri.parse('$base/v1/decisions/resolve'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({...resolution.toJson(), 'expiresAt': ?expiresAt}),
      );
    } catch (error) {
      AppLogger.instance.warn('bridge', '未获得决策回执', fields: {'error': error.runtimeType.toString()});
      return null;
    }
  }

  /// 旧版已发奖的队列没有原生回执，先查状态，不能重放已过期或已撤销的操作。
  Future<RearDelivery> reconcileLegacyDecision(DecisionResolution resolution) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.enabled || !cfg.isConfigured || base == null) return RearDelivery.retry;
    try {
      final reply = await _transport.request(
        method: 'GET',
        uri: Uri.parse('$base/v1/decisions/${Uri.encodeComponent(resolution.decisionId)}'),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
      );
      if (reply.statusCode == 404 || reply.statusCode == 410) return RearDelivery.invalid;
      if (reply.statusCode != 200) return RearDelivery.retry;
      final body = jsonDecode(reply.body) as Map<String, dynamic>;
      final target = PendingDecision.fromJson(body['decision'] as Map<String, dynamic>);
      if (target.decisionId != resolution.decisionId || resolution.resolvedAt < target.createdAt ||
          resolution.resolvedAt >= target.expiresAt) {
        return RearDelivery.invalid;
      }
      if (body['status'] == 'resolved') {
        final result = DecisionResolution.fromJson(body['resolution'] as Map<String, dynamic>);
        return result.decisionId == resolution.decisionId && result.outcome == resolution.outcome &&
            result.selectedOptionId == resolution.selectedOptionId ? RearDelivery.confirmed : RearDelivery.invalid;
      }
      if (body['status'] != 'pending' || DateTime.now().millisecondsSinceEpoch >= target.expiresAt) {
        return RearDelivery.invalid;
      }
      return deliverRearDecision(resolution, expiresAt: target.expiresAt);
    } catch (_) {
      return RearDelivery.retry;
    }
  }

  /// WebSocket 写入成功不代表服务端已消费。硬件补发使用有明确答复的 HTTP 接口。
  Future<RearDelivery> deliverRearDecision(
    DecisionResolution resolution, {int? expiresAt}
  ) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null ||
        !cfg.enabled ||
        !cfg.isConfigured ||
        base == null ||
        base.isEmpty) {
      return RearDelivery.retry;
    }
    try {
      final reply = await _transport.request(
        method: 'POST',
        uri: Uri.parse('$base/v1/decisions/resolve'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({...resolution.toJson(), 'expiresAt': ?expiresAt}),
      );
      if (reply.statusCode == 410 || reply.statusCode == 404) {
        return RearDelivery.invalid;
      }
      final body = jsonDecode(reply.body) as Map<String, dynamic>;
      if (reply.statusCode == 200 && body['ok'] == true) {
        return RearDelivery.confirmed;
      }
      if (reply.statusCode == 409 && body['error'] == 'ALREADY_RESOLVED') {
        final existing = body['existingResolution'] as Map<String, dynamic>;
        final matches =
            existing['decisionId'] == resolution.decisionId &&
            existing['outcome'] == resolution.outcome &&
            existing['selectedOptionId'] == resolution.selectedOptionId;
        return matches ? RearDelivery.confirmed : RearDelivery.invalid;
      }
      if (reply.statusCode == 400 ||
          body['error'] == 'CRITICAL_REQUIRES_MAIN_SCREEN') {
        return RearDelivery.invalid;
      }
    } catch (_) {
      AppLogger.instance.warn('bridge', '硬件回执未获确认，保留待回传记录');
    }
    return RearDelivery.retry;
  }

  /// 同步切换 Mac 端 STT 引擎（cloud / mlx_whisper）或静音仅字幕配置
  Future<bool> updateVoiceConfig({
    String? sttProvider,
    bool? silentSubtitleOnly,
  }) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return false;
    }
    try {
      final res = await _transport.request(
        method: 'PATCH',
        uri: Uri.parse('$base/v1/voice/config'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'sttProvider': ?sttProvider,
          'silentSubtitleOnly': ?silentSubtitleOnly,
        }),
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// 提交语音转写文本到 Mac 端执行 OpenAI 兼容 LLM 意图分流；离线或未配对时自动落回本地安全规则分流
  Future<VoiceIntentOutcome> submitVoiceText({
    required String text,
    required List<PendingDecision> pendingDecisions,
    required String petName,
    String route = 'phone_mic',
  }) async {
    final cleaned = text.trim();
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg != null &&
        cfg.isConfigured &&
        cfg.enabled &&
        base != null &&
        base.isNotEmpty) {
      try {
        final res = await _transport.request(
          method: 'POST',
          uri: Uri.parse('$base/v1/voice/utterance'),
          headers: {
            'Authorization': 'Bearer ${cfg.bearerToken}',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'text': cleaned,
            'route': route,
            'petName': petName,
          }),
          timeout: const Duration(seconds: 12),
        );
        if (res.statusCode == 200) {
          final map = jsonDecode(res.body) as Map<String, dynamic>;
          return VoiceIntentOutcome.fromRemoteJson(
            map,
            fallbackTranscript: cleaned,
          );
        }
      } catch (_) {
        // 桥接暂不可达时平滑降级到本地规则分流
      }
    }
    return MacBridgeClient.routeVoiceLocally(
      utterance: cleaned,
      pendingDecisions: pendingDecisions,
      petName: petName,
    );
  }

  /// 主动静默撤销一条尚未拍板的待办（DELETE /v1/decisions/:id，兼容 200/404 幂等）
  Future<bool> dismissDecision(String decisionId) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null ||
        !cfg.isConfigured ||
        !cfg.enabled ||
        base == null ||
        base.isEmpty) {
      return false;
    }
    try {
      final res = await _transport.request(
        method: 'DELETE',
        uri: Uri.parse('$base/v1/decisions/${Uri.encodeComponent(decisionId)}'),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
      );
      return res.statusCode == 200 || res.statusCode == 404;
    } catch (_) {
      return false;
    }
  }

  /// 向桌面连接器同步当前宠物快照（优先 WS 实时推送，断连或显式要求时走 HTTP PUT）
  Future<bool> syncPetSnapshot(
    PocketPetSnapshot snapshot, {
    required String source,
    String? deviceId,
    bool force = false,
    bool preferHttp = false,
  }) async {
    final cfg = _config;
    if (cfg == null || !cfg.isConfigured || !cfg.enabled) return false;
    final cleanDeviceId = deviceId?.trim();

    if (!preferHttp &&
        _ws != null &&
        _state == MacBridgeConnectionState.connected) {
      try {
        _ws!.send(
          jsonEncode({
            'type': 'pet.sync_snapshot',
            'snapshot': snapshot.toJson(),
            'source': source,
            if (cleanDeviceId != null && cleanDeviceId.isNotEmpty)
              'deviceId': cleanDeviceId,
            if (force) 'force': true,
          }),
        );
        return true;
      } catch (_) {
        // 降级为 HTTP PUT
      }
    }

    final base = activeBaseUrl;
    if (base == null || base.isEmpty) return false;
    try {
      final res = await _transport.request(
        method: 'PUT',
        uri: Uri.parse('$base/v1/pet/snapshot'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'snapshot': snapshot.toJson(),
          'source': source,
          if (cleanDeviceId != null && cleanDeviceId.isNotEmpty)
            'deviceId': cleanDeviceId,
          if (force) 'force': true,
        }),
      );
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// 主动拉取桌面连接器缓存的最新跨端宠物快照（GET /v1/pet/snapshot）
  Future<RemotePetSnapshotRecord?> fetchRemotePetSnapshot() async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null || !cfg.isConfigured || base == null || base.isEmpty) {
      return null;
    }
    try {
      final res = await _transport.request(
        method: 'GET',
        uri: Uri.parse('$base/v1/pet/snapshot'),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
      );
      if (res.statusCode != 200) return null;
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      return RemotePetSnapshotRecord.tryFromJson(
        map['record'] as Map<String, dynamic>?,
      );
    } catch (_) {
      return null;
    }
  }

  /// 拉取 Mac 桥接运行态诊断（GET /v1/diagnostics）
  Future<MacBridgeDiagnostics?> fetchDiagnostics() async {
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
        method: 'GET',
        uri: Uri.parse('$base/v1/diagnostics'),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
      );
      if (res.statusCode != 200) {
        AppLogger.instance.warn(
          'bridge',
          '拉取桌面连接器诊断信息返回非 200 状态码',
          fields: {'statusCode': res.statusCode},
        );
        return null;
      }
      return MacBridgeDiagnostics.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    } catch (err) {
      AppLogger.instance.warn('bridge', '拉取桌面连接器诊断信息异常', error: err);
      return null;
    }
  }

  /// 从桌面连接器导出完整脱敏运行日志与环境体检包（GET /v1/logs/export）
  Future<Map<String, dynamic>?> fetchDiagnosticExport() async {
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
        method: 'GET',
        uri: Uri.parse('$base/v1/logs/export'),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
        timeout: const Duration(seconds: 3),
      );
      if (res.statusCode != 200) {
        AppLogger.instance.warn(
          'bridge',
          '拉取远端诊断日志包返回非 200 状态码',
          fields: {'statusCode': res.statusCode},
        );
        return null;
      }
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
      return null;
    } catch (err) {
      AppLogger.instance.warn('bridge', '拉取远端诊断日志包失败', error: err);
      return null;
    }
  }

  /// 动态热切换远端桌面连接器日志级别（PATCH /v1/logs/level）
  Future<bool> setRemoteLogLevel(String level) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null ||
        !cfg.isConfigured ||
        base == null ||
        base.isEmpty) {
      return false;
    }
    try {
      final res = await _transport.request(
        method: 'PATCH',
        uri: Uri.parse('$base/v1/logs/level'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'level': level}),
      );
      if (res.statusCode != 200) {
        AppLogger.instance.warn(
          'bridge',
          '切换远端日志级别失败',
          fields: {'level': level, 'statusCode': res.statusCode},
        );
        return false;
      }
      return true;
    } catch (err) {
      AppLogger.instance.warn(
        'bridge',
        '切换远端日志级别请求异常',
        error: err,
        fields: {'level': level},
      );
      return false;
    }
  }

  /// 拉取 Mac 端持久化的决策历史与当前活跃 Agent 列表（GET /v1/decisions/history）
  Future<({
    List<RemoteDecisionHistoryItem> resolutions,
    List<ActiveAgentInfo> activeAgents,
  })?> fetchDecisionHistory({int limit = 30}) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null ||
        !cfg.isConfigured ||
        !cfg.enabled ||
        base == null ||
        base.isEmpty) {
      return null;
    }
    try {
      final res = await _transport.request(
        method: 'GET',
        uri: Uri.parse('$base/v1/decisions/history?limit=$limit'),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
      );
      if (res.statusCode != 200) return null;
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      final rawResolutions = (map['resolutions'] as List<dynamic>?) ?? const [];
      final rawAgents = (map['activeAgents'] as List<dynamic>?) ?? const [];
      return (
        resolutions: rawResolutions
            .whereType<Map<String, dynamic>>()
            .map(RemoteDecisionHistoryItem.fromJson)
            .toList(growable: false),
        activeAgents: rawAgents
            .whereType<Map<String, dynamic>>()
            .map(ActiveAgentInfo.fromJson)
            .toList(growable: false),
      );
    } catch (_) {
      return null;
    }
  }

  /// 拉取桌面连接器持久化的跨 Agent 伴工复盘摘要（GET /v1/companion/summary）
  Future<CompanionSummary?> fetchCompanionSummary() async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null ||
        !cfg.isConfigured ||
        !cfg.enabled ||
        base == null ||
        base.isEmpty) {
      return null;
    }
    try {
      final res = await _transport.request(
        method: 'GET',
        uri: Uri.parse('$base/v1/companion/summary'),
        headers: {'Authorization': 'Bearer ${cfg.bearerToken}'},
      );
      if (res.statusCode != 200) return null;
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      return CompanionSummary.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  /// 触发 Mac 端实时麦克风采音 -> STT -> LLM 意图分流（桌边零锁屏限制通道）
  Future<VoiceIntentOutcome?> captureMacVoice({
    int durationSec = 4,
    required String petName,
  }) async {
    final cfg = _config;
    final base = activeBaseUrl;
    if (cfg == null ||
        !cfg.isConfigured ||
        !cfg.enabled ||
        base == null ||
        base.isEmpty) {
      return null;
    }
    try {
      final res = await _transport.request(
        method: 'POST',
        uri: Uri.parse('$base/v1/voice/capture-mac'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'durationSec': durationSec,
          'petName': petName,
        }),
        timeout: Duration(seconds: durationSec + 15),
      );
      if (res.statusCode == 200) {
        final map = jsonDecode(res.body) as Map<String, dynamic>;
        return VoiceIntentOutcome.fromRemoteJson(
          map,
          fallbackTranscript: (map['transcript'] as String?) ?? '',
        );
      }
      AppLogger.instance.warn(
        'bridge',
        '触发桌面麦克风采音返回异常状态码',
        fields: {'statusCode': res.statusCode},
      );
      return null;
    } catch (err) {
      AppLogger.instance.error('bridge', '触发桌面麦克风采音异常', error: err);
      return null;
    }
  }
}
