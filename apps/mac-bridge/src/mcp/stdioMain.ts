import readline from 'node:readline';
import { loadOrCreateBridgeConfig, readPersistedBearerToken } from '../config.js';
import { createHttpMcpBackend, PocketPetMcpServer } from './server.js';

/** 以标准换行分隔 JSON-RPC stdio 模式启动轻量 MCP Server */
export function runStdioMcpServer(): void {
  const config = loadOrCreateBridgeConfig({ persistToDisk: true });
  const baseUrl = process.env.POCKET_PET_BRIDGE_URL ?? `http://127.0.0.1:${config.port}`;
  const backend = createHttpMcpBackend(baseUrl, () => {
    return (
      process.env.POCKET_PET_BRIDGE_TOKEN ??
      readPersistedBearerToken(config.configFilePath) ??
      config.bearerToken
    );
  });
  const server = new PocketPetMcpServer(backend);

  const rl = readline.createInterface({
    input: process.stdin,
    crlfDelay: Infinity,
  });

  rl.on('line', (line) => {
    const trimmed = line.trim();
    if (!trimmed) return;
    void (async () => {
      try {
        const req = JSON.parse(trimmed);
        const res = await server.handleMessage(req);
        if (res) {
          process.stdout.write(`${JSON.stringify(res)}\n`);
        }
      } catch (err) {
        const errResp = {
          jsonrpc: '2.0',
          id: null,
          error: {
            code: -32700,
            message: err instanceof Error ? err.message : 'JSON 解析失败',
          },
        };
        process.stdout.write(`${JSON.stringify(errResp)}\n`);
      }
    })();
  });
}

runStdioMcpServer();
