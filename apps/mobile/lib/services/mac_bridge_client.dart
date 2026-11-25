import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../protocol/models.dart';
import 'local_voice_intent_router.dart';
import 'mac_bridge_transport_stub.dart'
    if (dart.library.io) 'mac_bridge_transport_io.dart';

export 'mac_bridge_transport_stub.dart'
    show BridgeHttpResponse, BridgeWebSocketSession, MacBridgeTransport;

/// Mac 协同桥接实时连接态
enum MacBridgeConnectionState {
  disconnected('未配对'),
  connecting('连接中…'),
  connected('已连线'),
  reconnecting('重连中…');

  const MacBridgeConnectionState(this.label);
  final String label;
}

/// Mac 协同桥接配对与语音引擎配置（持久化于本机偏好与原生安全存储）
class MacBridgeConfig {
  const MacBridgeConfig({
    required this.baseUrl,
    required this.bearerToken,
    this.tailscaleUrl,
    this.bridgeId,
    this.sttProvider = 'cloud',
    this.enabled = true,
  });

  final String baseUrl;
  final String bearerToken;
  final String? tailscaleUrl;
  final String? bridgeId;
  final String sttProvider;
  final bool enabled;

  bool get isConfigured =>
      baseUrl.trim().isNotEmpty && bearerToken.trim().isNotEmpty;

  String get normalizedBaseUrl => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  String? get normalizedTailscaleUrl {
    final raw = tailscaleUrl?.trim();
    if (raw == null || raw.isEmpty) return null;
    return raw.replaceAll(RegExp(r'/+$'), '');
  }

  MacBridgeConfig copyWith({
    String? baseUrl,
    String? bearerToken,
    String? tailscaleUrl,
    String? bridgeId,
    String? sttProvider,
    bool? enabled,
  }) =>
      MacBridgeConfig(
        baseUrl: baseUrl ?? this.baseUrl,
        bearerToken: bearerToken ?? this.bearerToken,
        tailscaleUrl: tailscaleUrl ?? this.tailscaleUrl,
        bridgeId: bridgeId ?? this.bridgeId,
        sttProvider: sttProvider ?? this.sttProvider,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson() => {
        'baseUrl': baseUrl,
        'bearerToken': bearerToken,
        if (tailscaleUrl != null) 'tailscaleUrl': tailscaleUrl,
        if (bridgeId != null) 'bridgeId': bridgeId,
        'sttProvider': sttProvider,
        'enabled': enabled,
      };

  factory MacBridgeConfig.fromJson(Map<String, dynamic> json) =>
      MacBridgeConfig(
        baseUrl: (json['baseUrl'] as String?) ?? '',
        bearerToken: (json['bearerToken'] as String?) ?? '',
        tailscaleUrl: json['tailscaleUrl'] as String?,
        bridgeId: json['bridgeId'] as String?,
        sttProvider: (json['sttProvider'] as String?) == 'mlx_whisper'
            ? 'mlx_whisper'
            : 'cloud',
        enabled: (json['enabled'] as bool?) ?? true,
      );

  /// 解析 Mac 端输出的配对链接（pocketpet://pair?...）或 JSON 配对负载
  static MacBridgeConfig? tryParsePairingInput(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('pocketpet://pair')) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null) return null;
      final url = uri.queryParameters['url']?.trim() ?? '';
      final token = uri.queryParameters['token']?.trim() ?? '';
      if (url.isEmpty || token.isEmpty) return null;
      return MacBridgeConfig(
        baseUrl: url.replaceAll(RegExp(r'/+$'), ''),
        bearerToken: token,
        tailscaleUrl: uri.queryParameters['tailscaleUrl']?.trim(),
        bridgeId: uri.queryParameters['bridgeId']?.trim(),
      );
    }

    if (trimmed.startsWith('{')) {
      try {
        final map = jsonDecode(trimmed) as Map<String, dynamic>;
        final url =
            ((map['lanUrl'] ?? map['baseUrl'] ?? map['url']) as String?)
                    ?.trim() ??
                '';
        final token =
            ((map['token'] ?? map['bearerToken']) as String?)?.trim() ?? '';
        if (url.isEmpty || token.isEmpty) return null;
        return MacBridgeConfig(
          baseUrl: url.replaceAll(RegExp(r'/+$'), ''),
          bearerToken: token,
          tailscaleUrl: (map['tailscaleUrl'] as String?)?.trim(),
          bridgeId: (map['bridgeId'] as String?)?.trim(),
        );
      } catch (_) {
        return null;
      }
    }

    return null;
  }
}

