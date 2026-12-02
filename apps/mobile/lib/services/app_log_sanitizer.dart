/// 统一脱敏日志文本与结构化字段（与 `apps/mac-bridge/src/logger.ts` 保持同一组规则）。
class AppLogSanitizer {
  AppLogSanitizer._();

  static const int defaultMaxTextLength = 1000;
  static const int stackMaxTextLength = 4000;
  static const int _maxFieldDepth = 4;

  static final RegExp _bearerRe = RegExp(
    r'\bBearer\s+[A-Za-z0-9._~+/=-]+',
    caseSensitive: false,
  );
  static final RegExp _ppTokenRe = RegExp(r'\bpp_[A-Za-z0-9_-]{6,}\b');
  static final RegExp _skKeyRe = RegExp(r'\bsk-[A-Za-z0-9_-]{8,}\b');
  static final RegExp _aizaKeyRe = RegExp(r'\bAIza[0-9A-Za-z_-]{20,}\b');
  static final RegExp _ghpKeyRe = RegExp(r'\bghp_[A-Za-z0-9_-]{20,}\b');
  static final RegExp _gskKeyRe = RegExp(r'\bgsk_[A-Za-z0-9_-]{20,}\b');
  static final RegExp _slackKeyRe = RegExp(r'\bxox[baprs]-[A-Za-z0-9-]+\b');
  static final RegExp _querySecretRe = RegExp(
    r'([?&](?:token|api_key|apikey|key|secret|password|auth)=)[^&\s]+',
    caseSensitive: false,
  );
  static final RegExp _jsonSecretRe = RegExp(
    r'("(?:bearerToken|apiKey|cloudApiKey|token|password|secret|authorization|x-api-key)"\s*:\s*")([^"]*)(")',
    caseSensitive: false,
  );
  static final RegExp _macUserPathRe = RegExp(r'''/Users/[^/\s"'`]+''');
  static final RegExp _linuxUserPathRe = RegExp(r'''/home/[^/\s"'`]+''');
  static final RegExp _winUserPathRe = RegExp(
    r'''([A-Za-z]:\\Users\\)[^\\\s"'`]+''',
  );
  static final RegExp _sensitiveKeyRe = RegExp(
    r'(token|secret|apikey|api_key|authorization|password|passwd|credential|cookie|privatekey|private_key)',
    caseSensitive: false,
  );

  /// 脱敏单段日志正文或异常消息，剥离常见凭据、Query/JSON 密钥及操作系统用户名路径
  static String sanitizeText(
    String input, {
    int maxLength = defaultMaxTextLength,
  }) {
    var out = input
        .replaceAll(_bearerRe, 'Bearer ***REDACTED***')
        .replaceAll(_ppTokenRe, 'pp_***REDACTED***')
        .replaceAll(_skKeyRe, 'sk-***REDACTED***')
        .replaceAll(_aizaKeyRe, '***REDACTED***')
        .replaceAll(_ghpKeyRe, '***REDACTED***')
        .replaceAll(_gskKeyRe, '***REDACTED***')
        .replaceAll(_slackKeyRe, '***REDACTED***')
        .replaceAllMapped(_querySecretRe, (m) => '${m[1]}***REDACTED***')
        .replaceAllMapped(
          _jsonSecretRe,
          (m) => '${m[1]}***REDACTED***${m[3]}',
        )
        .replaceAll(_macUserPathRe, '/Users/<USER>')
        .replaceAll(_linuxUserPathRe, '/home/<USER>')
        .replaceAllMapped(_winUserPathRe, (m) => '${m[1]}<USER>');

    if (maxLength > 0 && out.length > maxLength) {
      out = '${out.substring(0, maxLength)}…(truncated)';
    }
    return out;
  }

  /// 对给定已知敏感值列表做额外明文擦除（用于诊断包导出兜底）
  static String scrubKnownSecrets(String input, Iterable<String> secrets) {
    var out = input;
    for (final secret in secrets) {
      final trimmed = secret.trim();
      if (trimmed.length >= 4) {
        out = out.replaceAll(trimmed, '***REDACTED***');
      }
    }
    return out;
  }

  /// 递归脱敏结构化日志附加字段（含黑名单字段、环引用保护与最大深度限制）
  static Map<String, Object?>? sanitizeFields(Map<String, Object?>? fields) {
    if (fields == null || fields.isEmpty) return null;
    final seen = Set<Object>.identity();
    final sanitized = _sanitizeValue(fields, null, 0, seen);
    if (sanitized is Map<String, Object?> && sanitized.isNotEmpty) {
      return sanitized;
    }
    return null;
  }

  static Object? _sanitizeValue(
    Object? value,
    String? keyName,
    int depth,
    Set<Object> seen,
  ) {
    if (keyName != null && _sensitiveKeyRe.hasMatch(keyName)) {
      return '***REDACTED***';
    }
    if (value == null || value is bool) return value;
    if (value is num) {
      return value.isNaN ? 'NaN' : value;
    }
    if (value is String) {
      final limit = keyName?.toLowerCase() == 'stack'
          ? stackMaxTextLength
          : defaultMaxTextLength;
      return sanitizeText(value, maxLength: limit);
    }
    if (value is Error || value is Exception || value is StackTrace) {
      final limit = value is StackTrace
          ? stackMaxTextLength
          : defaultMaxTextLength;
      return sanitizeText(value.toString(), maxLength: limit);
    }
    if (depth >= _maxFieldDepth) {
      return '[MaxDepth]';
    }
    if (value is List) {
      if (!seen.add(value)) return '[Circular]';
      try {
        return value
            .take(20)
            .map((item) => _sanitizeValue(item, null, depth + 1, seen))
            .toList(growable: false);
      } finally {
        seen.remove(value);
      }
    }
    if (value is Map) {
      if (!seen.add(value)) return '[Circular]';
      try {
        final out = <String, Object?>{};
        var count = 0;
        for (final entry in value.entries) {
          if (count >= 30) break;
          final k = entry.key.toString();
          out[k] = _sanitizeValue(entry.value, k, depth + 1, seen);
          count++;
        }
        return out;
      } finally {
        seen.remove(value);
      }
    }
    return sanitizeText(value.toString());
  }
}
