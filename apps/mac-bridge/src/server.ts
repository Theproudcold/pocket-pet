import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import Fastify, { type FastifyInstance, type FastifyReply, type FastifyRequest } from 'fastify';
import { WebSocketServer, type WebSocket } from 'ws';
import { extractBearerFromHeader, isRemoteIpAllowed, verifyBearerToken } from './auth.js';
import { buildPairingInfo, isCloudSttConfigReady, isLlmConfigReady, isLoopbackIp } from './config.js';
import { isT3AcpMcpAvailable } from './adapters/t3CodeAdapter.js';
import { sanitizeLogText } from './logger.js';
import type { ServiceCommandRunner } from './serviceManager.js';
import { registerAiVoiceRoutes } from './routes/aiVoiceRoutes.js';
import type { BridgeRouteContext, VoiceRuntimeView } from './routes/context.js';
import { registerDecisionRoutes } from './routes/decisionRoutes.js';
import { registerIntegrationRoutes } from './routes/integrationRoutes.js';
import { registerSystemRoutes } from './routes/systemRoutes.js';
import { BridgeStore } from './store.js';
import type { BridgeConfig } from './types.js';
import type { VoiceIntentRouter } from './voice/intentRouter.js';
import type { MacMicRecorder } from './voice/micRecorder.js';
import { VoicePipeline } from './voice/pipeline.js';
import type { SttProvider } from './voice/sttProvider.js';
import type { MacTtsSpeaker } from './voice/ttsProvider.js';
import { broadcastToSockets, handleWebSocketUpgrade, isPrivateOrigin } from './ws/gateway.js';

const DEFAULT_BRIDGE_ROOT_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

export interface CreateBridgeServerOptions {
  config: BridgeConfig;
  store?: BridgeStore;
  sttProvider?: SttProvider;
  intentRouter?: VoiceIntentRouter;
  ttsSpeaker?: MacTtsSpeaker;
  micRecorder?: MacMicRecorder;
  persistConfigToDisk?: boolean;
  /** 可选覆盖宿主目录与平台（供单测隔离宿主机真实配置与守护服务） */
  homeDir?: string;
  bridgeRootDir?: string;
  platform?: NodeJS.Platform;
  env?: NodeJS.ProcessEnv;
  serviceRunner?: ServiceCommandRunner;
  t3SyncActive?: boolean;
  allowLocalSessionBootstrap?: boolean;
  /** 可选自定义 fetch（供单测拦截 POST /v1/ai/test 与 GET /v1/ai/discover，不发出真实外网请求） */
  aiTestFetch?: typeof fetch;
  aiDiscoverFetch?: typeof fetch;
  /** 可选自定义 fetch（供单测拦截 POST /v1/stt/test） */
  sttTestFetch?: typeof fetch;
  /** 可选自定义 fetch（供单测拦截 GET /v1/update-check） */
  updateFetch?: typeof fetch;
}

export interface BridgeServerHandle {
  app: FastifyInstance;
  store: BridgeStore;
  wss: WebSocketServer;
  start(): Promise<{ host: string; port: number; pairingUri: string; consoleUrl: string }>;
  stop(): Promise<void>;
}

