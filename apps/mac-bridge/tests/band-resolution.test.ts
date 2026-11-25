import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import {
  createBridgeServer,
  loadOrCreateBridgeConfig,
  type BridgeServerHandle,
} from '../src/index.js';

describe('mac-bridge 小米手环（resolvedFrom: band）决策回执与安全红线', () => {
  const handles: BridgeServerHandle[] = [];
  const tempDirs: string[] = [];

  afterEach(async () => {
    while (handles.length > 0) {
      const h = handles.pop();
      if (h) await h.stop();
    }
    while (tempDirs.length > 0) {
      const d = tempDirs.pop();
      if (d) fs.rmSync(d, { recursive: true, force: true });
    }
  });

  async function boot() {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-band-test-'));
    tempDirs.push(tmpDir);
    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      configFilePath: path.join(tmpDir, 'bridge-config.json'),
      persistToDisk: false,
    });
    const handle = await createBridgeServer({ config });
    handles.push(handle);
    return { app: handle.app, token: config.bearerToken };
  }

  it('允许小米手环批准 low/high 风险任务并记录 resolvedFrom=band', async () => {
    const { app, token } = await boot();
    const createRes = await app.inject({
      method: 'POST',
      url: '/v1/decisions',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        decisionId: 'dec-band-ok',
        source: 'Claude Code',
        kind: 'approval',
        riskLevel: 'high',
        title: '推送分支到远端？',
        summary: '包含 2 个已测试提交',
      },
    });
    expect(createRes.statusCode).toBe(201);

    const resolveRes = await app.inject({
      method: 'POST',
      url: '/v1/decisions/resolve',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        decisionId: 'dec-band-ok',
        outcome: 'approved',
        resolvedFrom: 'band',
        resolvedAt: Date.now(),
      },
    });
    expect(resolveRes.statusCode).toBe(200);
    const body = resolveRes.json() as {
      ok: boolean;
      record: { resolution: { resolvedFrom: string; outcome: string } };
    };
    expect(body.ok).toBe(true);
    expect(body.record.resolution.resolvedFrom).toBe('band');
    expect(body.record.resolution.outcome).toBe('approved');
  });

  it('服务端硬拦截小米手环直接批准 critical 极高危任务（返回 403）', async () => {
    const { app, token } = await boot();
    await app.inject({
      method: 'POST',
      url: '/v1/decisions',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        decisionId: 'dec-band-crit',
        source: 'T3 Code',
        kind: 'approval',
        riskLevel: 'critical',
        title: '删除生产快照？',
        summary: '不可逆危险操作',
      },
    });

    const approveRes = await app.inject({
      method: 'POST',
      url: '/v1/decisions/resolve',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        decisionId: 'dec-band-crit',
        outcome: 'approved',
        resolvedFrom: 'band',
        resolvedAt: Date.now(),
      },
    });
    expect(approveRes.statusCode).toBe(403);
    expect(approveRes.json().error).toBe('CRITICAL_REQUIRES_MAIN_SCREEN');

    // 允许手环将 critical 标记为 deferred（稍后回主屏审阅），不终结待办
    const deferRes = await app.inject({
      method: 'POST',
      url: '/v1/decisions/resolve',
      headers: { authorization: `Bearer ${token}` },
      payload: {
        decisionId: 'dec-band-crit',
        outcome: 'deferred',
        resolvedFrom: 'band',
        resolvedAt: Date.now(),
      },
    });
    expect(deferRes.statusCode).toBe(200);
    expect(deferRes.json().deferredForMainScreen).toBe(true);
  });
});
