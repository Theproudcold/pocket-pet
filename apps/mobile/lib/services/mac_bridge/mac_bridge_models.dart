import 'dart:convert';

import '../../protocol/models.dart';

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
    const emptyStats = {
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

/// 从 Mac 桥接服务端推送到主屏 App 的实时事件（所有子类保持与基类同库以满足 sealed 约束）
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

/// 低/中危审批白名单规则（对应 mac-bridge ApprovalWhitelistRule）
class BridgeApprovalRule {
  const BridgeApprovalRule({
    required this.id,
    required this.label,
    required this.enabled,
    required this.maxRiskLevel,
    required this.commandPrefix,
    this.source,
    this.cwdPrefix,
    this.hitCount = 0,
    this.createdAt = 0,
    this.updatedAt = 0,
    this.lastHitAt,
  });

  final String id;
  final String label;
  final bool enabled;
  final String maxRiskLevel;
  final String commandPrefix;
  final String? source;
  final String? cwdPrefix;
  final int hitCount;
  final int createdAt;
  final int updatedAt;
  final int? lastHitAt;

  String get riskLabel => maxRiskLevel == 'low' ? '仅低危' : '中危及以下';

  BridgeApprovalRule copyWith({
    String? label,
    bool? enabled,
    String? maxRiskLevel,
    String? commandPrefix,
    String? source,
    String? cwdPrefix,
    int? hitCount,
    int? updatedAt,
  }) =>
      BridgeApprovalRule(
        id: id,
        label: label ?? this.label,
        enabled: enabled ?? this.enabled,
        maxRiskLevel: maxRiskLevel ?? this.maxRiskLevel,
        commandPrefix: commandPrefix ?? this.commandPrefix,
        source: source ?? this.source,
        cwdPrefix: cwdPrefix ?? this.cwdPrefix,
        hitCount: hitCount ?? this.hitCount,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        lastHitAt: lastHitAt,
      );

  factory BridgeApprovalRule.fromJson(Map<String, dynamic> json) =>
      BridgeApprovalRule(
        id: (json['id'] as String?) ?? '',
        label: (json['label'] as String?) ?? '',
        enabled: (json['enabled'] as bool?) ?? true,
        maxRiskLevel: (json['maxRiskLevel'] as String?) == 'low'
            ? 'low'
            : 'medium',
        commandPrefix: (json['commandPrefix'] as String?) ?? '',
        source: (json['source'] as String?)?.trim().isEmpty == true
            ? null
            : json['source'] as String?,
        cwdPrefix: (json['cwdPrefix'] as String?)?.trim().isEmpty == true
            ? null
            : json['cwdPrefix'] as String?,
        hitCount: (json['hitCount'] as num?)?.toInt() ?? 0,
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
        lastHitAt: ((json['lastHitAt'] ?? json['lastMatchedAt']) as num?)
            ?.toInt(),
      );
}

/// 新建低/中危审批白名单草稿
class ApprovalRuleDraft {
  const ApprovalRuleDraft({
    required this.commandPrefix,
    this.label,
    this.maxRiskLevel = 'medium',
    this.source,
    this.cwdPrefix,
    this.enabled = true,
  });

  final String commandPrefix;
  final String? label;
  final String maxRiskLevel;
  final String? source;
  final String? cwdPrefix;
  final bool enabled;

  Map<String, dynamic> toJson() => {
        'commandPrefix': commandPrefix.trim(),
        'maxRiskLevel': maxRiskLevel,
        'enabled': enabled,
        if (label != null && label!.trim().isNotEmpty) 'label': label!.trim(),
        if (source != null && source!.trim().isNotEmpty)
          'source': source!.trim(),
        if (cwdPrefix != null && cwdPrefix!.trim().isNotEmpty)
          'cwdPrefix': cwdPrefix!.trim(),
      };
}

/// 审批白名单变更结果（增删改返回完整同步清单）
class BridgeApprovalRuleMutationResult {
  const BridgeApprovalRuleMutationResult({
    required this.ok,
    required this.message,
    this.rule,
    this.rules = const [],
  });

  final bool ok;
  final String message;
  final BridgeApprovalRule? rule;
  final List<BridgeApprovalRule> rules;
}

/// 桌面连接器脱敏 STT 配置摘要（GET /v1/stt/config，绝不含明文 API Key）
class BridgeSttConfigSummary {
  const BridgeSttConfigSummary({
    required this.provider,
    required this.cloudBaseUrl,
    required this.cloudModel,
    required this.language,
    required this.hasApiKey,
    required this.cloudReady,
    this.apiKeyMasked,
    this.mlxWhisperAvailable = false,
  });

  final String provider;
  final String cloudBaseUrl;
  final String cloudModel;
  final String language;
  final bool hasApiKey;
  final bool cloudReady;
  final String? apiKeyMasked;
  final bool mlxWhisperAvailable;

  static BridgeSttConfigSummary? tryFromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final baseUrl = (json['cloudBaseUrl'] as String?)?.trim() ?? '';
    final model = (json['cloudModel'] as String?)?.trim() ?? '';
    return BridgeSttConfigSummary(
      provider: (json['provider'] as String?) ?? 'cloud',
      cloudBaseUrl: baseUrl,
      cloudModel: model,
      language: (json['language'] as String?)?.trim() ?? 'zh',
      hasApiKey: (json['hasApiKey'] as bool?) ?? false,
      cloudReady: (json['cloudReady'] as bool?) ?? false,
      apiKeyMasked: json['apiKeyMasked'] as String?,
      mlxWhisperAvailable: (json['mlxWhisperAvailable'] as bool?) ?? false,
    );
  }
}
