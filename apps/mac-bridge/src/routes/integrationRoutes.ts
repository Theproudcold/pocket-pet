import path from 'node:path';
import { discoverAiProviders } from '../aiDiscovery.js';
import {
  buildPairingInfo,
  isLlmConfigReady,
  renderPairingQrMatrix,
} from '../config.js';
import {
  getDesktopServiceStatus,
  installDesktopService,
  uninstallDesktopService,
} from '../serviceManager.js';
import {
  applyAgentIntegration,
  listAgentIntegrationDescriptors,
  type AgentIntegrationTarget,
} from '../setup.js';
import type { BridgeRouteContext } from './context.js';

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

/** 注册 AI 工具生态接入、一站式开箱配置与系统开机常驻守护路由 */
export function registerIntegrationRoutes(ctx: BridgeRouteContext): void {
  const {
    app,
    config,
    store,
    homeDir,
    bridgeRootDir,
    platform,
    env,
    serviceRunner,
    t3SyncActive,
    resolveBoundPort,
    aiDiscoverFetch,
    aiTestFetch,
  } = ctx;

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
      checkRuntime: Boolean(serviceRunner) || !process.env.VITEST,
      runner: serviceRunner,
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
        runner: serviceRunner,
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
      fetchImpl: aiDiscoverFetch ?? aiTestFetch,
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
      runner: serviceRunner,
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
      runner: serviceRunner,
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
      runner: serviceRunner,
    });
    store.appendLog('info', 'service', `移除开机常驻服务（${result.status.manager}）`);
    return result;
  });
}
