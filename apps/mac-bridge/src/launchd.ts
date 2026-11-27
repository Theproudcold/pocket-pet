import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export const MAC_BRIDGE_LAUNCH_LABEL = 'com.pocketpet.mac-bridge';

export interface LaunchAgentPaths {
  label: string;
  plistPath: string;
  logDir: string;
  stdoutLogPath: string;
  stderrLogPath: string;
}

export interface LaunchAgentStatus {
  label: string;
  plistPath: string;
  installed: boolean;
  stdoutLogPath: string;
  stderrLogPath: string;
  loaded: boolean;
}

export interface BuildLaunchAgentPlistOptions {
  label?: string;
  nodeExecutable: string;
  cliScriptPath: string;
  workingDirectory: string;
  configFilePath: string;
  stdoutLogPath: string;
  stderrLogPath: string;
}

export type LaunchctlRunner = (args: string[]) => { ok: boolean; output: string };

function escapeXml(value: string): string {
  return value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');
}

export function resolveLaunchAgentPaths(homeDir = os.homedir()): LaunchAgentPaths {
  const plistPath = path.join(homeDir, 'Library', 'LaunchAgents', `${MAC_BRIDGE_LAUNCH_LABEL}.plist`);
  const logDir = path.join(homeDir, '.pocket-pet', 'logs');
  return {
    label: MAC_BRIDGE_LAUNCH_LABEL,
    plistPath,
    logDir,
    stdoutLogPath: path.join(logDir, 'mac-bridge.out.log'),
    stderrLogPath: path.join(logDir, 'mac-bridge.err.log'),
  };
}

function buildLaunchAgentPath(nodeExecutable: string): string {
  const nodeBinDir = path.dirname(nodeExecutable);
  const candidates = [
    nodeBinDir,
    '/opt/homebrew/bin',
    '/opt/homebrew/sbin',
    '/usr/local/bin',
    '/usr/bin',
    '/bin',
    '/usr/sbin',
    '/sbin',
  ].filter(Boolean);
  return Array.from(new Set(candidates)).join(':');
}

/**
 * 生成 macOS launchd LaunchAgent plist XML。
 * 严格禁止写入 Bearer Token 或任何 API Key：服务启动后由 config.ts 按 0600 配置文件实时加载。
 */
export function buildLaunchAgentPlist(options: BuildLaunchAgentPlistOptions): string {
  const label = options.label ?? MAC_BRIDGE_LAUNCH_LABEL;
  const servicePath = buildLaunchAgentPath(options.nodeExecutable);
  return [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
    '<plist version="1.0">',
    '<dict>',
    '  <key>Label</key>',
    `  <string>${escapeXml(label)}</string>`,
    '  <key>ProgramArguments</key>',
    '  <array>',
    `    <string>${escapeXml(options.nodeExecutable)}</string>`,
    `    <string>${escapeXml(options.cliScriptPath)}</string>`,
    '  </array>',
    '  <key>WorkingDirectory</key>',
    `  <string>${escapeXml(options.workingDirectory)}</string>`,
    '  <key>EnvironmentVariables</key>',
    '  <dict>',
    '    <key>PATH</key>',
    `    <string>${escapeXml(servicePath)}</string>`,
    '    <key>POCKET_PET_BRIDGE_CONFIG</key>',
    `    <string>${escapeXml(options.configFilePath)}</string>`,
    '  </dict>',
    '  <key>RunAtLoad</key>',
    '  <true/>',
    '  <key>KeepAlive</key>',
    '  <true/>',
    '  <key>StandardOutPath</key>',
    `  <string>${escapeXml(options.stdoutLogPath)}</string>`,
    '  <key>StandardErrorPath</key>',
    `  <string>${escapeXml(options.stderrLogPath)}</string>`,
    '</dict>',
    '</plist>',
    '',
  ].join('\n');
}

