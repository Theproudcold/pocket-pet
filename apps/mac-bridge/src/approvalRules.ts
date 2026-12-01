import type { DecisionKind, DecisionRiskLevel } from '@pocket-pet/protocol';
import type {
  ApprovalWhitelistRule,
  AutoApproveRiskCeiling,
  CreateApprovalRuleInput,
  UpdateApprovalRuleInput,
} from './types.js';

/** 极高危不可逆命令行正则（与 Claude Code Hook 风险判定共享单一真相源） */
export const CRITICAL_COMMAND_PATTERNS: RegExp[] = [
  /\brm\s+-[a-z]*r[a-z]*f\b/i,
  /\bgit\s+push\b.*(--force|-f\b)/i,
  /\bgit\s+reset\s+--hard\b/i,
  /\bdrop\s+(table|database|schema)\b/i,
  /\btruncate\s+table\b/i,
  /\bmkfs\b|\bdd\s+if=/i,
];

/** 高危提权、发布或远端写入命令行正则 */
export const HIGH_RISK_COMMAND_PATTERNS: RegExp[] = [
  /\bgit\s+push\b/i,
  /\b(npm|pnpm|yarn)\s+publish\b/i,
  /\bdocker\s+(push|rm|rmi)\b/i,
  /\bkubectl\s+(delete|apply)\b/i,
  /\bsudo\b/i,
  /\bchmod\s+777\b/i,
];

/** 敏感凭据与仓库配置文件路径匹配 */
export const SENSITIVE_PATH_PATTERN = /(\.env|credentials|id_rsa|\.git\/config)/i;

