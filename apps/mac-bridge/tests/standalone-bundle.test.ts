import { execFileSync, spawn } from 'node:child_process';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import { fileURLToPath, pathToFileURL } from 'node:url';
import type { PocketPetSnapshot } from '@pocket-pet/protocol';
import { REAR_SCREEN_PRESETS } from '@pocket-pet/protocol';
import { afterAll, describe, expect, it } from 'vitest';
import {
  buildClaudeIntegrationSnippet,
  buildCursorMcpSnippet,
  resolveBridgeNodeCommand,
} from '../src/setup.js';
import { loadOrCreateBridgeConfig } from '../src/config.js';
import { BRIDGE_APP_VERSION } from '../src/updateCheck.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const bridgeRoot = path.resolve(__dirname, '..');
const repoRoot = path.resolve(bridgeRoot, '../..');

const tempDirs: string[] = [];

function getFreePort(): Promise<number> {
  return new Promise((resolve, reject) => {
    const srv = net.createServer();
    srv.unref();
    srv.on('error', reject);
    srv.listen(0, '127.0.0.1', () => {
      const addr = srv.address();
      if (!addr || typeof addr === 'string') {
        srv.close(() => reject(new Error('无法分配空闲端口')));
        return;
      }
      const { port } = addr;
      srv.close((err) => (err ? reject(err) : resolve(port)));
    });
  });
}

async function waitForHealth(url: string, timeoutMs = 8_000): Promise<Response> {
  const deadline = Date.now() + timeoutMs;
  let lastError: unknown;
  while (Date.now() < deadline) {
    try {
      const res = await fetch(url, { signal: AbortSignal.timeout(1_000) });
      if (res.ok) return res;
      lastError = new Error(`HTTP ${res.status}`);
    } catch (err) {
      lastError = err;
    }
    await new Promise((r) => setTimeout(r, 120));
  }
  throw lastError ?? new Error('等待独立连接器启动超时');
}

function createSnapshot(lastTickAt: number, level = 5): PocketPetSnapshot {
  return {
    schemaVersion: 1,
    pet: {
      name: '釉丸',
      species: 'origin',
      stage: 'teen',
      level,
      exp: 100,
      coins: 200,
      skinId: 'default',
    },
    stats: { hunger: 85, hygiene: 90, mood: 88, health: 95, isSick: false },
    expression: 'happy',
    activity: { type: 'idle', startedAt: 0, endsAt: 0 },
    events: { poopCount: 0, coinDrop: 0, lastTickAt },
    inventory: { food: 5, snack: 3, medicine: 2 },
    agentBridge: { connected: false, activeCount: 0, earnedCoinsThisSession: 0, updatedAt: lastTickAt },
    pendingDecisions: [],
    voice: { status: 'idle', route: 'mac_mic', silentSubtitleOnly: true, updatedAt: lastTickAt },
    calibration: { ...REAR_SCREEN_PRESETS.mi17pro },
  };
}

