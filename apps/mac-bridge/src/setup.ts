import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  getCommandLookupBinary,
  resolveDeepSeekHarnessConfigPath,
  resolveOpenCodeConfigPath,
} from './platform.js';
import type { BridgeConfig } from './types.js';

export interface ClaudeIntegrationSnippet {
  hooks: Record<string, Array<{ matcher?: string; hooks: Array<{ type: 'command'; command: string }> }>>;
  mcpServers: Record<string, { command: string; args: string[]; env: Record<string, string> }>;
}

export interface CursorMcpSnippet {
  mcpServers: Record<string, { command: string; args: string[]; env: Record<string, string> }>;
}

export interface CursorHooksSnippet {
  version: 1;
  hooks: {
    beforeSubmitPrompt: Array<{ command: string }>;
    stop: Array<{ command: string }>;
  };
}

export interface OpenCodeMcpSnippet {
  mcp: Record<
    string,
    {
      type: 'local';
      command: string[];
      environment: Record<string, string>;
      enabled: boolean;
    }
  >;
}

/** 基础三端接入态（严格保持 M8 对外导出结构向后兼容） */
export interface AgentIntegrationStatus {
  claudeConfigured: boolean;
  codexConfigured: boolean;
  cursorConfigured: boolean;
}

/** 扩展全生态接入态（用于诊断接口、Web 控制中心与桌面版配置面板） */
export interface ExtendedAgentIntegrationStatus extends AgentIntegrationStatus {
  windsurfConfigured: boolean;
  opencodeConfigured: boolean;
  antigravityConfigured: boolean;
  deepseekHarnessConfigured: boolean;
  t3SyncActive: boolean;
}

export type AgentIntegrationTarget =
  | 'claude'
  | 'codex'
  | 'cursor'
  | 'windsurf'
  | 'opencode'
  | 'antigravity'
  | 'deepseek_harness';

export interface AgentIntegrationDescriptor {
  id: AgentIntegrationTarget | 't3_code';
  name: string;
  description: string;
  configPath: string;
  configured: boolean;
  /** 本机是否已检测到该 AI 工具（用于智能优先展示与一键只接入已装工具，避免污染未装目录） */
  installed: boolean;
  autoConfigurable: boolean;
  format: 'json' | 'toml' | 'yaml' | 'runtime';
  snippetPreview: string;
}

export interface ApplyIntegrationResult {
  target: AgentIntegrationTarget;
  writtenPath: string;
  backupPath?: string;
  extraWrittenPaths?: string[];
}

const CODEX_SECTION_HEADER = '[mcp_servers.pocket-pet-bridge]';
const CODEX_ENV_SECTION_HEADER = '[mcp_servers.pocket-pet-bridge.env]';
const DSH_BEGIN_MARKER = '# BEGIN pocket-pet-bridge';
const DSH_END_MARKER = '# END pocket-pet-bridge';
const DSH_PLUGIN_ID = 'mcp-pocket-pet-bridge';
const DSH_MCP_TOOL_CALL_TIMEOUT_MS = 130_000;

function escapeTomlString(value: string): string {
  return value.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
}

/**
 * 解析连接器应使用的 Node 可执行命令：优先使用内嵌 runtime/node(.exe)，缺失时回退到系统 PATH 中的 node。
 */
export function resolveBridgeNodeCommand(
  bridgeRootDir: string,
  platform: NodeJS.Platform = process.platform,
): string {
  const runtimeFileName = platform === 'win32' ? 'node.exe' : 'node';
  const embeddedNode = path.resolve(bridgeRootDir, 'runtime', runtimeFileName);
  if (fs.existsSync(embeddedNode)) {
    return embeddedNode;
  }
  return 'node';
}

