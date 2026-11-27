import { isLoopbackBaseUrl } from './config.js';
import type { BridgeConfig } from './types.js';

/** 自动探测到的本地或环境可用 AI 模型提供方（零明文密钥） */
export interface DiscoveredAiProvider {
  id: 'ollama' | 'lmstudio' | 'env_deepseek' | 'env_openai' | 'env_openrouter' | 'env_qwen' | 'env_moonshot';
  label: string;
  baseUrl: string;
  models: string[];
  recommendedModel: string;
  requiresApiKey: boolean;
  source: 'local_service' | 'environment';
  hint: string;
}

export interface AiDiscoveryResult {
  providers: DiscoveredAiProvider[];
  recommended?: DiscoveredAiProvider;
  currentReady: boolean;
  currentBaseUrl: string;
  currentModel: string;
}

/** 根据常用中文/轻量化推理偏好对本地模型排序，优先选出响应快、中文好、体量适中的模型 */
export function pickPreferredLocalModel(models: string[], fallback: string): string {
  if (models.length === 0) return fallback;
  const preferredPatterns = [
    /^qwen3/i,
    /^qwen2\.5/i,
    /^qwen/i,
    /^deepseek/i,
    /^glm/i,
    /^llama3/i,
    /^gemma/i,
    /^mistral/i,
  ];
  for (const pattern of preferredPatterns) {
    const found = models.find((m) => pattern.test(m));
    if (found) return found;
  }
  return models[0] ?? fallback;
}

