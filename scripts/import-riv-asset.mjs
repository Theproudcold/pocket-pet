#!/usr/bin/env node
/**
 * Pocket Pet 终稿 Rive 资产（pet.riv）契约校验与双端一键导入工具
 * 用法：
 *   pnpm import:riv /path/to/pet.riv [--dry-run] [--allow-partial]
 */
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const REQUIRED_RIVE_SYMBOLS = [
  'PetStage',
  'PetStateMachine',
  'mood',
  'stage',
  'isDarkCanvas',
  'isAod',
  'tapTrigger',
  'feedTrigger',
  'lookX',
  'lookY',
];

export const OPTIONAL_RIVE_SYMBOLS = [
  'evolutionPath',
  'ascensionTier',
  'accHead',
  'accFace',
  'accNeck',
];

const MAX_RIV_SIZE_BYTES = 2 * 1024 * 1024; // 2 MB 硬上限
const REARSCREEN_RECOMMENDED_BYTES = 800 * 1024; // 背屏建议 <= 800 KB

/** 校验 Rive 二进制文件头魔数、体积红线及 PetStateMachine 契约符号 */
export function validateRivBuffer(buffer, options = {}) {
  const allowPartial = Boolean(options.allowPartial);
  const errors = [];
  const warnings = [];

  if (!Buffer.isBuffer(buffer) || buffer.length < 16) {
    return {
      ok: false,
      errors: ['文件过小或不是有效的二进制文件（至少 16 字节）。'],
      warnings,
      sizeBytes: buffer?.length ?? 0,
      sha256: '',
      detectedCoreSymbols: [],
      missingCoreSymbols: [...REQUIRED_RIVE_SYMBOLS],
      detectedOptionalSymbols: [],
    };
  }

  const magic = buffer.subarray(0, 4).toString('ascii');
  if (magic !== 'RIVE') {
    errors.push(`文件头魔数校验失败：预期 "RIVE"，实际为 ${JSON.stringify(magic)}。`);
  }

  if (buffer.length > MAX_RIV_SIZE_BYTES) {
    errors.push(
      `文件体积过大（${(buffer.length / 1024 / 1024).toFixed(2)} MB），超过 2 MB 安全红线。`,
    );
  } else if (buffer.length > REARSCREEN_RECOMMENDED_BYTES) {
    warnings.push(
      `文件体积为 ${(buffer.length / 1024).toFixed(1)} KB，超过小米背屏建议值 800 KB，真机需重点实测内存与冷启耗时。`,
    );
  }

  const rawText = buffer.toString('latin1');
  const detectedCoreSymbols = REQUIRED_RIVE_SYMBOLS.filter((sym) => rawText.includes(sym));
  const missingCoreSymbols = REQUIRED_RIVE_SYMBOLS.filter((sym) => !rawText.includes(sym));
  const detectedOptionalSymbols = OPTIONAL_RIVE_SYMBOLS.filter((sym) => rawText.includes(sym));

  if (missingCoreSymbols.length > 0) {
    const msg = `未在 .riv 符号表中检测到必需契约项：${missingCoreSymbols.join(', ')}`;
    if (allowPartial) {
      warnings.push(`${msg}（已通过 --allow-partial 放行，未命中输入将在运行时安全跳过）。`);
    } else {
      errors.push(`${msg}。如为早期联调包可追加 --allow-partial。`);
    }
  }

  const sha256 = crypto.createHash('sha256').update(buffer).digest('hex');

  return {
    ok: errors.length === 0,
    errors,
    warnings,
    sizeBytes: buffer.length,
    sha256,
    detectedCoreSymbols,
    missingCoreSymbols,
    detectedOptionalSymbols,
  };
}

