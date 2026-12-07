/** 桌面连接器 Web 控制中心浏览器端严格类型定义 */

export type ConsoleLogLevel = 'debug' | 'info' | 'warn' | 'error';

export type DecisionRiskLevel = 'low' | 'medium' | 'high' | 'critical';

export interface ConsoleDecisionOption {
  id: string;
  label: string;
  recommended?: boolean;
}

export interface ConsolePendingDecision {
  decisionId: string;
  source: string;
  kind?: string;
  riskLevel: DecisionRiskLevel;
  title: string;
  summary: string;
  commandPreview?: string;
  diffPreview?: string;
  options?: ConsoleDecisionOption[];
  expiresAt: number;
}

export interface ConsoleResolvedRecord {
  decision: ConsolePendingDecision;
  resolution: {
    decisionId: string;
    outcome: 'approved' | 'denied' | 'selected' | 'deferred';
    selectedOptionId?: string;
    voiceNote?: string;
    resolvedFrom: string;
    resolvedAt: number;
  };
}

export interface ConsoleActiveAgent {
  agentId: string;
  source: string;
  state: string;
  taskSummary?: string;
}

export interface ConsoleVoiceState {
  transcript?: string;
  replyText?: string;
}

export interface ConsoleVoiceConfig {
  sttProvider?: string;
  silentSubtitleOnly?: boolean;
}

export interface ConsolePetSnapshotRecord {
  source: string;
  deviceId?: string;
  revision: number;
  updatedAt: number;
  snapshot?: {
    expression: string;
    pet: {
      name: string;
      level: number;
      coins: number;
      kilnShards?: number;
      travelStamps?: number;
    };
    stats: {
      hunger: number;
      hygiene: number;
      mood: number;
      health: number;
    };
  };
}

export interface ConsoleBridgeState {
  bridgeId?: string;
  agentBridge?: {
    earnedCoinsThisSession?: number;
  };
  activeAgents?: ConsoleActiveAgent[];
  pendingDecisions?: ConsolePendingDecision[];
  recentResolutions?: ConsoleResolvedRecord[];
  voice?: ConsoleVoiceState;
  voiceConfig?: ConsoleVoiceConfig;
  petSnapshot?: ConsolePetSnapshotRecord;
}

export interface ConsoleServiceStatus {
  manager: string;
  installed: boolean;
  running: boolean;
  configPath: string;
}

export interface ConsoleDiagnostics {
  platform?: string;
  uptimeSec?: number;
  connectedClients?: number;
  canCaptureMacMic?: boolean;
  recorderBackend?: string;
  micInstallHint?: string;
  sttProvider?: string;
  cloudSttConfigured?: boolean;
  cloudBaseUrl?: string;
  cloudModel?: string;
  mlxWhisperAvailable?: boolean;
  llmConfigured?: boolean;
  serviceStatus?: ConsoleServiceStatus;
}

export interface ConsoleAiConfig {
  baseUrl?: string;
  model?: string;
  llmReady?: boolean;
  apiKeyConfigured?: boolean;
  apiKeyMasked?: string;
}

export interface ConsoleDiscoveredProvider {
  source: string;
  label: string;
  baseUrl: string;
  recommendedModel: string;
  hint?: string;
  models?: string[];
}

export interface ConsoleAiDiscovery {
  providers?: ConsoleDiscoveredProvider[];
  recommended?: ConsoleDiscoveredProvider;
}

export interface IntegrationDescriptor {
  id: string;
  name: string;
  description: string;
  configPath: string;
  configured: boolean;
  installed: boolean;
  autoConfigurable: boolean;
  snippetPreview: string;
}

export interface ApprovalRuleItem {
  id: string;
  label: string;
  enabled: boolean;
  maxRiskLevel: 'low' | 'medium';
  source?: string;
  cwdPrefix?: string;
  commandPrefix: string;
  hitCount?: number;
}

export interface CompanionAgentMetrics {
  source: string;
  activeSeconds: number;
  completedSessions: number;
}

export interface CompanionPeriodSummary {
  activeSeconds: number;
  completedSessions: number;
  manualDecisions: number;
  autoApprovedDecisions: number;
  earnedCoins: number;
  byAgent?: CompanionAgentMetrics[];
}

export interface CompanionTimelineItem {
  kind: 'session_completed' | 'session_error' | 'decision_resolved' | 'decision_auto_approved';
  source: string;
  title: string;
  detail?: string;
  timestamp: number;
  durationSeconds?: number;
  earnedCoins?: number;
}

export interface CompanionSummaryPayload {
  todayDate: string;
  today: CompanionPeriodSummary;
  last7Days: CompanionPeriodSummary;
  recentTimeline?: CompanionTimelineItem[];
}

export interface ConsoleLogEntry {
  id: number;
  sessionId?: string;
  timestamp: number;
  level: ConsoleLogLevel;
  category: string;
  message: string;
  fields?: Record<string, unknown>;
}

export interface ConsolePairingResponse {
  pairingUri?: string;
  payload?: {
    lanUrl?: string;
    tailscaleUrl?: string;
  };
}

export type ConsoleWsMessage =
  | { type: 'auth.ok' }
  | { type: 'auth.error'; message?: string }
  | { type: 'bridge.state'; payload: ConsoleBridgeState }
  | { type: 'decision.created'; decision: ConsolePendingDecision }
  | {
      type: 'decision.resolved';
      record: ConsoleResolvedRecord;
      deferredForMainScreen?: boolean;
    }
  | { type: 'decision.expired'; decisionId: string }
  | {
      type: 'agent.status';
      agentBridge?: ConsoleBridgeState['agentBridge'];
      activeAgents?: ConsoleActiveAgent[];
    }
  | { type: 'voice.state'; voice: ConsoleVoiceState }
  | { type: 'pet.snapshot'; record: ConsolePetSnapshotRecord }
  | { type: 'bridge.log'; entry: ConsoleLogEntry };

export interface ConsoleState {
  token: string;
  pairingUri: string;
  bridgeState: ConsoleBridgeState | null;
  diagnostics: ConsoleDiagnostics | null;
  aiConfig: ConsoleAiConfig | null;
  aiDiscovery: ConsoleAiDiscovery | null;
  integrations: IntegrationDescriptor[];
  approvalRules: ApprovalRuleItem[];
  companionSummary: CompanionSummaryPayload | null;
  recapRange: 'today' | 'week';
  logs: ConsoleLogEntry[];
  logLevel: ConsoleLogLevel;
  logFilterLevel: '' | 'warn';
  logSearch: string;
  ws: WebSocket | null;
  reconnectTimer: ReturnType<typeof setTimeout> | null;
  criticalUnlocked: Set<string>;
}
