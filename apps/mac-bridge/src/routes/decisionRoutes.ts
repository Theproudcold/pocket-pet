import { handleAgentNotifyHook } from '../adapters/agentNotifyHook.js';
import { handleClaudeCodeHook, type ClaudeCodeHookEvent } from '../adapters/claudeCodeHook.js';
import { normalizeResolutionPayload } from '../store.js';
import type {
  AgentStatusReportInput,
  CreateApprovalRuleInput,
  CreateDecisionInput,
  UpdateApprovalRuleInput,
} from '../types.js';
import type { BridgeRouteContext } from './context.js';

/** 注册 Agent 运行态、待拍板决策队列、白名单规则、伴工复盘与外部 Hook 路由 */
export function registerDecisionRoutes(ctx: BridgeRouteContext): void {
  const { app, store } = ctx;

  // ===== Agent 状态与决策路由 =====

  app.get('/v1/agents', async () => ({
    activeAgents: store.listActiveAgents(),
    agentBridge: store.getAgentBridgeStatus(),
  }));

  app.post('/v1/agent-status', async (request, reply) => {
    const body = request.body as Partial<AgentStatusReportInput> | undefined;
    if (!body?.agentId || !body?.source || !body?.state) {
      return reply.code(400).send({
        error: 'INVALID_AGENT_STATUS',
        message: '需要提供 agentId、source 与 state（working/idle/completed/error）。',
      });
    }
    const status = store.reportAgentStatus({
      agentId: body.agentId,
      source: body.source,
      state: body.state,
      taskSummary: body.taskSummary,
      earnedCoinsDelta: body.earnedCoinsDelta,
      durationSeconds: body.durationSeconds,
      cwd: body.cwd,
    });
    return { ok: true, agentBridge: status };
  });

  app.post('/v1/decisions', async (request, reply) => {
    const body = request.body as Partial<CreateDecisionInput> | undefined;
    const query = request.query as { wait?: string; timeoutMs?: string };
    if (!body?.source || !body?.title || !body?.summary) {
      return reply.code(400).send({
        error: 'INVALID_DECISION',
        message: '需要提供 source、title 与 summary 字段。',
      });
    }

    const decisionInput: CreateDecisionInput = {
      decisionId: body.decisionId,
      source: body.source,
      kind: body.kind,
      riskLevel: body.riskLevel,
      title: body.title,
      summary: body.summary,
      commandPreview: body.commandPreview,
      diffPreview: body.diffPreview,
      cwd: body.cwd,
      options: body.options,
      ttlMs: body.ttlMs,
      callbackUrl: body.callbackUrl,
    };

    const autoApproved = store.tryAutoApproveDecision(decisionInput);
    if (autoApproved.matched) {
      const payload = {
        decision: autoApproved.record.decision,
        resolved: true,
        resolution: autoApproved.record.resolution,
        autoApproved: true,
        matchedRuleId: autoApproved.rule.id,
      };
      if (query.wait === 'true') {
        return payload;
      }
      return reply.code(201).send(payload);
    }

    const decision = store.createDecision(decisionInput);

    if (query.wait === 'true') {
      const timeoutMs = query.timeoutMs ? Number.parseInt(query.timeoutMs, 10) : 120_000;
      const record = await store.waitForResolution(
        decision.decisionId,
        Number.isFinite(timeoutMs) ? timeoutMs : 120_000,
      );
      return {
        decision,
        resolved: Boolean(record),
        resolution: record?.resolution ?? null,
      };
    }

    return reply.code(201).send({ decision });
  });

  app.get('/v1/decisions', async () => ({
    pendingDecisions: store.listPendingDecisions(),
  }));

  app.get('/v1/decisions/history', async (request) => {
    const query = request.query as { limit?: string };
    const limit = query.limit ? Number(query.limit) : 50;
    return {
      resolutions: store.listRecentResolutions(Number.isFinite(limit) ? limit : 50),
      activeAgents: store.listActiveAgents(),
      agentBridge: store.getAgentBridgeStatus(),
    };
  });

  // ===== M13-2 低/中危审批白名单路由（严格锁定仅支持 low / medium） =====

  app.get('/v1/approval-rules', async () => ({
    rules: store.listApprovalRules(),
    policy: {
      allowedRiskLevels: ['low', 'medium'],
      blockedRiskLevels: ['high', 'critical'],
    },
  }));

  app.post('/v1/approval-rules', async (request, reply) => {
    const body = (request.body ?? {}) as Partial<CreateApprovalRuleInput>;
    const result = store.createApprovalRule({
      label: body.label,
      enabled: body.enabled,
      maxRiskLevel: body.maxRiskLevel,
      source: body.source,
      cwdPrefix: body.cwdPrefix,
      commandPrefix: typeof body.commandPrefix === 'string' ? body.commandPrefix : '',
    });
    if (!result.ok) {
      return reply.code(400).send({
        error: 'INVALID_APPROVAL_RULE',
        message: result.message,
      });
    }
    return reply.code(201).send({
      ok: true,
      rule: result.rule,
      rules: result.rules,
    });
  });

  app.patch('/v1/approval-rules/:id', async (request, reply) => {
    const { id } = request.params as { id: string };
    const body = (request.body ?? {}) as Partial<UpdateApprovalRuleInput>;
    const result = store.updateApprovalRule(id, body);
    if (!result.ok) {
      return reply.code(result.statusCode).send({
        error: result.statusCode === 404 ? 'APPROVAL_RULE_NOT_FOUND' : 'INVALID_APPROVAL_RULE',
        message: result.message,
      });
    }
    return {
      ok: true,
      rule: result.rule,
      rules: result.rules,
    };
  });

  app.delete('/v1/approval-rules/:id', async (request, reply) => {
    const { id } = request.params as { id: string };
    const deleted = store.deleteApprovalRule(id);
    if (!deleted) {
      return reply.code(404).send({
        error: 'APPROVAL_RULE_NOT_FOUND',
        message: '未找到指定的白名单规则。',
      });
    }
    return {
      ok: true,
      ruleId: id,
      rules: store.listApprovalRules(),
    };
  });

  // ===== M13-3 伴工复盘聚合查询 =====

  app.get('/v1/companion/summary', async () => store.getCompanionSummary());

  app.get('/v1/decisions/:id', async (request, reply) => {
    const { id } = request.params as { id: string };
    const result = store.getDecision(id);
    if (result.status === 'not_found') {
      return reply.code(404).send({ error: 'DECISION_NOT_FOUND' });
    }
    return result;
  });

  /** 主动静默撤销一条尚未拍板的待办（如用户已在终端处理），广播通知背屏/手环/主屏同步消除 */
  app.delete('/v1/decisions/:id', async (request, reply) => {
    const { id } = request.params as { id: string };
    const dismissed = store.dismissDecision(id);
    if (!dismissed) {
      return reply.code(404).send({ error: 'DECISION_NOT_FOUND' });
    }
    return { ok: true, decisionId: id, dismissed: true };
  });

  app.get('/v1/decisions/:id/wait', async (request, reply) => {
    const { id } = request.params as { id: string };
    const query = request.query as { timeoutMs?: string };
    const timeoutMs = query.timeoutMs ? Number.parseInt(query.timeoutMs, 10) : 120_000;
    const current = store.getDecision(id);
    if (current.status === 'not_found') {
      return reply.code(404).send({ error: 'DECISION_NOT_FOUND' });
    }
    const record = await store.waitForResolution(
      id,
      Number.isFinite(timeoutMs) ? timeoutMs : 120_000,
    );
    return {
      decisionId: id,
      resolved: Boolean(record),
      resolution: record?.resolution ?? null,
    };
  });

  // 兼容直接提交 DecisionResolution 或背屏/手环 HardwareActionDispatcher 透传的 { type: 'resolve_decision', resolution }
  app.post('/v1/decisions/resolve', async (request, reply) => {
    const resolution = normalizeResolutionPayload(request.body);
    if (!resolution) {
      return reply.code(400).send({
        error: 'INVALID_RESOLUTION',
        message: '决策回执格式无效，缺少 decisionId / outcome / resolvedFrom。',
      });
    }

    // 原生重试绑定建单时的有效期。同 ID 的新请求不能消费旧回执。
    const expected = (request.body as { expiresAt?: unknown }).expiresAt;
    if (expected !== undefined && (typeof expected !== 'number' || !Number.isSafeInteger(expected))) {
      return reply.code(400).send({ error: 'INVALID_RESOLUTION' });
    }
    const result = store.resolveDecision(resolution, expected);
    if (!result.ok) {
      return reply.code(result.statusCode).send({
        error: result.code,
        message: result.message,
        ...(result.existingResolution ? { existingResolution: result.existingResolution } : {}),
      });
    }
    return {
      ok: true,
      record: result.record,
      deferredForMainScreen: result.deferredForMainScreen ?? false,
    };
  });

  app.post('/v1/hooks/claude-code', async (request) => {
    const event = (request.body ?? {}) as ClaudeCodeHookEvent;
    const query = request.query as { timeoutMs?: string };
    const waitTimeoutMs = query.timeoutMs ? Number.parseInt(query.timeoutMs, 10) : undefined;
    return handleClaudeCodeHook(store, event, {
      waitTimeoutMs: waitTimeoutMs && Number.isFinite(waitTimeoutMs) ? waitTimeoutMs : undefined,
    });
  });

  app.post('/v1/hooks/agent-notify', async (request, reply) => {
    const result = handleAgentNotifyHook(store, request.body);
    if (!result.ok) {
      return reply.code(400).send({
        error: 'INVALID_AGENT_NOTIFY',
        message: result.message,
      });
    }
    return {
      ok: true,
      accepted: true,
      agentBridge: result.agentBridge,
      activeAgents: store.listActiveAgents(),
    };
  });
}
