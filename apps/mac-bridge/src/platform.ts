import { execFile } from 'node:child_process';
import os from 'node:os';
import path from 'node:path';

export type DesktopPlatform = 'darwin' | 'win32' | 'linux';

/** 将 Node process.platform 归一化为受支持的桌面平台枚举 */
export function resolveDesktopPlatform(
  platform: NodeJS.Platform = process.platform,
): DesktopPlatform {
  if (platform === 'darwin') return 'darwin';
  if (platform === 'win32') return 'win32';
  return 'linux';
}

/** 返回当前平台用于探测外部可执行文件的命令行工具（Windows: where / macOS & Linux: which） */
export function getCommandLookupBinary(
  platform: NodeJS.Platform = process.platform,
): 'where' | 'which' {
  return platform === 'win32' ? 'where' : 'which';
}

/** 跨平台解析 OpenCode 配置目录（macOS/Linux: ~/.config/opencode；Windows 优先 APPDATA） */
export function resolveOpenCodeConfigPath(
  homeDir = os.homedir(),
  platform: NodeJS.Platform = process.platform,
  env: NodeJS.ProcessEnv = process.env,
): string {
  if (platform === 'win32' && env.APPDATA) {
    return path.join(env.APPDATA, 'opencode', 'opencode.json');
  }
  const xdg = env.XDG_CONFIG_HOME?.trim();
  const base = xdg || path.join(homeDir, '.config');
  return path.join(base, 'opencode', 'opencode.json');
}

/**
 * 跨平台解析 DeepSeek Harness (`dsh`) 全局用户 patch 路径（$DSH_HOME/cordis.patch.yml，默认 ~/.dsh/cordis.patch.yml）。
 * 与 `@deepseek-ai/dsh-home-paths` 规则保持一致：空白 DSH_HOME 视为未设置，支持 `~` / `~/` / `~\` 展开。
 */
export function resolveDeepSeekHarnessConfigPath(
  homeDir = os.homedir(),
  env: NodeJS.ProcessEnv = process.env,
): string {
  const rawDshHome = env.DSH_HOME?.trim();
  let dshHome: string;
  if (!rawDshHome) {
    dshHome = path.join(homeDir, '.dsh');
  } else if (rawDshHome === '~') {
    dshHome = homeDir;
  } else if (rawDshHome.startsWith('~/') || rawDshHome.startsWith('~\\')) {
    dshHome = path.join(homeDir, rawDshHome.slice(2));
  } else {
    dshHome = path.resolve(rawDshHome);
  }
  return path.join(dshHome, 'cordis.patch.yml');
}

/** 跨平台解析用户本机采音依赖安装提示 */
export function getMicInstallHint(
  platform: NodeJS.Platform = process.platform,
): string {
  switch (resolveDesktopPlatform(platform)) {
    case 'darwin':
      return '请执行 `brew install sox` 或 `brew install ffmpeg` 后重试。';
    case 'win32':
      return '请执行 `winget install Gyan.FFmpeg`（或安装 sox）并重启连接器后重试。';
    case 'linux':
      return '请执行 `sudo apt install sox` 或 `sudo apt install ffmpeg` 后重试。';
  }
}

/** 使用当前平台默认浏览器安全打开本地控制台 URL（仅限 http/https，绝不经由 shell 字符串拼接） */
export function openUrlInSystemBrowser(
  url: string,
  platform: NodeJS.Platform = process.platform,
): boolean {
  let parsed: URL;
  try {
    parsed = new URL(url);
  } catch {
    return false;
  }
  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
    return false;
  }

  const safeUrl = parsed.toString();
  const targetPlatform = resolveDesktopPlatform(platform);
  if (targetPlatform === 'darwin') {
    execFile('open', [safeUrl], () => {});
    return true;
  }
  if (targetPlatform === 'win32') {
    execFile('cmd', ['/c', 'start', '', safeUrl], () => {});
    return true;
  }
  execFile('xdg-open', [safeUrl], () => {});
  return true;
}
