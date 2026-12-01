import crypto from 'node:crypto';
import type { DecisionRiskLevel } from '@pocket-pet/protocol';
import type {
  ActiveAgentSummary,
  CompanionAgentDailyMetrics,
  CompanionDailyBucket,
  CompanionPeriodSummary,
  CompanionSummaryPayload,
  CompanionTimelineItem,
} from './types.js';

const MAX_RETAINED_DAYS = 30;
const MAX_TIMELINE_ITEMS = 60;
const MAX_ACTIVE_INFLIGHT_SECONDS = 86_400;

export interface CompanionStatsState {
  dailyBuckets: Record<string, CompanionDailyBucket>;
  timeline: CompanionTimelineItem[];
}

/** 统一脱敏日志与伴工摘要文本，严禁携带 Bearer Token / API Key */
export function sanitizeBridgeText(message: string): string {
  return message
    .replace(/\bBearer\s+[A-Za-z0-9._~+/=-]+/gi, 'Bearer ***REDACTED***')
    .replace(/\bpp_[A-Za-z0-9_-]{6,}\b/g, 'pp_***REDACTED***')
    .replace(/\bsk-[A-Za-z0-9_-]{8,}\b/g, 'sk-***REDACTED***')
    .replace(/([?&]token=)[^&\s]+/gi, '$1***REDACTED***');
}

/** 将毫秒时间戳格式化为宿主机本地自然日 YYYY-MM-DD */
export function formatLocalDateKey(timestampMs: number): string {
  const d = new Date(timestampMs);
  const year = d.getFullYear();
  const month = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
}

export function createEmptyCompanionStatsState(): CompanionStatsState {
  return {
    dailyBuckets: {},
    timeline: [],
  };
}

function createEmptyAgentMetrics(source: string): CompanionAgentDailyMetrics {
  return {
    source,
    activeSeconds: 0,
    completedSessions: 0,
    manualDecisions: 0,
    autoApprovedDecisions: 0,
    earnedCoins: 0,
  };
}

function createEmptyBucket(date: string): CompanionDailyBucket {
  return {
    date,
    activeSeconds: 0,
    completedSessions: 0,
    manualDecisions: 0,
    autoApprovedDecisions: 0,
    earnedCoins: 0,
    byAgent: {},
  };
}

function toSafeInt(value: unknown): number {
  return typeof value === 'number' && Number.isFinite(value) && value > 0
    ? Math.round(value)
    : 0;
}

