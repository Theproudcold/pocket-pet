import path from 'node:path';
import type { FastifyReply, FastifyRequest } from 'fastify';
import {
  buildPairingInfo,
  renderPairingQrMatrix,
  renderPairingQrSvg,
  rotateBridgeBearerToken,
} from '../config.js';
import { renderConnectorConsoleHtml } from '../console/consoleHtml.js';
import {
  buildBridgeSupportBundle,
  formatBridgeSupportSummary,
  parseBridgeLogLevel,
  sanitizeLogText,
} from '../logger.js';
import { getMicInstallHint, resolveDesktopPlatform } from '../platform.js';
import { getDesktopServiceStatus } from '../serviceManager.js';
import { detectExtendedAgentIntegrations } from '../setup.js';
import {
  BRIDGE_APP_VERSION,
  GITHUB_RELEASES_URL,
  checkBridgeUpdate,
} from '../updateCheck.js';
import type { BridgeRouteContext } from './context.js';

/** 注册 Web 控制中心、配对认证、运行态诊断、跨端宠物快照与脱敏日志路由 */
export function registerSystemRoutes(ctx: BridgeRouteContext): void {
  const {
    app,
    config,
    store,
    authenticatedSockets,
    startedAtMs,
    homeDir,
    platform,
    env,
    serviceRunner,
    t3SyncActive,
    persistConfigToDisk,
    resolveBoundPort,
    buildVoiceRuntimeView,
    updateFetch,
  } = ctx;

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
      checkRuntime: Boolean(serviceRunner) || !process.env.VITEST,
      runner: serviceRunner,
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
    return checkBridgeUpdate({ fetchImpl: updateFetch });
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
}
