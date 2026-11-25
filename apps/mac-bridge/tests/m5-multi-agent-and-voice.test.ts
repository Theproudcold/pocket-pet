import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import WebSocket from 'ws';
import { loadOrCreateBridgeConfig } from '../src/config.js';
import { createBridgeServer, type BridgeServerHandle } from '../src/server.js';
import { MacMicRecorder } from '../src/voice/micRecorder.js';
import type { SttProvider } from '../src/voice/sttProvider.js';

const tmpDirs: string[] = [];
const handles: BridgeServerHandle[] = [];

function createTestConfig(bearerToken: string) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-m5-cfg-'));
  tmpDirs.push(dir);
  const config = loadOrCreateBridgeConfig({
    host: '127.0.0.1',
    port: 0,
    configFilePath: path.join(dir, 'bridge-config.json'),
    persistToDisk: false,
  });
  config.bearerToken = bearerToken;
  return config;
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

describe('M5 多 Agent 透视、附注拍板、私网 CORS 与 WS 语音采音', () => {
  it('GET /v1/agents 与 bridge.state 返回全部活跃伴工 Agent 且支持附注拍板落盘', async () => {
    const config = createTestConfig('m5-token-agents');
    const handle = createBridgeServer({ config });
    handles.push(handle);

    handle.store.reportAgentStatus({
      agentId: 'claude-1',
      source: 'Claude Code',
      state: 'working',
      taskSummary: '编写移动端备份编解码',
    });
    handle.store.reportAgentStatus({
      agentId: 'codex-2',
      source: 'Codex',
      state: 'working',
      taskSummary: '校验背屏单文件产物',
    });

    const agentsRes = await handle.app.inject({
      method: 'GET',
      url: '/v1/agents',
      headers: { authorization: 'Bearer m5-token-agents' },
    });
    expect(agentsRes.statusCode).toBe(200);
    const agentsBody = agentsRes.json();
    expect(agentsBody.activeAgents).toHaveLength(2);
    expect(agentsBody.agentBridge.activeCount).toBe(2);

    const stateRes = await handle.app.inject({
      method: 'GET',
      url: '/v1/state',
      headers: { authorization: 'Bearer m5-token-agents' },
    });
    expect(stateRes.statusCode).toBe(200);
    expect(stateRes.json().activeAgents).toHaveLength(2);

    // 创建决策并携带自定义文字附注 voiceNote 拍板
    const created = handle.store.createDecision({
      source: 'Codex',
      riskLevel: 'medium',
      title: '合并测试快照更新',
      summary: '确认更新跨端黄金用例',
    });
    const resolveRes = await handle.app.inject({
      method: 'POST',
      url: '/v1/decisions/resolve',
      headers: { authorization: 'Bearer m5-token-agents' },
      payload: {
        decisionId: created.decisionId,
        outcome: 'approved',
        voiceNote: '先只合并协议相关改动',
        resolvedFrom: 'mobile_app',
        resolvedAt: Date.now(),
      },
    });
    expect(resolveRes.statusCode).toBe(200);
    expect(resolveRes.json().record.resolution.voiceNote).toBe('先只合并协议相关改动');
  });

  it('仅对私网 Origin 返回 CORS 响应头，公网 Origin 不放行', async () => {
    const config = createTestConfig('m5-token-cors');
    const handle = createBridgeServer({ config });
    handles.push(handle);

    const localCors = await handle.app.inject({
      method: 'OPTIONS',
      url: '/v1/state',
      headers: { origin: 'http://localhost:5173' },
    });
    expect(localCors.statusCode).toBe(204);
    expect(localCors.headers['access-control-allow-origin']).toBe('http://localhost:5173');

    const publicCors = await handle.app.inject({
      method: 'GET',
      url: '/health',
      headers: { origin: 'https://evil.example.com' },
    });
    expect(publicCors.statusCode).toBe(200);
    expect(publicCors.headers['access-control-allow-origin']).toBeUndefined();
  });

  it('支持空 Body 触发 /v1/voice/capture-mac（背屏原生通道）及 WS voice.capture_mac 广播', async () => {
    const fakeRecorder = new MacMicRecorder(async (cmd, args) => {
      if (cmd === 'which' && args[0] === 'rec') {
        return { stdout: '/opt/homebrew/bin/rec\n', stderr: '' };
      }
      if (cmd === 'rec') {
        const outputPath = args[7];
        if (!outputPath) throw new Error('missing output path');
        fs.writeFileSync(outputPath, Buffer.from('RIFF0000WAVEfmt ', 'ascii'));
        return { stdout: '', stderr: '' };
      }
      throw new Error(`unexpected cmd: ${cmd}`);
    });
    const fakeStt: SttProvider = {
      kind: 'cloud',
      async isAvailable() {
        return true;
      },
      async transcribe() {
        return { text: '清理一下客厅', provider: 'cloud', durationMs: 10 };
      },
    };

    const config = createTestConfig('m5-token-ws-voice');
    const handle = createBridgeServer({
      config,
      micRecorder: fakeRecorder,
      sttProvider: fakeStt,
    });
    handles.push(handle);
    const { port } = await handle.start();

    // 1. 模拟 Android PocketPetContentProvider 轻 HTTP 空体 POST
    const emptyBodyRes = await handle.app.inject({
      method: 'POST',
      url: '/v1/voice/capture-mac',
      headers: { authorization: 'Bearer m5-token-ws-voice' },
    });
    expect(emptyBodyRes.statusCode).toBe(200);
    expect(emptyBodyRes.json().intent).toMatchObject({ intent: 'pet', action: 'clean' });

    // 2. 通过 WebSocket 首帧 auth 后发送 voice.capture_mac，验证下行 voice.state 与 agent.status(activeAgents)
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws`);
    const events: Array<Record<string, unknown>> = [];
    await new Promise<void>((resolve, reject) => {
      const timeout = setTimeout(() => reject(new Error('WS timeout')), 4000);
      ws.on('open', () => {
        ws.send(JSON.stringify({ type: 'auth', token: 'm5-token-ws-voice' }));
      });
      ws.on('message', (buf) => {
        const msg = JSON.parse(buf.toString('utf8')) as Record<string, unknown>;
        events.push(msg);
        if (msg.type === 'bridge.state') {
          ws.send(JSON.stringify({ type: 'voice.capture_mac', durationSec: 2, petName: '糯米' }));
        }
        if (msg.type === 'voice.state' && msg.intent) {
          clearTimeout(timeout);
          resolve();
        }
      });
      ws.on('error', (err) => {
        clearTimeout(timeout);
        reject(err);
      });
    });
    ws.close();

    const voiceEvent = events.find((e) => e.type === 'voice.state' && e.intent);
    expect(voiceEvent).toBeDefined();
    expect(voiceEvent?.intent).toMatchObject({ intent: 'pet', action: 'clean' });
  });
});
