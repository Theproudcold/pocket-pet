import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import WebSocket from 'ws';
import {
  buildPairingInfo,
  createBridgeServer,
  isPrivateOrLoopbackIp,
  loadOrCreateBridgeConfig,
  renderPairingQrTerminal,
  type BridgeServerHandle,
  type BridgeWsServerEvent,
} from '../src/index.js';

function createTestConfig() {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-bridge-test-'));
  const configFilePath = path.join(tmpDir, 'bridge-config.json');
  const config = loadOrCreateBridgeConfig({
    host: '127.0.0.1',
    port: 0,
    configFilePath,
    persistToDisk: true,
  });
  return { config, tmpDir, configFilePath };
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

describe('mac-bridge 核心安全、决策协调与 WebSocket 双向通道', () => {
  const handles: BridgeServerHandle[] = [];
  const tempDirs: string[] = [];

  afterEach(async () => {
    while (handles.length > 0) {
      await handles.pop()!.stop();
    }
    while (tempDirs.length > 0) {
      fs.rmSync(tempDirs.pop()!, { recursive: true, force: true });
    }
  });

  it('仅允许局域网、回环与 Tailscale 私网地址，并自动生成持久化 Bearer Token 与配对二维码', async () => {
    expect(isPrivateOrLoopbackIp('127.0.0.1')).toBe(true);
    expect(isPrivateOrLoopbackIp('192.168.1.24')).toBe(true);
    expect(isPrivateOrLoopbackIp('10.0.0.8')).toBe(true);
    expect(isPrivateOrLoopbackIp('172.16.5.9')).toBe(true);
    expect(isPrivateOrLoopbackIp('100.88.12.34')).toBe(true);
    expect(isPrivateOrLoopbackIp('8.8.8.8')).toBe(false);
    expect(isPrivateOrLoopbackIp('1.1.1.1')).toBe(false);

    const { config, tmpDir, configFilePath } = createTestConfig();
    tempDirs.push(tmpDir);

    expect(config.bearerToken.startsWith('pp_')).toBe(true);
    expect(fs.existsSync(configFilePath)).toBe(true);

    // 再次加载应复用同一随机 Token，不会每次重启失效
    const reloaded = loadOrCreateBridgeConfig({ configFilePath, persistToDisk: true });
    expect(reloaded.bearerToken).toBe(config.bearerToken);
    expect(reloaded.bridgeId).toBe(config.bridgeId);

    const { pairingUri, payload } = buildPairingInfo(config, 18765);
    expect(pairingUri).toContain('pocketpet://pair?');
    expect(pairingUri).toContain(encodeURIComponent(config.bearerToken));
    expect(payload.wsPath).toBe('/ws');

    const qr = await renderPairingQrTerminal(pairingUri);
    expect(qr.length).toBeGreaterThan(20);
  });

  it('HTTP 接口强制校验 Bearer Token，同时 /health 无需鉴权', async () => {
    const { config, tmpDir } = createTestConfig();
    tempDirs.push(tmpDir);

    const handle = createBridgeServer({ config });
    handles.push(handle);
    const { port } = await handle.start();
    const baseUrl = `http://127.0.0.1:${port}`;

    const healthRes = await fetch(`${baseUrl}/health`);
    expect(healthRes.status).toBe(200);
    const health = (await healthRes.json()) as { ok: boolean };
    expect(health.ok).toBe(true);

    const unauthRes = await fetch(`${baseUrl}/v1/state`);
    expect(unauthRes.status).toBe(401);

    const wrongRes = await fetch(`${baseUrl}/v1/state`, {
      headers: { Authorization: 'Bearer wrong-token' },
    });
    expect(wrongRes.status).toBe(401);

    const okRes = await fetch(`${baseUrl}/v1/state`, {
      headers: { Authorization: `Bearer ${config.bearerToken}` },
    });
    expect(okRes.status).toBe(200);
  });

  it('支持决策建单、选项自动压缩、背屏 PetAction 整包回执兼容与一次性防重放', async () => {
    const { config, tmpDir } = createTestConfig();
    tempDirs.push(tmpDir);

    const handle = createBridgeServer({ config });
    handles.push(handle);
    const { port } = await handle.start();
    const baseUrl = `http://127.0.0.1:${port}`;
    const authHeaders = {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${config.bearerToken}`,
    };

    // 创建 4 个长选项的多选决策，应自动裁剪为 3 项且每项 <= 12 字
    const createRes = await fetch(`${baseUrl}/v1/decisions`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({
        source: 'T3 Code',
        title: '选择背屏构建模式',
        summary: '请挑选一个默认打包策略',
        riskLevel: 'medium',
        options: [
          { id: 'o1', label: '单文件内联且开启离线缓存极速加载', recommended: true },
          { id: 'o2', label: '分包按需加载' },
          { id: 'o3', label: '纯静态降级模式' },
          { id: 'o4', label: '第四个应被裁剪' },
        ],
      }),
    });
    expect(createRes.status).toBe(201);
    const { decision } = (await createRes.json()) as {
      decision: { decisionId: string; options: Array<{ id: string; label: string }> };
    };
    expect(decision.options).toHaveLength(3);
    expect(decision.options[0]!.label.length).toBeLessThanOrEqual(12);

    // 模拟 Android PocketPetContentProvider 息屏直回（发送完整 PetAction JSON）
    const resolveRes = await fetch(`${baseUrl}/v1/decisions/resolve`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({
        type: 'resolve_decision',
        resolution: {
          decisionId: decision.decisionId,
          outcome: 'selected',
          selectedOptionId: 'o1',
          resolvedFrom: 'rearscreen',
          resolvedAt: Date.now(),
        },
      }),
    });
    expect(resolveRes.status).toBe(200);

    // 同一 decisionId 再次提交必须返回 409 防重放
    const replayRes = await fetch(`${baseUrl}/v1/decisions/resolve`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({
        decisionId: decision.decisionId,
        outcome: 'selected',
        selectedOptionId: 'o2',
        resolvedFrom: 'mobile_app',
        resolvedAt: Date.now(),
      }),
    });
    expect(replayRes.status).toBe(409);
  });

  it('严守安全红线：critical 极高危任务禁止在背屏直接批准，背屏延后后可由主屏审阅批准', async () => {
    const { config, tmpDir } = createTestConfig();
    tempDirs.push(tmpDir);

    const handle = createBridgeServer({ config });
    handles.push(handle);
    const { port } = await handle.start();
    const baseUrl = `http://127.0.0.1:${port}`;
    const authHeaders = {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${config.bearerToken}`,
    };

    const createRes = await fetch(`${baseUrl}/v1/decisions`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({
        source: 'Codex',
        title: '强制重置远端分支',
        summary: '将覆盖远端历史提交',
        riskLevel: 'critical',
        commandPreview: 'git push --force origin release',
      }),
    });
    const { decision } = (await createRes.json()) as { decision: { decisionId: string } };

    // 1. 背屏直接批准必须被 403 拦截
    const rearApprove = await fetch(`${baseUrl}/v1/decisions/resolve`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({
        decisionId: decision.decisionId,
        outcome: 'approved',
        resolvedFrom: 'rearscreen',
        resolvedAt: Date.now(),
      }),
    });
    expect(rearApprove.status).toBe(403);

    // 2. 背屏点击「稍后在主屏审阅」后，任务仍保留在主屏未决队列中
    const rearDefer = await fetch(`${baseUrl}/v1/decisions/resolve`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({
        decisionId: decision.decisionId,
        outcome: 'deferred',
        resolvedFrom: 'rearscreen',
        resolvedAt: Date.now(),
      }),
    });
    expect(rearDefer.status).toBe(200);
    const deferBody = (await rearDefer.json()) as { deferredForMainScreen: boolean };
    expect(deferBody.deferredForMainScreen).toBe(true);
    expect(handle.store.listPendingDecisions()).toHaveLength(1);

    // 3. 主屏审阅后批准成功
    const mobileApprove = await fetch(`${baseUrl}/v1/decisions/resolve`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({
        decisionId: decision.decisionId,
        outcome: 'approved',
        resolvedFrom: 'mobile_app',
        resolvedAt: Date.now(),
      }),
    });
    expect(mobileApprove.status).toBe(200);
    expect(handle.store.listPendingDecisions()).toHaveLength(0);
  });

  it('WebSocket 支持首帧鉴权、实时接收待拍板推送并反向提交拍板唤醒长轮询', async () => {
    const { config, tmpDir } = createTestConfig();
    tempDirs.push(tmpDir);

    const handle = createBridgeServer({ config });
    handles.push(handle);
    const { port } = await handle.start();
    const baseUrl = `http://127.0.0.1:${port}`;
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws`);

    await new Promise<void>((resolve) => ws.once('open', () => resolve()));
    const authOkPromise = waitForWsEvent(ws, (e) => e.type === 'auth.ok');
    const statePromise = waitForWsEvent(ws, (e) => e.type === 'bridge.state');
    ws.send(JSON.stringify({ type: 'auth', token: config.bearerToken }));
    await authOkPromise;
    await statePromise;

    // 发起长轮询创建决策请求，同时通过 WS 捕获推送并立即拍板
    const createdPromise = waitForWsEvent(ws, (e) => e.type === 'decision.created');
    const waitFetch = fetch(`${baseUrl}/v1/decisions?wait=true&timeoutMs=5000`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${config.bearerToken}`,
      },
      body: JSON.stringify({
        source: 'Codex',
        title: '运行全量回归测试？',
        summary: '执行 pnpm verify 检查双端一致性',
        riskLevel: 'low',
      }),
    });

    const createdEvent = await createdPromise;
    expect(createdEvent.type).toBe('decision.created');
    if (createdEvent.type !== 'decision.created') throw new Error('unexpected');

    ws.send(
      JSON.stringify({
        type: 'resolve_decision',
        resolution: {
          decisionId: createdEvent.decision.decisionId,
          outcome: 'approved',
          resolvedFrom: 'mobile_app',
          resolvedAt: Date.now(),
        },
      }),
    );

    const waitRes = await waitFetch;
    const waitJson = (await waitRes.json()) as {
      resolved: boolean;
      resolution: { outcome: string; resolvedFrom: string };
    };
    expect(waitJson.resolved).toBe(true);
    expect(waitJson.resolution.outcome).toBe('approved');
    expect(waitJson.resolution.resolvedFrom).toBe('mobile_app');

    ws.close();
  });
});