/// 语音意图分流结果（与 mac-bridge VoiceIntentResult 字段对齐）
class VoiceIntentOutcome {
  const VoiceIntentOutcome({
    required this.intent,
    required this.action,
    required this.replyText,
    required this.transcript,
    this.decisionId,
    this.optionId,
    this.note,
    this.blockedByRiskPolicy = false,
    this.handledRemotely = false,
  });

  final String intent; // 'decision' | 'pet'
  final String action;
  final String replyText;
  final String transcript;
  final String? decisionId;
  final String? optionId;
  final String? note;
  final bool blockedByRiskPolicy;
  final bool handledRemotely;

  factory VoiceIntentOutcome.fromRemoteJson(
    Map<String, dynamic> json, {
    required String fallbackTranscript,
  }) {
    final intentMap = (json['intent'] as Map<String, dynamic>?) ?? json;
    return VoiceIntentOutcome(
      intent: (intentMap['intent'] as String?) ?? 'pet',
      action: (intentMap['action'] as String?) ?? 'chat',
      replyText: (intentMap['replyText'] as String?) ?? '已收到你的语音指令。',
      transcript: (json['transcript'] as String?) ?? fallbackTranscript,
      decisionId: intentMap['decisionId'] as String?,
      optionId: intentMap['optionId'] as String?,
      note: intentMap['note'] as String?,
      blockedByRiskPolicy: (intentMap['blockedByRiskPolicy'] as bool?) ?? false,
      handledRemotely: true,
    );
  }
}

/// 活跃伴工 Agent 实时条目（来自 mac-bridge activeAgents 透视）
class ActiveAgentInfo {
  const ActiveAgentInfo({
    required this.agentId,
    required this.source,
    required this.state,
    this.taskSummary,
    required this.startedAt,
    required this.updatedAt,
  });

  final String agentId;
  final String source;
  final String state;
  final String? taskSummary;
  final int startedAt;
  final int updatedAt;

  factory ActiveAgentInfo.fromJson(Map<String, dynamic> json) => ActiveAgentInfo(
        agentId: (json['agentId'] as String?) ?? 'agent',
        source: (json['source'] as String?) ?? 'Mac Agent',
        state: (json['state'] as String?) ?? 'working',
        taskSummary: json['taskSummary'] as String?,
        startedAt: (json['startedAt'] as num?)?.toInt() ?? 0,
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      );
}

/// 远端 Mac 桥接持久化的决策归档条目
class RemoteDecisionHistoryItem {
  const RemoteDecisionHistoryItem({
    required this.decision,
    required this.resolution,
  });

  final PendingDecision decision;
  final DecisionResolution resolution;

  factory RemoteDecisionHistoryItem.fromJson(Map<String, dynamic> json) =>
      RemoteDecisionHistoryItem(
        decision: PendingDecision.fromJson(
          json['decision'] as Map<String, dynamic>,
        ),
        resolution: DecisionResolution.fromJson(
          json['resolution'] as Map<String, dynamic>,
        ),
      );
}

/// 从 Mac 桥接服务端推送到主屏 App 的实时事件
sealed class MacBridgeEvent {
  const MacBridgeEvent();
}

