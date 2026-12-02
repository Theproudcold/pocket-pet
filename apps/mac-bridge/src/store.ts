import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { canonicalPetSyncKey, mergeRemoteSnapshot } from '@pocket-pet/engine';
import type {
  AgentBridgeStatus,
  DecisionOption,
  DecisionResolution,
  PendingDecision,
  PocketPetSnapshot,
  VoiceState,
} from '@pocket-pet/protocol';
import {
  evaluateApprovalRules,
  validateApprovalRuleInput,
} from './approvalRules.js';
import {
  buildCompanionSummary,
  createEmptyCompanionStatsState,
  parseCompanionStatsState,
  recordCompanionDecision,
  recordCompanionSession,
  type CompanionStatsState,
} from './companionStats.js';
import {
  createLogSessionId,
  LOG_LEVEL_WEIGHT,
  parseBridgeLogLevel,
  RotatingJsonlLogSink,
  sanitizeLogFields,
  sanitizeLogText,
} from './logger.js';
import {
  isLlmConfigReady,
  maskApiKey,
  savePersistedBridgeConfig,
} from './config.js';
import type {
  ActiveAgentSummary,
  AgentStatusReportInput,
  ApprovalWhitelistRule,
  BridgeConfig,
  BridgeLogEntry,
  BridgeLogLevel,
  BridgeStatePayload,
  BridgeWsServerEvent,
  CompanionSummaryPayload,
  CreateApprovalRuleInput,
  CreateDecisionInput,
  PetSnapshotSyncRecord,
  ResolveDecisionResult,
  ResolvedDecisionRecord,
  UpdateApprovalRuleInput,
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
const MAX_LOG_ENTRIES = 300;

/** 串行队列化 JSON 原子落盘器（0700 目录 + 0600 文件权限，避免并发写覆盖与主链路阻塞） */
class QueuedJsonFileWriter {
  private readonly filePath: string;
  private readonly serialize: () => string;
  private readonly onError?: (filePath: string, error: unknown) => void;
  private inFlight: Promise<void> | null = null;
  private dirty = false;
  private dirReady = false;

  constructor(
    filePath: string,
    serialize: () => string,
    onError?: (filePath: string, error: unknown) => void,
  ) {
    this.filePath = filePath;
    this.serialize = serialize;
    this.onError = onError;
  }

  enqueue(): void {
    this.dirty = true;
    if (this.inFlight) return;
    this.inFlight = this.drain().finally(() => {
      this.inFlight = null;
      if (this.dirty) {
        this.enqueue();
      }
    });
  }

  async flush(): Promise<void> {
    if (this.inFlight) {
      await this.inFlight;
    }
  }

  private async drain(): Promise<void> {
    while (this.dirty) {
      this.dirty = false;
      const content = this.serialize();
      try {
        if (!this.dirReady) {
          await fs.promises.mkdir(path.dirname(this.filePath), { recursive: true, mode: 0o700 });
          this.dirReady = true;
        }
        const tmpPath = `${this.filePath}.${process.pid}.${crypto.randomBytes(4).toString('hex')}.tmp`;
        try {
          await fs.promises.writeFile(tmpPath, content, { encoding: 'utf8', mode: 0o600 });
          await fs.promises.rename(tmpPath, this.filePath);
        } catch {
          await fs.promises.rm(tmpPath, { force: true }).catch(() => {});
          await fs.promises.writeFile(this.filePath, content, { encoding: 'utf8', mode: 0o600 });
        }
      } catch (err) {
        // 落盘失败不阻塞实时拍板主链路，但通过回调暴露排查告警
        this.onError?.(this.filePath, err);
      }
    }
  }
}

/** 对日志正文做敏感凭据脱敏，严禁将 Bearer Token / API Key 写入运行日志 */
export function sanitizeLogMessage(message: string): string {
  return sanitizeLogText(message);
}

/** 校验宠物同步快照的基本结构合法性 */
function isValidPetSnapshot(value: unknown): value is PocketPetSnapshot {
  if (!value || typeof value !== 'object') return false;
  const raw = value as Record<string, unknown>;
  if (raw.schemaVersion !== 1) return false;
  const pet = raw.pet as Record<string, unknown> | undefined;
  const stats = raw.stats as Record<string, unknown> | undefined;
  const events = raw.events as Record<string, unknown> | undefined;
  return Boolean(
    pet &&
      typeof pet.name === 'string' &&
      typeof pet.level === 'number' &&
      stats &&
      typeof stats.hunger === 'number' &&
      events &&
      typeof events.lastTickAt === 'number' &&
      Number.isFinite(events.lastTickAt),
  );
}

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
  private readonly approvalRules: ApprovalWhitelistRule[] = [];
  private companionStats: CompanionStatsState = createEmptyCompanionStatsState();
  private readonly logs: BridgeLogEntry[] = [];
  private readonly waiters = new Map<string, Set<DecisionWaiter>>();
  private readonly agents = new Map<string, ActiveAgentSummary>();
  private readonly listeners = new Set<(event: BridgeWsServerEvent) => void>();
  private readonly nowProvider: () => number;
  private readonly callbackDispatcher: (url: string, record: ResolvedDecisionRecord) => Promise<void>;
  private readonly historyFilePath?: string;
  private readonly petSnapshotFilePath?: string;
  private readonly pendingDecisionsFilePath?: string;
  private readonly approvalRulesFilePath?: string;
  private readonly companionStatsFilePath?: string;
  private readonly persistConfigToDisk: boolean;
  private readonly historyWriter?: QueuedJsonFileWriter;
  private readonly petSnapshotWriter?: QueuedJsonFileWriter;
  private readonly pendingDecisionsWriter?: QueuedJsonFileWriter;
  private readonly approvalRulesWriter?: QueuedJsonFileWriter;
  private readonly companionStatsWriter?: QueuedJsonFileWriter;
  private readonly logSink?: RotatingJsonlLogSink;
  private readonly sessionId: string;
  private minLogLevel: BridgeLogLevel;
  private readonly onPersistenceError?: (filePath: string, err: unknown) => void;
  private readonly reportedStorageFailures = new Set<string>();
  private logSeq = 0;

  private earnedCoinsThisSession = 0;
  private lastAgentUpdatedAt: number;
  private voiceState: VoiceState;
  private petSnapshotRecord: PetSnapshotSyncRecord | null = null;

  constructor(
    config: BridgeConfig,
    options: {
      nowProvider?: () => number;
      callbackDispatcher?: (url: string, record: ResolvedDecisionRecord) => Promise<void>;
      historyFilePath?: string;
      petSnapshotFilePath?: string;
      pendingDecisionsFilePath?: string;
      approvalRulesFilePath?: string;
      companionStatsFilePath?: string;
      persistConfigToDisk?: boolean;
      logFilePath?: string;
      minLogLevel?: BridgeLogLevel;
      sessionId?: string;
      onPersistenceError?: (filePath: string, err: unknown) => void;
    } = {},
  ) {
    this.config = config;
    this.nowProvider = options.nowProvider ?? (() => Date.now());
    this.callbackDispatcher = options.callbackDispatcher ?? defaultCallbackDispatcher;
    this.historyFilePath = options.historyFilePath;
    this.petSnapshotFilePath = options.petSnapshotFilePath;
    this.pendingDecisionsFilePath = options.pendingDecisionsFilePath;
    this.approvalRulesFilePath = options.approvalRulesFilePath;
    this.companionStatsFilePath = options.companionStatsFilePath;
    this.persistConfigToDisk = options.persistConfigToDisk ?? false;
    this.sessionId = options.sessionId?.trim() || createLogSessionId();
    this.minLogLevel = parseBridgeLogLevel(
      options.minLogLevel ?? process.env.POCKET_PET_LOG_LEVEL,
      'info',
    );
    this.onPersistenceError = options.onPersistenceError;
    if (options.logFilePath) {
      this.logSink = new RotatingJsonlLogSink({
        filePath: options.logFilePath,
        maxBytes: 2 * 1024 * 1024,
        maxFiles: 3,
      });
    }

    const handleWriteError = (filePath: string, err: unknown) => {
      this.reportStorageIssue('写入持久化文件失败', filePath, err);
    };

    if (this.historyFilePath) {
      this.historyWriter = new QueuedJsonFileWriter(
        this.historyFilePath,
        () => `${JSON.stringify(this.recentResolutions, null, 2)}\n`,
        handleWriteError,
      );
    }
    if (this.petSnapshotFilePath) {
      this.petSnapshotWriter = new QueuedJsonFileWriter(
        this.petSnapshotFilePath,
        () => `${JSON.stringify(this.petSnapshotRecord, null, 2)}\n`,
        handleWriteError,
      );
    }
    if (this.pendingDecisionsFilePath) {
      this.pendingDecisionsWriter = new QueuedJsonFileWriter(
        this.pendingDecisionsFilePath,
        () =>
          `${JSON.stringify(
            Array.from(this.pending.values()).map((meta) => ({
              decision: meta.decision,
              ...(meta.callbackUrl ? { callbackUrl: meta.callbackUrl } : {}),
            })),
            null,
            2,
          )}\n`,
        handleWriteError,
      );
    }
    if (this.approvalRulesFilePath) {
      this.approvalRulesWriter = new QueuedJsonFileWriter(
        this.approvalRulesFilePath,
        () => `${JSON.stringify(this.approvalRules, null, 2)}\n`,
        handleWriteError,
      );
    }
    if (this.companionStatsFilePath) {
      this.companionStatsWriter = new QueuedJsonFileWriter(
        this.companionStatsFilePath,
        () => `${JSON.stringify(this.companionStats, null, 2)}\n`,
        handleWriteError,
      );
    }

    const now = this.nowProvider();
    this.lastAgentUpdatedAt = now;
    this.voiceState = {
      status: 'idle',
      route: config.voice.preferredRoute,
      silentSubtitleOnly: config.voice.silentSubtitleOnly,
      updatedAt: now,
    };
    this.loadHistoryFromDisk();
    this.loadPendingDecisionsFromDisk();
    this.loadApprovalRulesFromDisk();
    this.loadCompanionStatsFromDisk();
    this.loadPetSnapshotFromDisk();
    this.appendLog('info', 'system', `桌面连接器已就绪（节点 ${config.bridgeId}）`, {
      sessionId: this.sessionId,
      logLevel: this.minLogLevel,
    });
  }

  private reportStorageIssue(action: string, filePath: string, error: unknown): void {
    this.onPersistenceError?.(filePath, error);
    const key = `${action}:${filePath}`;
    if (this.reportedStorageFailures.has(key)) return;
    this.reportedStorageFailures.add(key);
    this.appendLog('warn', 'storage', `${action}（已忽略以保持运行）`, {
      file: path.basename(filePath),
      error: error instanceof Error ? error.message : String(error),
    });
  }

  /** 启动时从本地 JSON 文件恢复最近决策归档（损坏时跳过并记告警，不阻塞服务） */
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
    } catch (err) {
      this.reportStorageIssue('加载决策归档文件失败', this.historyFilePath, err);
    }
  }

  /** 启动时恢复未过期的待拍板队列，自动剔除过期与已消费条目 */
  private loadPendingDecisionsFromDisk(): void {
    if (!this.pendingDecisionsFilePath || !fs.existsSync(this.pendingDecisionsFilePath)) return;
    try {
      const raw = fs.readFileSync(this.pendingDecisionsFilePath, 'utf8');
      const parsed = JSON.parse(raw) as Array<{
        decision?: PendingDecision;
        callbackUrl?: string;
      }>;
      if (!Array.isArray(parsed)) return;
      const now = this.nowProvider();
      let needCleanup = false;
      for (const item of parsed) {
        const d = item?.decision;
        if (
          !d ||
          typeof d.decisionId !== 'string' ||
          !d.decisionId.trim() ||
          typeof d.source !== 'string' ||
          typeof d.title !== 'string' ||
          typeof d.summary !== 'string' ||
          typeof d.createdAt !== 'number' ||
          !Number.isFinite(d.createdAt) ||
          typeof d.expiresAt !== 'number' ||
          !Number.isFinite(d.expiresAt)
        ) {
          needCleanup = true;
          continue;
        }
        if (d.expiresAt <= now || this.consumed.has(d.decisionId)) {
          needCleanup = true;
          continue;
        }
        this.pending.set(d.decisionId, {
          decision: d,
          ...(typeof item.callbackUrl === 'string' && item.callbackUrl
            ? { callbackUrl: item.callbackUrl }
            : {}),
        });
      }
      if (needCleanup) {
        this.persistPendingDecisionsToDisk();
      }
    } catch (err) {
      this.reportStorageIssue('加载待拍板队列文件失败', this.pendingDecisionsFilePath, err);
    }
  }

  /** 启动时恢复低/中危白名单规则（强制重跑安全校验，拦截任何磁盘篡改的 high/critical 规则） */
  private loadApprovalRulesFromDisk(): void {
    if (!this.approvalRulesFilePath || !fs.existsSync(this.approvalRulesFilePath)) return;
    try {
      const raw = fs.readFileSync(this.approvalRulesFilePath, 'utf8');
      const parsed = JSON.parse(raw) as Array<Partial<ApprovalWhitelistRule>>;
      if (!Array.isArray(parsed)) return;
      let rejectedAny = false;
      const now = this.nowProvider();
      for (const item of parsed) {
        if (!item || typeof item !== 'object' || typeof item.commandPrefix !== 'string') {
          rejectedAny = true;
          continue;
        }
        const check = validateApprovalRuleInput({
          label: item.label,
          enabled: item.enabled,
          maxRiskLevel: item.maxRiskLevel,
          source: item.source,
          cwdPrefix: item.cwdPrefix,
          commandPrefix: item.commandPrefix,
        });
        if (!check.ok) {
          rejectedAny = true;
          continue;
        }
        this.approvalRules.push({
          id:
            typeof item.id === 'string' && item.id.trim()
              ? item.id.trim()
              : `rule-${now}-${crypto.randomBytes(4).toString('hex')}`,
          ...check.value,
          createdAt:
            typeof item.createdAt === 'number' && Number.isFinite(item.createdAt)
              ? Math.round(item.createdAt)
              : now,
          updatedAt:
            typeof item.updatedAt === 'number' && Number.isFinite(item.updatedAt)
              ? Math.round(item.updatedAt)
              : now,
          hitCount:
            typeof item.hitCount === 'number' && Number.isFinite(item.hitCount) && item.hitCount > 0
              ? Math.round(item.hitCount)
              : 0,
          ...(typeof item.lastHitAt === 'number' && Number.isFinite(item.lastHitAt)
            ? { lastHitAt: Math.round(item.lastHitAt) }
            : {}),
        });
      }
      if (rejectedAny) {
        this.persistApprovalRulesToDisk();
      }
    } catch (err) {
      this.reportStorageIssue('加载审批白名单文件失败', this.approvalRulesFilePath, err);
    }
  }

  /** 启动时恢复伴工复盘每日统计与时间线 */
  private loadCompanionStatsFromDisk(): void {
    if (!this.companionStatsFilePath || !fs.existsSync(this.companionStatsFilePath)) return;
    try {
      const raw = fs.readFileSync(this.companionStatsFilePath, 'utf8');
      this.companionStats = parseCompanionStatsState(JSON.parse(raw));
    } catch (err) {
      this.reportStorageIssue('加载伴工统计文件失败', this.companionStatsFilePath, err);
    }
  }

  /** 将最近决策归档异步队列化持久化到本地文件 */
  private persistHistoryToDisk(): void {
    this.historyWriter?.enqueue();
  }

  /** 异步持久化未决待办队列（0600 权限） */
  private persistPendingDecisionsToDisk(): void {
    this.pendingDecisionsWriter?.enqueue();
  }

  /** 异步持久化低/中危审批白名单规则（0600 权限） */
  private persistApprovalRulesToDisk(): void {
    this.approvalRulesWriter?.enqueue();
  }

  /** 异步持久化伴工复盘每日统计与时间线（0600 权限） */
  private persistCompanionStatsToDisk(): void {
    this.companionStatsWriter?.enqueue();
  }

  /** 等待挂起的全部异步归档与快照落盘完成（用于优雅停机与单测验证） */
  async flushPendingPersistence(): Promise<void> {
    await Promise.all([
      this.historyWriter?.flush(),
      this.petSnapshotWriter?.flush(),
      this.pendingDecisionsWriter?.flush(),
      this.approvalRulesWriter?.flush(),
      this.companionStatsWriter?.flush(),
      this.logSink?.flush(),
    ]);
  }

  /** 启动时恢复最近一次跨端同步的宠物状态快照（损坏时记录告警并忽略） */
  private loadPetSnapshotFromDisk(): void {
    if (!this.petSnapshotFilePath || !fs.existsSync(this.petSnapshotFilePath)) return;
    try {
      const raw = fs.readFileSync(this.petSnapshotFilePath, 'utf8');
      const parsed = JSON.parse(raw) as Partial<PetSnapshotSyncRecord>;
      if (isValidPetSnapshot(parsed.snapshot)) {
        this.petSnapshotRecord = {
          snapshot: parsed.snapshot,
          updatedAt:
            typeof parsed.updatedAt === 'number' && Number.isFinite(parsed.updatedAt)
              ? parsed.updatedAt
              : parsed.snapshot.events.lastTickAt,
          source: typeof parsed.source === 'string' && parsed.source ? parsed.source : 'disk',
          ...(typeof parsed.deviceId === 'string' && parsed.deviceId.trim()
            ? { deviceId: parsed.deviceId.trim() }
            : {}),
          revision:
            typeof parsed.revision === 'number' && Number.isFinite(parsed.revision)
              ? parsed.revision
              : 1,
        };
      }
    } catch (err) {
      this.reportStorageIssue('加载宠物快照缓存失败', this.petSnapshotFilePath, err);
    }
  }

  /** 异步持久化共享宠物快照（权限 0600，避免阻塞实时同步主链路） */
  private persistPetSnapshotToDisk(): void {
    if (!this.petSnapshotRecord) return;
    this.petSnapshotWriter?.enqueue();
  }

  /** 获取当前运行日志级别 */
  getLogLevel(): BridgeLogLevel {
    return this.minLogLevel;
  }

  /** 热更新运行日志级别 */
  setLogLevel(level: BridgeLogLevel): void {
    const next = parseBridgeLogLevel(level, this.minLogLevel);
    if (next === this.minLogLevel) return;
    this.minLogLevel = next;
    this.appendLog('info', 'system', `运行日志级别已调整为 ${next}`, { logLevel: next });
  }

  /** 获取当前进程运行会话 ID */
  getSessionId(): string {
    return this.sessionId;
  }

  /** 获取 JSONL 持久化日志路径（未启用持久化时返回 undefined） */
  getLogFilePath(): string | undefined {
    return this.logSink?.filePath;
  }

  /** 获取底层滚动 JSONL 日志写入器（供崩溃兜底同步落盘使用） */
  getLogSink(): RotatingJsonlLogSink | undefined {
    return this.logSink;
  }

  /** 追加一条脱敏结构化运行日志、落盘 JSONL 并按需推送给控制台客户端 */
  appendLog(
    level: BridgeLogLevel,
    category: string,
    message: string,
    fields?: Record<string, unknown>,
  ): BridgeLogEntry {
    const cleanCategory = sanitizeLogText(category.trim() || 'system', 48);
    if (LOG_LEVEL_WEIGHT[level] < LOG_LEVEL_WEIGHT[this.minLogLevel]) {
      return {
        id: 0,
        timestamp: this.nowProvider(),
        level,
        category: cleanCategory,
        message: sanitizeLogMessage(message),
        sessionId: this.sessionId,
        source: 'mac-bridge',
      };
    }

    const cleanFields = sanitizeLogFields(fields);
    const entry: BridgeLogEntry = {
      id: ++this.logSeq,
      timestamp: this.nowProvider(),
      level,
      category: cleanCategory,
      message: sanitizeLogMessage(message),
      sessionId: this.sessionId,
      source: 'mac-bridge',
      ...(cleanFields ? { fields: cleanFields } : {}),
    };

    this.logs.unshift(entry);
    if (this.logs.length > MAX_LOG_ENTRIES) {
      this.logs.length = MAX_LOG_ENTRIES;
    }
    this.logSink?.append(entry);
    if (level !== 'debug' || this.minLogLevel === 'debug') {
      this.broadcast({ type: 'bridge.log', entry });
    }
    return entry;
  }

  /** 读取最近的结构化脱敏运行日志（最新在前），支持条件筛选与磁盘持久化合并 */
  listLogs(
    limitOrOptions:
      | number
      | {
          limit?: number;
          level?: BridgeLogLevel;
          category?: string;
          search?: string;
          includePersisted?: boolean;
        } = 60,
  ): BridgeLogEntry[] {
    const opts =
      typeof limitOrOptions === 'number' ? { limit: limitOrOptions } : limitOrOptions;
    const safeLimit = Math.max(1, Math.min(MAX_LOG_ENTRIES, Math.round(opts.limit ?? 60)));
    const minWeight = opts.level ? LOG_LEVEL_WEIGHT[opts.level] : 0;
    const catFilter = opts.category?.trim().toLowerCase();
    const searchFilter = opts.search?.trim().toLowerCase();

    const merged: BridgeLogEntry[] = [...this.logs];
    if (opts.includePersisted && this.logSink) {
      const diskEntries = this.logSink.readEntries({
        limit: safeLimit * 2,
        minLevel: opts.level,
        category: opts.category,
        search: opts.search,
      });
      const seen = new Set(
        merged.map(
          (item) => `${item.sessionId ?? ''}:${item.id}:${item.timestamp}:${item.category}:${item.message}`,
        ),
      );
      for (const diskItem of diskEntries) {
        const key = `${diskItem.sessionId ?? ''}:${diskItem.id}:${diskItem.timestamp}:${diskItem.category}:${diskItem.message}`;
        if (!seen.has(key)) {
          seen.add(key);
          merged.push(diskItem);
        }
      }
      merged.sort((a, b) => (b.timestamp !== a.timestamp ? b.timestamp - a.timestamp : b.id - a.id));
    }

    const filtered: BridgeLogEntry[] = [];
    for (const item of merged) {
      if (minWeight > 0 && LOG_LEVEL_WEIGHT[item.level] < minWeight) continue;
      if (catFilter && item.category.toLowerCase() !== catFilter) continue;
      if (searchFilter) {
        const hay = `${item.category} ${item.message} ${
          item.fields ? JSON.stringify(item.fields) : ''
        }`.toLowerCase();
        if (!hay.includes(searchFilter)) continue;
      }
      filtered.push({ ...item });
      if (filtered.length >= safeLimit) break;
    }
    return filtered;
  }

  /** 清空内存与异步清理持久化日志文件 */
  clearLogs(): void {
    this.logs.length = 0;
    void this.logSink?.clear();
  }

  /** 异步清空内存与持久化日志文件（等待清理落盘） */
  async clearLogsAsync(): Promise<void> {
    this.logs.length = 0;
    await this.logSink?.clear();
  }

  /** 读取当前跨端共享的最新宠物快照 */
  getPetSnapshot(): PetSnapshotSyncRecord | null {
    return this.petSnapshotRecord ? { ...this.petSnapshotRecord } : null;
  }

  /**
   * 同步来自手机主屏或桌面版的宠物快照：
   * 非强制模式下执行跨端语义安全合并（mergeRemoteSnapshot），保留离线新增收藏/成就/高分；
   * 若入参严格更旧且合并后未吸收任何新进度则拒绝覆盖（accepted=false）；
   * 显式 force=true 可用于备份恢复覆盖。
   */
  syncPetSnapshot(
    snapshot: unknown,
    options: { source?: string; deviceId?: string; force?: boolean } = {},
  ):
    | { ok: true; accepted: boolean; merged?: boolean; record: PetSnapshotSyncRecord }
    | { ok: false; message: string } {
    if (!isValidPetSnapshot(snapshot)) {
      return { ok: false, message: '宠物快照格式无效或缺少必要字段。' };
    }
    const existing = this.petSnapshotRecord;
    const source = (options.source ?? 'unknown').trim() || 'unknown';
    const deviceId = options.deviceId?.trim() || undefined;

    if (!existing || options.force) {
      const nextRecord: PetSnapshotSyncRecord = {
        snapshot,
        updatedAt: this.nowProvider(),
        source,
        ...(deviceId ? { deviceId } : {}),
        revision: (existing?.revision ?? 0) + 1,
      };
      this.petSnapshotRecord = nextRecord;
      this.persistPetSnapshotToDisk();
      this.broadcast({ type: 'pet.snapshot', record: nextRecord });
      this.appendLog(
        'info',
        'pet',
        `已同步宠物快照（${snapshot.pet.name} LV.${snapshot.pet.level} · 来源 ${source} · rev.${nextRecord.revision}）`,
      );
      return { ok: true, accepted: true, merged: false, record: { ...nextRecord } };
    }

    const mergedSnap = mergeRemoteSnapshot(existing.snapshot, snapshot);
    const prevKey = canonicalPetSyncKey(existing.snapshot);
    const nextKey = canonicalPetSyncKey(mergedSnap);
    const incomingTick = snapshot.events.lastTickAt;
    const existingTick = existing.snapshot.events.lastTickAt;

    if (incomingTick < existingTick && nextKey === prevKey) {
      return { ok: true, accepted: false, merged: false, record: { ...existing } };
    }

    const merged = incomingTick < existingTick || nextKey !== canonicalPetSyncKey(snapshot);
    const nextRecord: PetSnapshotSyncRecord = {
      snapshot: mergedSnap,
      updatedAt: this.nowProvider(),
      source,
      ...(deviceId ? { deviceId } : {}),
      revision: existing.revision + 1,
    };
    this.petSnapshotRecord = nextRecord;
    this.persistPetSnapshotToDisk();
    this.broadcast({ type: 'pet.snapshot', record: nextRecord });
    this.appendLog(
      'info',
      'pet',
      `${merged ? '已语义合并' : '已同步'}宠物快照（${mergedSnap.pet.name} LV.${mergedSnap.pet.level} · 来源 ${source} · rev.${nextRecord.revision}）`,
    );
    return { ok: true, accepted: true, merged, record: { ...nextRecord } };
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
    if (expiredIds.length > 0) {
      this.persistPendingDecisionsToDisk();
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
    this.persistPendingDecisionsToDisk();
    this.broadcast({ type: 'decision.created', decision });
    this.appendLog(
      decision.riskLevel === 'high' || decision.riskLevel === 'critical' ? 'warn' : 'info',
      'decision',
      `新建待拍板 [${decision.riskLevel}] ${decision.source} · ${decision.title}`,
    );
    return decision;
  }

  /** 读取所有低/中危审批白名单规则 */
  listApprovalRules(): ApprovalWhitelistRule[] {
    return this.approvalRules.map((rule) => ({ ...rule }));
  }

  /** 新增一条低/中危审批白名单规则（硬件级拦截 high / critical 与链式命令注入） */
  createApprovalRule(
    input: CreateApprovalRuleInput,
  ):
    | { ok: true; rule: ApprovalWhitelistRule; rules: ApprovalWhitelistRule[] }
    | { ok: false; message: string } {
    const check = validateApprovalRuleInput(input);
    if (!check.ok) {
      return check;
    }
    const now = this.nowProvider();
    const rule: ApprovalWhitelistRule = {
      id: `rule-${now}-${crypto.randomBytes(4).toString('hex')}`,
      ...check.value,
      createdAt: now,
      updatedAt: now,
      hitCount: 0,
    };
    this.approvalRules.unshift(rule);
    this.persistApprovalRulesToDisk();
    this.appendLog(
      'info',
      'security',
      `新增低/中危自动放行规则「${rule.label}」（上限 ${rule.maxRiskLevel}）`,
    );
    return {
      ok: true,
      rule: { ...rule },
      rules: this.listApprovalRules(),
    };
  }

  /** 更新或启停指定白名单规则 */
  updateApprovalRule(
    ruleId: string,
    patch: UpdateApprovalRuleInput,
  ):
    | { ok: true; rule: ApprovalWhitelistRule; rules: ApprovalWhitelistRule[] }
    | { ok: false; statusCode: 400 | 404; message: string } {
    const idx = this.approvalRules.findIndex((r) => r.id === ruleId);
    if (idx < 0) {
      return { ok: false, statusCode: 404, message: '未找到指定的白名单规则。' };
    }
    const current = this.approvalRules[idx]!;
    const check = validateApprovalRuleInput(patch, current);
    if (!check.ok) {
      return { ok: false, statusCode: 400, message: check.message };
    }
    const updated: ApprovalWhitelistRule = {
      ...current,
      ...check.value,
      updatedAt: this.nowProvider(),
    };
    this.approvalRules[idx] = updated;
    this.persistApprovalRulesToDisk();
    this.appendLog(
      'info',
      'security',
      `已更新白名单规则「${updated.label}」（${updated.enabled ? '启用' : '停用'}）`,
    );
    return {
      ok: true,
      rule: { ...updated },
      rules: this.listApprovalRules(),
    };
  }

  /** 删除一条白名单规则 */
  deleteApprovalRule(ruleId: string): boolean {
    const idx = this.approvalRules.findIndex((r) => r.id === ruleId);
    if (idx < 0) return false;
    const [removed] = this.approvalRules.splice(idx, 1);
    this.persistApprovalRulesToDisk();
    this.appendLog('info', 'security', `已移除白名单规则「${removed?.label ?? ruleId}」`);
    return true;
  }

  /**
   * 检查新建审批是否命中低/中危白名单规则并直接自动放行：
   * - 仅允许 low / medium 且非 choice / 非敏感高危命令进入自动放行；
   * - 自动放行记录进入归档、防重放集合与伴工复盘，但不发放额外釉币以免刷币。
   */
  tryAutoApproveDecision(
    input: CreateDecisionInput,
  ):
    | { matched: false }
    | { matched: true; rule: ApprovalWhitelistRule; record: ResolvedDecisionRecord } {
    this.pruneExpired();
    const compressedOptions = compressDecisionOptions(input.options);
    const kind = input.kind ?? (compressedOptions && compressedOptions.length > 0 ? 'choice' : 'approval');
    const riskLevel = input.riskLevel ?? 'medium';
    const source = input.source.trim() || 'Mac Agent';

    const matchedRule = evaluateApprovalRules(this.approvalRules, {
      source,
      kind,
      riskLevel,
      commandPreview: input.commandPreview,
      cwd: input.cwd,
    });
    if (!matchedRule) {
      return { matched: false };
    }

    const explicitId = input.decisionId?.trim();
    if (explicitId && (this.consumed.has(explicitId) || this.pending.has(explicitId))) {
      return { matched: false };
    }

    const now = this.nowProvider();
    const decisionId = explicitId || `dec-${now}-${crypto.randomBytes(4).toString('hex')}`;
    const ttlMs = Math.max(5_000, input.ttlMs ?? this.config.defaultDecisionTtlMs);
    const decision: PendingDecision = {
      decisionId,
      source,
      kind,
      riskLevel,
      title: input.title.trim(),
      summary: input.summary.trim(),
      ...(input.commandPreview ? { commandPreview: input.commandPreview } : {}),
      ...(input.diffPreview ? { diffPreview: input.diffPreview } : {}),
      ...(compressedOptions ? { options: compressedOptions } : {}),
      createdAt: now,
      expiresAt: now + ttlMs,
    };
    const resolution: DecisionResolution = {
      decisionId,
      outcome: 'approved',
      voiceNote: `命中白名单规则「${matchedRule.label}」自动放行`,
      resolvedFrom: 'mac',
      resolvedAt: now,
    };
    const record: ResolvedDecisionRecord = { decision, resolution };

    this.consumed.set(decisionId, record);
    this.recentResolutions.unshift(record);
    if (this.recentResolutions.length > MAX_RECENT_RESOLUTIONS) {
      this.recentResolutions.length = MAX_RECENT_RESOLUTIONS;
    }
    this.persistHistoryToDisk();

    matchedRule.hitCount += 1;
    matchedRule.lastHitAt = now;
    matchedRule.updatedAt = now;
    this.persistApprovalRulesToDisk();

    recordCompanionDecision(this.companionStats, {
      timestampMs: now,
      source: decision.source,
      kind: 'decision_auto_approved',
      title: decision.title,
      detail: decision.commandPreview ?? matchedRule.label,
      earnedCoins: 0,
      riskLevel: decision.riskLevel,
    });
    this.persistCompanionStatsToDisk();

    this.broadcast({ type: 'decision.resolved', record });
    this.appendLog(
      'info',
      'decision',
      `白名单自动放行 [${decision.riskLevel}] ${decision.source} · ${decision.title}（规则：${matchedRule.label}）`,
    );

    if (input.callbackUrl) {
      void this.callbackDispatcher(input.callbackUrl, record).catch((err) => {
        this.appendLog('warn', 'decision', '自动放行回调推送失败', {
          decisionId: decision.decisionId,
          error: err instanceof Error ? err.message : String(err),
        });
      });
    }

    return {
      matched: true,
      rule: { ...matchedRule },
      record,
    };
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
    const meta = this.pending.get(decisionId);
    const existed = this.pending.delete(decisionId);
    if (!existed) return false;
    this.persistPendingDecisionsToDisk();
    this.settleWaiters(decisionId, null);
    this.broadcast({ type: 'decision.expired', decisionId });
    this.appendLog('info', 'decision', `已静默忽略待办：${meta?.decision.title ?? decisionId}`);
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
      this.persistPendingDecisionsToDisk();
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
    this.persistPendingDecisionsToDisk();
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

    // 拍板奖励计入本会话伴工收益与持久化伴工复盘
    let earnedCoins = 0;
    if (resolution.outcome !== 'deferred') {
      earnedCoins = 20;
      this.earnedCoinsThisSession += earnedCoins;
    }
    recordCompanionDecision(this.companionStats, {
      timestampMs: now,
      source: meta.decision.source,
      kind: 'decision_resolved',
      title: meta.decision.title,
      detail: meta.decision.commandPreview ?? resolution.outcome,
      earnedCoins,
      riskLevel: meta.decision.riskLevel,
    });
    this.persistCompanionStatsToDisk();

    this.settleWaiters(decisionId, record);
    this.broadcast({ type: 'decision.resolved', record });
    this.broadcast({
      type: 'agent.status',
      agentBridge: this.getAgentBridgeStatus(),
      activeAgents: this.listActiveAgents(),
    });
    this.appendLog(
      'info',
      'decision',
      `已拍板「${meta.decision.title}」-> ${resolution.outcome}（来自 ${resolution.resolvedFrom}）`,
    );

    if (meta.callbackUrl) {
      void this.callbackDispatcher(meta.callbackUrl, record).catch((err) => {
        // 异步回调失败不影响主流程与幂等状态，但写入告警日志便于排查
        this.appendLog('warn', 'decision', '决策回调推送失败', {
          decisionId,
          error: err instanceof Error ? err.message : String(err),
        });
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
    const explicitDelta =
      typeof input.earnedCoinsDelta === 'number' && input.earnedCoinsDelta > 0
        ? Math.round(input.earnedCoinsDelta)
        : 0;
    let durationCoins = 0;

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
      const durationSeconds =
        existing?.state === 'working'
          ? Math.max(0, Math.round((now - existing.startedAt) / 1000))
          : typeof input.durationSeconds === 'number' && Number.isFinite(input.durationSeconds)
            ? Math.max(0, Math.round(input.durationSeconds))
            : 0;

      // 任务完成按伴工时长折算少量金币（最少 5 金币，封顶 40 金币），或叠加显式增量
      if (input.state === 'completed' && existing?.state === 'working') {
        const elapsedMinutes = Math.max(1, Math.round((now - existing.startedAt) / 60_000));
        durationCoins = Math.min(40, Math.max(5, elapsedMinutes * 2));
        this.earnedCoinsThisSession += durationCoins;
      }

      if (input.state === 'completed' || input.state === 'error') {
        recordCompanionSession(this.companionStats, {
          timestampMs: now,
          source: input.source,
          kind: input.state === 'error' ? 'session_error' : 'session_completed',
          title:
            input.taskSummary?.trim() ||
            existing?.taskSummary?.trim() ||
            (input.state === 'error' ? `${input.source} 执行中断` : `${input.source} 完成本轮任务`),
          ...(input.cwd ? { detail: input.cwd } : {}),
          durationSeconds,
          earnedCoins: durationCoins + explicitDelta,
        });
        this.persistCompanionStatsToDisk();
      }
      this.agents.delete(input.agentId);
    }

    if (explicitDelta > 0) {
      this.earnedCoinsThisSession += explicitDelta;
    }

    this.lastAgentUpdatedAt = now;
    const status = this.getAgentBridgeStatus();
    this.broadcast({
      type: 'agent.status',
      agentBridge: status,
      activeAgents: this.listActiveAgents(),
    });
    this.appendLog(
      input.state === 'error' ? 'error' : 'info',
      'agent',
      `${input.source} [${input.state}]${input.taskSummary ? ` · ${input.taskSummary}` : ''}`,
    );
    return status;
  }

  /** 获取今日与近 7 日伴工复盘聚合统计（实时叠加当前在途 working 时长） */
  getCompanionSummary(): CompanionSummaryPayload {
    return buildCompanionSummary(
      this.companionStats,
      this.listActiveAgents(),
      this.nowProvider(),
    );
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
      } catch (err) {
        // 配置落盘异常不阻塞运行态广播
        this.appendLog('warn', 'storage', '语音配置热落盘失败', {
          error: err instanceof Error ? err.message : String(err),
        });
      }
    }
    this.broadcast({ type: 'bridge.state', payload: this.getStatePayload() });
  }

  /** 获取脱敏后的 AI 大模型连接配置摘要（严禁回传明文 API Key） */
  getAiConfigSummary(): {
    baseUrl: string;
    model: string;
    apiKeyConfigured: boolean;
    apiKeyMasked?: string;
    llmReady: boolean;
  } {
    const masked = maskApiKey(this.config.llm.apiKey);
    return {
      baseUrl: this.config.llm.baseUrl,
      model: this.config.llm.model,
      apiKeyConfigured: Boolean(this.config.llm.apiKey?.trim()),
      ...(masked ? { apiKeyMasked: masked } : {}),
      llmReady: isLlmConfigReady(this.config.llm),
    };
  }

  /** 热更新并持久化 OpenAI 兼容 AI 模型配置（立即可用于对话与意图分流，绝不打印明文密钥） */
  updateAiConfig(patch: {
    baseUrl?: string;
    model?: string;
    apiKey?: string;
    clearApiKey?: boolean;
  }): { ok: true; summary: ReturnType<BridgeStore['getAiConfigSummary']> } | { ok: false; message: string } {
    if (patch.baseUrl !== undefined) {
      const cleaned = patch.baseUrl.trim().replace(/\/+$/, '');
      if (!cleaned) {
        return { ok: false, message: 'AI 接口地址（Base URL）不能为空。' };
      }
      try {
        const parsed = new URL(cleaned);
        if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
          return { ok: false, message: 'AI 接口地址仅支持 http:// 或 https:// 协议。' };
        }
      } catch {
        return { ok: false, message: 'AI 接口地址格式无效，请填写如 https://api.openai.com/v1。' };
      }
      this.config.llm.baseUrl = cleaned;
    }

    if (patch.model !== undefined) {
      const cleanedModel = patch.model.trim();
      if (!cleanedModel) {
        return { ok: false, message: '模型名称不能为空。' };
      }
      this.config.llm.model = cleanedModel;
    }

    const prevKey = this.config.llm.apiKey;
    if (patch.clearApiKey) {
      this.config.llm.apiKey = undefined;
      if (this.config.stt.cloudApiKey === prevKey) {
        this.config.stt.cloudApiKey = undefined;
      }
    } else if (patch.apiKey !== undefined) {
      const cleanedKey = patch.apiKey.trim();
      if (cleanedKey.length > 0) {
        this.config.llm.apiKey = cleanedKey;
        if (!this.config.stt.cloudApiKey || this.config.stt.cloudApiKey === prevKey) {
          this.config.stt.cloudApiKey = cleanedKey;
        }
      }
    }

    if (this.persistConfigToDisk) {
      try {
        savePersistedBridgeConfig(this.config);
      } catch (err) {
        // 落盘失败不阻塞内存热生效
        this.appendLog('warn', 'storage', 'AI 配置热落盘失败', {
          error: err instanceof Error ? err.message : String(err),
        });
      }
    }

    const summary = this.getAiConfigSummary();
    this.appendLog(
      'info',
      'ai',
      `已更新 AI 大模型配置（${summary.model} @ ${summary.baseUrl}，密钥=${summary.apiKeyConfigured ? '已配置' : '未配置'}）`,
    );
    this.broadcast({ type: 'bridge.state', payload: this.getStatePayload() });
    return { ok: true, summary };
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
        llmConfigured: isLlmConfigReady(this.config.llm),
        cloudSttConfigured: Boolean(this.config.stt.cloudApiKey),
      },
      ...(this.petSnapshotRecord ? { petSnapshot: { ...this.petSnapshotRecord } } : {}),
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
