/**
 * 小米 17 Pro 妙享背屏方向 A「温润窑瓷微声」纯 Web Audio API 物理模态合成器
 *
 * 设计红线：
 * 1. 零 Base64 WAV 资产内联，保持 `vite-plugin-singlefile` 单文件极轻量离线构建；
 * 2. 与 `scripts/build-sound-assets.py` 共用同一套白瓷 / 暖琥珀陶铃 / 温润木石模态与五声音阶；
 * 3. 真机 MAML 运行时默认静音（不干扰锁屏伴随体验），桌面 1:1 模拟器默认开启并支持一键开关。
 */

import type { RearHapticKind } from './haptics.js';

export type RearSoundCue =
  | RearHapticKind
  | 'decision_arrive'
  | 'decision_high_risk'
  | 'sick_shiver'
  | 'sync_pulse';

export interface RearSoundTelemetry {
  cue: RearSoundCue;
  label: string;
  played: boolean;
  triggeredAt: number;
}

interface ModalPartial {
  ratio: number;
  relAmp: number;
  decayMul: number;
}

const CERAMIC_MODES: readonly ModalPartial[] = [
  { ratio: 1.0, relAmp: 1.0, decayMul: 1.0 },
  { ratio: 2.756, relAmp: 0.28, decayMul: 0.48 },
  { ratio: 5.404, relAmp: 0.08, decayMul: 0.22 },
];

const KILN_BELL_MODES: readonly ModalPartial[] = [
  { ratio: 1.0, relAmp: 1.0, decayMul: 1.0 },
  { ratio: 2.0, relAmp: 0.36, decayMul: 0.68 },
  { ratio: 3.012, relAmp: 0.14, decayMul: 0.42 },
];

const WARM_WOOD_MODES: readonly ModalPartial[] = [
  { ratio: 1.0, relAmp: 1.0, decayMul: 1.0 },
  { ratio: 1.585, relAmp: 0.32, decayMul: 0.42 },
  { ratio: 2.91, relAmp: 0.09, decayMul: 0.2 },
];

const WATER_GLAZE_MODES: readonly ModalPartial[] = [
  { ratio: 1.0, relAmp: 1.0, decayMul: 1.0 },
  { ratio: 2.004, relAmp: 0.24, decayMul: 0.6 },
  { ratio: 3.48, relAmp: 0.09, decayMul: 0.32 },
];

export const REAR_SOUND_LABELS: Record<RearSoundCue, string> = {
  pet_tap: '轻触瓷音',
  combo_tick_t2: '连击升温',
  combo_tick_t3: '琥珀连击',
  combo_tick_t4: '窑火连击',
  combo_tick_t5: '满格清响',
  pet_combo: '连戳撒娇',
  care_feed: '喂食满足',
  care_clean: '水釉清洁',
  coin_drop: '金币落袋',
  hold_25: '蓄力刻度·轻',
  hold_50: '蓄力刻度·中',
  hold_75: '蓄力刻度·强',
  hold_confirm: '高危确认锁定',
  decision_arrive: '待拍板轻唤',
  decision_high_risk: '高危双叩警示',
  decision_deny: '拒绝与取消',
  sick_shiver: '虚弱轻颤',
  level_up: '成长晋级清响',
  sync_pulse: '跨端连线握手',
};

const TAP_MIN_GAP_MS = 55;
let lastTapAtMs = 0;
let simulatorSoundEnabled = true;
let mamlSoundEnabled = false;
let masterVolume = 0.68;
let sharedAudioContext: AudioContext | null = null;
let lastSoundTelemetry: RearSoundTelemetry | null = null;

function isThrottledCue(cue: RearSoundCue): boolean {
  return (
    cue === 'pet_tap' ||
    cue === 'combo_tick_t2' ||
    cue === 'combo_tick_t3' ||
    cue === 'combo_tick_t4' ||
    cue === 'combo_tick_t5'
  );
}

export function isRearSoundEnabled(isMamlRuntime: boolean): boolean {
  return isMamlRuntime ? mamlSoundEnabled : simulatorSoundEnabled;
}

export function setRearSoundEnabled(enabled: boolean, isMamlRuntime = false): void {
  if (isMamlRuntime) {
    mamlSoundEnabled = enabled;
  } else {
    simulatorSoundEnabled = enabled;
  }
}

export function setRearSoundVolume(volume: number): void {
  if (Number.isFinite(volume)) {
    masterVolume = Math.max(0.15, Math.min(1.0, volume));
  }
}

export function getRearSoundVolume(): number {
  return masterVolume;
}

export function getLastRearSoundTelemetry(): RearSoundTelemetry | null {
  return lastSoundTelemetry;
}

/** 仅供单元测试复位模块内部节流与开关状态 */
export function resetRearSoundStateForTests(): void {
  lastTapAtMs = 0;
  simulatorSoundEnabled = true;
  mamlSoundEnabled = false;
  masterVolume = 0.68;
  lastSoundTelemetry = null;
}