/** 探测本机运行的 Ollama（http://127.0.0.1:11434）与已下载模型列表 */
async function probeOllama(fetchImpl: typeof fetch, timeoutMs: number): Promise<DiscoveredAiProvider | null> {
  try {
    const res = await fetchImpl('http://127.0.0.1:11434/api/tags', {
      method: 'GET',
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (!res.ok) return null;
    const data = (await res.json().catch(() => ({}))) as {
      models?: Array<{ name?: string; model?: string }>;
    };
    const names = (data.models ?? [])
      .map((item) => (item.name ?? item.model ?? '').trim())
      .filter((name) => name.length > 0 && !/embed|nomic|bge|mxbai/i.test(name));
    const unique = Array.from(new Set(names));
    const recommendedModel = pickPreferredLocalModel(unique, 'qwen2.5:7b');
    return {
      id: 'ollama',
      label: '本地 Ollama',
      baseUrl: 'http://127.0.0.1:11434/v1',
      models: unique,
      recommendedModel,
      requiresApiKey: false,
      source: 'local_service',
      hint:
        unique.length > 0
          ? `检测到本机 Ollama 已就绪（${unique.length} 个模型），免 API Key 即可一键启用`
          : '检测到本机 Ollama 服务在线，拉取模型后即可免 API Key 使用',
    };
  } catch {
    return null;
  }
}

/** 探测本机运行的 LM Studio（http://127.0.0.1:1234）与已加载模型 */
async function probeLmStudio(fetchImpl: typeof fetch, timeoutMs: number): Promise<DiscoveredAiProvider | null> {
  try {
    const res = await fetchImpl('http://127.0.0.1:1234/v1/models', {
      method: 'GET',
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (!res.ok) return null;
    const data = (await res.json().catch(() => ({}))) as {
      data?: Array<{ id?: string }>;
    };
    const names = (data.data ?? [])
      .map((item) => (item.id ?? '').trim())
      .filter((id) => id.length > 0 && !/embed/i.test(id));
    const unique = Array.from(new Set(names));
    const recommendedModel = pickPreferredLocalModel(unique, 'local-model');
    return {
      id: 'lmstudio',
      label: '本地 LM Studio',
      baseUrl: 'http://127.0.0.1:1234/v1',
      models: unique,
      recommendedModel,
      requiresApiKey: false,
      source: 'local_service',
      hint:
        unique.length > 0
          ? `检测到本机 LM Studio 已加载 ${unique.length} 个模型，免 API Key 一键直连`
          : '检测到本机 LM Studio 服务在线，加载模型后即可免 API Key 使用',
    };
  } catch {
    return null;
  }
}

/** 检测常见云端 LLM 环境变量（仅返回脱敏状态，严禁泄露任何 API Key 原文） */
export function detectEnvAiProviders(env: NodeJS.ProcessEnv = process.env): DiscoveredAiProvider[] {
  const candidates: Array<{
    envKey: string;
    id: DiscoveredAiProvider['id'];
    label: string;
    baseUrl: string;
    model: string;
  }> = [
    {
      envKey: 'DEEPSEEK_API_KEY',
      id: 'env_deepseek',
      label: 'DeepSeek（环境变量已就绪）',
      baseUrl: 'https://api.deepseek.com/v1',
      model: 'deepseek-chat',
    },
    {
      envKey: 'OPENAI_API_KEY',
      id: 'env_openai',
      label: 'OpenAI（环境变量已就绪）',
      baseUrl: env.OPENAI_BASE_URL?.trim() || 'https://api.openai.com/v1',
      model: 'gpt-4o-mini',
    },
    {
      envKey: 'DASHSCOPE_API_KEY',
      id: 'env_qwen',
      label: '通义千问（环境变量已就绪）',
      baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
      model: 'qwen-plus',
    },
    {
      envKey: 'MOONSHOT_API_KEY',
      id: 'env_moonshot',
      label: 'Moonshot Kimi（环境变量已就绪）',
      baseUrl: 'https://api.moonshot.cn/v1',
      model: 'moonshot-v1-8k',
    },
    {
      envKey: 'OPENROUTER_API_KEY',
      id: 'env_openrouter',
      label: 'OpenRouter（环境变量已就绪）',
      baseUrl: 'https://openrouter.ai/api/v1',
      model: 'openai/gpt-4o-mini',
    },
  ];

  const found: DiscoveredAiProvider[] = [];
  for (const item of candidates) {
    if (env[item.envKey]?.trim()) {
      found.push({
        id: item.id,
        label: item.label,
        baseUrl: item.baseUrl.replace(/\/+$/, ''),
        models: [item.model],
        recommendedModel: item.model,
        requiresApiKey: false,
        source: 'environment',
        hint: `本机环境变量 ${item.envKey} 已配置，无需重复粘贴密钥`,
      });
    }
  }
  return found;
}

/**
 * 并行探测本机可直接开箱使用的 AI 大模型（本地 Ollama / LM Studio 与已配置环境变量）。
 * 严格零密钥泄露、短超时不阻塞主流程。
 */
export async function discoverAiProviders(options: {
  config: BridgeConfig;
  env?: NodeJS.ProcessEnv;
  fetchImpl?: typeof fetch;
  timeoutMs?: number;
}): Promise<AiDiscoveryResult> {
  const fetchImpl = options.fetchImpl ?? fetch;
  const timeoutMs = options.timeoutMs ?? 1_500;
  const [ollama, lmStudio] = await Promise.all([
    probeOllama(fetchImpl, timeoutMs),
    probeLmStudio(fetchImpl, timeoutMs),
  ]);
  const envProviders = detectEnvAiProviders(options.env);
  const providers: DiscoveredAiProvider[] = [
    ...(ollama ? [ollama] : []),
    ...(lmStudio ? [lmStudio] : []),
    ...envProviders,
  ];
  const recommended =
    providers.find((p) => p.source === 'local_service' && p.models.length > 0) ??
    providers.find((p) => p.source === 'environment') ??
    providers[0];
  const currentReady =
    Boolean(options.config.llm.apiKey?.trim()) || isLoopbackBaseUrl(options.config.llm.baseUrl);
  return {
    providers,
    ...(recommended ? { recommended } : {}),
    currentReady,
    currentBaseUrl: options.config.llm.baseUrl,
    currentModel: options.config.llm.model,
  };
}
