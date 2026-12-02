#!/usr/bin/env node
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  isT3AcpMcpAvailable,
  T3CodeBridgeAdapter,
} from './adapters/t3CodeAdapter.js';
import { discoverAiProviders } from './aiDiscovery.js';
import {
  buildPairingInfo,
  isLlmConfigReady,
  loadOrCreateBridgeConfig,
  renderPairingQrTerminal,
  rotateBridgeBearerToken,
  savePersistedBridgeConfig,
} from './config.js';
import {
  buildBridgeSupportBundle,
  parseBridgeLogLevel,
  RotatingJsonlLogSink,
  sanitizeLogFields,
  sanitizeLogText,
} from './logger.js';
import { getMicInstallHint, openUrlInSystemBrowser, resolveDesktopPlatform } from './platform.js';
import { createBridgeServer } from './server.js';
import {
  getDesktopServiceStatus,
  installDesktopService,
  uninstallDesktopService,
} from './serviceManager.js';
import {
  applyAgentIntegration,
  detectExtendedAgentIntegrations,
  listAgentIntegrationDescriptors,
  type AgentIntegrationTarget,
} from './setup.js';
import { BridgeStore } from './store.js';
import { BRIDGE_APP_VERSION } from './updateCheck.js';
import { MacMicRecorder } from './voice/micRecorder.js';

const BRIDGE_ROOT_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

