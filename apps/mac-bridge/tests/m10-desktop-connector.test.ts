import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import type { PocketPetSnapshot } from '@pocket-pet/protocol';
import { REAR_SCREEN_PRESETS } from '@pocket-pet/protocol';
import { afterEach, describe, expect, it } from 'vitest';
import WebSocket from 'ws';
import {
  buildDeepSeekHarnessPatchYaml,
  buildSystemdServiceUnit,
  buildWindowsStartupScript,
  createBridgeServer,
  getDesktopServiceStatus,
  installDesktopService,
  loadOrCreateBridgeConfig,
  MacMicRecorder,
  mergeDeepSeekHarnessPatchFile,
  resolveDeepSeekHarnessConfigPath,
  sanitizeLogMessage,
  uninstallDesktopService,
  VoiceIntentRouter,
  type BridgeServerHandle,
  type BridgeWsServerEvent,
} from '../src/index.js';
import { BridgeStore } from '../src/store.js';

const handles: BridgeServerHandle[] = [];
const tmpDirs: string[] = [];

function createTempDir(prefix: string): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  tmpDirs.push(dir);
  return dir;
}

function createSampleSnapshot(lastTickAt: number, name = '釉丸', level = 6): PocketPetSnapshot {
  return {
    schemaVersion: 1,
    pet: {
      name,
      species: 'youwan',
      stage: 'baby',
      level,
      exp: 120,
      coins: 360,
      skinId: 'ceramic_white',
    },
    stats: {
      hunger: 88,
      hygiene: 92,
      mood: 90,
      health: 95,
      isSick: false,
    },
    expression: 'happy',
    activity: {
      type: 'idle',
      startedAt: lastTickAt,
      endsAt: lastTickAt,
    },
    events: {
      poopCount: 0,
      coinDrop: 0,
      lastTickAt,
    },
    inventory: {
      food: 4,
      snack: 2,
      medicine: 1,
    },
    agentBridge: {
      connected: true,
      activeCount: 1,
      earnedCoinsThisSession: 40,
      updatedAt: lastTickAt,
    },
    pendingDecisions: [],
    voice: {
      status: 'idle',
      route: 'mac_mic',
      silentSubtitleOnly: true,
      updatedAt: lastTickAt,
    },
    calibration: { ...REAR_SCREEN_PRESETS.mi17pro },
  };
}

function waitForWsEvent(
  ws: WebSocket,
  predicate: (event: BridgeWsServerEvent) => boolean,
  timeoutMs = 3_000,
): Promise<BridgeWsServerEvent> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      ws.off('message', onMsg);
      reject(new Error('等待 WebSocket 事件超时'));
    }, timeoutMs);
    const onMsg = (raw: WebSocket.RawData) => {
      const parsed = JSON.parse(raw.toString('utf8')) as BridgeWsServerEvent;
      if (predicate(parsed)) {
        clearTimeout(timer);
        ws.off('message', onMsg);
        resolve(parsed);
      }
    };
    ws.on('message', onMsg);
  });
}

