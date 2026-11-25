import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import type {
  AgentBridgeStatus,
  DecisionOption,
  DecisionResolution,
  PendingDecision,
  VoiceState,
} from '@pocket-pet/protocol';
import { savePersistedBridgeConfig } from './config.js';
import type {
  ActiveAgentSummary,
  AgentStatusReportInput,
  BridgeConfig,
  BridgeStatePayload,
  BridgeWsServerEvent,
  CreateDecisionInput,
  ResolveDecisionResult,
  ResolvedDecisionRecord,
  VoiceIntentResult,
} from './types.js';

interface DecisionWaiter {
  resolve: (record: ResolvedDecisionRecord | null) => void;
  timer: NodeJS.Timeout;
}

interface InternalDecisionMeta {
  decision: PendingDecision;
  callbackUrl?: string;
}

const MAX_RECENT_RESOLUTIONS = 50;
const MAX_OPTION_COUNT = 3;
const MAX_OPTION_LABEL_LEN = 12;

/** 截断过长的选项文案以适配小米 17 Pro 背屏安全热区（建议 <= 12 字） */
function compressDecisionOptions(options?: DecisionOption[]): DecisionOption[] | undefined {
  if (!options || options.length === 0) return undefined;
  return options.slice(0, MAX_OPTION_COUNT).map((opt) => {
    const trimmed = opt.label.trim();
    const compactLabel =
      trimmed.length > MAX_OPTION_LABEL_LEN
        ? `${trimmed.slice(0, MAX_OPTION_LABEL_LEN - 1)}…`
        : trimmed;
    return {
      ...opt,
      label: compactLabel,
    };
  });
}

/** 标准化来源不同的决策回执（兼容背屏 ContentProvider 整包 PetAction 与直接 DecisionResolution） */
export function normalizeResolutionPayload(body: unknown, nowMs = Date.now()): DecisionResolution | null {
  if (!body || typeof body !== 'object') return null;
  const raw = body as Record<string, unknown>;
  const candidate =
    raw.resolution && typeof raw.resolution === 'object'
      ? (raw.resolution as Record<string, unknown>)
      : raw;

  const decisionId = typeof candidate.decisionId === 'string' ? candidate.decisionId.trim() : '';
  const outcome = candidate.outcome;
  const resolvedFrom = candidate.resolvedFrom;

  const validOutcomes = new Set(['approved', 'denied', 'selected', 'deferred']);
  const validSources = new Set(['rearscreen', 'band', 'mobile_app', 'mac']);
  if (
    !decisionId ||
    typeof outcome !== 'string' ||
    !validOutcomes.has(outcome) ||
    typeof resolvedFrom !== 'string' ||
    !validSources.has(resolvedFrom)
  ) {
    return null;
  }

  return {
    decisionId,
    outcome: outcome as DecisionResolution['outcome'],
    selectedOptionId:
      typeof candidate.selectedOptionId === 'string' ? candidate.selectedOptionId : undefined,
    voiceNote: typeof candidate.voiceNote === 'string' ? candidate.voiceNote : undefined,
    resolvedFrom: resolvedFrom as DecisionResolution['resolvedFrom'],
    resolvedAt:
      typeof candidate.resolvedAt === 'number' && Number.isFinite(candidate.resolvedAt)
        ? Math.round(candidate.resolvedAt)
        : nowMs,
  };
}

/**
 * Mac 协同桥接核心状态协调器
 * 负责维护多 Agent 伴工态、一次性待决策队列（防重放 + 高危分级校验）、长轮询等待器与实时广播。
 */
export class BridgeStore {
  private readonly config: BridgeConfig;
  private readonly pending = new Map<string, InternalDecisionMeta>();
  private readonly consumed = new Map<string, ResolvedDecisionRecord>();
  private readonly recentResolutions: ResolvedDecisionRecord[] = [];
  private readonly waiters = new Map<string, Set<DecisionWaiter>>();
  private readonly agents = new Map<string, ActiveAgentSummary>();
  private readonly listeners = new Set<(event: BridgeWsServerEvent) => void>();
  private readonly nowProvider: () => number;
  private readonly callbackDispatcher: (url: string, record: ResolvedDecisionRecord) => Promise<void>;
  private readonly historyFilePath?: string;
  private readonly persistConfigToDisk: boolean;
  private persistInFlight: Promise<void> | null = null;
  private persistDirty = false;
  private historyDirReady = false;

  private earnedCoinsThisSession = 0;
  private lastAgentUpdatedAt: number;
  private voiceState: VoiceState;

