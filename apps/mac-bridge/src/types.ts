import type {
  AgentBridgeStatus,
  DecisionKind,
  DecisionOption,
  DecisionResolution,
  DecisionRiskLevel,
  PendingDecision,
  PocketPetSnapshot,
  VoiceState,
} from '@pocket-pet/protocol';

/** 支持的 STT 转写引擎类型 */
export type SttProviderKind = 'cloud' | 'mlx_whisper';

/** Mac 桥接器持久化与运行时配置 */
export interface BridgeConfig {
  bridgeId: string;
  host: string;
  port: number;
  bearerToken: string;
  allowNonPrivateRemote: boolean;
  configFilePath: string;
  defaultDecisionTtlMs: number;
  voice: VoiceRuntimeConfig;
  llm: LlmProviderConfig;
  stt: SttRuntimeConfig;
}

/** 语音运行态配置（默认开启办公静音仅字幕） */
export interface VoiceRuntimeConfig {
  silentSubtitleOnly: boolean;
  ttsEnabled: boolean;
  ttsVoice: string;
  preferredRoute: 'mac_mic' | 'phone_mic';
}

/** OpenAI 兼容 LLM 配置（密钥仅从环境变量或本地配置读取） */
export interface LlmProviderConfig {
  baseUrl: string;
  apiKey?: string;
  model: string;
  timeoutMs: number;
}

/** 可插拔 STT 引擎配置 */
export interface SttRuntimeConfig {
  provider: SttProviderKind;
  cloudBaseUrl: string;
  cloudApiKey?: string;
  cloudModel: string;
  mlxCommand: string;
  mlxModel: string;
  language: string;
  timeoutMs: number;
}

/** 脱敏后的 STT 连接配置摘要（绝不回传明文 API Key） */
export interface BridgeSttConfigSummary {
  provider: SttProviderKind;
  cloudBaseUrl: string;
  cloudModel: string;
  language: string;
  hasApiKey: boolean;
  apiKeyMasked?: string;
  cloudReady: boolean;
  mlxWhisperAvailable?: boolean;
}

/** 二维码配对负载（主屏 App 扫码或粘贴解析） */
export interface PairingPayload {
  schemaVersion: 1;
  bridgeId: string;
  lanUrl: string;
  tailscaleUrl?: string;
  wsPath: string;
  token: string;
  createdAt: number;
}

/** 创建待决策任务输入参数 */
export interface CreateDecisionInput {
  decisionId?: string;
  source: string;
  kind?: DecisionKind;
  riskLevel?: DecisionRiskLevel;
  title: string;
  summary: string;
  commandPreview?: string;
  diffPreview?: string;
  cwd?: string;
  options?: DecisionOption[];
  ttlMs?: number;
  callbackUrl?: string;
}

/** Agent 伴工状态上报输入 */
export interface AgentStatusReportInput {
  agentId: string;
  source: string;
  state: 'working' | 'idle' | 'completed' | 'error';
  taskSummary?: string;
  earnedCoinsDelta?: number;
  durationSeconds?: number;
  cwd?: string;
}

/** 低/中危自动放行白名单允许的风险上限（安全红线：绝不包含 high / critical） */
export type AutoApproveRiskCeiling = 'low' | 'medium';

/** 低/中危审批白名单规则（按来源、工作目录与命令前缀匹配） */
export interface ApprovalWhitelistRule {
  id: string;
  label: string;
  enabled: boolean;
  maxRiskLevel: AutoApproveRiskCeiling;
  source?: string;
  cwdPrefix?: string;
  commandPrefix: string;
  createdAt: number;
  updatedAt: number;
  hitCount: number;
  lastHitAt?: number;
}

/** 新增白名单规则输入参数 */
export interface CreateApprovalRuleInput {
  label?: string;
  enabled?: boolean;
  maxRiskLevel?: string;
  source?: string;
  cwdPrefix?: string;
  commandPrefix: string;
}

/** 更新白名单规则输入参数 */
export interface UpdateApprovalRuleInput {
  label?: string;
  enabled?: boolean;
  maxRiskLevel?: string;
  source?: string;
  cwdPrefix?: string;
  commandPrefix?: string;
}

/** 单日各 Agent 伴工指标 */
export interface CompanionAgentDailyMetrics {
  source: string;
  activeSeconds: number;
  completedSessions: number;
  manualDecisions: number;
  autoApprovedDecisions: number;
  earnedCoins: number;
}

/** 伴工单日统计桶 */
export interface CompanionDailyBucket {
  date: string;
  activeSeconds: number;
  completedSessions: number;
  manualDecisions: number;
  autoApprovedDecisions: number;
  earnedCoins: number;
  byAgent: Record<string, CompanionAgentDailyMetrics>;
}

/** 伴工复盘时间线条目 */
export interface CompanionTimelineItem {
  id: string;
  timestamp: number;
  kind: 'session_completed' | 'session_error' | 'decision_resolved' | 'decision_auto_approved';
  source: string;
  title: string;
  detail?: string;
  durationSeconds?: number;
  earnedCoins?: number;
  riskLevel?: DecisionRiskLevel;
}

/** 周期聚合伴工统计 */
export interface CompanionPeriodSummary {
  activeMinutes: number;
  activeSeconds: number;
  completedSessions: number;
  manualDecisions: number;
  autoApprovedDecisions: number;
  earnedCoins: number;
  byAgent: CompanionAgentDailyMetrics[];
}

