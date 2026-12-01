import type {
  AgentBridgeStatus,
  DecisionOption,
  DecisionResolution,
  DecisionRiskLevel,
  PendingDecision,
} from '@pocket-pet/protocol';
import type { BridgeStore } from '../store.js';
import { BRIDGE_APP_VERSION } from '../updateCheck.js';

/** MCP Server 底层后端接口（支持进程内直连 BridgeStore 或经 HTTP 连接守护进程） */
export interface McpBridgeBackend {
  reportAgentStatus(input: {
    agentId: string;
    source: string;
    state: 'working' | 'idle' | 'completed' | 'error';
    taskSummary?: string;
    earnedCoinsDelta?: number;
  }): Promise<AgentBridgeStatus>;
  requestHumanDecision(input: {
    source: string;
    title: string;
    summary: string;
    riskLevel?: DecisionRiskLevel;
    commandPreview?: string;
    diffPreview?: string;
    options?: DecisionOption[];
    waitTimeoutMs?: number;
  }): Promise<{
    decision: PendingDecision;
    resolved: boolean;
    resolution: DecisionResolution | null;
  }>;
  listPendingDecisions(): Promise<PendingDecision[]>;
  getDecisionStatus(decisionId: string): Promise<{
    status: 'pending' | 'resolved' | 'not_found';
    decision?: PendingDecision;
    resolution?: DecisionResolution;
  }>;
  dismissDecision(decisionId: string): Promise<{ dismissed: boolean; decisionId: string }>;
}

interface JsonRpcRequest {
  jsonrpc: '2.0';
  id?: string | number | null;
  method: string;
  params?: Record<string, unknown>;
}

interface JsonRpcResponse {
  jsonrpc: '2.0';
  id: string | number | null;
  result?: unknown;
  error?: { code: number; message: string };
}

/** 暴露给 T3 Code / Codex / Claude Code / DeepSeek Harness 等 Agent 的标准 MCP 工具定义 */
const MCP_TOOLS = [
  {
    name: 'report_agent_status',
    description:
      '向 Pocket Pet 手机主屏与小米 17 Pro 背屏同步当前 AI Agent 的伴工状态与任务摘要，完成后自动结算伴工金币。',
    inputSchema: {
      type: 'object',
      properties: {
        agentId: { type: 'string', description: '当前 Agent 会话唯一标识' },
        source: {
          type: 'string',
          description: '来源名称，如 T3 Code / Codex / Claude Code / DeepSeek Harness',
        },
        state: { type: 'string', enum: ['working', 'idle', 'completed', 'error'] },
        taskSummary: { type: 'string', description: '简洁的伴工摘要（建议 <= 24 字）' },
        earnedCoinsDelta: { type: 'number', description: '可选额外奖励金币' },
      },
      required: ['agentId', 'source', 'state'],
    },
  },
  {
    name: 'request_human_decision',
    description:
      '将需要人工确认的审批或 2~3 选 1 方案推送至用户手机主屏、小米 17 Pro 背屏与 iOS 灵动岛，并等待拍板结果。',
    inputSchema: {
      type: 'object',
      properties: {
        source: {
          type: 'string',
          description: '来源名称，如 Codex / Claude Code / T3 Code / DeepSeek Harness',
        },
        title: { type: 'string', description: '决策标题（建议 <= 22 字）' },
        summary: { type: 'string', description: '1~2 句上下文摘要' },
        riskLevel: { type: 'string', enum: ['low', 'medium', 'high', 'critical'] },
        commandPreview: { type: 'string', description: '可选命令预览' },
        diffPreview: { type: 'string', description: '可选统一 Diff 预览' },
        options: {
          type: 'array',
          description: '多选方案列表（背屏自动取前 3 项，每项 label 建议 <= 12 字）',
          items: {
            type: 'object',
            properties: {
              id: { type: 'string' },
              label: { type: 'string' },
              detail: { type: 'string' },
              recommended: { type: 'boolean' },
            },
            required: ['id', 'label'],
          },
        },
        waitTimeoutMs: { type: 'number', description: '等待用户拍板的超时毫秒数（默认 120000）' },
      },
      required: ['source', 'title', 'summary'],
    },
  },
  {
    name: 'list_pending_decisions',
    description: '列出当前 Pocket Pet 中尚未拍板的待决策队列。',
    inputSchema: {
      type: 'object',
      properties: {},
    },
  },
  {
    name: 'get_decision_status',
    description: '查询指定 decisionId 的当前状态（pending / resolved / not_found）与用户拍板结果。',
    inputSchema: {
      type: 'object',
      properties: {
        decisionId: { type: 'string', description: '待查询的决策唯一 ID' },
      },
      required: ['decisionId'],
    },
  },
  {
    name: 'dismiss_decision',
    description: '当用户已在终端直接完成确认时，静默撤销推送到手机、背屏与小米手环上的过期待办卡片。',
    inputSchema: {
      type: 'object',
      properties: {
        decisionId: { type: 'string', description: '需撤销的决策唯一 ID' },
      },
      required: ['decisionId'],
    },
  },
] as const;

