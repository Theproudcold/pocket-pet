import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import {
  CloudWhisperSttProvider,
  createBridgeServer,
  loadOrCreateBridgeConfig,
  type BridgeServerHandle,
} from '../src/index.js';

const tempDirs: string[] = [];
const handles: BridgeServerHandle[] = [];

function createTempDir(prefix = 'pocket-pet-stt-'): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(async () => {
  while (handles.length > 0) {
    await handles.pop()!.stop();
  }
  while (tempDirs.length > 0) {
    fs.rmSync(tempDirs.pop()!, { recursive: true, force: true });
  }
});

describe('自定义语音识别（STT）配置、持久化与连通性测试', () => {
  it('GET/PATCH /v1/stt/config 支持热更新、脱敏回显、磁盘持久化重启恢复与清除密钥', async () => {
    const dir = createTempDir();
    const configFilePath = path.join(dir, 'bridge-config.json');
    const sttSecret = 'sk-stt-secret-siliconflow-123456';

    const config1 = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      configFilePath,
      persistToDisk: true,
    });

    const handle1 = createBridgeServer({
      config: config1,
      persistConfigToDisk: true,
    });
    handles.push(handle1);
    const auth = { authorization: `Bearer ${config1.bearerToken}` };

    // 1. 初始 GET /v1/stt/config
    const initRes = await handle1.app.inject({
      method: 'GET',
      url: '/v1/stt/config',
      headers: auth,
    });
    expect(initRes.statusCode).toBe(200);
    expect(initRes.json()).toMatchObject({
      ok: true,
      sttConfig: {
        provider: config1.stt.provider,
        cloudBaseUrl: config1.stt.cloudBaseUrl,
        cloudModel: config1.stt.cloudModel,
        language: config1.stt.language,
        hasApiKey: false,
        cloudReady: false,
      },
    });
    expect(typeof initRes.json().sttConfig.mlxWhisperAvailable).toBe('boolean');

    // 2. 非法 URL 或空模型返回 400
    const badUrlRes = await handle1.app.inject({
      method: 'PATCH',
      url: '/v1/stt/config',
      headers: auth,
      payload: {
        cloudBaseUrl: 'ftp://invalid.local/v1',
      },
    });
    expect(badUrlRes.statusCode).toBe(400);
    expect(badUrlRes.json().error).toBe('INVALID_STT_CONFIG');

    const emptyModelRes = await handle1.app.inject({
      method: 'PATCH',
      url: '/v1/stt/config',
      headers: auth,
      payload: {
        cloudModel: '   ',
      },
    });
    expect(emptyModelRes.statusCode).toBe(400);
    expect(emptyModelRes.json().error).toBe('INVALID_STT_CONFIG');

    // 3. 合法更新并落盘持久化，响应/日志/诊断严禁回显明文密钥
    const patchRes = await handle1.app.inject({
      method: 'PATCH',
      url: '/v1/stt/config',
      headers: auth,
      payload: {
        provider: 'cloud',
        cloudBaseUrl: 'https://api.siliconflow.cn/v1/',
        cloudModel: 'FunAudioLLM/SenseVoiceSmall',
        cloudApiKey: sttSecret,
        language: 'zh',
      },
    });
    expect(patchRes.statusCode).toBe(200);
    expect(patchRes.body).not.toContain(sttSecret);
    expect(patchRes.json()).toMatchObject({
      ok: true,
      sttConfig: {
        provider: 'cloud',
        cloudBaseUrl: 'https://api.siliconflow.cn/v1',
        cloudModel: 'FunAudioLLM/SenseVoiceSmall',
        language: 'zh',
        hasApiKey: true,
        apiKeyMasked: 'sk-***3456',
        cloudReady: true,
      },
    });

    const logsRes = await handle1.app.inject({
      method: 'GET',
      url: '/v1/logs',
      headers: auth,
    });
    expect(logsRes.body).not.toContain(sttSecret);

    // 4. 模拟重启：从磁盘配置恢复 STT 字段
    await handle1.stop();
    const config2 = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      configFilePath,
      persistToDisk: true,
    });
    expect(config2.stt.cloudBaseUrl).toBe('https://api.siliconflow.cn/v1');
    expect(config2.stt.cloudModel).toBe('FunAudioLLM/SenseVoiceSmall');
    expect(config2.stt.language).toBe('zh');
    expect(config2.stt.cloudApiKey).toBe(sttSecret);

    const handle2 = createBridgeServer({
      config: config2,
      persistConfigToDisk: true,
    });
    handles.push(handle2);

    // 5. clearApiKey: true 彻底清除密钥
    const clearRes = await handle2.app.inject({
      method: 'PATCH',
      url: '/v1/stt/config',
      headers: { authorization: `Bearer ${config2.bearerToken}` },
      payload: { clearApiKey: true },
    });
    expect(clearRes.statusCode).toBe(200);
    expect(clearRes.json().sttConfig).toMatchObject({
      hasApiKey: false,
      cloudReady: false,
    });
    expect(clearRes.json().sttConfig.apiKeyMasked).toBeUndefined();
    expect(config2.stt.cloudApiKey).toBeUndefined();
  });

  it('POST /v1/stt/test 发送标准 16kHz WAV multipart 探测，并准确映射 401/404 与免 Key 回环', async () => {
    const dir = createTempDir();
    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      configFilePath: path.join(dir, 'bridge-config.json'),
      persistToDisk: false,
    });

    const capturedCalls: Array<{
      url: string;
      authHeader: string | null;
      model: unknown;
      language: unknown;
      fileSize: number;
      riffHeader: string;
    }> = [];

    let nextStatus = 200;
    const mockFetch: typeof fetch = async (input, init) => {
      const url = typeof input === 'string' ? input : input.toString();
      const headers = new Headers(init?.headers);
      const form = init?.body as FormData;
      const file = form.get('file') as File | null;
      const buf = file ? Buffer.from(await file.arrayBuffer()) : Buffer.alloc(0);
      capturedCalls.push({
        url,
        authHeader: headers.get('Authorization'),
        model: form.get('model'),
        language: form.get('language'),
        fileSize: buf.length,
        riffHeader: buf.subarray(0, 4).toString('ascii'),
      });
      return new Response(
        nextStatus === 200 ? JSON.stringify({ text: '' }) : JSON.stringify({ error: 'fail' }),
        { status: nextStatus, headers: { 'Content-Type': 'application/json' } },
      );
    };

    const handle = createBridgeServer({
      config,
      persistConfigToDisk: false,
      sttTestFetch: mockFetch,
    });
    handles.push(handle);
    const auth = { authorization: `Bearer ${config.bearerToken}` };

    // 1. 非回环地址缺少 Key 返回 400
    const missingKeyRes = await handle.app.inject({
      method: 'POST',
      url: '/v1/stt/test',
      headers: auth,
      payload: {
        cloudBaseUrl: 'https://api.groq.com/openai/v1',
        cloudModel: 'whisper-large-v3-turbo',
      },
    });
    expect(missingKeyRes.statusCode).toBe(400);
    expect(missingKeyRes.json().ok).toBe(false);

    // 2. language === 'auto' 不附带 language 表单字段；发送合法 WAV
    const okRes = await handle.app.inject({
      method: 'POST',
      url: '/v1/stt/test',
      headers: auth,
      payload: {
        cloudBaseUrl: 'https://api.groq.com/openai/v1/',
        cloudModel: 'whisper-large-v3-turbo',
        cloudApiKey: 'gsk-test-token-1234',
        language: 'auto',
      },
    });
    expect(okRes.statusCode).toBe(200);
    expect(okRes.json()).toMatchObject({
      ok: true,
      model: 'whisper-large-v3-turbo',
    });
    expect(capturedCalls[0]).toMatchObject({
      url: 'https://api.groq.com/openai/v1/audio/transcriptions',
      authHeader: 'Bearer gsk-test-token-1234',
      model: 'whisper-large-v3-turbo',
      language: null,
      riffHeader: 'RIFF',
    });
    expect(capturedCalls[0]!.fileSize).toBeGreaterThan(44);

    // 3. 上游 401 / 404 友好提示
    nextStatus = 401;
    const res401 = await handle.app.inject({
      method: 'POST',
      url: '/v1/stt/test',
      headers: auth,
      payload: {
        cloudBaseUrl: 'https://api.openai.com/v1',
        cloudModel: 'whisper-1',
        cloudApiKey: 'sk-bad',
      },
    });
    expect(res401.statusCode).toBe(200);
    expect(res401.json().ok).toBe(false);
    expect(res401.json().message).toContain('401');

    nextStatus = 404;
    const res404 = await handle.app.inject({
      method: 'POST',
      url: '/v1/stt/test',
      headers: auth,
      payload: {
        cloudBaseUrl: 'https://api.openai.com/v1',
        cloudModel: 'nonexistent-model',
        cloudApiKey: 'sk-good',
      },
    });
    expect(res404.statusCode).toBe(200);
    expect(res404.json().ok).toBe(false);
    expect(res404.json().message).toContain('404');

    // 4. loopback 回环地址免 API Key 且不发送 Authorization 头
    nextStatus = 200;
    const loopRes = await handle.app.inject({
      method: 'POST',
      url: '/v1/stt/test',
      headers: auth,
      payload: {
        cloudBaseUrl: 'http://127.0.0.1:8000/v1',
        cloudModel: 'Systran/faster-whisper-small',
        language: 'zh',
      },
    });
    expect(loopRes.statusCode).toBe(200);
    expect(loopRes.json().ok).toBe(true);
    expect(capturedCalls.at(-1)).toMatchObject({
      url: 'http://127.0.0.1:8000/v1/audio/transcriptions',
      authHeader: null,
      model: 'Systran/faster-whisper-small',
      language: 'zh',
    });
  });

  it('CloudWhisperSttProvider 支持 loopback 免 Key 且对 language=auto 省略表单字段', async () => {
    const requests: Array<{
      url: string;
      authHeader: string | null;
      language: unknown;
      model: unknown;
    }> = [];

    const providerAuto = new CloudWhisperSttProvider(
      {
        provider: 'cloud',
        cloudBaseUrl: 'http://127.0.0.1:8000/v1',
        cloudModel: 'Systran/faster-whisper-small',
        language: 'auto',
        mlxCommand: 'mlx_whisper',
        mlxModel: 'mlx-community/whisper-small-mlx',
        timeoutMs: 5000,
      },
      async (input, init) => {
        const headers = new Headers(init?.headers);
        const form = init?.body as FormData;
        requests.push({
          url: typeof input === 'string' ? input : input.toString(),
          authHeader: headers.get('Authorization'),
          language: form.get('language'),
          model: form.get('model'),
        });
        return new Response(JSON.stringify({ text: '本机转写成功' }), {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        });
      },
    );

    expect(await providerAuto.isAvailable()).toBe(true);
    const resultAuto = await providerAuto.transcribe({
      audioBuffer: Buffer.from('RIFF_FAKE'),
      mimeType: 'audio/wav',
    });
    expect(resultAuto.text).toBe('本机转写成功');
    expect(requests[0]).toEqual({
      url: 'http://127.0.0.1:8000/v1/audio/transcriptions',
      authHeader: null,
      language: null,
      model: 'Systran/faster-whisper-small',
    });

    const providerZh = new CloudWhisperSttProvider(
      {
        provider: 'cloud',
        cloudBaseUrl: 'http://localhost:8000/v1',
        cloudModel: 'Systran/faster-whisper-small',
        language: 'zh',
        mlxCommand: 'mlx_whisper',
        mlxModel: 'mlx-community/whisper-small-mlx',
        timeoutMs: 5000,
      },
      async (input, init) => {
        const headers = new Headers(init?.headers);
        const form = init?.body as FormData;
        requests.push({
          url: typeof input === 'string' ? input : input.toString(),
          authHeader: headers.get('Authorization'),
          language: form.get('language'),
          model: form.get('model'),
        });
        return new Response(JSON.stringify({ text: '中文模式' }), {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        });
      },
    );
    await providerZh.transcribe({ audioBuffer: Buffer.from('RIFF_FAKE') });
    expect(requests[1]?.language).toBe('zh');
  });

  it('更新非同源 LLM 密钥时绝不覆写独立配置的自定义 STT 地址与密钥', async () => {
    const dir = createTempDir();
    const config = loadOrCreateBridgeConfig({
      host: '127.0.0.1',
      port: 0,
      configFilePath: path.join(dir, 'bridge-config.json'),
      persistToDisk: false,
    });
    const handle = createBridgeServer({ config, persistConfigToDisk: false });
    handles.push(handle);
    const auth = { authorization: `Bearer ${config.bearerToken}` };

    const sttPatch = await handle.app.inject({
      method: 'PATCH',
      url: '/v1/stt/config',
      headers: auth,
      payload: {
        cloudBaseUrl: 'https://api.siliconflow.cn/v1',
        cloudModel: 'FunAudioLLM/SenseVoiceSmall',
        cloudApiKey: 'sk-stt-independent-9999',
      },
    });
    expect(sttPatch.statusCode).toBe(200);

    const llmPatch = await handle.app.inject({
      method: 'PATCH',
      url: '/v1/ai/config',
      headers: auth,
      payload: {
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-chat',
        apiKey: 'sk-llm-deepseek-1111',
      },
    });
    expect(llmPatch.statusCode).toBe(200);

    const sttAfter = await handle.app.inject({
      method: 'GET',
      url: '/v1/stt/config',
      headers: auth,
    });
    expect(sttAfter.statusCode).toBe(200);
    expect(sttAfter.json().sttConfig).toMatchObject({
      cloudBaseUrl: 'https://api.siliconflow.cn/v1',
      cloudModel: 'FunAudioLLM/SenseVoiceSmall',
      hasApiKey: true,
      apiKeyMasked: 'sk-***9999',
      cloudReady: true,
    });
    expect(config.stt.cloudApiKey).toBe('sk-stt-independent-9999');
  });
});
