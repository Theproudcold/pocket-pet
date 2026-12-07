import { discoverAiProviders } from '../aiDiscovery.js';
import { isLoopbackBaseUrl } from '../config.js';
import type { SttProviderKind } from '../types.js';
import type { BridgeRouteContext } from './context.js';

/** 注册 OpenAI 兼容 AI 大模型发现/配置/连通测试与双路语音路由 */
export function registerAiVoiceRoutes(ctx: BridgeRouteContext): void {
  const {
    app,
    config,
    store,
    voicePipeline,
    env,
    buildVoiceRuntimeView,
    aiDiscoverFetch,
    aiTestFetch,
    sttTestFetch,
  } = ctx;

  // ===== AI 大模型（OpenAI 兼容接口）配置、本地自动发现与连通自检路由 =====

  app.get('/v1/ai/discover', async () => {
    const discovery = await discoverAiProviders({
      config,
      env,
      fetchImpl: aiDiscoverFetch ?? aiTestFetch,
    });
    return {
      ok: true,
      ...discovery,
    };
  });

  app.get('/v1/ai/config', async () => ({
    ok: true,
    aiConfig: store.getAiConfigSummary(),
  }));

  app.patch('/v1/ai/config', async (request, reply) => {
    const body = (request.body && typeof request.body === 'object' ? request.body : {}) as {
      baseUrl?: string;
      model?: string;
      apiKey?: string;
      clearApiKey?: boolean;
    };
    const res = store.updateAiConfig(body);
    if (!res.ok) {
      return reply.code(400).send({
        error: 'INVALID_AI_CONFIG',
        message: res.message,
      });
    }
    return {
      ok: true,
      aiConfig: res.summary,
    };
  });

  app.post('/v1/ai/test', async (request, reply) => {
    const body = (request.body && typeof request.body === 'object' ? request.body : {}) as {
      baseUrl?: string;
      model?: string;
      apiKey?: string;
    };
    const baseUrl = (body.baseUrl?.trim() || config.llm.baseUrl).replace(/\/+$/, '');
    const model = body.model?.trim() || config.llm.model;
    const apiKey = body.apiKey?.trim() || config.llm.apiKey?.trim() || '';

    try {
      const parsed = new URL(baseUrl);
      if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
        return reply.code(400).send({
          ok: false,
          message: '接口地址仅支持 http:// 或 https:// 协议。',
        });
      }
    } catch {
      return reply.code(400).send({
        ok: false,
        message: '接口地址格式无效，请检查 Base URL。',
      });
    }

    if (!apiKey && !isLoopbackBaseUrl(baseUrl)) {
      return reply.code(400).send({
        ok: false,
        message: '远程 AI 接口需要提供 API Key（本机 Ollama/LM Studio 可留空）。',
      });
    }

    const fetchImpl = aiTestFetch ?? fetch;
    const startedAt = Date.now();
    try {
      const headers: Record<string, string> = {
        'Content-Type': 'application/json',
      };
      if (apiKey) {
        headers.Authorization = `Bearer ${apiKey}`;
      }
      const upstream = await fetchImpl(`${baseUrl}/chat/completions`, {
        method: 'POST',
        headers,
        body: JSON.stringify({
          model,
          max_tokens: 16,
          temperature: 0,
          messages: [
            { role: 'system', content: '你是 Pocket Pet 连通性测试助手，请用简短中文回复“已连通”。' },
            { role: 'user', content: 'ping' },
          ],
        }),
        signal: AbortSignal.timeout(10_000),
      });
      const latencyMs = Math.max(1, Date.now() - startedAt);
      if (!upstream.ok) {
        const statusMsg =
          upstream.status === 401
            ? 'API Key 无效或未授权 (401)'
            : upstream.status === 404
              ? `未找到模型或接口路径 (404)，请检查 Base URL 与模型名「${model}」`
              : `上游 AI 服务返回状态码 ${upstream.status}`;
        store.appendLog('warn', 'ai', `AI 连通性测试失败：${statusMsg}`, {
          model,
          statusCode: upstream.status,
          latencyMs,
        });
        return reply.code(200).send({
          ok: false,
          latencyMs,
          model,
          message: statusMsg,
        });
      }
      const data = (await upstream.json().catch(() => ({}))) as {
        choices?: Array<{ message?: { content?: string } }>;
      };
      const preview = (data.choices?.[0]?.message?.content ?? '').trim().slice(0, 40);
      return {
        ok: true,
        latencyMs,
        model,
        replyPreview: preview || '已连通',
        message: `已连通 ${model}（${latencyMs}ms）`,
      };
    } catch (error) {
      const latencyMs = Math.max(1, Date.now() - startedAt);
      const rawMsg = error instanceof Error ? error.message : '网络请求失败';
      const friendly = rawMsg.toLowerCase().includes('abort')
        ? '连接 AI 服务超时（10s），请检查网络或代理设置'
        : `无法连接 AI 服务：${rawMsg}`;
      store.appendLog('warn', 'ai', 'AI 连通性测试异常', {
        model,
        latencyMs,
        error: rawMsg,
      });
      return reply.code(200).send({
        ok: false,
        latencyMs,
        model,
        message: friendly,
      });
    }
  });

  // ===== 语音与配置路由 =====

  app.get('/v1/stt/config', async () => {
    const voice = await buildVoiceRuntimeView();
    return {
      ok: true,
      sttConfig: {
        ...store.getSttConfigSummary(),
        mlxWhisperAvailable: voice.mlxWhisperAvailable,
      },
    };
  });

  app.patch('/v1/stt/config', async (request, reply) => {
    const body = (request.body && typeof request.body === 'object' ? request.body : {}) as {
      provider?: SttProviderKind;
      cloudBaseUrl?: string;
      cloudModel?: string;
      cloudApiKey?: string;
      clearApiKey?: boolean;
      language?: string;
    };
    const res = store.updateSttConfig(body);
    if (!res.ok) {
      return reply.code(400).send({
        error: 'INVALID_STT_CONFIG',
        message: res.message,
      });
    }
    voicePipeline.invalidateSttOverride();
    const voice = await buildVoiceRuntimeView();
    return {
      ok: true,
      sttConfig: {
        ...res.summary,
        mlxWhisperAvailable: voice.mlxWhisperAvailable,
      },
    };
  });

  app.post('/v1/stt/test', async (request, reply) => {
    const body = (request.body && typeof request.body === 'object' ? request.body : {}) as {
      cloudBaseUrl?: string;
      cloudModel?: string;
      cloudApiKey?: string;
      language?: string;
    };
    const baseUrl = (body.cloudBaseUrl?.trim() || config.stt.cloudBaseUrl).replace(/\/+$/, '');
    const model = body.cloudModel?.trim() || config.stt.cloudModel;
    const apiKey = body.cloudApiKey?.trim() || config.stt.cloudApiKey?.trim() || '';
    const language = (body.language?.trim() || config.stt.language || 'auto').trim();

    try {
      const parsed = new URL(baseUrl);
      if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
        return reply.code(400).send({
          ok: false,
          message: 'STT 接口地址仅支持 http:// 或 https:// 协议。',
        });
      }
    } catch {
      return reply.code(400).send({
        ok: false,
        message: 'STT 接口地址格式无效，请检查 Base URL。',
      });
    }

    if (!model) {
      return reply.code(400).send({
        ok: false,
        message: '请填写 STT 模型名称。',
      });
    }

    if (!apiKey && !isLoopbackBaseUrl(baseUrl)) {
      return reply.code(400).send({
        ok: false,
        message: '远程 STT 接口需要提供 API Key（本机 Whisper/ASR 服务可留空）。',
      });
    }

    const silentWav = buildSilentWavBuffer(500, 16000);
    const form = new FormData();
    form.append('file', new Blob([new Uint8Array(silentWav)], { type: 'audio/wav' }), 'probe.wav');
    form.append('model', model);
    if (language && language.toLowerCase() !== 'auto') {
      form.append('language', language);
    }

    const headers: Record<string, string> = {};
    if (apiKey) {
      headers.Authorization = `Bearer ${apiKey}`;
    }

    const fetchImpl = sttTestFetch ?? fetch;
    const startedAt = Date.now();
    try {
      const upstream = await fetchImpl(`${baseUrl}/audio/transcriptions`, {
        method: 'POST',
        headers,
        body: form,
        signal: AbortSignal.timeout(12_000),
      });
      const latencyMs = Math.max(1, Date.now() - startedAt);
      if (!upstream.ok) {
        const statusMsg =
          upstream.status === 401
            ? 'API Key 无效或未授权 (401)'
            : upstream.status === 404
              ? `未找到模型或接口路径 (404)，请检查 Base URL 与模型名「${model}」`
              : `上游 STT 服务返回状态码 ${upstream.status}`;
        store.appendLog('warn', 'voice', `STT 连通性测试失败：${statusMsg}`, {
          model,
          statusCode: upstream.status,
          latencyMs,
        });
        return reply.code(200).send({
          ok: false,
          latencyMs,
          model,
          message: statusMsg,
        });
      }
      await upstream.text().catch(() => '');
      return {
        ok: true,
        latencyMs,
        model,
        message: `STT 接口已连通 ${model}（${latencyMs}ms）`,
      };
    } catch (error) {
      const latencyMs = Math.max(1, Date.now() - startedAt);
      const rawMsg = error instanceof Error ? error.message : '网络请求失败';
      const friendly = rawMsg.toLowerCase().includes('abort')
        ? '连接 STT 服务超时（12s），请检查网络或代理设置'
        : `无法连接 STT 服务：${rawMsg}`;
      store.appendLog('warn', 'voice', 'STT 连通性测试异常', {
        model,
        latencyMs,
        error: rawMsg,
      });
      return reply.code(200).send({
        ok: false,
        latencyMs,
        model,
        message: friendly,
      });
    }
  });

  app.get('/v1/voice/config', async () => {
    const voice = await buildVoiceRuntimeView();
    return {
      sttProvider: voice.sttProvider,
      silentSubtitleOnly: voice.silentSubtitleOnly,
      ttsEnabled: voice.ttsEnabled,
      llmConfigured: voice.llmConfigured,
      cloudSttConfigured: voice.cloudSttConfigured,
      mlxWhisperAvailable: voice.mlxWhisperAvailable,
    };
  });

  app.patch('/v1/voice/config', async (request, reply) => {
    const body = (request.body ?? {}) as {
      sttProvider?: SttProviderKind;
      silentSubtitleOnly?: boolean;
      ttsEnabled?: boolean;
    };
    if (
      body.sttProvider !== undefined &&
      body.sttProvider !== 'cloud' &&
      body.sttProvider !== 'mlx_whisper'
    ) {
      return reply.code(400).send({
        error: 'INVALID_STT_PROVIDER',
        message: 'sttProvider 仅支持 cloud 或 mlx_whisper。',
      });
    }
    if (body.sttProvider !== undefined) {
      voicePipeline.invalidateSttOverride();
    }
    store.updateVoiceConfig(body);
    store.appendLog(
      'info',
      'voice',
      `更新语音配置（STT=${config.stt.provider}，静音仅字幕=${config.voice.silentSubtitleOnly}）`,
    );
    return {
      ok: true,
      voiceConfig: store.getStatePayload().voiceConfig,
    };
  });

  app.get('/v1/voice/capabilities', async () => buildVoiceRuntimeView());

  app.post('/v1/voice/utterance', async (request, reply) => {
    const body = (request.body ?? {}) as {
      text?: string;
      audioBase64?: string;
      mimeType?: string;
      route?: 'mac_mic' | 'phone_mic';
      petName?: string;
    };
    if (!body.text && !body.audioBase64) {
      return reply.code(400).send({
        error: 'EMPTY_UTTERANCE',
        message: '需要提供 text 或 audioBase64。',
      });
    }
    try {
      const outcome = await voicePipeline.handleUtterance(body);
      return { ok: true, ...outcome };
    } catch (error) {
      store.appendLog('error', 'voice', '处理语音指令失败', {
        route: body.route ?? config.voice.preferredRoute,
        error: error instanceof Error ? error.message : String(error),
      });
      store.updateVoiceState({
        status: 'idle',
        replyText: '语音转写暂不可用，请检查 STT 配置或改用文字输入。',
      });
      return reply.code(502).send({
        error: 'VOICE_PROCESSING_FAILED',
        message: error instanceof Error ? error.message : '语音处理失败',
      });
    }
  });

  app.post('/v1/voice/capture-mac', async (request, reply) => {
    const body = (request.body && typeof request.body === 'object' ? request.body : {}) as {
      durationSec?: number;
      petName?: string;
    };
    try {
      const result = await voicePipeline.handleMacMicCapture(body);
      return {
        ok: true,
        ...result,
      };
    } catch (error) {
      store.appendLog('error', 'voice', '桌面麦克风采音失败', {
        durationSec: body.durationSec,
        error: error instanceof Error ? error.message : String(error),
      });
      store.updateVoiceState({
        status: 'idle',
        route: 'mac_mic',
        replyText: error instanceof Error ? error.message : '桌面麦克风采音失败',
      });
      return reply.code(502).send({
        error: 'MAC_MIC_CAPTURE_FAILED',
        message: error instanceof Error ? error.message : '桌面麦克风采音失败',
      });
    }
  });
}

/** 构造标准 16kHz 单声道 16-bit 静音 WAV 缓冲，用于 OpenAI 兼容 STT 端点连通性自检 */
function buildSilentWavBuffer(durationMs: number, sampleRate: number): Buffer {
  const numSamples = Math.max(1, Math.round((sampleRate * durationMs) / 1000));
  const dataSize = numSamples * 2;
  const buf = Buffer.alloc(44 + dataSize);
  buf.write('RIFF', 0, 'ascii');
  buf.writeUInt32LE(36 + dataSize, 4);
  buf.write('WAVE', 8, 'ascii');
  buf.write('fmt ', 12, 'ascii');
  buf.writeUInt32LE(16, 16);
  buf.writeUInt16LE(1, 20);
  buf.writeUInt16LE(1, 22);
  buf.writeUInt32LE(sampleRate, 24);
  buf.writeUInt32LE(sampleRate * 2, 28);
  buf.writeUInt16LE(2, 32);
  buf.writeUInt16LE(16, 34);
  buf.write('data', 36, 'ascii');
  buf.writeUInt32LE(dataSize, 40);
  return buf;
}
