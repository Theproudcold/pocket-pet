import type { AgentBridgeStatus } from '@pocket-pet/protocol';
import { sanitizeBridgeText } from '../companionStats.js';
import type { BridgeStore } from '../store.js';
import type { AgentStatusReportInput } from '../types.js';

const MAX_SUMMARY_LEN = 48;

function trimSummary(raw: unknown): string | undefined {
  if (typeof raw !== 'string') return undefined;
  const cleaned = sanitizeBridgeText(raw.trim().replace(/\s+/g, ' '));
  if (!cleaned) return undefined;
  return cleaned.length > MAX_SUMMARY_LEN
    ? `${cleaned.slice(0, MAX_SUMMARY_LEN - 1)}…`
    : cleaned;
}

function normalizeStateFromText(raw: unknown): AgentStatusReportInput['state'] | null {
  if (typeof raw !== 'string') return null;
  const v = raw.trim().toLowerCase();
  if (v === 'working' || v === 'idle' || v === 'completed' || v === 'error') {
    return v;
  }
  if (v === 'start' || v === 'busy' || v === 'running' || v === 'beforesubmitprompt' || v === 'pretooluse') {
    return 'working';
  }
  if (v === 'stop' || v === 'complete' || v === 'done' || v === 'finished' || v === 'agent-turn-complete' || v === 'afteragentresponse') {
    return 'completed';
  }
  if (v === 'failed' || v === 'fail' || v === 'aborted') {
    return 'error';
  }
  return null;
}

/**
 * 将来自 Codex CLI notify / Cursor Hooks / OpenCode / 通用 CLI 的运行态事件
 * 标准化为 BridgeStore.reportAgentStatus 输入，非法负载返回 null。
 */
export function normalizeAgentNotifyPayload(raw: unknown): AgentStatusReportInput | null {
  if (!raw || typeof raw !== 'object') return null;
  const p = raw as Record<string, unknown>;

  // 1. Codex CLI notify 协议：type === 'agent-turn-complete'
  if (p.type === 'agent-turn-complete') {
    const source = typeof p.source === 'string' && p.source.trim() ? p.source.trim() : 'Codex';
    const threadId =
      (typeof p['thread-id'] === 'string' && p['thread-id'].trim()) ||
      (typeof p.threadId === 'string' && p.threadId.trim()) ||
      (typeof p.cwd === 'string' && p.cwd.trim()) ||
      'default';
    const inputMessages = Array.isArray(p['input-messages']) ? p['input-messages'] : [];
    const lastInput = inputMessages.length > 0 ? inputMessages[inputMessages.length - 1] : undefined;
    const summary =
      trimSummary(p['last-assistant-message']) ??
      trimSummary(p.lastAssistantMessage) ??
      trimSummary(lastInput) ??
      'Codex 本轮响应完成';

    return {
      agentId: `codex:${threadId}`,
      source,
      state: 'completed',
      taskSummary: summary,
      ...(typeof p.cwd === 'string' && p.cwd.trim() ? { cwd: p.cwd.trim() } : {}),
      ...(typeof p.durationSeconds === 'number' && Number.isFinite(p.durationSeconds)
        ? { durationSeconds: Math.max(0, Math.round(p.durationSeconds)) }
        : {}),
    };
  }

  // 2. Cursor Hooks 协议：hook_event_name 映射运行态
  if (typeof p.hook_event_name === 'string') {
    const hookName = p.hook_event_name.trim();
    const lowerHook = hookName.toLowerCase();
    const source = typeof p.source === 'string' && p.source.trim() ? p.source.trim() : 'Cursor';
    const workspaceRoots = Array.isArray(p.workspace_roots) ? p.workspace_roots : [];
    const rootHint = typeof workspaceRoots[0] === 'string' ? workspaceRoots[0].trim() : undefined;
    const sessionKey =
      (typeof p.conversation_id === 'string' && p.conversation_id.trim()) ||
      (typeof p.generation_id === 'string' && p.generation_id.trim()) ||
      rootHint ||
      'default';

    let state: AgentStatusReportInput['state'] = 'working';
    if (typeof p.status === 'string' && p.status.trim().toLowerCase() === 'error') {
      state = 'error';
    } else if (lowerHook === 'stop' || lowerHook === 'afteragentresponse') {
      state = 'completed';
    }

    const summary =
      trimSummary(p.prompt) ??
      trimSummary(p.taskSummary) ??
      trimSummary(p.message) ??
      (state === 'completed'
        ? 'Cursor 本轮任务结束'
        : state === 'error'
          ? 'Cursor 执行异常中断'
          : `Cursor 执行中 (${hookName})`);

    return {
      agentId: `cursor:${sessionKey}`,
      source,
      state,
      taskSummary: summary,
      ...(typeof p.cwd === 'string' && p.cwd.trim()
        ? { cwd: p.cwd.trim() }
        : rootHint
          ? { cwd: rootHint }
          : {}),
    };
  }

  // 3. OpenCode / Windsurf / 通用 JSON 格式
  const explicitState =
    normalizeStateFromText(p.state) ??
    normalizeStateFromText(p.event) ??
    normalizeStateFromText(p.type);
  if (!explicitState) return null;

  const source =
    (typeof p.source === 'string' && p.source.trim()) ||
    (typeof p.agent === 'string' && p.agent.trim()) ||
    'Agent';
  const rawId =
    (typeof p.agentId === 'string' && p.agentId.trim()) ||
    (typeof p.sessionId === 'string' && p.sessionId.trim()) ||
    (typeof p.session_id === 'string' && p.session_id.trim()) ||
    'default';
  const slug = source.toLowerCase().replace(/[^a-z0-9_-]+/g, '-');
  const agentId = rawId.includes(':') ? rawId : `${slug}:${rawId}`;

  const summary =
    trimSummary(p.taskSummary) ??
    trimSummary(p.summary) ??
    trimSummary(p.message) ??
    trimSummary(p.title);

  return {
    agentId,
    source,
    state: explicitState,
    ...(summary ? { taskSummary: summary } : {}),
    ...(typeof p.cwd === 'string' && p.cwd.trim() ? { cwd: p.cwd.trim() } : {}),
    ...(typeof p.durationSeconds === 'number' && Number.isFinite(p.durationSeconds)
      ? { durationSeconds: Math.max(0, Math.round(p.durationSeconds)) }
      : {}),
    ...(typeof p.earnedCoinsDelta === 'number' && Number.isFinite(p.earnedCoinsDelta)
      ? { earnedCoinsDelta: Math.max(0, Math.round(p.earnedCoinsDelta)) }
      : {}),
  };
}

/** 处理通用多 Agent 运行态通知 Hook 并同步至 BridgeStore */
export function handleAgentNotifyHook(
  store: BridgeStore,
  raw: unknown,
): { ok: true; accepted: true; agentBridge: AgentBridgeStatus } | { ok: false; message: string } {
  const input = normalizeAgentNotifyPayload(raw);
  if (!input) {
    return {
      ok: false,
      message: '通知负载格式无效，需要包含可识别的 Codex / Cursor 事件或 state 字段。',
    };
  }
  const agentBridge = store.reportAgentStatus(input);
  return {
    ok: true,
    accepted: true,
    agentBridge,
  };
}
