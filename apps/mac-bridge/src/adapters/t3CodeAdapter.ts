import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import type { DecisionOption, DecisionRiskLevel } from '@pocket-pet/protocol';
import type { BridgeStore } from '../store.js';
import type { BridgeWsServerEvent } from '../types.js';

const execFileAsync = promisify(execFile);

/** T3 Code 官方工具调用抽象（生产走 acp-mcp-call，单测可注入 mock） */
export type T3ToolCaller = (
  toolName: string,
  args: Record<string, unknown>,
) => Promise<Record<string, unknown>>;

export interface T3CodeAdapterOptions {
  pollIntervalMs?: number;
  allProjects?: boolean;
  caller?: T3ToolCaller;
}

interface T3ThreadSummary {
  threadId: string;
  title?: string;
  status?: string;
}

interface ParsedPendingQuestion {
  answerKey: string;
  title: string;
  summary: string;
  riskLevel: DecisionRiskLevel;
  options: Array<{ id: string; label: string; originalValue: string; detail?: string; recommended?: boolean }>;
}

interface TrackedT3Decision {
  decisionId: string;
  threadId: string;
  requestId: string;
  answerKey: string;
  optionValueById: Map<string, string>;
}

/** 检测当前进程环境是否具备 T3 Code 官方 acp-mcp-call 通道 */
export function isT3AcpMcpAvailable(env: NodeJS.ProcessEnv = process.env): boolean {
  return Boolean(env.T3_ACP_MCP_NODE);
}

/** 通过官方 ELECTRON_RUN_AS_NODE acp-mcp-call 调用 T3 Code 工具 */
export function createEnvT3ToolCaller(env: NodeJS.ProcessEnv = process.env): T3ToolCaller {
  return async (toolName: string, args: Record<string, unknown>) => {
    const nodeBin = env.T3_ACP_MCP_NODE;
    if (!nodeBin) {
      throw new Error('当前环境未提供 T3_ACP_MCP_NODE');
    }
    const cliArgs: string[] = [];
    if (env.T3_ACP_MCP_ENTRYPOINT) {
      cliArgs.push(env.T3_ACP_MCP_ENTRYPOINT);
    }
    cliArgs.push('acp-mcp-call', toolName, JSON.stringify(args));

    const { stdout } = await execFileAsync(nodeBin, cliArgs, {
      env: { ...env, ELECTRON_RUN_AS_NODE: '1' },
      timeout: 10_000,
      maxBuffer: 4 * 1024 * 1024,
    });
    const parsed = JSON.parse(stdout.trim()) as {
      structuredContent?: Record<string, unknown>;
      content?: Array<{ type?: string; text?: string }>;
    };
    if (parsed.structuredContent && typeof parsed.structuredContent === 'object') {
      return parsed.structuredContent;
    }
    const textChunk = parsed.content?.find((c) => typeof c.text === 'string')?.text;
    if (textChunk) {
      return JSON.parse(textChunk) as Record<string, unknown>;
    }
    return {};
  };
}

/**
 * T3 Code 双向实时协同适配器：
 * 1. 自动感知运行中/等待中的 T3 Code 线程，实时同步伴工态与伴工金币；
 * 2. 自动拉取 T3 Code 线程的待决问题（t3_pending_request）并推送至手机主屏与小米 17 Pro 背屏；
 * 3. 用户在手机主屏或背屏拍板后，自动调用 t3_pending_request(respond) 双向回写 T3 Code；
 * 4. 若用户在电脑端已直接回答，自动同步消单，保持多端零残留。
 */
export class T3CodeBridgeAdapter {
  private readonly store: BridgeStore;
  private readonly caller: T3ToolCaller;
  private readonly pollIntervalMs: number;
  private readonly allProjects: boolean;

  /** 记录已同步的运行中线程及其上次摘要，避免 3s 轮询在无变化时反复广播 WS */
  private readonly activeWorkingThreads = new Map<string, string>();
  private readonly trackedDecisions = new Map<string, TrackedT3Decision>();
  private timer: NodeJS.Timeout | null = null;
  private unsubscribeStore: (() => void) | null = null;
  private activeSyncPromise: Promise<void> | null = null;
  private lastSyncErrorLoggedAt = 0;

