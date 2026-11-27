import { execFile } from 'node:child_process';
import type { VoiceRuntimeConfig } from '../types.js';

/**
 * 桌面本地语音播报（默认遵守「办公静音仅字幕」，仅当显式关闭静音且开启 TTS 时才调用本机语音引擎）
 */
export class MacTtsSpeaker {
  constructor(
    private readonly config: VoiceRuntimeConfig,
    private readonly spawnSay: (voice: string, text: string) => void = defaultSayRunner,
  ) {}

  speakIfAllowed(text: string): boolean {
    if (this.config.silentSubtitleOnly || !this.config.ttsEnabled) {
      return false;
    }
    const trimmed = text.trim();
    if (!trimmed) return false;
    this.spawnSay(this.config.ttsVoice, trimmed);
    return true;
  }
}

function defaultSayRunner(voice: string, text: string): void {
  if (process.platform === 'darwin') {
    execFile('say', ['-v', voice, text], { timeout: 15_000 }, () => {
      // 播报失败不阻塞主链路
    });
    return;
  }
  if (process.platform === 'linux') {
    execFile('spd-say', [text], { timeout: 15_000 }, () => {
      // 未安装 spd-say 时静默忽略
    });
    return;
  }
  if (process.platform === 'win32') {
    const escaped = text.replaceAll("'", "''");
    const script =
      `Add-Type -AssemblyName System.Speech; ` +
      `$s = New-Object System.Speech.Synthesis.SpeechSynthesizer; ` +
      `$s.Speak('${escaped}')`;
    execFile(
      'powershell',
      ['-NoProfile', '-NonInteractive', '-Command', script],
      { timeout: 15_000 },
      () => {
        // 静默忽略
      },
    );
  }
}