afterAll(() => {
  for (const dir of tempDirs) {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

describe('mac-bridge 脱离 node_modules 自包含打包运行验证', () => {
  it('可在独立临时目录零依赖启动 cli.js 与 mcp-server.mjs，并完成 SVG 二维码与跨端快照语义合并', async () => {
    // 始终基于最新源码打包一次，避免独立运行 pnpm test 时读到陈旧产物
    execFileSync(process.execPath, [path.join(bridgeRoot, 'scripts/build.mjs')], {
      cwd: bridgeRoot,
      stdio: 'pipe',
    });

    const stageModuleUrl = pathToFileURL(path.join(repoRoot, 'scripts/stage-bridge-bundle.mjs')).href;
    const { stageBridgeBundle } = (await import(stageModuleUrl)) as {
      stageBridgeBundle: (opts: { outDir: string; version?: string; nodeBin?: string }) => string;
    };

    const isolatedRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-bridge-standalone-'));
    tempDirs.push(isolatedRoot);

    const stagedDir = path.join(isolatedRoot, 'mac-bridge');
    const configDir = path.join(isolatedRoot, 'cfg');
    fs.mkdirSync(configDir, { recursive: true });
    const configPath = path.join(configDir, 'bridge-config.json');

    stageBridgeBundle({ outDir: stagedDir, version: '0.2.0', nodeBin: process.execPath });
    expect(fs.existsSync(path.join(stagedDir, 'node_modules'))).toBe(false);
    expect(fs.existsSync(path.join(stagedDir, 'dist', 'cli.js'))).toBe(true);
    expect(fs.existsSync(path.join(stagedDir, 'dist', 'mcp', 'stdioMain.js'))).toBe(true);
    expect(fs.existsSync(path.join(stagedDir, 'bin', 'agent-notify-hook.mjs'))).toBe(true);
    const stagedPkg = JSON.parse(
      fs.readFileSync(path.join(stagedDir, 'package.json'), 'utf8'),
    ) as { bin?: Record<string, string> };
    expect(stagedPkg.bin?.['pocket-pet-agent-hook']).toBe('./bin/agent-notify-hook.mjs');

    const embeddedNodeFile = process.platform === 'win32' ? 'node.exe' : 'node';
    const embeddedNodePath = path.join(stagedDir, 'runtime', embeddedNodeFile);
    expect(fs.existsSync(embeddedNodePath)).toBe(true);
    const stampText = fs.readFileSync(path.join(stagedDir, '.bundle-stamp'), 'utf8').trim();
    expect(stampText).toMatch(/^0\.2\.0\+[0-9a-f]{12}\+node$/);

    const port = await getFreePort();
    const childEnv: NodeJS.ProcessEnv = {
      ...process.env,
      POCKET_PET_BRIDGE_HOST: '127.0.0.1',
      POCKET_PET_BRIDGE_PORT: String(port),
      POCKET_PET_BRIDGE_CONFIG: configPath,
      POCKET_PET_DISABLE_T3_SYNC: 'true',
    };

    // 直接使用内嵌在 runtime/ 下的 Node 二进制启动独立连接器
    const bridgeProc = spawn(embeddedNodePath, [path.join(stagedDir, 'dist', 'cli.js')], {
      cwd: stagedDir,
      env: childEnv,
      stdio: ['ignore', 'pipe', 'pipe'],
    });

    let stderrText = '';
    bridgeProc.stderr.on('data', (chunk: Buffer) => {
      stderrText += chunk.toString('utf8');
    });

    try {
      const healthRes = await waitForHealth(`http://127.0.0.1:${port}/health`);
      const healthJson = (await healthRes.json()) as { ok: boolean; service: string };
      expect(healthJson.ok).toBe(true);
      expect(healthJson.service).toBe('pocket-pet-mac-bridge');

      const persistedCfg = JSON.parse(fs.readFileSync(configPath, 'utf8')) as {
        bearerToken: string;
      };
      expect(persistedCfg.bearerToken).toMatch(/^pp_/);
      const authHeaders = {
        authorization: `Bearer ${persistedCfg.bearerToken}`,
        'content-type': 'application/json',
      };

      // 验证 qrcode 打包正常
      const qrRes = await fetch(`http://127.0.0.1:${port}/v1/pairing/qr.svg`, {
        headers: authHeaders,
      });
      expect(qrRes.status).toBe(200);
      const qrSvg = await qrRes.text();
      expect(qrSvg).toContain('<svg');

      // 验证 @pocket-pet/engine 语义合并在独立包内可用
      const baseSnap = createSnapshot(1_700_005_000_000, 6);
      const put1 = await fetch(`http://127.0.0.1:${port}/v1/pet/snapshot`, {
        method: 'PUT',
        headers: authHeaders,
        body: JSON.stringify({ snapshot: baseSnap, source: 'macos', deviceId: 'mac-01' }),
      });
      expect(put1.status).toBe(200);

      const olderWithPostcard: PocketPetSnapshot = {
        ...createSnapshot(1_700_001_000_000, 3),
        postcards: [
          {
            id: 'pc_1700000900000_arashiyama_tea',
            destinationId: 'arashiyama_tea',
            title: '岚山 · 竹影茶寮',
            note: '风动竹影',
            collectedAt: 1_700_000_900_000,
            durationHours: 4,
          },
        ],
      };
      const put2 = await fetch(`http://127.0.0.1:${port}/v1/pet/snapshot`, {
        method: 'PUT',
        headers: authHeaders,
        body: JSON.stringify({
          snapshot: olderWithPostcard,
          source: 'windows',
          deviceId: 'win-02',
        }),
      });
      expect(put2.status).toBe(200);
      const put2Json = (await put2.json()) as {
        accepted: boolean;
        merged?: boolean;
        record: { snapshot: PocketPetSnapshot };
      };
      expect(put2Json.accepted).toBe(true);
      expect(put2Json.merged).toBe(true);
      expect(put2Json.record.snapshot.pet.level).toBe(6);
      expect(put2Json.record.snapshot.postcards).toHaveLength(1);

      // 验证独立打包的 MCP Server 可通过内嵌 Node 响应 JSON-RPC initialize，且版本与 BRIDGE_APP_VERSION 一致
      const mcpProc = spawn(embeddedNodePath, [path.join(stagedDir, 'bin', 'mcp-server.mjs')], {
        cwd: stagedDir,
        env: childEnv,
        stdio: ['pipe', 'pipe', 'pipe'],
      });
      try {
        const mcpReply = await new Promise<Record<string, unknown>>((resolve, reject) => {
          const timer = setTimeout(() => reject(new Error('MCP initialize 响应超时')), 5_000);
          const rl = readline.createInterface({ input: mcpProc.stdout });
          rl.on('line', (line) => {
            const trimmed = line.trim();
            if (!trimmed) return;
            try {
              const parsed = JSON.parse(trimmed) as Record<string, unknown>;
              if (parsed.id === 1) {
                clearTimeout(timer);
                rl.close();
                resolve(parsed);
              }
            } catch {
              // 忽略非 JSON 行
            }
          });
          mcpProc.on('error', (err) => {
            clearTimeout(timer);
            reject(err);
          });
          mcpProc.stdin.write(
            `${JSON.stringify({
              jsonrpc: '2.0',
              id: 1,
              method: 'initialize',
              params: {
                protocolVersion: '2024-11-05',
                capabilities: {},
                clientInfo: { name: 'standalone-test', version: '0.2.0' },
              },
            })}\n`,
          );
        });
        expect(mcpReply.result).toBeDefined();
        const serverInfo = (mcpReply.result as { serverInfo?: { name?: string; version?: string } })
          .serverInfo;
        expect(serverInfo?.name).toBe('pocket-pet-mac-bridge');
        expect(serverInfo?.version).toBe(BRIDGE_APP_VERSION);
      } finally {
        mcpProc.kill('SIGTERM');
      }
    } catch (err) {
      throw new Error(
        `独立连接器运行失败: ${err instanceof Error ? err.message : String(err)}\nstderr: ${stderrText}`,
      );
    } finally {
      bridgeProc.kill('SIGTERM');
      await new Promise((r) => setTimeout(r, 150));
      if (!bridgeProc.killed) {
        bridgeProc.kill('SIGKILL');
      }
    }
  });

  it('setup 生成 AI 工具配置时优先写入内嵌 runtime/node(.exe)，缺失时回退 node', () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-setup-node-'));
    tempDirs.push(root);
    const dummyConfig = loadOrCreateBridgeConfig({
      configFilePath: path.join(root, 'bridge-config.json'),
      persistToDisk: false,
    });

    expect(resolveBridgeNodeCommand(root)).toBe('node');
    const fallbackCursor = buildCursorMcpSnippet({ bridgeRootDir: root, config: dummyConfig });
    expect(fallbackCursor.mcpServers['pocket-pet-bridge']?.command).toBe('node');

    const runtimeDir = path.join(root, 'runtime');
    fs.mkdirSync(runtimeDir, { recursive: true });
    const fileName = process.platform === 'win32' ? 'node.exe' : 'node';
    const embeddedBin = path.join(runtimeDir, fileName);
    fs.writeFileSync(embeddedBin, '', 'utf8');

    expect(resolveBridgeNodeCommand(root)).toBe(embeddedBin);
    const cursorWithRuntime = buildCursorMcpSnippet({ bridgeRootDir: root, config: dummyConfig });
    expect(cursorWithRuntime.mcpServers['pocket-pet-bridge']?.command).toBe(embeddedBin);
    const claudeWithRuntime = buildClaudeIntegrationSnippet({
      bridgeRootDir: root,
      config: dummyConfig,
    });
    expect(claudeWithRuntime.hooks.PreToolUse?.[0]?.hooks[0]?.command).toBe(
      `"${embeddedBin}" "${path.resolve(root, 'bin/claude-code-hook.mjs')}"`,
    );
  });
});
