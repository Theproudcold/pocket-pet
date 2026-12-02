import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import type { BridgeConfig, BridgeLogEntry, BridgeLogLevel } from './types.js';

export const LOG_LEVEL_WEIGHT: Record<BridgeLogLevel, number> = {
  debug: 10,
  info: 20,
  warn: 30,
  error: 40,
};

const SENSITIVE_FIELD_KEY_RE =
  /(token|secret|apikey|api_key|authorization|password|passwd|credential|cookie|privatekey|private_key)/i;

const DEFAULT_MAX_TEXT_LEN = 1000;
const STACK_MAX_TEXT_LEN = 4000;
const MAX_FIELD_DEPTH = 4;

/** 将环境变量或外部输入解析为合法日志级别（非法值回落到 fallback） */
export function parseBridgeLogLevel(
  raw: unknown,
  fallback: BridgeLogLevel = 'info',
): BridgeLogLevel {
  if (typeof raw !== 'string') return fallback;
  const normalized = raw.trim().toLowerCase();
  if (
    normalized === 'debug' ||
    normalized === 'info' ||
    normalized === 'warn' ||
    normalized === 'error'
  ) {
    return normalized;
  }
  return fallback;
}

/** 统一脱敏日志与伴工摘要文本，严禁携带 Bearer Token / API Key / 本机用户名 */
export function sanitizeLogText(text: string, maxLength = DEFAULT_MAX_TEXT_LEN): string {
  const sanitized = text
    .replace(/\bBearer\s+[A-Za-z0-9._~+/=-]+/gi, 'Bearer ***REDACTED***')
    .replace(/\bpp_[A-Za-z0-9_-]{6,}\b/g, 'pp_***REDACTED***')
    .replace(/\bsk-[A-Za-z0-9_-]{8,}\b/g, 'sk-***REDACTED***')
    .replace(/\bAIza[0-9A-Za-z_-]{20,}\b/g, '***REDACTED***')
    .replace(/\bghp_[A-Za-z0-9_-]{20,}\b/g, '***REDACTED***')
    .replace(/\bgsk_[A-Za-z0-9_-]{20,}\b/g, '***REDACTED***')
    .replace(/\bxox[baprs]-[A-Za-z0-9-]+\b/g, '***REDACTED***')
    .replace(/([?&](?:token|api_key|apikey|key|secret|password|auth)=)[^&\s]+/gi, '$1***REDACTED***')
    .replace(
      /("(?:bearerToken|apiKey|cloudApiKey|token|password|secret|authorization|x-api-key)"\s*:\s*")([^"]*)(")/gi,
      '$1***REDACTED***$3',
    )
    .replace(/\/Users\/[^/\s"'`]+/g, '/Users/<USER>')
    .replace(/\/home\/[^/\s"'`]+/g, '/home/<USER>')
    .replace(/([A-Za-z]:\\Users\\)[^\\\s"'`]+/g, '$1<USER>');

  if (maxLength > 0 && sanitized.length > maxLength) {
    return `${sanitized.slice(0, maxLength)}…(truncated)`;
  }
  return sanitized;
}

function sanitizeFieldValue(
  value: unknown,
  keyName: string | undefined,
  depth: number,
  seen: WeakSet<object>,
): unknown {
  if (keyName && SENSITIVE_FIELD_KEY_RE.test(keyName)) {
    return '***REDACTED***';
  }
  if (value === null || value === undefined) return value;
  if (typeof value === 'boolean' || typeof value === 'number') {
    return Number.isNaN(value) ? 'NaN' : value;
  }
  if (typeof value === 'bigint') {
    return value.toString();
  }
  if (typeof value === 'string') {
    const limit = keyName?.toLowerCase() === 'stack' ? STACK_MAX_TEXT_LEN : DEFAULT_MAX_TEXT_LEN;
    return sanitizeLogText(value, limit);
  }
  if (value instanceof Error) {
    return {
      name: sanitizeLogText(value.name || 'Error', 120),
      message: sanitizeLogText(value.message || '', DEFAULT_MAX_TEXT_LEN),
      ...(value.stack ? { stack: sanitizeLogText(value.stack, STACK_MAX_TEXT_LEN) } : {}),
    };
  }
  if (depth >= MAX_FIELD_DEPTH) {
    return '[MaxDepth]';
  }
  if (typeof value === 'object') {
    if (seen.has(value)) {
      return '[Circular]';
    }
    seen.add(value);
    if (Array.isArray(value)) {
      return value.slice(0, 20).map((item) => sanitizeFieldValue(item, undefined, depth + 1, seen));
    }
    const out: Record<string, unknown> = {};
    const entries = Object.entries(value as Record<string, unknown>).slice(0, 30);
    for (const [k, v] of entries) {
      out[k] = sanitizeFieldValue(v, k, depth + 1, seen);
    }
    return out;
  }
  return sanitizeLogText(String(value));
}

/** 递归脱敏结构化字段（含黑名单字段掩码、环引用保护、深度限制与 Error 归一化） */
export function sanitizeLogFields(
  fields?: Record<string, unknown>,
): Record<string, unknown> | undefined {
  if (!fields || typeof fields !== 'object') return undefined;
  const seen = new WeakSet<object>();
  const result = sanitizeFieldValue(fields, undefined, 0, seen);
  if (!result || typeof result !== 'object' || Array.isArray(result)) {
    return undefined;
  }
  const obj = result as Record<string, unknown>;
  return Object.keys(obj).length > 0 ? obj : undefined;
}

/** 构造轮转日志文件名（如 bridge.jsonl -> bridge.1.jsonl） */
function rotatedArchivePath(filePath: string, index: number): string {
  const ext = path.extname(filePath);
  const base = ext ? filePath.slice(0, -ext.length) : filePath;
  return `${base}.${index}${ext}`;
}

export interface RotatingJsonlLogSinkOptions {
  filePath: string;
  maxBytes?: number;
  maxFiles?: number;
}

export interface LogQueryOptions {
  limit?: number;
  minLevel?: BridgeLogLevel;
  category?: string;
  search?: string;
}

/**
 * 串行异步队列化的滚动 JSONL 日志持久化器（目录 0700、文件 0600）。
 * 任意磁盘异常均静默吸收，绝不抛出或反过来递归触发写日志。
 */
export class RotatingJsonlLogSink {
  readonly filePath: string;
  private readonly maxBytes: number;
  private readonly maxFiles: number;
  private readonly pendingLines: string[] = [];
  private inFlight: Promise<void> | null = null;
  private dirReady = false;
  private clearing = false;

  constructor(options: RotatingJsonlLogSinkOptions) {
    this.filePath = options.filePath;
    this.maxBytes = Math.max(4096, options.maxBytes ?? 2 * 1024 * 1024);
    this.maxFiles = Math.max(1, Math.min(10, options.maxFiles ?? 3));
  }

  /** 将一条日志加入异步追加队列 */
  append(entry: BridgeLogEntry): void {
    try {
      this.pendingLines.push(`${JSON.stringify(entry)}\n`);
      this.scheduleDrain();
    } catch {
      // 序列化异常绝不阻塞业务主链路
    }
  }

  /** 仅用于 uncaughtException 等进程即将退出前的同步尽力落盘 */
  appendSync(entry: BridgeLogEntry): void {
    try {
      this.ensureDirSync();
      this.rotateIfNeededSync();
      fs.appendFileSync(this.filePath, `${JSON.stringify(entry)}\n`, {
        encoding: 'utf8',
        mode: 0o600,
      });
    } catch {
      // 忽略崩溃兜底写入失败
    }
  }

  /** 等待所有待落盘日志写入磁盘 */
  async flush(): Promise<void> {
    if (this.inFlight) {
      await this.inFlight;
    }
  }

  /** 清空当前与所有轮转归档日志文件 */
  async clear(): Promise<void> {
    this.pendingLines.length = 0;
    this.clearing = true;
    try {
      await this.flush();
      const targets = [this.filePath];
      for (let i = 1; i <= this.maxFiles; i++) {
        targets.push(rotatedArchivePath(this.filePath, i));
      }
      await Promise.all(targets.map((p) => fs.promises.rm(p, { force: true }).catch(() => {})));
    } catch {
      // 清理异常静默忽略
    } finally {
      this.clearing = false;
    }
  }

  /** 逆序读取当前与轮转日志文件条目（最新在前），支持级别/分类/关键字过滤 */
  readEntries(options: LogQueryOptions = {}): BridgeLogEntry[] {
    const limit = Math.max(1, Math.min(2000, Math.round(options.limit ?? 300)));
    const minWeight = options.minLevel ? LOG_LEVEL_WEIGHT[options.minLevel] : 0;
    const categoryFilter = options.category?.trim().toLowerCase();
    const searchFilter = options.search?.trim().toLowerCase();

    const files = [this.filePath];
    for (let i = 1; i <= this.maxFiles; i++) {
      files.push(rotatedArchivePath(this.filePath, i));
    }

    const collected: BridgeLogEntry[] = [];
    for (const file of files) {
      if (collected.length >= limit) break;
      let raw: string;
      try {
        if (!fs.existsSync(file)) continue;
        raw = fs.readFileSync(file, 'utf8');
      } catch {
        continue;
      }
      const lines = raw.split('\n');
      for (let idx = lines.length - 1; idx >= 0; idx--) {
        const line = lines[idx]?.trim();
        if (!line) continue;
        let parsed: Partial<BridgeLogEntry>;
        try {
          parsed = JSON.parse(line) as Partial<BridgeLogEntry>;
        } catch {
          continue;
        }
        if (
          typeof parsed.id !== 'number' ||
          typeof parsed.timestamp !== 'number' ||
          typeof parsed.level !== 'string' ||
          typeof parsed.category !== 'string' ||
          typeof parsed.message !== 'string'
        ) {
          continue;
        }
        const level = parseBridgeLogLevel(parsed.level, 'info');
        if (minWeight > 0 && LOG_LEVEL_WEIGHT[level] < minWeight) continue;
        if (categoryFilter && parsed.category.toLowerCase() !== categoryFilter) continue;
        if (searchFilter) {
          const hay = `${parsed.category} ${parsed.message} ${
            parsed.fields ? JSON.stringify(parsed.fields) : ''
          }`.toLowerCase();
          if (!hay.includes(searchFilter)) continue;
        }
        collected.push({
          id: parsed.id,
          timestamp: parsed.timestamp,
          level,
          category: parsed.category,
          message: parsed.message,
          ...(typeof parsed.sessionId === 'string' ? { sessionId: parsed.sessionId } : {}),
          ...(typeof parsed.source === 'string' ? { source: parsed.source } : {}),
          ...(parsed.fields && typeof parsed.fields === 'object' ? { fields: parsed.fields } : {}),
        });
        if (collected.length >= limit) break;
      }
    }
    return collected;
  }

  private scheduleDrain(): void {
    if (this.inFlight || this.clearing) return;
    this.inFlight = this.drain().finally(() => {
      this.inFlight = null;
      if (this.pendingLines.length > 0 && !this.clearing) {
        this.scheduleDrain();
      }
    });
  }

  private async drain(): Promise<void> {
    while (this.pendingLines.length > 0 && !this.clearing) {
      const lines = this.pendingLines.splice(0, this.pendingLines.length);
      if (lines.length === 0) continue;
      try {
        if (!this.dirReady) {
          await fs.promises.mkdir(path.dirname(this.filePath), { recursive: true, mode: 0o700 });
          this.dirReady = true;
        }
        await this.rotateIfNeededAsync();
        let currentSize = (await fs.promises.stat(this.filePath).catch(() => null))?.size ?? 0;
        let chunk = '';
        let chunkBytes = 0;

        for (const line of lines) {
          const lineBytes = Buffer.byteLength(line, 'utf8');
          if (currentSize + chunkBytes > 0 && currentSize + chunkBytes + lineBytes > this.maxBytes) {
            if (chunkBytes > 0) {
              await fs.promises.appendFile(this.filePath, chunk, { encoding: 'utf8', mode: 0o600 });
              chunk = '';
              chunkBytes = 0;
            }
            await this.rotateArchivesAsync();
            currentSize = 0;
          }
          chunk += line;
          chunkBytes += lineBytes;
        }

        if (chunkBytes > 0) {
          await fs.promises.appendFile(this.filePath, chunk, { encoding: 'utf8', mode: 0o600 });
        }
      } catch {
        // 日志落盘异常静默吸收，防止二次递归
      }
    }
  }

  private ensureDirSync(): void {
    if (this.dirReady) return;
    fs.mkdirSync(path.dirname(this.filePath), { recursive: true, mode: 0o700 });
    this.dirReady = true;
  }

  private rotateIfNeededSync(): void {
    try {
      if (!fs.existsSync(this.filePath)) return;
      const stat = fs.statSync(this.filePath);
      if (stat.size < this.maxBytes) return;
      for (let i = this.maxFiles; i >= 1; i--) {
        const dst = rotatedArchivePath(this.filePath, i);
        const src = i === 1 ? this.filePath : rotatedArchivePath(this.filePath, i - 1);
        if (fs.existsSync(src)) {
          fs.renameSync(src, dst);
        }
      }
    } catch {
      // 忽略轮转失败
    }
  }

  private async rotateIfNeededAsync(): Promise<void> {
    try {
      const stat = await fs.promises.stat(this.filePath).catch(() => null);
      if (!stat || stat.size < this.maxBytes) return;
      await this.rotateArchivesAsync();
    } catch {
      // 忽略轮转失败
    }
  }

  private async rotateArchivesAsync(): Promise<void> {
    for (let i = this.maxFiles; i >= 1; i--) {
      const dst = rotatedArchivePath(this.filePath, i);
      const src = i === 1 ? this.filePath : rotatedArchivePath(this.filePath, i - 1);
      try {
        await fs.promises.rename(src, dst);
      } catch {
        // 源文件不存在等情形直接跳过
      }
    }
  }
}

/** 读取指定文本日志文件的最后 maxBytes 字节并按行脱敏 */
export function readSanitizedTailFile(
  filePath: string,
  maxBytes = 64 * 1024,
): string | undefined {
  try {
    if (!fs.existsSync(filePath)) return undefined;
    const stat = fs.statSync(filePath);
    if (stat.size <= 0) return undefined;
    const readSize = Math.min(stat.size, Math.max(1024, maxBytes));
    const fd = fs.openSync(filePath, 'r');
    try {
      const buf = Buffer.allocUnsafe(readSize);
      fs.readSync(fd, buf, 0, readSize, stat.size - readSize);
      const raw = buf.toString('utf8');
      const trimmed = stat.size > readSize ? raw.replace(/^[^\n]*\n/, '') : raw;
      const lines = trimmed
        .split('\n')
        .map((line) => sanitizeLogText(line, 2000))
        .filter((line) => line.length > 0);
      return lines.length > 0 ? lines.join('\n') : undefined;
    } finally {
      fs.closeSync(fd);
    }
  } catch {
    return undefined;
  }
}

export interface BridgeSupportBundle {
  schemaVersion: 1;
  generatedAt: number;
  sessionId: string;
  environment: {
    bridgeId: string;
    version: string;
    platform: string;
    arch: string;
    nodeVersion: string;
    osRelease: string;
    logLevel: BridgeLogLevel;
  };
  diagnostics: Record<string, unknown>;
  logs: BridgeLogEntry[];
  auxiliaryLogTails: {
    managed?: string;
    stdout?: string;
    stderr?: string;
    mcpStdio?: string;
  };
}

/** 递归清洗诊断对象中的所有字符串路径与潜在敏感字段 */
function sanitizeDiagnosticRecord(
  value: unknown,
  secrets: string[],
  depth = 0,
): unknown {
  if (value === null || value === undefined) return value;
  if (typeof value === 'string') {
    let out = sanitizeLogText(value, 2000);
    for (const secret of secrets) {
      if (secret && secret.length >= 4) {
        out = out.replaceAll(secret, '***REDACTED***');
      }
    }
    return out;
  }
  if (typeof value === 'number' || typeof value === 'boolean') return value;
  if (depth >= 6) return '[MaxDepth]';
  if (Array.isArray(value)) {
    return value.map((item) => sanitizeDiagnosticRecord(item, secrets, depth + 1));
  }
  if (typeof value === 'object') {
    const res: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      if (SENSITIVE_FIELD_KEY_RE.test(k)) {
        res[k] = '***REDACTED***';
      } else {
        res[k] = sanitizeDiagnosticRecord(v, secrets, depth + 1);
      }
    }
    return res;
  }
  return value;
}

/** 汇总连接器运行态诊断、持久化日志与辅助守护进程日志尾部（保证零明文密钥泄露） */
export function buildBridgeSupportBundle(options: {
  config: BridgeConfig;
  version: string;
  sessionId: string;
  logLevel: BridgeLogLevel;
  diagnostics: Record<string, unknown>;
  logs: BridgeLogEntry[];
  logDir?: string;
  generatedAt?: number;
}): BridgeSupportBundle {
  const secrets = [
    options.config.bearerToken,
    options.config.llm.apiKey ?? '',
    options.config.stt.cloudApiKey ?? '',
  ].filter((s) => s.trim().length >= 4);

  const logDir = options.logDir ?? path.join(path.dirname(options.config.configFilePath), 'logs');
  const rawTails = {
    managed: readSanitizedTailFile(path.join(logDir, 'mac-bridge-managed.log')),
    stdout: readSanitizedTailFile(path.join(logDir, 'mac-bridge.out.log')),
    stderr: readSanitizedTailFile(path.join(logDir, 'mac-bridge.err.log')),
    mcpStdio: readSanitizedTailFile(path.join(logDir, 'mcp-stdio.jsonl')),
  };

  const scrub = (raw?: string): string | undefined => {
    if (!raw) return undefined;
    let out = raw;
    for (const s of secrets) {
      out = out.replaceAll(s, '***REDACTED***');
    }
    return out;
  };

  const sanitizedDiagnostics = sanitizeDiagnosticRecord(
    options.diagnostics,
    secrets,
  ) as Record<string, unknown>;

  const sanitizedLogs = options.logs.slice(0, 300).map((entry) => {
    let msg = sanitizeLogText(entry.message);
    for (const s of secrets) {
      msg = msg.replaceAll(s, '***REDACTED***');
    }
    const sanitizedFields = entry.fields
      ? (sanitizeDiagnosticRecord(entry.fields, secrets) as Record<string, unknown>)
      : undefined;
    return {
      ...entry,
      message: msg,
      ...(sanitizedFields ? { fields: sanitizedFields } : {}),
    };
  });

  const auxiliaryLogTails: BridgeSupportBundle['auxiliaryLogTails'] = {};
  const m = scrub(rawTails.managed);
  const o = scrub(rawTails.stdout);
  const e = scrub(rawTails.stderr);
  const mcp = scrub(rawTails.mcpStdio);
  if (m) auxiliaryLogTails.managed = m;
  if (o) auxiliaryLogTails.stdout = o;
  if (e) auxiliaryLogTails.stderr = e;
  if (mcp) auxiliaryLogTails.mcpStdio = mcp;

  return {
    schemaVersion: 1,
    generatedAt: options.generatedAt ?? Date.now(),
    sessionId: options.sessionId,
    environment: {
      bridgeId: options.config.bridgeId,
      version: options.version,
      platform: process.platform,
      arch: process.arch,
      nodeVersion: process.version,
      osRelease: os.release(),
      logLevel: options.logLevel,
    },
    diagnostics: sanitizedDiagnostics,
    logs: sanitizedLogs,
    auxiliaryLogTails,
  };
}

/** 将诊断排查包渲染为便于贴入 Issue 或聊天窗口的纯文本摘要 */
export function formatBridgeSupportSummary(bundle: BridgeSupportBundle): string {
  const warnAndErrors = bundle.logs.filter((l) => l.level === 'warn' || l.level === 'error');
  const recentLines = (warnAndErrors.length > 0 ? warnAndErrors : bundle.logs).slice(0, 25);
  const header = [
    '# Pocket Pet 桌面连接器诊断摘要',
    `- 生成时间: ${new Date(bundle.generatedAt).toISOString()}`,
    `- Bridge ID: ${bundle.environment.bridgeId} (session: ${bundle.sessionId})`,
    `- 版本/环境: v${bundle.environment.version} · ${bundle.environment.platform}/${bundle.environment.arch} · Node ${bundle.environment.nodeVersion}`,
    `- 日志级别: ${bundle.environment.logLevel} · 总条目: ${bundle.logs.length} · 告警/错误: ${warnAndErrors.length}`,
    '',
    '## 运行状态',
    '```json',
    JSON.stringify(bundle.diagnostics, null, 2),
    '```',
    '',
    `## 最近${warnAndErrors.length > 0 ? '告警/错误' : '运行'}日志（最多 25 条）`,
  ];

  const logLines =
    recentLines.length === 0
      ? ['- （暂无记录）']
      : recentLines.map((item) => {
          const ts = new Date(item.timestamp).toISOString();
          const fieldsPart = item.fields ? ` ${JSON.stringify(item.fields)}` : '';
          return `- [${ts}] [${item.level.toUpperCase()}] [${item.category}] ${item.message}${fieldsPart}`;
        });

  return [...header, ...logLines, ''].join('\n');
}

/** 生成 8 位随机十六进制会话 ID */
export function createLogSessionId(): string {
  return crypto.randomBytes(4).toString('hex');
}