async function runSetupCommand(args: string[]): Promise<void> {
  const config = loadOrCreateBridgeConfig({ persistToDisk: true });
  const homeDir = os.homedir();
  const t3SyncActive = isT3AcpMcpAvailable() && process.env.POCKET_PET_DISABLE_T3_SYNC !== 'true';

  if (args.includes('--doctor')) {
    const recorder = new MacMicRecorder();
    const backend = await recorder.detectBackend();
    const { payload } = buildPairingInfo(config, config.port);
    const integrations = detectExtendedAgentIntegrations(homeDir, { t3SyncActive });
    const serviceStatus = getDesktopServiceStatus({ checkRuntime: true });
    console.log('\nPocket Pet · 桌面连接器环境自检');
    console.log(`- 当前平台:     ${resolveDesktopPlatform()}`);
    console.log(`- 配置文件:     ${config.configFilePath}`);
    console.log(`- 控制中心:     http://127.0.0.1:${config.port}/console`);
    console.log(`- 局域网地址:   ${payload.lanUrl}`);
    console.log(`- Tailscale:    ${payload.tailscaleUrl ?? '未检测到（仅局域网可用）'}`);
    console.log(
      `- 桌面采音后端: ${backend === 'none' ? `未安装（${getMicInstallHint()}）` : backend}`,
    );
    console.log(`- STT 引擎:     ${config.stt.provider}（Cloud Key: ${config.stt.cloudApiKey ? '已配置' : '未配置'}）`);
    console.log(`- LLM 路由:     ${config.llm.apiKey ? `${config.llm.model}（已配置）` : '未配置（使用离线安全规则兜底）'}`);
    console.log(
      `- 开机守护:     ${serviceStatus.manager} · ${serviceStatus.installed ? (serviceStatus.running ? '已安装并运行' : '已安装') : '未安装'}`,
    );
    console.log(`- T3 Code ACP:  ${t3SyncActive ? '已检测到' : '未检测到'}`);
    console.log(
      `- Agent 接入:   Claude=${integrations.claudeConfigured ? '已接入' : '未配置'} / Codex=${integrations.codexConfigured ? '已接入' : '未配置'} / Cursor=${integrations.cursorConfigured ? '已接入' : '未配置'} / Windsurf=${integrations.windsurfConfigured ? '已接入' : '未配置'} / OpenCode=${integrations.opencodeConfigured ? '已接入' : '未配置'} / Antigravity=${integrations.antigravityConfigured ? '已接入' : '未配置'} / DeepSeekHarness=${integrations.deepseekHarnessConfigured ? '已接入' : '未配置'}\n`,
    );
    return;
  }

  const writeAll = args.includes('--write-all');
  const writeDetected = args.includes('--write-detected');
  const flagMap: Array<[string, AgentIntegrationTarget]> = [
    ['--write-claude', 'claude'],
    ['--write-codex', 'codex'],
    ['--write-cursor', 'cursor'],
    ['--write-windsurf', 'windsurf'],
    ['--write-opencode', 'opencode'],
    ['--write-antigravity', 'antigravity'],
    ['--write-deepseek-harness', 'deepseek_harness'],
  ];
  const selectedTargets: AgentIntegrationTarget[] = writeAll
    ? flagMap.map(([, target]) => target)
    : flagMap.filter(([flag]) => args.includes(flag)).map(([, target]) => target);

  if (writeDetected && selectedTargets.length === 0) {
    const results = applyAgentIntegration({
      target: 'detected',
      homeDir,
      bridgeRootDir: BRIDGE_ROOT_DIR,
      config,
    });
    if (results.length === 0) {
      console.log('\n未检测到本机已安装的可自动配置 AI 工具；如需强制写入某工具，请传入对应 --write-<tool> 参数。\n');
    } else {
      console.log('\n已自动识别并安全合并本机已安装的 AI 工具配置（零明文密钥）：');
      for (const result of results) {
        console.log(
          `- ${result.target}: ${result.writtenPath}${result.backupPath ? ` (备份: ${result.backupPath})` : ''}`,
        );
      }
      console.log('- 提示: 重启对应 Agent 会话即可生效。\n');
    }
    return;
  }

  if (selectedTargets.length > 0) {
    console.log('\n已安全合并 Pocket Pet 协同配置（零明文密钥）：');
    for (const target of selectedTargets) {
      const results = applyAgentIntegration({
        target,
        homeDir,
        bridgeRootDir: BRIDGE_ROOT_DIR,
        config,
      });
      for (const result of results) {
        console.log(
          `- ${result.target}: ${result.writtenPath}${result.backupPath ? ` (备份: ${result.backupPath})` : ''}`,
        );
      }
    }
    console.log('- 提示: 重启对应 Agent 会话即可生效。\n');
    return;
  }

  const descriptors = listAgentIntegrationDescriptors({
    homeDir,
    bridgeRootDir: BRIDGE_ROOT_DIR,
    config,
    t3SyncActive,
  });
  console.log(
    '\n支持一键安全合并参数：--write-detected（推荐，仅接入已装工具） | --write-claude | --write-codex | --write-cursor | --write-windsurf | --write-opencode | --write-antigravity | --write-deepseek-harness | --write-all | --doctor\n',
  );
  for (const item of descriptors) {
    if (!item.autoConfigurable) continue;
    const badge = item.configured
      ? '已接入'
      : item.installed
        ? '本机已安装 · 待接入'
        : '未检测到';
    console.log(`--- ${item.name} (${item.configPath}) [${badge}] ---`);
    console.log(item.snippetPreview);
    console.log('');
  }
}