/** 构造桌面协同连接器 HTTP + WebSocket + 内置方向 A Web 控制中心实例 */
export function createBridgeServer(options: CreateBridgeServerOptions): BridgeServerHandle {
  const { config } = options;
  const persistConfigToDisk = options.persistConfigToDisk ?? false;
  const homeDir = options.homeDir ?? os.homedir();
  const bridgeRootDir = options.bridgeRootDir ?? DEFAULT_BRIDGE_ROOT_DIR;
  const platform = options.platform ?? process.platform;
  const env = options.env ?? process.env;
  const t3SyncActive =
    options.t3SyncActive ??
    (isT3AcpMcpAvailable() && process.env.POCKET_PET_DISABLE_T3_SYNC !== 'true');
  const allowLocalSessionBootstrap =
    options.allowLocalSessionBootstrap ??
    process.env.POCKET_PET_DISABLE_LOCAL_CONSOLE_AUTH !== 'true';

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

  const resolveBoundPort = (): number => {
    const address = app.server.address();
    return typeof address === 'object' && address ? address.port : config.port;
  };

  // 全局私网与 Bearer Token 鉴权钩子（/health、/、/console 返回不含密钥的静态界面；/v1/local-session 严格仅限本机回环）
  app.addHook('onRequest', async (request: FastifyRequest, reply: FastifyReply) => {
    if (!isRemoteIpAllowed(request.ip, config.allowNonPrivateRemote)) {
      return reply.code(403).send({
        error: 'PRIVATE_NETWORK_ONLY',
        message: '桌面连接器仅允许局域网或 Tailscale 私网访问。',
      });
    }
    const origin = request.headers.origin;
    if (origin && isPrivateOrigin(origin)) {
      reply.header('Access-Control-Allow-Origin', origin);
      reply.header('Vary', 'Origin');
      reply.header('Access-Control-Allow-Headers', 'Authorization, Content-Type');
      reply.header('Access-Control-Allow-Methods', 'GET, POST, PUT, PATCH, DELETE, OPTIONS');
    }
    if (request.method === 'OPTIONS') {
      return reply.code(204).send();
    }

    const reqPath = (request.url ?? '').split('?')[0];
    if (reqPath === '/health' || reqPath === '/' || reqPath === '/console') {
      return;
    }
    if (reqPath === '/v1/local-session') {
      if (!allowLocalSessionBootstrap || !isLoopbackIp(request.ip)) {
        return reply.code(403).send({
          error: 'LOOPBACK_ONLY',
          message: '本机控制台免密会话仅允许 127.0.0.1 / ::1 访问。',
        });
      }
      return;
    }

    const token = extractBearerFromHeader(request.headers.authorization);
    if (!verifyBearerToken(config.bearerToken, token)) {
      return reply.code(401).send({
        error: 'UNAUTHORIZED',
        message: '缺少或无效的 Bearer Token。',
      });
    }
  });

  // HTTP 异常与慢/调试请求日志钩子（严格跳过 /v1/logs 与 /v1/logs/export 的 2xx 查询防自激循环）
  app.addHook('onResponse', async (request: FastifyRequest, reply: FastifyReply) => {
    const reqPath = (request.url ?? '').split('?')[0] ?? '/';
    const statusCode = reply.statusCode;
    if ((reqPath === '/v1/logs' || reqPath === '/v1/logs/export') && statusCode < 400) {
      return;
    }
    const latencyMs = Math.max(0, Math.round(reply.elapsedTime));
    if (statusCode >= 500) {
      store.appendLog('error', 'http', `${request.method} ${reqPath} -> ${statusCode} (${latencyMs}ms)`, {
        method: request.method,
        path: reqPath,
        statusCode,
        latencyMs,
        ip: request.ip,
      });
    } else if (statusCode >= 400) {
      if (reqPath === '/favicon.ico' && statusCode === 404) return;
      store.appendLog('warn', 'http', `${request.method} ${reqPath} -> ${statusCode} (${latencyMs}ms)`, {
        method: request.method,
        path: reqPath,
        statusCode,
        latencyMs,
        ip: request.ip,
      });
    } else if (store.getLogLevel() === 'debug' && reqPath !== '/health') {
      store.appendLog('debug', 'http', `${request.method} ${reqPath} -> ${statusCode} (${latencyMs}ms)`, {
        method: request.method,
        path: reqPath,
        statusCode,
        latencyMs,
      });
    }
  });

  app.setErrorHandler((err, request, reply) => {
    const reqPath = (request.url ?? '').split('?')[0] ?? '/';
    const statusCode =
      typeof (err as { statusCode?: number }).statusCode === 'number' &&
      (err as { statusCode: number }).statusCode >= 400
        ? (err as { statusCode: number }).statusCode
        : 500;
    store.appendLog('error', 'http', `未捕获路由异常：${request.method} ${reqPath}`, {
      method: request.method,
      path: reqPath,
      statusCode,
      error: err,
    });
    if (!reply.sent) {
      return reply.code(statusCode).send({
        error: 'INTERNAL_SERVER_ERROR',
        message: sanitizeLogText(err instanceof Error ? err.message : '服务内部错误'),
      });
    }
  });

  const buildVoiceRuntimeView = async (): Promise<VoiceRuntimeView> => {
    const probe = await voicePipeline.probeCapabilities();
    return {
      recorderBackend: probe.recorderBackend,
      canCaptureMacMic: probe.canCaptureMacMic,
      sttProvider: config.stt.provider,
      silentSubtitleOnly: config.voice.silentSubtitleOnly,
      ttsEnabled: config.voice.ttsEnabled,
      llmConfigured: isLlmConfigReady(config.llm),
      llmBaseUrl: config.llm.baseUrl,
      llmModel: config.llm.model,
      cloudSttConfigured: isCloudSttConfigReady(config.stt),
      cloudBaseUrl: config.stt.cloudBaseUrl,
      cloudModel: config.stt.cloudModel,
      language: config.stt.language,
      mlxWhisperAvailable: probe.mlxWhisperAvailable,
    };
  };

  const routeContext: BridgeRouteContext = {
    app,
    config,
    store,
    voicePipeline,
    authenticatedSockets,
    startedAtMs,
    homeDir,
    bridgeRootDir,
    platform,
    env,
    serviceRunner: options.serviceRunner,
    t3SyncActive,
    persistConfigToDisk,
    resolveBoundPort,
    buildVoiceRuntimeView,
    aiTestFetch: options.aiTestFetch,
    aiDiscoverFetch: options.aiDiscoverFetch,
    sttTestFetch: options.sttTestFetch,
    updateFetch: options.updateFetch,
  };

  registerSystemRoutes(routeContext);
  registerIntegrationRoutes(routeContext);
  registerDecisionRoutes(routeContext);
  registerAiVoiceRoutes(routeContext);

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
      const port = resolveBoundPort();
      const { pairingUri } = buildPairingInfo(config, port);
      const consoleUrl = `http://127.0.0.1:${port}/console`;
      return { host: config.host, port, pairingUri, consoleUrl };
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
