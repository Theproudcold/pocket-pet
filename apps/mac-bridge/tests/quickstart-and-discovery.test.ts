import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import {
  applyAgentIntegration,
  createBridgeServer,
  detectEnvAiProviders,
  discoverAiProviders,
  listAgentIntegrationDescriptors,
  loadOrCreateBridgeConfig,
  renderPairingQrMatrix,
} from '../src/index.js';

const tempDirs: string[] = [];

function createTempDir(prefix: string): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop();
    if (dir && fs.existsSync(dir)) {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }
});

describe('开箱即用简化配置：已装工具识别、本地模型自动发现、二维码矩阵与一键就绪接口', () => {
  it('detectInstalledAgentTools 与 target=detected 仅合并本机已安装的 AI 工具，不污染未装目录', () => {
    const homeDir = createTempDir('pp-quickstart-home-');
    const bridgeRootDir = createTempDir('pp-quickstart-root-');
    const cfgPath = path.join(homeDir, '.pocket-pet', 'bridge-config.json');
    const config = loadOrCreateBridgeConfig({
      configFilePath: cfgPath,
      persistToDisk: true,
      bearerToken: 'pp_quickstart_detected_test',
    });

    // 仅模拟本机安装了 Claude Code 与 Cursor（创建其配置目录）
    fs.mkdirSync(path.join(homeDir, '.claude'), { recursive: true });
    fs.mkdirSync(path.join(homeDir, '.cursor'), { recursive: true });

    const before = listAgentIntegrationDescriptors({
      homeDir,
      bridgeRootDir,
      config,
      probeSystemBinaries: false,
    });
    const claude = before.find((item) => item.id === 'claude');
    const cursor = before.find((item) => item.id === 'cursor');
    const windsurf = before.find((item) => item.id === 'windsurf');
    const codex = before.find((item) => item.id === 'codex');

    expect(claude?.installed).toBe(true);
    expect(cursor?.installed).toBe(true);
    expect(windsurf?.installed).toBe(false);
    expect(codex?.installed).toBe(false);

    // 执行 target: 'detected'：只写入 Claude 和 Cursor，绝不创建 .codex / .codeium / .dsh 等垃圾目录
    const applied = applyAgentIntegration({
      target: 'detected',
      homeDir,
      bridgeRootDir,
      config,
      probeSystemBinaries: false,
    });
    expect(applied.map((r) => r.target).sort()).toEqual(['claude', 'cursor']);
    expect(fs.existsSync(path.join(homeDir, '.claude', 'settings.json'))).toBe(true);
    expect(fs.existsSync(path.join(homeDir, '.cursor', 'mcp.json'))).toBe(true);
    expect(fs.existsSync(path.join(homeDir, '.codex'))).toBe(false);
    expect(fs.existsSync(path.join(homeDir, '.codeium'))).toBe(false);
    expect(fs.existsSync(path.join(homeDir, '.dsh'))).toBe(false);
  });

  it('discoverAiProviders 自动探测本机 Ollama / LM Studio 免 Key 模型与环境变量（零明文密钥泄露）', async () => {
    const config = loadOrCreateBridgeConfig({
      persistToDisk: false,
      llmApiKey: '',
      llmBaseUrl: 'https://api.openai.com/v1',
    });

    const mockFetch: typeof fetch = async (input) => {
      const url = String(input);
      if (url.includes('11434/api/tags')) {
        return new Response(
          JSON.stringify({
            models: [
              { name: 'nomic-embed-text:latest' },
              { name: 'llama3.2:3b' },
              { name: 'qwen2.5:7b' },
            ],
          }),
          { status: 200, headers: { 'Content-Type': 'application/json' } },
        );
      }
      throw new Error('ECONNREFUSED');
    };

    const secretKey = 'sk-deepseek-env-secret-must-not-leak';
    const result = await discoverAiProviders({
      config,
      env: { DEEPSEEK_API_KEY: secretKey },
      fetchImpl: mockFetch,
    });

    const ollama = result.providers.find((p) => p.id === 'ollama');
    expect(ollama).toBeDefined();
    // 自动过滤 embedding 模型，优先推荐中文表现优秀的 qwen2.5:7b
    expect(ollama?.models).toEqual(['llama3.2:3b', 'qwen2.5:7b']);
    expect(ollama?.recommendedModel).toBe('qwen2.5:7b');
    expect(ollama?.requiresApiKey).toBe(false);
    expect(result.recommended?.id).toBe('ollama');

    const envFound = detectEnvAiProviders({ DEEPSEEK_API_KEY: secretKey });
    expect(envFound).toHaveLength(1);
    expect(envFound[0]?.id).toBe('env_deepseek');
    expect(JSON.stringify(result)).not.toContain(secretKey);
  });

  it('GET /v1/pairing 返回 qrMatrix、GET /v1/ai/discover 与 POST /v1/quickstart 一步完成全链路开箱', async () => {
    const homeDir = createTempDir('pp-qs-srv-home-');
    const bridgeRootDir = createTempDir('pp-qs-srv-root-');
    const cfgPath = path.join(homeDir, '.pocket-pet', 'bridge-config.json');
    fs.mkdirSync(path.join(homeDir, '.codex'), { recursive: true });

    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      configFilePath: cfgPath,
      persistToDisk: true,
      bearerToken: 'pp_qs_server_token',
      llmApiKey: '',
      llmBaseUrl: 'https://api.openai.com/v1',
    });

    const mockFetch: typeof fetch = async (input) => {
      const url = String(input);
      if (url.includes('11434/api/tags')) {
        return new Response(
          JSON.stringify({ models: [{ name: 'qwen3:8b' }] }),
          { status: 200, headers: { 'Content-Type': 'application/json' } },
        );
      }
      throw new Error('ECONNREFUSED');
    };

    const handle = createBridgeServer({
      config,
      homeDir,
      bridgeRootDir,
      persistConfigToDisk: true,
      env: {},
      aiDiscoverFetch: mockFetch,
      serviceRunner: () => ({ ok: true, output: '' }),
    });

    const auth = { authorization: `Bearer ${config.bearerToken}` };
    try {
      // 1. /v1/pairing 包含可供桌面 App 零依赖渲染的 qrMatrix
      const pairRes = await handle.app.inject({
        method: 'GET',
        url: '/v1/pairing',
        headers: auth,
      });
      expect(pairRes.statusCode).toBe(200);
      const pairBody = pairRes.json() as {
        pairingUri: string;
        qrMatrix: { size: number; rows: string[] };
      };
      expect(pairBody.qrMatrix.size).toBeGreaterThan(20);
      expect(pairBody.qrMatrix.rows).toHaveLength(pairBody.qrMatrix.size);
      expect(renderPairingQrMatrix(pairBody.pairingUri).size).toBe(pairBody.qrMatrix.size);

      // 2. /v1/ai/discover 自动发现本机 Ollama 模型
      const discoverRes = await handle.app.inject({
        method: 'GET',
        url: '/v1/ai/discover',
        headers: auth,
      });
      expect(discoverRes.statusCode).toBe(200);
      const discoverBody = discoverRes.json() as {
        ok: boolean;
        recommended?: { id: string; recommendedModel: string };
      };
      expect(discoverBody.ok).toBe(true);
      expect(discoverBody.recommended?.id).toBe('ollama');
      expect(discoverBody.recommended?.recommendedModel).toBe('qwen3:8b');

      // 3. POST /v1/quickstart 一步接入已安装的 Codex + 自动启用本机 Ollama qwen3:8b
      const qsRes = await handle.app.inject({
        method: 'POST',
        url: '/v1/quickstart',
        headers: auth,
        payload: {
          applyDetectedIntegrations: true,
          installService: false,
          autoSelectLocalAi: true,
        },
      });
      expect(qsRes.statusCode).toBe(200);
      const qsBody = qsRes.json() as {
        ok: boolean;
        aiAutoConfigured: boolean;
        applied: Array<{ target: string }>;
        aiConfig: { baseUrl: string; model: string; llmReady: boolean };
        pairing: { qrMatrix: { size: number } };
      };
      expect(qsBody.ok).toBe(true);
      expect(qsBody.applied.map((a) => a.target)).toEqual(['codex']);
      expect(qsBody.aiAutoConfigured).toBe(true);
      expect(qsBody.aiConfig.baseUrl).toBe('http://127.0.0.1:11434/v1');
      expect(qsBody.aiConfig.model).toBe('qwen3:8b');
      expect(qsBody.aiConfig.llmReady).toBe(true);
      expect(qsBody.pairing.qrMatrix.size).toBeGreaterThan(20);
      expect(fs.existsSync(path.join(homeDir, '.codex', 'config.toml'))).toBe(true);
      expect(fs.existsSync(path.join(homeDir, '.cursor'))).toBe(false);

      // 4. Web 控制中心包含一键开箱横幅与已装过滤入口，且仍零密钥泄露
      const htmlRes = await handle.app.inject({ method: 'GET', url: '/console' });
      expect(htmlRes.statusCode).toBe(200);
      expect(htmlRes.body).toContain('btn-quickstart');
      expect(htmlRes.body).toContain('btn-apply-detected');
      expect(htmlRes.body).toContain('btn-ai-discover');
      expect(htmlRes.body).not.toContain(config.bearerToken);
    } finally {
      await handle.stop();
    }
  });
});
