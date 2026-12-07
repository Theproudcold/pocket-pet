import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import QRCode from 'qrcode';
import type { BridgeConfig, PairingPayload, SttProviderKind } from './types.js';

/** 持久化在用户主目录下的桥接配置子集（权限 0600，绝不输出到诊断或前端源码） */
interface PersistedBridgeFile {
  bridgeId: string;
  bearerToken: string;
  port?: number;
  sttProvider?: SttProviderKind;
  silentSubtitleOnly?: boolean;
  ttsEnabled?: boolean;
  llm?: {
    baseUrl?: string;
    model?: string;
    apiKey?: string;
  };
  stt?: {
    cloudBaseUrl?: string;
    cloudModel?: string;
    cloudApiKey?: string;
    language?: string;
  };
}

/** 脱敏展示 API Key（仅保留前 3 位与后 4 位，绝不回传明文密钥） */
export function maskApiKey(raw: string | undefined): string | undefined {
  const trimmed = raw?.trim();
  if (!trimmed) return undefined;
  if (trimmed.length <= 8) return '***';
  return `${trimmed.slice(0, 3)}***${trimmed.slice(-4)}`;
}

/** 判断 URL 是否指向本机回环服务（用于允许本机 Ollama / LM Studio 免 API Key 直连） */
export function isLoopbackBaseUrl(rawUrl: string | undefined): boolean {
  if (!rawUrl) return false;
  try {
    const parsed = new URL(rawUrl.trim());
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return false;
    const host = parsed.hostname.replace(/^\[|\]$/g, '').toLowerCase();
    return host === '127.0.0.1' || host === 'localhost' || host === '::1';
  } catch {
    return false;
  }
}

/** 判断当前 LLM 配置是否就绪（已配 API Key，或明确指向本机回环模型服务如 Ollama） */
export function isLlmConfigReady(llm: { baseUrl: string; apiKey?: string }): boolean {
  return Boolean(llm.apiKey?.trim()) || isLoopbackBaseUrl(llm.baseUrl);
}

/** 判断当前云端/自定义 STT 配置是否就绪（已配 API Key，或明确指向本机回环 Whisper/ASR 服务） */
export function isCloudSttConfigReady(stt: { cloudBaseUrl: string; cloudApiKey?: string }): boolean {
  return Boolean(stt.cloudApiKey?.trim()) || isLoopbackBaseUrl(stt.cloudBaseUrl);
}

/** 判断来源 IP 是否为严格本机回环（供本机控制台自动会话安全守卫使用） */
export function isLoopbackIp(rawIp: string | undefined): boolean {
  if (!rawIp) return false;
  const ip = rawIp.replace(/^::ffff:/, '').trim().toLowerCase();
  return ip === '127.0.0.1' || ip === '::1' || ip === 'localhost' || ip.startsWith('127.');
}

/** 判断 IPv4 是否属于局域网私网、回环或 Tailscale CGNAT (100.64.0.0/10) */
export function isPrivateOrLoopbackIp(rawIp: string): boolean {
  const ip = rawIp.replace(/^::ffff:/, '').trim();
  if (ip === '::1' || ip === 'localhost' || ip.startsWith('127.')) return true;
  if (ip.startsWith('fc') || ip.startsWith('fd') || ip.startsWith('fe80:')) return true;

  const parts = ip.split('.').map((n) => Number.parseInt(n, 10));
  if (parts.length !== 4 || parts.some((n) => Number.isNaN(n) || n < 0 || n > 255)) {
    return false;
  }
  const [a, b] = parts as [number, number, number, number];
  if (a === 10) return true;
  if (a === 172 && b >= 16 && b <= 31) return true;
  if (a === 192 && b === 168) return true;
  // Tailscale 默认地址段 100.64.0.0/10
  if (a === 100 && b >= 64 && b <= 127) return true;
  return false;
}