/** 一站式开箱初始化：初始化配置 -> 自动接入本机已装 AI 工具 -> 探测本地免 Key 模型 -> 可选注册开机自启 -> 启动连接器 */
async function runQuickstartCommand(args: string[]): Promise<void> {
  const config = loadOrCreateBridgeConfig({ persistToDisk: true });
  const homeDir = os.homedir();
  const skipIntegrations = args.includes('--skip-integrations');
  const installService = args.includes('--install-service');
  const noStart = args.includes('--no-start');

  console.log('\nPocket Pet · 一键开箱初始化');
  console.log(`1) 配置文件就绪: ${config.configFilePath}（0600 仅本用户可读）`);

  if (!skipIntegrations) {
    const applied = applyAgentIntegration({
      target: 'detected',
      homeDir,
      bridgeRootDir: BRIDGE_ROOT_DIR,
      config,
    });
    if (applied.length > 0) {
      console.log(
        `2) AI 工具接入:  已自动合并本机 ${applied.length} 个已装工具（${applied.map((a) => a.target).join(' / ')}）`,
      );
    } else {
      console.log('2) AI 工具接入:  暂未检测到已安装的 AI 编程工具（可随时在桌面 App 或控制台按需接入）');
    }
  } else {
    console.log('2) AI 工具接入:  已按参数跳过');
  }

  const discovery = await discoverAiProviders({ config });
  if (!isLlmConfigReady(config.llm)) {
    const localMatch = discovery.providers.find(
      (p) => p.source === 'local_service' && p.models.length > 0,
    );
    if (localMatch) {
      config.llm.baseUrl = localMatch.baseUrl;
      config.llm.model = localMatch.recommendedModel;
      savePersistedBridgeConfig(config);
      console.log(
        `3) AI 对话引擎:  已自动启用本机免 Key 模型 ${localMatch.label} (${localMatch.recommendedModel})`,
      );
    } else {
      console.log('3) AI 对话引擎:  当前使用离线安全规则（无需配置即可养宠与审批；如需 AI 对话可在桌面 App 设置填入 API Key 或启动本地 Ollama）');
    }
  } else {
    console.log(`3) AI 对话引擎:  已就绪（${config.llm.model} @ ${config.llm.baseUrl}）`);
  }

  if (installService) {
    const cliScriptPath = path.resolve(BRIDGE_ROOT_DIR, 'dist/cli.js');
    const svc = installDesktopService({
      cliScriptPath,
      workingDirectory: BRIDGE_ROOT_DIR,
      configFilePath: config.configFilePath,
      loadNow: !noStart,
    });
    console.log(
      `4) 开机常驻守护: ${svc.ok ? `已启用 (${svc.status.manager})` : `已写入配置（${svc.message ?? svc.status.manager}）`}`,
    );
  } else {
    console.log('4) 开机常驻守护: 按需启用（可加 --install-service 或在桌面 App 内一键打开）');
  }

  if (noStart) {
    console.log('\n开箱配置已完成。\n');
    return;
  }

  // 直接进入启动流程，默认支持 --open 自动拉起浏览器控制中心
  const startArgs = args.includes('--no-open') ? [] : ['--open'];
  await startBridgeRuntime(config, startArgs);
}

async function runRotateTokenCommand(): Promise<void> {
  const config = loadOrCreateBridgeConfig({ persistToDisk: true });
  rotateBridgeBearerToken(config, { persistToDisk: true });
  const { pairingUri } = buildPairingInfo(config, config.port);
  const qrText = await renderPairingQrTerminal(pairingUri);
  console.log('\n已轮换桌面连接器 Bearer Token（旧配对码已失效）');
  console.log(`- 配置文件: ${config.configFilePath}`);
  console.log('\n请重新启动桌面连接器，并在手机主屏或桌面版重新扫码或粘贴以下新配对码：\n');
  console.log(qrText);
  console.log(`新配对链接: ${pairingUri}\n`);
}

