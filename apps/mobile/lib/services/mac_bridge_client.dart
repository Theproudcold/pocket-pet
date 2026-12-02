import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../protocol/models.dart';
import 'app_logger.dart';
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

/// 单个 AI Agent 伴工指标汇总（对应 mac-bridge CompanionAgentDailyMetrics）
class CompanionAgentMetrics {
  const CompanionAgentMetrics({
    required this.source,
    required this.activeSeconds,
    required this.completedSessions,
    required this.manualDecisions,
    required this.autoApprovedDecisions,
    required this.earnedCoins,
  });

  final String source;
  final int activeSeconds;
  final int completedSessions;
  final int manualDecisions;
  final int autoApprovedDecisions;
  final int earnedCoins;

  String get formattedDuration => formatCompanionDuration(activeSeconds);

  factory CompanionAgentMetrics.fromJson(Map<String, dynamic> json) =>
      CompanionAgentMetrics(
        source: (json['source'] as String?) ?? 'Agent',
        activeSeconds: (json['activeSeconds'] as num?)?.toInt() ?? 0,
        completedSessions: (json['completedSessions'] as num?)?.toInt() ?? 0,
        manualDecisions: (json['manualDecisions'] as num?)?.toInt() ?? 0,
        autoApprovedDecisions:
            (json['autoApprovedDecisions'] as num?)?.toInt() ?? 0,
        earnedCoins: (json['earnedCoins'] as num?)?.toInt() ?? 0,
      );
}

/// 周期伴工复盘指标（今日或近 7 天）
class CompanionPeriodStats {
  const CompanionPeriodStats({
    required this.activeMinutes,
    required this.activeSeconds,
    required this.completedSessions,
    required this.manualDecisions,
    required this.autoApprovedDecisions,
    required this.earnedCoins,
    required this.byAgent,
  });

  final int activeMinutes;
  final int activeSeconds;
  final int completedSessions;
  final int manualDecisions;
  final int autoApprovedDecisions;
  final int earnedCoins;
  final List<CompanionAgentMetrics> byAgent;

  String get formattedDuration => formatCompanionDuration(activeSeconds);

  factory CompanionPeriodStats.fromJson(Map<String, dynamic> json) {
    final rawAgents = (json['byAgent'] as List<dynamic>?) ?? const [];
    return CompanionPeriodStats(
      activeMinutes: (json['activeMinutes'] as num?)?.toInt() ?? 0,
      activeSeconds: (json['activeSeconds'] as num?)?.toInt() ?? 0,
      completedSessions: (json['completedSessions'] as num?)?.toInt() ?? 0,
      manualDecisions: (json['manualDecisions'] as num?)?.toInt() ?? 0,
      autoApprovedDecisions:
          (json['autoApprovedDecisions'] as num?)?.toInt() ?? 0,
      earnedCoins: (json['earnedCoins'] as num?)?.toInt() ?? 0,
      byAgent: rawAgents
          .whereType<Map<String, dynamic>>()
          .map(CompanionAgentMetrics.fromJson)
          .toList(growable: false),
    );
  }
}

/// 伴工复盘时间线记录条目
class CompanionTimelineEntry {
  const CompanionTimelineEntry({
    required this.id,
    required this.timestamp,
    required this.kind,
    required this.source,
    required this.title,
    this.detail,
    this.durationSeconds,
    this.earnedCoins,
  });

  final String id;
  final int timestamp;
  final String kind;
  final String source;
  final String title;
  final String? detail;
  final int? durationSeconds;
  final int? earnedCoins;

  factory CompanionTimelineEntry.fromJson(Map<String, dynamic> json) =>
      CompanionTimelineEntry(
        id: (json['id'] as String?) ?? '',
        timestamp: (json['timestamp'] as num?)?.toInt() ?? 0,
        kind: (json['kind'] as String?) ?? 'session_completed',
        source: (json['source'] as String?) ?? 'Agent',
        title: (json['title'] as String?) ?? '伴工记录',
        detail: json['detail'] as String?,
        durationSeconds: (json['durationSeconds'] as num?)?.toInt(),
        earnedCoins: (json['earnedCoins'] as num?)?.toInt(),
      );
}

/// 跨端伴工复盘完整摘要（GET /v1/companion/summary）
class CompanionSummary {
  const CompanionSummary({
    required this.generatedAt,
    required this.todayDate,
    required this.today,
    required this.last7Days,
    required this.recentTimeline,
  });

