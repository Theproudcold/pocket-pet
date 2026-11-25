#!/usr/bin/env node
/**
 * Claude Code Hook 独立转发脚本（支持 PreToolUse / Notification / Stop）
 * 从 stdin 读取 Claude Code Hook JSON，自动读取 ~/.pocket-pet/bridge-config.json 中的私网地址与 Bearer Token，
 * 向本机 mac-bridge 转发；桥接未启动或超时时安全交回终端（ask / continue），绝不卡死工作流。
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

async function readStdin() {
  const chunks = [];
  for await (const chunk of process.stdin) {
    chunks.push(chunk);
  }
  return Buffer.concat(chunks).toString('utf8').trim();
}

async function main() {
  const raw = await readStdin();
  if (!raw) {
    process.stdout.write(JSON.stringify({ continue: true }));
    return;
  }

  let event;
  try {
    event = JSON.parse(raw);
  } catch {
    process.stdout.write(JSON.stringify({ continue: true }));
    return;
  }

  const { baseUrl, token } = loadBridgeAuth();
  if (!token) {
    process.stdout.write(JSON.stringify({ continue: true }));
    return;
  }

  const timeoutMs = Number.parseInt(process.env.POCKET_PET_HOOK_TIMEOUT_MS || '120000', 10);
  try {
    const res = await fetch(`${baseUrl}/v1/hooks/claude-code?timeoutMs=${timeoutMs}`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify(event),
      signal: AbortSignal.timeout(timeoutMs + 5000),
    });
    if (!res.ok) {
      process.stdout.write(JSON.stringify({ continue: true }));
      return;
    }
    const payload = await res.json();
    process.stdout.write(JSON.stringify(payload));
  } catch {
    // 桥接守护进程未启动时静默回退给终端原有确认流程
    process.stdout.write(JSON.stringify({ continue: true }));
  }
}

void main();
