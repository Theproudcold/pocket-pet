import os from 'node:os';
import Fastify, { type FastifyInstance, type FastifyReply, type FastifyRequest } from 'fastify';
import { WebSocketServer, type WebSocket } from 'ws';
import { extractBearerFromHeader, isRemoteIpAllowed, verifyBearerToken } from './auth.js';
import { buildPairingInfo, rotateBridgeBearerToken } from './config.js';
import { handleClaudeCodeHook, type ClaudeCodeHookEvent } from './adapters/claudeCodeHook.js';
import { detectInstalledAgentIntegrations } from './setup.js';
import { BridgeStore, normalizeResolutionPayload } from './store.js';
import type {
  AgentStatusReportInput,
  BridgeConfig,
  CreateDecisionInput,
  SttProviderKind,
} from './types.js';
import type { VoiceIntentRouter } from './voice/intentRouter.js';
import type { MacMicRecorder } from './voice/micRecorder.js';
import { VoicePipeline } from './voice/pipeline.js';
import type { SttProvider } from './voice/sttProvider.js';
import type { MacTtsSpeaker } from './voice/ttsProvider.js';
import {
  broadcastToSockets,
  handleWebSocketUpgrade,
  isPrivateOrigin,
} from './ws/gateway.js';

export interface CreateBridgeServerOptions {
  config: BridgeConfig;
  store?: BridgeStore;
  sttProvider?: SttProvider;
  intentRouter?: VoiceIntentRouter;
  ttsSpeaker?: MacTtsSpeaker;
  micRecorder?: MacMicRecorder;
  persistConfigToDisk?: boolean;
}

export interface BridgeServerHandle {
  app: FastifyInstance;
  store: BridgeStore;
  wss: WebSocketServer;
  start(): Promise<{ host: string; port: number; pairingUri: string }>;
  stop(): Promise<void>;
}

