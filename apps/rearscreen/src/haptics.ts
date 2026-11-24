/**
 * 小米 17 Pro 妙享背屏触觉振动调度器
 * 真机环境通过自有 ContentProvider 触发 Android 原生线性马达（VibrationEffect），
 * 同时兼容浏览器 navigator.vibrate 与桌面模拟器的机身微脉冲可视化。
 */

export type RearHapticKind =
  | 'pet_tap'
  | 'pet_combo'
  | 'care_feed'
  | 'care_clean'
  | 'coin_drop'
  | 'hold_25'
  | 'hold_50'
  | 'hold_75'
  | 'hold_confirm'
  | 'decision_deny';

export interface RearHapticProfile {
  label: string;
  timelineMs: number[];
  visualImpulse: 'soft' | 'medium' | 'strong';
}

export const REAR_HAPTIC_PROFILES: Record<RearHapticKind, RearHapticProfile> = {
  pet_tap: { label: '轻触抚摸', timelineMs: [12], visualImpulse: 'soft' },
  pet_combo: { label: '连戳撒娇', timelineMs: [10, 55, 14], visualImpulse: 'medium' },
  care_feed: { label: '喂食满足', timelineMs: [14, 80, 22], visualImpulse: 'medium' },
  care_clean: { label: '深度清洁', timelineMs: [10, 45, 12], visualImpulse: 'soft' },
  coin_drop: { label: '金币入袋', timelineMs: [8, 42, 8, 42, 12], visualImpulse: 'medium' },
  hold_25: { label: '蓄力 25%', timelineMs: [8], visualImpulse: 'soft' },
  hold_50: { label: '蓄力 50%', timelineMs: [14], visualImpulse: 'medium' },
  hold_75: { label: '蓄力 75%', timelineMs: [20], visualImpulse: 'medium' },
  hold_confirm: { label: '高危确认锁定', timelineMs: [28, 70, 20], visualImpulse: 'strong' },
  decision_deny: { label: '拒绝 / 取消', timelineMs: [18, 95, 10], visualImpulse: 'soft' },
};

export interface RearHapticTelemetry {
  kind: RearHapticKind;
  label: string;
  timelineMs: number[];
  triggeredAt: number;
}

export function triggerRearHaptic(
  kind: RearHapticKind,
  isMamlRuntime: boolean,
): RearHapticTelemetry {
  const profile = REAR_HAPTIC_PROFILES[kind];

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
