import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import QRCode from 'qrcode';
import type { BridgeConfig, PairingPayload, SttProviderKind } from './types.js';

/** 持久化在用户主目录下的桥接配置子集（不含临时运行参数） */
interface PersistedBridgeFile {
  bridgeId: string;
  bearerToken: string;
  port?: number;
  sttProvider?: SttProviderKind;
  silentSubtitleOnly?: boolean;
  ttsEnabled?: boolean;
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
        'https://api.openai.com/v1'
      ).replace(/\/$/, ''),
      apiKey: overrides.llmApiKey ?? env.POCKET_PET_LLM_API_KEY ?? env.OPENAI_API_KEY,
      model: overrides.llmModel ?? env.POCKET_PET_LLM_MODEL ?? 'gpt-4o-mini',
      timeoutMs: 15_000,
    },
    stt: {
      provider: sttProvider,
      cloudBaseUrl: (
        overrides.sttCloudBaseUrl ??
        env.POCKET_PET_STT_BASE_URL ??
        env.OPENAI_BASE_URL ??
        'https://api.openai.com/v1'
      ).replace(/\/$/, ''),
      cloudApiKey:
        overrides.sttCloudApiKey ??
        env.POCKET_PET_STT_API_KEY ??
        env.POCKET_PET_LLM_API_KEY ??
        env.OPENAI_API_KEY,
      cloudModel: overrides.sttCloudModel ?? env.POCKET_PET_STT_MODEL ?? 'whisper-1',
      mlxCommand: overrides.mlxCommand ?? env.POCKET_PET_MLX_WHISPER_CMD ?? 'mlx_whisper',
      mlxModel: overrides.mlxModel ?? env.POCKET_PET_MLX_WHISPER_MODEL ?? 'mlx-community/whisper-large-v3-turbo',
      language: env.POCKET_PET_STT_LANGUAGE ?? 'zh',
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