  final int generatedAt;
  final String todayDate;
  final CompanionPeriodStats today;
  final CompanionPeriodStats last7Days;
  final List<CompanionTimelineEntry> recentTimeline;

  bool get hasActivity =>
      last7Days.activeSeconds > 0 ||
      last7Days.completedSessions > 0 ||
      last7Days.manualDecisions > 0 ||
      last7Days.autoApprovedDecisions > 0 ||
      recentTimeline.isNotEmpty;

  factory CompanionSummary.fromJson(Map<String, dynamic> json) {
    final rawTimeline = (json['recentTimeline'] as List<dynamic>?) ?? const [];
    final emptyStats = const {
      'activeMinutes': 0,
      'activeSeconds': 0,
      'completedSessions': 0,
      'manualDecisions': 0,
      'autoApprovedDecisions': 0,
      'earnedCoins': 0,
      'byAgent': <dynamic>[],
    };
    return CompanionSummary(
      generatedAt: (json['generatedAt'] as num?)?.toInt() ?? 0,
      todayDate: (json['todayDate'] as String?) ?? '',
      today: CompanionPeriodStats.fromJson(
        (json['today'] as Map<String, dynamic>?) ?? emptyStats,
      ),
      last7Days: CompanionPeriodStats.fromJson(
        (json['last7Days'] as Map<String, dynamic>?) ?? emptyStats,
      ),
      recentTimeline: rawTimeline
          .whereType<Map<String, dynamic>>()
          .map(CompanionTimelineEntry.fromJson)
          .toList(growable: false),
    );
  }
}

/// 格式化伴工时长（<60s 显示 Xs，>=60s 显示 Xm 或 XhYm）
String formatCompanionDuration(int totalSeconds) {
  final sec = totalSeconds < 0 ? 0 : totalSeconds;
  if (sec < 60) return '${sec}s';
  final mins = sec ~/ 60;
  if (mins < 60) return '${mins}m';
  final hours = mins ~/ 60;
  final rem = mins % 60;
  return rem > 0 ? '${hours}h${rem}m' : '${hours}h';
}

/// 跨端同步的宠物状态快照封装（手机主屏 <-> 桌面连接器 <-> 桌面版）
class RemotePetSnapshotRecord {
  const RemotePetSnapshotRecord({
    required this.snapshot,
    required this.updatedAt,
    required this.source,
    this.deviceId,
    required this.revision,
  });

  final PocketPetSnapshot snapshot;
  final int updatedAt;
  final String source;
  final String? deviceId;
  final int revision;

