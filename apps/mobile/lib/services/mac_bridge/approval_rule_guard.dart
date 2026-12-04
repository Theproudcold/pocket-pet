import '../../protocol/models.dart';
import 'mac_bridge_models.dart';

const int _kMaxCommandPrefixLen = 120;
const int _kMaxCwdPrefixLen = 300;

final RegExp _shellChainingOrInjectionPattern = RegExp(
  r'(;|&&|\|\||\||&|`|\$\(|\$\{|<|>|\r|\n)',
);

final List<RegExp> _criticalCommandPatterns = [
  RegExp(r'\brm\s+-[a-z]*r[a-z]*f\b', caseSensitive: false),
  RegExp(r'\bgit\s+push\b.*(--force|-f\b)', caseSensitive: false),
  RegExp(r'\bgit\s+reset\s+--hard\b', caseSensitive: false),
  RegExp(r'\bdrop\s+(table|database|schema)\b', caseSensitive: false),
  RegExp(r'\btruncate\s+table\b', caseSensitive: false),
  RegExp(r'\bmkfs\b|\bdd\s+if=', caseSensitive: false),
];

final List<RegExp> _highRiskCommandPatterns = [
  RegExp(r'\bgit\s+push\b', caseSensitive: false),
  RegExp(r'\b(npm|pnpm|yarn)\s+publish\b', caseSensitive: false),
  RegExp(r'\bdocker\s+(push|rm|rmi)\b', caseSensitive: false),
  RegExp(r'\bkubectl\s+(delete|apply)\b', caseSensitive: false),
  RegExp(r'\bsudo\b', caseSensitive: false),
  RegExp(r'\bchmod\s+777\b', caseSensitive: false),
];

final RegExp _sensitivePathPattern = RegExp(
  r'(\.env|credentials|id_rsa|\.git\/config)',
  caseSensitive: false,
);

const List<String> _forbiddenHighRiskPrefixKeywords = [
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

/// 折叠命令空白用于边界安全前缀匹配
String normalizeCommandPrefixForMatch(String command) =>
    command.trim().replaceAll(RegExp(r'\s+'), ' ');

/// 检测命令是否包含 shell 串联、管道、重定向或命令替换
bool hasShellChainingOrInjection(String command) =>
    _shellChainingOrInjectionPattern.hasMatch(command);

/// 检测命令是否触及高危/极高危模式或敏感凭据路径
bool isCommandHighOrCritical(String command) {
  final normalized = normalizeCommandPrefixForMatch(command);
  if (normalized.isEmpty) return false;
  if (_criticalCommandPatterns.any((re) => re.hasMatch(normalized))) return true;
  if (_highRiskCommandPatterns.any((re) => re.hasMatch(normalized))) return true;
  if (_sensitivePathPattern.hasMatch(normalized)) return true;
  return false;
}

bool _startsWithForbiddenHighRiskKeyword(String prefix) {
  final lower = normalizeCommandPrefixForMatch(prefix).toLowerCase();
  return _forbiddenHighRiskPrefixKeywords.any(
    (kw) => lower == kw || lower.startsWith('$kw ') || kw.startsWith('$lower '),
  );
}

/// 判断待决策卡片是否允许在移动端展示「批准并加白」快捷入口：
/// 仅限 low/medium 级二元审批（approval）且具安全可匹配命令，严禁 high/critical/多选/壳注入进入。
bool isDecisionEligibleForWhitelist(PendingDecision decision) {
  if (decision.kind != DecisionKind.approval) return false;
  if (decision.riskLevel != DecisionRiskLevel.low &&
      decision.riskLevel != DecisionRiskLevel.medium) {
    return false;
  }
  final cmd = decision.commandPreview?.trim() ?? '';
  if (cmd.length < 2) return false;
  if (hasShellChainingOrInjection(cmd)) return false;
  if (isCommandHighOrCritical(cmd)) return false;
  return true;
}

/// 从完整命令提取保守安全的默认前缀（例如 `pnpm test --watch` -> `pnpm test`）
String suggestCommandPrefix(String commandPreview) {
  final normalized = normalizeCommandPrefixForMatch(commandPreview);
  if (normalized.isEmpty) return '';
  final tokens = normalized.split(' ');
  String candidate;
  if (tokens.length >= 2 &&
      !tokens[1].startsWith('-') &&
      tokens[0].length + 1 + tokens[1].length <= _kMaxCommandPrefixLen) {
    candidate = '${tokens[0]} ${tokens[1]}';
  } else if (tokens[0].length >= 2) {
    candidate = tokens[0];
  } else {
    candidate = tokens.take(2).join(' ');
  }
  if (candidate.length > _kMaxCommandPrefixLen) {
    candidate = candidate.substring(0, _kMaxCommandPrefixLen).trimRight();
  }
  return candidate;
}

/// 客户端前置校验白名单规则草稿（与 mac-bridge 服务端 `validateApprovalRuleInput` 保持一致）
String? validateApprovalRuleDraft(ApprovalRuleDraft draft) {
  final risk = draft.maxRiskLevel.trim();
  if (risk != 'low' && risk != 'medium') {
    return '安全策略禁止将高危或极高危操作加入自动放行白名单。';
  }
  final normalized = normalizeCommandPrefixForMatch(draft.commandPrefix);
  if (normalized.length < 2 || normalized.length > _kMaxCommandPrefixLen) {
    return '命令前缀长度需在 2~$_kMaxCommandPrefixLen 个字符之间（例如 pnpm test）。';
  }
  if (hasShellChainingOrInjection(draft.commandPrefix) ||
      hasShellChainingOrInjection(normalized)) {
    return '命令前缀禁止包含 &&、||、;、|、&、反引号、\$() 或重定向符号。';
  }
  if (isCommandHighOrCritical(normalized) ||
      _startsWithForbiddenHighRiskKeyword(normalized)) {
    return '该命令前缀涉及高危/极高危或敏感路径操作，禁止写入自动放行白名单。';
  }
  final cwd = (draft.cwdPrefix ?? '').trim();
  if (cwd.length > _kMaxCwdPrefixLen) {
    return '工作目录前缀不能超过 $_kMaxCwdPrefixLen 个字符。';
  }
  return null;
}
