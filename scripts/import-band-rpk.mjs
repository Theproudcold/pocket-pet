#!/usr/bin/env node
/**
 * Pocket Pet 小米手环 Vela 快应用 .rpk 校验与一键导入脚本（零外部依赖）。
 *
 * 校验红线：
 * 1. ZIP 魔数校验（PK\x03\x04）与体积上限 <= 500 KB；
 * 2. 解析包内 manifest.json，强制核对 package 与 Android applicationId 一致；
 * 3. 核对 manifest.json 声明了 system.interconnect 特性且包含四个标准路由页；
 * 4. 校验通过后同步复制到 apps/mobile/assets/band/pocket-pet-band.rpk（受 .gitignore 保护，不入库）。
 */

import { copyFileSync, existsSync, mkdirSync, readFileSync, statSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { inflateRawSync } from 'node:zlib';

const __dirname = dirname(fileURLToPath(import.meta.url));
const rootDir = resolve(__dirname, '..');

export const MAX_RPK_BYTES = 500 * 1024;
const ZIP_LOCAL_HEADER_MAGIC = 0x04034b50;
const ZIP_CENTRAL_HEADER_MAGIC = 0x02014b50;
const ZIP_EOCD_MAGIC = 0x06054b50;
const REQUIRED_ROUTES = ['pages/index', 'pages/care', 'pages/decision', 'pages/status'];

export function readAndroidApplicationId(repoRoot = rootDir) {
  const gradlePath = resolve(repoRoot, 'apps/mobile/android/app/build.gradle.kts');
  const content = readFileSync(gradlePath, 'utf8');
  const match = content.match(/applicationId\s*=\s*"([^"]+)"/);
  return match ? match[1] : null;
}

/**
 * 零外部依赖读取 ZIP/RPK 压缩包内的单个文本条目（兼容 Stored=0 与 Deflate=8）。
 */
export function extractZipEntryText(buffer, targetPath) {
  if (buffer.length < 22 || buffer.readUInt32LE(0) !== ZIP_LOCAL_HEADER_MAGIC) {
    return null;
  }

  // 从末尾向前查找 End of Central Directory (EOCD)
  const searchStart = Math.max(0, buffer.length - 65557);
  let eocdOffset = -1;
  for (let i = buffer.length - 22; i >= searchStart; i -= 1) {
    if (buffer.readUInt32LE(i) === ZIP_EOCD_MAGIC) {
      eocdOffset = i;
      break;
    }
  }
  if (eocdOffset < 0) return null;

  const centralDirSize = buffer.readUInt32LE(eocdOffset + 12);
  const centralDirOffset = buffer.readUInt32LE(eocdOffset + 16);
  const centralDirEnd = Math.min(buffer.length, centralDirOffset + centralDirSize);

  const normalizedTarget = targetPath.replace(/^\/+/, '');
  let cursor = centralDirOffset;
  while (cursor + 46 <= centralDirEnd) {
    if (buffer.readUInt32LE(cursor) !== ZIP_CENTRAL_HEADER_MAGIC) break;
    const compressionMethod = buffer.readUInt16LE(cursor + 10);
    const compressedSize = buffer.readUInt32LE(cursor + 20);
    const nameLen = buffer.readUInt16LE(cursor + 28);
    const extraLen = buffer.readUInt16LE(cursor + 30);
    const commentLen = buffer.readUInt16LE(cursor + 32);
    const localHeaderOffset = buffer.readUInt32LE(cursor + 42);

    const entryName = buffer
      .subarray(cursor + 46, cursor + 46 + nameLen)
      .toString('utf8')
      .replace(/^\/+/, '');

    if (entryName === normalizedTarget) {
      if (localHeaderOffset + 30 > buffer.length) return null;
      if (buffer.readUInt32LE(localHeaderOffset) !== ZIP_LOCAL_HEADER_MAGIC) return null;
      const localNameLen = buffer.readUInt16LE(localHeaderOffset + 26);
      const localExtraLen = buffer.readUInt16LE(localHeaderOffset + 28);
      const dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen;
      const dataEnd = dataStart + compressedSize;
      if (dataEnd > buffer.length) return null;
      const rawSlice = buffer.subarray(dataStart, dataEnd);
      if (compressionMethod === 0) {
        return rawSlice.toString('utf8');
      }
      if (compressionMethod === 8) {
        return inflateRawSync(rawSlice).toString('utf8');
      }
      return null;
    }

    cursor += 46 + nameLen + extraLen + commentLen;
  }

  return null;
}