async function runSmokeCommand(): Promise<void> {
  const config = loadOrCreateBridgeConfig({
    host: '127.0.0.1',
    port: 0,
    persistToDisk: false,
  });
  const handle = createBridgeServer({ config });
  try {
    const authHeader = { authorization: `Bearer ${config.bearerToken}` };
    const unauth = await handle.app.inject({ method: 'GET', url: '/v1/state' });
    if (unauth.statusCode !== 401) throw new Error(`未鉴权预期 401，实得 ${unauth.statusCode}`);

    const consoleRes = await handle.app.inject({ method: 'GET', url: '/console' });
    if (consoleRes.statusCode !== 200 || consoleRes.body.includes(config.bearerToken)) {
      throw new Error('控制中心静态页面自检失败或泄露密钥');
    }

    const agentRes = await handle.app.inject({
      method: 'POST',
      url: '/v1/agent-status',
      headers: authHeader,
      payload: { agentId: 'smoke-agent', source: 'SmokeCheck', state: 'working', taskSummary: '端到端自检' },
    });
    if (agentRes.statusCode !== 200) throw new Error(`上报伴工态失败: ${agentRes.statusCode}`);

    const crit = handle.store.createDecision({
      source: 'SmokeCheck',
      riskLevel: 'critical',
      title: '模拟极高危拦截',
      summary: '校验背屏与小米手环严禁直接批准 critical 决策',
    });
    const blocked = await handle.app.inject({
      method: 'POST',
      url: '/v1/decisions/resolve',
      headers: authHeader,
      payload: {
        decisionId: crit.decisionId,
        outcome: 'approved',
        resolvedFrom: 'rearscreen',
        resolvedAt: Date.now(),
      },
    });
    if (blocked.statusCode !== 403) throw new Error(`极高危背屏拦截预期 403，实得 ${blocked.statusCode}`);

    const bandBlocked = await handle.app.inject({
      method: 'POST',
      url: '/v1/decisions/resolve',
      headers: authHeader,
      payload: {
        decisionId: crit.decisionId,
        outcome: 'approved',
        resolvedFrom: 'band',
        resolvedAt: Date.now(),
      },
    });
    if (bandBlocked.statusCode !== 403) {
      throw new Error(`极高危小米手环拦截预期 403，实得 ${bandBlocked.statusCode}`);
    }

    const bandDeferred = await handle.app.inject({
      method: 'POST',
      url: '/v1/decisions/resolve',
      headers: authHeader,
      payload: {
        decisionId: crit.decisionId,
        outcome: 'deferred',
        resolvedFrom: 'band',
        resolvedAt: Date.now(),
      },
    });
    if (bandDeferred.statusCode !== 200 || !(bandDeferred.json() as { deferredForMainScreen?: boolean }).deferredForMainScreen) {
      throw new Error(`小米手环 deferred 保留主屏待办校验失败: ${bandDeferred.statusCode}`);
    }

    const approved = await handle.app.inject({
      method: 'POST',
      url: '/v1/decisions/resolve',
      headers: authHeader,
      payload: {
        decisionId: crit.decisionId,
        outcome: 'approved',
        voiceNote: '主屏已审阅 Diff',
        resolvedFrom: 'mobile_app',
        resolvedAt: Date.now(),
      },
    });
    if (approved.statusCode !== 200) throw new Error(`主屏拍板失败: ${approved.statusCode}`);

    const replay = await handle.app.inject({
      method: 'POST',
      url: '/v1/decisions/resolve',
      headers: authHeader,
      payload: {
        decisionId: crit.decisionId,
        outcome: 'approved',
        resolvedFrom: 'mobile_app',
        resolvedAt: Date.now(),
      },
    });
    if (replay.statusCode !== 409) throw new Error(`幂等防重放预期 409，实得 ${replay.statusCode}`);

    const diagRes = await handle.app.inject({
      method: 'GET',
      url: '/v1/diagnostics',
      headers: authHeader,
    });
    if (diagRes.statusCode !== 200) throw new Error(`诊断接口异常: ${diagRes.statusCode}`);
    const diag = diagRes.json() as Record<string, unknown>;

    console.log('\nPocket Pet · 桌面连接器端到端自检全部通过');
    console.log(`- 鉴权守卫:       OK (未授权 401 / 控制中心零密钥泄露)`);
    console.log(`- 极高危拦截:     OK (背屏 403 / 手环 403 -> 手环延后留主屏 200 -> 主屏审阅 200 -> 重放 409)`);
    console.log(`- 平台 / 采音:    ${String(diag.platform)} / ${String(diag.recorderBackend)}`);
    console.log(`- STT / LLM:      ${String(diag.sttProvider)} / LLM ${diag.llmConfigured ? '已配置' : '离线规则兜底'}\n`);
  } finally {
    await handle.stop();
  }
}

