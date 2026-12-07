import { execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';
import { isCloudSttConfigReady, isLoopbackBaseUrl } from '../config.js';
import { getCommandLookupBinary } from '../platform.js';
import type { SttProviderKind, SttRuntimeConfig } from '../types.js';

const execFileAsync = promisify(execFile);

export interface SttTranscribeInput {
  audioBuffer: Buffer;
  mimeType?: string;
  language?: string;
}

export interface SttTranscribeResult {
  text: string;
  provider: SttProviderKind;
  durationMs: number;
}

/** 可插拔语音转写（STT）提供者接口 */
export interface SttProvider {
  readonly kind: SttProviderKind;
  transcribe(input: SttTranscribeInput): Promise<SttTranscribeResult>;
  isAvailable(): Promise<boolean>;
}

/** 云端 OpenAI 兼容 Whisper/ASR 接口提供者（中英代码术语混说默认首选） */
export class CloudWhisperSttProvider implements SttProvider {
  readonly kind: SttProviderKind = 'cloud';

  constructor(
    private readonly config: SttRuntimeConfig,
    private readonly fetchImpl: typeof fetch = fetch,
  ) {}

  async isAvailable(): Promise<boolean> {
    return isCloudSttConfigReady(this.config);
  }

  async transcribe(input: SttTranscribeInput): Promise<SttTranscribeResult> {
    const apiKey = this.config.cloudApiKey?.trim();
    if (!apiKey && !isLoopbackBaseUrl(this.config.cloudBaseUrl)) {
      throw new Error('未配置自定义/云端 STT API Key（请前往设置填写，或改用内置离线识别）');
    }

    const startedAt = Date.now();
    const ext = mimeToExtension(input.mimeType);
    const form = new FormData();
    const audioBytes = new Uint8Array(input.audioBuffer);
    const blob = new Blob([audioBytes], { type: input.mimeType ?? 'audio/wav' });
    form.append('file', blob, `utterance.${ext}`);
    form.append('model', this.config.cloudModel);
    const language = (input.language ?? this.config.language).trim();
    if (language && language.toLowerCase() !== 'auto') {
      form.append('language', language);
    }

    const headers: Record<string, string> = {};
    if (apiKey) {
      headers.Authorization = `Bearer ${apiKey}`;
    }

    const response = await this.fetchImpl(`${this.config.cloudBaseUrl}/audio/transcriptions`, {
      method: 'POST',
      headers,
      body: form,
      signal: AbortSignal.timeout(this.config.timeoutMs),
    });

    if (!response.ok) {
      const errText = await response.text().catch(() => '');
      throw new Error(`云端 STT 请求失败 (${response.status}): ${errText.slice(0, 180)}`);
    }

    const data = (await response.json()) as { text?: string };
    return {
      text: (data.text ?? '').trim(),
      provider: 'cloud',
      durationMs: Date.now() - startedAt,
    };
  }
}

/** Mac 本地离线 mlx-whisper 提供者（零外网数据出境，可在设置中一键切换） */
export class MlxWhisperSttProvider implements SttProvider {
  readonly kind: SttProviderKind = 'mlx_whisper';

  constructor(
    private readonly config: SttRuntimeConfig,
    private readonly runner: (
      cmd: string,
      args: string[],
      timeoutMs: number,
    ) => Promise<{ stdout: string; stderr: string }> = defaultExecRunner,
  ) {}

  async isAvailable(): Promise<boolean> {
    try {
      await this.runner(getCommandLookupBinary(), [this.config.mlxCommand], 3_000);
      return true;
    } catch {
      return false;
    }
  }

  async transcribe(input: SttTranscribeInput): Promise<SttTranscribeResult> {
    const startedAt = Date.now();
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-stt-'));
    const ext = mimeToExtension(input.mimeType);
    const audioPath = path.join(tmpDir, `input.${ext}`);

    try {
      fs.writeFileSync(audioPath, input.audioBuffer);
      const { stdout } = await this.runner(
        this.config.mlxCommand,
        [
          audioPath,
          '--model',
          this.config.mlxModel,
          '--language',
          input.language ?? this.config.language,
          '--output-format',
          'txt',
          '--output-dir',
          tmpDir,
        ],
        this.config.timeoutMs,
      );

      const txtFile = path.join(tmpDir, 'input.txt');
      const rawText = fs.existsSync(txtFile) ? fs.readFileSync(txtFile, 'utf8') : stdout;
      return {
        text: rawText.trim(),
        provider: 'mlx_whisper',
        durationMs: Date.now() - startedAt,
      };
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  }
}

/** 按当前配置构建可插拔 STT 实例 */
export function createSttProvider(
  config: SttRuntimeConfig,
  deps?: {
    fetchImpl?: typeof fetch;
    mlxRunner?: (
      cmd: string,
      args: string[],
      timeoutMs: number,
    ) => Promise<{ stdout: string; stderr: string }>;
  },
): SttProvider {
  if (config.provider === 'mlx_whisper') {
    return new MlxWhisperSttProvider(config, deps?.mlxRunner);
  }
  return new CloudWhisperSttProvider(config, deps?.fetchImpl);
}

function mimeToExtension(mimeType?: string): string {
  if (!mimeType) return 'wav';
  if (mimeType.includes('mpeg') || mimeType.includes('mp3')) return 'mp3';
  if (mimeType.includes('mp4') || mimeType.includes('m4a')) return 'm4a';
  if (mimeType.includes('webm')) return 'webm';
  if (mimeType.includes('ogg')) return 'ogg';
  return 'wav';
}

async function defaultExecRunner(
  cmd: string,
  args: string[],
  timeoutMs: number,
): Promise<{ stdout: string; stderr: string }> {
  const { stdout, stderr } = await execFileAsync(cmd, args, {
    timeout: timeoutMs,
    maxBuffer: 4 * 1024 * 1024,
  });
  return { stdout, stderr };
}