  constructor(
    config: BridgeConfig,
    options: {
      nowProvider?: () => number;
      callbackDispatcher?: (url: string, record: ResolvedDecisionRecord) => Promise<void>;
      historyFilePath?: string;
      persistConfigToDisk?: boolean;
    } = {},
  ) {
    this.config = config;
    this.nowProvider = options.nowProvider ?? (() => Date.now());
    this.callbackDispatcher = options.callbackDispatcher ?? defaultCallbackDispatcher;
    this.historyFilePath = options.historyFilePath;
    this.persistConfigToDisk = options.persistConfigToDisk ?? false;
    const now = this.nowProvider();
    this.lastAgentUpdatedAt = now;
    this.voiceState = {
      status: 'idle',
      route: config.voice.preferredRoute,
      silentSubtitleOnly: config.voice.silentSubtitleOnly,
      updatedAt: now,
    };
    this.loadHistoryFromDisk();
  }

  /** 启动时从本地 JSON 文件恢复最近决策归档（损坏时静默跳过，不阻塞服务） */
  private loadHistoryFromDisk(): void {
    if (!this.historyFilePath || !fs.existsSync(this.historyFilePath)) return;
    try {
      const raw = fs.readFileSync(this.historyFilePath, 'utf8');
      const parsed = JSON.parse(raw) as ResolvedDecisionRecord[];
      if (!Array.isArray(parsed)) return;
      for (const item of parsed.slice(0, MAX_RECENT_RESOLUTIONS)) {
        if (item?.decision?.decisionId && item?.resolution?.decisionId) {
          this.recentResolutions.push(item);
          this.consumed.set(item.decision.decisionId, item);
        }
      }
    } catch {
      // 归档文件损坏不阻塞桥接服务启动
    }
  }

  /** 将最近决策归档异步队列化持久化到本地文件，避免同步 writeFileSync 阻塞拍板主链路与事件循环 */
  private persistHistoryToDisk(): void {
    if (!this.historyFilePath) return;
    this.persistDirty = true;
    if (this.persistInFlight) return;
    this.persistInFlight = this.drainPersistQueue().finally(() => {
      this.persistInFlight = null;
      if (this.persistDirty) {
        this.persistHistoryToDisk();
      }
    });
  }

  private async drainPersistQueue(): Promise<void> {
    const filePath = this.historyFilePath;
    if (!filePath) return;
    while (this.persistDirty) {
      this.persistDirty = false;
      const snapshot = `${JSON.stringify(this.recentResolutions, null, 2)}\n`;
      try {
        if (!this.historyDirReady) {
          await fs.promises.mkdir(path.dirname(filePath), { recursive: true });
          this.historyDirReady = true;
        }
        await fs.promises.writeFile(filePath, snapshot, 'utf8');
      } catch {
        // 落盘失败不阻塞实时拍板主链路
      }
    }
  }

  /** 等待挂起的异步归档落盘完成（用于优雅停机与单测验证） */
  async flushPendingPersistence(): Promise<void> {
    if (this.persistInFlight) {
      await this.persistInFlight;
    }
  }

