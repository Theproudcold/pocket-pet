#!/usr/bin/env node
/**
 * 小米手环 9 / 9 Pro / 10 同包名、同源签名、可选 AAR 与 .rpk 体积自检工具。
 * 供开发者本地检查与自动化单测使用，零外部依赖。
 */

import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const rootDir = resolve(__dirname, '..');

const MAX_RPK_BYTES = 500 * 1024;
const MAX_SINGLE_SPRITE_BYTES = 12 * 1024;
const MAX_TOTAL_SPRITES_BYTES = 150 * 1024;
const REQUIRED_VELA_FILES = [
  'apps/band/vela/src/manifest.json',
  'apps/band/vela/src/app.ux',
  'apps/band/vela/src/common/bandStore.js',
  'apps/band/vela/src/common/icon.png',
  'apps/band/vela/src/pages/index/index.ux',
  'apps/band/vela/src/pages/care/index.ux',
  'apps/band/vela/src/pages/decision/index.ux',
  'apps/band/vela/src/pages/status/index.ux',
];
const REQUIRED_SPRITE_NAMES = [
  'idle.png',
  'happy.png',
  'hungry.png',
  'sleepy.png',
  'sick.png',
  'working.png',
  'waiting.png',
  'listening.png',
  'speaking.png',
  'egg.png',
];
const args = new Set(process.argv.slice(2));
const jsonMode = args.has('--json');
const strictPackageOnly = args.has('--strict-package');

function readGradleApplicationId() {
  const gradlePath = join(rootDir, 'apps/mobile/android/app/build.gradle.kts');
  const content = readFileSync(gradlePath, 'utf8');
  const match = content.match(/applicationId\s*=\s*"([^"]+)"/);
  return match ? match[1] : null;
}

function readJsonFile(relPath) {
  const fullPath = join(rootDir, relPath);
  if (!existsSync(fullPath)) return null;
  return JSON.parse(readFileSync(fullPath, 'utf8'));
}

function checkGitignoreCoverage() {
  const content = readFileSync(join(rootDir, '.gitignore'), 'utf8');
  const lines = content.split(/\r?\n/).map((line) => line.trim());
  const required = [
    '*.p12',
    '*.pem',
    'apps/band/sign/',
    '*.rpk',
    'apps/mobile/android/app/libs/*.aar',
  ];
  const missing = required.filter((rule) => !lines.includes(rule));
  return { ok: missing.length === 0, missing };
}

function findXmsAars() {
  const libsDir = join(rootDir, 'apps/mobile/android/app/libs');
  if (!existsSync(libsDir)) return [];
  return readdirSync(libsDir).filter(
    (name) => name.startsWith('xms-wearable-lib') && name.endsWith('.aar')
  );
}

function checkSigningPair(mode) {
  const dir = join(rootDir, 'apps/band/sign', mode);
  const priv = join(dir, 'private.pem');
  const cert = join(dir, 'certificate.pem');
  return existsSync(priv) && existsSync(cert);
}

function checkBundledRpk() {
  const candidate = join(rootDir, 'apps/mobile/assets/band/pocket-pet-band.rpk');
  if (!existsSync(candidate)) {
    return { present: false, sizeBytes: 0, withinLimit: true };
  }
  const sizeBytes = statSync(candidate).size;
  return {
    present: true,
    sizeBytes,
    withinLimit: sizeBytes > 0 && sizeBytes <= MAX_RPK_BYTES,
  };
}

function checkVelaSourceAndSprites() {
  const missingFiles = REQUIRED_VELA_FILES.filter((rel) => !existsSync(join(rootDir, rel)));
  const spritesDir = join(rootDir, 'apps/band/vela/src/common/sprites');
  const missingSprites = [];
  const oversizedSprites = [];
  let totalSpriteBytes = 0;

  for (const name of REQUIRED_SPRITE_NAMES) {
    const filePath = join(spritesDir, name);
    if (!existsSync(filePath)) {
      missingSprites.push(name);
      continue;
    }
    const size = statSync(filePath).size;
    totalSpriteBytes += size;
    if (size > MAX_SINGLE_SPRITE_BYTES) {
      oversizedSprites.push({ name, size });
    }
  }

  return {
    ok:
      missingFiles.length === 0 &&
      missingSprites.length === 0 &&
      oversizedSprites.length === 0 &&
      totalSpriteBytes <= MAX_TOTAL_SPRITES_BYTES,
    missingFiles,
    missingSprites,
    oversizedSprites,
    totalSpriteBytes,
    maxTotalSpriteBytes: MAX_TOTAL_SPRITES_BYTES,
  };
}

function checkPubspecBandAssets() {
  const pubspecPath = join(rootDir, 'apps/mobile/pubspec.yaml');
  if (!existsSync(pubspecPath)) return false;
  const content = readFileSync(pubspecPath, 'utf8');
  return /^\s*-\s*assets\/band\/\s*$/m.test(content);
}

