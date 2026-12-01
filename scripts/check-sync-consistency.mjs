import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..');

function fail(message) {
  console.error(`[check-consistency] 失败: ${message}`);
  process.exit(1);
}

function assertFilesIdentical(sourceRel, targetRel, fixHint) {
  const srcPath = path.join(repoRoot, sourceRel);
  const dstPath = path.join(repoRoot, targetRel);
  if (!fs.existsSync(srcPath)) {
    fail(`缺少源产物文件 ${sourceRel}（请先执行 pnpm build）`);
  }
  if (!fs.existsSync(dstPath)) {
    fail(`缺少同步目标文件 ${targetRel}${fixHint ? `（${fixHint}）` : ''}`);
  }
  const srcBuf = fs.readFileSync(srcPath);
  const dstBuf = fs.readFileSync(dstPath);
  if (!srcBuf.equals(dstBuf)) {
    fail(`${sourceRel} 与 ${targetRel} 内容不一致${fixHint ? `，${fixHint}` : ''}`);
  }
}

function assertGoldenCasesValid(relPath) {
  const fullPath = path.join(repoRoot, relPath);
  if (!fs.existsSync(fullPath)) {
    fail(`缺少跨语言契约文件 ${relPath}`);
  }
  let parsed;
  try {
    parsed = JSON.parse(fs.readFileSync(fullPath, 'utf8'));
  } catch (err) {
    fail(`${relPath} JSON 解析失败: ${err instanceof Error ? err.message : String(err)}`);
  }
  if (!parsed || !Array.isArray(parsed.cases) || parsed.cases.length === 0) {
    fail(`${relPath} 必须包含非空 cases 数组`);
  }
  return parsed.cases.length;
}

// 1. 校验背屏生产产物与 Flutter 内嵌资产完全同步
assertFilesIdentical(
  'apps/rearscreen/dist/index.html',
  'apps/mobile/assets/rearscreen/index.html',
  '请运行 `pnpm sync:rearscreen-assets` 同步背屏单文件包',
);
assertFilesIdentical(
  'apps/rearscreen/maml/manifest.template.xml',
  'apps/mobile/assets/rearscreen/manifest.template.xml',
  '请运行 `pnpm sync:rearscreen-assets` 同步 MAML 模板',
);

// 2. 校验三份跨语言 Golden Tests 契约 JSON 结构有效
const stateCount = assertGoldenCasesValid('packages/protocol/golden-cases.json');
const bandCount = assertGoldenCasesValid('packages/protocol/band-golden-cases.json');
const mergeCount = assertGoldenCasesValid('packages/protocol/merge-golden-cases.json');

// 3. 校验桌面连接器自包含构建产物存在且包含可执行 shebang
const cliPath = path.join(repoRoot, 'apps/mac-bridge/dist/cli.js');
const mcpPath = path.join(repoRoot, 'apps/mac-bridge/dist/mcp/stdioMain.js');
if (!fs.existsSync(cliPath) || fs.statSync(cliPath).size === 0) {
  fail('缺少 apps/mac-bridge/dist/cli.js，请先运行 `pnpm --filter @pocket-pet/mac-bridge build`');
}
if (!fs.existsSync(mcpPath) || fs.statSync(mcpPath).size === 0) {
  fail('缺少 apps/mac-bridge/dist/mcp/stdioMain.js，请先运行 `pnpm --filter @pocket-pet/mac-bridge build`');
}
const cliHead = fs.readFileSync(cliPath, 'utf8').slice(0, 64);
if (!cliHead.startsWith('#!/usr/bin/env node')) {
  fail('apps/mac-bridge/dist/cli.js 首行缺少 `#!/usr/bin/env node`');
}

// 4. 校验 Windows Inno Setup 安装器脚本完整存在且指向真实可执行入口
const issRel = 'apps/mobile/windows/installer/pocket_pet.iss';
const issPath = path.join(repoRoot, issRel);
if (!fs.existsSync(issPath)) {
  fail(`缺少 Windows 安装器脚本 ${issRel}`);
}
const issContent = fs.readFileSync(issPath, 'utf8');
for (const requiredToken of [
  'AppId={{9C6D3A21-4E8B-4A72-B5C3-8F1E2A70D419}',
  'PocketPet.exe',
  'pocket-pet-windows-x64-setup-',
]) {
  if (!issContent.includes(requiredToken)) {
    fail(`${issRel} 缺少必要字段：${requiredToken}`);
  }
}

console.log(
  `[check-consistency] 通过：背屏资产与 Flutter 同步一致；Golden 样本(${stateCount}/${bandCount}/${mergeCount})有效；桌面连接器与 Windows 安装器配置就绪。`,
);