  constructor(store: BridgeStore, options: T3CodeAdapterOptions = {}) {
    this.store = store;
    this.caller = options.caller ?? createEnvT3ToolCaller();
    this.pollIntervalMs = options.pollIntervalMs ?? 3_000;
    this.allProjects = options.allProjects ?? true;
  }

  /** 启动轮询与拍板反向回写订阅 */
  start(): void {
    if (this.timer) return;
    this.unsubscribeStore = this.store.subscribe((event) => {
      void this.handleStoreEvent(event);
    });
    void this.syncOnce();
    this.timer = setInterval(() => {
      void this.syncOnce();
    }, this.pollIntervalMs);
    this.timer.unref?.();
  }

  /** 停止轮询与订阅 */
  stop(): void {
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = null;
    }
    this.unsubscribeStore?.();
    this.unsubscribeStore = null;
  }

  /** 执行一次完整增量同步（伴工线程 + 待决问题 + 电脑端已答消单） */
  syncOnce(): Promise<void> {
    if (this.activeSyncPromise) return this.activeSyncPromise;
    const promise = (async () => {
      try {
        const listResp = await this.caller('t3_thread_list', {
          allProjects: this.allProjects,
          statuses: ['running', 'waiting', 'preparing', 'starting'],
          limit: 20,
        });
        const threads = Array.isArray(listResp.threads)
          ? (listResp.threads as T3ThreadSummary[])
          : [];

        this.syncWorkingThreads(threads);
        await this.syncPendingRequests(threads);
      } catch (err) {
        // T3 Code 临时不可达或瞬时抖动不中断守护进程（按 60s 节流写告警日志防 3s 轮询刷屏）
        const now = Date.now();
        if (now - this.lastSyncErrorLoggedAt >= 60_000) {
          this.lastSyncErrorLoggedAt = now;
          this.store.appendLog('warn', 't3_sync', 'T3 Code 状态同步暂时不可达', {
            error: err instanceof Error ? err.message : String(err),
          });
        }
      } finally {
        this.activeSyncPromise = null;
      }
    })();
    this.activeSyncPromise = promise;
    return promise;
  }

  private syncWorkingThreads(threads: T3ThreadSummary[]): void {
    const currentRunning = new Map<string, string>();
    for (const thread of threads) {
      if (!thread.threadId) continue;
      const isWorking =
        thread.status === 'running' ||
        thread.status === 'starting' ||
        thread.status === 'preparing';
      if (!isWorking) continue;

      const summary = thread.title?.trim() || '正在处理开发任务';
      currentRunning.set(thread.threadId, summary);

      // 仅在首次进入运行态或任务标题变化时上报，避免 3s 轮询触发无意义的 WS 广播风暴
      if (this.activeWorkingThreads.get(thread.threadId) !== summary) {
        this.activeWorkingThreads.set(thread.threadId, summary);
        this.store.reportAgentStatus({
          agentId: `t3:${thread.threadId}`,
          source: 'T3 Code',
          state: 'working',
          taskSummary: summary,
        });
      }
    }

    // 之前在跑但已退出 running 的线程，上报 completed 自动结算伴工金币
    for (const prevId of Array.from(this.activeWorkingThreads.keys())) {
      if (!currentRunning.has(prevId)) {
        this.activeWorkingThreads.delete(prevId);
        this.store.reportAgentStatus({
          agentId: `t3:${prevId}`,
          source: 'T3 Code',
          state: 'completed',
          taskSummary: '本轮任务已完成',
        });
      }
    }
  }

  private async syncPendingRequests(threads: T3ThreadSummary[]): Promise<void> {
    const seenDecisionIds = new Set<string>();

    for (const thread of threads) {
      if (!thread.threadId) continue;
      // 优先检查 waiting 与 running 线程（waiting 必然有待决输入，running 也可能挂起提问）
      if (thread.status !== 'waiting' && thread.status !== 'running') continue;

      let reqResp: Record<string, unknown>;
      try {
        reqResp = await this.caller('t3_pending_request', {
          action: 'list',
          threadId: thread.threadId,
        });
      } catch {
        continue;
      }

      const requestIds = extractRequestIds(reqResp);
      for (const requestId of requestIds) {
        const decisionId = buildT3DecisionId(thread.threadId, requestId);
        seenDecisionIds.add(decisionId);
        if (this.trackedDecisions.has(decisionId)) continue;

        try {
          const detail = await this.caller('t3_pending_request', {
            action: 'read',
            threadId: thread.threadId,
            requestId,
          });
          const parsed = parsePendingRequestDetail(detail, thread.title);
          const optionValueById = new Map<string, string>();
          const protocolOptions: DecisionOption[] = parsed.options.map((opt) => {
            optionValueById.set(opt.id, opt.originalValue);
            return {
              id: opt.id,
              label: opt.label,
              ...(opt.detail ? { detail: opt.detail } : {}),
              ...(opt.recommended ? { recommended: true } : {}),
            };
          });

          this.trackedDecisions.set(decisionId, {
            decisionId,
            threadId: thread.threadId,
            requestId,
            answerKey: parsed.answerKey,
            optionValueById,
          });

          this.store.createDecision({
            decisionId,
            source: thread.title ? `T3 Code · ${thread.title.slice(0, 14)}` : 'T3 Code',
            kind: protocolOptions.length > 0 ? 'choice' : 'approval',
            riskLevel: parsed.riskLevel,
            title: parsed.title,
            summary: parsed.summary,
            ...(protocolOptions.length > 0 ? { options: protocolOptions } : {}),
          });
        } catch {
          // 跳过瞬时已消失的请求
        }
      }
    }

    // 若之前同步的 T3 Code 待决问题已被用户在电脑端直接回答，静默消单（不伪造 approved 也不多发金币）
    for (const [decisionId] of Array.from(this.trackedDecisions.entries())) {
      if (!seenDecisionIds.has(decisionId)) {
        this.trackedDecisions.delete(decisionId);
        this.store.dismissDecision(decisionId);
      }
    }
  }

  private async handleStoreEvent(event: BridgeWsServerEvent): Promise<void> {
    if (event.type !== 'decision.resolved' || event.deferredForMainScreen) return;
    const { decision, resolution } = event.record;
    const tracked = this.trackedDecisions.get(decision.decisionId);
    if (!tracked) return;

    this.trackedDecisions.delete(decision.decisionId);
    const answerValue = resolveAnswerText(tracked, resolution);
    if (!answerValue) return;

    try {
      await this.caller('t3_pending_request', {
        action: 'respond',
        threadId: tracked.threadId,
        requestId: tracked.requestId,
        answers: {
          [tracked.answerKey]: answerValue,
        },
      });
    } catch (err) {
      // 若 T3 Code 端已被手动关闭或超时，忽略回写异常并记排查告警
      this.store.appendLog('warn', 't3_sync', 'T3 Code 待决回复回写失败', {
        threadId: tracked.threadId,
        requestId: tracked.requestId,
        error: err instanceof Error ? err.message : String(err),
      });
    }
  }
}

