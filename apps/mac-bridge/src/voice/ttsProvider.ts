import { execFile } from 'node:child_process';
import type { VoiceRuntimeConfig } from '../types.js';

/**
 * Mac 本地语音播报（默认遵守「办公静音仅字幕」，仅当显式关闭静音且开启 TTS 时才调用 macOS `say`）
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
  if (process.platform !== 'darwin') return;
  execFile('say', ['-v', voice, text], { timeout: 15_000 }, () => {
    // 播报失败不阻塞主链路
  });
}
