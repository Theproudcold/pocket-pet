import path from 'node:path';
import readline from 'node:readline';
import { loadOrCreateBridgeConfig, readPersistedBearerToken } from '../config.js';
import {
  createLogSessionId,
  RotatingJsonlLogSink,
  sanitizeLogFields,
  sanitizeLogText,
} from '../logger.js';
import { createHttpMcpBackend, PocketPetMcpServer } from './server.js';

/** 以标准换行分隔 JSON-RPC stdio 模式启动轻量 MCP Server（日志仅落盘 mcp-stdio.jsonl，严禁写 stdout） */
export function runStdioMcpServer(): void {
  const config = loadOrCreateBridgeConfig({ persistToDisk: true });
  const logFilePath = path.join(path.dirname(config.configFilePath), 'logs', 'mcp-stdio.jsonl');
  const logSink = new RotatingJsonlLogSink({
    filePath: logFilePath,
    maxBytes: 512 * 1024,
    maxFiles: 2,
  });
  const sessionId = createLogSessionId();
  let seq = 0;

  const logMcp = (
    level: 'info' | 'warn' | 'error',
    category: string,
    message: string,
    fields?: Record<string, unknown>,
    sync = false,
  ): void => {
    const cleanFields = sanitizeLogFields(fields);
    const entry = {
      id: ++seq,
      timestamp: Date.now(),
      level,
      category,
      message: sanitizeLogText(message),
      sessionId,
      source: 'mcp-stdio',
      ...(cleanFields ? { fields: cleanFields } : {}),
    };
    if (sync) {
      logSink.appendSync(entry);
    } else {
      logSink.append(entry);
    }
  };

  logMcp('info', 'mcp', 'MCP stdio 进程已启动', { port: config.port });

  process.on('uncaughtException', (err) => {
    logMcp('error', 'crash', 'MCP stdio 未捕获异常', { error: err }, true);
    process.exit(1);
  });

  process.on('unhandledRejection', (reason) => {
    logMcp('error', 'crash', 'MCP stdio 未处理 Promise 拒绝', {
      reason: reason instanceof Error ? reason : String(reason),
    });
  });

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
        const req = JSON.parse(trimmed) as {
          jsonrpc: '2.0';
          id?: string | number | null;
          method: string;
          params?: Record<string, unknown>;
        };
        const res = await server.handleMessage(req);
        if (res) {
          if ('error' in res && res.error) {
            logMcp('warn', 'mcp', 'MCP 请求返回错误', {
              method: typeof req?.method === 'string' ? req.method : undefined,
              code: res.error.code,
              message: res.error.message,
            });
          }
          process.stdout.write(`${JSON.stringify(res)}\n`);
        }
      } catch (err) {
        logMcp('error', 'mcp', 'MCP JSON-RPC 解析或处理异常', {
          error: err instanceof Error ? err : String(err),
        });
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