/** 判断 IPv4 是否为 Tailscale CGNAT 网段 */
export function isTailscaleIp(ip: string): boolean {
  const parts = ip.split('.').map((n) => Number.parseInt(n, 10));
  if (parts.length !== 4 || parts.some((n) => Number.isNaN(n))) return false;
  const [a, b] = parts as [number, number, number, number];
  return a === 100 && b >= 64 && b <= 127;
}

/** 探测本机可用的局域网私网地址与 Tailscale 地址 */
export function detectPrivateAddresses(): { lanIp: string; tailscaleIp?: string } {
  const interfaces = os.networkInterfaces();
  let lanIp: string | undefined;
  let tailscaleIp: string | undefined;

  for (const addrs of Object.values(interfaces)) {
    if (!addrs) continue;
    for (const addr of addrs) {
      if (addr.family !== 'IPv4' || addr.internal) continue;
      if (isTailscaleIp(addr.address)) {
        if (!tailscaleIp) {
          tailscaleIp = addr.address;
        }
        continue;
      }
      if (!lanIp && isPrivateOrLoopbackIp(addr.address)) {
        lanIp = addr.address;
      }
    }
  }

  return {
    lanIp: lanIp ?? '127.0.0.1',
    tailscaleIp,
  };
}

/** 统一解析布尔环境变量（支持 true/1 与 false/0，未设置时返回 undefined 以回落磁盘值） */
function parseEnvBoolean(raw: string | undefined): boolean | undefined {
  if (raw === undefined) return undefined;
  const normalized = raw.trim().toLowerCase();
  if (normalized === 'true' || normalized === '1') return true;
  if (normalized === 'false' || normalized === '0') return false;
  return undefined;
}

/** 统一解析 STT Provider 环境变量（显式传 cloud 或 mlx_whisper 均可覆盖磁盘持久化值） */
function parseEnvSttProvider(raw: string | undefined): SttProviderKind | undefined {
  if (raw === 'cloud' || raw === 'mlx_whisper') return raw;
  return undefined;
}

/** 从磁盘配置读取最新 Bearer Token（供长寿命本地进程如 MCP stdio 在 Token 轮换后热刷新） */
export function readPersistedBearerToken(configFilePath: string): string | undefined {
  if (!fs.existsSync(configFilePath)) return undefined;
  try {
    const raw = fs.readFileSync(configFilePath, 'utf8');
    const parsed = JSON.parse(raw) as Partial<PersistedBridgeFile>;
    return typeof parsed.bearerToken === 'string' && parsed.bearerToken.length > 0
      ? parsed.bearerToken
      : undefined;
  } catch {
    return undefined;
  }
}

/** 生成高强度随机 Bearer Token（绝不硬编码） */
export function generateBearerToken(): string {
  return `pp_${crypto.randomBytes(24).toString('base64url')}`;
}

/** 默认配置文件路径 */
export function getDefaultConfigPath(): string {
  return path.join(os.homedir(), '.pocket-pet', 'bridge-config.json');
}

/** 按常见主流厂商环境变量做零配置兜底（仅在用户未显式配置 POCKET_PET_LLM_* / OPENAI_API_KEY / 磁盘密钥时生效） */
function resolveAutoEnvLlmFallback(env: NodeJS.ProcessEnv): {
  baseUrl?: string;
  apiKey?: string;
  model?: string;
} {
  if (env.DEEPSEEK_API_KEY?.trim()) {
    return {
      baseUrl: 'https://api.deepseek.com/v1',
      apiKey: env.DEEPSEEK_API_KEY.trim(),
      model: 'deepseek-chat',
    };
  }
  if (env.DASHSCOPE_API_KEY?.trim()) {
    return {
      baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
      apiKey: env.DASHSCOPE_API_KEY.trim(),
      model: 'qwen-plus',
    };
  }
  if (env.MOONSHOT_API_KEY?.trim()) {
    return {
      baseUrl: 'https://api.moonshot.cn/v1',
      apiKey: env.MOONSHOT_API_KEY.trim(),
      model: 'moonshot-v1-8k',
    };
  }
  if (env.OPENROUTER_API_KEY?.trim()) {
    return {
      baseUrl: 'https://openrouter.ai/api/v1',
      apiKey: env.OPENROUTER_API_KEY.trim(),
      model: 'openai/gpt-4o-mini',
    };
  }
  return {};
}

