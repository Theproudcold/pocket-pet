import type { DecisionRiskLevel } from '@pocket-pet/protocol';
import {
  CRITICAL_COMMAND_PATTERNS,
  HIGH_RISK_COMMAND_PATTERNS,
  SENSITIVE_PATH_PATTERN,
} from '../approvalRules.js';
import type { BridgeStore } from '../store.js';

/** Claude Code 标准 Hook 输入事件子集 */
export interface ClaudeCodeHookEvent {
  hook_event_name?: string;
  session_id?: string;
  cwd?: string;
  tool_name?: string;
  tool_input?: Record<string, unknown>;
  message?: string;
  title?: string;
  stop_hook_active?: boolean;
}

/** Claude Code 标准 Hook JSON 输出结构 */
export interface ClaudeCodeHookResponse {
  continue?: boolean;
  systemMessage?: string;
  hookSpecificOutput?: {
    hookEventName: string;
    permissionDecision?: 'allow' | 'deny' | 'ask';
    permissionDecisionReason?: string;
  };
  decisionId?: string;
}

const SAFE_READ_ONLY_TOOLS = new Set(['Read', 'Glob', 'Grep', 'LS', 'WebSearch', 'WebFetch']);

/** 按工具名与输入内容判定风险等级 */
export function classifyClaudeToolRisk(
  toolName: string,
  toolInput?: Record<string, unknown>,
): { riskLevel: DecisionRiskLevel; requiresApproval: boolean; commandPreview?: string; summary: string } {
  if (SAFE_READ_ONLY_TOOLS.has(toolName)) {
    return {
      riskLevel: 'low',
      requiresApproval: false,
      summary: `只读检索操作（${toolName}）`,
    };
  }

  const command = typeof toolInput?.command === 'string' ? toolInput.command.trim() : undefined;
  const filePath = typeof toolInput?.file_path === 'string' ? toolInput.file_path.trim() : undefined;

  if (command) {
    if (CRITICAL_COMMAND_PATTERNS.some((re) => re.test(command))) {
      return {
        riskLevel: 'critical',
        requiresApproval: true,
        commandPreview: command,
        summary: '检测到不可逆/破坏性命令，必须在主屏或电脑端审阅后拍板。',
      };
    }
    if (HIGH_RISK_COMMAND_PATTERNS.some((re) => re.test(command))) {
      return {
        riskLevel: 'high',
        requiresApproval: true,
        commandPreview: command,
        summary: '涉及远端推送、发布或提权命令，需二次确认后执行。',
      };
    }
    return {
      riskLevel: 'medium',
      requiresApproval: true,
      commandPreview: command,
      summary: `Claude Code 请求执行终端命令（${toolName}）。`,
    };
  }

  if (filePath) {
    const isSensitivePath = SENSITIVE_PATH_PATTERN.test(filePath);
    return {
      riskLevel: isSensitivePath ? 'high' : 'low',
      requiresApproval: isSensitivePath,
      commandPreview: `${toolName} ${filePath}`,
      summary: isSensitivePath
        ? `即将修改敏感配置文件：${filePath}`
        : `修改文件：${filePath}`,
    };
  }

  return {
    riskLevel: 'medium',
    requiresApproval: false,
    summary: `Claude Code 正在调用工具 ${toolName}`,
  };
}

/**
 * 处理 Claude Code Hook 回调（支持 PreToolUse 拦截审批、Notification 与 Stop 伴工结算）
 */
export async function handleClaudeCodeHook(
  store: BridgeStore,
  event: ClaudeCodeHookEvent,
  options: { waitTimeoutMs?: number } = {},
): Promise<ClaudeCodeHookResponse> {
  const hookName = event.hook_event_name ?? 'Notification';
  const agentId = `claude-code:${event.session_id ?? 'default'}`;

  if (hookName === 'Stop') {
    store.reportAgentStatus({
      agentId,
      source: 'Claude Code',
      state: 'completed',
      taskSummary: '已完成本轮任务',
      cwd: event.cwd,
    });
    return { continue: true };
  }

  if (hookName === 'Notification') {
    store.reportAgentStatus({
      agentId,
      source: 'Claude Code',
      state: 'working',
      taskSummary: event.message?.slice(0, 48) ?? event.title ?? '等待你查看最新进度',
      cwd: event.cwd,
    });
    return { continue: true };
  }

  if (hookName === 'PreToolUse') {
    const toolName = event.tool_name ?? 'UnknownTool';
    const assessment = classifyClaudeToolRisk(toolName, event.tool_input);

    store.reportAgentStatus({
      agentId,
      source: 'Claude Code',
      state: 'working',
      taskSummary: assessment.commandPreview
        ? `准备执行：${assessment.commandPreview.slice(0, 36)}`
        : `使用工具 ${toolName}`,
      cwd: event.cwd,
    });

    if (!assessment.requiresApproval) {
      return {
        hookSpecificOutput: {
          hookEventName: 'PreToolUse',
          permissionDecision: 'allow',
          permissionDecisionReason: 'Pocket Pet 自动放行低风险只读/常规操作',
        },
      };
    }

    const decisionInput = {
      source: 'Claude Code',
      kind: 'approval' as const,
      riskLevel: assessment.riskLevel,
      title: `允许执行 ${toolName}？`,
      summary: assessment.summary,
      commandPreview: assessment.commandPreview,
      cwd: event.cwd,
    };

    const autoApproved = store.tryAutoApproveDecision(decisionInput);
    if (autoApproved.matched) {
      return {
        decisionId: autoApproved.record.decision.decisionId,
        hookSpecificOutput: {
          hookEventName: 'PreToolUse',
          permissionDecision: 'allow',
          permissionDecisionReason: `Pocket Pet 白名单规则「${autoApproved.rule.label}」已自动放行（低/中危）`,
        },
      };
    }

    const decision = store.createDecision(decisionInput);

    const record = await store.waitForResolution(
      decision.decisionId,
      options.waitTimeoutMs ?? 120_000,
    );

    if (!record) {
      return {
        decisionId: decision.decisionId,
        hookSpecificOutput: {
          hookEventName: 'PreToolUse',
          permissionDecision: 'ask',
          permissionDecisionReason: 'Pocket Pet 移动端等待拍板超时，交回终端确认。',
        },
      };
    }

    const allowed = record.resolution.outcome === 'approved';
    return {
      decisionId: decision.decisionId,
      hookSpecificOutput: {
        hookEventName: 'PreToolUse',
        permissionDecision: allowed ? 'allow' : 'deny',
        permissionDecisionReason:
          record.resolution.voiceNote ??
          (allowed
            ? `已通过 Pocket Pet（${record.resolution.resolvedFrom}）批准`
            : `已在 Pocket Pet（${record.resolution.resolvedFrom}）拒绝`),
      },
    };
  }

  return { continue: true };
}
