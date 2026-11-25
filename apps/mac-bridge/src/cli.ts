#!/usr/bin/env node
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  isT3AcpMcpAvailable,
  T3CodeBridgeAdapter,
} from './adapters/t3CodeAdapter.js';
import {
  buildPairingInfo,
  loadOrCreateBridgeConfig,
  renderPairingQrTerminal,
  rotateBridgeBearerToken,
} from './config.js';
import {
  getLaunchAgentStatus,
  installLaunchAgent,
  uninstallLaunchAgent,
} from './launchd.js';
import { createBridgeServer } from './server.js';
import {
  buildClaudeIntegrationSnippet,
  buildCodexMcpTomlBlock,
  buildCursorMcpSnippet,
  detectInstalledAgentIntegrations,
  mergeClaudeSettingsFile,
  mergeCodexConfigToml,
  mergeCursorMcpFile,
} from './setup.js';
import { BridgeStore } from './store.js';
import { MacMicRecorder } from './voice/micRecorder.js';

const BRIDGE_ROOT_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

async function runSetupCommand(args: string[]): Promise<void> {
  const config = loadOrCreateBridgeConfig({ persistToDisk: true });
  const snippet = buildClaudeIntegrationSnippet({
    bridgeRootDir: BRIDGE_ROOT_DIR,
    config,
  });
  const codexToml = buildCodexMcpTomlBlock({
    bridgeRootDir: BRIDGE_ROOT_DIR,
    config,
  });
  const cursorSnippet = buildCursorMcpSnippet({
    bridgeRootDir: BRIDGE_ROOT_DIR,
    config,
  });

  if (args.includes('--doctor')) {
    const recorder = new MacMicRecorder();
    const backend = await recorder.detectBackend();
    const { payload } = buildPairingInfo(config, config.port);
    const integrations = detectInstalledAgentIntegrations(os.homedir());
    console.log('\nPocket Pet · Mac 协同桥接环境自检');
    console.log(`- 配置文件:     ${config.configFilePath}`);
    console.log(`- 局域网地址:   ${payload.lanUrl}`);
    console.log(`- Tailscale:    ${payload.tailscaleUrl ?? '未检测到（仅局域网可用）'}`);
    console.log(`- Mac 采音后端: ${backend === 'none' ? '未安装（建议 brew install sox）' : backend}`);
    console.log(`- STT 引擎:     ${config.stt.provider}（Cloud Key: ${config.stt.cloudApiKey ? '已配置' : '未配置'}）`);
    console.log(`- LLM 路由:     ${config.llm.apiKey ? `${config.llm.model}（已配置）` : '未配置（使用离线安全规则兜底）'}`);
    console.log(`- T3 Code ACP:  ${isT3AcpMcpAvailable() ? '已检测到' : '未检测到'}`);
    console.log(
      `- Agent 接入:   Claude=${integrations.claudeConfigured ? '已接入' : '未配置'} / Codex=${integrations.codexConfigured ? '已接入' : '未配置'} / Cursor=${integrations.cursorConfigured ? '已接入' : '未配置'}\n`,
    );
    return;
  }

  const writeAll = args.includes('--write-all');
  const writeClaude = writeAll || args.includes('--write-claude');
  const writeCodex = writeAll || args.includes('--write-codex');
  const writeCursor = writeAll || args.includes('--write-cursor');

  if (writeClaude || writeCodex || writeCursor) {
    console.log('\n已安全合并 Pocket Pet 协同配置：');
    if (writeClaude) {
      const settingsPath = path.join(os.homedir(), '.claude', 'settings.json');
      const result = mergeClaudeSettingsFile(settingsPath, snippet);
      console.log(`- Claude Code: ${result.writtenPath}${result.backupPath ? ` (备份: ${result.backupPath})` : ''}`);
    }
    if (writeCodex) {
      const codexPath = path.join(os.homedir(), '.codex', 'config.toml');
      const result = mergeCodexConfigToml(codexPath, codexToml);
      console.log(`- Codex CLI:   ${result.writtenPath}${result.backupPath ? ` (备份: ${result.backupPath})` : ''}`);
    }
    if (writeCursor) {
      const cursorPath = path.join(os.homedir(), '.cursor', 'mcp.json');
      const result = mergeCursorMcpFile(cursorPath, cursorSnippet);
      console.log(`- Cursor:      ${result.writtenPath}${result.backupPath ? ` (备份: ${result.backupPath})` : ''}`);
    }
    console.log('- 提示: 重启对应 Agent 会话即可生效。\n');
    return;
  }

  console.log('\n支持一键安全合并参数：--write-claude | --write-codex | --write-cursor | --write-all | --doctor\n');
  console.log('--- Claude Code (~/.claude/settings.json) ---');
  console.log(JSON.stringify(snippet, null, 2));
  console.log('\n--- Codex CLI (~/.codex/config.toml) ---');
  console.log(codexToml);
  console.log('\n--- Cursor (~/.cursor/mcp.json) ---');
  console.log(JSON.stringify(cursorSnippet, null, 2));
  console.log('');
}