/** 基于进程内 BridgeStore 的直连后端（便于单测与嵌入式调用） */
export function createStoreMcpBackend(store: BridgeStore): McpBridgeBackend {
  return {
    async reportAgentStatus(input) {
      return store.reportAgentStatus(input);
    },
    async requestHumanDecision(input) {
      const decision = store.createDecision({
        source: input.source,
        title: input.title,
        summary: input.summary,
        riskLevel: input.riskLevel,
        commandPreview: input.commandPreview,
        diffPreview: input.diffPreview,
        options: input.options,
      });
      const record = await store.waitForResolution(
        decision.decisionId,
        input.waitTimeoutMs ?? 120_000,
      );
      return {
        decision,
        resolved: Boolean(record),
        resolution: record?.resolution ?? null,
      };
    },
    async listPendingDecisions() {
      return store.listPendingDecisions();
    },
    async getDecisionStatus(decisionId) {
      return store.getDecision(decisionId);
    },
    async dismissDecision(decisionId) {
      return { decisionId, dismissed: store.dismissDecision(decisionId) };
    },
  };
}

/** 通过 HTTP 连接本机运行中的 mac-bridge 守护进程（支持动态 Token 读取器，兼容运行期 Token 轮换） */
export function createHttpMcpBackend(
  baseUrl: string,
  bearerTokenOrProvider: string | (() => string),
  fetchImpl: typeof fetch = fetch,
): McpBridgeBackend {
  const normalizedBase = baseUrl.replace(/\/$/, '');
  const buildHeaders = () => {
    const token =
      typeof bearerTokenOrProvider === 'function'
        ? bearerTokenOrProvider()
        : bearerTokenOrProvider;
    return {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${token}`,
    };
  };

  return {
    async reportAgentStatus(input) {
      const res = await fetchImpl(`${normalizedBase}/v1/agent-status`, {
        method: 'POST',
        headers: buildHeaders(),
        body: JSON.stringify(input),
      });
      if (!res.ok) throw new Error(`report_agent_status 请求失败 (${res.status})`);
      const data = (await res.json()) as { agentBridge: AgentBridgeStatus };
      return data.agentBridge;
    },

    async requestHumanDecision(input) {
      const timeoutMs = input.waitTimeoutMs ?? 120_000;
      const res = await fetchImpl(
        `${normalizedBase}/v1/decisions?wait=true&timeoutMs=${timeoutMs}`,
        {
          method: 'POST',
          headers: buildHeaders(),
          body: JSON.stringify(input),
        },
      );
      if (!res.ok) throw new Error(`request_human_decision 请求失败 (${res.status})`);
      return (await res.json()) as {
        decision: PendingDecision;
        resolved: boolean;
        resolution: DecisionResolution | null;
      };
    },

    async listPendingDecisions() {
      const res = await fetchImpl(`${normalizedBase}/v1/decisions`, {
        headers: buildHeaders(),
      });
      if (!res.ok) throw new Error(`list_pending_decisions 请求失败 (${res.status})`);
      const data = (await res.json()) as { pendingDecisions: PendingDecision[] };
      return data.pendingDecisions;
    },

    async getDecisionStatus(decisionId) {
      const res = await fetchImpl(
        `${normalizedBase}/v1/decisions/${encodeURIComponent(decisionId)}`,
        { headers: buildHeaders() },
      );
      if (res.status === 404) return { status: 'not_found' };
      if (!res.ok) throw new Error(`get_decision_status 请求失败 (${res.status})`);
      return (await res.json()) as {
        status: 'pending' | 'resolved' | 'not_found';
        decision?: PendingDecision;
        resolution?: DecisionResolution;
      };
    },

    async dismissDecision(decisionId) {
      const res = await fetchImpl(
        `${normalizedBase}/v1/decisions/${encodeURIComponent(decisionId)}`,
        {
          method: 'DELETE',
          headers: buildHeaders(),
        },
      );
      if (res.status === 404) return { decisionId, dismissed: false };
      if (!res.ok) throw new Error(`dismiss_decision 请求失败 (${res.status})`);
      return { decisionId, dismissed: true };
    },
  };
}

/**
 * 轻量 JSON-RPC 2.0 MCP Server（支持标准 initialize / tools/list / tools/call）
 */
export class PocketPetMcpServer {
  constructor(private readonly backend: McpBridgeBackend) {}

  async handleMessage(raw: JsonRpcRequest): Promise<JsonRpcResponse | null> {
    const id = raw.id ?? null;

    // 通知类消息无需响应
    if (raw.method === 'notifications/initialized' || raw.method === 'notifications/cancelled') {
      return null;
    }

    try {
      if (raw.method === 'initialize') {
        return {
          jsonrpc: '2.0',
          id,
          result: {
            protocolVersion: '2024-11-05',
            capabilities: { tools: {} },
            serverInfo: {
              name: 'pocket-pet-mac-bridge',
              version: BRIDGE_APP_VERSION,
            },
          },
        };
      }

      if (raw.method === 'ping') {
        return { jsonrpc: '2.0', id, result: {} };
      }

      if (raw.method === 'tools/list') {
        return {
          jsonrpc: '2.0',
          id,
          result: { tools: MCP_TOOLS },
        };
      }

      if (raw.method === 'tools/call') {
        return await this.handleToolCall(id, raw.params ?? {});
      }

      return {
        jsonrpc: '2.0',
        id,
        error: { code: -32601, message: `不支持的 MCP 方法: ${raw.method}` },
      };
    } catch (err) {
      return {
        jsonrpc: '2.0',
        id,
        error: {
          code: -32000,
          message: err instanceof Error ? err.message : 'MCP 工具调用异常',
        },
      };
    }
  }

  private async handleToolCall(
    id: string | number | null,
    params: Record<string, unknown>,
  ): Promise<JsonRpcResponse> {
    const toolName = String(params.name ?? '');
    const args = (params.arguments ?? {}) as Record<string, unknown>;

    if (toolName === 'report_agent_status') {
      const status = await this.backend.reportAgentStatus({
        agentId: String(args.agentId ?? 'mcp-agent'),
        source: String(args.source ?? 'MCP Agent'),
        state: (args.state as 'working' | 'idle' | 'completed' | 'error') ?? 'working',
        taskSummary: typeof args.taskSummary === 'string' ? args.taskSummary : undefined,
        earnedCoinsDelta:
          typeof args.earnedCoinsDelta === 'number' ? args.earnedCoinsDelta : undefined,
      });
      return {
        jsonrpc: '2.0',
        id,
        result: {
          content: [{ type: 'text', text: JSON.stringify(status) }],
          structuredContent: status,
        },
      };
    }

    if (toolName === 'request_human_decision') {
      const outcome = await this.backend.requestHumanDecision({
        source: String(args.source ?? 'MCP Agent'),
        title: String(args.title ?? '请求确认'),
        summary: String(args.summary ?? ''),
        riskLevel: args.riskLevel as DecisionRiskLevel | undefined,
        commandPreview: typeof args.commandPreview === 'string' ? args.commandPreview : undefined,
        diffPreview: typeof args.diffPreview === 'string' ? args.diffPreview : undefined,
        options: Array.isArray(args.options) ? (args.options as DecisionOption[]) : undefined,
        waitTimeoutMs: typeof args.waitTimeoutMs === 'number' ? args.waitTimeoutMs : undefined,
      });
      return {
        jsonrpc: '2.0',
        id,
        result: {
          content: [{ type: 'text', text: JSON.stringify(outcome) }],
          structuredContent: outcome,
        },
      };
    }

    if (toolName === 'list_pending_decisions') {
      const pendingDecisions = await this.backend.listPendingDecisions();
      return {
        jsonrpc: '2.0',
        id,
        result: {
          content: [{ type: 'text', text: JSON.stringify({ pendingDecisions }) }],
          structuredContent: { pendingDecisions },
        },
      };
    }

    if (toolName === 'get_decision_status') {
      const decisionId = String(args.decisionId ?? '').trim();
      if (!decisionId) {
        return { jsonrpc: '2.0', id, error: { code: -32602, message: '缺少 decisionId' } };
      }
      const status = await this.backend.getDecisionStatus(decisionId);
      return {
        jsonrpc: '2.0',
        id,
        result: {
          content: [{ type: 'text', text: JSON.stringify(status) }],
          structuredContent: status,
        },
      };
    }

    if (toolName === 'dismiss_decision') {
      const decisionId = String(args.decisionId ?? '').trim();
      if (!decisionId) {
        return { jsonrpc: '2.0', id, error: { code: -32602, message: '缺少 decisionId' } };
      }
      const res = await this.backend.dismissDecision(decisionId);
      return {
        jsonrpc: '2.0',
        id,
        result: {
          content: [{ type: 'text', text: JSON.stringify(res) }],
          structuredContent: res,
        },
      };
    }

    return {
      jsonrpc: '2.0',
      id,
      error: { code: -32602, message: `未知工具: ${toolName}` },
    };
  }
}
