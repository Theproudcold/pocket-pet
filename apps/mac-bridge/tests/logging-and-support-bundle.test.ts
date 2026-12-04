import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterEach, describe, expect, it } from 'vitest';
import WebSocket from 'ws';
import {
  buildBridgeSupportBundle,
  createBridgeServer,
  formatBridgeSupportSummary,
  loadOrCreateBridgeConfig,
  RotatingJsonlLogSink,
  sanitizeLogFields,
  sanitizeLogText,
  type BridgeServerHandle,
} from '../src/index.js';
import { BridgeStore } from '../src/store.js';

const handles: BridgeServerHandle[] = [];
const tmpDirs: string[] = [];

function createTempDir(prefix: string): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  tmpDirs.push(dir);
  return dir;
}

afterEach(async () => {
  while (handles.length > 0) {
    const h = handles.pop();
    if (h) await h.stop();
  }
  while (tmpDirs.length > 0) {
    const dir = tmpDirs.pop();
    if (dir && fs.existsSync(dir)) {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }
});

describe('mac-bridge 脱敏滚动日志与排查包系统', () => {
  it('与 packages/protocol/log-sanitizer-cases.json 跨语言脱敏契约 100% 一致', () => {
    const goldenPath = path.resolve(
      path.dirname(fileURLToPath(import.meta.url)),
      '../../../packages/protocol/log-sanitizer-cases.json',
    );
    const parsed = JSON.parse(fs.readFileSync(goldenPath, 'utf8')) as {
      cases: Array<{
        name: string;
        input: string;
        expected: string;
        maxLength?: number;
      }>;
    };
    expect(parsed.cases.length).toBeGreaterThan(0);

    for (const testCase of parsed.cases) {
      const actual =
        typeof testCase.maxLength === 'number'
          ? sanitizeLogText(testCase.input, testCase.maxLength)
          : sanitizeLogText(testCase.input);
      expect(actual, `Golden 样本不匹配: ${testCase.name}`).toBe(testCase.expected);
    }
  });

  it('双层脱敏覆盖各类密钥、Query 参数、JSON 内联密钥、OS 用户名路径及环引用', () => {
    const fakeBearer = ['Bearer ', 'abc1234567890XYZ'].join('');
    const fakePp = ['pp_', 'dummy_token_123456'].join('');
    const fakeSk = ['sk-', 'proj_dummy_abcdef123456'].join('');
    const fakeAiza = ['AIza', 'DummyApiKeyValue1234567890'].join('');
    const fakeGhp = ['ghp_', 'DummyGitHubToken1234567890'].join('');
    const fakeGsk = ['gsk_', 'DummyGroqToken1234567890'].join('');
    const fakeSlack = ['xoxb-', '12345-67890-abcdef'].join('');

    const raw = [
      `auth=${fakeBearer}`,
      `pair=${fakePp}`,
      `openai=${fakeSk}`,
      `google=${fakeAiza}`,
      `github=${fakeGhp}`,
      `groq=${fakeGsk}`,
      `slack=${fakeSlack}`,
      'url=https://192.168.1.2:18765/pair?token=my_secret_query&foo=bar',
      'json={"bearerToken":"raw_secret_val","apiKey":"key_val_123"}',
      'mac=/Users/alice/.pocket-pet/bridge.jsonl',
      'linux=/home/bob/.config/app.json',
      'win=C:\\Users\\charlie\\AppData\\Local\\PocketPet\\logs',
    ].join(' | ');

    const cleaned = sanitizeLogText(raw, 5000);
    expect(cleaned).not.toContain('abc1234567890XYZ');
    expect(cleaned).not.toContain('dummy_token_123456');
    expect(cleaned).not.toContain('proj_dummy_abcdef123456');
    expect(cleaned).not.toContain('DummyApiKeyValue1234567890');
    expect(cleaned).not.toContain('DummyGitHubToken1234567890');
    expect(cleaned).not.toContain('DummyGroqToken1234567890');
    expect(cleaned).not.toContain('12345-67890-abcdef');
    expect(cleaned).not.toContain('my_secret_query');
    expect(cleaned).not.toContain('raw_secret_val');
    expect(cleaned).not.toContain('key_val_123');
    expect(cleaned).not.toContain('alice');
    expect(cleaned).not.toContain('bob');
    expect(cleaned).not.toContain('charlie');
    expect(cleaned).toContain('/Users/<USER>');
    expect(cleaned).toContain('/home/<USER>');
    expect(cleaned).toContain('C:\\Users\\<USER>');
    expect(cleaned).toContain('?token=***REDACTED***&foo=bar');

    const longStr = 'A'.repeat(1500);
    expect(sanitizeLogText(longStr).length).toBeLessThan(1050);

    const cyclic: Record<string, unknown> = { ok: true };
    cyclic.self = cyclic;
    const fields = sanitizeLogFields({
      apiKey: 'secret-value',
      nested: {
        authorization: 'Bearer hidden',
        stack: 'S'.repeat(4200),
      },
      cyclic,
      err: new Error(`Failed with ${fakeSk}`),
    });
    expect(fields?.apiKey).toBe('***REDACTED***');
    expect((fields?.nested as Record<string, unknown>).authorization).toBe('***REDACTED***');
    expect(String((fields?.nested as Record<string, unknown>).stack).length).toBeGreaterThan(3900);
    expect(String((fields?.nested as Record<string, unknown>).stack)).toContain('…(truncated)');
    expect((fields?.cyclic as Record<string, unknown>).self).toBe('[Circular]');
    expect((fields?.err as Record<string, unknown>).message).not.toContain('proj_dummy');
  });

  it('RotatingJsonlLogSink 支持跨轮转文件落盘、跨实例恢复、条件过滤与清空', async () => {
    const dir = createTempDir('pp-log-sink-');
    const logPath = path.join(dir, 'bridge.jsonl');
    const sink = new RotatingJsonlLogSink({
      filePath: logPath,
      maxBytes: 4096,
      maxFiles: 2,
    });

    for (let i = 1; i <= 60; i++) {
      sink.append({
        id: i,
        timestamp: 1_700_000_000_000 + i * 1000,
        level: i % 10 === 0 ? 'error' : i % 3 === 0 ? 'warn' : 'info',
        category: i % 2 === 0 ? 'http' : 'voice',
        message: `测试日志第 ${i} 条 - ${'X'.repeat(160)}`,
        sessionId: 'sess01',
        source: 'mac-bridge',
      });
    }
    await sink.flush();

    expect(fs.existsSync(logPath)).toBe(true);
    expect(fs.existsSync(path.join(dir, 'bridge.1.jsonl'))).toBe(true);

    // 新建 sink 实例模拟重启后恢复跨归档读取
    const readerSink = new RotatingJsonlLogSink({
      filePath: logPath,
      maxBytes: 4096,
      maxFiles: 2,
    });
    const all = readerSink.readEntries({ limit: 100 });
    expect(all.length).toBeGreaterThan(20);
    expect(all[0]!.id).toBe(60);

    const errorsOnly = readerSink.readEntries({ minLevel: 'error', limit: 20 });
    expect(errorsOnly.length).toBeGreaterThan(0);
    expect(errorsOnly.every((e) => e.level === 'error')).toBe(true);

    const searchRes = readerSink.readEntries({ search: '第 60 条', category: 'http' });
    expect(searchRes).toHaveLength(1);

    await readerSink.clear();
    expect(fs.existsSync(logPath)).toBe(false);
    expect(fs.existsSync(path.join(dir, 'bridge.1.jsonl'))).toBe(false);
  });

  it('server 捕获 HTTP 异常/WS 鉴权失败，支持级别热切、防自激循环与导出零明文凭据排查包', async () => {
    const dir = createTempDir('pp-bridge-logs-');
    const cfgPath = path.join(dir, 'bridge-config.json');
    const logDir = path.join(dir, 'logs');
    const logPath = path.join(logDir, 'bridge.jsonl');

    const secretToken = ['pp_', 'unit_test_secret_token_9988'].join('');
    const secretLlmKey = ['sk-', 'unit_test_llm_key_776655'].join('');
    const config = loadOrCreateBridgeConfig({
      configFilePath: cfgPath,
      host: '127.0.0.1',
      port: 0,
      bearerToken: secretToken,
      persistToDisk: true,
    });
    config.llm.apiKey = secretLlmKey;
    config.stt.cloudApiKey = secretLlmKey;

    // 预置含敏感值和中文的辅助进程日志尾部
    fs.mkdirSync(logDir, { recursive: true });
    fs.writeFileSync(
      path.join(logDir, 'mac-bridge.err.log'),
      `连接错误 Authorization: Bearer ${secretToken} 路径 /Users/tester/workspace\n`,
      'utf8',
    );

    const store = new BridgeStore(config, {
      logFilePath: logPath,
      minLogLevel: 'info',
    });
    const handle = createBridgeServer({ config, store, homeDir: dir });
    handles.push(handle);
    const started = await handle.start();
    const auth = { authorization: `Bearer ${secretToken}` };

    // 1. 触发 401 未鉴权异常 -> 写入 warn('http')
    const unauth = await handle.app.inject({ method: 'GET', url: '/v1/state' });
    expect(unauth.statusCode).toBe(401);

    // 2. WebSocket 错误 token 鉴权失败 -> 写入 warn('ws')
    await new Promise<void>((resolve) => {
      const ws = new WebSocket(`ws://127.0.0.1:${started.port}/ws`);
      ws.on('open', () => {
        ws.send(JSON.stringify({ type: 'auth', token: 'wrong-token' }));
      });
      ws.on('close', () => resolve());
    });

    // 3. 查询 /v1/logs 不得产生自激循环（多次调用日志总数不变）
    const logsFirst = await handle.app.inject({
      method: 'GET',
      url: '/v1/logs?limit=50',
      headers: auth,
    });
    expect(logsFirst.statusCode).toBe(200);
    const firstList = (logsFirst.json() as { logs: unknown[] }).logs;

    const logsSecond = await handle.app.inject({
      method: 'GET',
      url: '/v1/logs?limit=50',
      headers: auth,
    });
    expect(logsSecond.statusCode).toBe(200);
    const secondList = (logsSecond.json() as { logs: unknown[] }).logs;
    expect(secondList.length).toBe(firstList.length);

    // 4. PATCH /v1/logs/level 非法值返回 400，合法热切为 debug 后 2xx 请求被记录
    const badLevel = await handle.app.inject({
      method: 'PATCH',
      url: '/v1/logs/level',
      headers: auth,
      payload: { level: 'trace' },
    });
    expect(badLevel.statusCode).toBe(400);

    const setDebug = await handle.app.inject({
      method: 'PATCH',
      url: '/v1/logs/level',
      headers: auth,
      payload: { level: 'debug' },
    });
    expect(setDebug.statusCode).toBe(200);
    expect((setDebug.json() as { logLevel: string }).logLevel).toBe('debug');

    const stateOk = await handle.app.inject({
      method: 'GET',
      url: '/v1/state',
      headers: auth,
    });
    expect(stateOk.statusCode).toBe(200);

    const debugLogsRes = await handle.app.inject({
      method: 'GET',
      url: '/v1/logs?limit=50&level=debug',
      headers: auth,
    });
    const debugLogs = (debugLogsRes.json() as { logs: Array<{ level: string; category: string; message: string }> }).logs;
    expect(debugLogs.some((l) => l.level === 'debug' && l.category === 'http' && l.message.includes('/v1/state'))).toBe(true);
    expect(debugLogs.some((l) => l.level === 'warn' && l.category === 'ws')).toBe(true);

    // 5. 导出 JSON 与 text 排查包，严格验证零明文密钥泄露
    const exportJsonRes = await handle.app.inject({
      method: 'GET',
      url: '/v1/logs/export',
      headers: auth,
    });
    expect(exportJsonRes.statusCode).toBe(200);
    expect(exportJsonRes.body).not.toContain(secretToken);
    expect(exportJsonRes.body).not.toContain(secretLlmKey);
    expect(exportJsonRes.body).not.toContain('/Users/tester');
    const parsedExport = exportJsonRes.json() as {
      schemaVersion: number;
      auxiliaryLogTails: { stderr?: string };
      logs: unknown[];
    };
    expect(parsedExport.schemaVersion).toBe(1);
    expect(parsedExport.auxiliaryLogTails.stderr).toContain('/Users/<USER>');
    expect(parsedExport.logs.length).toBeGreaterThan(0);

    const exportTextRes = await handle.app.inject({
      method: 'GET',
      url: '/v1/logs/export?format=text',
      headers: auth,
    });
    expect(exportTextRes.statusCode).toBe(200);
    expect(exportTextRes.body).toContain('# Pocket Pet 桌面连接器诊断摘要');
    expect(exportTextRes.body).not.toContain(secretToken);
    expect(exportTextRes.body).not.toContain(secretLlmKey);

    await store.flushPendingPersistence();
    expect(fs.existsSync(logPath)).toBe(true);

    // 6. 离线构造支持包验证
    const offlineBundle = buildBridgeSupportBundle({
      config,
      version: '0.3.0',
      sessionId: 'offline-test',
      logLevel: 'info',
      diagnostics: { bearerToken: secretToken, apiKey: secretLlmKey },
      logs: store.listLogs({ limit: 50, includePersisted: true }),
      logDir,
    });
    const offlineText = formatBridgeSupportSummary(offlineBundle);
    expect(JSON.stringify(offlineBundle)).not.toContain(secretToken);
    expect(JSON.stringify(offlineBundle)).not.toContain(secretLlmKey);
    expect(offlineText).toContain('Bridge ID');

    // 7. 清空日志同时清理持久化文件
    const delRes = await handle.app.inject({
      method: 'DELETE',
      url: '/v1/logs',
      headers: auth,
    });
    expect(delRes.statusCode).toBe(200);
    expect(fs.existsSync(logPath)).toBe(false);
  });
});
