import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import esbuild from 'esbuild';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const bridgeRoot = path.resolve(__dirname, '..');
const clientDir = path.join(bridgeRoot, 'src', 'console', 'client');
const generatedPath = path.join(bridgeRoot, 'src', 'console', 'consoleAssets.generated.ts');

function normalizeLineEndings(text) {
  return text.replace(/\r\n/g, '\n');
}

/**
 * 编译 Web 控制中心前端源码并生成内联 TS 资源模块源码（纯确定性、无时间戳）。
 */
export async function generateConsoleAssetsSource() {
  const templatePath = path.join(clientDir, 'template.html');
  const cssPath = path.join(clientDir, 'console.css');
  const entryPath = path.join(clientDir, 'main.ts');

  const templateHtml = normalizeLineEndings(fs.readFileSync(templatePath, 'utf8'));
  const stylesCss = normalizeLineEndings(fs.readFileSync(cssPath, 'utf8')).trimEnd();

  const result = await esbuild.build({
    absWorkingDir: bridgeRoot,
    entryPoints: [entryPath],
    bundle: true,
    write: false,
    format: 'iife',
    platform: 'browser',
    target: 'es2022',
    minify: false,
    logLevel: 'silent',
  });

  const bundledFile = result.outputFiles?.[0];
  if (!bundledFile) {
    throw new Error('esbuild 未输出控制中心前端脚本产物');
  }

  // 防止 JS 字符串字面量意外闭合内联 <script> 标签
  const clientJs = normalizeLineEndings(bundledFile.text)
    .replace(/<\/script/gi, '<\\/script')
    .trimEnd();

  return (
    `// 此文件由 apps/mac-bridge/scripts/build-console.mjs 自动生成，请勿手工修改。\n\n` +
    `export const CONSOLE_TEMPLATE_HTML = ${JSON.stringify(templateHtml)};\n\n` +
    `export const CONSOLE_STYLES_CSS = ${JSON.stringify(stylesCss)};\n\n` +
    `export const CONSOLE_CLIENT_JS = ${JSON.stringify(clientJs)};\n`
  );
}

/**
 * 构建或校验 consoleAssets.generated.ts 是否与 src/console/client/* 同步。
 */
export async function buildConsoleAssets(options = {}) {
  const checkOnly = Boolean(options.checkOnly);
  const expected = await generateConsoleAssetsSource();

  if (checkOnly) {
    if (!fs.existsSync(generatedPath)) {
      throw new Error(
        `缺少 ${path.relative(bridgeRoot, generatedPath)}，请运行 pnpm --filter @pocket-pet/mac-bridge build:console`,
      );
    }
    const actual = normalizeLineEndings(fs.readFileSync(generatedPath, 'utf8'));
    if (actual !== expected) {
      throw new Error(
        `${path.relative(bridgeRoot, generatedPath)} 与 src/console/client/* 不同步，请运行 pnpm --filter @pocket-pet/mac-bridge build:console`,
      );
    }
    return { status: 'in_sync', path: generatedPath };
  }

  fs.mkdirSync(path.dirname(generatedPath), { recursive: true });
  fs.writeFileSync(generatedPath, expected, 'utf8');
  return { status: 'written', path: generatedPath };
}

const isCli =
  Boolean(process.argv[1]) &&
  path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);

if (isCli) {
  const checkOnly = process.argv.includes('--check');
  try {
    const res = await buildConsoleAssets({ checkOnly });
    console.log(`[build-console] ${res.status}: ${res.path}`);
  } catch (err) {
    console.error(`[build-console] 失败: ${err instanceof Error ? err.message : String(err)}`);
    process.exit(1);
  }
}