/** 读取或初始化本地桥接配置（首次启动自动落盘生成随机 Bearer Token） */
export function loadOrCreateBridgeConfig(
  overrides: Partial<{
    host: string;
    port: number;
    bearerToken: string;
    configFilePath: string;
    allowNonPrivateRemote: boolean;
    persistToDisk: boolean;
    sttProvider: SttProviderKind;
    silentSubtitleOnly: boolean;
    ttsEnabled: boolean;
    llmBaseUrl: string;
    llmApiKey: string;
    llmModel: string;
    sttCloudBaseUrl: string;
    sttCloudApiKey: string;
    sttCloudModel: string;
    sttLanguage: string;
    mlxCommand: string;
    mlxModel: string;
  }> = {},
): BridgeConfig {
  const env = process.env;
  const configFilePath =
    overrides.configFilePath ?? env.POCKET_PET_BRIDGE_CONFIG ?? getDefaultConfigPath();
  const persistToDisk = overrides.persistToDisk ?? true;

  let persisted: Partial<PersistedBridgeFile> = {};
  if (persistToDisk && fs.existsSync(configFilePath)) {
    try {
      const raw = fs.readFileSync(configFilePath, 'utf8');
      persisted = JSON.parse(raw) as Partial<PersistedBridgeFile>;
    } catch {
      persisted = {};
    }
  }

  const bridgeId =
    persisted.bridgeId ?? `mac-${crypto.randomBytes(4).toString('hex')}`;
  const bearerToken =
    overrides.bearerToken ??
    env.POCKET_PET_BRIDGE_TOKEN ??
    persisted.bearerToken ??
    generateBearerToken();

  const port =
    overrides.port ??
    (env.POCKET_PET_BRIDGE_PORT ? Number.parseInt(env.POCKET_PET_BRIDGE_PORT, 10) : undefined) ??
    persisted.port ??
    18765;

  const host = overrides.host ?? env.POCKET_PET_BRIDGE_HOST ?? '0.0.0.0';

  const sttProvider: SttProviderKind =
    overrides.sttProvider ??
    parseEnvSttProvider(env.POCKET_PET_STT_PROVIDER) ??
    persisted.sttProvider ??
    'cloud';

  const silentSubtitleOnly =
    overrides.silentSubtitleOnly ??
    parseEnvBoolean(env.POCKET_PET_SILENT_SUBTITLE) ??
    persisted.silentSubtitleOnly ??
    true;

  const ttsEnabled =
    overrides.ttsEnabled ??
    parseEnvBoolean(env.POCKET_PET_TTS_ENABLED) ??
    persisted.ttsEnabled ??
    false;

  if (persistToDisk && (!persisted.bearerToken || !persisted.bridgeId)) {
    persistBridgeFile(configFilePath, {
      bridgeId,
      bearerToken,
      port,
      sttProvider,
      silentSubtitleOnly,
      ttsEnabled,
    });
  }

  const hasExplicitLlmCredentials = Boolean(
    overrides.llmApiKey?.trim() ||
      env.POCKET_PET_LLM_API_KEY?.trim() ||
      env.OPENAI_API_KEY?.trim() ||
      persisted.llm?.apiKey?.trim() ||
      isLoopbackBaseUrl(overrides.llmBaseUrl ?? env.POCKET_PET_LLM_BASE_URL ?? persisted.llm?.baseUrl),
  );
  const autoEnvLlm = hasExplicitLlmCredentials ? {} : resolveAutoEnvLlmFallback(env);

  const llmCloudBaseUrl = (
    overrides.llmBaseUrl ??
    env.POCKET_PET_LLM_BASE_URL ??
    env.OPENAI_BASE_URL ??
    persisted.llm?.baseUrl ??
    autoEnvLlm.baseUrl ??
    'https://api.openai.com/v1'
  ).replace(/\/+$/, '');
  const sttCloudBaseUrl = (
    overrides.sttCloudBaseUrl ??
    env.POCKET_PET_STT_BASE_URL ??
    persisted.stt?.cloudBaseUrl ??
    env.OPENAI_BASE_URL ??
    'https://api.openai.com/v1'
  ).replace(/\/+$/, '');
  const llmMatchesSttEndpoint = llmCloudBaseUrl === sttCloudBaseUrl;
  const sttUsesOpenAiEnvFallback =
    !persisted.stt?.cloudBaseUrl &&
    !env.POCKET_PET_STT_BASE_URL &&
    !overrides.sttCloudBaseUrl &&
    (sttCloudBaseUrl === 'https://api.openai.com/v1' ||
      (Boolean(env.OPENAI_BASE_URL) && sttCloudBaseUrl === env.OPENAI_BASE_URL!.replace(/\/+$/, '')));
  const sttCloudApiKey =
    overrides.sttCloudApiKey ??
    env.POCKET_PET_STT_API_KEY ??
    persisted.stt?.cloudApiKey ??
    (sttUsesOpenAiEnvFallback ? (env.POCKET_PET_LLM_API_KEY ?? env.OPENAI_API_KEY) : undefined) ??
    (llmMatchesSttEndpoint ? persisted.llm?.apiKey : undefined);

  return {
    bridgeId,
    host,
    port,
    bearerToken,
    allowNonPrivateRemote:
      overrides.allowNonPrivateRemote ?? env.POCKET_PET_ALLOW_PUBLIC === 'true',
    configFilePath,
    defaultDecisionTtlMs: 10 * 60 * 1000,
    voice: {
      silentSubtitleOnly,
      ttsEnabled,
      ttsVoice: env.POCKET_PET_TTS_VOICE ?? 'Tingting',
      preferredRoute: 'mac_mic',
    },
    llm: {
      baseUrl: (
        overrides.llmBaseUrl ??
        env.POCKET_PET_LLM_BASE_URL ??
        env.OPENAI_BASE_URL ??
        persisted.llm?.baseUrl ??
        autoEnvLlm.baseUrl ??
        'https://api.openai.com/v1'
      ).replace(/\/+$/, ''),
      apiKey:
        overrides.llmApiKey ??
        env.POCKET_PET_LLM_API_KEY ??
        env.OPENAI_API_KEY ??
        persisted.llm?.apiKey ??
        autoEnvLlm.apiKey,
      model:
        overrides.llmModel ??
        env.POCKET_PET_LLM_MODEL ??
        persisted.llm?.model ??
        autoEnvLlm.model ??
        'gpt-4o-mini',
      timeoutMs: 15_000,
    },
    stt: {
      provider: sttProvider,
      cloudBaseUrl: sttCloudBaseUrl,
      cloudApiKey: sttCloudApiKey,
      cloudModel:
        overrides.sttCloudModel ?? env.POCKET_PET_STT_MODEL ?? persisted.stt?.cloudModel ?? 'whisper-1',
      mlxCommand: overrides.mlxCommand ?? env.POCKET_PET_MLX_WHISPER_CMD ?? 'mlx_whisper',
      mlxModel: overrides.mlxModel ?? env.POCKET_PET_MLX_WHISPER_MODEL ?? 'mlx-community/whisper-large-v3-turbo',
      language: overrides.sttLanguage ?? env.POCKET_PET_STT_LANGUAGE ?? persisted.stt?.language ?? 'zh',
      timeoutMs: 30_000,
    },
  };
}

