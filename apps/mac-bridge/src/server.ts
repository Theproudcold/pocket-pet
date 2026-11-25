import Fastify, { type FastifyInstance, type FastifyReply, type FastifyRequest } from 'fastify';
import { WebSocketServer, type WebSocket } from 'ws';
import { extractBearerFromHeader, isRemoteIpAllowed, verifyBearerToken } from './auth.js';
import { buildPairingInfo } from './config.js';
import { handleClaudeCodeHook, type ClaudeCodeHookEvent } from './adapters/claudeCodeHook.js';
import { BridgeStore, normalizeResolutionPayload } from './store.js';
import type {
  AgentStatusReportInput,
  BridgeConfig,
  BridgeWsClientMessage,
  BridgeWsServerEvent,
  CreateDecisionInput,
  SttProviderKind,
  VoiceIntentResult,
} from './types.js';
import { VoiceIntentRouter } from './voice/intentRouter.js';
import { createSttProvider, type SttProvider } from './voice/sttProvider.js';
import { MacTtsSpeaker } from './voice/ttsProvider.js';

export interface CreateBridgeServerOptions {
  config: BridgeConfig;
  store?: BridgeStore;
  sttProvider?: SttProvider;
  intentRouter?: VoiceIntentRouter;
  ttsSpeaker?: MacTtsSpeaker;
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
  const store = options.store ?? new BridgeStore(config);
  let customSttProvider = options.sttProvider;
  const intentRouter = options.intentRouter ?? new VoiceIntentRouter(config.llm);
  const ttsSpeaker = options.ttsSpeaker ?? new MacTtsSpeaker(config.voice);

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