function buildSharedMcpServerEntry(options: {
  bridgeRootDir: string;
  config: BridgeConfig;
}): { command: string; args: string[]; env: Record<string, string> } {
  const mcpBin = path.resolve(options.bridgeRootDir, 'bin/mcp-server.mjs');
  const localUrl = `http://127.0.0.1:${options.config.port}`;
  return {
    command: resolveBridgeNodeCommand(options.bridgeRootDir),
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
  const nodeCmd = resolveBridgeNodeCommand(options.bridgeRootDir);
  const hookCommand = nodeCmd === 'node' ? `node "${hookBin}"` : `"${nodeCmd}" "${hookBin}"`;

  return {
    hooks: {
      PreToolUse: [
        {
          matcher: 'Bash|Write|Edit',
          hooks: [
            {
              type: 'command',
              command: hookCommand,
            },
          ],
        },
      ],
      Notification: [
        {
          hooks: [
            {
              type: 'command',
              command: hookCommand,
            },
          ],
        },
      ],
      Stop: [
        {
          hooks: [
            {
              type: 'command',
              command: hookCommand,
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

/** 生成通用多 Agent 运行态通知命令行（零明文密钥） */
function buildAgentNotifyHookCommand(
  options: { bridgeRootDir: string },
  sourceLabel: string,
): string {
  const hookBin = path.resolve(options.bridgeRootDir, 'bin/agent-notify-hook.mjs');
  const nodeCmd = resolveBridgeNodeCommand(options.bridgeRootDir);
  return nodeCmd === 'node'
    ? `node "${hookBin}" --source "${sourceLabel}"`
    : `"${nodeCmd}" "${hookBin}" --source "${sourceLabel}"`;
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

/** 生成 Cursor (~/.cursor/hooks.json) 运行态自动感知 Hooks 配置片段（零明文 Token） */
export function buildCursorHooksSnippet(options: {
  bridgeRootDir: string;
}): CursorHooksSnippet {
  const cmd = buildAgentNotifyHookCommand(options, 'Cursor');
  return {
    version: 1,
    hooks: {
      beforeSubmitPrompt: [{ command: cmd }],
      stop: [{ command: cmd }],
    },
  };
}

/** 生成 Windsurf (~/.codeium/windsurf/mcp_config.json) 标准 MCP 配置片段（零明文 Token） */
export function buildWindsurfMcpSnippet(options: {
  bridgeRootDir: string;
  config: BridgeConfig;
}): CursorMcpSnippet {
  return buildCursorMcpSnippet(options);
}

/** 生成 Antigravity (~/.gemini/antigravity/mcp_config.json) 标准 MCP 配置片段（零明文 Token） */
export function buildAntigravityMcpSnippet(options: {
  bridgeRootDir: string;
  config: BridgeConfig;
}): CursorMcpSnippet {
  return buildCursorMcpSnippet(options);
}

/** 生成 OpenCode (opencode.json) 标准本地 MCP 配置片段（零明文 Token） */
export function buildOpenCodeMcpSnippet(options: {
  bridgeRootDir: string;
  config: BridgeConfig;
}): OpenCodeMcpSnippet {
  const entry = buildSharedMcpServerEntry(options);
  return {
    mcp: {
      'pocket-pet-bridge': {
        type: 'local',
        command: [entry.command, ...entry.args],
        environment: entry.env,
        enabled: true,
      },
    },
  };
}

/** 生成 Codex CLI (~/.codex/config.toml) 标准 MCP Server 与 notify Hook TOML 段落（零明文 Token） */
export function buildCodexMcpTomlBlock(options: {
  bridgeRootDir: string;
  config: BridgeConfig;
}): string {
  const entry = buildSharedMcpServerEntry(options);
  const agentHookBin = path.resolve(options.bridgeRootDir, 'bin/agent-notify-hook.mjs');
  const arg0 = escapeTomlString(entry.args[0] ?? '');
  const url = escapeTomlString(entry.env.POCKET_PET_BRIDGE_URL ?? '');
  const cfgPath = escapeTomlString(entry.env.POCKET_PET_BRIDGE_CONFIG ?? '');
  const notifyLine = `notify = ["${escapeTomlString(entry.command)}", "${escapeTomlString(agentHookBin)}", "--source", "Codex"]`;
  return [
    notifyLine,
    '',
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
 * 将 Pocket Pet MCP Server 安全合并写入 Cursor / Windsurf / Antigravity JSON 文件，保留其他 MCP 并备份旧文件。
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

/** 将 Pocket Pet 运行态通知钩子安全合并写入 Cursor ~/.cursor/hooks.json（保留既有规则并备份旧文件） */
export function mergeCursorHooksFile(
  hooksFilePath: string,
  snippet: CursorHooksSnippet,
): { backupPath?: string; writtenPath: string } {
  let current: Record<string, unknown> = {};
  let backupPath: string | undefined;

  if (fs.existsSync(hooksFilePath)) {
    const raw = fs.readFileSync(hooksFilePath, 'utf8');
    if (raw.trim()) {
      current = JSON.parse(raw) as Record<string, unknown>;
    }
    backupPath = `${hooksFilePath}.bak`;
    fs.writeFileSync(backupPath, raw, 'utf8');
  }

  const existingHooks = (current.hooks as Record<string, unknown[]> | undefined) ?? {};
  const mergedHooks: Record<string, unknown[]> = { ...existingHooks };
  for (const [eventName, entries] of Object.entries(snippet.hooks)) {
    const prevList = Array.isArray(existingHooks[eventName]) ? existingHooks[eventName] : [];
    const targetCmd = entries[0]?.command;
    const filteredPrev = prevList.filter((item) => {
      if (!item || typeof item !== 'object') return true;
      const cmd = (item as { command?: unknown }).command;
      if (typeof cmd !== 'string') return true;
      return !cmd.includes('agent-notify-hook.mjs') && cmd !== targetCmd;
    });
    mergedHooks[eventName] = [...filteredPrev, ...entries];
  }

  const merged = {
    version: typeof current.version === 'number' ? current.version : 1,
    ...current,
    hooks: mergedHooks,
  };

  fs.mkdirSync(path.dirname(hooksFilePath), { recursive: true });
  fs.writeFileSync(hooksFilePath, `${JSON.stringify(merged, null, 2)}\n`, 'utf8');
  return { backupPath, writtenPath: hooksFilePath };
}

/** 将 Pocket Pet MCP 安全合并写入 Windsurf 配置文件 */
export function mergeWindsurfMcpFile(
  mcpFilePath: string,
  snippet: CursorMcpSnippet,
): { backupPath?: string; writtenPath: string } {
  return mergeCursorMcpFile(mcpFilePath, snippet);
}

/** 将 Pocket Pet MCP 安全合并写入 Antigravity 配置文件 */
export function mergeAntigravityMcpFile(
  mcpFilePath: string,
  snippet: CursorMcpSnippet,
): { backupPath?: string; writtenPath: string } {
  return mergeCursorMcpFile(mcpFilePath, snippet);
}

/** 将 Pocket Pet MCP 安全合并写入 OpenCode 配置文件（保留其他字段与已有 mcp 条目） */
export function mergeOpenCodeConfigFile(
  configFilePath: string,
  snippet: OpenCodeMcpSnippet,
): { backupPath?: string; writtenPath: string } {
  let current: Record<string, unknown> = {};
  let backupPath: string | undefined;

  if (fs.existsSync(configFilePath)) {
    const raw = fs.readFileSync(configFilePath, 'utf8');
    if (raw.trim()) {
      current = JSON.parse(raw) as Record<string, unknown>;
    }
    backupPath = `${configFilePath}.bak`;
    fs.writeFileSync(backupPath, raw, 'utf8');
  }

  const existingMcp = (current.mcp as Record<string, unknown> | undefined) ?? {};
  const merged = {
    ...current,
    mcp: {
      ...existingMcp,
      ...snippet.mcp,
    },
  };

  fs.mkdirSync(path.dirname(configFilePath), { recursive: true });
  fs.writeFileSync(configFilePath, `${JSON.stringify(merged, null, 2)}\n`, 'utf8');
  return { backupPath, writtenPath: configFilePath };
}

function trimBlankEdges(lines: string[]): string[] {
  let start = 0;
  let end = lines.length;
  while (start < end && lines[start]?.trim() === '') start++;
  while (end > start && lines[end - 1]?.trim() === '') end--;
  return lines.slice(start, end);
}

/**
 * 将 Codex notify 顶层键、`[mcp_servers.pocket-pet-bridge]` 与 `.env` 段落幂等合并写入 `~/.codex/config.toml`：
 * - 将 `notify = [...]` 严格置于 TOML 根表（首个 `[section]` 之前），不落入其他 section 下方；
 * - 若用户已自定义其他 `notify = ...` 则保留用户配置不覆盖；
 * - 重复运行幂等更新且首次覆盖生成 `.bak`。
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

  // 拆分传入 block 的根表键（如 notify = [...]）与 [section] 段落
  const blockLines = tomlBlock.split(/\r?\n/);
  const blockFirstSecIdx = blockLines.findIndex((line) => {
    const t = line.trim();
    return t.startsWith('[') && t.endsWith(']');
  });
  const incomingRootLines =
    blockFirstSecIdx === -1
      ? []
      : trimBlankEdges(blockLines.slice(0, blockFirstSecIdx));
  const incomingSectionLines =
    blockFirstSecIdx === -1
      ? trimBlankEdges(blockLines)
      : trimBlankEdges(blockLines.slice(blockFirstSecIdx));

  // 拆分已有内容的根表区域与既有 section 区域
  const keptFirstSecIdx = kept.findIndex((line) => {
    const t = line.trim();
    return t.startsWith('[') && t.endsWith(']');
  });
  const rawRootLines =
    keptFirstSecIdx === -1 ? kept : kept.slice(0, keptFirstSecIdx);
  const existingSectionLines =
    keptFirstSecIdx === -1 ? [] : trimBlankEdges(kept.slice(keptFirstSecIdx));

  const cleanedRootLines = trimBlankEdges(
    rawRootLines.filter(
      (line) => !(/^\s*notify\s*=/.test(line) && line.includes('agent-notify-hook.mjs')),
    ),
  );
  const hasCustomNotify = cleanedRootLines.some((line) => /^\s*notify\s*=/.test(line));
  if (!hasCustomNotify && incomingRootLines.length > 0) {
    cleanedRootLines.push(...incomingRootLines);
  }

  const sections: string[] = [];
  if (cleanedRootLines.length > 0) sections.push(cleanedRootLines.join('\n'));
  if (existingSectionLines.length > 0) sections.push(existingSectionLines.join('\n'));
  if (incomingSectionLines.length > 0) sections.push(incomingSectionLines.join('\n'));

  const nextContent = sections.length > 0 ? `${sections.join('\n\n')}\n` : '';

  fs.mkdirSync(path.dirname(configTomlPath), { recursive: true });
  fs.writeFileSync(configTomlPath, nextContent, 'utf8');
  return { backupPath, writtenPath: configTomlPath };
}

/** 安全格式化 YAML 标量字符串（单引号按字面量保留反斜杠，避免 Windows 路径转义问题） */
function formatYamlScalar(value: string): string {
  if (/[\r\n\u0000-\u001f]/.test(value)) {
    return JSON.stringify(value);
  }
  return `'${value.replaceAll("'", "''")}'`;
}

/**
 * 生成 DeepSeek Harness (`$DSH_HOME/cordis.patch.yml`) 标准 Cordis Patch YAML 段落（零明文 Token）。
 * 通过内置 `@deepseek-ai/dsh-mcp-client` 独立插入，跨 web / headless / acp / sdk 全 profile 生效，
 * 且不覆盖 `mcp-manager` 的 Settings 可编辑表单。
 */
export function buildDeepSeekHarnessPatchYaml(options: {
  bridgeRootDir: string;
  config: BridgeConfig;
}): string {
  const entry = buildSharedMcpServerEntry(options);
  const arg0 = entry.args[0] ?? '';
  const url = entry.env.POCKET_PET_BRIDGE_URL ?? '';
  const cfgPath = entry.env.POCKET_PET_BRIDGE_CONFIG ?? '';
  return [
    DSH_BEGIN_MARKER,
    '- insert:',
    `    - id: ${DSH_PLUGIN_ID}`,
    `      name: '@deepseek-ai/dsh-mcp-client'`,
    '      config:',
    `        serverName: 'pocket-pet-bridge'`,
    `        transport: 'stdio'`,
    `        command: ${formatYamlScalar(entry.command)}`,
    '        args:',
    `          - ${formatYamlScalar(arg0)}`,
    '        env:',
    `          POCKET_PET_BRIDGE_URL: ${formatYamlScalar(url)}`,
    `          POCKET_PET_BRIDGE_CONFIG: ${formatYamlScalar(cfgPath)}`,
    `        toolCallTimeoutMs: ${DSH_MCP_TOOL_CALL_TIMEOUT_MS}`,
    '        failOnStartupError: false',
    DSH_END_MARKER,
  ].join('\n');
}

/** 移除已由 Pocket Pet 托管的 `# BEGIN pocket-pet-bridge` ... `# END pocket-pet-bridge` 区块 */
function stripManagedDshBlock(lines: string[]): string[] {
  const kept: string[] = [];
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i] ?? '';
    if (line.trim() === DSH_BEGIN_MARKER) {
      const endIndex = lines.findIndex(
        (candidate, idx) => idx > i && candidate.trim() === DSH_END_MARKER,
      );
      if (endIndex >= 0) {
        i = endIndex;
        continue;
      }
    }
    kept.push(line);
  }
  return kept;
}

/** 识别并移除旧版/手工写入且仅包含 pocket-pet-bridge 的顶层 `- insert:` 块，避免重复 serverName */
function stripUnmanagedPocketPetInsertBlocks(lines: string[]): string[] {
  const kept: string[] = [];
  let i = 0;
  while (i < lines.length) {
    const line = lines[i] ?? '';
    if (!/^-\s/.test(line)) {
      kept.push(line);
      i++;
      continue;
    }
    let end = i + 1;
    while (end < lines.length) {
      const next = lines[end] ?? '';
      if (/^-\s/.test(next) || (next.trim() !== '' && !next.startsWith(' ') && !next.startsWith('\t'))) {
        break;
      }
      end++;
    }
    const block = lines.slice(i, end);
    const blockText = block.join('\n');
    const isSinglePocketPetInsert =
      /^-\s+insert\s*:/.test(line.trim()) &&
      (blockText.includes(DSH_PLUGIN_ID) ||
        /serverName:\s*['"]?pocket-pet-bridge['"]?/.test(blockText)) &&
      (blockText.match(/^\s+-\s+id\s*:/gm)?.length ?? 0) <= 1;
    if (!isSinglePocketPetInsert) {
      kept.push(...block);
    }
    i = end;
  }
  return kept;
}

/** 清理 DSH 默认空模板 `[]` 并拒绝破坏非空行内数组（如 `[{ id: ... }]`） */
function normalizeExistingDshLines(lines: string[]): string[] {
  const nonComment = lines.filter((line) => {
    const trimmed = line.trim();
    return trimmed !== '' && !trimmed.startsWith('#');
  });
  const compact = nonComment.map((line) => line.trim()).join('');
  if (compact === '' || compact === '[]') {
    return lines.filter((line) => {
      const trimmed = line.trim();
      return trimmed === '' || trimmed.startsWith('#');
    });
  }
  if (compact.startsWith('[') && compact.endsWith(']')) {
    throw new Error(
      'DeepSeek Harness 的 cordis.patch.yml 当前使用非空行内数组格式（[...]），为避免破坏原配置请先改为块级列表或手动合并片段。',
    );
  }
  return lines;
}

/**
 * 将 `@deepseek-ai/dsh-mcp-client` 段落幂等合并写入 DeepSeek Harness `$DSH_HOME/cordis.patch.yml`：
 * 保留所有非 Pocket Pet patch 条目、注释与 `!!js` 标签，兼容 DSH 空 `[]` 模板，首次覆盖生成 `.bak`。
 */
export function mergeDeepSeekHarnessPatchFile(
  patchFilePath: string,
  yamlBlock: string,
): { backupPath?: string; writtenPath: string } {
  let raw = '';
  const existed = fs.existsSync(patchFilePath);
  if (existed) {
    raw = fs.readFileSync(patchFilePath, 'utf8');
  }

  const lines = raw ? raw.split(/\r?\n/) : [];
  const withoutManaged = stripManagedDshBlock(lines);
  const withoutLegacy = stripUnmanagedPocketPetInsertBlocks(withoutManaged);
  const kept = normalizeExistingDshLines(withoutLegacy);

  while (kept.length > 0 && kept[kept.length - 1]?.trim() === '') {
    kept.pop();
  }

  let backupPath: string | undefined;
  if (existed) {
    backupPath = `${patchFilePath}.bak`;
    fs.writeFileSync(backupPath, raw, 'utf8');
  }

  const nextContent =
    kept.length > 0 ? `${kept.join('\n')}\n\n${yamlBlock}\n` : `${yamlBlock}\n`;

  fs.mkdirSync(path.dirname(patchFilePath), { recursive: true });
  fs.writeFileSync(patchFilePath, nextContent, 'utf8');
  return { backupPath, writtenPath: patchFilePath };
}

function hasFileMarker(filePath: string, marker: string): boolean {
  if (!fs.existsSync(filePath)) return false;
  try {
    return fs.readFileSync(filePath, 'utf8').includes(marker);
  } catch {
    return false;
  }
}

/** 解析各 AI 工具在本机的默认配置文件路径（支持 macOS / Windows / Linux） */
export function resolveIntegrationPaths(
  homeDir: string,
  platform: NodeJS.Platform = process.platform,
  env: NodeJS.ProcessEnv = process.env,
): Record<AgentIntegrationTarget, string> {
  return {
    claude: path.join(homeDir, '.claude', 'settings.json'),
    codex: path.join(homeDir, '.codex', 'config.toml'),
    cursor: path.join(homeDir, '.cursor', 'mcp.json'),
    windsurf: path.join(homeDir, '.codeium', 'windsurf', 'mcp_config.json'),
    opencode: resolveOpenCodeConfigPath(homeDir, platform, env),
    antigravity: path.join(homeDir, '.gemini', 'antigravity', 'mcp_config.json'),
    deepseek_harness: resolveDeepSeekHarnessConfigPath(homeDir, env),
  };
}

/** 检测本机 Claude Code / Codex CLI / Cursor 是否已接入 pocket-pet-bridge（保持 M8 向后兼容） */
export function detectInstalledAgentIntegrations(homeDir: string): AgentIntegrationStatus {
  const paths = resolveIntegrationPaths(homeDir);
  return {
    claudeConfigured: hasFileMarker(paths.claude, 'pocket-pet-bridge'),
    codexConfigured: hasFileMarker(paths.codex, CODEX_SECTION_HEADER),
    cursorConfigured: hasFileMarker(paths.cursor, 'pocket-pet-bridge'),
  };
}

/** 检测全部 7 大可配置 AI 工具 + T3 Code 运行态接入情况 */
export function detectExtendedAgentIntegrations(
  homeDir: string,
  options?: {
    platform?: NodeJS.Platform;
    env?: NodeJS.ProcessEnv;
    t3SyncActive?: boolean;
  },
): ExtendedAgentIntegrationStatus {
  const paths = resolveIntegrationPaths(homeDir, options?.platform, options?.env);
  return {
    claudeConfigured: hasFileMarker(paths.claude, 'pocket-pet-bridge'),
    codexConfigured: hasFileMarker(paths.codex, CODEX_SECTION_HEADER),
    cursorConfigured: hasFileMarker(paths.cursor, 'pocket-pet-bridge'),
    windsurfConfigured: hasFileMarker(paths.windsurf, 'pocket-pet-bridge'),
    opencodeConfigured: hasFileMarker(paths.opencode, 'pocket-pet-bridge'),
    antigravityConfigured: hasFileMarker(paths.antigravity, 'pocket-pet-bridge'),
    deepseekHarnessConfigured: hasFileMarker(paths.deepseek_harness, 'pocket-pet-bridge'),
    t3SyncActive: Boolean(options?.t3SyncActive),
  };
}

function defaultCommandExists(cmd: string, platform: NodeJS.Platform): boolean {
  try {
    execFileSync(getCommandLookupBinary(platform), [cmd], {
      stdio: 'ignore',
      timeout: 600,
    });
    return true;
  } catch {
    return false;
  }
}

function defaultAppBundleExists(appName: string, homeDir: string, platform: NodeJS.Platform): boolean {
  if (platform !== 'darwin') return false;
  return (
    fs.existsSync(path.join('/Applications', appName)) ||
    fs.existsSync(path.join(homeDir, 'Applications', appName))
  );
}

/** 探测本机各 AI 工具是否已安装（按配置目录存在、已接入、或宿主机命令/应用包存在综合判定） */
export function detectInstalledAgentTools(
  homeDir: string,
  options?: {
    platform?: NodeJS.Platform;
    env?: NodeJS.ProcessEnv;
    t3SyncActive?: boolean;
    /** 仅真实宿主机或显式指定时探测系统 PATH / /Applications，确保使用临时 homeDir 的单测完全隔离 */
    probeSystemBinaries?: boolean;
    commandExists?: (cmd: string) => boolean;
    appBundleExists?: (appName: string) => boolean;
  },
): Record<AgentIntegrationTarget | 't3_code', boolean> {
  const platform = options?.platform ?? process.platform;
  const paths = resolveIntegrationPaths(homeDir, platform, options?.env);
  const probeSystem =
    options?.probeSystemBinaries ??
    (Boolean(options?.commandExists || options?.appBundleExists) ||
      path.resolve(homeDir) === path.resolve(os.homedir()));

  const hasCmd = (cmd: string): boolean => {
    if (!probeSystem) return false;
    return options?.commandExists
      ? options.commandExists(cmd)
      : defaultCommandExists(cmd, platform);
  };
  const hasApp = (appName: string): boolean => {
    if (!probeSystem) return false;
    return options?.appBundleExists
      ? options.appBundleExists(appName)
      : defaultAppBundleExists(appName, homeDir, platform);
  };
  const hasDirOrFile = (targetPath: string): boolean =>
    fs.existsSync(targetPath) || fs.existsSync(path.dirname(targetPath));

  return {
    claude: hasDirOrFile(paths.claude) || hasCmd('claude'),
    codex: hasDirOrFile(paths.codex) || hasCmd('codex'),
    cursor: hasDirOrFile(paths.cursor) || hasCmd('cursor') || hasApp('Cursor.app'),
    windsurf: hasDirOrFile(paths.windsurf) || hasCmd('windsurf') || hasApp('Windsurf.app'),
    opencode: hasDirOrFile(paths.opencode) || hasCmd('opencode'),
    antigravity:
      hasDirOrFile(paths.antigravity) ||
      hasCmd('agy') ||
      hasCmd('antigravity') ||
      hasApp('Antigravity.app'),
    deepseek_harness: hasDirOrFile(paths.deepseek_harness) || hasCmd('dsh'),
    t3_code: Boolean(options?.t3SyncActive),
  };
}

/** 列出全部 AI 工具接入描述符（供 Web 控制中心、移动端/桌面版设置页与 CLI 统一展示，零明文密钥） */
export function listAgentIntegrationDescriptors(options: {
  homeDir: string;
  bridgeRootDir: string;
  config: BridgeConfig;
  platform?: NodeJS.Platform;
  env?: NodeJS.ProcessEnv;
  t3SyncActive?: boolean;
  probeSystemBinaries?: boolean;
  commandExists?: (cmd: string) => boolean;
  appBundleExists?: (appName: string) => boolean;
}): AgentIntegrationDescriptor[] {
  const paths = resolveIntegrationPaths(options.homeDir, options.platform, options.env);
  const status = detectExtendedAgentIntegrations(options.homeDir, {
    platform: options.platform,
    env: options.env,
    t3SyncActive: options.t3SyncActive,
  });
  const installedMap = detectInstalledAgentTools(options.homeDir, {
    platform: options.platform,
    env: options.env,
    t3SyncActive: options.t3SyncActive,
    probeSystemBinaries: options.probeSystemBinaries,
    commandExists: options.commandExists,
    appBundleExists: options.appBundleExists,
  });

  const claudeSnippet = buildClaudeIntegrationSnippet(options);
  const codexToml = buildCodexMcpTomlBlock(options);
  const cursorSnippet = buildCursorMcpSnippet(options);
  const windsurfSnippet = buildWindsurfMcpSnippet(options);
  const opencodeSnippet = buildOpenCodeMcpSnippet(options);
  const antigravitySnippet = buildAntigravityMcpSnippet(options);
  const deepseekHarnessYaml = buildDeepSeekHarnessPatchYaml(options);

  return [
    {
      id: 'claude',
      name: 'Claude Code',
      description: '自动挂载 PreToolUse 风险分级审批 Hook + MCP Server',
      configPath: paths.claude,
      configured: status.claudeConfigured,
      installed: installedMap.claude || status.claudeConfigured,
      autoConfigurable: true,
      format: 'json',
      snippetPreview: JSON.stringify(claudeSnippet, null, 2),
    },
    {
      id: 'codex',
      name: 'Codex CLI',
      description: '向 config.toml 幂等合并 MCP Server 与回合结束 notify 运行态感知',
      configPath: paths.codex,
      configured: status.codexConfigured,
      installed: installedMap.codex || status.codexConfigured,
      autoConfigurable: true,
      format: 'toml',
      snippetPreview: codexToml,
    },
    {
      id: 'cursor',
      name: 'Cursor',
      description: '向 ~/.cursor/mcp.json 与 hooks.json 安全接入 MCP 及运行态自动感知',
      configPath: paths.cursor,
      configured: status.cursorConfigured,
      installed: installedMap.cursor || status.cursorConfigured,
      autoConfigurable: true,
      format: 'json',
      snippetPreview: JSON.stringify(cursorSnippet, null, 2),
    },
    {
      id: 'windsurf',
      name: 'Windsurf',
      description: '向 Windsurf MCP 配置安全接入决策与伴工工具',
      configPath: paths.windsurf,
      configured: status.windsurfConfigured,
      installed: installedMap.windsurf || status.windsurfConfigured,
      autoConfigurable: true,
      format: 'json',
      snippetPreview: JSON.stringify(windsurfSnippet, null, 2),
    },
    {
      id: 'opencode',
      name: 'OpenCode',
      description: '按 OpenCode 标准本地 MCP 协议接入 opencode.json',
      configPath: paths.opencode,
      configured: status.opencodeConfigured,
      installed: installedMap.opencode || status.opencodeConfigured,
      autoConfigurable: true,
      format: 'json',
      snippetPreview: JSON.stringify(opencodeSnippet, null, 2),
    },
    {
      id: 'antigravity',
      name: 'Antigravity',
      description: '向 Antigravity MCP 配置接入 Pocket Pet 协同工具',
      configPath: paths.antigravity,
      configured: status.antigravityConfigured,
      installed: installedMap.antigravity || status.antigravityConfigured,
      autoConfigurable: true,
      format: 'json',
      snippetPreview: JSON.stringify(antigravitySnippet, null, 2),
    },
    {
      id: 'deepseek_harness',
      name: 'DeepSeek Harness',
      description: '向 cordis.patch.yml 安全插入 dsh-mcp-client，跨全 profile 接入 MCP 工具',
      configPath: paths.deepseek_harness,
      configured: status.deepseekHarnessConfigured,
      installed: installedMap.deepseek_harness || status.deepseekHarnessConfigured,
      autoConfigurable: true,
      format: 'yaml',
      snippetPreview: deepseekHarnessYaml,
    },
    {
      id: 't3_code',
      name: 'T3 Code',
      description: '在 T3 Code 环境下通过 T3_ACP_MCP_NODE 自动双向同步线程与待决问题',
      configPath: '运行时环境变量自动检测（无需手动改文件）',
      configured: status.t3SyncActive,
      installed: installedMap.t3_code,
      autoConfigurable: false,
      format: 'runtime',
      snippetPreview: '在 T3 Code 终端中运行桌面连接器即可自动启用双向同步。',
    },
  ];
}

const ALL_CONFIGURABLE_TARGETS: AgentIntegrationTarget[] = [
  'claude',
  'codex',
  'cursor',
  'windsurf',
  'opencode',
  'antigravity',
  'deepseek_harness',
];

/** 按目标一键安全合并 AI 工具配置（支持单目标、'detected' 仅已安装工具与 'all' 全量，零明文 Token） */
export function applyAgentIntegration(options: {
  target: AgentIntegrationTarget | 'detected' | 'all';
  homeDir: string;
  bridgeRootDir: string;
  config: BridgeConfig;
  platform?: NodeJS.Platform;
  env?: NodeJS.ProcessEnv;
  probeSystemBinaries?: boolean;
  commandExists?: (cmd: string) => boolean;
  appBundleExists?: (appName: string) => boolean;
}): ApplyIntegrationResult[] {
  const paths = resolveIntegrationPaths(options.homeDir, options.platform, options.env);
  let targets: AgentIntegrationTarget[];
  if (options.target === 'all') {
    targets = ALL_CONFIGURABLE_TARGETS;
  } else if (options.target === 'detected') {
    const installed = detectInstalledAgentTools(options.homeDir, {
      platform: options.platform,
      env: options.env,
      probeSystemBinaries: options.probeSystemBinaries,
      commandExists: options.commandExists,
      appBundleExists: options.appBundleExists,
    });
    targets = ALL_CONFIGURABLE_TARGETS.filter((t) => installed[t]);
  } else {
    targets = [options.target];
  }

  const results: ApplyIntegrationResult[] = [];
  for (const target of targets) {
    switch (target) {
      case 'claude': {
        const res = mergeClaudeSettingsFile(
          paths.claude,
          buildClaudeIntegrationSnippet(options),
        );
        results.push({ target, ...res });
        break;
      }
      case 'codex': {
        const res = mergeCodexConfigToml(
          paths.codex,
          buildCodexMcpTomlBlock(options),
        );
        results.push({ target, ...res });
        break;
      }
      case 'cursor': {
        const res = mergeCursorMcpFile(
          paths.cursor,
          buildCursorMcpSnippet(options),
        );
        const cursorHooksPath = path.join(path.dirname(paths.cursor), 'hooks.json');
        mergeCursorHooksFile(cursorHooksPath, buildCursorHooksSnippet(options));
        results.push({ target, ...res, extraWrittenPaths: [cursorHooksPath] });
        break;
      }
      case 'windsurf': {
        const res = mergeWindsurfMcpFile(
          paths.windsurf,
          buildWindsurfMcpSnippet(options),
        );
        results.push({ target, ...res });
        break;
      }
      case 'opencode': {
        const res = mergeOpenCodeConfigFile(
          paths.opencode,
          buildOpenCodeMcpSnippet(options),
        );
        results.push({ target, ...res });
        break;
      }
      case 'antigravity': {
        const res = mergeAntigravityMcpFile(
          paths.antigravity,
          buildAntigravityMcpSnippet(options),
        );
        results.push({ target, ...res });
        break;
      }
      case 'deepseek_harness': {
        const res = mergeDeepSeekHarnessPatchFile(
          paths.deepseek_harness,
          buildDeepSeekHarnessPatchYaml(options),
        );
        results.push({ target, ...res });
        break;
      }
    }
  }
  return results;
}
