import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import { loadOrCreateBridgeConfig } from '../src/config.js';
import { createStoreMcpBackend, PocketPetMcpServer } from '../src/mcp/server.js';
import { createBridgeServer } from '../src/server.js';
import {
  buildClaudeIntegrationSnippet,
  buildCodexMcpTomlBlock,
  buildCursorMcpSnippet,
  detectInstalledAgentIntegrations,
  mergeClaudeSettingsFile,
  mergeCodexConfigToml,
  mergeCursorMcpFile,
} from '../src/setup.js';

const tmpDirs: string[] = [];

function createTempDir(prefix: string): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  tmpDirs.push(dir);
  return dir;
}

afterEach(() => {
  while (tmpDirs.length > 0) {
    const dir = tmpDirs.pop();
    if (dir && fs.existsSync(dir)) {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }
});

describe('M8 多 Agent 生态一键安全配置（Codex CLI / Cursor / Claude Code）', () => {
  it('Codex CLI TOML 合并保留原有配置与相邻段落、生成备份、幂等覆盖且零明文 Token', () => {
    const home = createTempDir('pocket-pet-m8-codex-');
    const codexPath = path.join(home, '.codex', 'config.toml');
    fs.mkdirSync(path.dirname(codexPath), { recursive: true });
    fs.writeFileSync(
      codexPath,
      [
        'model = "gpt-5.4"',
        '',
        '[mcp_servers.other-tool]',
        'command = "uvx"',
        'args = ["other-mcp"]',
        '',
      ].join('\n'),
      'utf8',
    );

    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 19412,
      configFilePath: path.join(home, 'bridge-config.json'),
      persistToDisk: false,
    });
    config.bearerToken = 'super-secret-codex-token-must-not-leak';

    const block1 = buildCodexMcpTomlBlock({
      bridgeRootDir: '/tmp/pocket-pet/apps/mac-bridge',
      config,
    });
    expect(block1).not.toContain('super-secret-codex-token-must-not-leak');
    expect(block1).toContain('[mcp_servers.pocket-pet-bridge]');
    expect(block1).toContain('[mcp_servers.pocket-pet-bridge.env]');

    const res1 = mergeCodexConfigToml(codexPath, block1);
    expect(res1.backupPath).toBe(`${codexPath}.bak`);
    expect(fs.existsSync(res1.backupPath!)).toBe(true);

    const firstMerged = fs.readFileSync(codexPath, 'utf8');
    expect(firstMerged).toContain('model = "gpt-5.4"');
    expect(firstMerged).toContain('[mcp_servers.other-tool]');
    expect(firstMerged).toContain('[mcp_servers.pocket-pet-bridge]');

    // 更改端口后重复执行应幂等替换旧段落，不产生重复 [mcp_servers.pocket-pet-bridge]
    config.port = 19555;
    const block2 = buildCodexMcpTomlBlock({
      bridgeRootDir: '/tmp/pocket-pet/apps/mac-bridge',
      config,
    });
    mergeCodexConfigToml(codexPath, block2);

    const secondMerged = fs.readFileSync(codexPath, 'utf8');
    expect(secondMerged.match(/\[mcp_servers\.pocket-pet-bridge\]/g)).toHaveLength(1);
    expect(secondMerged.match(/\[mcp_servers\.pocket-pet-bridge\.env\]/g)).toHaveLength(1);
    expect(secondMerged).toContain('http://127.0.0.1:19555');
    expect(secondMerged).toContain('[mcp_servers.other-tool]');
  });

  it('Cursor MCP 合并保留已有 MCP 且 detectInstalledAgentIntegrations 准确探测三端接入态', () => {
    const home = createTempDir('pocket-pet-m8-all-');
    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 19412,
      configFilePath: path.join(home, 'bridge-config.json'),
      persistToDisk: false,
    });
    config.bearerToken = 'super-secret-cursor-token';

    expect(detectInstalledAgentIntegrations(home)).toEqual({
      claudeConfigured: false,
      codexConfigured: false,
      cursorConfigured: false,
    });

    const cursorPath = path.join(home, '.cursor', 'mcp.json');
    fs.mkdirSync(path.dirname(cursorPath), { recursive: true });
    fs.writeFileSync(
      cursorPath,
      JSON.stringify({ mcpServers: { docs: { command: 'npx', args: ['docs-mcp'] } } }),
      'utf8',
    );
    const cursorSnippet = buildCursorMcpSnippet({
      bridgeRootDir: '/tmp/pocket-pet/apps/mac-bridge',
      config,
    });
    expect(JSON.stringify(cursorSnippet)).not.toContain('super-secret-cursor-token');

    const cursorRes = mergeCursorMcpFile(cursorPath, cursorSnippet);
    expect(cursorRes.backupPath).toBe(`${cursorPath}.bak`);
    const cursorParsed = JSON.parse(fs.readFileSync(cursorPath, 'utf8'));
    expect(cursorParsed.mcpServers.docs).toBeDefined();
    expect(cursorParsed.mcpServers['pocket-pet-bridge']).toBeDefined();

    mergeClaudeSettingsFile(
      path.join(home, '.claude', 'settings.json'),
      buildClaudeIntegrationSnippet({ bridgeRootDir: '/tmp/pocket-pet/apps/mac-bridge', config }),
    );
    mergeCodexConfigToml(
      path.join(home, '.codex', 'config.toml'),
      buildCodexMcpTomlBlock({ bridgeRootDir: '/tmp/pocket-pet/apps/mac-bridge', config }),
    );

    expect(detectInstalledAgentIntegrations(home)).toEqual({
      claudeConfigured: true,
      codexConfigured: true,
      cursorConfigured: true,
    });
  });

  it('HTTP DELETE /v1/decisions/:id、MCP get_decision_status/dismiss_decision 与 diagnostics agentIntegrations 全链路打通', async () => {
    const dir = createTempDir('pocket-pet-m8-mcp-');
    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      configFilePath: path.join(dir, 'bridge-config.json'),
      persistToDisk: false,
    });
    config.bearerToken = 'm8-test-token-secret';
    const handle = createBridgeServer({ config });
    const mcp = new PocketPetMcpServer(createStoreMcpBackend(handle.store));

    try {
      const listTools = await mcp.handleMessage({ jsonrpc: '2.0', id: 1, method: 'tools/list' });
      const toolNames = (
        (listTools?.result as { tools: Array<{ name: string }> }).tools
      ).map((t) => t.name);
      expect(toolNames).toContain('get_decision_status');
      expect(toolNames).toContain('dismiss_decision');

      const d1 = handle.store.createDecision({
        source: 'Codex',
        riskLevel: 'low',
        title: '等待 MCP 轮询与撤销',
        summary: '验证 get_decision_status 与 dismiss_decision',
      });

      const statusRes = await mcp.handleMessage({
        jsonrpc: '2.0',
        id: 2,
        method: 'tools/call',
        params: { name: 'get_decision_status', arguments: { decisionId: d1.decisionId } },
      });
      expect((statusRes?.result as { structuredContent: { status: string } }).structuredContent.status).toBe(
        'pending',
      );

      const dismissRes = await mcp.handleMessage({
        jsonrpc: '2.0',
        id: 3,
        method: 'tools/call',
        params: { name: 'dismiss_decision', arguments: { decisionId: d1.decisionId } },
      });
      expect(
        (dismissRes?.result as { structuredContent: { dismissed: boolean } }).structuredContent.dismissed,
      ).toBe(true);
      expect(handle.store.listPendingDecisions()).toHaveLength(0);

      // HTTP DELETE 路由验证
      const d2 = handle.store.createDecision({
        source: 'Cursor',
        riskLevel: 'medium',
        title: '验证 HTTP DELETE 静默消单',
        summary: '用户已在终端处理',
      });
      const authHeader = { authorization: `Bearer ${config.bearerToken}` };
      const delOk = await handle.app.inject({
        method: 'DELETE',
        url: `/v1/decisions/${d2.decisionId}`,
        headers: authHeader,
      });
      expect(delOk.statusCode).toBe(200);
      expect(delOk.json()).toMatchObject({ ok: true, dismissed: true });

      const del404 = await handle.app.inject({
        method: 'DELETE',
        url: `/v1/decisions/${d2.decisionId}`,
        headers: authHeader,
      });
      expect(del404.statusCode).toBe(404);

      // diagnostics 暴露只读 agentIntegrations 且零密钥泄露
      const diagRes = await handle.app.inject({
        method: 'GET',
        url: '/v1/diagnostics',
        headers: authHeader,
      });
      expect(diagRes.statusCode).toBe(200);
      const diagText = diagRes.body;
      expect(diagText).not.toContain('m8-test-token-secret');
      const diagJson = diagRes.json() as {
        agentIntegrations?: {
          claudeConfigured?: boolean;
          codexConfigured?: boolean;
          cursorConfigured?: boolean;
        };
      };
      expect(typeof diagJson.agentIntegrations?.claudeConfigured).toBe('boolean');
      expect(typeof diagJson.agentIntegrations?.codexConfigured).toBe('boolean');
      expect(typeof diagJson.agentIntegrations?.cursorConfigured).toBe('boolean');
    } finally {
      await handle.stop();
    }
  });
});