export function buildT3DecisionId(threadId: string, requestId: string): string {
  return `t3req:${threadId}:${requestId}`;
}

function extractRequestIds(resp: Record<string, unknown>): string[] {
  const raw = resp.requestIds ?? resp.requests ?? resp.items;
  if (!Array.isArray(raw)) return [];
  const ids: string[] = [];
  for (const item of raw) {
    if (typeof item === 'string' && item.trim()) {
      ids.push(item.trim());
    } else if (item && typeof item === 'object') {
      const id = (item as Record<string, unknown>).requestId ?? (item as Record<string, unknown>).id;
      if (typeof id === 'string' && id.trim()) {
        ids.push(id.trim());
      }
    }
  }
  return ids;
}

const GENERIC_QUESTION_PLACEHOLDERS = new Set([
  'the agent has a question.',
  'the agent has a question',
  'agent question',
  'question',
]);

function isGenericPlaceholder(text: string | undefined): boolean {
  if (!text) return true;
  return GENERIC_QUESTION_PLACEHOLDERS.has(text.trim().toLowerCase());
}

/** 清理选项展示前缀（如 "(Recommended) " / "（推荐）"），同时保留原文供 T3 Code 回写 */
function stripRecommendedPrefix(raw: string): { cleanLabel: string; hasRecommendedTag: boolean } {
  const trimmed = raw.trim();
  const re = /^\s*(?:\(\s*recommended\s*\)|\[\s*recommended\s*\]|（\s*推荐\s*）|\(\s*推荐\s*\)|推荐[:：])\s*/i;
  const matched = re.test(trimmed);
  const cleaned = matched ? trimmed.replace(re, '').trim() : trimmed;
  return {
    cleanLabel: cleaned || trimmed,
    hasRecommendedTag: matched,
  };
}