const SHELL_CHAINING_OR_INJECTION_PATTERN = /(;|&&|\|\||\||&|`|\$\(|\$\{|<|>|\r|\n)/;
const HIGH_RISK_PREFIX_KEYWORDS = [
  'sudo',
  'su',
  'rm',
  'rmdir',
  'mkfs',
  'dd',
  'git push',
  'git reset --hard',
  'npm publish',
  'pnpm publish',
  'yarn publish',
  'docker push',
  'docker rm',
  'docker rmi',
  'kubectl delete',
  'kubectl apply',
  'chmod 777',
  'drop ',
  'truncate ',
];

const MAX_COMMAND_PREFIX_LEN = 120;
const MAX_CWD_PREFIX_LEN = 300;
const MAX_SOURCE_LEN = 64;
const MAX_LABEL_LEN = 48;

/** 折叠命令连续空白用于边界安全前缀匹配 */
export function normalizeCommandForMatch(command: string): string {
  return command.trim().replace(/\s+/g, ' ');
}

/** 规范化目录路径分隔符与尾随斜杠 */
export function normalizeCwdForMatch(cwd: string): string {
  const unified = cwd.trim().replaceAll('\\', '/');
  if (unified === '/' || /^[A-Za-z]:\/$/.test(unified)) {
    return unified;
  }
  return unified.replace(/\/+$/, '');
}

/** 检测命令是否包含 shell 串联、管道、重定向或命令替换（一律禁止自动放行） */
export function hasShellChainingOrInjection(command: string): boolean {
  return SHELL_CHAINING_OR_INJECTION_PATTERN.test(command);
}

/** 检测命令是否触及高危/极高危命令模式或敏感路径 */
export function isCommandHighOrCritical(command: string): boolean {
  const normalized = normalizeCommandForMatch(command);
  if (!normalized) return false;
  if (CRITICAL_COMMAND_PATTERNS.some((re) => re.test(normalized))) return true;
  if (HIGH_RISK_COMMAND_PATTERNS.some((re) => re.test(normalized))) return true;
  if (SENSITIVE_PATH_PATTERN.test(normalized)) return true;
  return false;
}

/** 判断前缀关键字本身是否属于受禁高危前缀 */
function startsWithForbiddenHighRiskKeyword(prefix: string): boolean {
  const lower = normalizeCommandForMatch(prefix).toLowerCase();
  return HIGH_RISK_PREFIX_KEYWORDS.some(
    (kw) => lower === kw || lower.startsWith(`${kw} `) || kw.startsWith(`${lower} `),
  );
}

/** 硬编码允许进入白名单的风险等级判定：high 与 critical 永远返回 false */
export function isRiskEligibleForAutoApprove(riskLevel: DecisionRiskLevel): riskLevel is AutoApproveRiskCeiling {
  return riskLevel === 'low' || riskLevel === 'medium';
}

export interface ValidatedApprovalRuleFields {
  label: string;
  enabled: boolean;
  maxRiskLevel: AutoApproveRiskCeiling;
  source?: string;
  cwdPrefix?: string;
  commandPrefix: string;
}

/** 校验并规范化白名单规则输入，硬件级拦截高危/极高危与壳注入前缀 */
export function validateApprovalRuleInput(
  input: CreateApprovalRuleInput | UpdateApprovalRuleInput,
  fallback?: ApprovalWhitelistRule,
): { ok: true; value: ValidatedApprovalRuleFields } | { ok: false; message: string } {
  const rawRisk = input.maxRiskLevel !== undefined ? String(input.maxRiskLevel).trim() : (fallback?.maxRiskLevel ?? 'medium');
  if (rawRisk !== 'low' && rawRisk !== 'medium') {
    return {
      ok: false,
      message: '安全策略硬编码禁止将高危（high）或极高危（critical）操作加入自动放行白名单。',
    };
  }
  const maxRiskLevel: AutoApproveRiskCeiling = rawRisk;

  const rawCommand =
    input.commandPrefix !== undefined ? input.commandPrefix : (fallback?.commandPrefix ?? '');
  const commandPrefix = normalizeCommandForMatch(rawCommand);
  if (commandPrefix.length < 2 || commandPrefix.length > MAX_COMMAND_PREFIX_LEN) {
    return {
      ok: false,
      message: `命令前缀长度需在 2~${MAX_COMMAND_PREFIX_LEN} 个字符之间（例如 pnpm test）。`,
    };
  }
  if (hasShellChainingOrInjection(rawCommand) || hasShellChainingOrInjection(commandPrefix)) {
    return {
      ok: false,
      message: '命令前缀禁止包含 &&、||、;、|、&、反引号、$() 或重定向符号。',
    };
  }
  if (isCommandHighOrCritical(commandPrefix) || startsWithForbiddenHighRiskKeyword(commandPrefix)) {
    return {
      ok: false,
      message: '该命令前缀涉及高危/极高危或敏感路径操作，禁止写入自动放行白名单。',
    };
  }

  const rawSource = input.source !== undefined ? input.source : fallback?.source;
  const sourceTrimmed = typeof rawSource === 'string' ? rawSource.trim().slice(0, MAX_SOURCE_LEN) : '';
  const source = sourceTrimmed || undefined;

  const rawCwd = input.cwdPrefix !== undefined ? input.cwdPrefix : fallback?.cwdPrefix;
  const cwdTrimmed = typeof rawCwd === 'string' ? normalizeCwdForMatch(rawCwd) : '';
  if (cwdTrimmed.length > MAX_CWD_PREFIX_LEN) {
    return {
      ok: false,
      message: `工作目录前缀不能超过 ${MAX_CWD_PREFIX_LEN} 个字符。`,
    };
  }
  const cwdPrefix = cwdTrimmed || undefined;

  const rawLabel = input.label !== undefined ? input.label : fallback?.label;
  const labelTrimmed = typeof rawLabel === 'string' ? rawLabel.trim().slice(0, MAX_LABEL_LEN) : '';
  const label = labelTrimmed || `放行 ${commandPrefix}`.slice(0, MAX_LABEL_LEN);

  const enabled = typeof input.enabled === 'boolean' ? input.enabled : (fallback?.enabled ?? true);

  return {
    ok: true,
    value: {
      label,
      enabled,
      maxRiskLevel,
      ...(source ? { source } : {}),
      ...(cwdPrefix ? { cwdPrefix } : {}),
      commandPrefix,
    },
  };
}

function matchesCwdPrefix(
  cwd: string | undefined,
  cwdPrefix: string,
  platform: NodeJS.Platform,
): boolean {
  if (!cwd) return false;
  let normCwd = normalizeCwdForMatch(cwd);
  let normPrefix = normalizeCwdForMatch(cwdPrefix);
  if (!normCwd || !normPrefix) return false;
  if (platform === 'win32') {
    normCwd = normCwd.toLowerCase();
    normPrefix = normPrefix.toLowerCase();
  }
  if (normCwd === normPrefix) return true;
  const boundaryPrefix = normPrefix.endsWith('/') ? normPrefix : `${normPrefix}/`;
  return normCwd.startsWith(boundaryPrefix);
}

function matchesCommandPrefix(command: string, commandPrefix: string): boolean {
  const normCmd = normalizeCommandForMatch(command);
  const normPrefix = normalizeCommandForMatch(commandPrefix);
  if (!normCmd || !normPrefix) return false;
  return normCmd === normPrefix || normCmd.startsWith(`${normPrefix} `);
}

/**
 * 评估待审批动作是否命中低/中危自动放行白名单：
 * 1. 多选决策（choice）与 high / critical 风险永不放行；
 * 2. 含 shell 链式/注入元字符或触及高危/敏感路径正则的命令永不放行（防风险等级伪造绕过）；
 * 3. 依次校验规则启用态、风险上限、来源（可选）、目录前缀（可选）与命令词边界前缀。
 */
export function evaluateApprovalRules(
  rules: readonly ApprovalWhitelistRule[],
  candidate: {
    source: string;
    kind: DecisionKind;
    riskLevel: DecisionRiskLevel;
    commandPreview?: string;
    cwd?: string;
  },
  platform: NodeJS.Platform = process.platform,
): ApprovalWhitelistRule | null {
  if (candidate.kind !== 'approval') return null;
  if (!isRiskEligibleForAutoApprove(candidate.riskLevel)) return null;

  const rawCommand = candidate.commandPreview?.trim();
  if (!rawCommand) return null;
  if (hasShellChainingOrInjection(rawCommand)) return null;
  if (isCommandHighOrCritical(rawCommand)) return null;

  for (const rule of rules) {
    if (!rule.enabled) continue;
    if (rule.maxRiskLevel !== 'low' && rule.maxRiskLevel !== 'medium') continue;
    if (candidate.riskLevel === 'medium' && rule.maxRiskLevel === 'low') continue;

    if (rule.source && rule.source.toLowerCase() !== candidate.source.trim().toLowerCase()) {
      continue;
    }
    if (rule.cwdPrefix && !matchesCwdPrefix(candidate.cwd, rule.cwdPrefix, platform)) {
      continue;
    }
    if (matchesCommandPrefix(rawCommand, rule.commandPrefix)) {
      return rule;
    }
  }

  return null;
}
