import type { BridgeConfig, SttProviderKind, VoiceIntentResult } from '../types.js';
import type { BridgeStore } from '../store.js';
import { VoiceIntentRouter } from './intentRouter.js';
import { MacMicRecorder, type MacRecorderBackend } from './micRecorder.js';
import { createSttProvider, type SttProvider } from './sttProvider.js';
import { MacTtsSpeaker } from './ttsProvider.js';

export interface VoiceUtteranceInput {
  text?: string;
  audioBase64?: string;
  mimeType?: string;
  route?: 'mac_mic' | 'phone_mic';
  petName?: string;
}

export interface VoiceUtteranceOutcome {
  transcript: string;
  intent: VoiceIntentResult;
  sttProvider?: SttProviderKind;
  ttsSpoken: boolean;
}

export interface MacMicCaptureOutcome extends VoiceUtteranceOutcome {
  backend: string;
  durationSec: number;
}

export interface VoiceCapabilitiesProbe {
  recorderBackend: MacRecorderBackend;
  canCaptureMacMic: boolean;
  mlxWhisperAvailable: boolean;
}

const CAPABILITY_CACHE_TTL_MS = 10_000;

/**
 * 语音业务编排管线：统一承担 Mac 采音、STT 转写、LLM/规则意图分流、安全执行决策与可选 TTS，
 * 并缓存本机外部命令（sox/ffmpeg/mlx-whisper）探测结果，供 HTTP 与 WebSocket 共用。
 */
export class VoicePipeline {
  private readonly config: BridgeConfig;
  private readonly store: BridgeStore;
  private readonly intentRouter: VoiceIntentRouter;
  private readonly ttsSpeaker: MacTtsSpeaker;
  private readonly micRecorder: MacMicRecorder;
  private customSttProvider?: SttProvider;
  private cachedProbe: { value: VoiceCapabilitiesProbe; expiresAt: number } | null = null;

  constructor(options: {
    config: BridgeConfig;
    store: BridgeStore;
    sttProvider?: SttProvider;
    intentRouter?: VoiceIntentRouter;
    ttsSpeaker?: MacTtsSpeaker;
    micRecorder?: MacMicRecorder;
  }) {
    this.config = options.config;
    this.store = options.store;
    this.customSttProvider = options.sttProvider;
    this.intentRouter =
      options.intentRouter ??
      new VoiceIntentRouter(options.config.llm, fetch, (reason) => {
        this.store.appendLog('warn', 'voice', 'LLM 意图分流已降级为离线规则', {
          reason,
        });
      });
    this.ttsSpeaker = options.ttsSpeaker ?? new MacTtsSpeaker(options.config.voice);
    this.micRecorder = options.micRecorder ?? new MacMicRecorder();
  }

  /** 切换 STT 引擎时清除注入的自定义 Provider 与能力缓存 */
  invalidateSttOverride(): void {
    this.customSttProvider = undefined;
    this.cachedProbe = null;
  }

  /** 探测 Mac 采音后端与本地 mlx-whisper 可用性（带短时缓存，避免诊断接口高频 fork） */
  async probeCapabilities(forceRefresh = false): Promise<VoiceCapabilitiesProbe> {
    const now = Date.now();
    if (!forceRefresh && this.cachedProbe && this.cachedProbe.expiresAt > now) {
      return this.cachedProbe.value;
    }
    const [recorderBackend, mlxWhisperAvailable] = await Promise.all([
      this.micRecorder.detectBackend(),
      (this.customSttProvider && this.config.stt.provider === 'mlx_whisper'
        ? this.customSttProvider.isAvailable()
        : createSttProvider({ ...this.config.stt, provider: 'mlx_whisper' }).isAvailable()
      ).catch(() => false),
    ]);
    const value: VoiceCapabilitiesProbe = {
      recorderBackend,
      canCaptureMacMic: recorderBackend !== 'none',
      mlxWhisperAvailable,
    };
    this.cachedProbe = { value, expiresAt: now + CAPABILITY_CACHE_TTL_MS };
    return value;
  }