export function validateRpkFile(rpkPath, expectedPackage) {
  const errors = [];
  if (!existsSync(rpkPath)) {
    return { ok: false, sizeBytes: 0, errors: [`找不到 .rpk 文件: ${rpkPath}`] };
  }
  const sizeBytes = statSync(rpkPath).size;
  if (sizeBytes <= 0) {
    errors.push('文件为空，不是有效的 .rpk 快应用包');
  } else if (sizeBytes > MAX_RPK_BYTES) {
    errors.push(
      `.rpk 体积超限：${(sizeBytes / 1024).toFixed(1)} KB（红线 <= ${MAX_RPK_BYTES / 1024} KB）`
    );
  }

  const buffer = readFileSync(rpkPath);
  if (buffer.length < 4 || buffer.readUInt32LE(0) !== ZIP_LOCAL_HEADER_MAGIC) {
    errors.push('文件头不是合法 ZIP/RPK 魔数（PK\\x03\\x04）');
    return { ok: false, sizeBytes, errors };
  }

  const manifestRaw = extractZipEntryText(buffer, 'manifest.json');
  if (!manifestRaw) {
    errors.push('.rpk 包内缺少根级 manifest.json');
    return { ok: false, sizeBytes, errors };
  }

  let manifest;
  try {
    manifest = JSON.parse(manifestRaw);
  } catch (err) {
    errors.push(`manifest.json JSON 解析失败: ${err.message}`);
    return { ok: false, sizeBytes, errors };
  }

  if (expectedPackage && manifest.package !== expectedPackage) {
    errors.push(
      `包名不一致：rpk=${manifest.package ?? '<empty>'}，Android 端=${expectedPackage}`
    );
  }

  const features = Array.isArray(manifest.features) ? manifest.features : [];
  const hasInterconnect = features.some(
    (item) => item && typeof item === 'object' && item.name === 'system.interconnect'
  );
  if (!hasInterconnect) {
    errors.push('manifest.json 未声明 system.interconnect 互联特性');
  }

  const pages = manifest.router && typeof manifest.router === 'object' ? manifest.router.pages : null;
  for (const route of REQUIRED_ROUTES) {
    if (!pages || !Object.prototype.hasOwnProperty.call(pages, route)) {
      errors.push(`manifest.json 路由缺少必要页面: ${route}`);
    }
  }

  return {
    ok: errors.length === 0,
    sizeBytes,
    packageName: manifest.package ?? null,
    versionName: manifest.versionName ?? null,
    errors,
  };
}

export function importBandRpk(rpkPath, options = {}) {
  const repoRoot = options.repoRoot ?? rootDir;
  const dryRun = Boolean(options.dryRun);
  const expectedPackage = options.expectedPackage ?? readAndroidApplicationId(repoRoot);
  const targetPath =
    options.targetPath ?? resolve(repoRoot, 'apps/mobile/assets/band/pocket-pet-band.rpk');

  const validation = validateRpkFile(rpkPath, expectedPackage);
  if (!validation.ok) {
    return { ...validation, targetPath, copied: false };
  }

  if (!dryRun) {
    mkdirSync(dirname(targetPath), { recursive: true });
    copyFileSync(rpkPath, targetPath);
  }

  return {
    ...validation,
    targetPath,
    copied: !dryRun,
  };
}

function main() {
  const rawArgs = process.argv.slice(2);
  const dryRun = rawArgs.includes('--dry-run');
  const positional = rawArgs.filter((arg) => !arg.startsWith('--'));
  const sourceArg = positional[0];

  if (!sourceArg) {
    console.error('用法: pnpm band:import-rpk <path/to/pocket-pet-band.rpk> [--dry-run]');
    process.exit(1);
  }

  const resolvedSource = resolve(process.cwd(), sourceArg);
  const result = importBandRpk(resolvedSource, { dryRun });

  if (!result.ok) {
    console.error('小米手环 .rpk 校验失败：');
    for (const msg of result.errors) {
      console.error(`- ${msg}`);
    }
    process.exit(1);
  }

  console.log(
    `${dryRun ? '[Dry-Run] 校验通过' : '已导入小米手环 .rpk'}: ${result.packageName} v${result.versionName ?? '?'} (${(result.sizeBytes / 1024).toFixed(1)} KB / 500 KB)`
  );
  if (!dryRun) {
    console.log(`目标路径: ${result.targetPath}`);
    console.log('下一步: 运行 pnpm band:check 核验环境，然后构建 Android APK 即可在主屏一键导出该 .rpk。');
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main();
}
