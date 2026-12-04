import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildConsoleAssets } from '../apps/mac-bridge/scripts/build-console.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..');

function fail(message) {
  console.error(`[check-consistency] 失败: ${message}`);
  process.exit(1);
}

function readJsonFile(relPath) {
  const fullPath = path.join(repoRoot, relPath);
  if (!fs.existsSync(fullPath)) {
    fail(`缺少文件 ${relPath}`);
  }
  try {
    return JSON.parse(fs.readFileSync(fullPath, 'utf8'));
  } catch (err) {
    fail(`${relPath} JSON 解析失败: ${err instanceof Error ? err.message : String(err)}`);
  }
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

function assertGoldenCasesValid(relPath, itemValidator) {
  const parsed = readJsonFile(relPath);
  if (!parsed || !Array.isArray(parsed.cases) || parsed.cases.length === 0) {
    fail(`${relPath} 必须包含非空 cases 数组`);
  }
  if (itemValidator) {
    for (let i = 0; i < parsed.cases.length; i++) {
      itemValidator(parsed.cases[i], i, relPath);
    }
  }
  return parsed.cases.length;
}

/** 校验多端版本号严格以根 package.json 为单一真相源 */
function assertVersionSingleSourceOfTruth() {
  const rootPkg = readJsonFile('package.json');
  const expectedVersion = typeof rootPkg?.version === 'string' ? rootPkg.version.trim() : '';
  if (!/^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/.test(expectedVersion)) {
    fail(`根 package.json version 格式非法: "${expectedVersion}"`);
  }

  const subPackagePaths = [
    'packages/protocol/package.json',
    'packages/engine/package.json',
    'apps/rearscreen/package.json',
    'apps/band/package.json',
    'apps/band/vela/package.json',
    'apps/mac-bridge/package.json',
  ];
  for (const relPath of subPackagePaths) {
    const pkg = readJsonFile(relPath);
    if (pkg?.version !== expectedVersion) {
      fail(`${relPath} version="${pkg?.version}" 与根版本 "${expectedVersion}" 不一致`);
    }
  }

  // 校验 Vela 子项目 package-lock.json 根版本与工作区同步（manifest.json 手环包独立版本号不纳入）
  const velaLockRel = 'apps/band/vela/package-lock.json';
  const velaLock = readJsonFile(velaLockRel);
  if (velaLock?.version !== expectedVersion) {
    fail(`${velaLockRel} 顶层 version="${velaLock?.version}" 与根版本 "${expectedVersion}" 不一致`);
  }
  const velaRootPkgVersion = velaLock?.packages?.['']?.version;
  if (velaRootPkgVersion !== expectedVersion) {
    fail(
      `${velaLockRel} packages[""].version="${velaRootPkgVersion}" 与根版本 "${expectedVersion}" 不一致`,
    );
  }

  // 校验 Flutter pubspec.yaml（剔除 build number 后须等于根版本）
  const pubspecRel = 'apps/mobile/pubspec.yaml';
  const pubspecContent = fs.readFileSync(path.join(repoRoot, pubspecRel), 'utf8');
  const pubspecMatch = /^version:\s*([^\s+#]+)(?:\+\d+)?\s*$/m.exec(pubspecContent);
  if (!pubspecMatch) {
    fail(`${pubspecRel} 中未解析到合法 version 字段`);
  }
  if (pubspecMatch[1] !== expectedVersion) {
    fail(`${pubspecRel} version="${pubspecMatch[1]}" 与根版本 "${expectedVersion}" 不一致`);
  }

  // 校验更新检查与打包脚本兜底版本常量
  const versionRegexChecks = [
    {
      relPath: 'apps/mac-bridge/src/updateCheck.ts',
      regex: /export\s+const\s+BRIDGE_APP_VERSION\s*=.*\|\|\s*['"]([^'"]+)['"]/,
      label: 'BRIDGE_APP_VERSION 兜底版本',
    },
    {
      relPath: 'apps/mobile/lib/services/app_update_service.dart',
      regex: /String\.fromEnvironment\(\s*'POCKET_PET_VERSION'\s*,\s*defaultValue:\s*'([^']+)'/s,
      label: 'AppReleaseInfo.currentVersion defaultValue',
    },
    {
      relPath: 'apps/mobile/windows/installer/pocket_pet.iss',
      regex: /#define\s+AppVersion\s+"([^"]+)"/,
      label: 'Inno Setup AppVersion',
    },
    {
      relPath: 'scripts/stage-bridge-bundle.mjs',
      regex: /pkgRaw\.version\s*\|\|\s*['"]([^'"]+)['"]/,
      label: 'stageBridgeBundle 兜底版本',
    },
  ];
  for (const check of versionRegexChecks) {
    const fullPath = path.join(repoRoot, check.relPath);
    if (!fs.existsSync(fullPath)) {
      fail(`缺少版本检查文件 ${check.relPath}`);
    }
    const content = fs.readFileSync(fullPath, 'utf8');
    const match = check.regex.exec(content);
    if (!match) {
      fail(`${check.relPath} 中未匹配到 ${check.label}`);
    }
    if (match[1] !== expectedVersion) {
      fail(`${check.relPath} (${check.label}="${match[1]}") 与根版本 "${expectedVersion}" 不一致`);
    }
  }

  return expectedVersion;
}

function extractPbxSection(pbxContent, sectionName) {
  const beginMarker = `/* Begin ${sectionName} section */`;
  const endMarker = `/* End ${sectionName} section */`;
  const startIdx = pbxContent.indexOf(beginMarker);
  if (startIdx === -1) {
    fail(`project.pbxproj 缺少 ${sectionName} section`);
  }
  const endIdx = pbxContent.indexOf(endMarker, startIdx + beginMarker.length);
  if (endIdx === -1) {
    fail(`project.pbxproj ${sectionName} section 缺少结束标记`);
  }
  return pbxContent.slice(startIdx + beginMarker.length, endIdx);
}

/** 校验 macOS Runner Xcode 工程中 Swift 源码文件与 Sources BuildPhase 双向完备 */
function assertMacosPbxprojSwiftCompleteness() {
  const pbxRel = 'apps/mobile/macos/Runner.xcodeproj/project.pbxproj';
  const runnerDirRel = 'apps/mobile/macos/Runner';
  const pbxFullPath = path.join(repoRoot, pbxRel);
  const runnerDirFullPath = path.join(repoRoot, runnerDirRel);
  if (!fs.existsSync(pbxFullPath)) {
    fail(`缺少 Xcode 工程文件 ${pbxRel}`);
  }
  if (!fs.existsSync(runnerDirFullPath)) {
    fail(`缺少 macOS Runner 源码目录 ${runnerDirRel}`);
  }

  const pbxContent = fs.readFileSync(pbxFullPath, 'utf8');

  // 1. 解析 PBXFileReference: fileRefId -> path
  const fileRefSection = extractPbxSection(pbxContent, 'PBXFileReference');
  const fileRefToPath = new Map();
  const fileRefRe = /^\s*([0-9A-Fa-f]{24})(?:\s*\/\*[^*]*\*\/)?\s*=\s*\{([^}]+)\};/gm;
  for (const match of fileRefSection.matchAll(fileRefRe)) {
    const id = match[1];
    const body = match[2];
    const pathMatch = /(?:^|[\s;])path\s*=\s*(?:"([^"]+)"|([^\s;]+))\s*;/.exec(body);
    if (pathMatch) {
      fileRefToPath.set(id, pathMatch[1] ?? pathMatch[2]);
    }
  }

  // 2. 解析 PBXBuildFile: buildFileId -> fileRefId
  const buildFileSection = extractPbxSection(pbxContent, 'PBXBuildFile');
  const buildFileToFileRef = new Map();
  const buildFileRe = /^\s*([0-9A-Fa-f]{24})(?:\s*\/\*[^*]*\*\/)?\s*=\s*\{([^}]+)\};/gm;
  for (const match of buildFileSection.matchAll(buildFileRe)) {
    const id = match[1];
    const body = match[2];
    const refMatch = /fileRef\s*=\s*([0-9A-Fa-f]{24})/.exec(body);
    if (refMatch) {
      buildFileToFileRef.set(id, refMatch[1]);
    }
  }

  // 3. 定位 name = Runner 的 PBXNativeTarget 及其 buildPhases UUID 列表
  const nativeTargetSection = extractPbxSection(pbxContent, 'PBXNativeTarget');
  const targetBlockRe =
    /^\t\t([0-9A-Fa-f]{24})(?:\s*\/\*[^*]*\*\/)?\s*=\s*\{([\s\S]*?)^\t\t\};/gm;
  let runnerBuildPhases = null;
  for (const match of nativeTargetSection.matchAll(targetBlockRe)) {
    const blockBody = match[2];
    if (/\bname\s*=\s*(?:"Runner"|Runner)\s*;/.test(blockBody)) {
      const phasesMatch = /buildPhases\s*=\s*\(([\s\S]*?)\);/.exec(blockBody);
      if (phasesMatch) {
        runnerBuildPhases = new Set(
          Array.from(phasesMatch[1].matchAll(/\b([0-9A-Fa-f]{24})\b/g), (m) => m[1]),
        );
      }
      break;
    }
  }
  if (!runnerBuildPhases || runnerBuildPhases.size === 0) {
    fail(`${pbxRel} 未找到 Runner target 的 buildPhases`);
  }

  // 4. 在属于 Runner target 的 PBXSourcesBuildPhase 中校验并收集全部 Swift 源文件
  const sourcesPhaseSection = extractPbxSection(pbxContent, 'PBXSourcesBuildPhase');
  const runnerSourceSwiftNames = new Set();
  let matchedRunnerSourcesPhase = false;
  for (const match of sourcesPhaseSection.matchAll(targetBlockRe)) {
    const phaseId = match[1];
    if (!runnerBuildPhases.has(phaseId)) continue;
    matchedRunnerSourcesPhase = true;
    const filesMatch = /files\s*=\s*\(([\s\S]*?)\);/.exec(match[2]);
    if (!filesMatch) continue;
    for (const idMatch of filesMatch[1].matchAll(/\b([0-9A-Fa-f]{24})\b/g)) {
      const buildFileId = idMatch[1];
      const fileRefId = buildFileToFileRef.get(buildFileId);
      if (!fileRefId) {
        fail(`${pbxRel} Runner Sources 存在悬空 buildFile 引用 ${buildFileId}`);
      }
      const refPath = fileRefToPath.get(fileRefId);
      if (!refPath) {
        fail(`${pbxRel} buildFile ${buildFileId} 指向未知 fileRef ${fileRefId}`);
      }
      if (refPath.endsWith('.swift')) {
        runnerSourceSwiftNames.add(path.posix.basename(refPath));
      }
    }
  }
  if (!matchedRunnerSourcesPhase) {
    fail(`${pbxRel} 未找到 Runner target 对应的 PBXSourcesBuildPhase`);
  }

  const fileRefSwiftNames = new Set(
    Array.from(fileRefToPath.values())
      .filter((p) => p.endsWith('.swift'))
      .map((p) => path.posix.basename(p)),
  );

  // 5. 双向核对磁盘 apps/mobile/macos/Runner/*.swift 与工程配置
  const excludedGenerated = new Set(['GeneratedPluginRegistrant.swift']);
  const diskSwiftFiles = fs
    .readdirSync(runnerDirFullPath)
    .filter((f) => f.endsWith('.swift') && !excludedGenerated.has(f))
    .sort();

  for (const fileName of diskSwiftFiles) {
    if (!fileRefSwiftNames.has(fileName)) {
      fail(`${runnerDirRel}/${fileName} 未注册到 ${pbxRel} 的 PBXFileReference`);
    }
    if (!runnerSourceSwiftNames.has(fileName)) {
      fail(`${runnerDirRel}/${fileName} 未加入 ${pbxRel} 的 Runner PBXSourcesBuildPhase`);
    }
  }

  for (const registeredName of runnerSourceSwiftNames) {
    if (excludedGenerated.has(registeredName)) continue;
    const diskPath = path.join(runnerDirFullPath, registeredName);
    if (!fs.existsSync(diskPath)) {
      fail(`${pbxRel} 中引用的 ${runnerDirRel}/${registeredName} 在磁盘上不存在`);
    }
  }

  return diskSwiftFiles.length;
}