  /** 统一处理语音转写/文本输入 -> 意图分流 -> 安全执行决策 -> 广播字幕与可选 TTS */
  async handleUtterance(input: VoiceUtteranceInput): Promise<VoiceUtteranceOutcome> {
    const route = input.route ?? this.config.voice.preferredRoute;
    let transcript = (input.text ?? '').trim();
    let usedSttProvider: SttProviderKind | undefined;

    if (!transcript && input.audioBase64) {
      this.store.updateVoiceState({
        status: 'listening',
        route,
        silentSubtitleOnly: this.config.voice.silentSubtitleOnly,
        transcript: '正在转写语音…',
      });
      const stt = this.customSttProvider ?? createSttProvider(this.config.stt);
      let sttResult;
      try {
        sttResult = await stt.transcribe({
          audioBuffer: Buffer.from(input.audioBase64, 'base64'),
          mimeType: input.mimeType,
        });
      } catch (err) {
        this.store.appendLog('error', 'voice', 'STT 语音转写失败', {
          provider: this.config.stt.provider,
          route,
          error: err instanceof Error ? err.message : String(err),
        });
        throw err;
      }
      transcript = sttResult.text;
      usedSttProvider = sttResult.provider;
    }

    this.store.updateVoiceState({
      status: 'thinking',
      route,
      silentSubtitleOnly: this.config.voice.silentSubtitleOnly,
      transcript,
    });

    const intent = await this.intentRouter.route({
      utterance: transcript,
      pendingDecisions: this.store.listPendingDecisions(),
      petName: input.petName,
    });

    // 若意图为低/中风险审批、拒绝或方案选择，直接完成决策闭环；高危/极高危已被 intentRouter 降级为 note
    if (
      intent.intent === 'decision' &&
      (intent.action === 'approve' || intent.action === 'deny' || intent.action === 'select')
    ) {
      const outcome =
        intent.action === 'approve'
          ? 'approved'
          : intent.action === 'deny'
            ? 'denied'
            : 'selected';
      this.store.resolveDecision({
        decisionId: intent.decisionId,
        outcome,
        selectedOptionId: intent.optionId,
        voiceNote: intent.note ?? transcript,
        resolvedFrom: route === 'mac_mic' ? 'mac' : 'mobile_app',
        resolvedAt: Date.now(),
      });
    }

    const ttsSpoken = this.ttsSpeaker.speakIfAllowed(intent.replyText);
    this.store.updateVoiceState(
      {
        status: ttsSpoken ? 'speaking' : 'idle',
        route,
        silentSubtitleOnly: this.config.voice.silentSubtitleOnly,
        transcript,
        replyText: intent.replyText,
      },
      intent,
    );

    return {
      transcript,
      intent,
      sttProvider: usedSttProvider,
      ttsSpoken,
    };
  }

  /** 统一执行 Mac 麦克风实采 -> STT -> 意图分流（HTTP 与 WS 共用） */
  async handleMacMicCapture(input: {
    durationSec?: number;
    petName?: string;
  }): Promise<MacMicCaptureOutcome> {
    const durationSec =
      typeof input.durationSec === 'number' && Number.isFinite(input.durationSec)
        ? input.durationSec
        : 4;
    this.store.updateVoiceState({
      status: 'listening',
      route: 'mac_mic',
      silentSubtitleOnly: this.config.voice.silentSubtitleOnly,
      transcript: '正在通过 Mac 麦克风收音…',
    });
    let capture;
    try {
      capture = await this.micRecorder.captureWav(durationSec);
    } catch (err) {
      this.store.appendLog('error', 'voice', 'Mac 麦克风采音失败', {
        durationSec,
        error: err instanceof Error ? err.message : String(err),
      });
      throw err;
    }
    const outcome = await this.handleUtterance({
      audioBase64: capture.audioBuffer.toString('base64'),
      mimeType: capture.mimeType,
      route: 'mac_mic',
      petName: input.petName,
    });
    return {
      backend: capture.backend,
      durationSec: capture.durationSec,
      ...outcome,
    };
  }
}
