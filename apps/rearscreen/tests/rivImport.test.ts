import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import {
  importRivAsset,
  REQUIRED_RIVE_SYMBOLS,
  validateRivBuffer,
} from '../../../scripts/import-riv-asset.mjs';

const tmpDirs: string[] = [];

function createMockRivBuffer(symbols: readonly string[]): Buffer {
  const header = Buffer.from('RIVE\x07\x00\x00\x00', 'latin1');
  const body = Buffer.from(symbols.join('\0'), 'latin1');
  return Buffer.concat([header, body, Buffer.alloc(16)]);
}

afterEach(() => {
  while (tmpDirs.length > 0) {
    const dir = tmpDirs.pop();
    if (dir && fs.existsSync(dir)) {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }
});

describe('终稿 pet.riv 契约校验与双端导入管线', () => {
  it('拒绝非法文件头与缺失核心契约的 .riv，并对 --allow-partial 给出告警放行', () => {
    const badMagic = validateRivBuffer(Buffer.from('NOTRIVE_PAYLOAD_123456'));
    expect(badMagic.ok).toBe(false);
    expect(badMagic.errors[0]).toContain('魔数校验失败');

    const partialBuf = createMockRivBuffer(['PetStage', 'PetStateMachine', 'mood']);
    const strictRes = validateRivBuffer(partialBuf);
    expect(strictRes.ok).toBe(false);
    expect(strictRes.missingCoreSymbols).toContain('isDarkCanvas');

    const lenientRes = validateRivBuffer(partialBuf, { allowPartial: true });
    expect(lenientRes.ok).toBe(true);
    expect(lenientRes.warnings.length).toBeGreaterThan(0);
  });

  it('合法 pet.riv 可同步导入至 Flutter 主屏与小米背屏并生成双端清单', () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-riv-import-'));
    tmpDirs.push(dir);
    const sourceRiv = path.join(dir, 'pet.riv');
    const fakeRepo = path.join(dir, 'repo');
    fs.mkdirSync(fakeRepo, { recursive: true });

    const validBuf = createMockRivBuffer([
      ...REQUIRED_RIVE_SYMBOLS,
      'evolutionPath',
      'accHead',
    ]);
    fs.writeFileSync(sourceRiv, validBuf);

    const dry = importRivAsset(sourceRiv, { repoRoot: fakeRepo, dryRun: true });
    expect(dry.imported).toBe(true);
    expect(fs.existsSync(path.join(fakeRepo, 'apps/mobile/assets/rive/pet.riv'))).toBe(false);

    const result = importRivAsset(sourceRiv, {
      repoRoot: fakeRepo,
      importedAt: '2026-11-25T11:10:00.000Z',
    });
    expect(result.imported).toBe(true);
    expect(result.report.detectedCoreSymbols).toHaveLength(REQUIRED_RIVE_SYMBOLS.length);
    expect(result.report.detectedOptionalSymbols).toEqual(['evolutionPath', 'accHead']);

    const mobileRiv = path.join(fakeRepo, 'apps/mobile/assets/rive/pet.riv');
    const mobileManifest = path.join(fakeRepo, 'apps/mobile/assets/rive/manifest.json');
    const rearRiv = path.join(fakeRepo, 'apps/rearscreen/public/pet.riv');
    const rearManifestTs = path.join(fakeRepo, 'apps/rearscreen/src/rivAssetManifest.ts');

    expect(fs.readFileSync(mobileRiv).equals(validBuf)).toBe(true);
    expect(fs.readFileSync(rearRiv).equals(validBuf)).toBe(true);

    const parsedManifest = JSON.parse(fs.readFileSync(mobileManifest, 'utf8'));
    expect(parsedManifest.hasRivAsset).toBe(true);
    expect(parsedManifest.artboard).toBe('PetStage');
    expect(parsedManifest.stateMachine).toBe('PetStateMachine');

    const tsText = fs.readFileSync(rearManifestTs, 'utf8');
    expect(tsText).toContain('hasRivAsset: true');
    expect(tsText).toContain("rivAssetSrc: './pet.riv'");
  });
});
