import fs from 'node:fs';
import path from 'node:path';
import type { BridgeConfig } from './types.js';

export interface ClaudeIntegrationSnippet {
  hooks: Record<string, Array<{ matcher?: string; hooks: Array<{ type: 'command'; command: string }> }>>;
  mcpServers: Record<string, { command: string; args: string[]; env: Record<string, string> }>;
}

export interface CursorMcpSnippet {
  mcpServers: Record<string, { command: string; args: string[]; env: Record<string, string> }>;
}

export interface AgentIntegrationStatus {
  claudeConfigured: boolean;
  codexConfigured: boolean;
  cursorConfigured: boolean;
}

const CODEX_SECTION_HEADER = '[mcp_servers.pocket-pet-bridge]';
const CODEX_ENV_SECTION_HEADER = '[mcp_servers.pocket-pet-bridge.env]';

function escapeTomlString(value: string): string {
  return value.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
}

function buildSharedMcpServerEntry(options: {
  bridgeRootDir: string;
  config: BridgeConfig;
}): { command: string; args: string[]; env: Record<string, string> } {
  const mcpBin = path.resolve(options.bridgeRootDir, 'bin/mcp-server.mjs');
  const localUrl = `http://127.0.0.1:${options.config.port}`;
  return {
    command: 'node',
    args: [mcpBin],
    env: {
      POCKET_PET_BRIDGE_URL: localUrl,
      POCKET_PET_BRIDGE_CONFIG: options.config.configFilePath,
    },
  };
}

/**
 * 生成 Claude Code / T3 Code 可直接复用的 Hooks 与 MCP Server 配置片段。
 * 严禁在配置片段中硬编码明文 Token：脚本运行时从 `~/.pocket-pet/bridge-config.json` 读取。
 */
export function buildClaudeIntegrationSnippet(options: {
  bridgeRootDir: string;
  config: BridgeConfig;
}): ClaudeIntegrationSnippet {
  const hookBin = path.resolve(options.bridgeRootDir, 'bin/claude-code-hook.mjs');

  return {
    hooks: {
      PreToolUse: [
        {
          matcher: 'Bash|Write|Edit',
          hooks: [
            {
              type: 'command',
              command: `node "${hookBin}"`,
            },
          ],
        },
      ],
      Notification: [
        {
          hooks: [
            {
              type: 'command',
              command: `node "${hookBin}"`,
            },
          ],
        },
      ],
      Stop: [
        {
          hooks: [
            {
              type: 'command',
              command: `node "${hookBin}"`,
            },
          ],
        },
      ],
    },
    mcpServers: {
      'pocket-pet-bridge': buildSharedMcpServerEntry(options),
    },
  };
}

/** 生成 Cursor (~/.cursor/mcp.json) 可直接合并的 MCP Server 配置片段（零明文 Token） */
export function buildCursorMcpSnippet(options: {
  bridgeRootDir: string;
  config: BridgeConfig;
}): CursorMcpSnippet {
  return {
    mcpServers: {
      'pocket-pet-bridge': buildSharedMcpServerEntry(options),
    },
  };
}

/** 生成 Codex CLI (~/.codex/config.toml) 标准 MCP Server TOML 段落（零明文 Token） */
export function buildCodexMcpTomlBlock(options: {
  bridgeRootDir: string;
  config: BridgeConfig;
}): string {
  const entry = buildSharedMcpServerEntry(options);
  const arg0 = escapeTomlString(entry.args[0] ?? '');
  const url = escapeTomlString(entry.env.POCKET_PET_BRIDGE_URL ?? '');
  const cfgPath = escapeTomlString(entry.env.POCKET_PET_BRIDGE_CONFIG ?? '');
  return [
    CODEX_SECTION_HEADER,
    `command = "${escapeTomlString(entry.command)}"`,
    `args = ["${arg0}"]`,
    '',
    CODEX_ENV_SECTION_HEADER,
    `POCKET_PET_BRIDGE_URL = "${url}"`,
    `POCKET_PET_BRIDGE_CONFIG = "${cfgPath}"`,
  ].join('\n');
}

/**
 * 将 Pocket Pet 的 Hooks 与 MCP Server 安全合并写入 Claude settings.json：
 * 保留所有既有用户配置、去重同一条 hook 命令，并在首次覆盖前生成 .bak 备份。
 */