/** 将通过校验的 pet.riv 同步写入 Flutter 主屏与小米背屏资产目录，并更新双端元数据清单 */
export function importRivAsset(sourcePath, options = {}) {
  const repoRoot =
    options.repoRoot ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
  const dryRun = Boolean(options.dryRun);
  const allowPartial = Boolean(options.allowPartial);

  const absSource = path.resolve(sourcePath);
  if (!fs.existsSync(absSource)) {
    throw new Error(`未找到指定的 .riv 文件：${absSource}`);
  }

  const buffer = fs.readFileSync(absSource);
  const report = validateRivBuffer(buffer, { allowPartial });
  if (!report.ok) {
    return { imported: false, report, outputs: [] };
  }

  const importedAt = options.importedAt ?? new Date().toISOString();
  const manifest = {
    schemaVersion: 1,
    hasRivAsset: true,
    assetPath: 'assets/rive/pet.riv',
    artboard: 'PetStage',
    stateMachine: 'PetStateMachine',
    sizeBytes: report.sizeBytes,
    sha256: report.sha256,
    importedAt,
    detectedCoreSymbols: report.detectedCoreSymbols,
    detectedOptionalSymbols: report.detectedOptionalSymbols,
  };

  const mobileDir = path.join(repoRoot, 'apps/mobile/assets/rive');
  const mobileRivPath = path.join(mobileDir, 'pet.riv');
  const mobileManifestPath = path.join(mobileDir, 'manifest.json');
  const rearPublicDir = path.join(repoRoot, 'apps/rearscreen/public');
  const rearRivPath = path.join(rearPublicDir, 'pet.riv');
  const rearManifestTsPath = path.join(repoRoot, 'apps/rearscreen/src/rivAssetManifest.ts');

  const outputs = [mobileRivPath, mobileManifestPath, rearRivPath, rearManifestTsPath];

  if (!dryRun) {
    fs.mkdirSync(mobileDir, { recursive: true });
    fs.mkdirSync(rearPublicDir, { recursive: true });
    fs.mkdirSync(path.dirname(rearManifestTsPath), { recursive: true });

    fs.writeFileSync(mobileRivPath, buffer);
    fs.writeFileSync(mobileManifestPath, `${JSON.stringify(manifest, null, 2)}\n`, 'utf8');
    fs.writeFileSync(rearRivPath, buffer);

    const tsContent = [
      '/** 由 scripts/import-riv-asset.mjs 自动生成，请勿手工修改 */',
      'export interface RearRivAssetManifest {',
      '  readonly hasRivAsset: boolean;',
      '  readonly rivAssetSrc: string;',
      '  readonly sizeBytes: number;',
      '  readonly sha256: string;',
      '  readonly importedAt: string | null;',
      '  readonly detectedCoreSymbols: readonly string[];',
      '  readonly detectedOptionalSymbols: readonly string[];',
      '}',
      '',
      'export const REAR_RIV_ASSET_MANIFEST: RearRivAssetManifest = {',
      '  hasRivAsset: true,',
      "  rivAssetSrc: './pet.riv',",
      `  sizeBytes: ${report.sizeBytes},`,
      `  sha256: ${JSON.stringify(report.sha256)},`,
      `  importedAt: ${JSON.stringify(importedAt)},`,
      `  detectedCoreSymbols: ${JSON.stringify(report.detectedCoreSymbols)},`,
      `  detectedOptionalSymbols: ${JSON.stringify(report.detectedOptionalSymbols)},`,
      '};',
      '',
    ].join('\n');
    fs.writeFileSync(rearManifestTsPath, tsContent, 'utf8');
  }

  return { imported: true, dryRun, report, manifest, outputs };
}

function runCli() {
  const rawArgs = process.argv.slice(2);
  const args = rawArgs[0] === '--' ? rawArgs.slice(1) : rawArgs;
  const dryRun = args.includes('--dry-run');
  const allowPartial = args.includes('--allow-partial');
  const target = args.find((a) => !a.startsWith('--'));

  if (!target) {
    console.error('用法：pnpm import:riv <pet.riv 路径> [--dry-run] [--allow-partial]');
    process.exit(1);
  }

  try {
    const result = importRivAsset(target, { dryRun, allowPartial });
    for (const w of result.report.warnings) {
      console.warn(`[WARN] ${w}`);
    }
    if (!result.imported) {
      for (const err of result.report.errors) {
        console.error(`[ERROR] ${err}`);
      }
      process.exit(2);
    }

    console.log(
      dryRun
        ? '\n[Dry-Run] Rive 终稿资产契约校验通过（未写入磁盘）：'
        : '\n已成功校验并导入 Rive 终稿资产到双端：',
    );
    console.log(`- 体积:       ${(result.report.sizeBytes / 1024).toFixed(1)} KB`);
    console.log(`- SHA-256:    ${result.report.sha256.slice(0, 16)}…`);
    console.log(`- 核心契约:   ${result.report.detectedCoreSymbols.length}/${REQUIRED_RIVE_SYMBOLS.length}`);
    console.log(
      `- 扩展槽位:   ${result.report.detectedOptionalSymbols.join(', ') || '无（将使用默认值 0）'}`,
    );
    if (!dryRun) {
      for (const file of result.outputs) {
        console.log(`- 写入产物:   ${file}`);
      }
      console.log('\n下一步：运行 pnpm sync:rearscreen-assets && pnpm verify 验证双端打包与测试。\n');
    }
  } catch (err) {
    console.error(`[ERROR] ${err instanceof Error ? err.message : String(err)}`);
    process.exit(1);
  }
}

const isDirectEntry =
  process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isDirectEntry) {
  runCli();
}