  static RemotePetSnapshotRecord? tryFromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final rawSnap = json['snapshot'];
    if (rawSnap is! Map<String, dynamic>) return null;
    try {
      final rawDeviceId = (json['deviceId'] as String?)?.trim();
      return RemotePetSnapshotRecord(
        snapshot: PocketPetSnapshot.fromJson(rawSnap),
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
        source: (json['source'] as String?) ?? 'remote',
        deviceId: (rawDeviceId != null && rawDeviceId.isNotEmpty)
            ? rawDeviceId
            : null,
        revision: (json['revision'] as num?)?.toInt() ?? 1,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 连接器中单个 AI 工具接入状态描述符（GET /v1/integrations）
class BridgeIntegrationItem {
  const BridgeIntegrationItem({
    required this.id,
    required this.name,
    required this.description,
    required this.configPath,
    required this.configured,
    this.installed = false,
    required this.autoConfigurable,
    required this.format,
    required this.snippetPreview,
  });

  final String id;
  final String name;
  final String description;
  final String configPath;
  final bool configured;
  /// 本机是否检测到已安装该工具（旧服务端缺省为 false，兼容回退展示）
  final bool installed;
  final bool autoConfigurable;
  final String format;
  final String snippetPreview;

  factory BridgeIntegrationItem.fromJson(Map<String, dynamic> json) =>
      BridgeIntegrationItem(
        id: (json['id'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        description: (json['description'] as String?) ?? '',
        configPath: (json['configPath'] as String?) ?? '',
        configured: (json['configured'] as bool?) ?? false,
        installed: (json['installed'] as bool?) ?? false,
        autoConfigurable: (json['autoConfigurable'] as bool?) ?? false,
        format: (json['format'] as String?) ?? 'json',
        snippetPreview: (json['snippetPreview'] as String?) ?? '',
      );
}

/// 轻量二维码位图矩阵（由连接器 GET /v1/pairing 返回，供桌面 App 无三方依赖绘制）
class PairingQrMatrix {
  const PairingQrMatrix({
    required this.size,
    required this.rows,
  });

  final int size;
  final List<String> rows;

  bool get isValid => size > 0 && rows.length == size;

  static PairingQrMatrix? tryFromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final size = (json['size'] as num?)?.toInt() ?? 0;
    final rawRows = (json['rows'] as List<dynamic>?) ?? const [];
    final rows = rawRows.whereType<String>().toList(growable: false);
    if (size <= 0 || rows.length != size) return null;
    return PairingQrMatrix(size: size, rows: rows);
  }
}

/// 手机扫码配对信息详情（GET /v1/pairing）
class BridgePairingDetails {
  const BridgePairingDetails({
    required this.bridgeId,
    required this.lanUrl,
    this.tailscaleUrl,
    required this.pairingUri,
    this.qrMatrix,
  });

  final String bridgeId;
  final String lanUrl;
  final String? tailscaleUrl;
  final String pairingUri;
  final PairingQrMatrix? qrMatrix;

  static BridgePairingDetails? tryFromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final payload = json['payload'] as Map<String, dynamic>? ?? const {};
    final uri = (json['pairingUri'] as String?)?.trim() ?? '';
    final lanUrl = (payload['lanUrl'] as String?)?.trim() ?? '';
    if (uri.isEmpty && lanUrl.isEmpty) return null;
    return BridgePairingDetails(
      bridgeId: (payload['bridgeId'] as String?) ?? '',
      lanUrl: lanUrl,
      tailscaleUrl: (payload['tailscaleUrl'] as String?)?.trim(),
      pairingUri: uri,
      qrMatrix: PairingQrMatrix.tryFromJson(
        json['qrMatrix'] as Map<String, dynamic>?,
      ),
    );
  }
}

/// 自动探测到的本机/环境可用 AI 模型服务（零明文密钥）
class DiscoveredAiProvider {
  const DiscoveredAiProvider({
    required this.id,
    required this.label,
    required this.baseUrl,
    required this.models,
    required this.recommendedModel,
    this.requiresApiKey = false,
    this.source = 'local_service',
    this.hint = '',
  });

  final String id;
  final String label;
  final String baseUrl;
  final List<String> models;
  final String recommendedModel;
  final bool requiresApiKey;
  final String source; // 'local_service' | 'environment'
  final String hint;

  bool get isLocalService => source == 'local_service';

  factory DiscoveredAiProvider.fromJson(Map<String, dynamic> json) {
    final rawModels = (json['models'] as List<dynamic>?) ?? const [];
    final models = rawModels
        .whereType<String>()
        .map((m) => m.trim())
        .where((m) => m.isNotEmpty)
        .toList(growable: false);
    final rec = (json['recommendedModel'] as String?)?.trim() ??
        (models.isNotEmpty ? models.first : '');
    return DiscoveredAiProvider(
      id: (json['id'] as String?) ?? 'local',
      label: (json['label'] as String?) ?? '本地模型',
      baseUrl: (json['baseUrl'] as String?) ?? '',
      models: models,
      recommendedModel: rec,
      requiresApiKey: (json['requiresApiKey'] as bool?) ?? false,
      source: (json['source'] as String?) ?? 'local_service',
      hint: (json['hint'] as String?) ?? '',
    );
  }
}

/// 连接器一站式开箱初始化结果（POST /v1/quickstart）
class BridgeQuickstartResult {
  const BridgeQuickstartResult({
    required this.ok,
    required this.message,
    this.steps = const [],
    this.integrations = const [],
    this.serviceStatus,
    this.aiConfig,
    this.pairing,
    this.aiAutoConfigured = false,
  });

  final bool ok;
  final String message;
  final List<String> steps;
  final List<BridgeIntegrationItem> integrations;
  final BridgeServiceStatus? serviceStatus;
  final BridgeAiConfigSummary? aiConfig;
  final BridgePairingDetails? pairing;
  final bool aiAutoConfigured;
}

/// 桌面连接器脱敏 AI 大模型配置摘要（GET/PATCH /v1/ai/config，严禁包含明文 API Key）
class BridgeAiConfigSummary {
  const BridgeAiConfigSummary({
    required this.baseUrl,
    required this.model,
    required this.apiKeyConfigured,
    this.apiKeyMasked,
    required this.llmReady,
  });

  final String baseUrl;
  final String model;
  final bool apiKeyConfigured;
  final String? apiKeyMasked;
  final bool llmReady;

  static BridgeAiConfigSummary? tryFromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final baseUrl = (json['baseUrl'] as String?)?.trim() ?? '';
    final model = (json['model'] as String?)?.trim() ?? '';
    if (baseUrl.isEmpty && model.isEmpty) return null;
    return BridgeAiConfigSummary(
      baseUrl: baseUrl,
      model: model,
      apiKeyConfigured: (json['apiKeyConfigured'] as bool?) ?? false,
      apiKeyMasked: json['apiKeyMasked'] as String?,
      llmReady: (json['llmReady'] as bool?) ?? false,
    );
  }
}

/// 跨平台桌面连接器开机常驻服务状态（macOS launchd / Linux systemd / Windows Startup）
class BridgeServiceStatus {
  const BridgeServiceStatus({
    required this.platform,
    required this.manager,
    required this.label,
    required this.configPath,
    required this.installed,
    required this.running,
  });

  final String platform;
  final String manager;
  final String label;
  final String configPath;
  final bool installed;
  final bool running;

  String get summaryLabel {
    if (!installed) return '未安装自启';
    return running ? '开机自启运行中 ($manager)' : '已配置开机自启 ($manager)';
  }

  static BridgeServiceStatus? tryFromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    return BridgeServiceStatus(
      platform: (json['platform'] as String?) ?? 'darwin',
      manager: (json['manager'] as String?) ?? 'launchd',
      label: (json['label'] as String?) ?? '',
      configPath: (json['configPath'] as String?) ?? '',
      installed: (json['installed'] as bool?) ?? false,
      running: (json['running'] as bool?) ?? false,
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
    this.activeAgents = const [],
    this.recentResolutions = const [],
    this.petSnapshot,
  });

  final AgentBridgeStatus agentBridge;
  final List<PendingDecision> pendingDecisions;
  final VoiceState voice;
  final String sttProvider;
  final bool silentSubtitleOnly;
  final List<ActiveAgentInfo> activeAgents;
  final List<RemoteDecisionHistoryItem> recentResolutions;
  final RemotePetSnapshotRecord? petSnapshot;
}

class MacBridgePetSnapshotEvent extends MacBridgeEvent {
  const MacBridgePetSnapshotEvent(this.record);
  final RemotePetSnapshotRecord record;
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
    this.platform = 'darwin',
    this.claudeConfigured = false,
    this.codexConfigured = false,
    this.cursorConfigured = false,
    this.windsurfConfigured = false,
    this.opencodeConfigured = false,
    this.antigravityConfigured = false,
    this.deepseekHarnessConfigured = false,
    this.t3SyncActive = false,
    this.serviceStatus,
    this.hasPetSnapshot = false,
    this.petSnapshotRevision = 0,
    this.micInstallHint,
  });

  final String bridgeId;
  final String platform;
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
  final bool windsurfConfigured;
  final bool opencodeConfigured;
  final bool antigravityConfigured;
  final bool deepseekHarnessConfigured;
  final bool t3SyncActive;
  final BridgeServiceStatus? serviceStatus;
  final bool hasPetSnapshot;
  final int petSnapshotRevision;
  final String? micInstallHint;

  String get configuredAgentsSummary {
    final labels = <String>[
      if (claudeConfigured) 'Claude',
      if (codexConfigured) 'Codex',
      if (cursorConfigured) 'Cursor',
      if (windsurfConfigured) 'Windsurf',
      if (opencodeConfigured) 'OpenCode',
      if (antigravityConfigured) 'Antigravity',
      if (deepseekHarnessConfigured) 'DeepSeek Harness',
      if (t3SyncActive) 'T3 Code',
    ];
    return labels.isEmpty ? '未配置（可在连接器中一键接入）' : labels.join(' · ');
  }

  factory MacBridgeDiagnostics.fromJson(Map<String, dynamic> json) {
    final integrations =
        json['agentIntegrations'] as Map<String, dynamic>? ?? const {};
    return MacBridgeDiagnostics(
      bridgeId: (json['bridgeId'] as String?) ?? 'mac',
      platform: (json['platform'] as String?) ?? 'darwin',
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
      windsurfConfigured:
          (integrations['windsurfConfigured'] as bool?) ?? false,
      opencodeConfigured:
          (integrations['opencodeConfigured'] as bool?) ?? false,
      antigravityConfigured:
          (integrations['antigravityConfigured'] as bool?) ?? false,
      deepseekHarnessConfigured:
          (integrations['deepseekHarnessConfigured'] as bool?) ?? false,
      t3SyncActive: (integrations['t3SyncActive'] as bool?) ?? false,
      serviceStatus: BridgeServiceStatus.tryFromJson(
        json['serviceStatus'] as Map<String, dynamic>?,
      ),
      hasPetSnapshot: (json['hasPetSnapshot'] as bool?) ?? false,
      petSnapshotRevision: (json['petSnapshotRevision'] as num?)?.toInt() ?? 0,
      micInstallHint: json['micInstallHint'] as String?,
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
  int _connectEpoch = 0;
  bool _disposed = false;

  MacBridgeConnectionState get connectionState => _state;
  String? get lastError => _lastError;
  MacBridgeConfig? get config => _config;
  String? get activeBaseUrl => _activeBaseUrl ?? _config?.normalizedBaseUrl;
  String? get consoleUrl {
    final base = activeBaseUrl;
    if (base == null || base.isEmpty) return null;
    return '$base/console';
  }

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
    final myEpoch = ++_connectEpoch;
    _config = config;
    _reconnectTimer?.cancel();
    await _closeSocketOnly();
    if (_disposed || myEpoch != _connectEpoch) return;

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
      if (_disposed || myEpoch != _connectEpoch) return;
      try {
        final wsUri = _buildWsUri(candidateBase);
        final session = await _transport.connectWebSocket(
          uri: wsUri,
          headers: {'Authorization': 'Bearer ${config.bearerToken}'},
        );
        // 若握手期间已被更新代次的 connect / disconnect / dispose 抢占，立即关闭过期连接防孤儿泄漏
        if (_disposed || myEpoch != _connectEpoch) {
          await session.close();
          return;
        }
        await _closeSocketOnly();
        if (_disposed || myEpoch != _connectEpoch) {
          await session.close();
          return;
        }
        _ws = session;
        _activeBaseUrl = candidateBase;
        _reconnectAttempt = 0;
        AppLogger.instance.info(
          'bridge',
          'WebSocket 已连接桌面连接器',
          fields: {'baseUrl': candidateBase},
        );
        _setState(MacBridgeConnectionState.connected);

        _wsSub = session.messages.listen(
          _handleRawWsMessage,
          onError: (Object err) {
            if (myEpoch == _connectEpoch) {
              AppLogger.instance.warn(
                'bridge',
                'WebSocket 会话出错，准备重连',
                error: err,
                fields: {'baseUrl': candidateBase},
              );
              _scheduleReconnect('连接中断，正在尝试重连');
            }
          },
          onDone: () {
            if (myEpoch == _connectEpoch) {
              AppLogger.instance.warn(
                'bridge',
                'WebSocket 连接已关闭，准备重连',
                fields: {'baseUrl': candidateBase},
              );
              _scheduleReconnect('连接已断开，正在尝试重连');
            }
          },
        );
        return;
      } catch (err) {
        lastErr = err;
        AppLogger.instance.warn(
          'bridge',
          '尝试连接桌面连接器候选地址失败',
          error: err,
          fields: {'baseUrl': candidateBase},
        );
      }
    }

    if (_disposed || myEpoch != _connectEpoch) return;
    _scheduleReconnect(_friendlyError(lastErr));
  }

  /// 主动断开连接并停止自动重连
  Future<void> disconnect() async {
    _connectEpoch++;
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
      if (res.statusCode != 200 && res.statusCode != 409) {
        AppLogger.instance.warn(
          'bridge',
          'HTTP 决策回执返回异常状态码',
          fields: {
            'decisionId': resolution.decisionId,
            'statusCode': res.statusCode,
          },
        );
      }
      return res.statusCode == 200 || res.statusCode == 409;
    } catch (err) {
      AppLogger.instance.error(
        'bridge',
        '决策回执发送失败',
        error: err,
        fields: {'decisionId': resolution.decisionId},
      );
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
    } catch (err) {
      AppLogger.instance.warn('bridge', '解析 WebSocket 下行 JSON 失败', error: err);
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
            petSnapshot: RemotePetSnapshotRecord.tryFromJson(
              payload['petSnapshot'] as Map<String, dynamic>?,
            ),
          ),
        );

      case 'pet.snapshot':
        final record = RemotePetSnapshotRecord.tryFromJson(
          msg['record'] as Map<String, dynamic>?,
        );
        if (record != null) {
          onEvent?.call(MacBridgePetSnapshotEvent(record));
        }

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
    _connectEpoch++;
    _reconnectTimer?.cancel();
    await _closeSocketOnly();
  }
}