/** 将桥接器配置安全写入本地文件（权限 0600，仅当前用户可读） */
export function persistBridgeFile(filePath: string, data: PersistedBridgeFile): void {
  const dir = path.dirname(filePath);
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  fs.writeFileSync(filePath, `${JSON.stringify(data, null, 2)}\n`, {
    encoding: 'utf8',
    mode: 0o600,
  });
}

/** 从运行时 BridgeConfig 提取可持久化子集并写入本地文件（权限 0600） */
export function savePersistedBridgeConfig(config: BridgeConfig): void {
  persistBridgeFile(config.configFilePath, {
    bridgeId: config.bridgeId,
    bearerToken: config.bearerToken,
    port: config.port,
    sttProvider: config.stt.provider,
    silentSubtitleOnly: config.voice.silentSubtitleOnly,
    ttsEnabled: config.voice.ttsEnabled,
    llm: {
      baseUrl: config.llm.baseUrl,
      model: config.llm.model,
      ...(config.llm.apiKey?.trim() ? { apiKey: config.llm.apiKey.trim() } : {}),
    },
    stt: {
      cloudBaseUrl: config.stt.cloudBaseUrl,
      cloudModel: config.stt.cloudModel,
      language: config.stt.language,
      ...(config.stt.cloudApiKey?.trim() ? { cloudApiKey: config.stt.cloudApiKey.trim() } : {}),
    },
  });
}

