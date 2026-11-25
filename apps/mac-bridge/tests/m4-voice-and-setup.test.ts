import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import { loadOrCreateBridgeConfig } from '../src/config.js';
import { createBridgeServer, type BridgeServerHandle } from '../src/server.js';
import { buildClaudeIntegrationSnippet, mergeClaudeSettingsFile } from '../src/setup.js';
import { BridgeStore } from '../src/store.js';
import { MacMicRecorder } from '../src/voice/micRecorder.js';
import type { SttProvider } from '../src/voice/sttProvider.js';

const tmpDirs: string[] = [];
const handles: BridgeServerHandle[] = [];

function createTestConfig(overrides: { bearerToken: string; port?: number }) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-m4-cfg-'));
  tmpDirs.push(dir);
  const config = loadOrCreateBridgeConfig({
    host: '127.0.0.1',
    port: overrides.port ?? 0,
    configFilePath: path.join(dir, 'bridge-config.json'),
    persistToDisk: false,
  });
  config.bearerToken = overrides.bearerToken;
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

describe('M4 Mac 实时采音、决策历史持久化与 Claude Code Hooks/MCP 配置器', () => {
  it('MacMicRecorder 探测 sox 并通过 /v1/voice/capture-mac 跑通实采 -> STT -> 意图分流闭环', async () => {
    const fakeRecorder = new MacMicRecorder(async (cmd, args) => {
      if (cmd === 'which' && args[0] === 'rec') {
        return { stdout: '/opt/homebrew/bin/rec\n', stderr: '' };
      }
      if (cmd === 'rec') {
        // 写入模拟 WAV 头字节，验证录制文件读取与清理
        const outputPath = args[7];
        if (!outputPath) throw new Error('missing output path');
        fs.writeFileSync(outputPath, Buffer.from('RIFF0000WAVEfmt ', 'ascii'));
        return { stdout: '', stderr: '' };
      }
      throw new Error(`unexpected cmd: ${cmd}`);
    });

    const fakeStt: SttProvider = {
      kind: 'mlx_whisper',
      async isAvailable() {
        return true;
      },
      async transcribe(input) {
        expect(input.audioBuffer.length).toBeGreaterThan(0);
        return { text: '给糯米喂点吃的', provider: 'mlx_whisper', durationMs: 12 };
      },
    };

    const config = createTestConfig({
      bearerToken: 'test-token-m4',
      port: 0,
    });
    const handle = createBridgeServer({
      config,
      sttProvider: fakeStt,
      micRecorder: fakeRecorder,
    });
    handles.push(handle);

    const capRes = await handle.app.inject({
      method: 'GET',
      url: '/v1/voice/capabilities',
      headers: { authorization: 'Bearer test-token-m4' },
    });
    expect(capRes.statusCode).toBe(200);
    expect(capRes.json()).toMatchObject({
      recorderBackend: 'sox_rec',
      canCaptureMacMic: true,
    });

    const captureRes = await handle.app.inject({
      method: 'POST',
      url: '/v1/voice/capture-mac',
      headers: { authorization: 'Bearer test-token-m4' },
      payload: { durationSec: 3, petName: '糯米' },
    });
    expect(captureRes.statusCode).toBe(200);
    expect(captureRes.json()).toMatchObject({
      ok: true,
      backend: 'sox_rec',
      durationSec: 3,
      transcript: '给糯米喂点吃的',
      sttProvider: 'mlx_whisper',
      intent: { intent: 'pet', action: 'feed' },
    });
  });

  it('BridgeStore 支持决策历史落盘持久化，重启后自动恢复并防重放', async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-history-'));
    tmpDirs.push(dir);
    const historyFilePath = path.join(dir, 'decision-history.json');
    const config = createTestConfig({ bearerToken: 'test-token-hist', port: 0 });

    const store1 = new BridgeStore(config, { historyFilePath });
    const created = store1.createDecision({
      source: 'Claude Code',
      kind: 'approval',
      riskLevel: 'low',
      title: '运行单元测试',
      summary: '执行 pnpm test 验证本次改动',
    });
    const resolved = store1.resolveDecision({
      decisionId: created.decisionId,
      outcome: 'approved',
      resolvedFrom: 'mobile_app',
      resolvedAt: Date.now(),
    });
    expect(resolved.ok).toBe(true);
    await store1.flushPendingPersistence();
    expect(fs.existsSync(historyFilePath)).toBe(true);

    // 模拟进程重启，新建 BridgeStore 回载历史归档
    const store2 = new BridgeStore(config, { historyFilePath });
    expect(store2.listRecentResolutions()).toHaveLength(1);
    expect(store2.listRecentResolutions()[0]?.decision.decisionId).toBe(created.decisionId);
    // 已消费决策在重启后依然防重放
    const replay = store2.resolveDecision({
      decisionId: created.decisionId,
      outcome: 'approved',
      resolvedFrom: 'mobile_app',
      resolvedAt: Date.now(),
    });
    expect(replay.ok).toBe(false);

    const handle = createBridgeServer({ config, store: store2 });
    handles.push(handle);
    const histRes = await handle.app.inject({
      method: 'GET',
      url: '/v1/decisions/history?limit=10',
      headers: { authorization: 'Bearer test-token-hist' },
    });
    expect(histRes.statusCode).toBe(200);
    expect(histRes.json().resolutions).toHaveLength(1);
  });

  it('buildClaudeIntegrationSnippet 与 mergeClaudeSettingsFile 安全合并且保留备份与既有配置', () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-claude-'));
    tmpDirs.push(dir);
    const settingsPath = path.join(dir, 'settings.json');
    fs.writeFileSync(
      settingsPath,
      JSON.stringify({
        theme: 'dark',
        mcpServers: { existing: { command: 'echo', args: ['hi'] } },
      }),
      'utf8',
    );

    const config = createTestConfig({
      bearerToken: 'secret-should-not-appear-in-snippet',
      port: 19412,
    });
    const snippet = buildClaudeIntegrationSnippet({
      bridgeRootDir: '/tmp/pocket-pet/apps/mac-bridge',
      config,
    });

    // 安全红线：严禁在配置片段中明文输出 Bearer Token
    expect(JSON.stringify(snippet)).not.toContain('secret-should-not-appear-in-snippet');

    const res = mergeClaudeSettingsFile(settingsPath, snippet);
    expect(res.backupPath).toBe(`${settingsPath}.bak`);
    expect(fs.existsSync(res.backupPath!)).toBe(true);

    const merged = JSON.parse(fs.readFileSync(settingsPath, 'utf8'));
    expect(merged.theme).toBe('dark');
    expect(merged.mcpServers.existing).toBeDefined();
    expect(merged.mcpServers['pocket-pet-bridge']).toBeDefined();
    expect(merged.hooks.PreToolUse).toHaveLength(1);

    // 幂等合并：重复执行不产生重复 hook
    mergeClaudeSettingsFile(settingsPath, snippet);
    const mergedAgain = JSON.parse(fs.readFileSync(settingsPath, 'utf8'));
    expect(mergedAgain.hooks.PreToolUse).toHaveLength(1);
  });
});