function resolveAudioContext(): AudioContext | null {
  if (typeof window === 'undefined') return null;
  const AudioCtx =
    window.AudioContext ||
    (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext;
  if (!AudioCtx) return null;
  if (!sharedAudioContext) {
    try {
      sharedAudioContext = new AudioCtx();
    } catch {
      return null;
    }
  }
  if (sharedAudioContext.state === 'suspended') {
    sharedAudioContext.resume().catch(() => {
      // 浏览器首次手势前自动忽略挂起状态
    });
  }
  return sharedAudioContext;
}

function scheduleModalStrike(
  ctx: AudioContext,
  offsetSec: number,
  baseHz: number,
  amp: number,
  decaySec: number,
  modes: readonly ModalPartial[],
  glide = 0,
): void {
  const t0 = ctx.currentTime + offsetSec;
  const master = ctx.createGain();
  // 峰值锁定柔和上限，保持与主屏 WAV -6 dBFS 一致
  const peak = Math.max(0.0002, amp * masterVolume * 0.42);
  master.gain.setValueAtTime(0.0001, t0);
  master.gain.linearRampToValueAtTime(peak, t0 + 0.004);
  master.gain.exponentialRampToValueAtTime(0.0001, t0 + decaySec * 4.5);
  master.connect(ctx.destination);

  for (const mode of modes) {
    const osc = ctx.createOscillator();
    const partGain = ctx.createGain();
    osc.type = 'sine';
    const targetHz = baseHz * mode.ratio;
    osc.frequency.setValueAtTime(targetHz * (1 - glide), t0);
    if (glide !== 0) {
      osc.frequency.exponentialRampToValueAtTime(targetHz, t0 + 0.028);
    }
    const stopDur = Math.max(0.035, decaySec * mode.decayMul * 4.2);
    partGain.gain.setValueAtTime(mode.relAmp, t0);
    partGain.gain.exponentialRampToValueAtTime(0.0001, t0 + stopDur);
    osc.connect(partGain);
    partGain.connect(master);
    osc.start(t0);
    osc.stop(t0 + stopDur + 0.01);
  }
}

function synthesizeCue(ctx: AudioContext, cue: RearSoundCue): void {
  switch (cue) {
    case 'pet_tap':
      scheduleModalStrike(ctx, 0, 523.25, 0.9, 0.032, CERAMIC_MODES, 0.025);
      break;
    case 'combo_tick_t2':
      scheduleModalStrike(ctx, 0, 587.33, 0.9, 0.034, CERAMIC_MODES, 0.03);
      break;
    case 'combo_tick_t3':
      scheduleModalStrike(ctx, 0, 659.25, 0.92, 0.036, CERAMIC_MODES, 0.03);
      break;
    case 'combo_tick_t4':
      scheduleModalStrike(ctx, 0, 783.99, 0.88, 0.034, CERAMIC_MODES, 0.03);
      scheduleModalStrike(ctx, 0.044, 880.0, 0.72, 0.038, KILN_BELL_MODES, 0.02);
      break;
    case 'combo_tick_t5':
      scheduleModalStrike(ctx, 0, 880.0, 0.9, 0.036, CERAMIC_MODES, 0.03);
      scheduleModalStrike(ctx, 0.042, 987.77, 0.75, 0.042, KILN_BELL_MODES, 0.02);
      scheduleModalStrike(ctx, 0.056, 1318.51, 0.52, 0.058, KILN_BELL_MODES, 0.01);
      break;
    case 'pet_combo':
      scheduleModalStrike(ctx, 0, 659.25, 0.78, 0.044, CERAMIC_MODES, 0.045);
      scheduleModalStrike(ctx, 0.068, 880.0, 0.92, 0.062, KILN_BELL_MODES, 0.035);
      break;
    case 'care_feed':
      scheduleModalStrike(ctx, 0, 440.0, 0.76, 0.032, WARM_WOOD_MODES, 0.02);
      scheduleModalStrike(ctx, 0.095, 587.33, 0.84, 0.038, CERAMIC_MODES, 0.04);
      scheduleModalStrike(ctx, 0.165, 659.25, 0.62, 0.048, KILN_BELL_MODES, 0.02);
      break;
    case 'care_clean':
      scheduleModalStrike(ctx, 0, 783.99, 0.66, 0.036, WATER_GLAZE_MODES, 0.09);
      scheduleModalStrike(ctx, 0.058, 1046.5, 0.76, 0.05, WATER_GLAZE_MODES, 0.07);
      scheduleModalStrike(ctx, 0.125, 1318.51, 0.56, 0.066, KILN_BELL_MODES, 0.03);
      break;
    case 'coin_drop':
      scheduleModalStrike(ctx, 0, 783.99, 0.74, 0.038, KILN_BELL_MODES, 0.015);
      scheduleModalStrike(ctx, 0.054, 987.77, 0.8, 0.046, KILN_BELL_MODES, 0.015);
      scheduleModalStrike(ctx, 0.108, 1174.66, 0.92, 0.074, KILN_BELL_MODES, 0.01);
      break;
    case 'hold_25':
      scheduleModalStrike(ctx, 0, 349.23, 0.85, 0.02, WARM_WOOD_MODES, 0.015);
      break;
    case 'hold_50':
      scheduleModalStrike(ctx, 0, 440.0, 0.85, 0.022, WARM_WOOD_MODES, 0.015);
      break;
    case 'hold_75':
      scheduleModalStrike(ctx, 0, 523.25, 0.88, 0.024, WARM_WOOD_MODES, 0.015);
      break;
    case 'hold_confirm':
      scheduleModalStrike(ctx, 0, 261.63, 0.82, 0.045, WARM_WOOD_MODES);
      scheduleModalStrike(ctx, 0.078, 523.25, 0.86, 0.08, KILN_BELL_MODES);
      scheduleModalStrike(ctx, 0.084, 783.99, 0.56, 0.09, KILN_BELL_MODES);
      break;
    case 'decision_arrive':
      scheduleModalStrike(ctx, 0, 523.25, 0.74, 0.068, KILN_BELL_MODES);
      scheduleModalStrike(ctx, 0.115, 783.99, 0.88, 0.095, KILN_BELL_MODES);
      break;
    case 'decision_high_risk':
      scheduleModalStrike(ctx, 0, 329.63, 0.86, 0.056, WARM_WOOD_MODES);
      scheduleModalStrike(ctx, 0.115, 246.94, 0.92, 0.082, WARM_WOOD_MODES);
      scheduleModalStrike(ctx, 0.115, 493.88, 0.28, 0.056, CERAMIC_MODES);
      break;
    case 'decision_deny':
      scheduleModalStrike(ctx, 0, 293.66, 0.78, 0.034, WARM_WOOD_MODES, -0.03);
      scheduleModalStrike(ctx, 0.088, 220.0, 0.72, 0.044, WARM_WOOD_MODES, -0.02);
      break;
    case 'sick_shiver':
      scheduleModalStrike(ctx, 0, 220.0, 0.62, 0.038, CERAMIC_MODES, -0.025);
      scheduleModalStrike(ctx, 0.105, 207.65, 0.56, 0.05, CERAMIC_MODES, -0.02);
      break;
    case 'level_up':
      scheduleModalStrike(ctx, 0.0, 523.25, 0.66, 0.085, KILN_BELL_MODES, 0.01);
      scheduleModalStrike(ctx, 0.088, 659.25, 0.72, 0.095, KILN_BELL_MODES, 0.01);
      scheduleModalStrike(ctx, 0.172, 783.99, 0.78, 0.11, KILN_BELL_MODES, 0.01);
      scheduleModalStrike(ctx, 0.258, 880.0, 0.8, 0.12, KILN_BELL_MODES, 0.01);
      scheduleModalStrike(ctx, 0.352, 1046.5, 0.94, 0.175, KILN_BELL_MODES, 0.01);
      scheduleModalStrike(ctx, 0.36, 1567.98, 0.28, 0.165, KILN_BELL_MODES);
      break;
    case 'sync_pulse':
      scheduleModalStrike(ctx, 0, 783.99, 0.64, 0.044, KILN_BELL_MODES);
      scheduleModalStrike(ctx, 0.072, 1046.5, 0.76, 0.066, KILN_BELL_MODES);
      break;
  }
}

/** 触发背屏方向 A 窑瓷微声；遵循 55ms 连击防粘连节流与真机 MAML 默认静默红线 */
export function triggerRearSound(
  cue: RearSoundCue,
  isMamlRuntime: boolean,
  nowMs: number = Date.now(),
): RearSoundTelemetry {
  const label = REAR_SOUND_LABELS[cue];
  if (!isRearSoundEnabled(isMamlRuntime)) {
    const skipped: RearSoundTelemetry = {
      cue,
      label,
      played: false,
      triggeredAt: nowMs,
    };
    return skipped;
  }

  if (isThrottledCue(cue)) {
    if (nowMs - lastTapAtMs < TAP_MIN_GAP_MS) {
      return { cue, label, played: false, triggeredAt: nowMs };
    }
    lastTapAtMs = nowMs;
  }

  const ctx = resolveAudioContext();
  if (ctx) {
    synthesizeCue(ctx, cue);
  }

  const telemetry: RearSoundTelemetry = {
    cue,
    label,
    played: ctx !== null,
    triggeredAt: nowMs,
  };
  lastSoundTelemetry = telemetry;
  return telemetry;
}