function defaultLaunchctlRunner(args: string[]): { ok: boolean; output: string } {
  try {
    const out = execFileSync('launchctl', args, {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    return { ok: true, output: out.trim() };
  } catch (error) {
    const err = error as { stderr?: Buffer | string; message?: string };
    const stderr =
      typeof err.stderr === 'string'
        ? err.stderr.trim()
        : err.stderr instanceof Buffer
          ? err.stderr.toString('utf8').trim()
          : err.message ?? 'launchctl failed';
    return { ok: false, output: stderr };
  }
}

function guiDomain(): string {
  const uid = typeof process.getuid === 'function' ? process.getuid() : 501;
  return `gui/${uid}`;
}

export function installLaunchAgent(options: {
  homeDir?: string;
  nodeExecutable?: string;
  cliScriptPath: string;
  workingDirectory: string;
  configFilePath: string;
  loadNow?: boolean;
  launchctl?: LaunchctlRunner;
}): {
  paths: LaunchAgentPaths;
  loaded: boolean;
  launchctlMessage?: string;
} {
  const paths = resolveLaunchAgentPaths(options.homeDir);
  fs.mkdirSync(path.dirname(paths.plistPath), { recursive: true });
  fs.mkdirSync(paths.logDir, { recursive: true });

  const plistContent = buildLaunchAgentPlist({
    label: paths.label,
    nodeExecutable: options.nodeExecutable ?? process.execPath,
    cliScriptPath: options.cliScriptPath,
    workingDirectory: options.workingDirectory,
    configFilePath: options.configFilePath,
    stdoutLogPath: paths.stdoutLogPath,
    stderrLogPath: paths.stderrLogPath,
  });

  fs.writeFileSync(paths.plistPath, plistContent, { encoding: 'utf8', mode: 0o644 });

  if (!options.loadNow) {
    return { paths, loaded: false };
  }

  const run = options.launchctl ?? defaultLaunchctlRunner;
  const domain = guiDomain();
  const target = `${domain}/${paths.label}`;
  // 先尝试卸载旧实例（若未加载会返回非 0，忽略即可）
  const bootedOut = run(['bootout', target]);
  // macOS launchd 的 bootout 为异步卸载，等待旧服务从 domain 彻底退出后再 bootstrap，避免 5: Input/output error
  if (bootedOut.ok && !options.launchctl) {
    const sleepBuf = new Int32Array(new SharedArrayBuffer(4));
    for (let waitIdx = 0; waitIdx < 15; waitIdx += 1) {
      Atomics.wait(sleepBuf, 0, 0, 200);
      if (!run(['print', target]).ok) {
        break;
      }
    }
    // 额外留出短暂内核回收窗口
    Atomics.wait(sleepBuf, 0, 0, 450);
  }
  let boot = run(['bootstrap', domain, paths.plistPath]);
  if (!boot.ok && !options.launchctl) {
    const sleepBuf = new Int32Array(new SharedArrayBuffer(4));
    for (let attempt = 0; attempt < 5 && !boot.ok; attempt += 1) {
      Atomics.wait(sleepBuf, 0, 0, 300);
      boot = run(['bootstrap', domain, paths.plistPath]);
    }
    if (!boot.ok) {
      const kick = run(['kickstart', '-k', target]);
      if (kick.ok) {
        boot = { ok: true, output: kick.output };
      }
    }
  }
  return {
    paths,
    loaded: boot.ok,
    launchctlMessage: boot.output || undefined,
  };
}

export function uninstallLaunchAgent(options?: {
  homeDir?: string;
  unloadNow?: boolean;
  launchctl?: LaunchctlRunner;
}): {
  paths: LaunchAgentPaths;
  removed: boolean;
  unloaded: boolean;
} {
  const paths = resolveLaunchAgentPaths(options?.homeDir);
  let unloaded = false;
  if (options?.unloadNow) {
    const run = options.launchctl ?? defaultLaunchctlRunner;
    const res = run(['bootout', `${guiDomain()}/${paths.label}`]);
    unloaded = res.ok;
  }
  let removed = false;
  if (fs.existsSync(paths.plistPath)) {
    fs.unlinkSync(paths.plistPath);
    removed = true;
  }
  return { paths, removed, unloaded };
}

export function getLaunchAgentStatus(options?: {
  homeDir?: string;
  checkLaunchctl?: boolean;
  launchctl?: LaunchctlRunner;
}): LaunchAgentStatus {
  const paths = resolveLaunchAgentPaths(options?.homeDir);
  const installed = fs.existsSync(paths.plistPath);
  let loaded = false;
  if (options?.checkLaunchctl) {
    const run = options.launchctl ?? defaultLaunchctlRunner;
    const res = run(['print', `${guiDomain()}/${paths.label}`]);
    loaded = res.ok;
  }
  return {
    label: paths.label,
    plistPath: paths.plistPath,
    installed,
    stdoutLogPath: paths.stdoutLogPath,
    stderrLogPath: paths.stderrLogPath,
    loaded,
  };
}
