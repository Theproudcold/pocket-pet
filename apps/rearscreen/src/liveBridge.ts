import type {
  AgentBridgeStatus,
  DecisionResolution,
  PendingDecision,
  VoiceState,
} from '@pocket-pet/protocol';

/** 桌面 1:1 模拟器直连 Mac 桥接的配对凭据 */
export interface RearLiveBridgeConfig {
  baseUrl: string;
  bearerToken: string;
  bridgeId?: string;
}

export type RearLiveBridgeConnectionState =
  | 'disconnected'
  | 'connecting'
  | 'connected'
  | 'error';

export interface RearLiveBridgeStatus {
  state: RearLiveBridgeConnectionState;
  baseUrl?: string;
  bridgeId?: string;
  error?: string;
}

export interface RearLiveBridgeCallbacks {
  onStatusChange: (status: RearLiveBridgeStatus) => void;
  onStateSynced: (payload: {
    agentBridge: AgentBridgeStatus;
    pendingDecisions: PendingDecision[];
    voice: VoiceState;
  }) => void;
  onDecisionCreated: (decision: PendingDecision) => void;
  onDecisionResolved: (decisionId: string, deferredForMainScreen: boolean) => void;
  onDecisionExpired: (decisionId: string) => void;
  onAgentStatus: (agentBridge: AgentBridgeStatus) => void;
  onVoiceState: (voice: VoiceState) => void;
}