class MacBridgeStateSyncedEvent extends MacBridgeEvent {
  const MacBridgeStateSyncedEvent({
    required this.agentBridge,
    required this.pendingDecisions,
    required this.voice,
    required this.sttProvider,
    required this.silentSubtitleOnly,
    this.activeAgents = const [],
    this.recentResolutions = const [],
  });

  final AgentBridgeStatus agentBridge;
  final List<PendingDecision> pendingDecisions;
  final VoiceState voice;
  final String sttProvider;
  final bool silentSubtitleOnly;
  final List<ActiveAgentInfo> activeAgents;
  final List<RemoteDecisionHistoryItem> recentResolutions;
}

class MacBridgeDecisionCreatedEvent extends MacBridgeEvent {
  const MacBridgeDecisionCreatedEvent(this.decision);
  final PendingDecision decision;
}

class MacBridgeDecisionResolvedEvent extends MacBridgeEvent {
  const MacBridgeDecisionResolvedEvent({
    required this.decision,
    required this.resolution,
    required this.deferredForMainScreen,
  });

  final PendingDecision decision;
  final DecisionResolution resolution;
  final bool deferredForMainScreen;
}

class MacBridgeDecisionExpiredEvent extends MacBridgeEvent {
  const MacBridgeDecisionExpiredEvent(this.decisionId);
  final String decisionId;
}

class MacBridgeAgentStatusEvent extends MacBridgeEvent {
  const MacBridgeAgentStatusEvent(
    this.agentBridge, {
    this.activeAgents,
  });
  final AgentBridgeStatus agentBridge;
  final List<ActiveAgentInfo>? activeAgents;
}

class MacBridgeVoiceStateEvent extends MacBridgeEvent {
  const MacBridgeVoiceStateEvent(this.voice, {this.intent});
  final VoiceState voice;
  final VoiceIntentOutcome? intent;
}

/// Mac 协同桥接运行态诊断快照（GET /v1/diagnostics，不含任何密钥）
class MacBridgeDiagnostics {
  const MacBridgeDiagnostics({
    required this.bridgeId,
    required this.uptimeSec,
    required this.connectedClients,
    required this.activeAgentCount,
    required this.pendingDecisionCount,
    required this.recentResolutionCount,
    required this.recorderBackend,
    required this.canCaptureMacMic,
    required this.sttProvider,
    required this.silentSubtitleOnly,
    required this.llmConfigured,
    required this.cloudSttConfigured,
    required this.mlxWhisperAvailable,
    this.claudeConfigured = false,
    this.codexConfigured = false,
    this.cursorConfigured = false,
  });

  final String bridgeId;
  final int uptimeSec;
  final int connectedClients;
  final int activeAgentCount;
  final int pendingDecisionCount;
  final int recentResolutionCount;
  final String recorderBackend;
  final bool canCaptureMacMic;
  final String sttProvider;
  final bool silentSubtitleOnly;
  final bool llmConfigured;
  final bool cloudSttConfigured;
  final bool mlxWhisperAvailable;
  final bool claudeConfigured;
  final bool codexConfigured;
  final bool cursorConfigured;

  String get configuredAgentsSummary {
    final labels = <String>[
      if (claudeConfigured) 'Claude',
      if (codexConfigured) 'Codex',
      if (cursorConfigured) 'Cursor',
    ];
    return labels.isEmpty ? '未配置（可在 Mac 运行 setup --write-all）' : labels.join(' · ');
  }

