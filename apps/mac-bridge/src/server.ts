import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import Fastify, { type FastifyInstance, type FastifyReply, type FastifyRequest } from 'fastify';
import { WebSocketServer, type WebSocket } from 'ws';
import { discoverAiProviders } from './aiDiscovery.js';
import { extractBearerFromHeader, isRemoteIpAllowed, verifyBearerToken } from './auth.js';
import {
  buildPairingInfo,
  isLlmConfigReady,
  isLoopbackBaseUrl,
  isLoopbackIp,
  renderPairingQrMatrix,
  renderPairingQrSvg,
  rotateBridgeBearerToken,
} from './config.js';
import { renderConnectorConsoleHtml } from './console/consoleHtml.js';
import { handleClaudeCodeHook, type ClaudeCodeHookEvent } from './adapters/claudeCodeHook.js';
import { handleAgentNotifyHook } from './adapters/agentNotifyHook.js';
import { isT3AcpMcpAvailable } from './adapters/t3CodeAdapter.js';
import {
  buildBridgeSupportBundle,
  formatBridgeSupportSummary,
  parseBridgeLogLevel,
  sanitizeLogText,
} from './logger.js';
import { getMicInstallHint, resolveDesktopPlatform } from './platform.js';
import {
  getDesktopServiceStatus,
  installDesktopService,
  uninstallDesktopService,
  type ServiceCommandRunner,
} from './serviceManager.js';
import {
  applyAgentIntegration,
  detectExtendedAgentIntegrations,
  listAgentIntegrationDescriptors,
  type AgentIntegrationTarget,
} from './setup.js';
import { BridgeStore, normalizeResolutionPayload } from './store.js';
import type {
  AgentStatusReportInput,
  BridgeConfig,
  CreateApprovalRuleInput,
  CreateDecisionInput,
  SttProviderKind,
  UpdateApprovalRuleInput,
} from './types.js';
import type { VoiceIntentRouter } from './voice/intentRouter.js';
import type { MacMicRecorder } from './voice/micRecorder.js';
import { VoicePipeline } from './voice/pipeline.js';
import type { SttProvider } from './voice/sttProvider.js';
import type { MacTtsSpeaker } from './voice/ttsProvider.js';
import {
  BRIDGE_APP_VERSION,
  GITHUB_RELEASES_URL,
  checkBridgeUpdate,
} from './updateCheck.js';
import {
  broadcastToSockets,
  handleWebSocketUpgrade,
  isPrivateOrigin,
} from './ws/gateway.js';

const DEFAULT_BRIDGE_ROOT_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