  /** 订阅桥接事件流（供 WebSocket 广播器挂载） */
  subscribe(listener: (event: BridgeWsServerEvent) => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  private broadcast(event: BridgeWsServerEvent): void {
    for (const listener of this.listeners) {
      listener(event);
    }
  }

  /** 清理所有已过期的决策并唤醒其长轮询等待者 */
  pruneExpired(): string[] {
    const now = this.nowProvider();
    const expiredIds: string[] = [];
    for (const [id, meta] of this.pending.entries()) {
      if (meta.decision.expiresAt <= now) {
        this.pending.delete(id);
        expiredIds.push(id);
        this.settleWaiters(id, null);
        this.broadcast({ type: 'decision.expired', decisionId: id });
      }
    }
    return expiredIds;
  }

  /** 创建待用户拍板的决策任务 */
  createDecision(input: CreateDecisionInput): PendingDecision {
    this.pruneExpired();
    const now = this.nowProvider();
    const decisionId = input.decisionId?.trim() || `dec-${now}-${crypto.randomBytes(4).toString('hex')}`;
    const ttlMs = Math.max(5_000, input.ttlMs ?? this.config.defaultDecisionTtlMs);
    const compressedOptions = compressDecisionOptions(input.options);
    const kind = input.kind ?? (compressedOptions && compressedOptions.length > 0 ? 'choice' : 'approval');

    const decision: PendingDecision = {
      decisionId,
      source: input.source.trim() || 'Mac Agent',
      kind,
      riskLevel: input.riskLevel ?? 'medium',
      title: input.title.trim(),
      summary: input.summary.trim(),
      ...(input.commandPreview ? { commandPreview: input.commandPreview } : {}),
      ...(input.diffPreview ? { diffPreview: input.diffPreview } : {}),
      ...(compressedOptions ? { options: compressedOptions } : {}),
      createdAt: now,
      expiresAt: now + ttlMs,
    };

    this.pending.set(decisionId, {
      decision,
      callbackUrl: input.callbackUrl,
    });
    this.broadcast({ type: 'decision.created', decision });
    return decision;
  }

  /** 读取单条未决或已归档决策 */
  getDecision(decisionId: string): {
    status: 'pending' | 'resolved' | 'not_found';
    decision?: PendingDecision;
    resolution?: DecisionResolution;
  } {
    this.pruneExpired();
    const pendingMeta = this.pending.get(decisionId);
    if (pendingMeta) {
      return { status: 'pending', decision: pendingMeta.decision };
    }
    const resolved = this.consumed.get(decisionId);
    if (resolved) {
      return { status: 'resolved', decision: resolved.decision, resolution: resolved.resolution };
    }
    return { status: 'not_found' };
  }

  /** 列出全部未决决策（最新优先） */
  listPendingDecisions(): PendingDecision[] {
    this.pruneExpired();
    return Array.from(this.pending.values())
      .map((m) => m.decision)
      .sort((a, b) => b.createdAt - a.createdAt);
  }

  /**
   * 外部端已处理待办时的静默消单（如用户在 T3 Code 桌面端直接回答）：
   * 仅移除待办并广播 decision.expired，不伪造 approved 记录也不发放额外金币。
   */
  dismissDecision(decisionId: string): boolean {
    const existed = this.pending.delete(decisionId);
    if (!existed) return false;
    this.settleWaiters(decisionId, null);
    this.broadcast({ type: 'decision.expired', decisionId });
    return true;
  }

  /**
   * 消费一条决策回执（严格防重放、防过期，并守住 critical 不可在背屏/手环直接批准的安全红线）
   */
  resolveDecision(resolution: DecisionResolution): ResolveDecisionResult {
    const now = this.nowProvider();
    const { decisionId } = resolution;

    // 先检查目标本身是否已超时过期，避免被 pruneExpired() 抢先删除后误报 404
    const targetBeforePrune = this.pending.get(decisionId);
    if (targetBeforePrune && targetBeforePrune.decision.expiresAt <= now) {
      this.pending.delete(decisionId);
      this.settleWaiters(decisionId, null);
      this.broadcast({ type: 'decision.expired', decisionId });
      this.pruneExpired();
      return {
        ok: false,
        statusCode: 410,
        code: 'DECISION_EXPIRED',
        message: '该决策已超时过期。',
      };
    }

    this.pruneExpired();

    const already = this.consumed.get(decisionId);
    if (already) {
      return {
        ok: false,
        statusCode: 409,
        code: 'ALREADY_RESOLVED',
        message: '该决策已被消费，禁止重复回放。',
        existingResolution: already.resolution,
      };
    }

    const meta = this.pending.get(decisionId);
    if (!meta) {
      return {
        ok: false,
        statusCode: 404,
        code: 'DECISION_NOT_FOUND',
        message: '未找到对应的待拍板决策或该决策已过期。',
      };
    }

    // 红线：极高危操作严禁从小米背屏或小米手环直接批准，必须回到主屏 App 或电脑端审阅
    const isSecondaryHardware =
      resolution.resolvedFrom === 'rearscreen' || resolution.resolvedFrom === 'band';
    if (
      meta.decision.riskLevel === 'critical' &&
      isSecondaryHardware &&
      resolution.outcome === 'approved'
    ) {
      return {
        ok: false,
        statusCode: 403,
        code: 'CRITICAL_REQUIRES_MAIN_SCREEN',
        message: '极高危决策禁止在背屏或手环直接批准，请打开主屏 App 审阅完整 Diff 后确认。',
      };
    }

    // 背屏或手环选择「稍后在主屏审阅」：保留任务在主屏信箱，不立即终结 Agent 等待
    if (resolution.outcome === 'deferred' && isSecondaryHardware) {
      const record: ResolvedDecisionRecord = {
        decision: meta.decision,
        resolution,
      };
      this.broadcast({
        type: 'decision.resolved',
        record,
        deferredForMainScreen: true,
      });
      return { ok: true, record, deferredForMainScreen: true };
    }

    // 多选校验：若为 selected，必须匹配合法 optionId
    if (resolution.outcome === 'selected' && meta.decision.options) {
      const matched = meta.decision.options.some((o) => o.id === resolution.selectedOptionId);
      if (!matched) {
        return {
          ok: false,
          statusCode: 400,
          code: 'INVALID_RESOLUTION',
          message: '所选方案 ID 不在当前决策选项列表中。',
        };
      }
    }

    this.pending.delete(decisionId);
    const record: ResolvedDecisionRecord = {
      decision: meta.decision,
      resolution,
    };
    this.consumed.set(decisionId, record);
    this.recentResolutions.unshift(record);
    if (this.recentResolutions.length > MAX_RECENT_RESOLUTIONS) {
      this.recentResolutions.length = MAX_RECENT_RESOLUTIONS;
    }
    this.persistHistoryToDisk();

    // 拍板奖励计入本会话伴工收益
    if (resolution.outcome !== 'deferred') {
      this.earnedCoinsThisSession += 20;
    }

    this.settleWaiters(decisionId, record);
    this.broadcast({ type: 'decision.resolved', record });
    this.broadcast({
      type: 'agent.status',
      agentBridge: this.getAgentBridgeStatus(),
      activeAgents: this.listActiveAgents(),
    });

    if (meta.callbackUrl) {
      void this.callbackDispatcher(meta.callbackUrl, record).catch(() => {
        // 异步回调失败不影响主流程与幂等状态
      });
    }

    return { ok: true, record };
  }

  /** 长轮询等待指定决策拍板结果（供 Hook 脚本、MCP 工具与 Webhook 调用方使用） */
  waitForResolution(decisionId: string, timeoutMs = 120_000): Promise<ResolvedDecisionRecord | null> {
    this.pruneExpired();
    const already = this.consumed.get(decisionId);
    if (already) return Promise.resolve(already);

    const meta = this.pending.get(decisionId);
    if (!meta) return Promise.resolve(null);

    const effectiveTimeout = Math.max(
      1_000,
      Math.min(timeoutMs, Math.max(1_000, meta.decision.expiresAt - this.nowProvider())),
    );

    return new Promise<ResolvedDecisionRecord | null>((resolve) => {
      const waiterSet = this.waiters.get(decisionId) ?? new Set<DecisionWaiter>();
      const waiter: DecisionWaiter = {
        resolve: (record) => {
          clearTimeout(waiter.timer);
          resolve(record);
        },
        timer: setTimeout(() => {
          waiterSet.delete(waiter);
          if (waiterSet.size === 0) {
            this.waiters.delete(decisionId);
          }
          resolve(null);
        }, effectiveTimeout),
      };
      waiter.timer.unref?.();
      waiterSet.add(waiter);
      this.waiters.set(decisionId, waiterSet);
    });
  }

  private settleWaiters(decisionId: string, record: ResolvedDecisionRecord | null): void {
    const waiterSet = this.waiters.get(decisionId);
    if (!waiterSet) return;
    this.waiters.delete(decisionId);
    for (const waiter of waiterSet) {
      waiter.resolve(record);
    }
  }

  /** 上报并聚合电脑端 Agent 伴工运行态 */
  reportAgentStatus(input: AgentStatusReportInput): AgentBridgeStatus {
    const now = this.nowProvider();
    const existing = this.agents.get(input.agentId);

    if (input.state === 'working') {
      this.agents.set(input.agentId, {
        agentId: input.agentId,
        source: input.source,
        state: 'working',
        taskSummary: input.taskSummary,
        startedAt: existing?.state === 'working' ? existing.startedAt : now,
        updatedAt: now,
      });
    } else {
      // 任务完成按伴工时长折算少量金币（最少 5 金币，封顶 40 金币），或叠加显式增量
      if (input.state === 'completed' && existing?.state === 'working') {
        const elapsedMinutes = Math.max(1, Math.round((now - existing.startedAt) / 60_000));
        const durationCoins = Math.min(40, Math.max(5, elapsedMinutes * 2));
        this.earnedCoinsThisSession += durationCoins;
      }
      this.agents.delete(input.agentId);
    }

    if (typeof input.earnedCoinsDelta === 'number' && input.earnedCoinsDelta > 0) {
      this.earnedCoinsThisSession += Math.round(input.earnedCoinsDelta);
    }

    this.lastAgentUpdatedAt = now;
    const status = this.getAgentBridgeStatus();
    this.broadcast({
      type: 'agent.status',
      agentBridge: status,
      activeAgents: this.listActiveAgents(),
    });
    return status;
  }

  /** 汇总当前 AgentBridgeStatus（与 packages/protocol/types.ts 严格对齐） */
  getAgentBridgeStatus(): AgentBridgeStatus {
    const activeAgents = Array.from(this.agents.values()).sort((a, b) => b.updatedAt - a.updatedAt);
    const primary = activeAgents[0];
    const summary = primary
      ? primary.taskSummary
        ? `${primary.source} · ${primary.taskSummary}`
        : `${primary.source} · 正在伴工中`
      : undefined;

    return {
      connected: true,
      activeCount: activeAgents.length,
      ...(summary ? { currentTaskSummary: summary } : {}),
      earnedCoinsThisSession: this.earnedCoinsThisSession,
      updatedAt: this.lastAgentUpdatedAt,
    };
  }

  /** 返回所有活跃伴工 Agent 详情（按最近心跳倒序） */
  listActiveAgents(): ActiveAgentSummary[] {
    return Array.from(this.agents.values())
      .map((item) => ({ ...item }))
      .sort((a, b) => b.updatedAt - a.updatedAt);
  }

  /** 返回最近的决策归档记录 */
  listRecentResolutions(limit = MAX_RECENT_RESOLUTIONS): ResolvedDecisionRecord[] {
    const safeLimit = Math.max(1, Math.min(MAX_RECENT_RESOLUTIONS, Math.round(limit)));
    return this.recentResolutions.slice(0, safeLimit);
  }

  /** 更新并广播语音实时状态（字幕 / 思考 / 播报态） */
  updateVoiceState(patch: Partial<VoiceState>, intent?: VoiceIntentResult): VoiceState {
    const now = this.nowProvider();
    this.voiceState = {
      ...this.voiceState,
      ...patch,
      updatedAt: now,
    };
    this.broadcast({ type: 'voice.state', voice: this.voiceState, ...(intent ? { intent } : {}) });
    return this.voiceState;
  }

  /** 同步更新语音/STT 运行配置 */
  updateVoiceConfig(patch: {
    sttProvider?: 'cloud' | 'mlx_whisper';
    silentSubtitleOnly?: boolean;
    ttsEnabled?: boolean;
  }): void {
    if (patch.sttProvider) {
      this.config.stt.provider = patch.sttProvider;
    }
    if (typeof patch.silentSubtitleOnly === 'boolean') {
      this.config.voice.silentSubtitleOnly = patch.silentSubtitleOnly;
      this.voiceState = {
        ...this.voiceState,
        silentSubtitleOnly: patch.silentSubtitleOnly,
        updatedAt: this.nowProvider(),
      };
    }
    if (typeof patch.ttsEnabled === 'boolean') {
      this.config.voice.ttsEnabled = patch.ttsEnabled;
    }
    if (this.persistConfigToDisk) {
      try {
        savePersistedBridgeConfig(this.config);
      } catch {
        // 配置落盘异常不阻塞运行态广播
      }
    }
    this.broadcast({ type: 'bridge.state', payload: this.getStatePayload() });
  }

  /** 获取完整状态快照（用于首连同步与 HTTP GET /v1/state） */
  getStatePayload(): BridgeStatePayload {
    this.pruneExpired();
    return {
      bridgeId: this.config.bridgeId,
      serverTimeMs: this.nowProvider(),
      agentBridge: this.getAgentBridgeStatus(),
      activeAgents: this.listActiveAgents(),
      pendingDecisions: this.listPendingDecisions(),
      recentResolutions: [...this.recentResolutions],
      voice: { ...this.voiceState },
      voiceConfig: {
        sttProvider: this.config.stt.provider,
        silentSubtitleOnly: this.config.voice.silentSubtitleOnly,
        ttsEnabled: this.config.voice.ttsEnabled,
        llmConfigured: Boolean(this.config.llm.apiKey),
        cloudSttConfigured: Boolean(this.config.stt.cloudApiKey),
      },
    };
  }

  /** 清理所有挂起的长轮询定时器（服务退出时调用） */
  dispose(): void {
    for (const decisionId of Array.from(this.waiters.keys())) {
      this.settleWaiters(decisionId, null);
    }
  }
}

async function defaultCallbackDispatcher(
  callbackUrl: string,
  record: ResolvedDecisionRecord,
): Promise<void> {
  await fetch(callbackUrl, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(record),
    signal: AbortSignal.timeout(5_000),
  });
}