/** 伴工复盘完整接口返回 */
export interface CompanionSummaryPayload {
  generatedAt: number;
  todayDate: string;
  today: CompanionPeriodSummary;
  last7Days: CompanionPeriodSummary;
  dailyTrend: Array<{
    date: string;
    activeSeconds: number;
    activeMinutes: number;
    completedSessions: number;
    manualDecisions: number;
    autoApprovedDecisions: number;
    earnedCoins: number;
  }>;
  recentTimeline: CompanionTimelineItem[];
  activeAgents: ActiveAgentSummary[];
}

/** 已归档决策记录 */
export interface ResolvedDecisionRecord {
  decision: PendingDecision;
  resolution: DecisionResolution;
}

/** 决策提交结果（带幂等与安全错误码） */
export type ResolveDecisionResult =
  | { ok: true; record: ResolvedDecisionRecord; deferredForMainScreen?: boolean }
  | {
      ok: false;
      statusCode: 400 | 403 | 404 | 409 | 410;
      code:
        | 'INVALID_RESOLUTION'
        | 'CRITICAL_REQUIRES_MAIN_SCREEN'
        | 'DECISION_NOT_FOUND'
        | 'ALREADY_RESOLVED'
        | 'DECISION_EXPIRED';
      message: string;
      existingResolution?: DecisionResolution;
    };

/** 活跃伴工 Agent 实时摘要（供主屏决策信箱与背屏模拟器透视） */
export interface ActiveAgentSummary {
  agentId: string;
  source: string;
  state: 'working' | 'idle' | 'completed' | 'error';
  taskSummary?: string;
  startedAt: number;
  updatedAt: number;
}

/** 脱敏运行日志级别 */
export type BridgeLogLevel = 'debug' | 'info' | 'warn' | 'error';

/** 连接器结构化运行日志条目（绝不包含任何 Token 或 API Key） */
export interface BridgeLogEntry {
  id: number;
  timestamp: number;
  level: BridgeLogLevel;
  category: string;
  message: string;
  sessionId?: string;
  source?: string;
  fields?: Record<string, unknown>;
}

/** 跨端共享的宠物实时快照封装（手机主屏 <-> 桌面连接器 <-> 桌面版双向同步） */
export interface PetSnapshotSyncRecord {
  snapshot: PocketPetSnapshot;
  updatedAt: number;
  source: string;
  deviceId?: string;
  revision: number;
}

/** 桥接器对移动端与桌面端下发的完整状态快照 */
export interface BridgeStatePayload {
  bridgeId: string;
  serverTimeMs: number;
  agentBridge: AgentBridgeStatus;
  activeAgents: ActiveAgentSummary[];
  pendingDecisions: PendingDecision[];
  recentResolutions: ResolvedDecisionRecord[];
  voice: VoiceState;
  voiceConfig: {
    sttProvider: SttProviderKind;
    silentSubtitleOnly: boolean;
    ttsEnabled: boolean;
    llmConfigured: boolean;
    cloudSttConfigured: boolean;
    cloudBaseUrl?: string;
    cloudModel?: string;
    language?: string;
    cloudSttReady?: boolean;
  };
  /** 最近同步的宠物状态快照（可选，完全向后兼容旧客户端） */
  petSnapshot?: PetSnapshotSyncRecord;
}

/** LLM / 规则意图分流结构化结果 */
export type VoiceIntentResult =
  | {
      intent: 'decision';
      action: 'approve' | 'deny' | 'select' | 'note';
      decisionId: string;
      optionId?: string;
      note?: string;
      replyText: string;
      blockedByRiskPolicy?: boolean;
    }
  | {
      intent: 'pet';
      action: 'feed' | 'snack' | 'clean' | 'medicine' | 'work' | 'study' | 'travel' | 'chat';
      replyText: string;
    };

/** WebSocket 服务端下行事件 */
export type BridgeWsServerEvent =
  | { type: 'auth.ok'; bridgeId: string; serverTimeMs: number }
  | { type: 'auth.error'; message: string }
  | { type: 'bridge.state'; payload: BridgeStatePayload }
  | { type: 'decision.created'; decision: PendingDecision }
  | { type: 'decision.resolved'; record: ResolvedDecisionRecord; deferredForMainScreen?: boolean }
  | { type: 'decision.expired'; decisionId: string }
  | { type: 'agent.status'; agentBridge: AgentBridgeStatus; activeAgents?: ActiveAgentSummary[] }
  | { type: 'voice.state'; voice: VoiceState; intent?: VoiceIntentResult }
  | { type: 'pet.snapshot'; record: PetSnapshotSyncRecord }
  | { type: 'bridge.log'; entry: BridgeLogEntry }
  | { type: 'pong'; serverTimeMs: number }
  | { type: 'error'; code: string; message: string };

/** WebSocket 客户端上行指令 */
export type BridgeWsClientMessage =
  | { type: 'auth'; token: string }
  | { type: 'ping' }
  | { type: 'request_state' }
  | { type: 'resolve_decision'; resolution: DecisionResolution }
  | {
      type: 'pet.sync_snapshot';
      snapshot: PocketPetSnapshot;
      source?: string;
      deviceId?: string;
      force?: boolean;
    }
  | {
      type: 'voice.utterance';
      text?: string;
      audioBase64?: string;
      mimeType?: string;
      route?: 'mac_mic' | 'phone_mic';
      petName?: string;
    }
  | {
      type: 'voice.capture_mac';
      durationSec?: number;
      petName?: string;
    };
