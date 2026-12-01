#!/usr/bin/env node
/**
 * 通用 AI 编程工具运行态通知 Hook 脚本（支持 Codex CLI notify / Cursor Hooks / OpenCode 等）
 * 兼容：1) Codex CLI 将 JSON 作为最后一个位置参数传入；2) Cursor/通用 Hook 从 stdin 传入 JSON；
 * 3) CLI 参数覆盖（--source / --state / --agent-id / --summary / --cwd）。
 * 连接器未启动或未配置 Token 时静默退出（退出码 0），绝不阻塞外部 AI 工具工作流。
 */
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

function loadBridgeAuth() {
  const cfgPath =
    process.env.POCKET_PET_BRIDGE_CONFIG ||
    path.join(os.homedir(), '.pocket-pet', 'bridge-config.json');
  let persisted = {};
  if (fs.existsSync(cfgPath)) {
    try {
      persisted = JSON.parse(fs.readFileSync(cfgPath, 'utf8'));
    } catch {
      persisted = {};
    }
  }
  const port = process.env.POCKET_PET_BRIDGE_PORT || persisted.port || 18765;
  const baseUrl = (process.env.POCKET_PET_BRIDGE_URL || `http://127.0.0.1:${port}`).replace(
    /\/$/,
    '',
  );
  const token = process.env.POCKET_PET_BRIDGE_TOKEN || persisted.bearerToken || '';
  return { baseUrl, token };
}

function parseCliArgs(argv) {
  const flags = {};
  const positional = [];
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg.startsWith('--') && i + 1 < argv.length && !argv[i + 1].startsWith('--')) {
      flags[arg.slice(2)] = argv[++i];
    } else if (arg.includes('=') && arg.startsWith('--')) {
      const idx = arg.indexOf('=');
      flags[arg.slice(2, idx)] = arg.slice(idx + 1);
    } else {
      positional.push(arg);
    }
  }
  return { flags, positional };
}

async function readStdinIfAvailable() {
  if (process.stdin.isTTY) return '';
  const chunks = [];
  for await (const chunk of process.stdin) {
    chunks.push(chunk);
  }
  return Buffer.concat(chunks).toString('utf8').trim();
}

async function main() {
  const { flags, positional } = parseCliArgs(process.argv.slice(2));
  let payload = {};

  // 优先解析最后一个位置参数中的 JSON（Codex CLI notify 协议）
  const lastArg = positional[positional.length - 1];
  if (lastArg && lastArg.trim().startsWith('{')) {
    try {
      payload = JSON.parse(lastArg);
    } catch {
      payload = {};
    }
  } else {
    const stdinText = await readStdinIfAvailable();
    if (stdinText && stdinText.startsWith('{')) {
      try {
        payload = JSON.parse(stdinText);
      } catch {
        payload = {};
      }
    }
  }

  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
    payload = {};
  }

  if (flags.source && !payload.source) payload.source = flags.source;
  if (flags.state && !payload.state) payload.state = flags.state;
  if (flags['agent-id'] && !payload.agentId) payload.agentId = flags['agent-id'];
  if (flags.summary && !payload.taskSummary) payload.taskSummary = flags.summary;
  if (flags.cwd && !payload.cwd) payload.cwd = flags.cwd;

  if (!payload.type && !payload.hook_event_name && !payload.state) {
    return;
  }

  const { baseUrl, token } = loadBridgeAuth();
  if (!token) {
    return;
  }

  try {
    await fetch(`${baseUrl}/v1/hooks/agent-notify`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify(payload),
      signal: AbortSignal.timeout(3000),
    });
  } catch {
    // 桥接未启动或网络不可达时静默退出，不影响外部 AI 工具运行
  }
}

void main();
