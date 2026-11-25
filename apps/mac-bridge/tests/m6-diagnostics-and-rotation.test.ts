import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import WebSocket from 'ws';
import { loadOrCreateBridgeConfig } from '../src/config.js';
import { createHttpMcpBackend } from '../src/mcp/server.js';
import { createBridgeServer, type BridgeServerHandle } from '../src/server.js';
import { VoiceIntentRouter } from '../src/voice/intentRouter.js';
import { MacMicRecorder } from '../src/voice/micRecorder.js';

const tmpDirs: string[] = [];
const handles: BridgeServerHandle[] = [];

function createPersistedTestConfig(bearerToken: string) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-m6-cfg-'));
  tmpDirs.push(dir);
  const configFilePath = path.join(dir, 'bridge-config.json');
  const config = loadOrCreateBridgeConfig({
    host: '127.0.0.1',
    port: 0,
    bearerToken,
    configFilePath,
    persistToDisk: true,
  });
  return { config, configFilePath };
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

describe('M6 可观测诊断、配置热持久化与 Token 安全轮换', () => {
  it('GET /v1/diagnostics 返回完整运行态且绝不泄露任何 Token / 密钥', async () => {
    const { config } = createPersistedTestConfig('secret-diag-token-xyz');
    const fakeRecorder = new MacMicRecorder(async (cmd, args) => {
      if (cmd === 'which' && args[0] === 'rec') {
        return { stdout: '/opt/homebrew/bin/rec\n', stderr: '' };
      }
      throw new Error('not found');
    });
    const handle = createBridgeServer({ config, micRecorder: fakeRecorder });
    handles.push(handle);

    handle.store.reportAgentStatus({
      agentId: 'codex-m6',
      source: 'Codex',
      state: 'working',
      taskSummary: '执行 M6 诊断验证',
    });

    const res = await handle.app.inject({
      method: 'GET',
      url: '/v1/diagnostics',
      headers: { authorization: 'Bearer secret-diag-token-xyz' },
    });
    expect(res.statusCode).toBe(200);
    expect(res.body).not.toContain('secret-diag-token-xyz');
    expect(res.json()).toMatchObject({
      bridgeId: config.bridgeId,
      activeAgentCount: 1,
      pendingDecisionCount: 0,
      recorderBackend: 'sox_rec',
      canCaptureMacMic: true,
      sttProvider: 'cloud',
      silentSubtitleOnly: true,
    });
  });

  it('PATCH /v1/voice/config 开启持久化后写入磁盘，重启加载保留修改', async () => {
    const { config, configFilePath } = createPersistedTestConfig('persist-voice-token');
    const handle = createBridgeServer({ config, persistConfigToDisk: true });
    handles.push(handle);

    const patchRes = await handle.app.inject({
      method: 'PATCH',
      url: '/v1/voice/config',
      headers: { authorization: 'Bearer persist-voice-token' },
      payload: { sttProvider: 'mlx_whisper', silentSubtitleOnly: false },
    });
    expect(patchRes.statusCode).toBe(200);

    const reloaded = loadOrCreateBridgeConfig({
      configFilePath,
      persistToDisk: true,
    });
    expect(reloaded.stt.provider).toBe('mlx_whisper');
    expect(reloaded.voice.silentSubtitleOnly).toBe(false);
  });

  it('POST /v1/pairing/rotate 立即吊销旧 Token、断开旧 WS 并持久化新凭据', async () => {
    const { config, configFilePath } = createPersistedTestConfig('old-token-before-rotate');
    const handle = createBridgeServer({ config, persistConfigToDisk: true });
    handles.push(handle);
    const { port } = await handle.start();

    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws`, {
      headers: { authorization: 'Bearer old-token-before-rotate' },
    });
    const closedPromise = new Promise<number>((resolve) => {
      ws.once('close', (code) => resolve(code));
    });
    await new Promise<void>((resolve, reject) => {
      ws.once('message', () => resolve());
      ws.once('error', reject);
    });

    const rotateRes = await handle.app.inject({
      method: 'POST',
      url: '/v1/pairing/rotate',
      headers: { authorization: 'Bearer old-token-before-rotate' },
    });
    expect(rotateRes.statusCode).toBe(200);
    const rotateBody = rotateRes.json() as {
      ok: boolean;
      payload: { token: string };
      pairingUri: string;
    };
    const nextToken = rotateBody.payload.token;
    expect(nextToken).not.toBe('old-token-before-rotate');
    expect(rotateBody.pairingUri).toContain(encodeURIComponent(nextToken));

    // 旧 WebSocket 应被服务端以 4008 关闭
    expect(await closedPromise).toBe(4008);

    // 旧 Token 立刻失效 (401)，新 Token 立即可用 (200)
    const oldCheck = await handle.app.inject({
      method: 'GET',
      url: '/v1/state',
      headers: { authorization: 'Bearer old-token-before-rotate' },
    });
    expect(oldCheck.statusCode).toBe(401);

    const newCheck = await handle.app.inject({
      method: 'GET',
      url: '/v1/state',
      headers: { authorization: `Bearer ${nextToken}` },
    });
    expect(newCheck.statusCode).toBe(200);

    // 磁盘配置文件已落盘新 Token
    const persisted = JSON.parse(fs.readFileSync(configFilePath, 'utf8')) as {
      bearerToken: string;
    };
    expect(persisted.bearerToken).toBe(nextToken);
  });

  it('环境变量显式传 cloud / false 时可正确覆盖磁盘持久化的 mlx_whisper 与 ttsEnabled', () => {
    const { configFilePath } = createPersistedTestConfig('env-override-token');
    fs.writeFileSync(
      configFilePath,
      JSON.stringify({
        bridgeId: 'bridge-env-test',
        bearerToken: 'env-override-token',
        port: 18765,
        sttProvider: 'mlx_whisper',
        silentSubtitleOnly: false,
        ttsEnabled: true,
      }),
      'utf8',
    );

    const prevStt = process.env.POCKET_PET_STT_PROVIDER;
    const prevTts = process.env.POCKET_PET_TTS_ENABLED;
    try {
      process.env.POCKET_PET_STT_PROVIDER = 'cloud';
      process.env.POCKET_PET_TTS_ENABLED = 'false';
      const loaded = loadOrCreateBridgeConfig({
        configFilePath,
        persistToDisk: true,
      });
      expect(loaded.stt.provider).toBe('cloud');
      expect(loaded.voice.ttsEnabled).toBe(false);
    } finally {
      if (prevStt === undefined) delete process.env.POCKET_PET_STT_PROVIDER;
      else process.env.POCKET_PET_STT_PROVIDER = prevStt;
      if (prevTts === undefined) delete process.env.POCKET_PET_TTS_ENABLED;
      else process.env.POCKET_PET_TTS_ENABLED = prevTts;
    }
  });

  it('语音意图风控同时拦截 high/critical 多选任务的口述 select，防止绕过确认红线', async () => {
    const router = new VoiceIntentRouter({
      baseUrl: 'https://api.openai.com/v1',
      model: 'gpt-4o-mini',
      timeoutMs: 5000,
    });
    const now = Date.now();
    const highChoice = {
      decisionId: 'dec-high-choice',
      source: 'Codex',
      kind: 'choice' as const,
      riskLevel: 'high' as const,
      title: '选择数据库迁移方案',
      summary: '涉及生产表结构变更',
      options: [
        { id: 'opt-1', label: '立即执行', recommended: true },
        { id: 'opt-2', label: '延后处理' },
      ],
      createdAt: now,
      expiresAt: now + 60_000,
    };

    const byIndex = await router.route({
      utterance: '选第一个方案',
      pendingDecisions: [highChoice],
    });
    expect(byIndex.intent).toBe('decision');
    if (byIndex.intent === 'decision') {
      expect(byIndex.action).toBe('note');
      expect(byIndex.blockedByRiskPolicy).toBe(true);
    }

    const byApprove = await router.route({
      utterance: '同意按推荐执行',
      pendingDecisions: [highChoice],
    });
    expect(byApprove.intent).toBe('decision');
    if (byApprove.intent === 'decision') {
      expect(byApprove.action).toBe('note');
      expect(byApprove.blockedByRiskPolicy).toBe(true);
    }
  });

  it('createHttpMcpBackend 传入动态 Token 读取器时在 Token 轮换后仍可继续请求', async () => {
    const { config } = createPersistedTestConfig('mcp-token-v1');
    const handle = createBridgeServer({ config, persistConfigToDisk: true });
    handles.push(handle);
    const { port } = await handle.start();

    let currentToken = 'mcp-token-v1';
    const backend = createHttpMcpBackend(
      `http://127.0.0.1:${port}`,
      () => currentToken,
    );
    expect(await backend.listPendingDecisions()).toEqual([]);

    const rotateRes = await handle.app.inject({
      method: 'POST',
      url: '/v1/pairing/rotate',
      headers: { authorization: 'Bearer mcp-token-v1' },
    });
    currentToken = (rotateRes.json() as { payload: { token: string } }).payload.token;

    expect(await backend.listPendingDecisions()).toEqual([]);
  });
});