/** 从持久化 JSON 安全解析伴工统计态（损坏时自动降级，不阻塞启动） */
export function parseCompanionStatsState(raw: unknown): CompanionStatsState {
  if (!raw || typeof raw !== 'object') {
    return createEmptyCompanionStatsState();
  }
  const obj = raw as Record<string, unknown>;
  const dailyBuckets: Record<string, CompanionDailyBucket> = {};

  if (obj.dailyBuckets && typeof obj.dailyBuckets === 'object') {
    for (const [dateKey, rawBucket] of Object.entries(obj.dailyBuckets as Record<string, unknown>)) {
      if (!/^\d{4}-\d{2}-\d{2}$/.test(dateKey) || !rawBucket || typeof rawBucket !== 'object') {
        continue;
      }
      const b = rawBucket as Record<string, unknown>;
      const byAgent: Record<string, CompanionAgentDailyMetrics> = {};
      if (b.byAgent && typeof b.byAgent === 'object') {
        for (const [agentKey, rawAgent] of Object.entries(b.byAgent as Record<string, unknown>)) {
          if (!rawAgent || typeof rawAgent !== 'object') continue;
          const a = rawAgent as Record<string, unknown>;
          const source = typeof a.source === 'string' && a.source.trim() ? a.source.trim() : agentKey;
          byAgent[source] = {
            source,
            activeSeconds: toSafeInt(a.activeSeconds),
            completedSessions: toSafeInt(a.completedSessions),
            manualDecisions: toSafeInt(a.manualDecisions),
            autoApprovedDecisions: toSafeInt(a.autoApprovedDecisions),
            earnedCoins: toSafeInt(a.earnedCoins),
          };
        }
      }
      dailyBuckets[dateKey] = {
        date: dateKey,
        activeSeconds: toSafeInt(b.activeSeconds),
        completedSessions: toSafeInt(b.completedSessions),
        manualDecisions: toSafeInt(b.manualDecisions),
        autoApprovedDecisions: toSafeInt(b.autoApprovedDecisions),
        earnedCoins: toSafeInt(b.earnedCoins),
        byAgent,
      };
    }
  }

  const timeline: CompanionTimelineItem[] = [];
  if (Array.isArray(obj.timeline)) {
    const validKinds = new Set([
      'session_completed',
      'session_error',
      'decision_resolved',
      'decision_auto_approved',
    ]);
    for (const item of obj.timeline.slice(0, MAX_TIMELINE_ITEMS)) {
      if (!item || typeof item !== 'object') continue;
      const t = item as Record<string, unknown>;
      if (
        typeof t.id !== 'string' ||
        typeof t.timestamp !== 'number' ||
        !Number.isFinite(t.timestamp) ||
        typeof t.kind !== 'string' ||
        !validKinds.has(t.kind) ||
        typeof t.source !== 'string' ||
        typeof t.title !== 'string'
      ) {
        continue;
      }
      timeline.push({
        id: t.id,
        timestamp: Math.round(t.timestamp),
        kind: t.kind as CompanionTimelineItem['kind'],
        source: sanitizeBridgeText(t.source).slice(0, 64),
        title: sanitizeBridgeText(t.title).slice(0, 80),
        ...(typeof t.detail === 'string' && t.detail.trim()
          ? { detail: sanitizeBridgeText(t.detail.trim()).slice(0, 120) }
          : {}),
        ...(typeof t.durationSeconds === 'number' && Number.isFinite(t.durationSeconds)
          ? { durationSeconds: Math.max(0, Math.round(t.durationSeconds)) }
          : {}),
        ...(typeof t.earnedCoins === 'number' && Number.isFinite(t.earnedCoins)
          ? { earnedCoins: Math.max(0, Math.round(t.earnedCoins)) }
          : {}),
        ...(t.riskLevel === 'low' ||
        t.riskLevel === 'medium' ||
        t.riskLevel === 'high' ||
        t.riskLevel === 'critical'
          ? { riskLevel: t.riskLevel }
          : {}),
      });
    }
  }

  const state: CompanionStatsState = { dailyBuckets, timeline };
  pruneOldBuckets(state);
  return state;
}

function pruneOldBuckets(state: CompanionStatsState): void {
  const keys = Object.keys(state.dailyBuckets).sort();
  if (keys.length <= MAX_RETAINED_DAYS) return;
  const dropCount = keys.length - MAX_RETAINED_DAYS;
  for (let i = 0; i < dropCount; i++) {
    delete state.dailyBuckets[keys[i]!];
  }
}

function ensureBucketAndAgent(
  state: CompanionStatsState,
  dateKey: string,
  source: string,
): { bucket: CompanionDailyBucket; agent: CompanionAgentDailyMetrics } {
  let bucket = state.dailyBuckets[dateKey];
  if (!bucket) {
    bucket = createEmptyBucket(dateKey);
    state.dailyBuckets[dateKey] = bucket;
    pruneOldBuckets(state);
  }
  const cleanSource = sanitizeBridgeText(source.trim() || 'Agent').slice(0, 64);
  let agent = bucket.byAgent[cleanSource];
  if (!agent) {
    agent = createEmptyAgentMetrics(cleanSource);
    bucket.byAgent[cleanSource] = agent;
  }
  return { bucket, agent };
}

function pushTimelineItem(state: CompanionStatsState, item: CompanionTimelineItem): void {
  state.timeline.unshift(item);
  if (state.timeline.length > MAX_TIMELINE_ITEMS) {
    state.timeline.length = MAX_TIMELINE_ITEMS;
  }
}