async function runRotateTokenCommand(): Promise<void> {
  const config = loadOrCreateBridgeConfig({ persistToDisk: true });
  rotateBridgeBearerToken(config, { persistToDisk: true });
  const { pairingUri } = buildPairingInfo(config, config.port);
  const qrText = await renderPairingQrTerminal(pairingUri);
  console.log('\n已轮换 Mac 协同桥接 Bearer Token（旧配对码已失效）');
  console.log(`- 配置文件: ${config.configFilePath}`);
  console.log('\n请重新启动桥接守护进程，并在手机主屏重新扫码或粘贴以下新配对码：\n');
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

    console.log('\nPocket Pet · Mac 协同桥接端到端自检全部通过');
    console.log(`- 鉴权守卫:       OK (未授权 401)`);
    console.log(`- 极高危拦截:     OK (背屏 403 / 手环 403 -> 手环延后留主屏 200 -> 主屏审阅 200 -> 重放 409)`);
    console.log(`- Mac 采音后端:   ${String(diag.recorderBackend)}`);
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
    const result = installLaunchAgent({
      cliScriptPath,
      workingDirectory: BRIDGE_ROOT_DIR,
      configFilePath: config.configFilePath,
      loadNow,
    });
    console.log('\n已写入 macOS launchd 开机常驻守护配置：');
    console.log(`- Label:    ${result.paths.label}`);
    console.log(`- Plist:    ${result.paths.plistPath}`);
    console.log(`- 日志输出: ${result.paths.stdoutLogPath}`);
    console.log(`- 状态:     ${loadNow ? (result.loaded ? '已立即加载启动' : `已写入 plist，launchctl 提示: ${result.launchctlMessage ?? '请手动加载'}`) : '仅写入 plist（未加载）'}\n`);
    return;
  }
  if (action === 'uninstall') {
    const result = uninstallLaunchAgent({ unloadNow: !args.includes('--no-unload') });
    console.log('\n已清理 macOS launchd 守护服务：');
    console.log(`- Plist: ${result.paths.plistPath} (${result.removed ? '已删除' : '本就不存在'})`);
    console.log(`- 卸载:  ${result.unloaded ? '已停止后台实例' : '未检测到运行中的实例'}\n`);
    return;
  }
  const status = getLaunchAgentStatus({ checkLaunchctl: true });
  console.log('\nPocket Pet · Mac 桥接 launchd 守护状态');
  console.log(`- Label:    ${status.label}`);
  console.log(`- 已安装:   ${status.installed ? '是' : '否'}`);
  console.log(`- 运行中:   ${status.loaded ? '是' : '否'}`);
  console.log(`- Plist:    ${status.plistPath}`);
  console.log(`- 日志:     ${status.stdoutLogPath}`);
  console.log('- 用法:     service install [--no-load] | service uninstall | service status\n');
}

async function main(): Promise<void> {
  // pnpm 10 会把 `--` 透传到脚本参数首位，统一剥离以兼容 `pnpm ... start -- <subcommand>` 与直接调用
  const rawArgs = process.argv.slice(2);
  const args = rawArgs[0] === '--' ? rawArgs.slice(1) : rawArgs;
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

  const config = loadOrCreateBridgeConfig({ persistToDisk: true });
  const historyFilePath = path.join(path.dirname(config.configFilePath), 'decision-history.json');
  const store = new BridgeStore(config, { historyFilePath, persistConfigToDisk: true });
  const handle = createBridgeServer({ config, store, persistConfigToDisk: true });
  const { port } = await handle.start();
  const { payload, pairingUri } = buildPairingInfo(config, port);
  const qrText = await renderPairingQrTerminal(pairingUri);

  // 若运行于 T3 Code 环境，自动挂载 T3 Code 双向同步适配器（伴工态 + 待决问题）
  let t3Adapter: T3CodeBridgeAdapter | null = null;
  if (isT3AcpMcpAvailable() && process.env.POCKET_PET_DISABLE_T3_SYNC !== 'true') {
    t3Adapter = new T3CodeBridgeAdapter(handle.store);
    t3Adapter.start();
  }

  console.log('\nPocket Pet · Mac 协同桥接守护进程已启动');
  console.log(`- Bridge ID:     ${payload.bridgeId}`);
  console.log(`- 局域网地址:    ${payload.lanUrl}`);
  if (payload.tailscaleUrl) {
    console.log(`- Tailscale:     ${payload.tailscaleUrl}`);
  }
  console.log(`- 配置文件:      ${config.configFilePath}`);
  console.log(`- 决策归档:      ${historyFilePath}`);
  console.log(`- STT 引擎:      ${config.stt.provider}（静音仅字幕: ${config.voice.silentSubtitleOnly}）`);
  console.log(`- T3 Code 同步:  ${t3Adapter ? '已启用（自动同步伴工线程与待决问题）' : '未检测到 T3_ACP_MCP_NODE（仅 Webhook/MCP 模式）'}`);
  console.log('- 安全策略:      仅限私网 + Bearer Token 鉴权 + 一次性 decisionId 防重放');
  console.log('- 一键接入:      运行 `pnpm --filter @pocket-pet/mac-bridge start -- setup --write-claude` 自动配置 Claude Code Hooks/MCP');
  console.log('\n在手机主屏 App「设置 -> Mac 协同与语音 AI」扫码或粘贴以下配对码：\n');
  console.log(qrText);
  console.log(`配对链接: ${pairingUri}\n`);

  const shutdown = async () => {
    t3Adapter?.stop();
    await handle.stop();
    process.exit(0);
  };
  process.once('SIGINT', () => void shutdown());
  process.once('SIGTERM', () => void shutdown());
}

void main();