/** 在 macOS 宿主上直接编译并运行 MacNativeLogger.swift 验证日志脱敏 Golden 样本 */
function assertMacosSwiftLogSanitizerGolden() {
  if (process.platform !== 'darwin') {
    console.log('[check-consistency] 提示: 当前非 macOS 宿主，跳过 Swift MacNativeLogger 运行时 Golden 校验。');
    return 'skipped(non-darwin)';
  }

  const swiftCheck = spawnSync('swiftc', ['--version'], { encoding: 'utf8' });
  if (swiftCheck.status !== 0) {
    fail(`macOS 环境下 swiftc 不可用，无法执行 MacNativeLogger Golden 校验`);
  }

  const loggerSwiftPath = path.join(repoRoot, 'apps/mobile/macos/Runner/MacNativeLogger.swift');
  const casesJsonPath = path.join(repoRoot, 'packages/protocol/log-sanitizer-cases.json');
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pp-swift-sanitizer-'));
  const driverPath = path.join(tmpDir, 'main.swift');
  const binPath = path.join(tmpDir, 'sanitizer_golden_runner');

  const driverSource = `import Foundation

guard CommandLine.arguments.count >= 2 else {
  fputs("missing golden json path\\n", stderr)
  exit(2)
}

let jsonUrl = URL(fileURLWithPath: CommandLine.arguments[1])
let data = try Data(contentsOf: jsonUrl)
guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let cases = root["cases"] as? [[String: Any]] else {
  fputs("invalid golden json root\\n", stderr)
  exit(2)
}

let logger = MacNativeLogger()
for entry in cases {
  guard let name = entry["name"] as? String,
        let input = entry["input"] as? String,
        let expected = entry["expected"] as? String else {
    fputs("invalid golden case item\\n", stderr)
    exit(2)
  }
  let actual: String
  if let maxLength = entry["maxLength"] as? Int {
    actual = logger.sanitizeLogText(input, maxLength: maxLength)
  } else {
    actual = logger.sanitizeLogText(input)
  }
  if actual != expected {
    fputs("Swift MacNativeLogger Golden mismatch [\\(name)]\\nexpected: \\(expected)\\nactual:   \\(actual)\\n", stderr)
    exit(1)
  }
}
print("swift_ok:\\(cases.count)")
`;

  try {
    fs.writeFileSync(driverPath, driverSource, 'utf8');
    const compileRes = spawnSync(
      'swiftc',
      ['-swift-version', '5', loggerSwiftPath, driverPath, '-o', binPath],
      { encoding: 'utf8' },
    );
    if (compileRes.status !== 0) {
      fail(
        `Swift MacNativeLogger 编译失败:\n${compileRes.stderr || compileRes.stdout}`,
      );
    }

    const runRes = spawnSync(binPath, [casesJsonPath], { encoding: 'utf8' });
    if (runRes.status !== 0) {
      fail(
        `Swift MacNativeLogger 脱敏 Golden 校验未通过:\n${runRes.stderr || runRes.stdout}`,
      );
    }
    return `passed(${runRes.stdout.trim()})`;
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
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

// 2. 校验四份跨语言 Golden Tests 契约 JSON 结构有效
const stateCount = assertGoldenCasesValid('packages/protocol/golden-cases.json');
const bandCount = assertGoldenCasesValid('packages/protocol/band-golden-cases.json');
const mergeCount = assertGoldenCasesValid('packages/protocol/merge-golden-cases.json');
const logSanitizerCount = assertGoldenCasesValid(
  'packages/protocol/log-sanitizer-cases.json',
  (item, idx, relPath) => {
    if (!item || typeof item.name !== 'string' || !item.name.trim()) {
      fail(`${relPath} cases[${idx}] 缺少非空 name`);
    }
    if (typeof item.input !== 'string' || typeof item.expected !== 'string') {
      fail(`${relPath} cases[${idx}] (${item.name}) 缺少字符串 input / expected`);
    }
    if (
      item.maxLength !== undefined &&
      (!Number.isInteger(item.maxLength) || item.maxLength <= 0)
    ) {
      fail(`${relPath} cases[${idx}] (${item.name}) 的 maxLength 必须为正整数`);
    }
  },
);

// 3. 校验多端版本号单一真相源与 macOS Xcode Swift 源码完备性
const unifiedVersion = assertVersionSingleSourceOfTruth();
const swiftSourceCount = assertMacosPbxprojSwiftCompleteness();
const swiftSanitizerStatus = assertMacosSwiftLogSanitizerGolden();

// 4. 校验 Web 控制中心生成物与客户端源码一致，且桌面连接器自包含构建产物存在
try {
  await buildConsoleAssets({ checkOnly: true });
} catch (err) {
  fail(err instanceof Error ? err.message : String(err));
}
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

// 5. 校验 Windows Inno Setup 安装器脚本完整存在且指向真实可执行入口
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
  `[check-consistency] 通过：版本(${unifiedVersion})统一；背屏资产同步；Golden(${stateCount}/${bandCount}/${mergeCount}/log:${logSanitizerCount})；Xcode Swift(${swiftSourceCount})完备；Swift脱敏(${swiftSanitizerStatus})；桌面连接器与安装器就绪。`,
);
