import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../protocol/models.dart';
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
  });

  final AgentBridgeStatus agentBridge;
  final List<PendingDecision> pendingDecisions;
  final VoiceState voice;
  final String sttProvider;
  final bool silentSubtitleOnly;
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
  const MacBridgeAgentStatusEvent(this.agentBridge);
  final AgentBridgeStatus agentBridge;
}

class MacBridgeVoiceStateEvent extends MacBridgeEvent {
  const MacBridgeVoiceStateEvent(this.voice, {this.intent});
  final VoiceState voice;
  final VoiceIntentOutcome? intent;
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

  /// 离桌离线状态下的本地安全意图分流（与 mac-bridge 规则保持一致，严禁语音绕过高危确认）
  static VoiceIntentOutcome routeVoiceLocally({
    required String utterance,
    required List<PendingDecision> pendingDecisions,
    required String petName,
  }) {
    final text = utterance.trim();
    final lower = text.toLowerCase();
    if (text.isEmpty) {
      return const VoiceIntentOutcome(
        intent: 'pet',
        action: 'chat',
        replyText: '没有听清内容，再说一次吧。',
        transcript: '',
      );
    }

    if (RegExp(r'喂|吃点|吃饭|正餐').hasMatch(text)) {
      return VoiceIntentOutcome(
        intent: 'pet',
        action: 'feed',
        replyText: '好的，这就给$petName准备一顿热饭。',
        transcript: text,
      );
    }
    if (RegExp(r'零食|点心').hasMatch(text)) {
      return VoiceIntentOutcome(
        intent: 'pet',
        action: 'snack',
        replyText: '给$petName递上一颗小零食。',
        transcript: text,
      );
    }
    if (RegExp(r'清理|打扫|洗澡').hasMatch(text)) {
      return VoiceIntentOutcome(
        intent: 'pet',
        action: 'clean',
        replyText: '已经帮$petName收拾干净啦。',
        transcript: text,
      );
    }
    if (RegExp(r'吃药|用药|看病').hasMatch(text)) {
      return VoiceIntentOutcome(
        intent: 'pet',
        action: 'medicine',
        replyText: '已为$petName轻声服药休息。',
        transcript: text,
      );
    }
    if (RegExp(r'打工|赚钱').hasMatch(text)) {
      return VoiceIntentOutcome(
        intent: 'pet',
        action: 'work',
        replyText: '已安排$petName开始 2 小时安静打工。',
        transcript: text,
      );
    }

    if (pendingDecisions.isNotEmpty) {
      final top = pendingDecisions.first;
      if (RegExp(r'拒绝|取消|不要|不行|deny|reject').hasMatch(lower)) {
        return VoiceIntentOutcome(
          intent: 'decision',
          action: 'deny',
          decisionId: top.decisionId,
          note: text,
          replyText: '已拒绝「${top.title}」。',
          transcript: text,
        );
      }

      if (RegExp(r'同意|批准|可以|通过|确认|继续|推进|执行|ok|yes|approve')
          .hasMatch(lower)) {
        if (top.kind == DecisionKind.choice &&
            top.options != null &&
            top.options!.isNotEmpty) {
          final preferred = top.options!.firstWhere(
            (o) => o.recommended ?? false,
            orElse: () => top.options!.first,
          );
          return VoiceIntentOutcome(
            intent: 'decision',
            action: 'select',
            decisionId: top.decisionId,
            optionId: preferred.id,
            note: text,
            replyText: '已按推荐选定「${preferred.label}」。',
            transcript: text,
          );
        }

        // 高危与极高危严禁口述静默批准
        if (top.riskLevel == DecisionRiskLevel.high ||
            top.riskLevel == DecisionRiskLevel.critical) {
          return VoiceIntentOutcome(
            intent: 'decision',
            action: 'note',
            decisionId: top.decisionId,
            note: text,
            blockedByRiskPolicy: true,
            replyText: top.riskLevel == DecisionRiskLevel.critical
                ? '极高危任务禁止语音直接批准，请在信箱审阅 Diff 后确认。'
                : '高危任务禁止语音直接批准，请在信箱长按 1 秒确认。',
            transcript: text,
          );
        }

        return VoiceIntentOutcome(
          intent: 'decision',
          action: 'approve',
          decisionId: top.decisionId,
          note: text,
          replyText: '已批准「${top.title}」。',
          transcript: text,
        );
      }

      return VoiceIntentOutcome(
        intent: 'decision',
        action: 'note',
        decisionId: top.decisionId,
        note: text,
        replyText: '已将你的口述意见附注到当前待办。',
        transcript: text,
      );
    }

    return VoiceIntentOutcome(
      intent: 'pet',
      action: 'chat',
      replyText: '$petName正安静陪着你。',
      transcript: text,
    );
  }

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
        onEvent?.call(
          MacBridgeAgentStatusEvent(AgentBridgeStatus.fromJson(rawStatus)),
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