async function runServiceCommand(args: string[]): Promise<void> {
  const action = args[0] ?? 'status';
  if (action === 'install') {
    const config = loadOrCreateBridgeConfig({ persistToDisk: true });
    const cliScriptPath = path.resolve(BRIDGE_ROOT_DIR, 'dist/cli.js');
    const loadNow = !args.includes('--no-load');
    const result = installDesktopService({
      cliScriptPath,
      workingDirectory: BRIDGE_ROOT_DIR,
      configFilePath: config.configFilePath,
      loadNow,
    });
    console.log(`\n已写入 ${result.status.platform} (${result.status.manager}) 开机常驻守护配置：`);
    console.log(`- Label:    ${result.status.label}`);
    console.log(`- 配置文件: ${result.status.configPath}`);
    console.log(`- 日志输出: ${result.status.stdoutLogPath}`);
    console.log(
      `- 状态:     ${loadNow ? (result.status.running ? '已立即加载启动' : `已写入配置${result.message ? `（${result.message}）` : ''}`) : '仅写入配置（未加载）'}\n`,
    );
    return;
  }
  if (action === 'uninstall') {
    const result = uninstallDesktopService({ unloadNow: !args.includes('--no-unload') });
    console.log(`\n已清理 ${result.status.platform} (${result.status.manager}) 守护服务：`);
    console.log(`- 配置文件: ${result.status.configPath}`);
    console.log(`- 结果:     ${result.message ?? '已完成'}\n`);
    return;
  }
  const status = getDesktopServiceStatus({ checkRuntime: true });
  console.log('\nPocket Pet · 桌面连接器开机守护状态');
  console.log(`- 平台/引擎: ${status.platform} / ${status.manager}`);
  console.log(`- Label:     ${status.label}`);
  console.log(`- 已安装:    ${status.installed ? '是' : '否'}`);
  console.log(`- 运行中:    ${status.running ? '是' : '否'}`);
  console.log(`- 配置文件:  ${status.configPath}`);
  console.log(`- 日志:      ${status.stdoutLogPath}`);
  console.log('- 用法:      service install [--no-load] | service uninstall | service status\n');
}

function readCliFlagValue(args: string[], flag: string): string | undefined {
  const idx = args.indexOf(flag);
  if (idx >= 0 && idx + 1 < args.length) {
    return args[idx + 1]?.trim();
  }
  const eqPrefix = `${flag}=`;
  const found = args.find((item) => item.startsWith(eqPrefix));
  return found ? found.slice(eqPrefix.length).trim() : undefined;
}

/** 离线读取并筛选 ~/.pocket-pet/logs/bridge.jsonl 运行日志 */
function runLogsCommand(args: string[]): void {
  const config = loadOrCreateBridgeConfig({ persistToDisk: false });
  const logFilePath = path.join(path.dirname(config.configFilePath), 'logs', 'bridge.jsonl');
  const tailRaw = readCliFlagValue(args, '--tail');
  const tail = tailRaw ? Number.parseInt(tailRaw, 10) : 80;
  const levelRaw = readCliFlagValue(args, '--level');
  const category = readCliFlagValue(args, '--category');
  const search = readCliFlagValue(args, '--search');

  const sink = new RotatingJsonlLogSink({ filePath: logFilePath });
  const entries = sink.readEntries({
    limit: Number.isFinite(tail) && tail > 0 ? tail : 80,
    ...(levelRaw ? { minLevel: parseBridgeLogLevel(levelRaw) } : {}),
    ...(category ? { category } : {}),
    ...(search ? { search } : {}),
  });

  if (entries.length === 0) {
    console.log(`\n暂无匹配的运行日志（文件：${logFilePath}）。\n`);
    return;
  }

  console.log(`\nPocket Pet · 脱敏运行日志（共 ${entries.length} 条，时间正序）：\n`);
  for (const item of [...entries].reverse()) {
    const ts = new Date(item.timestamp).toISOString();
    const fieldsText = item.fields ? ` ${JSON.stringify(item.fields)}` : '';
    console.log(
      `[${ts}] [${item.level.toUpperCase()}] [${item.category}] ${item.message}${fieldsText}`,
    );
  }
  console.log('');
}