export function mergeClaudeSettingsFile(
  settingsFilePath: string,
  snippet: ClaudeIntegrationSnippet,
): { backupPath?: string; writtenPath: string } {
  let current: Record<string, unknown> = {};
  let backupPath: string | undefined;

  if (fs.existsSync(settingsFilePath)) {
    const raw = fs.readFileSync(settingsFilePath, 'utf8');
    if (raw.trim()) {
      current = JSON.parse(raw) as Record<string, unknown>;
    }
    backupPath = `${settingsFilePath}.bak`;
    fs.writeFileSync(backupPath, raw, 'utf8');
  }

  const existingHooks = (current.hooks as Record<string, unknown[]> | undefined) ?? {};
  const mergedHooks: Record<string, unknown[]> = { ...existingHooks };
  for (const [eventName, entries] of Object.entries(snippet.hooks)) {
    const prevList = Array.isArray(existingHooks[eventName]) ? existingHooks[eventName] : [];
    const targetCmd = entries[0]?.hooks[0]?.command;
    const alreadyExists = prevList.some((item) => {
      if (!item || typeof item !== 'object') return false;
      const hookList = (item as { hooks?: Array<{ command?: string }> }).hooks;
      return Array.isArray(hookList) && hookList.some((h) => h?.command === targetCmd);
    });
    mergedHooks[eventName] = alreadyExists ? prevList : [...prevList, ...entries];
  }

  const existingMcp = (current.mcpServers as Record<string, unknown> | undefined) ?? {};
  const merged = {
    ...current,
    hooks: mergedHooks,
    mcpServers: {
      ...existingMcp,
      ...snippet.mcpServers,
    },
  };

  fs.mkdirSync(path.dirname(settingsFilePath), { recursive: true });
  fs.writeFileSync(settingsFilePath, `${JSON.stringify(merged, null, 2)}\n`, 'utf8');
  return { backupPath, writtenPath: settingsFilePath };
}

/**
 * 将 Pocket Pet MCP Server 安全合并写入 Cursor (~/.cursor/mcp.json)，保留其他 MCP 并备份旧文件。
 */
export function mergeCursorMcpFile(
  mcpFilePath: string,
  snippet: CursorMcpSnippet,
): { backupPath?: string; writtenPath: string } {
  let current: Record<string, unknown> = {};
  let backupPath: string | undefined;

  if (fs.existsSync(mcpFilePath)) {
    const raw = fs.readFileSync(mcpFilePath, 'utf8');
    if (raw.trim()) {
      current = JSON.parse(raw) as Record<string, unknown>;
    }
    backupPath = `${mcpFilePath}.bak`;
    fs.writeFileSync(backupPath, raw, 'utf8');
  }

  const existingMcp = (current.mcpServers as Record<string, unknown> | undefined) ?? {};
  const merged = {
    ...current,
    mcpServers: {
      ...existingMcp,
      ...snippet.mcpServers,
    },
  };

  fs.mkdirSync(path.dirname(mcpFilePath), { recursive: true });
  fs.writeFileSync(mcpFilePath, `${JSON.stringify(merged, null, 2)}\n`, 'utf8');
  return { backupPath, writtenPath: mcpFilePath };
}

/**
 * 将 `[mcp_servers.pocket-pet-bridge]` 与 `.env` 段落幂等合并写入 Codex CLI `~/.codex/config.toml`：
 * 保留所有非 Pocket Pet TOML 段落与注释，重复运行仅更新本段落不产生重复配置，首次覆盖生成 .bak。
 */
export function mergeCodexConfigToml(
  configTomlPath: string,
  tomlBlock: string,
): { backupPath?: string; writtenPath: string } {
  let raw = '';
  let backupPath: string | undefined;
  if (fs.existsSync(configTomlPath)) {
    raw = fs.readFileSync(configTomlPath, 'utf8');
    backupPath = `${configTomlPath}.bak`;
    fs.writeFileSync(backupPath, raw, 'utf8');
  }

  const lines = raw ? raw.split(/\r?\n/) : [];
  const kept: string[] = [];
  let skippingPocketPet = false;

  for (const line of lines) {
    const trimmed = line.trim();
    if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
      skippingPocketPet =
        trimmed === CODEX_SECTION_HEADER || trimmed === CODEX_ENV_SECTION_HEADER;
      if (skippingPocketPet) continue;
    }
    if (!skippingPocketPet) {
      kept.push(line);
    }
  }

  // 去除末尾多余空行，保持干净段落分隔
  while (kept.length > 0 && kept[kept.length - 1]?.trim() === '') {
    kept.pop();
  }

  const nextContent =
    kept.length > 0 ? `${kept.join('\n')}\n\n${tomlBlock}\n` : `${tomlBlock}\n`;

  fs.mkdirSync(path.dirname(configTomlPath), { recursive: true });
  fs.writeFileSync(configTomlPath, nextContent, 'utf8');
  return { backupPath, writtenPath: configTomlPath };
}

/** 检测本机 Claude Code / Codex CLI / Cursor 是否已接入 pocket-pet-bridge */
export function detectInstalledAgentIntegrations(homeDir: string): AgentIntegrationStatus {
  const hasMarker = (filePath: string, marker: string): boolean => {
    if (!fs.existsSync(filePath)) return false;
    try {
      return fs.readFileSync(filePath, 'utf8').includes(marker);
    } catch {
      return false;
    }
  };
  return {
    claudeConfigured: hasMarker(
      path.join(homeDir, '.claude', 'settings.json'),
      'pocket-pet-bridge',
    ),
    codexConfigured: hasMarker(
      path.join(homeDir, '.codex', 'config.toml'),
      CODEX_SECTION_HEADER,
    ),
    cursorConfigured: hasMarker(
      path.join(homeDir, '.cursor', 'mcp.json'),
      'pocket-pet-bridge',
    ),
  };
}
