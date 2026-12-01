import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..');
const bridgeSrcRoot = path.join(repoRoot, 'apps', 'mac-bridge');

function parseArgs(argv) {
  let outDir = '';
  let version = '';
  let nodeBin = '';
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === '--out' && i + 1 < argv.length) {
      outDir = argv[++i];
    } else if (arg.startsWith('--out=')) {
      outDir = arg.slice('--out='.length);
    } else if (arg === '--version' && i + 1 < argv.length) {
      version = argv[++i];
    } else if (arg.startsWith('--version=')) {
      version = arg.slice('--version='.length);
    } else if (arg === '--node-bin' && i + 1 < argv.length) {
      nodeBin = argv[++i];
    } else if (arg.startsWith('--node-bin=')) {
      nodeBin = arg.slice('--node-bin='.length);
    }
  }
  return { outDir: outDir.trim(), version: version.trim(), nodeBin: nodeBin.trim() };
}

/**
 * 将 apps/mac-bridge 组装为脱离 node_modules 与 monorepo 的自包含可执行目录，
 * 供 macOS .app / Windows 安装包内嵌（可选附带官方 Node 运行时实现开箱即用）。
 */
export function stageBridgeBundle(options) {
  const targetDir = path.resolve(options.outDir);
  const cliJs = path.join(bridgeSrcRoot, 'dist', 'cli.js');
  const mcpStdioJs = path.join(bridgeSrcRoot, 'dist', 'mcp', 'stdioMain.js');
  const mcpBin = path.join(bridgeSrcRoot, 'bin', 'mcp-server.mjs');
  const hookBin = path.join(bridgeSrcRoot, 'bin', 'claude-code-hook.mjs');
  const agentHookBin = path.join(bridgeSrcRoot, 'bin', 'agent-notify-hook.mjs');

  for (const requiredFile of [cliJs, mcpStdioJs, mcpBin, hookBin, agentHookBin]) {
    if (!fs.existsSync(requiredFile) || fs.statSync(requiredFile).size === 0) {
      throw new Error(
        `缺少构建产物或脚本：${requiredFile}，请先执行 pnpm --filter @pocket-pet/mac-bridge build`,
      );
    }
  }

  const pkgRaw = JSON.parse(
    fs.readFileSync(path.join(bridgeSrcRoot, 'package.json'), 'utf8'),
  );
  const resolvedVersion = (options.version || pkgRaw.version || '0.3.0').replace(/^[vV]/, '');
  const requestedNodeBin = options.nodeBin ? path.resolve(options.nodeBin) : '';
  if (requestedNodeBin && !fs.existsSync(requestedNodeBin)) {
    throw new Error(`指定的 Node 可执行文件不存在：${requestedNodeBin}`);
  }

  fs.rmSync(targetDir, { recursive: true, force: true });
  fs.mkdirSync(path.join(targetDir, 'dist', 'mcp'), { recursive: true });
  fs.mkdirSync(path.join(targetDir, 'bin'), { recursive: true });

  fs.copyFileSync(cliJs, path.join(targetDir, 'dist', 'cli.js'));
  fs.copyFileSync(mcpStdioJs, path.join(targetDir, 'dist', 'mcp', 'stdioMain.js'));
  fs.copyFileSync(mcpBin, path.join(targetDir, 'bin', 'mcp-server.mjs'));
  fs.copyFileSync(hookBin, path.join(targetDir, 'bin', 'claude-code-hook.mjs'));
  fs.copyFileSync(agentHookBin, path.join(targetDir, 'bin', 'agent-notify-hook.mjs'));

  if (requestedNodeBin) {
    const runtimeDir = path.join(targetDir, 'runtime');
    fs.mkdirSync(runtimeDir, { recursive: true });
    const nodeFileName =
      process.platform === 'win32' || requestedNodeBin.toLowerCase().endsWith('.exe')
        ? 'node.exe'
        : 'node';
    const targetNodePath = path.join(runtimeDir, nodeFileName);
    fs.copyFileSync(requestedNodeBin, targetNodePath);
    if (process.platform !== 'win32' && nodeFileName === 'node') {
      fs.chmodSync(targetNodePath, 0o755);
    }
  }

  if (process.platform !== 'win32') {
    fs.chmodSync(path.join(targetDir, 'dist', 'cli.js'), 0o755);
    fs.chmodSync(path.join(targetDir, 'bin', 'mcp-server.mjs'), 0o755);
    fs.chmodSync(path.join(targetDir, 'bin', 'claude-code-hook.mjs'), 0o755);
    fs.chmodSync(path.join(targetDir, 'bin', 'agent-notify-hook.mjs'), 0o755);
  }

  const stagedPkg = {
    name: '@pocket-pet/mac-bridge',
    version: resolvedVersion,
    private: true,
    license: 'Apache-2.0',
    description: pkgRaw.description || 'Pocket Pet 自包含桌面连接器',
    type: 'module',
    bin: {
      'pocket-pet-bridge': './dist/cli.js',
      'pocket-pet-mcp': './bin/mcp-server.mjs',
      'pocket-pet-claude-hook': './bin/claude-code-hook.mjs',
      'pocket-pet-agent-hook': './bin/agent-notify-hook.mjs',
    },
  };
  fs.writeFileSync(
    path.join(targetDir, 'package.json'),
    `${JSON.stringify(stagedPkg, null, 2)}\n`,
    'utf8',
  );

  // 写入内容指纹供桌面端判断是否需要向 ~/.pocket-pet/runtime/mac-bridge 增量同步
  const cliHash = crypto
    .createHash('sha256')
    .update(fs.readFileSync(cliJs))
    .digest('hex')
    .slice(0, 12);
  const stamp = `${resolvedVersion}+${cliHash}${requestedNodeBin ? '+node' : ''}\n`;
  fs.writeFileSync(path.join(targetDir, '.bundle-stamp'), stamp, 'utf8');

  for (const docName of ['LICENSE', 'NOTICE']) {
    const srcDoc = path.join(repoRoot, docName);
    if (fs.existsSync(srcDoc)) {
      fs.copyFileSync(srcDoc, path.join(targetDir, docName));
    }
  }

  return targetDir;
}

const isCliEntry =
  process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isCliEntry) {
  const { outDir, version, nodeBin } = parseArgs(process.argv.slice(2));
  if (!outDir) {
    console.error(
      '用法: node scripts/stage-bridge-bundle.mjs --out <targetDir> [--version <ver>] [--node-bin <nodePath>]',
    );
    process.exit(1);
  }
  const staged = stageBridgeBundle({ outDir, version, nodeBin });
  console.log(`已输出自包含桌面连接器包: ${staged}`);
}