afterEach(async () => {
  while (handles.length > 0) {
    await handles.pop()?.stop();
  }
  while (tmpDirs.length > 0) {
    const dir = tmpDirs.pop();
    if (dir && fs.existsSync(dir)) {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }
});

describe('M10 桌面连接器内置 Web 控制中心、全生态接入、跨平台守护与宠物快照同步', () => {
  it('内置方向 A 控制中心页面零密钥泄露，且 /v1/local-session 严格限制仅本机回环访问', async () => {
    const dir = createTempDir('pocket-pet-console-');
    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      bearerToken: 'pp_console_secret_must_never_inline',
      configFilePath: path.join(dir, 'bridge-config.json'),
      persistToDisk: false,
    });
    const handle = createBridgeServer({ config, homeDir: dir });
    handles.push(handle);

    const htmlRes = await handle.app.inject({ method: 'GET', url: '/console' });
    expect(htmlRes.statusCode).toBe(200);
    expect(htmlRes.headers['content-type']).toContain('text/html');
    expect(htmlRes.body).toContain('Pocket Pet · 桌面连接器');
    expect(htmlRes.body).toContain('#F7F6F2');
    expect(htmlRes.body).not.toContain('pp_console_secret_must_never_inline');

    // 本机回环允许免密拉取控制中心会话
    const localOk = await handle.app.inject({
      method: 'GET',
      url: '/v1/local-session',
      remoteAddress: '127.0.0.1',
    });
    expect(localOk.statusCode).toBe(200);
    expect(localOk.json()).toMatchObject({
      ok: true,
      token: 'pp_console_secret_must_never_inline',
    });

    // 局域网非回环地址禁止访问 /v1/local-session
    const lanBlocked = await handle.app.inject({
      method: 'GET',
      url: '/v1/local-session',
      remoteAddress: '192.168.1.88',
    });
    expect(lanBlocked.statusCode).toBe(403);
    expect(lanBlocked.json()).toMatchObject({ error: 'LOOPBACK_ONLY' });

    // 高清 SVG 二维码需要鉴权且返回有效 SVG
    const qrUnauth = await handle.app.inject({ method: 'GET', url: '/v1/pairing/qr.svg' });
    expect(qrUnauth.statusCode).toBe(401);
    const qrOk = await handle.app.inject({
      method: 'GET',
      url: '/v1/pairing/qr.svg',
      headers: { authorization: 'Bearer pp_console_secret_must_never_inline' },
    });
    expect(qrOk.statusCode).toBe(200);
    expect(qrOk.headers['content-type']).toContain('image/svg+xml');
    expect(qrOk.body).toContain('<svg');

    // CORS 预检必须放行 DELETE 与 PUT（支持控制台忽略待办与同步快照）
    const corsRes = await handle.app.inject({
      method: 'OPTIONS',
      url: '/v1/decisions/test-id',
      headers: { origin: 'http://127.0.0.1:5173' },
    });
    expect(corsRes.statusCode).toBe(204);
    expect(String(corsRes.headers['access-control-allow-methods'])).toContain('DELETE');
    expect(String(corsRes.headers['access-control-allow-methods'])).toContain('PUT');
  });

  it('AI 工具生态接入支持 7 大可配置工具（含 DeepSeek Harness）+ T3 Code 一键安全合并且零明文 Token', async () => {
    const homeDir = createTempDir('pocket-pet-int-');
    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 19412,
      bearerToken: 'pp_never_leak_into_agent_configs',
      configFilePath: path.join(homeDir, '.pocket-pet', 'bridge-config.json'),
      persistToDisk: false,
    });
    const handle = createBridgeServer({
      config,
      homeDir,
      bridgeRootDir: '/tmp/pocket-pet/apps/mac-bridge',
      platform: 'darwin',
      env: {},
      t3SyncActive: true,
    });
    handles.push(handle);
    const auth = { authorization: `Bearer ${config.bearerToken}` };

    // 预先写入既有 OpenCode 与 DeepSeek Harness 默认空模板以校验合并保留
    const opencodePath = path.join(homeDir, '.config', 'opencode', 'opencode.json');
    fs.mkdirSync(path.dirname(opencodePath), { recursive: true });
    fs.writeFileSync(
      opencodePath,
      JSON.stringify({ theme: 'light', mcp: { existing: { type: 'local', command: ['echo'] } } }),
      'utf8',
    );
    const dshPatchPath = path.join(homeDir, '.dsh', 'cordis.patch.yml');
    fs.mkdirSync(path.dirname(dshPatchPath), { recursive: true });
    fs.writeFileSync(dshPatchPath, '# dsh home patch\n[]\n', 'utf8');

    const listBefore = await handle.app.inject({
      method: 'GET',
      url: '/v1/integrations',
      headers: auth,
    });
    expect(listBefore.statusCode).toBe(200);
    expect(listBefore.body).not.toContain('pp_never_leak_into_agent_configs');
    const beforeItems = (listBefore.json() as { integrations: Array<{ id: string; configured: boolean; format: string }> }).integrations;
    expect(beforeItems.map((i) => i.id)).toEqual([
      'claude',
      'codex',
      'cursor',
      'windsurf',
      'opencode',
      'antigravity',
      'deepseek_harness',
      't3_code',
    ]);
    expect(beforeItems.find((i) => i.id === 'deepseek_harness')?.format).toBe('yaml');
    expect(beforeItems.find((i) => i.id === 'deepseek_harness')?.configured).toBe(false);
    expect(beforeItems.find((i) => i.id === 't3_code')?.configured).toBe(true);

    const applyAll = await handle.app.inject({
      method: 'POST',
      url: '/v1/integrations/apply',
      headers: auth,
      payload: { target: 'all' },
    });
    expect(applyAll.statusCode).toBe(200);
    expect(applyAll.body).not.toContain('pp_never_leak_into_agent_configs');

    const opencodeMerged = JSON.parse(fs.readFileSync(opencodePath, 'utf8')) as {
      theme: string;
      mcp: Record<string, unknown>;
    };
    expect(opencodeMerged.theme).toBe('light');
    expect(opencodeMerged.mcp.existing).toBeDefined();
    expect(opencodeMerged.mcp['pocket-pet-bridge']).toBeDefined();
    expect(fs.existsSync(`${opencodePath}.bak`)).toBe(true);

    const dshMerged = fs.readFileSync(dshPatchPath, 'utf8');
    expect(dshMerged).toContain('# dsh home patch');
    expect(dshMerged).not.toMatch(/^\[\]$/m);
    expect(dshMerged).toContain("name: '@deepseek-ai/dsh-mcp-client'");
    expect(dshMerged).toContain("serverName: 'pocket-pet-bridge'");
    expect(dshMerged).not.toContain('pp_never_leak_into_agent_configs');
    expect(fs.existsSync(`${dshPatchPath}.bak`)).toBe(true);

    const diagRes = await handle.app.inject({
      method: 'GET',
      url: '/v1/diagnostics',
      headers: auth,
    });
    expect(diagRes.statusCode).toBe(200);
    expect(diagRes.json().agentIntegrations).toMatchObject({
      claudeConfigured: true,
      codexConfigured: true,
      cursorConfigured: true,
      windsurfConfigured: true,
      opencodeConfigured: true,
      antigravityConfigured: true,
      deepseekHarnessConfigured: true,
      t3SyncActive: true,
    });
  });

  it('DeepSeek Harness cordis.patch.yml 合并保留既有配置与 !!js 标签、支持 DSH_HOME 解析、幂等覆盖且防护行内数组', async () => {
    const homeDir = createTempDir('pocket-pet-dsh-');
    const customDshHome = path.join(homeDir, 'custom-dsh-root');

    // 1. DSH_HOME 环境变量解析（空白回落 ~/.dsh、支持 ~ 前缀与绝对路径）
    expect(resolveDeepSeekHarnessConfigPath(homeDir, {})).toBe(
      path.join(homeDir, '.dsh', 'cordis.patch.yml'),
    );
    expect(resolveDeepSeekHarnessConfigPath(homeDir, { DSH_HOME: '   ' })).toBe(
      path.join(homeDir, '.dsh', 'cordis.patch.yml'),
    );
    expect(resolveDeepSeekHarnessConfigPath(homeDir, { DSH_HOME: '~/my-dsh' })).toBe(
      path.join(homeDir, 'my-dsh', 'cordis.patch.yml'),
    );
    expect(resolveDeepSeekHarnessConfigPath(homeDir, { DSH_HOME: customDshHome })).toBe(
      path.join(customDshHome, 'cordis.patch.yml'),
    );

    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 19412,
      bearerToken: 'pp_dsh_secret_must_never_write',
      configFilePath: path.join(homeDir, '.pocket-pet', 'bridge-config.json'),
      persistToDisk: false,
    });

    // 2. 既有 cordis.patch.yml 含用户注释、!!js 表达式与其他插件时原样保留
    const patchPath = resolveDeepSeekHarnessConfigPath(homeDir, { DSH_HOME: customDshHome });
    fs.mkdirSync(path.dirname(patchPath), { recursive: true });
    fs.writeFileSync(
      patchPath,
      [
        '# 用户自定义 DSH 配置',
        '- insert:',
        '    - id: mcp-memory',
        "      name: '@deepseek-ai/dsh-mcp-client'",
        '      config:',
        '        serverName: memory',
        '        transport: stdio',
        '        command: memorix',
        '        cwd: !!js process.cwd()',
        '',
      ].join('\n'),
      'utf8',
    );

    const yaml1 = buildDeepSeekHarnessPatchYaml({
      bridgeRootDir: '/tmp/pocket-pet/apps/mac-bridge',
      config,
    });
    expect(yaml1).not.toContain('pp_dsh_secret_must_never_write');
    expect(yaml1).toContain('toolCallTimeoutMs: 130000');

    const firstRes = mergeDeepSeekHarnessPatchFile(patchPath, yaml1);
    expect(firstRes.backupPath).toBe(`${patchPath}.bak`);
    const content1 = fs.readFileSync(patchPath, 'utf8');
    expect(content1).toContain('# 用户自定义 DSH 配置');
    expect(content1).toContain('cwd: !!js process.cwd()');
    expect(content1).toContain('id: mcp-pocket-pet-bridge');

    // 3. 更改端口后重复合并必须幂等替换旧块，绝不出现重复 serverName
    config.port = 19888;
    const yaml2 = buildDeepSeekHarnessPatchYaml({
      bridgeRootDir: '/tmp/pocket-pet/apps/mac-bridge',
      config,
    });
    mergeDeepSeekHarnessPatchFile(patchPath, yaml2);
    const content2 = fs.readFileSync(patchPath, 'utf8');
    expect(content2.match(/id: mcp-pocket-pet-bridge/g)).toHaveLength(1);
    expect(content2.match(/serverName: 'pocket-pet-bridge'/g)).toHaveLength(1);
    expect(content2).toContain("POCKET_PET_BRIDGE_URL: 'http://127.0.0.1:19888'");
    expect(content2).toContain('cwd: !!js process.cwd()');

    // 4. 非空行内 YAML 数组应拒绝写入，不破坏原文件且接口返回 400
    const flowHome = createTempDir('pocket-pet-dsh-flow-');
    const flowPatchPath = path.join(flowHome, '.dsh', 'cordis.patch.yml');
    fs.mkdirSync(path.dirname(flowPatchPath), { recursive: true });
    const flowRaw = '[{ id: session-telemetry-otel, disabled: true }]\n';
    fs.writeFileSync(flowPatchPath, flowRaw, 'utf8');

    const flowHandle = createBridgeServer({
      config,
      homeDir: flowHome,
      bridgeRootDir: '/tmp/pocket-pet/apps/mac-bridge',
      platform: 'darwin',
      env: {},
    });
    handles.push(flowHandle);

    const badApply = await flowHandle.app.inject({
      method: 'POST',
      url: '/v1/integrations/apply',
      headers: { authorization: `Bearer ${config.bearerToken}` },
      payload: { target: 'deepseek_harness' },
    });
    expect(badApply.statusCode).toBe(400);
    expect(badApply.json()).toMatchObject({ error: 'INTEGRATION_APPLY_FAILED' });
    expect(fs.readFileSync(flowPatchPath, 'utf8')).toBe(flowRaw);
    expect(fs.existsSync(`${flowPatchPath}.bak`)).toBe(false);
  });

  it('跨平台开机自启（Linux systemd / Windows Startup）与跨平台采音探测正常工作且零密钥落盘', async () => {
    const linuxHome = createTempDir('pocket-pet-linux-svc-');
    const linuxCalls: Array<[string, string[]]> = [];
    const linuxRunner = (cmd: string, args: string[]) => {
      linuxCalls.push([cmd, args]);
      if (args.includes('is-active')) {
        return { ok: true, output: 'active' };
      }
      return { ok: true, output: '' };
    };

    const systemdUnit = buildSystemdServiceUnit({
      nodeExecutable: '/usr/bin/node',
      cliScriptPath: '/opt/pocket-pet/dist/cli.js',
      workingDirectory: '/opt/pocket-pet',
      configFilePath: path.join(linuxHome, '.pocket-pet', 'bridge-config.json'),
      stdoutLogPath: path.join(linuxHome, '.pocket-pet', 'logs', 'mac-bridge.out.log'),
      stderrLogPath: path.join(linuxHome, '.pocket-pet', 'logs', 'mac-bridge.err.log'),
    });
    expect(systemdUnit).toContain('POCKET_PET_BRIDGE_CONFIG=');
    expect(systemdUnit).not.toContain('pp_');

    const linuxInstall = installDesktopService({
      platform: 'linux',
      homeDir: linuxHome,
      env: {},
      nodeExecutable: '/usr/bin/node',
      cliScriptPath: '/opt/pocket-pet/dist/cli.js',
      workingDirectory: '/opt/pocket-pet',
      configFilePath: path.join(linuxHome, '.pocket-pet', 'bridge-config.json'),
      loadNow: true,
      runner: linuxRunner,
    });
    expect(linuxInstall.ok).toBe(true);
    expect(linuxInstall.status.manager).toBe('systemd');
    expect(linuxInstall.status.running).toBe(true);
    expect(fs.existsSync(linuxInstall.status.configPath)).toBe(true);
    expect(linuxCalls.some(([cmd, args]) => cmd === 'systemctl' && args.includes('enable'))).toBe(true);

    const linuxRemoved = uninstallDesktopService({
      platform: 'linux',
      homeDir: linuxHome,
      env: {},
      unloadNow: true,
      runner: linuxRunner,
    });
    expect(linuxRemoved.ok).toBe(true);
    expect(fs.existsSync(linuxInstall.status.configPath)).toBe(false);

    // Windows Startup 脚本生成与安装卸载
    const winHome = createTempDir('pocket-pet-win-svc-');
    const winEnv = { APPDATA: path.join(winHome, 'AppData', 'Roaming') };
    const vbs = buildWindowsStartupScript({
      nodeExecutable: 'C:\\Program Files\\nodejs\\node.exe',
      cliScriptPath: 'C:\\pocket-pet\\dist\\cli.js',
      workingDirectory: 'C:\\pocket-pet',
      configFilePath: 'C:\\Users\\demo\\.pocket-pet\\bridge-config.json',
    });
    expect(vbs).toContain('WScript.Shell');
    expect(vbs).not.toContain('pp_');

    const winInstall = installDesktopService({
      platform: 'win32',
      homeDir: winHome,
      env: winEnv,
      nodeExecutable: 'C:\\Program Files\\nodejs\\node.exe',
      cliScriptPath: 'C:\\pocket-pet\\dist\\cli.js',
      workingDirectory: 'C:\\pocket-pet',
      configFilePath: path.join(winHome, '.pocket-pet', 'bridge-config.json'),
      loadNow: true,
    });
    expect(winInstall.status.manager).toBe('windows_startup');
    expect(fs.existsSync(winInstall.status.configPath)).toBe(true);
    expect(getDesktopServiceStatus({ platform: 'win32', homeDir: winHome, env: winEnv }).installed).toBe(true);

    uninstallDesktopService({ platform: 'win32', homeDir: winHome, env: winEnv });
    expect(fs.existsSync(winInstall.status.configPath)).toBe(false);

    // Windows 采音探测使用 where 且选择 ffmpeg_dshow
    const winRecorder = new MacMicRecorder(async (cmd, args) => {
      if (cmd === 'where' && args[0] === 'ffmpeg') {
        return { stdout: 'C:\\ffmpeg\\bin\\ffmpeg.exe\r\n', stderr: '' };
      }
      throw new Error('not found');
    }, 'win32');
    expect(await winRecorder.detectBackend()).toBe('ffmpeg_dshow');

    // Linux 采音探测选择 ffmpeg_pulse
    const linuxRecorder = new MacMicRecorder(async (cmd, args) => {
      if (cmd === 'which' && args[0] === 'ffmpeg') {
        return { stdout: '/usr/bin/ffmpeg\n', stderr: '' };
      }
      throw new Error('not found');
    }, 'linux');
    expect(await linuxRecorder.detectBackend()).toBe('ffmpeg_pulse');
  });

  it('宠物快照双向同步守住时间戳单调防倒灌、支持 WS 实时广播与重启恢复，且日志严格脱敏', async () => {
    const dir = createTempDir('pocket-pet-sync-');
    const snapshotFilePath = path.join(dir, 'pet-snapshot.json');
    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      bearerToken: 'pp_sync_secret_token_999',
      configFilePath: path.join(dir, 'bridge-config.json'),
      persistToDisk: false,
    });
    const store = new BridgeStore(config, { petSnapshotFilePath: snapshotFilePath });
    const handle = createBridgeServer({ config, store, homeDir: dir });
    handles.push(handle);
    const { port } = await handle.start();
    const auth = {
      authorization: `Bearer ${config.bearerToken}`,
      'content-type': 'application/json',
    };

    // 脱敏校验：严禁日志残留 Bearer / pp_ / sk- / token query
    expect(
      sanitizeLogMessage(
        'Authorization: Bearer pp_abc12345678 sk-secret998877 ?token=pp_xyz98765',
      ),
    ).not.toMatch(/pp_abc|sk-secret|pp_xyz/);

    // 建立 WS 客户端监听实时 pet.snapshot 与 bridge.log 广播
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws`, {
      headers: { authorization: `Bearer ${config.bearerToken}` },
    });
    await waitForWsEvent(ws, (e) => e.type === 'bridge.state');

    const petEventPromise = waitForWsEvent(ws, (e) => e.type === 'pet.snapshot');
    const newerSnap = createSampleSnapshot(1_700_005_000_000, '釉丸', 8);
    const putNewer = await fetch(`http://127.0.0.1:${port}/v1/pet/snapshot`, {
      method: 'PUT',
      headers: auth,
      body: JSON.stringify({ snapshot: newerSnap, source: 'macos_desktop' }),
    });
    expect(putNewer.status).toBe(200);
    const putNewerJson = (await putNewer.json()) as {
      accepted: boolean;
      record: { revision: number; source: string };
    };
    expect(putNewerJson.accepted).toBe(true);
    expect(putNewerJson.record.revision).toBe(1);

    const broadcasted = await petEventPromise;
    expect(broadcasted.type).toBe('pet.snapshot');
    if (broadcasted.type === 'pet.snapshot') {
      expect(broadcasted.record.snapshot.pet.level).toBe(8);
    }

    // 较旧时间戳快照不应覆盖已有较新进度
    const staleSnap = createSampleSnapshot(1_700_001_000_000, '旧釉丸', 3);
    const putStale = await fetch(`http://127.0.0.1:${port}/v1/pet/snapshot`, {
      method: 'PUT',
      headers: auth,
      body: JSON.stringify({ snapshot: staleSnap, source: 'mobile_offline' }),
    });
    expect(putStale.status).toBe(200);
    const staleJson = (await putStale.json()) as {
      accepted: boolean;
      record: { snapshot: PocketPetSnapshot };
    };
    expect(staleJson.accepted).toBe(false);
    expect(staleJson.record.snapshot.pet.level).toBe(8);

    // 较旧时间戳快照若携带离线新明信片与成就，应语义合并保留双端成果并透传 deviceId
    const offlineProgressSnap: PocketPetSnapshot = {
      ...createSampleSnapshot(1_700_002_000_000, '旧名字', 4),
      pet: {
        ...createSampleSnapshot(1_700_002_000_000, '旧名字', 4).pet,
        claimedAchievements: ['travel_card'],
        maxTapCombo: 42,
      },
      postcards: [
        {
          id: 'pc_1700001800000_jingdezhen_kiln',
          destinationId: 'jingdezhen_kiln',
          title: '景德镇 · 清晨柴窑',
          note: '窑火正暖',
          collectedAt: 1_700_001_800_000,
          durationHours: 4,
        },
      ],
    };
    const putMerged = await fetch(`http://127.0.0.1:${port}/v1/pet/snapshot`, {
      method: 'PUT',
      headers: auth,
      body: JSON.stringify({
        snapshot: offlineProgressSnap,
        source: 'android',
        deviceId: 'android-pixel17-abc123',
      }),
    });
    expect(putMerged.status).toBe(200);
    const mergedJson = (await putMerged.json()) as {
      accepted: boolean;
      merged?: boolean;
      record: { deviceId?: string; source: string; snapshot: PocketPetSnapshot };
    };
    expect(mergedJson.accepted).toBe(true);
    expect(mergedJson.merged).toBe(true);
    expect(mergedJson.record.deviceId).toBe('android-pixel17-abc123');
    expect(mergedJson.record.snapshot.pet.name).toBe('釉丸');
    expect(mergedJson.record.snapshot.pet.level).toBe(8);
    expect(mergedJson.record.snapshot.pet.maxTapCombo).toBe(42);
    expect(mergedJson.record.snapshot.pet.claimedAchievements).toContain('travel_card');
    expect(mergedJson.record.snapshot.postcards).toHaveLength(1);

    // 显式 force=true（备份恢复场景）允许覆盖
    const putForced = await fetch(`http://127.0.0.1:${port}/v1/pet/snapshot`, {
      method: 'PUT',
      headers: auth,
      body: JSON.stringify({ snapshot: staleSnap, source: 'backup_restore', force: true }),
    });
    expect(((await putForced.json()) as { accepted: boolean }).accepted).toBe(true);

    // 持久化落盘与重启恢复
    await store.flushPendingPersistence();
    expect(fs.existsSync(snapshotFilePath)).toBe(true);
    const reloadedStore = new BridgeStore(config, { petSnapshotFilePath: snapshotFilePath });
    expect(reloadedStore.getPetSnapshot()?.snapshot.pet.name).toBe('旧釉丸');

    // 日志接口返回脱敏日志且支持清空
    const logsRes = await fetch(`http://127.0.0.1:${port}/v1/logs`, { headers: auth });
    expect(logsRes.status).toBe(200);
    const logsBody = await logsRes.text();
    expect(logsBody).not.toContain('pp_sync_secret_token_999');
    expect((JSON.parse(logsBody) as { logs: unknown[] }).logs.length).toBeGreaterThan(0);

    ws.close();
  });

  it('AI 大模型配置路由支持热更新、0600 落盘、脱敏回显、连通自检与 Ollama/DeepSeek 兼容分流', async () => {
    const dir = createTempDir('pocket-pet-ai-cfg-');
    const cfgPath = path.join(dir, 'bridge-config.json');
    const fakeSecretKey = 'sk-test-ai-secret-99887766';
    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      bearerToken: 'pp_ai_cfg_token_12345',
      configFilePath: cfgPath,
      persistToDisk: true,
    });

    let testCalls = 0;
    const mockTestFetch: typeof fetch = async (input, init) => {
      testCalls++;
      const url = String(input);
      const authHeader = (init?.headers as Record<string, string> | undefined)?.Authorization;
      if (url.includes('invalid.example')) {
        return new Response('unauthorized', { status: 401 });
      }
      expect(url).toMatch(/\/chat\/completions$/);
      if (!url.startsWith('http://127.0.0.1')) {
        expect(authHeader).toBe(`Bearer ${fakeSecretKey}`);
      }
      return new Response(
        JSON.stringify({
          choices: [{ message: { content: '已连通' } }],
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    };

    const handle = createBridgeServer({
      config,
      homeDir: dir,
      persistConfigToDisk: true,
      aiTestFetch: mockTestFetch,
    });
    handles.push(handle);
    const auth = { authorization: `Bearer ${config.bearerToken}` };

    // 1. 初始未配置 API Key 时 llmReady 为 false
    const getInit = await handle.app.inject({
      method: 'GET',
      url: '/v1/ai/config',
      headers: auth,
    });
    expect(getInit.statusCode).toBe(200);
    expect(getInit.json()).toMatchObject({
      ok: true,
      aiConfig: {
        apiKeyConfigured: false,
        llmReady: false,
      },
    });

    // 2. 更新为 DeepSeek 配置：脱敏回显绝不泄露明文密钥，落盘权限 0600 且重启可恢复
    const patchRes = await handle.app.inject({
      method: 'PATCH',
      url: '/v1/ai/config',
      headers: auth,
      payload: {
        baseUrl: 'https://api.deepseek.com/v1/',
        model: 'deepseek-chat',
        apiKey: fakeSecretKey,
      },
    });
    expect(patchRes.statusCode).toBe(200);
    expect(patchRes.body).not.toContain(fakeSecretKey);
    expect(patchRes.json()).toMatchObject({
      ok: true,
      aiConfig: {
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-chat',
        apiKeyConfigured: true,
        apiKeyMasked: 'sk-***7766',
        llmReady: true,
      },
    });

    // 日志、诊断与控制中心 HTML 均严禁出现明文 API Key
    const [diagRes, logsRes, htmlRes] = await Promise.all([
      handle.app.inject({ method: 'GET', url: '/v1/diagnostics', headers: auth }),
      handle.app.inject({ method: 'GET', url: '/v1/logs', headers: auth }),
      handle.app.inject({ method: 'GET', url: '/console' }),
    ]);
    expect(diagRes.body).not.toContain(fakeSecretKey);
    expect(logsRes.body).not.toContain(fakeSecretKey);
    expect(htmlRes.body).not.toContain(fakeSecretKey);
    expect(diagRes.json()).toMatchObject({
      llmConfigured: true,
      llmModel: 'deepseek-chat',
    });

    // 重载磁盘配置可恢复 LLM 参数
    const reloaded = loadOrCreateBridgeConfig({
      configFilePath: cfgPath,
      persistToDisk: true,
    });
    expect(reloaded.llm.baseUrl).toBe('https://api.deepseek.com/v1');
    expect(reloaded.llm.model).toBe('deepseek-chat');
    expect(reloaded.llm.apiKey).toBe(fakeSecretKey);

    // 3. 连通性自检：成功返回延迟与预览，401 返回友好提示
    const okTest = await handle.app.inject({
      method: 'POST',
      url: '/v1/ai/test',
      headers: auth,
      payload: {},
    });
    expect(okTest.statusCode).toBe(200);
    expect(okTest.body).not.toContain(fakeSecretKey);
    expect(okTest.json()).toMatchObject({
      ok: true,
      model: 'deepseek-chat',
      replyPreview: '已连通',
    });
    expect(testCalls).toBe(1);

    const badTest = await handle.app.inject({
      method: 'POST',
      url: '/v1/ai/test',
      headers: auth,
      payload: {
        baseUrl: 'https://invalid.example/v1',
        model: 'deepseek-chat',
      },
    });
    expect(badTest.statusCode).toBe(200);
    expect(badTest.json()).toMatchObject({
      ok: false,
    });

    // 4. 清除 API Key 后切到本机 Ollama（免密钥即可就绪）
    const clearRes = await handle.app.inject({
      method: 'PATCH',
      url: '/v1/ai/config',
      headers: auth,
      payload: {
        baseUrl: 'http://127.0.0.1:11434/v1',
        model: 'qwen2.5:7b',
        clearApiKey: true,
      },
    });
    expect(clearRes.statusCode).toBe(200);
    expect(clearRes.json()).toMatchObject({
      ok: true,
      aiConfig: {
        baseUrl: 'http://127.0.0.1:11434/v1',
        model: 'qwen2.5:7b',
        apiKeyConfigured: false,
        llmReady: true,
      },
    });

    // 5. VoiceIntentRouter 兼容本机 Ollama 免密钥与 400 json_schema 回退，同时严守高危审批红线
    let routerAttempts = 0;
    const router = new VoiceIntentRouter(
      {
        baseUrl: 'http://127.0.0.1:11434/v1',
        model: 'qwen2.5:7b',
        timeoutMs: 5_000,
      },
      async (_url, init) => {
        routerAttempts++;
        const parsedBody = JSON.parse(String(init?.body ?? '{}')) as Record<string, unknown>;
        if ('response_format' in parsedBody) {
          return new Response('json_schema unsupported', { status: 400 });
        }
        return new Response(
          JSON.stringify({
            choices: [
              {
                message: {
                  content:
                    '```json\n{"intent":"decision","action":"approve","decisionId":"dec-high-1","optionId":null,"note":"继续","replyText":"好的"}\n```',
                },
              },
            ],
          }),
          { status: 200, headers: { 'Content-Type': 'application/json' } },
        );
      },
    );
    const routed = await router.route({
      utterance: '同意执行',
      petName: '釉丸',
      pendingDecisions: [
        {
          decisionId: 'dec-high-1',
          source: 'Claude Code',
          kind: 'approval',
          riskLevel: 'high',
          title: '高危命令',
          summary: '测试高危防误触',
          createdAt: 1_700_000_000_000,
          expiresAt: 1_700_003_600_000,
        },
      ],
    });
    expect(routerAttempts).toBe(2);
    expect(routed.intent).toBe('decision');
    expect(routed.action).toBe('note');
    if (routed.intent === 'decision') {
      expect(routed.blockedByRiskPolicy).toBe(true);
    }
  });
});