  // 全局私网与 Bearer Token 鉴权钩子（/health 放行仅返回非敏感存活状态）
  app.addHook('onRequest', async (request: FastifyRequest, reply: FastifyReply) => {
    if (!isRemoteIpAllowed(request.ip, config.allowNonPrivateRemote)) {
      return reply.code(403).send({
        error: 'PRIVATE_NETWORK_ONLY',
        message: 'Mac 协同桥接仅允许局域网或 Tailscale 私网访问。',
      });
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

  /** 统一处理语音转写/文本输入 -> 意图分流 -> 安全执行决策 -> 广播字幕与可选 TTS */
  async function handleVoiceUtterance(input: {
    text?: string;
    audioBase64?: string;
    mimeType?: string;
    route?: 'mac_mic' | 'phone_mic';
    petName?: string;
  }): Promise<{
    transcript: string;
    intent: VoiceIntentResult;
    sttProvider?: SttProviderKind;
    ttsSpoken: boolean;
  }> {
    const route = input.route ?? config.voice.preferredRoute;
    let transcript = (input.text ?? '').trim();
    let usedSttProvider: SttProviderKind | undefined;

    if (!transcript && input.audioBase64) {
      store.updateVoiceState({
        status: 'listening',
        route,
        silentSubtitleOnly: config.voice.silentSubtitleOnly,
        transcript: '正在转写语音…',
      });
      const stt = customSttProvider ?? createSttProvider(config.stt);
      const sttResult = await stt.transcribe({
        audioBuffer: Buffer.from(input.audioBase64, 'base64'),
        mimeType: input.mimeType,
      });
      transcript = sttResult.text;
      usedSttProvider = sttResult.provider;
    }

    store.updateVoiceState({
      status: 'thinking',
      route,
      silentSubtitleOnly: config.voice.silentSubtitleOnly,
      transcript,
    });

    const intent = await intentRouter.route({
      utterance: transcript,
      pendingDecisions: store.listPendingDecisions(),
      petName: input.petName,
    });

    // 若意图为低/中风险审批、拒绝或方案选择，直接完成决策闭环；高危已被 intentRouter 降级为 note
    if (
      intent.intent === 'decision' &&
      (intent.action === 'approve' || intent.action === 'deny' || intent.action === 'select')
    ) {
      const outcome =
        intent.action === 'approve'
          ? 'approved'
          : intent.action === 'deny'
            ? 'denied'
            : 'selected';
      store.resolveDecision({
        decisionId: intent.decisionId,
        outcome,
        selectedOptionId: intent.optionId,
        voiceNote: intent.note ?? transcript,
        resolvedFrom: route === 'mac_mic' ? 'mac' : 'mobile_app',
        resolvedAt: Date.now(),
      });
    }

    const ttsSpoken = ttsSpeaker.speakIfAllowed(intent.replyText);
    store.updateVoiceState(
      {
        status: ttsSpoken ? 'speaking' : 'idle',
        route,
        silentSubtitleOnly: config.voice.silentSubtitleOnly,
        transcript,
        replyText: intent.replyText,
      },
      intent,
    );

    return {
      transcript,
      intent,
      sttProvider: usedSttProvider,
      ttsSpoken,
    };
  }

  // ===== HTTP 路由注册 =====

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

  app.get('/v1/decisions/:id', async (request, reply) => {
    const { id } = request.params as { id: string };
    const result = store.getDecision(id);
    if (result.status === 'not_found') {
      return reply.code(404).send({ error: 'DECISION_NOT_FOUND' });
    }
    return result;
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

  // 兼容直接提交 DecisionResolution 或背屏 PocketPetContentProvider 透传的 { type: 'resolve_decision', resolution }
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

  app.get('/v1/voice/config', async () => {
    const stt = customSttProvider ?? createSttProvider(config.stt);
    const mlxReady =
      config.stt.provider === 'mlx_whisper'
        ? await stt.isAvailable()
        : await createSttProvider({ ...config.stt, provider: 'mlx_whisper' }).isAvailable();
    return {
      sttProvider: config.stt.provider,
      silentSubtitleOnly: config.voice.silentSubtitleOnly,
      ttsEnabled: config.voice.ttsEnabled,
      llmConfigured: Boolean(config.llm.apiKey),
      cloudSttConfigured: Boolean(config.stt.cloudApiKey),
      mlxWhisperAvailable: mlxReady,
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
      customSttProvider = undefined;
    }
    store.updateVoiceConfig(body);
    return {
      ok: true,
      voiceConfig: store.getStatePayload().voiceConfig,
    };
  });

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
      const outcome = await handleVoiceUtterance(body);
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

  // ===== WebSocket 升级与双向协议 =====

  app.server.on('upgrade', (req, socket, head) => {
    const urlPath = (req.url ?? '').split('?')[0];
    if (urlPath !== '/ws') {
      socket.destroy();
      return;
    }
    const remoteIp = req.socket.remoteAddress;
    if (!isRemoteIpAllowed(remoteIp, config.allowNonPrivateRemote)) {
      socket.write('HTTP/1.1 403 Forbidden\r\n\r\n');
      socket.destroy();
      return;
    }

    const headerToken = extractBearerFromHeader(req.headers.authorization);
    const preAuthenticated = verifyBearerToken(config.bearerToken, headerToken);

    wss.handleUpgrade(req, socket, head, (ws) => {
      attachWebSocketHandlers({
        ws,
        preAuthenticated,
        config,
        store,
        authenticatedSockets,
        handleVoiceUtterance,
      });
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
      await app.close();
    },
  };
}

function attachWebSocketHandlers(ctx: {
  ws: WebSocket;
  preAuthenticated: boolean;
  config: BridgeConfig;
  store: BridgeStore;
  authenticatedSockets: Set<WebSocket>;
  handleVoiceUtterance: (input: {
    text?: string;
    audioBase64?: string;
    mimeType?: string;
    route?: 'mac_mic' | 'phone_mic';
  }) => Promise<unknown>;
}): void {
  const { ws, config, store, authenticatedSockets } = ctx;
  let authed = ctx.preAuthenticated;

  const completeAuth = (): void => {
    authed = true;
    authenticatedSockets.add(ws);
    sendWs(ws, { type: 'auth.ok', bridgeId: config.bridgeId, serverTimeMs: Date.now() });
    sendWs(ws, { type: 'bridge.state', payload: store.getStatePayload() });
  };

  // 未携带 Authorization Header 时，限定 5 秒内完成首帧 auth 握手
  let authTimeout: NodeJS.Timeout | null = null;
  if (authed) {
    completeAuth();
  } else {
    authTimeout = setTimeout(() => {
      if (!authed) {
        sendWs(ws, { type: 'auth.error', message: '鉴权超时，请提供有效 Bearer Token。' });
        ws.close(4001, 'Auth timeout');
      }
    }, 5_000);
    authTimeout.unref?.();
  }

  ws.on('message', (raw) => {
    let msg: BridgeWsClientMessage;
    try {
      msg = JSON.parse(raw.toString('utf8')) as BridgeWsClientMessage;
    } catch {
      sendWs(ws, { type: 'error', code: 'INVALID_JSON', message: '无法解析 WebSocket JSON 消息。' });
      return;
    }

    if (!authed) {
      if (msg.type === 'auth' && verifyBearerToken(config.bearerToken, msg.token)) {
        if (authTimeout) clearTimeout(authTimeout);
        completeAuth();
      } else {
        sendWs(ws, { type: 'auth.error', message: 'Bearer Token 校验失败。' });
        ws.close(4003, 'Unauthorized');
      }
      return;
    }

    switch (msg.type) {
      case 'ping':
        sendWs(ws, { type: 'pong', serverTimeMs: Date.now() });
        break;
      case 'request_state':
        sendWs(ws, { type: 'bridge.state', payload: store.getStatePayload() });
        break;
      case 'resolve_decision': {
        const resolution = normalizeResolutionPayload(msg);
        if (!resolution) {
          sendWs(ws, { type: 'error', code: 'INVALID_RESOLUTION', message: '决策回执格式无效。' });
          return;
        }
        const res = store.resolveDecision(resolution);
        if (!res.ok) {
          sendWs(ws, { type: 'error', code: res.code, message: res.message });
        }
        break;
      }
      case 'voice.utterance':
        void ctx
          .handleVoiceUtterance({
            text: msg.text,
            audioBase64: msg.audioBase64,
            mimeType: msg.mimeType,
            route: msg.route,
          })
          .catch((err) => {
            sendWs(ws, {
              type: 'error',
              code: 'VOICE_FAILED',
              message: err instanceof Error ? err.message : '语音处理失败',
            });
          });
        break;
    }
  });

  ws.on('close', () => {
    if (authTimeout) clearTimeout(authTimeout);
    authenticatedSockets.delete(ws);
  });
}

function sendWs(ws: WebSocket, event: BridgeWsServerEvent): void {
  if (ws.readyState === ws.OPEN) {
    ws.send(JSON.stringify(event));
  }
}

function broadcastToSockets(sockets: Set<WebSocket>, event: BridgeWsServerEvent): void {
  const encoded = JSON.stringify(event);
  for (const ws of sockets) {
    if (ws.readyState === ws.OPEN) {
      ws.send(encoded);
    }
  }
}
