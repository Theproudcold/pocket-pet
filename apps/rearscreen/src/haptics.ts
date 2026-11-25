/**
 * 小米 17 Pro 妙享背屏触觉振动调度器
 * 真机环境通过自有 ContentProvider 触发 Android 原生线性马达（VibrationEffect），
 * 同时兼容浏览器 navigator.vibrate 与桌面模拟器的机身微脉冲可视化。
 */

export type RearHapticKind =
  | 'pet_tap'
  | 'combo_tick_t2'
  | 'combo_tick_t3'
  | 'combo_tick_t4'
  | 'combo_tick_t5'
  | 'pet_combo'
  | 'care_feed'
  | 'care_clean'
  | 'coin_drop'
  | 'hold_25'
  | 'hold_50'
  | 'hold_75'
  | 'hold_confirm'
  | 'decision_deny'
  | 'level_up';

export interface RearHapticProfile {
  label: string;
  timelineMs: number[];
  visualImpulse: 'soft' | 'medium' | 'strong';
}

export const REAR_HAPTIC_PROFILES: Record<RearHapticKind, RearHapticProfile> = {
  pet_tap: { label: '轻触抚摸', timelineMs: [16], visualImpulse: 'soft' },
  combo_tick_t2: { label: '连击升温', timelineMs: [20], visualImpulse: 'medium' },
  combo_tick_t3: { label: '琥珀连击', timelineMs: [24], visualImpulse: 'medium' },
  combo_tick_t4: { label: '窑火连击', timelineMs: [16, 26, 24], visualImpulse: 'strong' },
  combo_tick_t5: { label: '满格脉冲', timelineMs: [18, 22, 28], visualImpulse: 'strong' },
  pet_combo: { label: '连戳撒娇', timelineMs: [18, 46, 26], visualImpulse: 'medium' },
  care_feed: { label: '喂食满足', timelineMs: [16, 75, 24], visualImpulse: 'medium' },
  care_clean: { label: '轻抚顺毛', timelineMs: [14, 42, 18], visualImpulse: 'soft' },
  coin_drop: { label: '轻跃回弹', timelineMs: [14, 38, 18, 38, 26], visualImpulse: 'strong' },
  hold_25: { label: '轻戳反馈', timelineMs: [12], visualImpulse: 'soft' },
  hold_50: { label: '高危预备提示', timelineMs: [18], visualImpulse: 'medium' },
  hold_75: { label: '高危警示', timelineMs: [24], visualImpulse: 'medium' },
  hold_confirm: { label: '高危确认锁定', timelineMs: [30, 65, 24], visualImpulse: 'strong' },
  decision_deny: { label: '拒绝 / 取消', timelineMs: [20, 90, 14], visualImpulse: 'soft' },
  level_up: { label: '欢快起舞', timelineMs: [16, 44, 22, 44, 28, 56, 36], visualImpulse: 'strong' },
};

/** 按连击数选择递增触觉档位（与主屏 comboTapHapticFor 严格一致） */
export function rearComboHapticFor(comboCount: number): RearHapticKind {
  if (comboCount >= 99) return 'combo_tick_t5';
  if (comboCount >= 50) return 'combo_tick_t4';
  if (comboCount >= 25) return 'combo_tick_t3';
  if (comboCount >= 10) return 'combo_tick_t2';
  return 'pet_tap';
}

export interface RearHapticTelemetry {
  kind: RearHapticKind;
  label: string;
  timelineMs: number[];
  triggeredAt: number;
}

/** 常规单点与连击节拍最小间隔：高速连点既跟手又避免线性马达粘连发糊 */
const PET_TAP_MIN_GAP_MS = 55;
let lastPetTapAtMs = 0;

function isThrottledComboTick(kind: RearHapticKind): boolean {
  return (
    kind === 'pet_tap' ||
    kind === 'combo_tick_t2' ||
    kind === 'combo_tick_t3' ||
    kind === 'combo_tick_t4' ||
    kind === 'combo_tick_t5'
  );
}

export function triggerRearHaptic(
  kind: RearHapticKind,
  isMamlRuntime: boolean,
): RearHapticTelemetry {
  const profile = REAR_HAPTIC_PROFILES[kind];
  const nowMs = Date.now();

  // 仅对常规单点与连击节拍做节流；pet_combo / coin_drop / level_up 等里程碑无条件抢占
  if (isThrottledComboTick(kind)) {
    if (nowMs - lastPetTapAtMs < PET_TAP_MIN_GAP_MS) {
      return {
        kind,
        label: profile.label,
        timelineMs: profile.timelineMs,
        triggeredAt: nowMs,
      };
    }
    lastPetTapAtMs = nowMs;
  }

  if (isMamlRuntime) {
    window.maml?.putString?.('rear_haptic_pattern', kind);
    window.maml?.doAction('rear_haptic');
  } else if (typeof navigator !== 'undefined' && typeof navigator.vibrate === 'function') {
    navigator.vibrate(profile.timelineMs);
  }

  // 桌面 1:1 模拟器机身微脉冲回馈（让无物理马达的电脑端也能感受到触觉力度分级）
  const bezel = document.querySelector('.rear-bezel') as HTMLElement | null;
  if (bezel && !isMamlRuntime) {
    bezel.classList.remove('haptic-soft', 'haptic-medium', 'haptic-strong');
    void bezel.offsetWidth;
    bezel.classList.add(`haptic-${profile.visualImpulse}`);
  }

  return {
    kind,
    label: profile.label,
    timelineMs: profile.timelineMs,
    triggeredAt: Date.now(),
  };
}
