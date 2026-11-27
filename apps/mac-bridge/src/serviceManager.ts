import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  getLaunchAgentStatus,
  installLaunchAgent,
  MAC_BRIDGE_LAUNCH_LABEL,
  uninstallLaunchAgent,
  type LaunchctlRunner,
} from './launchd.js';
import { resolveDesktopPlatform, type DesktopPlatform } from './platform.js';

export type DesktopServiceManagerKind = 'launchd' | 'systemd' | 'windows_startup';

export interface DesktopServiceStatus {
  platform: DesktopPlatform;
  manager: DesktopServiceManagerKind;
  label: string;
  configPath: string;
  installed: boolean;
  running: boolean;
  stdoutLogPath: string;
  stderrLogPath: string;
}

export interface DesktopServiceActionResult {
  status: DesktopServiceStatus;
  ok: boolean;
  message?: string;
}

export type ServiceCommandRunner = (
  cmd: string,
  args: string[],
) => { ok: boolean; output: string };

const SYSTEMD_SERVICE_NAME = 'pocket-pet-bridge.service';
const WINDOWS_STARTUP_SCRIPT_NAME = 'PocketPetBridge.vbs';

function defaultServiceRunner(cmd: string, args: string[]): { ok: boolean; output: string } {
  try {
    const out = execFileSync(cmd, args, {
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
          : err.message ?? `${cmd} failed`;
    return { ok: false, output: stderr };
  }
}

function escapeSystemdArg(value: string): string {
  return `"${value.replaceAll('\\', '\\\\').replaceAll('"', '\\"')}"`;
}

function escapeVbsString(value: string): string {
  return value.replaceAll('"', '""');
}

/** 生成 Linux systemd --user 守护配置（零明文密钥：运行时从 0600 配置文件加载） */
export function buildSystemdServiceUnit(options: {
  nodeExecutable: string;
  cliScriptPath: string;
  workingDirectory: string;
  configFilePath: string;
  stdoutLogPath: string;
  stderrLogPath: string;
}): string {
  return [
    '[Unit]',
    'Description=Pocket Pet Desktop Connector',
    'After=network-online.target',
    '',
    '[Service]',
    'Type=simple',
    `WorkingDirectory=${options.workingDirectory}`,
    `Environment=POCKET_PET_BRIDGE_CONFIG=${options.configFilePath}`,
    `ExecStart=${escapeSystemdArg(options.nodeExecutable)} ${escapeSystemdArg(options.cliScriptPath)}`,
    'Restart=on-failure',
    'RestartSec=3',
    `StandardOutput=append:${options.stdoutLogPath}`,
    `StandardError=append:${options.stderrLogPath}`,
    '',
    '[Install]',
    'WantedBy=default.target',
    '',
  ].join('\n');
}

/** 生成 Windows 开机静默启动 VBScript（零明文密钥、不弹出黑色终端窗口） */
export function buildWindowsStartupScript(options: {
  nodeExecutable: string;
  cliScriptPath: string;
  workingDirectory: string;
  configFilePath: string;
}): string {
  const cmd = `""${options.nodeExecutable}"" ""${options.cliScriptPath}""`;
  return [
    'Set WshShell = CreateObject("WScript.Shell")',
    `WshShell.CurrentDirectory = "${escapeVbsString(options.workingDirectory)}"`,
    'Set env = WshShell.Environment("PROCESS")',
    `env("POCKET_PET_BRIDGE_CONFIG") = "${escapeVbsString(options.configFilePath)}"`,
    `WshShell.Run "${escapeVbsString(cmd)}", 0, False`,
    '',
  ].join('\r\n');
}

function resolveLogPaths(homeDir: string): { logDir: string; stdoutLogPath: string; stderrLogPath: string } {
  const logDir = path.join(homeDir, '.pocket-pet', 'logs');
  return {
    logDir,
    stdoutLogPath: path.join(logDir, 'mac-bridge.out.log'),
    stderrLogPath: path.join(logDir, 'mac-bridge.err.log'),
  };
}

function resolveSystemdUnitPath(homeDir: string, env: NodeJS.ProcessEnv = process.env): string {
  const base = env.XDG_CONFIG_HOME?.trim() || path.join(homeDir, '.config');
  return path.join(base, 'systemd', 'user', SYSTEMD_SERVICE_NAME);
}

function resolveWindowsStartupPath(homeDir: string, env: NodeJS.ProcessEnv = process.env): string {
  const appData = env.APPDATA?.trim() || path.join(homeDir, 'AppData', 'Roaming');
  return path.join(
    appData,
    'Microsoft',
    'Windows',
    'Start Menu',
    'Programs',
    'Startup',
    WINDOWS_STARTUP_SCRIPT_NAME,
  );
}

/** 跨平台查询桌面连接器开机常驻服务状态 */
export function getDesktopServiceStatus(options?: {
  platform?: NodeJS.Platform;
  homeDir?: string;
  env?: NodeJS.ProcessEnv;
  checkRuntime?: boolean;
  runner?: ServiceCommandRunner;
}): DesktopServiceStatus {
  const platform = resolveDesktopPlatform(options?.platform);
  const homeDir = options?.homeDir ?? os.homedir();
  const checkRuntime = options?.checkRuntime ?? true;
  const runner = options?.runner ?? defaultServiceRunner;

  if (platform === 'darwin') {
    const launchctl: LaunchctlRunner | undefined = options?.runner
      ? (args) => options.runner!('launchctl', args)
      : undefined;
    const status = getLaunchAgentStatus({
      homeDir,
      checkLaunchctl: checkRuntime,
      launchctl,
    });
    return {
      platform,
      manager: 'launchd',
      label: status.label,
      configPath: status.plistPath,
      installed: status.installed,
      running: status.loaded,
      stdoutLogPath: status.stdoutLogPath,
      stderrLogPath: status.stderrLogPath,
    };
  }

  const logs = resolveLogPaths(homeDir);

  if (platform === 'linux') {
    const unitPath = resolveSystemdUnitPath(homeDir, options?.env);
    const installed = fs.existsSync(unitPath);
    let running = false;
    if (checkRuntime && installed) {
      const res = runner('systemctl', ['--user', 'is-active', SYSTEMD_SERVICE_NAME]);
      running = res.ok && res.output.trim() === 'active';
    }
    return {
      platform,
      manager: 'systemd',
      label: SYSTEMD_SERVICE_NAME,
      configPath: unitPath,
      installed,
      running,
      stdoutLogPath: logs.stdoutLogPath,
      stderrLogPath: logs.stderrLogPath,
    };
  }

  const startupPath = resolveWindowsStartupPath(homeDir, options?.env);
  const installed = fs.existsSync(startupPath);
  return {
    platform: 'win32',
    manager: 'windows_startup',
    label: WINDOWS_STARTUP_SCRIPT_NAME,
    configPath: startupPath,
    installed,
    running: false,
    stdoutLogPath: logs.stdoutLogPath,
    stderrLogPath: logs.stderrLogPath,
  };
}

/** 跨平台安装桌面连接器开机常驻守护服务 */
export function installDesktopService(options: {
  platform?: NodeJS.Platform;
  homeDir?: string;
  env?: NodeJS.ProcessEnv;
  nodeExecutable?: string;
  cliScriptPath: string;
  workingDirectory: string;
  configFilePath: string;
  loadNow?: boolean;
  runner?: ServiceCommandRunner;
}): DesktopServiceActionResult {
  const platform = resolveDesktopPlatform(options.platform);
  const homeDir = options.homeDir ?? os.homedir();
  const nodeExecutable = options.nodeExecutable ?? process.execPath;
  const loadNow = options.loadNow ?? true;
  const runner = options.runner ?? defaultServiceRunner;

  if (platform === 'darwin') {
    // 仅在调用方显式注入自定义 runner（如单测 mock）时透传，真实环境保留 launchd 原生重试逻辑
    const launchctl: LaunchctlRunner | undefined = options.runner
      ? (args) => options.runner!('launchctl', args)
      : undefined;
    const res = installLaunchAgent({
      homeDir,
      nodeExecutable,
      cliScriptPath: options.cliScriptPath,
      workingDirectory: options.workingDirectory,
      configFilePath: options.configFilePath,
      loadNow,
      launchctl,
    });
    return {
      ok: !loadNow || res.loaded,
      message: res.launchctlMessage,
      status: {
        platform,
        manager: 'launchd',
        label: MAC_BRIDGE_LAUNCH_LABEL,
        configPath: res.paths.plistPath,
        installed: true,
        running: res.loaded,
        stdoutLogPath: res.paths.stdoutLogPath,
        stderrLogPath: res.paths.stderrLogPath,
      },
    };
  }

  const logs = resolveLogPaths(homeDir);
  fs.mkdirSync(logs.logDir, { recursive: true });

  if (platform === 'linux') {
    const unitPath = resolveSystemdUnitPath(homeDir, options.env);
    fs.mkdirSync(path.dirname(unitPath), { recursive: true });
    const unit = buildSystemdServiceUnit({
      nodeExecutable,
      cliScriptPath: options.cliScriptPath,
      workingDirectory: options.workingDirectory,
      configFilePath: options.configFilePath,
      stdoutLogPath: logs.stdoutLogPath,
      stderrLogPath: logs.stderrLogPath,
    });
    fs.writeFileSync(unitPath, unit, { encoding: 'utf8', mode: 0o644 });

    let running = false;
    let message: string | undefined;
    if (loadNow) {
      runner('systemctl', ['--user', 'daemon-reload']);
      const enable = runner('systemctl', ['--user', 'enable', '--now', SYSTEMD_SERVICE_NAME]);
      running = enable.ok;
      message = enable.output || undefined;
    }
    return {
      ok: !loadNow || running,
      message,
      status: {
        platform,
        manager: 'systemd',
        label: SYSTEMD_SERVICE_NAME,
        configPath: unitPath,
        installed: true,
        running,
        stdoutLogPath: logs.stdoutLogPath,
        stderrLogPath: logs.stderrLogPath,
      },
    };
  }

  const startupPath = resolveWindowsStartupPath(homeDir, options.env);
  fs.mkdirSync(path.dirname(startupPath), { recursive: true });
  const script = buildWindowsStartupScript({
    nodeExecutable,
    cliScriptPath: options.cliScriptPath,
    workingDirectory: options.workingDirectory,
    configFilePath: options.configFilePath,
  });
  fs.writeFileSync(startupPath, script, 'utf8');
  return {
    ok: true,
    message: '已写入 Windows 开机启动脚本，下次登录将自动在后台启动桌面连接器。',
    status: {
      platform: 'win32',
      manager: 'windows_startup',
      label: WINDOWS_STARTUP_SCRIPT_NAME,
      configPath: startupPath,
      installed: true,
      running: false,
      stdoutLogPath: logs.stdoutLogPath,
      stderrLogPath: logs.stderrLogPath,
    },
  };
}

/** 跨平台卸载桌面连接器开机常驻守护服务 */
export function uninstallDesktopService(options?: {
  platform?: NodeJS.Platform;
  homeDir?: string;
  env?: NodeJS.ProcessEnv;
  unloadNow?: boolean;
  runner?: ServiceCommandRunner;
}): DesktopServiceActionResult {
  const platform = resolveDesktopPlatform(options?.platform);
  const homeDir = options?.homeDir ?? os.homedir();
  const unloadNow = options?.unloadNow ?? true;
  const runner = options?.runner ?? defaultServiceRunner;

  if (platform === 'darwin') {
    const launchctl: LaunchctlRunner | undefined = options?.runner
      ? (args) => options.runner!('launchctl', args)
      : undefined;
    const res = uninstallLaunchAgent({
      homeDir,
      unloadNow,
      launchctl,
    });
    return {
      ok: true,
      message: res.removed ? '已移除 macOS launchd 开机守护配置。' : '未发现已安装的 launchd 配置。',
      status: {
        platform,
        manager: 'launchd',
        label: MAC_BRIDGE_LAUNCH_LABEL,
        configPath: res.paths.plistPath,
        installed: false,
        running: false,
        stdoutLogPath: res.paths.stdoutLogPath,
        stderrLogPath: res.paths.stderrLogPath,
      },
    };
  }

  const logs = resolveLogPaths(homeDir);

  if (platform === 'linux') {
    const unitPath = resolveSystemdUnitPath(homeDir, options?.env);
    if (unloadNow) {
      runner('systemctl', ['--user', 'disable', '--now', SYSTEMD_SERVICE_NAME]);
    }
    const existed = fs.existsSync(unitPath);
    if (existed) {
      fs.unlinkSync(unitPath);
      if (unloadNow) {
        runner('systemctl', ['--user', 'daemon-reload']);
      }
    }
    return {
      ok: true,
      message: existed ? '已移除 systemd 用户守护服务。' : '未发现已安装的 systemd 配置。',
      status: {
        platform,
        manager: 'systemd',
        label: SYSTEMD_SERVICE_NAME,
        configPath: unitPath,
        installed: false,
        running: false,
        stdoutLogPath: logs.stdoutLogPath,
        stderrLogPath: logs.stderrLogPath,
      },
    };
  }

  const startupPath = resolveWindowsStartupPath(homeDir, options?.env);
  const existed = fs.existsSync(startupPath);
  if (existed) {
    fs.unlinkSync(startupPath);
  }
  return {
    ok: true,
    message: existed ? '已移除 Windows 开机启动脚本。' : '未发现已安装的 Windows 启动脚本。',
    status: {
      platform: 'win32',
      manager: 'windows_startup',
      label: WINDOWS_STARTUP_SCRIPT_NAME,
      configPath: startupPath,
      installed: false,
      running: false,
      stdoutLogPath: logs.stdoutLogPath,
      stderrLogPath: logs.stderrLogPath,
    },
  };
}
