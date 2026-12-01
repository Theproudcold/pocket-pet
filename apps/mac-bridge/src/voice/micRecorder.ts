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
 * 解析 FFmpeg `-list_devices true -f dshow -i dummy` 输出中的音频输入设备名。
 * 兼容新版 FFmpeg（行尾带 `(audio)` / `(video)` / `(none)` 标签）与旧版分区头格式（`DirectShow audio devices`），
 * 自动过滤视频设备与 `Alternative name` 别名并保持去重顺序。
 */
export function parseDirectShowAudioDevices(output: string): string[] {
  if (!output) return [];
  const devices: string[] = [];
  const seen = new Set<string>();
  let section: 'unknown' | 'video' | 'audio' = 'unknown';

  for (const rawLine of output.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) continue;
    if (/DirectShow video devices/i.test(line)) {
      section = 'video';
      continue;
    }
    if (/DirectShow audio devices/i.test(line)) {
      section = 'audio';
      continue;
    }
    if (/\bAlternative name\b/i.test(line)) {
      continue;
    }

    const match = line.match(/^(?:\[[^\]]+\]\s*)?"(.+?)"(?:\s*\(([^)]+)\))?\s*$/);
    if (!match) continue;

    const deviceName = match[1]?.trim() ?? '';
    if (!deviceName) continue;

    const tag = match[2]?.trim().toLowerCase();
    const isAudio = tag
      ? tag.split(',').some((part) => part.trim() === 'audio')
      : section === 'audio';
    if (!isAudio) continue;

    if (!seen.has(deviceName)) {
      seen.add(deviceName);
      devices.push(deviceName);
    }
  }

  return devices;
}

/**
 * 桌面实时麦克风采音器（零额外原生依赖，跨 macOS / Windows / Linux 自动探测 sox `rec` 或 `ffmpeg`）。
 * 采集 16kHz 单声道 WAV 后直接送入可插拔 STT（云端 Whisper / 本地 mlx-whisper）。
 */
export class MacMicRecorder {
  private cachedDirectShowDevice: string | null | undefined = undefined;

  constructor(
    private readonly runner: CommandRunner = defaultCommandRunner,
    private readonly platform: NodeJS.Platform = process.platform,
    private readonly env: NodeJS.ProcessEnv = process.env,
  ) {}

  /** 清空缓存的 Windows DirectShow 音频输入设备（支持热插拔后重新探测） */
  clearDeviceCache(): void {
    this.cachedDirectShowDevice = undefined;
  }

  /**
   * 解析 Windows DirectShow 音频输入设备名称：
   * 1. 优先读取 `POCKET_PET_WIN_AUDIO_DEVICE` 环境变量（兼容是否带 `audio=` 前缀）；
   * 2. 命中进程内探测缓存；
   * 3. 否则执行 `ffmpeg -hide_banner -list_devices true -f dshow -i dummy` 并提取首个可用音频输入设备。
   */
  async resolveDirectShowAudioDevice(forceRefresh = false): Promise<string | null> {
    const envDevice = this.getEnvDirectShowDevice();
    if (envDevice) {
      return envDevice;
    }
    if (!forceRefresh && this.cachedDirectShowDevice !== undefined) {
      return this.cachedDirectShowDevice;
    }

    let combinedOutput = '';
    try {
      const { stdout, stderr } = await this.runner(
        'ffmpeg',
        ['-hide_banner', '-list_devices', 'true', '-f', 'dshow', '-i', 'dummy'],
        5_000,
      );
      combinedOutput = `${stdout}\n${stderr}`;
    } catch (err) {
      // FFmpeg 以 `-i dummy` 枚举设备时常返回非零退出码，真实设备清单位于 stderr
      if (err && typeof err === 'object') {
        const stdout =
          'stdout' in err && typeof (err as { stdout?: unknown }).stdout === 'string'
            ? (err as { stdout: string }).stdout
            : '';
        const stderr =
          'stderr' in err && typeof (err as { stderr?: unknown }).stderr === 'string'
            ? (err as { stderr: string }).stderr
            : '';
        combinedOutput = `${stdout}\n${stderr}`;
      }
    }

    const devices = parseDirectShowAudioDevices(combinedOutput);
    this.cachedDirectShowDevice = devices[0] ?? null;
    return this.cachedDirectShowDevice;
  }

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

    const usedEnvWinDevice =
      backend === 'ffmpeg_dshow' && this.getEnvDirectShowDevice() !== null;
    let dshowDevice: string | null = null;
    if (backend === 'ffmpeg_dshow') {
      dshowDevice = await this.resolveDirectShowAudioDevice();
      if (!dshowDevice) {
        this.clearDeviceCache();
        throw new Error(
          '未检测到可用的 Windows 音频输入设备（DirectShow）。请检查系统麦克风连接与隐私权限，或设置环境变量 POCKET_PET_WIN_AUDIO_DEVICE 指定设备名称。',
        );
      }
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
              ? ['-f', 'dshow', '-i', `audio=${dshowDevice}`]
              : ['-f', 'pulse', '-i', 'default'];
        try {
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
        } catch (err) {
          if (backend === 'ffmpeg_dshow' && !usedEnvWinDevice) {
            this.clearDeviceCache();
          }
          throw err;
        }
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

  private getEnvDirectShowDevice(): string | null {
    const raw = this.env.POCKET_PET_WIN_AUDIO_DEVICE?.trim();
    if (!raw) return null;
    const stripped = raw.replace(/^audio=/i, '').trim();
    return stripped || null;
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
