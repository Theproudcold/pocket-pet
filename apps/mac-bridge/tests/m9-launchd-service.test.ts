import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import {
  buildLaunchAgentPlist,
  getLaunchAgentStatus,
  installLaunchAgent,
  MAC_BRIDGE_LAUNCH_LABEL,
  uninstallLaunchAgent,
} from '../src/launchd.js';

const tempDirs: string[] = [];

function createTempHome(): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-launchd-'));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop();
    if (dir) fs.rmSync(dir, { recursive: true, force: true });
  }
});

describe('M9 Mac 桥接 launchd 守护自启服务', () => {
  it('生成的 plist 正确转义路径且严禁包含明文 Bearer Token', () => {
    const xml = buildLaunchAgentPlist({
      nodeExecutable: '/usr/local/bin/node',
      cliScriptPath: '/Users/test/Pocket & Pet/dist/cli.js',
      workingDirectory: '/Users/test/Pocket & Pet',
      configFilePath: '/Users/test/.pocket-pet/bridge-config.json',
      stdoutLogPath: '/Users/test/.pocket-pet/logs/mac-bridge.out.log',
      stderrLogPath: '/Users/test/.pocket-pet/logs/mac-bridge.err.log',
    });

    expect(xml).toContain(`<string>${MAC_BRIDGE_LAUNCH_LABEL}</string>`);
    expect(xml).toContain('Pocket &amp; Pet/dist/cli.js');
    expect(xml).toContain('<key>RunAtLoad</key>');
    expect(xml).toContain('<key>KeepAlive</key>');
    expect(xml).toContain('POCKET_PET_BRIDGE_CONFIG');
    expect(xml).toContain('<key>PATH</key>');
    expect(xml).toContain('/opt/homebrew/bin');
    expect(xml).not.toContain('pp_');
    expect(xml).not.toContain('bearerToken');
  });

  it('install / status / uninstall 全周期正确写入、加载与清理 LaunchAgent', () => {
    const homeDir = createTempHome();
    const calls: string[][] = [];
    const fakeLaunchctl = (args: string[]) => {
      calls.push(args);
      if (args[0] === 'print') {
        return { ok: calls.some((c) => c[0] === 'bootstrap'), output: 'running' };
      }
      return { ok: true, output: '' };
    };

    const initial = getLaunchAgentStatus({ homeDir, checkLaunchctl: false });
    expect(initial.installed).toBe(false);
    expect(initial.loaded).toBe(false);

    const installed = installLaunchAgent({
      homeDir,
      nodeExecutable: '/opt/homebrew/bin/node',
      cliScriptPath: '/opt/pocket-pet/dist/cli.js',
      workingDirectory: '/opt/pocket-pet',
      configFilePath: path.join(homeDir, '.pocket-pet', 'bridge-config.json'),
      loadNow: true,
      launchctl: fakeLaunchctl,
    });
    expect(installed.loaded).toBe(true);
    expect(fs.existsSync(installed.paths.plistPath)).toBe(true);
    expect(fs.existsSync(installed.paths.logDir)).toBe(true);
    expect(calls.some((c) => c[0] === 'bootstrap')).toBe(true);

    const afterInstall = getLaunchAgentStatus({
      homeDir,
      checkLaunchctl: true,
      launchctl: fakeLaunchctl,
    });
    expect(afterInstall.installed).toBe(true);
    expect(afterInstall.loaded).toBe(true);

    const removed = uninstallLaunchAgent({
      homeDir,
      unloadNow: true,
      launchctl: fakeLaunchctl,
    });
    expect(removed.removed).toBe(true);
    expect(removed.unloaded).toBe(true);
    expect(fs.existsSync(installed.paths.plistPath)).toBe(false);
  });
});