/** 记入一次 Agent 伴工会话结束或出错记录 */
export function recordCompanionSession(
  state: CompanionStatsState,
  params: {
    timestampMs: number;
    source: string;
    kind: 'session_completed' | 'session_error';
    title: string;
    detail?: string;
    durationSeconds: number;
    earnedCoins: number;
  },
): void {
  const dateKey = formatLocalDateKey(params.timestampMs);
  const safeSeconds = Math.max(0, Math.round(params.durationSeconds));
  const safeCoins = Math.max(0, Math.round(params.earnedCoins));
  const { bucket, agent } = ensureBucketAndAgent(state, dateKey, params.source);

  bucket.activeSeconds += safeSeconds;
  agent.activeSeconds += safeSeconds;
  if (params.kind === 'session_completed') {
    bucket.completedSessions += 1;
    agent.completedSessions += 1;
  }
  bucket.earnedCoins += safeCoins;
  agent.earnedCoins += safeCoins;

  const cleanDetail = params.detail?.trim()
    ? sanitizeBridgeText(params.detail.trim()).slice(0, 120)
    : undefined;
  pushTimelineItem(state, {
    id: `cmp_${crypto.randomBytes(6).toString('hex')}`,
    timestamp: Math.round(params.timestampMs),
    kind: params.kind,
    source: agent.source,
    title: sanitizeBridgeText(params.title.trim() || '伴工任务').slice(0, 80),
    ...(cleanDetail ? { detail: cleanDetail } : {}),
    durationSeconds: safeSeconds,
    ...(safeCoins > 0 ? { earnedCoins: safeCoins } : {}),
  });
}

/** 记入一次人工拍板或白名单自动放行记录 */
export function recordCompanionDecision(
  state: CompanionStatsState,
  params: {
    timestampMs: number;
    source: string;
    kind: 'decision_resolved' | 'decision_auto_approved';
    title: string;
    detail?: string;
    earnedCoins: number;
    riskLevel?: DecisionRiskLevel;
  },
): void {
  const dateKey = formatLocalDateKey(params.timestampMs);
  const safeCoins = Math.max(0, Math.round(params.earnedCoins));
  const { bucket, agent } = ensureBucketAndAgent(state, dateKey, params.source);

  if (params.kind === 'decision_auto_approved') {
    bucket.autoApprovedDecisions += 1;
    agent.autoApprovedDecisions += 1;
  } else {
    bucket.manualDecisions += 1;
    agent.manualDecisions += 1;
  }
  bucket.earnedCoins += safeCoins;
  agent.earnedCoins += safeCoins;

  const cleanDetail = params.detail?.trim()
    ? sanitizeBridgeText(params.detail.trim()).slice(0, 120)
    : undefined;
  pushTimelineItem(state, {
    id: `cmp_${crypto.randomBytes(6).toString('hex')}`,
    timestamp: Math.round(params.timestampMs),
    kind: params.kind,
    source: agent.source,
    title: sanitizeBridgeText(params.title.trim() || '决策审批').slice(0, 80),
    ...(cleanDetail ? { detail: cleanDetail } : {}),
    ...(safeCoins > 0 ? { earnedCoins: safeCoins } : {}),
    ...(params.riskLevel ? { riskLevel: params.riskLevel } : {}),
  });
}

