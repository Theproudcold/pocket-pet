import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import esbuild from 'esbuild';
import { buildConsoleAssets } from './build-console.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const bridgeRoot = path.resolve(__dirname, '..');
const distDir = path.join(bridgeRoot, 'dist');

// 打包主进程前先同步编译内置 Web 控制中心内联静态资源
await buildConsoleAssets();

// 清空旧编译产物，确保单目录打包纯净可复现
fs.rmSync(distDir, { recursive: true, force: true });
fs.mkdirSync(path.join(distDir, 'mcp'), { recursive: true });

// Fastify / ws / qrcode 等依赖含 CommonJS require(...)，ESM bundle 需注入独立 createRequire 兼容层
const CJS_COMPAT_BANNER =
  "import { createRequire as __pocketPetCreateRequire } from 'node:module'; const require = __pocketPetCreateRequire(import.meta.url);";

const sharedOptions = {
  bundle: true,
  platform: 'node',
  format: 'esm',
  target: 'node22',
  sourcemap: true,
  logLevel: 'info',
  banner: {
    js: CJS_COMPAT_BANNER,
  },
};

await esbuild.build({
  ...sharedOptions,
  entryPoints: [path.join(bridgeRoot, 'src/cli.ts')],
  outfile: path.join(distDir, 'cli.js'),
});

await esbuild.build({
  ...sharedOptions,
  entryPoints: [path.join(bridgeRoot, 'src/mcp/stdioMain.ts')],
  outfile: path.join(distDir, 'mcp/stdioMain.js'),
});

// 确保 cli.js 在 POSIX 平台保持可执行权限
if (process.platform !== 'win32') {
  fs.chmodSync(path.join(distDir, 'cli.js'), 0o755);
}