  factory MacBridgeDiagnostics.fromJson(Map<String, dynamic> json) {
    final integrations =
        json['agentIntegrations'] as Map<String, dynamic>? ?? const {};
    return MacBridgeDiagnostics(
      bridgeId: (json['bridgeId'] as String?) ?? 'mac',
      uptimeSec: (json['uptimeSec'] as num?)?.toInt() ?? 0,
      connectedClients: (json['connectedClients'] as num?)?.toInt() ?? 0,
      activeAgentCount: (json['activeAgentCount'] as num?)?.toInt() ?? 0,
      pendingDecisionCount:
          (json['pendingDecisionCount'] as num?)?.toInt() ?? 0,
      recentResolutionCount:
          (json['recentResolutionCount'] as num?)?.toInt() ?? 0,
      recorderBackend: (json['recorderBackend'] as String?) ?? 'none',
      canCaptureMacMic: (json['canCaptureMacMic'] as bool?) ?? false,
      sttProvider: (json['sttProvider'] as String?) ?? 'cloud',
      silentSubtitleOnly: (json['silentSubtitleOnly'] as bool?) ?? true,
      llmConfigured: (json['llmConfigured'] as bool?) ?? false,
      cloudSttConfigured: (json['cloudSttConfigured'] as bool?) ?? false,
      mlxWhisperAvailable: (json['mlxWhisperAvailable'] as bool?) ?? false,
      claudeConfigured: (integrations['claudeConfigured'] as bool?) ?? false,
      codexConfigured: (integrations['codexConfigured'] as bool?) ?? false,
      cursorConfigured: (integrations['cursorConfigured'] as bool?) ?? false,
    );
  }
}

/// 连通性校验结果
class MacBridgeProbeResult {
  const MacBridgeProbeResult({
    required this.ok,
    required this.message,
    this.activeBaseUrl,
    this.bridgeId,
    this.sttProvider,
  });

  final bool ok;
  final String message;
  final String? activeBaseUrl;
  final String? bridgeId;
  final String? sttProvider;
}

/// Mac 协同桥接客户端（WebSocket 长连接 + 指数退避自动重连 + HTTP 幂等回执与语音接口）
class MacBridgeClient {
  MacBridgeClient({
    MacBridgeTransport? transport,
    this.onEvent,
    this.onConnectionChanged,
  }) : _transport = transport ?? createDefaultMacBridgeTransport();

  final MacBridgeTransport _transport;
  final void Function(MacBridgeEvent event)? onEvent;
  final void Function(MacBridgeConnectionState state, String? error)?
      onConnectionChanged;

  MacBridgeConfig? _config;
  String? _activeBaseUrl;
  MacBridgeConnectionState _state = MacBridgeConnectionState.disconnected;
  String? _lastError;
  BridgeWebSocketSession? _ws;
  StreamSubscription<String>? _wsSub;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  bool _disposed = false;

  MacBridgeConnectionState get connectionState => _state;
  String? get lastError => _lastError;
  MacBridgeConfig? get config => _config;
  String? get activeBaseUrl => _activeBaseUrl ?? _config?.normalizedBaseUrl;

  void _setState(MacBridgeConnectionState next, {String? error}) {
    _state = next;
    _lastError = error;
    onConnectionChanged?.call(next, error);
  }

  List<String> _candidateBaseUrls(MacBridgeConfig cfg) {
    final urls = <String>[cfg.normalizedBaseUrl];
    final ts = cfg.normalizedTailscaleUrl;
    if (ts != null && ts != cfg.normalizedBaseUrl) {
      urls.add(ts);
    }
    return urls;
  }