function pickMeaningfulText(candidates: Array<unknown>): string | undefined {
  for (const item of candidates) {
    if (typeof item !== 'string') continue;
    const trimmed = item.trim();
    if (trimmed && !isGenericPlaceholder(trimmed)) {
      return trimmed;
    }
  }
  return undefined;
}

function parsePendingRequestDetail(
  detail: Record<string, unknown>,
  threadTitle?: string,
): ParsedPendingQuestion {
  const questions = Array.isArray(detail.questions)
    ? (detail.questions as Array<Record<string, unknown>>)
    : [];
  const primaryQ =
    questions.find((q) => Array.isArray(q.options) && q.options.length > 0) ??
    questions[0] ??
    detail;

  const fallbackPrompt = threadTitle ? `回应「${threadTitle}」的提问` : 'T3 Code 等待你确认';
  const rawQuestion =
    pickMeaningfulText([
      primaryQ.question,
      primaryQ.header,
      primaryQ.title,
      ...questions.flatMap((q) => [q.question, q.header, q.title]),
      detail.question,
      detail.prompt,
      detail.title,
    ]) ?? fallbackPrompt;

  // answerKey 必须严格来自主问题对象，确保 respond 时与 T3 Code 精确匹配
  const answerKey =
    (typeof primaryQ.id === 'string' && primaryQ.id.trim()) ||
    (typeof primaryQ.header === 'string' && primaryQ.header.trim()) ||
    (typeof primaryQ.question === 'string' && primaryQ.question.trim()) ||
    rawQuestion;

  const rawOptions = Array.isArray(primaryQ.options) ? primaryQ.options : [];
  const options = rawOptions
    .map((item, idx) => {
      if (typeof item === 'string') {
        const trimmed = item.trim();
        const { cleanLabel, hasRecommendedTag } = stripRecommendedPrefix(trimmed);
        return {
          id: `opt-${idx + 1}`,
          label: cleanLabel,
          originalValue: trimmed,
          recommended: hasRecommendedTag,
        };
      }
      if (item && typeof item === 'object') {
        const obj = item as Record<string, unknown>;
        const rawLabel = String(obj.label ?? obj.value ?? `选项 ${idx + 1}`).trim();
        const { cleanLabel, hasRecommendedTag } = stripRecommendedPrefix(rawLabel);
        const rawDetail = typeof obj.description === 'string' ? obj.description.trim() : undefined;
        const cleanDetail = rawDetail ? stripRecommendedPrefix(rawDetail).cleanLabel : undefined;
        const originalValue = String(obj.value ?? obj.label ?? rawLabel).trim();
        return {
          id: typeof obj.id === 'string' && obj.id.trim() ? obj.id.trim() : `opt-${idx + 1}`,
          label: cleanLabel,
          originalValue,
          ...(cleanDetail && cleanDetail !== cleanLabel ? { detail: cleanDetail } : {}),
          recommended: Boolean(obj.recommended) || hasRecommendedTag,
        };
      }
      return null;
    })
    .filter((x): x is NonNullable<typeof x> => x !== null);

  const meaningfulQuestionsCount = questions.filter((q) =>
    Boolean(pickMeaningfulText([q.question, q.header]) || (Array.isArray(q.options) && q.options.length > 0)),
  ).length;
  const summary =
    meaningfulQuestionsCount > 1
      ? `${rawQuestion}（共 ${meaningfulQuestionsCount} 项待确认，可先拍板首项）`
      : rawQuestion;

  return {
    answerKey,
    title: rawQuestion.length > 26 ? `${rawQuestion.slice(0, 25)}…` : rawQuestion,
    summary,
    riskLevel: 'medium',
    options,
  };
}

function resolveAnswerText(
  tracked: TrackedT3Decision,
  resolution: { outcome: string; selectedOptionId?: string; voiceNote?: string },
): string | null {
  if (resolution.outcome === 'selected' && resolution.selectedOptionId) {
    return tracked.optionValueById.get(resolution.selectedOptionId) ?? resolution.selectedOptionId;
  }
  if (resolution.outcome === 'approved') {
    return resolution.voiceNote?.trim() || '同意继续执行';
  }
  if (resolution.outcome === 'denied') {
    return resolution.voiceNote?.trim() || '暂不执行，请先停止';
  }
  return resolution.voiceNote?.trim() || null;
}