/** 离线生成脱敏诊断排查包，支持在连接器启动失败时独立收集日志与环境体检 */
async function runSupportBundleCommand(args: string[]): Promise<void> {
  const config = loadOrCreateBridgeConfig({ persistToDisk: false });
  const dataDir = path.dirname(config.configFilePath);
  const logDir = path.join(dataDir, 'logs');
  const logFilePath = path.join(logDir, 'bridge.jsonl');
  const sink = new RotatingJsonlLogSink({ filePath: logFilePath });
  const logs = sink.readEntries({ limit: 300 });

  const recorder = new MacMicRecorder();
  const backend = await recorder.detectBackend().catch(() => 'none' as const);
  const homeDir = os.homedir();
  const t3SyncActive = isT3AcpMcpAvailable() && process.env.POCKET_PET_DISABLE_T3_SYNC !== 'true';
  const serviceStatus = getDesktopServiceStatus({ checkRuntime: true });
  const integrations = detectExtendedAgentIntegrations(homeDir, { t3SyncActive });

  const diagnostics = {
    bridgeId: config.bridgeId,
    version: BRIDGE_APP_VERSION,
    platform: resolveDesktopPlatform(),
    port: config.port,
    host: config.host,
    logFilePath,
    recorderBackend: backend,
    sttProvider: config.stt.provider,
    silentSubtitleOnly: config.voice.silentSubtitleOnly,
    llmConfigured: isLlmConfigReady(config.llm),
    cloudSttConfigured: Boolean(config.stt.cloudApiKey),
    t3SyncActive,
    serviceStatus,
    agentIntegrations: integrations,
  };

  const bundle = buildBridgeSupportBundle({
    config,
    version: BRIDGE_APP_VERSION,
    sessionId: 'cli-offline',
    logLevel: parseBridgeLogLevel(process.env.POCKET_PET_LOG_LEVEL),
    diagnostics,
    logs,
    logDir,
  });

  const outArg = readCliFlagValue(args, '--out');
  const stamp = new Date(bundle.generatedAt)
    .toISOString()
    .replace(/[:.]/g, '-')
    .slice(0, 19);
  const outPath = outArg
    ? path.resolve(outArg)
    : path.join(logDir, `support-bundle-${stamp}.json`);
  fs.mkdirSync(path.dirname(outPath), { recursive: true, mode: 0o700 });
  fs.writeFileSync(outPath, `${JSON.stringify(bundle, null, 2)}\n`, {
    encoding: 'utf8',
    mode: 0o600,
  });
  console.log(`\n已生成脱敏排查诊断包：${outPath}`);
  console.log(`- 日志条目: ${bundle.logs.length}`);
  console.log(
    `- 辅助日志: ${Object.keys(bundle.auxiliaryLogTails).join(', ') || '无额外辅助日志'}\n`,
  );
}

async function main(): Promise<void> {
  // pnpm 10 会把 `--` 透传到脚本参数首位，统一剥离以兼容 `pnpm ... start -- <subcommand>` 与直接调用
  const rawArgs = process.argv.slice(2);
  const args = rawArgs[0] === '--' ? rawArgs.slice(1) : rawArgs;
  if (args[0] === 'init' || args[0] === 'quickstart') {
    await runQuickstartCommand(args.slice(1));
    return;
  }
  if (args[0] === 'setup') {
    await runSetupCommand(args.slice(1));
    return;
  }
  if (args[0] === 'rotate-token') {
    await runRotateTokenCommand();
    return;
  }
  if (args[0] === 'smoke') {
    await runSmokeCommand();
    return;
  }
  if (args[0] === 'service') {
    await runServiceCommand(args.slice(1));
    return;
  }
  if (args[0] === 'logs') {
    runLogsCommand(args.slice(1));
    return;
  }
  if (args[0] === 'support-bundle') {
    await runSupportBundleCommand(args.slice(1));
    return;
  }
  if (args[0] === 'console') {
    const config = loadOrCreateBridgeConfig({ persistToDisk: true });
    const url = `http://127.0.0.1:${config.port}/console`;
    openUrlInSystemBrowser(url);
    console.log(`\n已在系统默认浏览器打开桌面连接器控制中心: ${url}\n`);
    return;
  }

  const config = loadOrCreateBridgeConfig({ persistToDisk: true });
  await startBridgeRuntime(config, args);
}