/** 解析 Mac 端输出的 pocketpet://pair?... 链接或 JSON 配对负载 */
export function parseRearPairingInput(rawInput: string): RearLiveBridgeConfig | null {
  const trimmed = rawInput.trim();
  if (!trimmed) return null;

  if (trimmed.startsWith('pocketpet://pair')) {
    try {
      const normalized = trimmed.replace(/^pocketpet:\/\//, 'http://');
      const uri = new URL(normalized);
      const url = uri.searchParams.get('url')?.trim() ?? '';
      const token = uri.searchParams.get('token')?.trim() ?? '';
      if (!url || !token) return null;
      return {
        baseUrl: url.replace(/\/+$/, ''),
        bearerToken: token,
        bridgeId: uri.searchParams.get('bridgeId')?.trim() || undefined,
      };
    } catch {
      return null;
    }
  }

  if (trimmed.startsWith('{')) {
    try {
      const map = JSON.parse(trimmed) as Record<string, unknown>;
      const rawUrl = map.lanUrl ?? map.baseUrl ?? map.url;
      const rawToken = map.token ?? map.bearerToken;
      const url = typeof rawUrl === 'string' ? rawUrl.trim() : '';
      const token = typeof rawToken === 'string' ? rawToken.trim() : '';
      if (!url || !token) return null;
      return {
        baseUrl: url.replace(/\/+$/, ''),
        bearerToken: token,
        bridgeId: typeof map.bridgeId === 'string' ? map.bridgeId.trim() : undefined,
      };
    } catch {
      return null;
    }
  }

  return null;
}

/** 将 HTTP(S) 桥接地址转为对应的 /ws WebSocket 地址 */
export function buildBridgeWsUrl(baseUrl: string): string {
  const cleaned = baseUrl.trim().replace(/\/+$/, '');
  const parsed = new URL(cleaned);
  parsed.protocol = parsed.protocol === 'https:' ? 'wss:' : 'ws:';
  parsed.pathname = '/ws';
  parsed.search = '';
  parsed.hash = '';
  return parsed.toString();
}

/** 处理单条来自 mac-bridge 的 WS 下行消息（纯函数解耦，便于单元测试） */
export function dispatchLiveBridgeServerMessage(
  raw: string,
  callbacks: RearLiveBridgeCallbacks,
  currentConfig: RearLiveBridgeConfig,
): void {
  let msg: Record<string, unknown>;
  try {
    msg = JSON.parse(raw) as Record<string, unknown>;
  } catch {
    return;
  }

  switch (msg.type) {
    case 'auth.ok':
      callbacks.onStatusChange({
        state: 'connected',
        baseUrl: currentConfig.baseUrl,
        bridgeId: typeof msg.bridgeId === 'string' ? msg.bridgeId : currentConfig.bridgeId,
      });
      break;
    case 'auth.error':
      callbacks.onStatusChange({
        state: 'error',
        baseUrl: currentConfig.baseUrl,
        error: typeof msg.message === 'string' ? msg.message : 'Bearer Token 校验失败',
      });
      break;
    case 'bridge.state': {
      const payload = msg.payload as
        | {
            agentBridge?: AgentBridgeStatus;
            pendingDecisions?: PendingDecision[];
            voice?: VoiceState;
          }
        | undefined;
      if (payload?.agentBridge && Array.isArray(payload.pendingDecisions) && payload.voice) {
        callbacks.onStateSynced({
          agentBridge: payload.agentBridge,
          pendingDecisions: payload.pendingDecisions,
          voice: payload.voice,
        });
      }
      break;
    }
    case 'decision.created':
      if (msg.decision && typeof msg.decision === 'object') {
        callbacks.onDecisionCreated(msg.decision as PendingDecision);
      }
      break;
    case 'decision.resolved': {
      const record = msg.record as { decision?: { decisionId?: string } } | undefined;
      const decisionId = record?.decision?.decisionId;
      if (decisionId) {
        callbacks.onDecisionResolved(decisionId, Boolean(msg.deferredForMainScreen));
      }
      break;
    }
    case 'decision.expired':
      if (typeof msg.decisionId === 'string') {
        callbacks.onDecisionExpired(msg.decisionId);
      }
      break;
    case 'agent.status':
      if (msg.agentBridge && typeof msg.agentBridge === 'object') {
        callbacks.onAgentStatus(msg.agentBridge as AgentBridgeStatus);
      }
      break;
    case 'voice.state':
      if (msg.voice && typeof msg.voice === 'object') {
        callbacks.onVoiceState(msg.voice as VoiceState);
      }
      break;
    case 'error':
      if (typeof msg.message === 'string') {
        callbacks.onStatusChange({
          state: 'error',
          baseUrl: currentConfig.baseUrl,
          bridgeId: currentConfig.bridgeId,
          error: msg.message,
        });
      }
      break;
  }
}

/**
 * 桌面 1:1 模拟器专用实时 WebSocket 联调客户端（仅在桌面浏览器模拟器中手动触发，
 * 严禁在真机 MAML useNetwork="false" 离线模式下自动联网）。
 */
export class RearLiveBridgeClient {
  private ws: WebSocket | null = null;
  private config: RearLiveBridgeConfig | null = null;
  private status: RearLiveBridgeStatus = { state: 'disconnected' };

  constructor(private readonly callbacks: RearLiveBridgeCallbacks) {}

  getStatus(): RearLiveBridgeStatus {
    return { ...this.status };
  }

  isConnected(): boolean {
    return this.status.state === 'connected' && this.ws?.readyState === WebSocket.OPEN;
  }

  connect(config: RearLiveBridgeConfig): void {
    this.disconnect();
    this.config = config;
    this.updateStatus({ state: 'connecting', baseUrl: config.baseUrl, bridgeId: config.bridgeId });

    let wsUrl: string;
    try {
      wsUrl = buildBridgeWsUrl(config.baseUrl);
    } catch {
      this.updateStatus({
        state: 'error',
        baseUrl: config.baseUrl,
        error: '桥接地址格式无效',
      });
      return;
    }

    const socket = new WebSocket(wsUrl);
    this.ws = socket;

    socket.addEventListener('open', () => {
      if (this.ws !== socket) return;
      socket.send(JSON.stringify({ type: 'auth', token: config.bearerToken }));
    });

    socket.addEventListener('message', (event) => {
      if (this.ws !== socket || typeof event.data !== 'string' || !this.config) return;
      dispatchLiveBridgeServerMessage(event.data, {
        ...this.callbacks,
        onStatusChange: (next) => this.updateStatus(next),
      }, this.config);
    });

    socket.addEventListener('error', () => {
      if (this.ws !== socket) return;
      this.updateStatus({
        state: 'error',
        baseUrl: config.baseUrl,
        error: '无法连接到 Mac 桥接服务，请确认 mac-bridge 已启动',
      });
    });

    socket.addEventListener('close', () => {
      if (this.ws !== socket) return;
      this.ws = null;
      if (this.status.state !== 'error') {
        this.updateStatus({ state: 'disconnected' });
      }
    });
  }

  disconnect(): void {
    const prev = this.ws;
    this.ws = null;
    this.config = null;
    if (prev) {
      try {
        prev.close(1000, 'Simulator disconnected');
      } catch {
        // 忽略关闭异常
      }
    }
    this.updateStatus({ state: 'disconnected' });
  }

  sendResolution(resolution: DecisionResolution): boolean {
    if (!this.isConnected() || !this.ws) return false;
    this.ws.send(JSON.stringify({ type: 'resolve_decision', resolution }));
    return true;
  }

  triggerMacVoiceCapture(petName: string, durationSec = 4): boolean {
    if (!this.isConnected() || !this.ws) return false;
    this.ws.send(JSON.stringify({ type: 'voice.capture_mac', durationSec, petName }));
    return true;
  }

  private updateStatus(next: RearLiveBridgeStatus): void {
    this.status = next;
    this.callbacks.onStatusChange(this.getStatus());
  }
}
