import crypto from 'node:crypto';
import fs from 'node:fs';
import type {
  DecisionOption,
  DecisionResolution,
  PendingDecision,
  PocketPetSnapshot,
} from '@pocket-pet/protocol';
import { validateApprovalRuleInput } from '../approvalRules.js';
import { sanitizeLogText } from '../logger.js';
import type {
  ApprovalWhitelistRule,
  PetSnapshotSyncRecord,
  ResolvedDecisionRecord,
} from '../types.js';

export const MAX_RECENT_RESOLUTIONS = 50;
const MAX_OPTION_COUNT = 3;
const MAX_OPTION_LABEL_LEN = 12;

export interface InternalDecisionMeta {
  decision: PendingDecision;
  callbackUrl?: string;
}

/** 对日志正文做敏感凭据脱敏，严禁将 Bearer Token / API Key 写入运行日志 */
export function sanitizeLogMessage(message: string): string {
  return sanitizeLogText(message);
}

/** 校验宠物同步快照的基本结构合法性 */
export function isValidPetSnapshot(value: unknown): value is PocketPetSnapshot {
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
export function compressDecisionOptions(options?: DecisionOption[]): DecisionOption[] | undefined {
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
export function normalizeResolutionPayload(
  body: unknown,
  nowMs = Date.now(),
): DecisionResolution | null {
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

/** 从本地 JSON 读取最近决策归档（损坏时返回错误但不抛出） */
export function loadHistoryRecordsFromDisk(filePath: string): {
  records: ResolvedDecisionRecord[];
  error?: unknown;
} {
  if (!fs.existsSync(filePath)) return { records: [] };
  try {
    const raw = fs.readFileSync(filePath, 'utf8');
    const parsed = JSON.parse(raw) as ResolvedDecisionRecord[];
    if (!Array.isArray(parsed)) return { records: [] };
    const records: ResolvedDecisionRecord[] = [];
    for (const item of parsed.slice(0, MAX_RECENT_RESOLUTIONS)) {
      if (item?.decision?.decisionId && item?.resolution?.decisionId) {
        records.push(item);
      }
    }
    return { records };
  } catch (error) {
    return { records: [], error };
  }
}

/** 从本地 JSON 读取未过期的待拍板队列并过滤已消费/损坏项 */
export function loadPendingDecisionsFromDisk(
  filePath: string,
  nowMs: number,
  consumed: ReadonlyMap<string, ResolvedDecisionRecord>,
): { metas: InternalDecisionMeta[]; needCleanup: boolean; error?: unknown } {
  if (!fs.existsSync(filePath)) return { metas: [], needCleanup: false };
  try {
    const raw = fs.readFileSync(filePath, 'utf8');
    const parsed = JSON.parse(raw) as Array<{
      decision?: PendingDecision;
      callbackUrl?: string;
    }>;
    if (!Array.isArray(parsed)) return { metas: [], needCleanup: false };
    const metas: InternalDecisionMeta[] = [];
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
      if (d.expiresAt <= nowMs || consumed.has(d.decisionId)) {
        needCleanup = true;
        continue;
      }
      metas.push({
        decision: d,
        ...(typeof item.callbackUrl === 'string' && item.callbackUrl
          ? { callbackUrl: item.callbackUrl }
          : {}),
      });
    }
    return { metas, needCleanup };
  } catch (error) {
    return { metas: [], needCleanup: false, error };
  }
}

/** 从本地 JSON 恢复低/中危审批白名单并重跑校验（拦截磁盘篡改的 high/critical 规则） */
export function loadApprovalRulesFromDisk(
  filePath: string,
  nowMs: number,
): { rules: ApprovalWhitelistRule[]; rejectedAny: boolean; error?: unknown } {
  if (!fs.existsSync(filePath)) return { rules: [], rejectedAny: false };
  try {
    const raw = fs.readFileSync(filePath, 'utf8');
    const parsed = JSON.parse(raw) as Array<Partial<ApprovalWhitelistRule>>;
    if (!Array.isArray(parsed)) return { rules: [], rejectedAny: false };
    const rules: ApprovalWhitelistRule[] = [];
    let rejectedAny = false;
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
      rules.push({
        id:
          typeof item.id === 'string' && item.id.trim()
            ? item.id.trim()
            : `rule-${nowMs}-${crypto.randomBytes(4).toString('hex')}`,
        ...check.value,
        createdAt:
          typeof item.createdAt === 'number' && Number.isFinite(item.createdAt)
            ? Math.round(item.createdAt)
            : nowMs,
        updatedAt:
          typeof item.updatedAt === 'number' && Number.isFinite(item.updatedAt)
            ? Math.round(item.updatedAt)
            : nowMs,
        hitCount:
          typeof item.hitCount === 'number' && Number.isFinite(item.hitCount) && item.hitCount > 0
            ? Math.round(item.hitCount)
            : 0,
        ...(typeof item.lastHitAt === 'number' && Number.isFinite(item.lastHitAt)
          ? { lastHitAt: Math.round(item.lastHitAt) }
          : {}),
      });
    }
    return { rules, rejectedAny };
  } catch (error) {
    return { rules: [], rejectedAny: false, error };
  }
}

/** 从本地 JSON 恢复最近一次跨端同步的宠物快照 */
export function loadPetSnapshotRecordFromDisk(filePath: string): {
  record: PetSnapshotSyncRecord | null;
  error?: unknown;
} {
  if (!fs.existsSync(filePath)) return { record: null };
  try {
    const raw = fs.readFileSync(filePath, 'utf8');
    const parsed = JSON.parse(raw) as Partial<PetSnapshotSyncRecord>;
    if (isValidPetSnapshot(parsed.snapshot)) {
      return {
        record: {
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
        },
      };
    }
    return { record: null };
  } catch (error) {
    return { record: null, error };
  }
}

/** 默认决策回调 HTTP POST 投递器（5s 超时） */
export async function defaultCallbackDispatcher(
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