async function startBridgeRuntime(
  config: ReturnType<typeof loadOrCreateBridgeConfig>,
  args: string[],
): Promise<void> {
  const dataDir = path.dirname(config.configFilePath);
  const logFilePath = path.join(dataDir, 'logs', 'bridge.jsonl');
  const historyFilePath = path.join(dataDir, 'decision-history.json');
  const petSnapshotFilePath = path.join(dataDir, 'pet-snapshot.json');
  const pendingDecisionsFilePath = path.join(dataDir, 'pending-decisions.json');
  const approvalRulesFilePath = path.join(dataDir, 'approval-rules.json');
  const companionStatsFilePath = path.join(dataDir, 'companion-stats.json');
  const store = new BridgeStore(config, {
    historyFilePath,
    petSnapshotFilePath,
    pendingDecisionsFilePath,
    approvalRulesFilePath,
    companionStatsFilePath,
    persistConfigToDisk: true,
    logFilePath,
    minLogLevel: parseBridgeLogLevel(process.env.POCKET_PET_LOG_LEVEL),
  });

  // 全局未捕获异常兜底同步落盘，便于崩溃后通过 logs / support-bundle 排查
  process.on('uncaughtException', (err) => {
    const fields = sanitizeLogFields({ error: err });
    const entry = {
      id: Date.now(),
      timestamp: Date.now(),
      level: 'error' as const,
      category: 'crash',
      message: sanitizeLogText(`未捕获异常：${err instanceof Error ? err.message : String(err)}`),
      sessionId: store.getSessionId(),
      source: 'mac-bridge',
      ...(fields ? { fields } : {}),
    };
    store.getLogSink()?.appendSync(entry);
    console.error(`[mac-bridge][crash] ${entry.message}`);
    process.exit(1);
  });

  process.on('unhandledRejection', (reason) => {
    store.appendLog('error', 'crash', '未处理 Promise 拒绝', {
      reason: reason instanceof Error ? reason : String(reason),
    });
  });

  const handle = createBridgeServer({ config, store, persistConfigToDisk: true });
  const { port, consoleUrl } = await handle.start();
  const { payload, pairingUri } = buildPairingInfo(config, port);
  const qrText = await renderPairingQrTerminal(pairingUri);

  // 若运行于 T3 Code 环境，自动挂载 T3 Code 双向同步适配器（伴工态 + 待决问题）
  let t3Adapter: T3CodeBridgeAdapter | null = null;
  if (isT3AcpMcpAvailable() && process.env.POCKET_PET_DISABLE_T3_SYNC !== 'true') {
    t3Adapter = new T3CodeBridgeAdapter(handle.store);
    t3Adapter.start();
  }

  console.log('\nPocket Pet · 桌面连接器已启动');
  console.log(`- Bridge ID:     ${payload.bridgeId}`);
  console.log(`- 运行平台:      ${resolveDesktopPlatform()}`);
  console.log(`- Web 控制中心:  ${consoleUrl}`);
  console.log(`- 局域网地址:    ${payload.lanUrl}`);
  if (payload.tailscaleUrl) {
    console.log(`- Tailscale:     ${payload.tailscaleUrl}`);
  }
  console.log(`- 配置文件:      ${config.configFilePath}`);
  console.log(`- 运行日志:      ${logFilePath}`);
  console.log(`- 决策归档:      ${historyFilePath}`);
  console.log(`- 宠物快照缓存:  ${petSnapshotFilePath}`);
  console.log(`- STT 引擎:      ${config.stt.provider}（静音仅字幕: ${config.voice.silentSubtitleOnly}）`);
  console.log(`- T3 Code 同步:  ${t3Adapter ? '已启用（自动同步伴工线程与待决问题）' : '未检测到 T3_ACP_MCP_NODE（仅 Webhook/MCP 模式）'}`);
  console.log('- 安全策略:      仅限私网 + Bearer Token 鉴权 + 一次性 decisionId 防重放');
  console.log('- 一键开箱:      运行 `pnpm quickstart` 或在桌面 App / Web 控制中心一键接入本机已装 AI 工具');
  if (process.stdout.isTTY) {
    console.log('\n在手机主屏 App「设置 -> Mac 协同」扫码或粘贴以下配对码：\n');
    console.log(qrText);
    console.log(`配对链接: ${pairingUri}\n`);
  } else {
    console.log(`\n当前以非交互后台模式运行，已省略日志中的明文配对链接；请打开 ${consoleUrl} 查看配对二维码。\n`);
  }

  if (args.includes('--open')) {
    openUrlInSystemBrowser(consoleUrl);
  }

  const shutdown = async () => {
    t3Adapter?.stop();
    await handle.stop();
    process.exit(0);
  };
  process.once('SIGINT', () => void shutdown());
  process.once('SIGTERM', () => void shutdown());
}

void main();
