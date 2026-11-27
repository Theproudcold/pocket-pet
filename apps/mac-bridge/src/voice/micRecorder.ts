import { execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';
import {
  getCommandLookupBinary,
  getMicInstallHint,
  resolveDesktopPlatform,
} from '../platform.js';

const execFileAsync = promisify(execFile);

export type MacRecorderBackend =
  | 'sox_rec'
  | 'ffmpeg_avfoundation'
  | 'ffmpeg_pulse'
  | 'ffmpeg_dshow'
  | 'none';

export interface MacMicCaptureResult {
  audioBuffer: Buffer;
  mimeType: 'audio/wav';
  backend: Exclude<MacRecorderBackend, 'none'>;
  durationSec: number;
}

export type CommandRunner = (
  cmd: string,
  args: string[],
  timeoutMs: number,
) => Promise<{ stdout: string; stderr: string }>;

/**
 * 桌面实时麦克风采音器（零额外原生依赖，跨 macOS / Windows / Linux 自动探测 sox `rec` 或 `ffmpeg`）。
 * 采集 16kHz 单声道 WAV 后直接送入可插拔 STT（云端 Whisper / 本地 mlx-whisper）。
 */
export class MacMicRecorder {
  constructor(
    private readonly runner: CommandRunner = defaultCommandRunner,
    private readonly platform: NodeJS.Platform = process.platform,
  ) {}

  /** 探测当前桌面平台可用的命令行采音后端 */
  async detectBackend(): Promise<MacRecorderBackend> {
    if (await this.hasCommand('rec')) return 'sox_rec';
    if (await this.hasCommand('ffmpeg')) {
      const desktopPlatform = resolveDesktopPlatform(this.platform);
      if (desktopPlatform === 'darwin') return 'ffmpeg_avfoundation';
      if (desktopPlatform === 'win32') return 'ffmpeg_dshow';
      return 'ffmpeg_pulse';
    }
    return 'none';
  }

  /** 录制指定时长的 16kHz 单声道 WAV 音频（自动清理临时文件） */
  async captureWav(durationSec = 4): Promise<MacMicCaptureResult> {
    const safeDuration = Math.max(1, Math.min(15, Math.round(durationSec)));
    const backend = await this.detectBackend();
    if (backend === 'none') {
      throw new Error(
        `未检测到桌面采音工具（sox \`rec\` 或 \`ffmpeg\`）。${getMicInstallHint(this.platform)}`,
      );
    }

    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-mic-'));
    const outputPath = path.join(tmpDir, 'capture.wav');
    const timeoutMs = (safeDuration + 6) * 1000;

    try {
      if (backend === 'sox_rec') {
        await this.runner(
          'rec',
          ['-q', '-r', '16000', '-c', '1', '-b', '16', outputPath, 'trim', '0', String(safeDuration)],
          timeoutMs,
        );
      } else {
        const inputArgs =
          backend === 'ffmpeg_avfoundation'
            ? ['-f', 'avfoundation', '-i', ':0']
            : backend === 'ffmpeg_dshow'
              ? ['-f', 'dshow', '-i', 'audio=default']
              : ['-f', 'pulse', '-i', 'default'];
        await this.runner(
          'ffmpeg',
          [
            '-y',
            ...inputArgs,
            '-t',
            String(safeDuration),
            '-ar',
            '16000',
            '-ac',
            '1',
            outputPath,
          ],
          timeoutMs,
        );
      }

      if (!fs.existsSync(outputPath)) {
        throw new Error('桌面麦克风采音未生成有效音频文件，请检查系统麦克风权限。');
      }
      const audioBuffer = fs.readFileSync(outputPath);
      if (audioBuffer.length === 0) {
        throw new Error('桌面麦克风采音结果为空，请检查系统麦克风权限。');
      }

      return {
        audioBuffer,
        mimeType: 'audio/wav',
        backend,
        durationSec: safeDuration,
      };
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  }

  private async hasCommand(name: string): Promise<boolean> {
    try {
      await this.runner(getCommandLookupBinary(this.platform), [name], 2_500);
      return true;
    } catch {
      return false;
    }
  }
}

async function defaultCommandRunner(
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