  /// 使用当前配置建立 WebSocket 长连接（优先局域网，失败自动回退 Tailscale）
  Future<void> connect(MacBridgeConfig config) async {
    _config = config;
    _reconnectTimer?.cancel();
    await _closeSocketOnly();

    if (!config.isConfigured || !config.enabled) {
      _setState(MacBridgeConnectionState.disconnected);
      return;
    }

    _setState(
      _reconnectAttempt == 0
          ? MacBridgeConnectionState.connecting
          : MacBridgeConnectionState.reconnecting,
    );

    Object? lastErr;
    for (final candidateBase in _candidateBaseUrls(config)) {
      try {
        final wsUri = _buildWsUri(candidateBase);
        final session = await _transport.connectWebSocket(
          uri: wsUri,
          headers: {'Authorization': 'Bearer ${config.bearerToken}'},
        );
        if (_disposed) {
          await session.close();
          return;
        }
        _ws = session;
        _activeBaseUrl = candidateBase;
        _reconnectAttempt = 0;
        _setState(MacBridgeConnectionState.connected);

        _wsSub = session.messages.listen(
          _handleRawWsMessage,
          onError: (_) => _scheduleReconnect('连接中断，正在尝试重连'),
          onDone: () => _scheduleReconnect('连接已断开，正在尝试重连'),
        );
        return;
      } catch (err) {
        lastErr = err;
      }
    }

    _scheduleReconnect(_friendlyError(lastErr));
  }

  /// 主动断开连接并停止自动重连
  Future<void> disconnect() async {
    _reconnectTimer?.cancel();
    _reconnectAttempt = 0;
    await _closeSocketOnly();
    _setState(MacBridgeConnectionState.disconnected);
  }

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