const androidApplicationId = readGradleApplicationId();
const pubspecIncludesBandDir = checkPubspecBandAssets();
const velaManifest = readJsonFile('apps/band/vela/src/manifest.json');
const mobileManifest = readJsonFile('apps/mobile/assets/band/manifest.json');

const velaPackage = velaManifest?.package ?? null;
const mobilePackage = mobileManifest?.package ?? null;
const packageConsistent =
  Boolean(androidApplicationId) &&
  androidApplicationId === velaPackage &&
  androidApplicationId === mobilePackage;

const manifestsSynced =
  Boolean(velaManifest) &&
  Boolean(mobileManifest) &&
  JSON.stringify(velaManifest) === JSON.stringify(mobileManifest);

const gitignore = checkGitignoreCoverage();
const xmsAars = findXmsAars();
const signing = {
  debugReady: checkSigningPair('debug'),
  releaseReady: checkSigningPair('release'),
};
const rpk = checkBundledRpk();
const vela = checkVelaSourceAndSprites();

const errors = [];
if (!packageConsistent) {
  errors.push(
    `包名不一致: android=${androidApplicationId}, vela=${velaPackage}, mobileAsset=${mobilePackage}`
  );
}
if (!manifestsSynced) {
  errors.push('apps/band/vela/src/manifest.json 与 apps/mobile/assets/band/manifest.json 内容未同步');
}
if (!pubspecIncludesBandDir) {
  errors.push('apps/mobile/pubspec.yaml 必须声明目录级 - assets/band/，否则打包 APK 时会漏掉 pocket-pet-band.rpk');
}
if (!gitignore.ok) {
  errors.push(`.gitignore 缺少安全忽略规则: ${gitignore.missing.join(', ')}`);
}
if (!vela.ok) {
  if (vela.missingFiles.length > 0) {
    errors.push(`Vela 快应用缺少源码文件: ${vela.missingFiles.join(', ')}`);
  }
  if (vela.missingSprites.length > 0) {
    errors.push(`Vela 缺少手环静帧资产: ${vela.missingSprites.join(', ')}`);
  }
  if (vela.oversizedSprites.length > 0) {
    errors.push(
      `Vela 单张静帧超 12 KB 红线: ${vela.oversizedSprites.map((s) => `${s.name}(${s.size}B)`).join(', ')}`
    );
  }
  if (vela.totalSpriteBytes > vela.maxTotalSpriteBytes) {
    errors.push(`Vela 静帧总体积超 150 KB 红线: ${vela.totalSpriteBytes} B`);
  }
}
if (rpk.present && !rpk.withinLimit) {
  errors.push(
    `pocket-pet-band.rpk 体积超限: ${rpk.sizeBytes} B（上限 ${MAX_RPK_BYTES} B）`
  );
}

const report = {
  ok: errors.length === 0,
  packageName: androidApplicationId,
  packageConsistent,
  manifestsSynced,
  gitignore,
  vela,
  xmsWearableAars: xmsAars,
  xmsSdkReady: xmsAars.length > 0,
  signing,
  rpk,
  errors,
};

if (strictPackageOnly) {
  if (!packageConsistent || !manifestsSynced) {
    console.error(errors.join('\n'));
    process.exit(1);
  }
  process.exit(0);
}

if (jsonMode) {
  console.log(JSON.stringify(report, null, 2));
} else {
  console.log('Pocket Pet 小米手环同源签名与互联环境自检');
  console.log(`- 统一包名一致: ${packageConsistent ? '通过' : '失败'} (${androidApplicationId})`);
  console.log(`- Vela 清单同步: ${manifestsSynced ? '通过' : '失败'}`);
  console.log(
    `- Vela 源码与 144×144 静帧: ${vela.ok ? '通过' : '失败'} (${(vela.totalSpriteBytes / 1024).toFixed(1)} KB / 150 KB)`
  );
  console.log(`- 密钥 .gitignore 红线: ${gitignore.ok ? '通过' : '失败'}`);
  console.log(
    `- xms-wearable-lib AAR: ${
      xmsAars.length > 0 ? `已就位 (${xmsAars.join(', ')})` : '未放入（当前自动降级 StubBandTransport）'
    }`
  );
  console.log(
    `- 同源签名证书: debug=${signing.debugReady ? '就绪' : '未导出'}, release=${
      signing.releaseReady ? '就绪' : '未导出'
    }`
  );
  console.log(
    `- 内置 .rpk 资产: ${
      rpk.present
        ? `${(rpk.sizeBytes / 1024).toFixed(1)} KB (${rpk.withinLimit ? '达标' : '超 500 KB 红线'})`
        : '未预置（移动端导出 manifest.json + AstroBox 侧载指引）'
    }`
  );
  if (errors.length > 0) {
    console.error('\n发现问题:\n- ' + errors.join('\n- '));
  }
}

process.exit(report.ok ? 0 : 1);