/** 轮换随机 Bearer Token 并按需持久化到本地配置文件 */
export function rotateBridgeBearerToken(
  config: BridgeConfig,
  options: { persistToDisk?: boolean } = {},
): string {
  const nextToken = generateBearerToken();
  config.bearerToken = nextToken;
  if (options.persistToDisk ?? true) {
    savePersistedBridgeConfig(config);
  }
  return nextToken;
}

/** 构造配对负载与标准 pocketpet://pair 深度链接 */
export function buildPairingInfo(
  config: BridgeConfig,
  actualPort?: number,
): { payload: PairingPayload; pairingUri: string } {
  const port = actualPort ?? config.port;
  const { lanIp, tailscaleIp } = detectPrivateAddresses();
  const lanHost = config.host === '127.0.0.1' ? '127.0.0.1' : lanIp;
  const lanUrl = `http://${lanHost}:${port}`;
  const tailscaleUrl =
    config.host === '127.0.0.1' || !tailscaleIp ? undefined : `http://${tailscaleIp}:${port}`;

  const payload: PairingPayload = {
    schemaVersion: 1,
    bridgeId: config.bridgeId,
    lanUrl,
    ...(tailscaleUrl ? { tailscaleUrl } : {}),
    wsPath: '/ws',
    token: config.bearerToken,
    createdAt: Date.now(),
  };

  const params = new URLSearchParams({
    bridgeId: payload.bridgeId,
    url: payload.lanUrl,
    token: payload.token,
  });
  if (payload.tailscaleUrl) {
    params.set('tailscaleUrl', payload.tailscaleUrl);
  }
  const pairingUri = `pocketpet://pair?${params.toString()}`;
  return { payload, pairingUri };
}

/** 生成用于终端打印的紧凑二维码字符串 */
export async function renderPairingQrTerminal(pairingUri: string): Promise<string> {
  return QRCode.toString(pairingUri, {
    type: 'terminal',
    small: true,
  });
}

/** 生成方向 A 配色的清晰矢量 SVG 配对二维码（供连接器 Web 控制台与桌面端展示） */
export async function renderPairingQrSvg(pairingUri: string): Promise<string> {
  return QRCode.toString(pairingUri, {
    type: 'svg',
    margin: 2,
    width: 220,
    color: {
      dark: '#1C1B1A',
      light: '#FFFFFF',
    },
  });
}

/** 轻量二维码模块矩阵（供 Flutter 桌面端零第三方依赖直接 CustomPaint 渲染配对二维码） */
export interface PairingQrMatrix {
  size: number;
  rows: string[];
}

export function renderPairingQrMatrix(pairingUri: string): PairingQrMatrix {
  const qr = QRCode.create(pairingUri, { errorCorrectionLevel: 'M' });
  const size = qr.modules.size;
  const rows: string[] = [];
  for (let y = 0; y < size; y++) {
    let line = '';
    for (let x = 0; x < size; x++) {
      line += qr.modules.get(x, y) ? '1' : '0';
    }
    rows.push(line);
  }
  return { size, rows };
}
