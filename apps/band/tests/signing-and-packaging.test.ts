import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { importBandRpk, validateRpkFile } from '../../../scripts/import-band-rpk.mjs';

const __dirname = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(__dirname, '../../..');

describe('M7-4 小米手环同源签名工具链与打包契约自检', () => {
  it('check-band-package 自检通过：三端包名一致、清单同步且密钥与 AAR 忽略规则完整', () => {
    const raw = execFileSync(
      'node',
      [join(repoRoot, 'scripts/check-band-package.mjs'), '--json'],
      { encoding: 'utf8' }
    );
    const report = JSON.parse(raw) as {
      ok: boolean;
      packageName: string;
      packageConsistent: boolean;
      manifestsSynced: boolean;
      gitignore: { ok: boolean; missing: string[] };
      errors: string[];
    };

    expect(report.ok).toBe(true);
    expect(report.packageName).toBe('com.pocketpet.pocket_pet_mobile');
    expect(report.packageConsistent).toBe(true);
    expect(report.manifestsSynced).toBe(true);
    expect(report.gitignore.ok).toBe(true);
    expect(report.gitignore.missing).toEqual([]);
    expect(report.errors).toEqual([]);
  });

  it('sync-band-signing.sh 可从临时测试 Keystore 导出有效 private.pem 与 certificate.pem 并收紧私钥权限', () => {
    const sandbox = mkdtempSync(join(tmpdir(), 'pocket-pet-band-sign-test-'));
    try {
      const ksPath = join(sandbox, 'test-debug.keystore');
      const outDir = join(sandbox, 'out');

      execFileSync(
        'keytool',
        [
          '-genkeypair',
          '-v',
          '-keystore',
          ksPath,
          '-storepass',
          'android',
          '-keypass',
          'android',
          '-alias',
          'androiddebugkey',
          '-keyalg',
          'RSA',
          '-keysize',
          '2048',
          '-validity',
          '30',
          '-dname',
          'CN=PocketPetTest,O=PocketPet,C=CN',
        ],
        { stdio: 'pipe' }
      );

      const stdout = execFileSync(
        'bash',
        [
          join(repoRoot, 'scripts/sync-band-signing.sh'),
          '--mode',
          'debug',
          '--keystore',
          ksPath,
          '--alias',
          'androiddebugkey',
          '--storepass',
          'android',
          '--out-dir',
          outDir,
        ],
        { encoding: 'utf8' }
      );

      expect(stdout).toContain('同源签名导出完成');
      expect(stdout).toContain('SHA-256 指纹');

      const privPath = join(outDir, 'private.pem');
      const certPath = join(outDir, 'certificate.pem');
      expect(existsSync(privPath)).toBe(true);
      expect(existsSync(certPath)).toBe(true);

      const privPem = readFileSync(privPath, 'utf8');
      const certPem = readFileSync(certPath, 'utf8');
      expect(privPem).toContain('BEGIN PRIVATE KEY');
      expect(certPem).toContain('BEGIN CERTIFICATE');

      // 校验私钥文件权限为 0600（仅所有者可读写）
      const mode = statSync(privPath).mode & 0o777;
      expect(mode).toBe(0o600);
    } finally {
      rmSync(sandbox, { recursive: true, force: true });
    }
  }, 20_000);

  it('import-band-rpk 可校验并导入合法 .rpk，并拦截错包名、缺 interconnect、超 500KB 与非法魔数', () => {
    const sandbox = mkdtempSync(join(tmpdir(), 'pocket-pet-rpk-test-'));
    try {
      const validManifest = readFileSync(
        join(repoRoot, 'apps/band/vela/src/manifest.json'),
        'utf8'
      );

      const makeZip = (outPath: string, manifestText: string, extraBytes = 0) => {
        execFileSync(
          'python3',
          [
            '-c',
            `import zipfile, sys
out_path, manifest_text, extra = sys.argv[1], sys.argv[2], int(sys.argv[3])
with zipfile.ZipFile(out_path, 'w', compression=zipfile.ZIP_DEFLATED) as zf:
    zf.writestr('manifest.json', manifest_text)
    if extra > 0:
        zf.writestr('blob.bin', bytes([i % 251 for i in range(extra)]), compress_type=zipfile.ZIP_STORED)
`,
            outPath,
            manifestText,
            String(extraBytes),
          ],
          { stdio: 'pipe' }
        );
      };

      // 1. 合法 .rpk 通过校验并成功复制到指定目标
      const okRpk = join(sandbox, 'valid.rpk');
      const copiedTarget = join(sandbox, 'out/pocket-pet-band.rpk');
      makeZip(okRpk, validManifest);
      const okRes = importBandRpk(okRpk, {
        repoRoot,
        targetPath: copiedTarget,
      });
      expect(okRes.ok).toBe(true);
      expect(okRes.copied).toBe(true);
      expect(okRes.packageName).toBe('com.pocketpet.pocket_pet_mobile');
      expect(existsSync(copiedTarget)).toBe(true);

      // 2. 错误包名拦截
      const wrongPkgRpk = join(sandbox, 'wrong-pkg.rpk');
      const wrongManifest = JSON.stringify({
        ...JSON.parse(validManifest),
        package: 'com.other.app',
      });
      makeZip(wrongPkgRpk, wrongManifest);
      const wrongPkgRes = validateRpkFile(wrongPkgRpk, 'com.pocketpet.pocket_pet_mobile');
      expect(wrongPkgRes.ok).toBe(false);
      expect(wrongPkgRes.errors.join('\n')).toContain('包名不一致');

      // 3. 缺少 system.interconnect 拦截
      const noInterconnectRpk = join(sandbox, 'no-ic.rpk');
      const noIcManifest = JSON.stringify({
        ...JSON.parse(validManifest),
        features: [{ name: 'system.vibrator' }],
      });
      makeZip(noInterconnectRpk, noIcManifest);
      const noIcRes = validateRpkFile(noInterconnectRpk, 'com.pocketpet.pocket_pet_mobile');
      expect(noIcRes.ok).toBe(false);
      expect(noIcRes.errors.join('\n')).toContain('system.interconnect');

      // 4. 超过 500 KB 红线拦截
      const hugeRpk = join(sandbox, 'huge.rpk');
      makeZip(hugeRpk, validManifest, 520 * 1024);
      const hugeRes = validateRpkFile(hugeRpk, 'com.pocketpet.pocket_pet_mobile');
      expect(hugeRes.ok).toBe(false);
      expect(hugeRes.errors.join('\n')).toContain('体积超限');

      // 5. 非法魔数拦截
      const fakeRpk = join(sandbox, 'fake.rpk');
      writeFileSync(fakeRpk, 'not a zip archive', 'utf8');
      const fakeRes = validateRpkFile(fakeRpk, 'com.pocketpet.pocket_pet_mobile');
      expect(fakeRes.ok).toBe(false);
      expect(fakeRes.errors.join('\n')).toContain('魔数');
    } finally {
      rmSync(sandbox, { recursive: true, force: true });
    }
  }, 20_000);

  it('pubspec.yaml 包含目录级 assets/band/ 且 Vela 窄屏次级页具备纵向滚动与返回定时器清理', () => {
    const pubspec = readFileSync(join(repoRoot, 'apps/mobile/pubspec.yaml'), 'utf8');
    expect(pubspec).toContain('- assets/band/');

    for (const rel of [
      'apps/band/vela/src/pages/decision/index.ux',
      'apps/band/vela/src/pages/care/index.ux',
      'apps/band/vela/src/pages/status/index.ux',
    ]) {
      const ux = readFileSync(join(repoRoot, rel), 'utf8');
      expect(ux, rel).toContain('<scroll');
      expect(ux, rel).toContain('scroll-y="true"');
    }

    const decisionUx = readFileSync(
      join(repoRoot, 'apps/band/vela/src/pages/decision/index.ux'),
      'utf8'
    );
    expect(decisionUx).toContain('backTimer');
    expect(decisionUx).toContain('clearTimeout(this.backTimer)');
  });
});