const VALID_INTEGRATION_TARGETS = new Set<AgentIntegrationTarget | 'detected' | 'all'>([
  'claude',
  'codex',
  'cursor',
  'windsurf',
  'opencode',
  'antigravity',
  'deepseek_harness',
  'detected',
  'all',
]);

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

  const buildVoiceRuntimeView = async () => {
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
      cloudSttConfigured: Boolean(config.stt.cloudApiKey),
      mlxWhisperAvailable: probe.mlxWhisperAvailable,
    };
  };

  // ===== 内置方向 A Web 控制中心 =====

  const serveConsole = async (_request: FastifyRequest, reply: FastifyReply) => {
    reply
      .code(200)
      .header('Content-Type', 'text/html; charset=utf-8')
      .header('Cache-Control', 'no-store')
      .send(renderConnectorConsoleHtml({ bridgeId: config.bridgeId }));
  };
  app.get('/', serveConsole);
  app.get('/console', serveConsole);

  /** 仅限本机回环（127.0.0.1 / ::1）调用的控制台会话引导接口，绝不暴露给局域网其他主机 */
  app.get('/v1/local-session', async () => {
    const { payload, pairingUri } = buildPairingInfo(config, resolveBoundPort());
    return {
      ok: true,
      bridgeId: config.bridgeId,
      token: config.bearerToken,
      pairingUri,
      lanUrl: payload.lanUrl,
      ...(payload.tailscaleUrl ? { tailscaleUrl: payload.tailscaleUrl } : {}),
    };
  });

  // ===== 系统与配对路由 =====

  app.get('/health', async () => ({
    ok: true,
    service: 'pocket-pet-mac-bridge',
    bridgeId: config.bridgeId,
    platform: resolveDesktopPlatform(platform),
    serverTimeMs: Date.now(),
  }));

  app.get('/v1/state', async () => store.getStatePayload());

  app.get('/v1/pairing', async () => {
    const info = buildPairingInfo(config, resolveBoundPort());
    return {
      ...info,
      qrMatrix: renderPairingQrMatrix(info.pairingUri),
    };
  });

  /** 返回高清矢量 SVG 配对二维码（需鉴权） */
  app.get('/v1/pairing/qr.svg', async (_request, reply) => {
    const { pairingUri } = buildPairingInfo(config, resolveBoundPort());
    const svg = await renderPairingQrSvg(pairingUri);
    return reply
      .code(200)
      .header('Content-Type', 'image/svg+xml; charset=utf-8')
      .header('Cache-Control', 'no-store')
      .send(svg);
  });

  /** 轮换 Bearer Token：立即吊销旧凭据并断开旧 WS 连接，返回新配对信息 */
  app.post('/v1/pairing/rotate', async () => {
    rotateBridgeBearerToken(config, { persistToDisk: persistConfigToDisk });
    for (const ws of authenticatedSockets) {
      ws.close(4008, 'Token rotated');
    }
    authenticatedSockets.clear();
    store.appendLog('warn', 'security', 'Bearer Token 已轮换，所有旧设备会话已强制断开');
    return {
      ok: true,
      ...buildPairingInfo(config, resolveBoundPort()),
    };
  });

  const buildDiagnosticsPayload = async () => {
    const voice = await buildVoiceRuntimeView();
    const serviceStatus = getDesktopServiceStatus({
      platform,
      homeDir,
      checkRuntime: Boolean(options.serviceRunner) || !process.env.VITEST,
      runner: options.serviceRunner,
    });
    const petSnapshot = store.getPetSnapshot();
    const logFilePath = store.getLogFilePath();
    return {
      bridgeId: config.bridgeId,
      version: BRIDGE_APP_VERSION,
      githubReleasesUrl: GITHUB_RELEASES_URL,
      platform: resolveDesktopPlatform(platform),
      serverTimeMs: Date.now(),
      uptimeSec: Math.max(0, Math.floor((Date.now() - startedAtMs) / 1000)),
      connectedClients: authenticatedSockets.size,
      activeAgentCount: store.listActiveAgents().length,
      pendingDecisionCount: store.listPendingDecisions().length,
      recentResolutionCount: store.listRecentResolutions().length,
      approvalRuleCount: store.listApprovalRules().length,
      logLevel: store.getLogLevel(),
      sessionId: store.getSessionId(),
      ...(logFilePath ? { logFilePath: sanitizeLogText(logFilePath) } : {}),
      agentIntegrations: detectExtendedAgentIntegrations(homeDir, {
        platform,
        env,
        t3SyncActive,
      }),
      serviceStatus,
      hasPetSnapshot: Boolean(petSnapshot),
      petSnapshotRevision: petSnapshot?.revision ?? 0,
      micInstallHint: getMicInstallHint(platform),
      ...voice,
    };
  };

  /** 运行态可观测诊断接口（严禁返回任何 Bearer Token / API Key 等敏感凭据） */
  app.get('/v1/diagnostics', async () => buildDiagnosticsPayload());

  /** 检查 GitHub Releases 最新版本（不下载或执行远端二进制，仅返回官方发布页对比结果） */
  app.get('/v1/update-check', async () => {
    return checkBridgeUpdate({ fetchImpl: options.updateFetch });
  });

  // ===== 跨端宠物快照同步路由 =====

  app.get('/v1/pet/snapshot', async (_request, reply) => {
    const current = store.getPetSnapshot();
    if (!current) {
      return reply.code(404).send({
        error: 'PET_SNAPSHOT_NOT_FOUND',
        message: '尚未收到任何终端同步的宠物快照。',
      });
    }
    return { ok: true, record: current };
  });

  app.put('/v1/pet/snapshot', async (request, reply) => {
    const body = (request.body ?? {}) as {
      snapshot?: unknown;
      source?: string;
      deviceId?: string;
      force?: boolean;
    };
    const result = store.syncPetSnapshot(body.snapshot, {
      source: body.source,
      deviceId: body.deviceId,
      force: body.force,
    });
    if (!result.ok) {
      return reply.code(400).send({
        error: 'INVALID_PET_SNAPSHOT',
        message: result.message,
      });
    }
    return {
      ok: true,
      accepted: result.accepted,
      merged: Boolean(result.merged),
      record: result.record,
    };
  });

  // ===== AI 工具生态接入管理与开机常驻守护路由 =====

  app.get('/v1/integrations', async () => ({
    integrations: listAgentIntegrationDescriptors({
      homeDir,
      bridgeRootDir,
      config,
      platform,
      env,
      t3SyncActive,
    }),
  }));

  app.post('/v1/integrations/apply', async (request, reply) => {
    const body = (request.body ?? {}) as { target?: string };
    const target = body.target as AgentIntegrationTarget | 'detected' | 'all' | undefined;
    if (!target || !VALID_INTEGRATION_TARGETS.has(target)) {
      return reply.code(400).send({
        error: 'INVALID_INTEGRATION_TARGET',
        message:
          'target 必须为 claude / codex / cursor / windsurf / opencode / antigravity / deepseek_harness / detected / all 之一。',
      });
    }
    try {
      const applied = applyAgentIntegration({
        target,
        homeDir,
        bridgeRootDir,
        config,
        platform,
        env,
      });
      store.appendLog(
        'info',
        'setup',
        applied.length > 0
          ? `已安全合并 AI 工具配置：${applied.map((item) => item.target).join(', ')}`
          : '本机未检测到待自动合并的已安装 AI 工具',
      );
      return {
        ok: true,
        applied,
        integrations: listAgentIntegrationDescriptors({
          homeDir,
          bridgeRootDir,
          config,
          platform,
          env,
          t3SyncActive,
        }),
      };
    } catch (error) {
      store.appendLog('warn', 'setup', '写入 AI 工具配置失败', {
        target,
        error: error instanceof Error ? error.message : String(error),
      });
      return reply.code(400).send({
        error: 'INTEGRATION_APPLY_FAILED',
        message: error instanceof Error ? error.message : '写入 AI 工具配置失败',
      });
    }
  });

  /** 一站式开箱初始化：仅接入本机已安装 AI 工具 + 可选开启开机自启 + 可选自动选用本机免 Key AI 模型 */
  app.post('/v1/quickstart', async (request) => {
    const body = (request.body && typeof request.body === 'object' ? request.body : {}) as {
      applyDetectedIntegrations?: boolean;
      installService?: boolean;
      autoSelectLocalAi?: boolean;
    };
    const steps: string[] = [];

    let applied: ReturnType<typeof applyAgentIntegration> = [];
    if (body.applyDetectedIntegrations !== false) {
      applied = applyAgentIntegration({
        target: 'detected',
        homeDir,
        bridgeRootDir,
        config,
        platform,
        env,
      });
      if (applied.length > 0) {
        steps.push(`已安全接入本机 ${applied.length} 个 AI 工具（${applied.map((a) => a.target).join(' / ')}）`);
        store.appendLog('info', 'quickstart', steps[steps.length - 1]!);
      } else {
        steps.push('未检测到本机已安装的可自动合并 AI 工具（随时可按需单独接入）');
      }
    }

    let serviceStatus = getDesktopServiceStatus({
      platform,
      homeDir,
      checkRuntime: Boolean(options.serviceRunner) || !process.env.VITEST,
      runner: options.serviceRunner,
    });
    if (body.installService === true && !serviceStatus.installed) {
      const cliScriptPath = path.resolve(bridgeRootDir, 'dist/cli.js');
      const serviceRes = installDesktopService({
        platform,
        homeDir,
        cliScriptPath,
        workingDirectory: bridgeRootDir,
        configFilePath: config.configFilePath,
        loadNow: true,
        runner: options.serviceRunner,
      });
      serviceStatus = serviceRes.status;
      steps.push(
        serviceRes.ok
          ? `已启用开机静默自启（${serviceStatus.manager}）`
          : `开机自启配置已写入（${serviceRes.message ?? serviceStatus.manager}）`,
      );
      store.appendLog('info', 'quickstart', steps[steps.length - 1]!);
    }

    let aiAutoConfigured = false;
    const discovery = await discoverAiProviders({
      config,
      env,
      fetchImpl: options.aiDiscoverFetch ?? options.aiTestFetch,
    });
    if (body.autoSelectLocalAi !== false && !isLlmConfigReady(config.llm)) {
      const localMatch = discovery.providers.find(
        (p) => p.source === 'local_service' && p.models.length > 0,
      );
      if (localMatch) {
        const updateRes = store.updateAiConfig({
          baseUrl: localMatch.baseUrl,
          model: localMatch.recommendedModel,
        });
        if (updateRes.ok) {
          aiAutoConfigured = true;
          steps.push(`已自动启用本机免 Key 模型：${localMatch.label} (${localMatch.recommendedModel})`);
          store.appendLog('info', 'quickstart', steps[steps.length - 1]!);
        }
      }
    }

    const pairingInfo = buildPairingInfo(config, resolveBoundPort());
    return {
      ok: true,
      steps,
      applied,
      aiAutoConfigured,
      integrations: listAgentIntegrationDescriptors({
        homeDir,
        bridgeRootDir,
        config,
        platform,
        env,
        t3SyncActive,
      }),
      serviceStatus,
      aiConfig: store.getAiConfigSummary(),
      aiDiscovery: discovery,
      pairing: {
        ...pairingInfo,
        qrMatrix: renderPairingQrMatrix(pairingInfo.pairingUri),
      },
    };
  });

  app.get('/v1/service/status', async () => ({
    serviceStatus: getDesktopServiceStatus({
      platform,
      homeDir,
      checkRuntime: true,
      runner: options.serviceRunner,
    }),
  }));

  app.post('/v1/service/install', async (request) => {
    const body = (request.body && typeof request.body === 'object' ? request.body : {}) as {
      loadNow?: boolean;
    };
    const cliScriptPath = path.resolve(bridgeRootDir, 'dist/cli.js');
    const result = installDesktopService({
      platform,
      homeDir,
      cliScriptPath,
      workingDirectory: bridgeRootDir,
      configFilePath: config.configFilePath,
      loadNow: body.loadNow ?? true,
      runner: options.serviceRunner,
    });
    store.appendLog(
      result.ok ? 'info' : 'warn',
      'service',
      `安装开机常驻服务（${result.status.manager}）：${result.ok ? '成功' : result.message ?? '已写入配置'}`,
    );
    return result;
  });

  app.post('/v1/service/uninstall', async (request) => {
    const body = (request.body && typeof request.body === 'object' ? request.body : {}) as {
      unloadNow?: boolean;
    };
    const result = uninstallDesktopService({
      platform,
      homeDir,
      unloadNow: body.unloadNow ?? true,
      runner: options.serviceRunner,
    });
    store.appendLog('info', 'service', `移除开机常驻服务（${result.status.manager}）`);
    return result;
  });

  // ===== 脱敏运行日志与排查包导出路由 =====

  app.get('/v1/logs', async (request) => {
    const query = request.query as {
      limit?: string;
      level?: string;
      category?: string;
      search?: string;
      persisted?: string;
    };
    const limit = query.limit ? Number.parseInt(query.limit, 10) : 60;
    const level = query.level ? parseBridgeLogLevel(query.level, 'info') : undefined;
    const includePersisted = query.persisted !== 'false';
    return {
      logs: store.listLogs({
        limit: Number.isFinite(limit) ? limit : 60,
        ...(level && ['debug', 'info', 'warn', 'error'].includes(query.level!.trim().toLowerCase())
          ? { level }
          : {}),
        ...(query.category?.trim() ? { category: query.category.trim() } : {}),
        ...(query.search?.trim() ? { search: query.search.trim() } : {}),
        includePersisted,
      }),
      logLevel: store.getLogLevel(),
      sessionId: store.getSessionId(),
    };
  });

  app.patch('/v1/logs/level', async (request, reply) => {
    const body = (request.body && typeof request.body === 'object' ? request.body : {}) as {
      level?: unknown;
    };
    const raw = typeof body.level === 'string' ? body.level.trim().toLowerCase() : '';
    if (raw !== 'debug' && raw !== 'info' && raw !== 'warn' && raw !== 'error') {
      return reply.code(400).send({
        error: 'INVALID_LOG_LEVEL',
        message: 'level 必须为 debug / info / warn / error 之一。',
      });
    }
    store.setLogLevel(raw);
    return {
      ok: true,
      logLevel: store.getLogLevel(),
    };
  });

  app.get('/v1/logs/export', async (request, reply) => {
    const query = request.query as { format?: string };
    const diagnostics = await buildDiagnosticsPayload();
    const logs = store.listLogs({ limit: 300, includePersisted: true });
    const bundle = buildBridgeSupportBundle({
      config,
      version: BRIDGE_APP_VERSION,
      sessionId: store.getSessionId(),
      logLevel: store.getLogLevel(),
      diagnostics,
      logs,
      logDir: store.getLogFilePath()
        ? path.dirname(store.getLogFilePath()!)
        : path.join(path.dirname(config.configFilePath), 'logs'),
    });
    if (query.format === 'text') {
      return reply
        .code(200)
        .header('Content-Type', 'text/plain; charset=utf-8')
        .header('Cache-Control', 'no-store')
        .send(formatBridgeSupportSummary(bundle));
    }
    return reply
      .code(200)
      .header('Content-Type', 'application/json; charset=utf-8')
      .header('Cache-Control', 'no-store')
      .header('Content-Disposition', 'attachment; filename="pocket-pet-bridge-diagnostics.json"')
      .send(bundle);
  });

  app.delete('/v1/logs', async () => {
    await store.clearLogsAsync();
    return { ok: true };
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

  // ===== AI 大模型（OpenAI 兼容接口）配置、本地自动发现与连通自检路由 =====

  app.get('/v1/ai/discover', async () => {
    const discovery = await discoverAiProviders({
      config,
      env,
      fetchImpl: options.aiDiscoverFetch ?? options.aiTestFetch,
    });
    return {
      ok: true,
      ...discovery,
    };
  });

  app.get('/v1/ai/config', async () => ({
    ok: true,
    aiConfig: store.getAiConfigSummary(),
  }));

  app.patch('/v1/ai/config', async (request, reply) => {
    const body = (request.body && typeof request.body === 'object' ? request.body : {}) as {
      baseUrl?: string;
      model?: string;
      apiKey?: string;
      clearApiKey?: boolean;
    };
    const res = store.updateAiConfig(body);
    if (!res.ok) {
      return reply.code(400).send({
        error: 'INVALID_AI_CONFIG',
        message: res.message,
      });
    }
    return {
      ok: true,
      aiConfig: res.summary,
    };
  });

  app.post('/v1/ai/test', async (request, reply) => {
    const body = (request.body && typeof request.body === 'object' ? request.body : {}) as {
      baseUrl?: string;
      model?: string;
      apiKey?: string;
    };
    const baseUrl = (body.baseUrl?.trim() || config.llm.baseUrl).replace(/\/+$/, '');
    const model = body.model?.trim() || config.llm.model;
    const apiKey = body.apiKey?.trim() || config.llm.apiKey?.trim() || '';

    try {
      const parsed = new URL(baseUrl);
      if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
        return reply.code(400).send({
          ok: false,
          message: '接口地址仅支持 http:// 或 https:// 协议。',
        });
      }
    } catch {
      return reply.code(400).send({
        ok: false,
        message: '接口地址格式无效，请检查 Base URL。',
      });
    }

    if (!apiKey && !isLoopbackBaseUrl(baseUrl)) {
      return reply.code(400).send({
        ok: false,
        message: '远程 AI 接口需要提供 API Key（本机 Ollama/LM Studio 可留空）。',
      });
    }

    const fetchImpl = options.aiTestFetch ?? fetch;
    const startedAt = Date.now();
    try {
      const headers: Record<string, string> = {
        'Content-Type': 'application/json',
      };
      if (apiKey) {
        headers.Authorization = `Bearer ${apiKey}`;
      }
      const upstream = await fetchImpl(`${baseUrl}/chat/completions`, {
        method: 'POST',
        headers,
        body: JSON.stringify({
          model,
          max_tokens: 16,
          temperature: 0,
          messages: [
            { role: 'system', content: '你是 Pocket Pet 连通性测试助手，请用简短中文回复“已连通”。' },
            { role: 'user', content: 'ping' },
          ],
        }),
        signal: AbortSignal.timeout(10_000),
      });
      const latencyMs = Math.max(1, Date.now() - startedAt);
      if (!upstream.ok) {
        const statusMsg =
          upstream.status === 401
            ? 'API Key 无效或未授权 (401)'
            : upstream.status === 404
              ? `未找到模型或接口路径 (404)，请检查 Base URL 与模型名「${model}」`
              : `上游 AI 服务返回状态码 ${upstream.status}`;
        store.appendLog('warn', 'ai', `AI 连通性测试失败：${statusMsg}`, {
          model,
          statusCode: upstream.status,
          latencyMs,
        });
        return reply.code(200).send({
          ok: false,
          latencyMs,
          model,
          message: statusMsg,
        });
      }
      const data = (await upstream.json().catch(() => ({}))) as {
        choices?: Array<{ message?: { content?: string } }>;
      };
      const preview = (data.choices?.[0]?.message?.content ?? '').trim().slice(0, 40);
      return {
        ok: true,
        latencyMs,
        model,
        replyPreview: preview || '已连通',
        message: `已连通 ${model}（${latencyMs}ms）`,
      };
    } catch (error) {
      const latencyMs = Math.max(1, Date.now() - startedAt);
      const rawMsg = error instanceof Error ? error.message : '网络请求失败';
      const friendly = rawMsg.toLowerCase().includes('abort')
        ? '连接 AI 服务超时（10s），请检查网络或代理设置'
        : `无法连接 AI 服务：${rawMsg}`;
      store.appendLog('warn', 'ai', 'AI 连通性测试异常', {
        model,
        latencyMs,
        error: rawMsg,
      });
      return reply.code(200).send({
        ok: false,
        latencyMs,
        model,
        message: friendly,
      });
    }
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
    store.appendLog(
      'info',
      'voice',
      `更新语音配置（STT=${config.stt.provider}，静音仅字幕=${config.voice.silentSubtitleOnly}）`,
    );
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
      store.appendLog('error', 'voice', '处理语音指令失败', {
        route: body.route ?? config.voice.preferredRoute,
        error: error instanceof Error ? error.message : String(error),
      });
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
      store.appendLog('error', 'voice', '桌面麦克风采音失败', {
        durationSec: body.durationSec,
        error: error instanceof Error ? error.message : String(error),
      });
      store.updateVoiceState({
        status: 'idle',
        route: 'mac_mic',
        replyText: error instanceof Error ? error.message : '桌面麦克风采音失败',
      });
      return reply.code(502).send({
        error: 'MAC_MIC_CAPTURE_FAILED',
        message: error instanceof Error ? error.message : '桌面麦克风采音失败',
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
