#!/usr/bin/env node
/**
 * Pocket Pet 小米手环 9 / 9 Pro / 10 Vela 快应用一键编译与导入脚本。
 *
 * 流程：
 * 1. 核验 apps/band/sign/<mode>/{private.pem,certificate.pem} 同源签名已导出（缺少则提示运行 pnpm band:sync-signing）；
 * 2. 同步签名证书至 apps/band/vela/sign/<mode>/（相对 sign 路径满足 aiot-toolkit SignUtil 约束，且受 .gitignore 保护）；
 * 3. 若 apps/band/vela/node_modules/.bin/aiot 尚未安装，则自动在 apps/band/vela 下执行 npm install；
 * 4. 运行 aiot build（或 release）产出同源签名 .rpk，并经 import-band-rpk.mjs 强校验后导入 apps/mobile/assets/band/pocket-pet-band.rpk。
 */

import { execFileSync } from 'node:child_process';
import {
  chmodSync,
  copyFileSync,
  existsSync,
  mkdirSync,
  readdirSync,
  statSync,
} from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { importBandRpk } from './import-band-rpk.mjs';

const __dirname = dirname(fileURLToPath(import.meta.url));
const rootDir = resolve(__dirname, '..');

function parseArgs(argv) {
  let mode = 'debug';
  let skipImport = false;
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--mode' && argv[i + 1]) {
      mode = argv[i + 1];
      i += 1;
    } else if (arg === '--release') {
      mode = 'release';
    } else if (arg === '--skip-import') {
      skipImport = true;
    }
  }
  if (mode !== 'debug' && mode !== 'release') {
    throw new Error(`不支持的打包模式: ${mode}（仅支持 debug 或 release）`);
  }
  return { mode, skipImport };
}

function findNewestRpk(distDir) {
  if (!existsSync(distDir)) return null;
  const candidates = readdirSync(distDir)
    .filter((name) => name.endsWith('.rpk'))
    .map((name) => {
      const fullPath = join(distDir, name);
      return { fullPath, mtimeMs: statSync(fullPath).mtimeMs };
    })
    .sort((a, b) => b.mtimeMs - a.mtimeMs);
  return candidates[0]?.fullPath ?? null;
}

function main() {
  const { mode, skipImport } = parseArgs(process.argv.slice(2));
  const srcSignDir = resolve(rootDir, 'apps/band/sign', mode);
  const srcPriv = join(srcSignDir, 'private.pem');
  const srcCert = join(srcSignDir, 'certificate.pem');

  if (!existsSync(srcPriv) || !existsSync(srcCert)) {
    throw new Error(
      `缺少同源签名证书: ${srcSignDir}/{private.pem,certificate.pem}\n请先运行: pnpm band:sync-signing`
    );
  }

  const velaDir = resolve(rootDir, 'apps/band/vela');
  const velaSignDir = join(velaDir, 'sign', mode);
  mkdirSync(velaSignDir, { recursive: true });
  const dstPriv = join(velaSignDir, 'private.pem');
  const dstCert = join(velaSignDir, 'certificate.pem');
  copyFileSync(srcPriv, dstPriv);
  copyFileSync(srcCert, dstCert);
  chmodSync(dstPriv, 0o600);
  console.log(`[ok] 已同步 ${mode} 同源签名证书至 apps/band/vela/sign/${mode}/`);

  const aiotBin = join(
    velaDir,
    'node_modules',
    '.bin',
    process.platform === 'win32' ? 'aiot.cmd' : 'aiot'
  );
  if (!existsSync(aiotBin)) {
    console.log('首次构建：正在 apps/band/vela 下安装 aiot-toolkit...');
    execFileSync(process.platform === 'win32' ? 'npm.cmd' : 'npm', ['install', '--no-audit', '--no-fund'], {
      cwd: velaDir,
      stdio: 'inherit',
    });
  }

  const buildSubcmd = mode === 'release' ? 'release' : 'build';
  console.log(`正在使用 aiot-toolkit 编译小米手环 .rpk (${buildSubcmd})...`);
  execFileSync(aiotBin, [buildSubcmd], {
    cwd: velaDir,
    stdio: 'inherit',
  });

  const distDir = join(velaDir, 'dist');
  const rpkPath = findNewestRpk(distDir);
  if (!rpkPath) {
    throw new Error(`编译完成但未在 ${distDir} 找到 .rpk 产物`);
  }

  console.log(`[ok] 已产出 .rpk: ${rpkPath}`);
  if (skipImport) return;

  const importRes = importBandRpk(rpkPath, { repoRoot: rootDir });
  if (!importRes.ok) {
    throw new Error(`产出的 .rpk 校验未通过:\n- ${importRes.errors.join('\n- ')}`);
  }
  console.log(
    `[ok] 已校验并导入主屏资产: ${importRes.targetPath} (${(importRes.sizeBytes / 1024).toFixed(1)} KB / 500 KB)`
  );
}

try {
  main();
} catch (err) {
  console.error(`[error] ${err.message}`);
  process.exit(1);
}