    final base = activeBaseUrl;
    if (base == null || base.isEmpty) return false;
    try {
      final res = await _transport.request(
        method: 'POST',
        uri: Uri.parse('$base/v1/decisions/resolve'),
        headers: {
          'Authorization': 'Bearer ${cfg.bearerToken}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(resolution.toJson()),
      );
      return res.statusCode == 200 || res.statusCode == 409;
    } catch (_) {
      return false;
    }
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
    return routeVoiceLocally(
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
      final nextToken = (payload?['bearerToken'] as String?)?.trim();
      final pairingUri = (map['pairingUri'] as String?)?.trim() ?? '';
      if (nextToken == null || nextToken.isEmpty) return null;
      return (bearerToken: nextToken, pairingUri: pairingUri);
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
      if (res.statusCode != 200) return null;
      return MacBridgeDiagnostics.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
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
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 离桌离线状态下的本地安全意图分流（委托给独立路由器，与 mac-bridge 保持一致）
  static VoiceIntentOutcome routeVoiceLocally({
    required String utterance,
    required List<PendingDecision> pendingDecisions,
    required String petName,
  }) =>
      LocalVoiceIntentRouter.route(
        utterance: utterance,
        pendingDecisions: pendingDecisions,
        petName: petName,
      );

  void _handleRawWsMessage(String raw) {
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    final type = msg['type'] as String?;
    switch (type) {
      case 'bridge.state':
        final payload = msg['payload'] as Map<String, dynamic>?;
        if (payload == null) return;
        final voiceCfg = payload['voiceConfig'] as Map<String, dynamic>?;
        final rawAgents = (payload['activeAgents'] as List<dynamic>?) ?? const [];
        final rawRecent =
            (payload['recentResolutions'] as List<dynamic>?) ?? const [];
        onEvent?.call(
          MacBridgeStateSyncedEvent(
            agentBridge: AgentBridgeStatus.fromJson(
              payload['agentBridge'] as Map<String, dynamic>,
            ),
            pendingDecisions: (payload['pendingDecisions'] as List<dynamic>)
                .map((e) => PendingDecision.fromJson(e as Map<String, dynamic>))
                .toList(),
            voice: VoiceState.fromJson(payload['voice'] as Map<String, dynamic>),
            sttProvider: (voiceCfg?['sttProvider'] as String?) ?? 'cloud',
            silentSubtitleOnly:
                (voiceCfg?['silentSubtitleOnly'] as bool?) ?? true,
            activeAgents: rawAgents
                .whereType<Map<String, dynamic>>()
                .map(ActiveAgentInfo.fromJson)
                .toList(growable: false),
            recentResolutions: rawRecent
                .whereType<Map<String, dynamic>>()
                .map(RemoteDecisionHistoryItem.fromJson)
                .toList(growable: false),
          ),
        );

      case 'decision.created':
        final rawDec = msg['decision'] as Map<String, dynamic>?;
        if (rawDec == null) return;
        onEvent?.call(
          MacBridgeDecisionCreatedEvent(PendingDecision.fromJson(rawDec)),
        );

      case 'decision.resolved':
        final record = msg['record'] as Map<String, dynamic>?;
        if (record == null) return;
        onEvent?.call(
          MacBridgeDecisionResolvedEvent(
            decision: PendingDecision.fromJson(
              record['decision'] as Map<String, dynamic>,
            ),
            resolution: DecisionResolution.fromJson(
              record['resolution'] as Map<String, dynamic>,
            ),
            deferredForMainScreen:
                (msg['deferredForMainScreen'] as bool?) ?? false,
          ),
        );

      case 'decision.expired':
        final id = msg['decisionId'] as String?;
        if (id != null && id.isNotEmpty) {
          onEvent?.call(MacBridgeDecisionExpiredEvent(id));
        }

      case 'agent.status':
        final rawStatus = msg['agentBridge'] as Map<String, dynamic>?;
        if (rawStatus == null) return;
        final rawAgents = msg['activeAgents'] as List<dynamic>?;
        onEvent?.call(
          MacBridgeAgentStatusEvent(
            AgentBridgeStatus.fromJson(rawStatus),
            activeAgents: rawAgents
                ?.whereType<Map<String, dynamic>>()
                .map(ActiveAgentInfo.fromJson)
                .toList(growable: false),
          ),
        );

      case 'voice.state':
        final rawVoice = msg['voice'] as Map<String, dynamic>?;
        if (rawVoice == null) return;
        final voice = VoiceState.fromJson(rawVoice);
        final rawIntent = msg['intent'] as Map<String, dynamic>?;
        onEvent?.call(
          MacBridgeVoiceStateEvent(
            voice,
            intent: rawIntent == null
                ? null
                : VoiceIntentOutcome.fromRemoteJson(
                    rawIntent,
                    fallbackTranscript: voice.transcript ?? '',
                  ),
          ),
        );
    }
  }

  void _scheduleReconnect(String reason) {
    if (_disposed) return;
    final cfg = _config;
    if (cfg == null || !cfg.isConfigured || !cfg.enabled) {
      _setState(MacBridgeConnectionState.disconnected);
      return;
    }
    _ws = null;
    _wsSub?.cancel();
    _wsSub = null;
    _setState(MacBridgeConnectionState.reconnecting, error: reason);

    final delaySec = math.min(15, 1 << math.min(_reconnectAttempt, 4));
    _reconnectAttempt++;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      if (!_disposed && _config != null) {
        unawaited(connect(_config!));
      }
    });
  }

  Future<void> _closeSocketOnly() async {
    await _wsSub?.cancel();
    _wsSub = null;
    try {
      await _ws?.close();
    } catch (_) {
      // 忽略关闭异常
    }
    _ws = null;
  }

  Uri _buildWsUri(String httpBase) {
    final parsed = Uri.parse(httpBase);
    final scheme = parsed.scheme == 'https' ? 'wss' : 'ws';
    return parsed.replace(scheme: scheme, path: '/ws');
  }

  String _friendlyError(Object? err) {
    if (err == null) return '无法连接到 Mac 桥接服务';
    final msg = err.toString();
    if (msg.contains('UnsupportedError')) {
      return '当前 Web 预览环境无法直连局域网，请在手机真机配对';
    }
    if (msg.contains('SocketException') || msg.contains('Connection refused')) {
      return '无法连接 Mac 桥接，请确认同一局域网/Tailscale 且守护进程已启动';
    }
    if (msg.contains('TimeoutException')) {
      return '连接超时，请检查局域网地址或防火墙端口';
    }
    return msg;
  }

  Future<void> dispose() async {
    _disposed = true;
    _reconnectTimer?.cancel();
    await _closeSocketOnly();
  }
}