/** 构造 Mac 协同桥接 HTTP + WebSocket 服务实例 */
export function createBridgeServer(options: CreateBridgeServerOptions): BridgeServerHandle {
  const { config } = options;
  const persistConfigToDisk = options.persistConfigToDisk ?? false;
  const store = options.store ?? new BridgeStore(config, { persistConfigToDisk });
  const voicePipeline = new VoicePipeline({
    config,
    store,
    sttProvider: options.sttProvider,
    intentRouter: options.intentRouter,
    ttsSpeaker: options.ttsSpeaker,
    micRecorder: options.micRecorder,
  });
  const startedAtMs = Date.now();

  const app = Fastify({ logger: false });
  const wss = new WebSocketServer({ noServer: true });
  const authenticatedSockets = new Set<WebSocket>();

  // 将 BridgeStore 广播事件实时推送到所有已鉴权 WebSocket 客户端
  const unsubscribe = store.subscribe((event) => {
    broadcastToSockets(authenticatedSockets, event);
  });

  // 定期清理已过期决策，避免僵尸待办长期滞留
  const pruneTimer = setInterval(() => {
    store.pruneExpired();
  }, 15_000);
  pruneTimer.unref?.();

  // 全局私网与 Bearer Token 鉴权钩子（/health 放行仅返回非敏感存活状态；OPTIONS 仅对私网来源返回 CORS 预检）
  app.addHook('onRequest', async (request: FastifyRequest, reply: FastifyReply) => {
    if (!isRemoteIpAllowed(request.ip, config.allowNonPrivateRemote)) {
      return reply.code(403).send({
        error: 'PRIVATE_NETWORK_ONLY',
        message: 'Mac 协同桥接仅允许局域网或 Tailscale 私网访问。',
      });
    }
    const origin = request.headers.origin;
    if (origin && isPrivateOrigin(origin)) {
      reply.header('Access-Control-Allow-Origin', origin);
      reply.header('Vary', 'Origin');
      reply.header('Access-Control-Allow-Headers', 'Authorization, Content-Type');
      reply.header('Access-Control-Allow-Methods', 'GET, POST, PATCH, OPTIONS');
    }
    if (request.method === 'OPTIONS') {
      return reply.code(204).send();
    }
    if (request.url === '/health') return;
    const token = extractBearerFromHeader(request.headers.authorization);
    if (!verifyBearerToken(config.bearerToken, token)) {
      return reply.code(401).send({
        error: 'UNAUTHORIZED',
        message: '缺少或无效的 Bearer Token。',
      });
    }
  });

  const buildVoiceRuntimeView = async () => {
    const probe = await voicePipeline.probeCapabilities();
    return {
      recorderBackend: probe.recorderBackend,
      canCaptureMacMic: probe.canCaptureMacMic,
      sttProvider: config.stt.provider,
      silentSubtitleOnly: config.voice.silentSubtitleOnly,
      ttsEnabled: config.voice.ttsEnabled,
      llmConfigured: Boolean(config.llm.apiKey),
      cloudSttConfigured: Boolean(config.stt.cloudApiKey),
      mlxWhisperAvailable: probe.mlxWhisperAvailable,
    };
  };

  // ===== 系统与配对路由 =====

  app.get('/health', async () => ({
    ok: true,
    service: 'pocket-pet-mac-bridge',
    bridgeId: config.bridgeId,
    serverTimeMs: Date.now(),
  }));

  app.get('/v1/state', async () => store.getStatePayload());

  app.get('/v1/pairing', async () => {
    const address = app.server.address();
    const port = typeof address === 'object' && address ? address.port : config.port;
    return buildPairingInfo(config, port);
  });

  /** 轮换 Bearer Token：立即吊销旧凭据并断开旧 WS 连接，返回新配对信息 */
  app.post('/v1/pairing/rotate', async () => {
    rotateBridgeBearerToken(config, { persistToDisk: persistConfigToDisk });
    for (const ws of authenticatedSockets) {
      ws.close(4008, 'Token rotated');
    }
    authenticatedSockets.clear();
    const address = app.server.address();
    const port = typeof address === 'object' && address ? address.port : config.port;
    return {
      ok: true,
      ...buildPairingInfo(config, port),
    };
  });

  /** 运行态可观测诊断接口（严禁返回任何 Bearer Token / API Key 等敏感凭据） */
  app.get('/v1/diagnostics', async () => {
    const voice = await buildVoiceRuntimeView();
    return {
      bridgeId: config.bridgeId,
      serverTimeMs: Date.now(),
      uptimeSec: Math.max(0, Math.floor((Date.now() - startedAtMs) / 1000)),
      connectedClients: authenticatedSockets.size,
      activeAgentCount: store.listActiveAgents().length,
      pendingDecisionCount: store.listPendingDecisions().length,
      recentResolutionCount: store.listRecentResolutions().length,
      agentIntegrations: detectInstalledAgentIntegrations(os.homedir()),
      ...voice,
    };
  });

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

    const decision = store.createDecision({
      decisionId: body.decisionId,
      source: body.source,
      kind: body.kind,
      riskLevel: body.riskLevel,
      title: body.title,
      summary: body.summary,
      commandPreview: body.commandPreview,
      diffPreview: body.diffPreview,
      options: body.options,
      ttlMs: body.ttlMs,
      callbackUrl: body.callbackUrl,
    });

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

    const result = store.resolveDecision(resolution);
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

  // ===== 语音与配置路由 =====

  app.get('/v1/voice/config', async () => {
    const voice = await buildVoiceRuntimeView();
    return {
      sttProvider: voice.sttProvider,
      silentSubtitleOnly: voice.silentSubtitleOnly,
      ttsEnabled: voice.ttsEnabled,
      llmConfigured: voice.llmConfigured,
      cloudSttConfigured: voice.cloudSttConfigured,
      mlxWhisperAvailable: voice.mlxWhisperAvailable,
    };
  });

  app.patch('/v1/voice/config', async (request, reply) => {
    const body = (request.body ?? {}) as {
      sttProvider?: SttProviderKind;
      silentSubtitleOnly?: boolean;
      ttsEnabled?: boolean;
    };
    if (
      body.sttProvider !== undefined &&
      body.sttProvider !== 'cloud' &&
      body.sttProvider !== 'mlx_whisper'
    ) {
      return reply.code(400).send({
        error: 'INVALID_STT_PROVIDER',
        message: 'sttProvider 仅支持 cloud 或 mlx_whisper。',
      });
    }
    if (body.sttProvider !== undefined) {
      voicePipeline.invalidateSttOverride();
    }
    store.updateVoiceConfig(body);
    return {
      ok: true,
      voiceConfig: store.getStatePayload().voiceConfig,
    };
  });

  app.get('/v1/voice/capabilities', async () => buildVoiceRuntimeView());

  app.post('/v1/voice/utterance', async (request, reply) => {
    const body = (request.body ?? {}) as {
      text?: string;
      audioBase64?: string;
      mimeType?: string;
      route?: 'mac_mic' | 'phone_mic';
      petName?: string;
    };
    if (!body.text && !body.audioBase64) {
      return reply.code(400).send({
        error: 'EMPTY_UTTERANCE',
        message: '需要提供 text 或 audioBase64。',
      });
    }
    try {
      const outcome = await voicePipeline.handleUtterance(body);
      return { ok: true, ...outcome };
    } catch (error) {
      store.updateVoiceState({
        status: 'idle',
        replyText: '语音转写暂不可用，请检查 STT 配置或改用文字输入。',
      });
      return reply.code(502).send({
        error: 'VOICE_PROCESSING_FAILED',
        message: error instanceof Error ? error.message : '语音处理失败',
      });
    }
  });

  app.post('/v1/voice/capture-mac', async (request, reply) => {
    const body = (request.body && typeof request.body === 'object' ? request.body : {}) as {
      durationSec?: number;
      petName?: string;
    };
    try {
      const result = await voicePipeline.handleMacMicCapture(body);
      return {
        ok: true,
        ...result,
      };
    } catch (error) {
      store.updateVoiceState({
        status: 'idle',
        route: 'mac_mic',
        replyText: error instanceof Error ? error.message : 'Mac 麦克风采音失败',
      });
      return reply.code(502).send({
        error: 'MAC_MIC_CAPTURE_FAILED',
        message: error instanceof Error ? error.message : 'Mac 麦克风采音失败',
      });
    }
  });

  // ===== WebSocket 升级与双向协议 =====

  app.server.on('upgrade', (req, socket, head) => {
    handleWebSocketUpgrade({
      req,
      socket,
      head,
      wss,
      config,
      store,
      authenticatedSockets,
      voicePipeline,
    });
  });

  return {
    app,
    store,
    wss,
    async start() {
      await app.listen({ host: config.host, port: config.port });
      const address = app.server.address();
      const port = typeof address === 'object' && address ? address.port : config.port;
      const { pairingUri } = buildPairingInfo(config, port);
      return { host: config.host, port, pairingUri };
    },
    async stop() {
      clearInterval(pruneTimer);
      unsubscribe();
      for (const ws of authenticatedSockets) {
        ws.close(1001, 'Server shutting down');
      }
      authenticatedSockets.clear();
      store.dispose();
      await store.flushPendingPersistence();
      await app.close();
    },
  };
}
