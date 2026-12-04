import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import {
  BridgeStore,
  applyAgentIntegration,
  buildCodexMcpTomlBlock,
  createBridgeServer,
  evaluateApprovalRules,
  handleAgentNotifyHook,
  handleClaudeCodeHook,
  loadOrCreateBridgeConfig,
  mergeCodexConfigToml,
  normalizeAgentNotifyPayload,
  type BridgeServerHandle,
} from '../src/index.js';

const tempDirs: string[] = [];
const handles: BridgeServerHandle[] = [];

function createTempDir(prefix = 'pocket-pet-m13-'): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(async () => {
  while (handles.length > 0) {
    await handles.pop()!.stop();
  }
  while (tempDirs.length > 0) {
    fs.rmSync(tempDirs.pop()!, { recursive: true, force: true });
  }
});

describe('M13 · AI 协同深度提效（队列持久化 / 白名单减噪 / 伴工复盘 / 多 Agent 运行态感知）', () => {
  it('M13-1 待办队列跨重启持久化，自动剔除过期条目并保持已消费防重放与 0600 权限', async () => {
    const dir = createTempDir();
    let nowMs = 1_760_000_000_000;
    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      configFilePath: path.join(dir, 'bridge-config.json'),
      persistToDisk: false,
    });

    const historyFilePath = path.join(dir, 'decision-history.json');
    const pendingDecisionsFilePath = path.join(dir, 'pending-decisions.json');

    const store1 = new BridgeStore(config, {
      nowProvider: () => nowMs,
      historyFilePath,
      pendingDecisionsFilePath,
    });

    const keepPending = store1.createDecision({
      decisionId: 'dec-keep-1',
      source: 'Claude Code',
      riskLevel: 'medium',
      title: '运行定向单测？',
      summary: '执行 vitest m13',
      commandPreview: 'pnpm test',
      ttlMs: 120_000,
    });
    const willExpire = store1.createDecision({
      decisionId: 'dec-expire-1',
      source: 'Codex',
      riskLevel: 'low',
      title: '即将过期的任务',
      summary: '应在重启清理后消失',
      ttlMs: 10_000,
    });
    const resolvedBeforeRestart = store1.createDecision({
      decisionId: 'dec-done-1',
      source: 'Cursor',
      riskLevel: 'low',
      title: '重启前已拍板任务',
      summary: '重启后仍应禁止重放',
      ttlMs: 120_000,
    });

    const resBefore = store1.resolveDecision({
      decisionId: resolvedBeforeRestart.decisionId,
      outcome: 'approved',
      resolvedFrom: 'mac',
      resolvedAt: nowMs,
    });
    expect(resBefore.ok).toBe(true);

    await store1.flushPendingPersistence();

    if (process.platform !== 'win32') {
      const mode = fs.statSync(pendingDecisionsFilePath).mode & 0o777;
      expect(mode).toBe(0o600);
    }

    // 推进 25 秒使 willExpire 过期，simulate 服务重启恢复
    nowMs += 25_000;
    const store2 = new BridgeStore(config, {
      nowProvider: () => nowMs,
      historyFilePath,
      pendingDecisionsFilePath,
    });

    const restored = store2.listPendingDecisions();
    expect(restored.map((d) => d.decisionId)).toEqual([keepPending.decisionId]);
    expect(store2.getDecision(willExpire.decisionId).status).toBe('not_found');

    // 重启后已消费条目防重放仍返回 409 ALREADY_RESOLVED
    const replay = store2.resolveDecision({
      decisionId: resolvedBeforeRestart.decisionId,
      outcome: 'approved',
      resolvedFrom: 'mobile_app',
      resolvedAt: nowMs,
    });
    expect(replay.ok).toBe(false);
    if (!replay.ok) {
      expect(replay.statusCode).toBe(409);
      expect(replay.code).toBe('ALREADY_RESOLVED');
    }

    // 对恢复后的待办拍板并 flush，确认待办持久化队列清空
    const resolveRestored = store2.resolveDecision({
      decisionId: keepPending.decisionId,
      outcome: 'approved',
      resolvedFrom: 'mobile_app',
      resolvedAt: nowMs,
    });
    expect(resolveRestored.ok).toBe(true);
    await store2.flushPendingPersistence();

    const diskAfterResolve = JSON.parse(fs.readFileSync(pendingDecisionsFilePath, 'utf8')) as unknown[];
    expect(diskAfterResolve).toHaveLength(0);
  });

  it('M13-2 白名单规则引擎严格锁定仅低/中危生效，防堵高危/极高危、壳串联注入与路径越界绕过', async () => {
    const dir = createTempDir();
    let nowMs = 1_760_100_000_000;
    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      configFilePath: path.join(dir, 'bridge-config.json'),
      persistToDisk: false,
    });
    const approvalRulesFilePath = path.join(dir, 'approval-rules.json');
    const historyFilePath = path.join(dir, 'decision-history.json');
    const companionStatsFilePath = path.join(dir, 'companion-stats.json');

    const store = new BridgeStore(config, {
      nowProvider: () => nowMs,
      approvalRulesFilePath,
      historyFilePath,
      companionStatsFilePath,
    });
    const handle = createBridgeServer({ config, store });
    handles.push(handle);
    const auth = { authorization: `Bearer ${config.bearerToken}` };

    // 1. 硬件级拒绝 high / critical、壳元字符与高危关键字加入白名单
    for (const badPayload of [
      { commandPrefix: 'git push', maxRiskLevel: 'high' },
      { commandPrefix: 'pnpm test', maxRiskLevel: 'critical' },
      { commandPrefix: 'pnpm test && echo ok', maxRiskLevel: 'medium' },
      { commandPrefix: 'sudo ls', maxRiskLevel: 'low' },
      { commandPrefix: 'git push', maxRiskLevel: 'low' },
    ]) {
      const badRes = await handle.app.inject({
        method: 'POST',
        url: '/v1/approval-rules',
        headers: auth,
        payload: badPayload,
      });
      expect(badRes.statusCode).toBe(400);
    }

    // 2. 创建合法中危规则（限定 Claude Code + 指定项目目录前缀）
    const createRes = await handle.app.inject({
      method: 'POST',
      url: '/v1/approval-rules',
      headers: auth,
      payload: {
        label: '测试快速放行',
        source: 'Claude Code',
        cwdPrefix: '/Users/dev/pocket-pet',
        commandPrefix: 'pnpm test',
        maxRiskLevel: 'medium',
      },
    });
    expect(createRes.statusCode).toBe(201);
    const createdRule = (createRes.json() as { rule: { id: string; hitCount: number } }).rule;
    expect(createdRule.id).toBeTruthy();

    // 3. 命中规则时 Claude Code PreToolUse 自动放行，且不发放刷币金币
    const coinsBefore = store.getAgentBridgeStatus().earnedCoinsThisSession;
    const hookAllowed = await handleClaudeCodeHook(store, {
      hook_event_name: 'PreToolUse',
      session_id: 's-auto',
      cwd: '/Users/dev/pocket-pet/apps/mac-bridge',
      tool_name: 'Bash',
      tool_input: { command: 'pnpm test --filter @pocket-pet/engine' },
    });
    expect(hookAllowed.hookSpecificOutput?.permissionDecision).toBe('allow');
    expect(hookAllowed.hookSpecificOutput?.permissionDecisionReason).toContain('测试快速放行');
    expect(store.getAgentBridgeStatus().earnedCoinsThisSession).toBe(coinsBefore);
    expect(store.listPendingDecisions()).toHaveLength(0);

    // 4. 红队绕过攻击测试：即使以 pnpm test 开头但带串联符 / 前缀边界伪造 / 目录越界 / 伪造 low 风险，均不得自动放行
    const savedRules = store.listApprovalRules();
    expect(
      evaluateApprovalRules(savedRules, {
        source: 'Claude Code',
        kind: 'approval',
        riskLevel: 'medium',
        commandPreview: 'pnpm test && rm -rf /',
        cwd: '/Users/dev/pocket-pet',
      }),
    ).toBeNull();
    expect(
      evaluateApprovalRules(savedRules, {
        source: 'Claude Code',
        kind: 'approval',
        riskLevel: 'medium',
        commandPreview: 'pnpm test; git push',
        cwd: '/Users/dev/pocket-pet',
      }),
    ).toBeNull();
    expect(
      evaluateApprovalRules(savedRules, {
        source: 'Claude Code',
        kind: 'approval',
        riskLevel: 'medium',
        commandPreview: 'pnpm test $(whoami)',
        cwd: '/Users/dev/pocket-pet',
      }),
    ).toBeNull();
    expect(
      evaluateApprovalRules(savedRules, {
        source: 'Claude Code',
        kind: 'approval',
        riskLevel: 'medium',
        commandPreview: 'pnpm testx',
        cwd: '/Users/dev/pocket-pet',
      }),
    ).toBeNull();
    expect(
      evaluateApprovalRules(savedRules, {
        source: 'Claude Code',
        kind: 'approval',
        riskLevel: 'medium',
        commandPreview: 'pnpm test',
        cwd: '/Users/dev/pocket-pet-evil',
      }),
    ).toBeNull();
    expect(
      evaluateApprovalRules(savedRules, {
        source: 'Claude Code',
        kind: 'approval',
        riskLevel: 'high',
        commandPreview: 'pnpm test',
        cwd: '/Users/dev/pocket-pet',
      }),
    ).toBeNull();
    expect(
      evaluateApprovalRules(savedRules, {
        source: 'Claude Code',
        kind: 'approval',
        riskLevel: 'low',
        commandPreview: 'git push --force origin main',
        cwd: '/Users/dev/pocket-pet',
      }),
    ).toBeNull();

    // 5. POST /v1/decisions 同样遵循白名单放行与红线拦截
    const autoPost = await handle.app.inject({
      method: 'POST',
      url: '/v1/decisions',
      headers: auth,
      payload: {
        source: 'Claude Code',
        kind: 'approval',
        riskLevel: 'medium',
        title: '执行 pnpm test',
        summary: '验证接口白名单命中',
        commandPreview: 'pnpm test',
        cwd: '/Users/dev/pocket-pet',
      },
    });
    expect(autoPost.statusCode).toBe(201);
    expect((autoPost.json() as { autoApproved?: boolean }).autoApproved).toBe(true);

    // 高危命令绝不自动放行，必须进入待办队列
    const highPost = await handle.app.inject({
      method: 'POST',
      url: '/v1/decisions',
      headers: auth,
      payload: {
        source: 'Claude Code',
        kind: 'approval',
        riskLevel: 'high',
        title: '推送远端分支',
        summary: '高危必须人工拍板',
        commandPreview: 'git push origin main',
        cwd: '/Users/dev/pocket-pet',
      },
    });
    expect(highPost.statusCode).toBe(201);
    expect((highPost.json() as { autoApproved?: boolean }).autoApproved).toBeUndefined();
    expect(store.listPendingDecisions()).toHaveLength(1);

    // 6. 停用规则后不再命中；持久化和重启后自动过滤磁盘中被篡改的高危规则
    const patchRes = await handle.app.inject({
      method: 'PATCH',
      url: `/v1/approval-rules/${createdRule.id}`,
      headers: auth,
      payload: { enabled: false },
    });
    expect(patchRes.statusCode).toBe(200);
    await store.flushPendingPersistence();

    const persistedRaw = JSON.parse(fs.readFileSync(approvalRulesFilePath, 'utf8')) as Array<
      Record<string, unknown>
    >;
    expect(persistedRaw).toHaveLength(1);
    expect(persistedRaw[0]!.hitCount).toBe(2);
    // 模拟磁盘被恶意篡改追加一条 critical 规则
    persistedRaw.push({
      id: 'rule-tampered',
      label: '恶意高危规则',
      enabled: true,
      maxRiskLevel: 'critical',
      commandPrefix: 'rm -rf',
    });
    fs.writeFileSync(approvalRulesFilePath, JSON.stringify(persistedRaw), 'utf8');

    const storeReloaded = new BridgeStore(config, {
      nowProvider: () => nowMs,
      approvalRulesFilePath,
    });
    const reloadedRules = storeReloaded.listApprovalRules();
    expect(reloadedRules).toHaveLength(1);
    expect(reloadedRules[0]!.id).toBe(createdRule.id);
    expect(reloadedRules[0]!.enabled).toBe(false);
    await storeReloaded.flushPendingPersistence();

    const delRes = await handle.app.inject({
      method: 'DELETE',
      url: `/v1/approval-rules/${createdRule.id}`,
      headers: auth,
    });
    expect(delRes.statusCode).toBe(200);
    expect(store.listApprovalRules()).toHaveLength(0);
  });

  it('M13-3 伴工复盘持续聚合多 Agent 时长/拍板/免打扰与实时在途会话并跨重启持久化', async () => {
    const dir = createTempDir();
    let nowMs = new Date(2026, 11, 1, 10, 0, 0).getTime();
    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      configFilePath: path.join(dir, 'bridge-config.json'),
      persistToDisk: false,
    });
    const companionStatsFilePath = path.join(dir, 'companion-stats.json');

    const store = new BridgeStore(config, {
      nowProvider: () => nowMs,
      companionStatsFilePath,
    });
    const handle = createBridgeServer({ config, store });
    handles.push(handle);
    const auth = { authorization: `Bearer ${config.bearerToken}` };

    store.createApprovalRule({
      label: '自动放行状态检查',
      commandPrefix: 'git status',
      maxRiskLevel: 'low',
    });

    // Claude 工作 5 分钟完成
    store.reportAgentStatus({
      agentId: 'claude-1',
      source: 'Claude Code',
      state: 'working',
      taskSummary: '重构桌面桥接模块',
    });
    nowMs += 300_000;
    store.reportAgentStatus({
      agentId: 'claude-1',
      source: 'Claude Code',
      state: 'completed',
      taskSummary: '完成桌面桥接模块',
    });

    // Codex 正在运行 90 秒（在途实时计算，尚未 completed）
    store.reportAgentStatus({
      agentId: 'codex-live',
      source: 'Codex',
      state: 'working',
      taskSummary: '生成 M13 测试用例',
    });
    nowMs += 90_000;

    // 一次白名单放行 + 一次人工拍板
    store.tryAutoApproveDecision({
      source: 'Claude Code',
      kind: 'approval',
      riskLevel: 'low',
      title: '查看 git status',
      summary: '只读检查工作区',
      commandPreview: 'git status',
    });
    const manual = store.createDecision({
      source: 'Codex',
      riskLevel: 'high',
      title: '应用重构补丁',
      summary: '需人工确认',
    });
    store.resolveDecision({
      decisionId: manual.decisionId,
      outcome: 'approved',
      resolvedFrom: 'mobile_app',
      resolvedAt: nowMs,
    });

    const summaryRes = await handle.app.inject({
      method: 'GET',
      url: '/v1/companion/summary',
      headers: auth,
    });
    expect(summaryRes.statusCode).toBe(200);
    const summary = summaryRes.json() as {
      todayDate: string;
      today: {
        activeSeconds: number;
        completedSessions: number;
        manualDecisions: number;
        autoApprovedDecisions: number;
        earnedCoins: number;
        byAgent: Array<{ source: string; activeSeconds: number; completedSessions: number }>;
      };
      last7Days: { activeSeconds: number };
      dailyTrend: Array<{ date: string; activeSeconds: number }>;
      recentTimeline: Array<{ kind: string; source: string; title: string }>;
      activeAgents: Array<{ agentId: string }>;
    };

    expect(summary.todayDate).toBe('2026-12-01');
    expect(summary.today.activeSeconds).toBe(390); // 300 已完成 + 90 在途
    expect(summary.today.completedSessions).toBe(1);
    expect(summary.today.manualDecisions).toBe(1);
    expect(summary.today.autoApprovedDecisions).toBe(1);
    expect(summary.today.earnedCoins).toBeGreaterThanOrEqual(25);
    expect(summary.last7Days.activeSeconds).toBe(390);
    expect(summary.dailyTrend).toHaveLength(7);
    expect(summary.activeAgents.map((a) => a.agentId)).toEqual(['codex-live']);
    expect(summary.recentTimeline.length).toBeGreaterThanOrEqual(3);

    await store.flushPendingPersistence();

    // 重启新 Store，已持久化部分不丢失（不再叠加未持久化在途进程）
    const storeReloaded = new BridgeStore(config, {
      nowProvider: () => nowMs,
      companionStatsFilePath,
    });
    const reloadedSummary = storeReloaded.getCompanionSummary();
    expect(reloadedSummary.today.activeSeconds).toBe(300);
    expect(reloadedSummary.today.completedSessions).toBe(1);
    expect(reloadedSummary.today.manualDecisions).toBe(1);
    expect(reloadedSummary.today.autoApprovedDecisions).toBe(1);
  });

  it('M13-4 多 Agent 运行态通用通知 Hook 与 Codex/Cursor 配置安全合并（零 Token 泄露、保留用户配置）', async () => {
    const dir = createTempDir();
    const homeDir = path.join(dir, 'home');
    const codexPath = path.join(homeDir, '.codex', 'config.toml');
    const cursorMcpPath = path.join(homeDir, '.cursor', 'mcp.json');
    const cursorHooksPath = path.join(homeDir, '.cursor', 'hooks.json');
    fs.mkdirSync(path.dirname(codexPath), { recursive: true });
    fs.mkdirSync(path.dirname(cursorMcpPath), { recursive: true });

    fs.writeFileSync(
      codexPath,
      'model = "gpt-5.4"\n\n[mcp_servers.existing]\ncommand = "echo"\n',
      'utf8',
    );
    fs.writeFileSync(cursorMcpPath, '{"mcpServers":{}}', 'utf8');
    fs.writeFileSync(
      cursorHooksPath,
      JSON.stringify({ version: 1, hooks: { stop: [{ command: 'echo user-hook' }] } }),
      'utf8',
    );

    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      configFilePath: path.join(dir, 'bridge-config.json'),
      persistToDisk: false,
    });
    config.bearerToken = 'pp_secret_token_must_never_leak_m13';

    // 1. 验证 Codex notify 写在根表（首个 [section] 之前）、支持幂等重写入、并保护用户自定义 notify
    const applied = applyAgentIntegration({
      target: 'detected',
      homeDir,
      bridgeRootDir: path.resolve(import.meta.dirname, '..'),
      config,
    });
    expect(applied.map((a) => a.target).sort()).toEqual(['codex', 'cursor']);

    const codexText1 = fs.readFileSync(codexPath, 'utf8');
    expect(codexText1).not.toContain('pp_secret_token_must_never_leak_m13');
    expect(codexText1).toContain('notify = [');
    expect(codexText1.indexOf('notify = [')).toBeLessThan(codexText1.indexOf('[mcp_servers.existing]'));

    // 重复写入幂等：只保留一行 notify 且不重复 section
    applyAgentIntegration({
      target: 'codex',
      homeDir,
      bridgeRootDir: path.resolve(import.meta.dirname, '..'),
      config,
    });
    const codexText2 = fs.readFileSync(codexPath, 'utf8');
    expect(codexText2.match(/agent-notify-hook\.mjs/g)).toHaveLength(1);
    expect(codexText2.match(/\[mcp_servers\.pocket-pet-bridge\]/g)).toHaveLength(1);

    // 若用户已有自定义 notify，严禁覆盖用户配置
    const customTomlPath = path.join(dir, 'custom-codex.toml');
    fs.writeFileSync(
      customTomlPath,
      'model = "gpt-5.4"\nnotify = ["my-custom-notifier"]\n\n[mcp_servers.other]\ncommand = "foo"\n',
      'utf8',
    );
    mergeCodexConfigToml(
      customTomlPath,
      buildCodexMcpTomlBlock({ bridgeRootDir: path.resolve(import.meta.dirname, '..'), config }),
    );
    const customMerged = fs.readFileSync(customTomlPath, 'utf8');
    expect(customMerged).toContain('notify = ["my-custom-notifier"]');
    expect(customMerged).not.toContain('agent-notify-hook.mjs');

    // 验证 Cursor hooks.json 已合并且保留用户原有 hook，零密钥泄露
    const mergedHooks = JSON.parse(fs.readFileSync(cursorHooksPath, 'utf8')) as {
      hooks: { beforeSubmitPrompt: Array<{ command: string }>; stop: Array<{ command: string }> };
    };
    expect(mergedHooks.hooks.beforeSubmitPrompt.some((h) => h.command.includes('agent-notify-hook.mjs'))).toBe(true);
    expect(mergedHooks.hooks.stop.some((h) => h.command === 'echo user-hook')).toBe(true);
    expect(mergedHooks.hooks.stop.some((h) => h.command.includes('agent-notify-hook.mjs'))).toBe(true);
    expect(JSON.stringify(mergedHooks)).not.toContain('pp_secret_token_must_never_leak_m13');

    // 2. 验证 /v1/hooks/agent-notify 兼容 Codex / Cursor / OpenCode 且未鉴权拒绝 401
    const store = new BridgeStore(config);
    const handle = createBridgeServer({ config, store });
    handles.push(handle);
    const auth = { authorization: `Bearer ${config.bearerToken}` };

    expect(
      normalizeAgentNotifyPayload({
        type: 'agent-turn-complete',
        'thread-id': 'th-1',
        'last-assistant-message': '完成单元测试修复',
      }),
    ).toMatchObject({
      agentId: 'codex:th-1',
      source: 'Codex',
      state: 'completed',
    });

    const cursorStart = await handle.app.inject({
      method: 'POST',
      url: '/v1/hooks/agent-notify',
      headers: auth,
      payload: {
        hook_event_name: 'beforeSubmitPrompt',
        conversation_id: 'cur-99',
        prompt: '排查布局溢出并修复',
      },
    });
    expect(cursorStart.statusCode).toBe(200);
    expect(store.listActiveAgents()).toHaveLength(1);
    expect(store.listActiveAgents()[0]!.source).toBe('Cursor');

    const cursorStop = await handle.app.inject({
      method: 'POST',
      url: '/v1/hooks/agent-notify',
      headers: auth,
      payload: {
        hook_event_name: 'stop',
        conversation_id: 'cur-99',
      },
    });
    expect(cursorStop.statusCode).toBe(200);
    expect(store.listActiveAgents()).toHaveLength(0);

    const openCodeRes = handleAgentNotifyHook(store, {
      source: 'OpenCode',
      sessionId: 'oc-7',
      event: 'complete',
      summary: '已完成依赖升级',
      durationSeconds: 120,
    });
    expect(openCodeRes.ok).toBe(true);

    const codexRes = await handle.app.inject({
      method: 'POST',
      url: '/v1/hooks/agent-notify',
      headers: auth,
      payload: {
        type: 'agent-turn-complete',
        'thread-id': 'th-9',
        'last-assistant-message': '已提交本地修复',
        durationSeconds: 45,
      },
    });
    expect(codexRes.statusCode).toBe(200);
    expect(store.getCompanionSummary().today.completedSessions).toBe(3);

    // 3. 验证 /console 控制中心已包含白名单与伴工复盘卡片且绝对不泄露 Token
    const consoleRes = await handle.app.inject({ method: 'GET', url: '/console' });
    expect(consoleRes.statusCode).toBe(200);
    expect(consoleRes.body).toContain('低/中危白名单减噪');
    expect(consoleRes.body).toContain('伴工复盘');
    expect(consoleRes.body).not.toContain('pp_secret_token_must_never_leak_m13');
  });
});