function aggregateBuckets(buckets: CompanionDailyBucket[]): CompanionPeriodSummary {
  let activeSeconds = 0;
  let completedSessions = 0;
  let manualDecisions = 0;
  let autoApprovedDecisions = 0;
  let earnedCoins = 0;
  const byAgentMap = new Map<string, CompanionAgentDailyMetrics>();

  for (const bucket of buckets) {
    activeSeconds += bucket.activeSeconds;
    completedSessions += bucket.completedSessions;
    manualDecisions += bucket.manualDecisions;
    autoApprovedDecisions += bucket.autoApprovedDecisions;
    earnedCoins += bucket.earnedCoins;

    for (const metrics of Object.values(bucket.byAgent)) {
      const existing = byAgentMap.get(metrics.source);
      if (existing) {
        existing.activeSeconds += metrics.activeSeconds;
        existing.completedSessions += metrics.completedSessions;
        existing.manualDecisions += metrics.manualDecisions;
        existing.autoApprovedDecisions += metrics.autoApprovedDecisions;
        existing.earnedCoins += metrics.earnedCoins;
      } else {
        byAgentMap.set(metrics.source, { ...metrics });
      }
    }
  }

  const byAgent = Array.from(byAgentMap.values()).sort(
    (a, b) =>
      b.activeSeconds - a.activeSeconds ||
      b.completedSessions + b.manualDecisions - (a.completedSessions + a.manualDecisions),
  );

  return {
    activeMinutes: Math.round(activeSeconds / 60),
    activeSeconds,
    completedSessions,
    manualDecisions,
    autoApprovedDecisions,
    earnedCoins,
    byAgent,
  };
}

function cloneBucketWithInflight(
  bucket: CompanionDailyBucket | undefined,
  dateKey: string,
  activeAgents: readonly ActiveAgentSummary[],
  nowMs: number,
): CompanionDailyBucket {
  const cloned: CompanionDailyBucket = bucket
    ? {
        ...bucket,
        byAgent: Object.fromEntries(
          Object.entries(bucket.byAgent).map(([k, v]) => [k, { ...v }]),
        ),
      }
    : createEmptyBucket(dateKey);

  for (const agent of activeAgents) {
    if (agent.state !== 'working') continue;
    const inflightSeconds = Math.min(
      MAX_ACTIVE_INFLIGHT_SECONDS,
      Math.max(0, Math.floor((nowMs - agent.startedAt) / 1000)),
    );
    if (inflightSeconds <= 0) continue;
    cloned.activeSeconds += inflightSeconds;
    const sourceKey = sanitizeBridgeText(agent.source.trim() || 'Agent').slice(0, 64);
    const existing = cloned.byAgent[sourceKey];
    if (existing) {
      existing.activeSeconds += inflightSeconds;
    } else {
      cloned.byAgent[sourceKey] = {
        ...createEmptyAgentMetrics(sourceKey),
        activeSeconds: inflightSeconds,
      };
    }
  }

  return cloned;
}

/** 构建今日与近 7 日伴工复盘聚合报告（只读实时叠加当前在途 working 时长） */
export function buildCompanionSummary(
  state: CompanionStatsState,
  activeAgents: readonly ActiveAgentSummary[],
  nowMs: number,
): CompanionSummaryPayload {
  const todayDate = formatLocalDateKey(nowMs);
  const todayBucket = cloneBucketWithInflight(
    state.dailyBuckets[todayDate],
    todayDate,
    activeAgents,
    nowMs,
  );

  // 生成最近 7 天（含今日，按旧到新排序）
  const trendBuckets: CompanionDailyBucket[] = [];
  for (let offset = 6; offset >= 0; offset--) {
    const dayDate = new Date(nowMs);
    dayDate.setDate(dayDate.getDate() - offset);
    const dateKey = formatLocalDateKey(dayDate.getTime());
    if (dateKey === todayDate) {
      trendBuckets.push(todayBucket);
    } else {
      trendBuckets.push(state.dailyBuckets[dateKey] ?? createEmptyBucket(dateKey));
    }
  }

  return {
    generatedAt: Math.round(nowMs),
    todayDate,
    today: aggregateBuckets([todayBucket]),
    last7Days: aggregateBuckets(trendBuckets),
    dailyTrend: trendBuckets.map((b) => ({
      date: b.date,
      activeSeconds: b.activeSeconds,
      activeMinutes: Math.round(b.activeSeconds / 60),
      completedSessions: b.completedSessions,
      manualDecisions: b.manualDecisions,
      autoApprovedDecisions: b.autoApprovedDecisions,
      earnedCoins: b.earnedCoins,
    })),
    recentTimeline: state.timeline.slice(0, 20).map((item) => ({ ...item })),
    activeAgents: activeAgents.map((agent) => ({ ...agent })),
  };
}
