import { beforeEach, describe, expect, it } from 'vitest';
import {
  getLastRearSoundTelemetry,
  getRearSoundVolume,
  isRearSoundEnabled,
  REAR_SOUND_LABELS,
  resetRearSoundStateForTests,
  setRearSoundEnabled,
  setRearSoundVolume,
  triggerRearSound,
  type RearSoundCue,
} from '../src/sound.js';

describe('rearscreen 方向 A 窑瓷微声合成器规则', () => {
  beforeEach(() => {
    resetRearSoundStateForTests();
  });

  it('覆盖全部 19 组语义音色中文标签', () => {
    const expectedCues: RearSoundCue[] = [
      'pet_tap',
      'combo_tick_t2',
      'combo_tick_t3',
      'combo_tick_t4',
      'combo_tick_t5',
      'pet_combo',
      'care_feed',
      'care_clean',
      'coin_drop',
      'hold_25',
      'hold_50',
      'hold_75',
      'hold_confirm',
      'decision_arrive',
      'decision_high_risk',
      'decision_deny',
      'sick_shiver',
      'level_up',
      'sync_pulse',
    ];
    for (const cue of expectedCues) {
      expect(REAR_SOUND_LABELS[cue]).toBeTruthy();
    }
  });

  it('真机 MAML 运行时默认静音，桌面 1:1 模拟器默认开启', () => {
    expect(isRearSoundEnabled(true)).toBe(false);
    expect(isRearSoundEnabled(false)).toBe(true);

    const mamlResult = triggerRearSound('pet_tap', true, 1000);
    expect(mamlResult.played).toBe(false);
    expect(getLastRearSoundTelemetry()).toBeNull();
  });

  it('55ms 内高速连击单点受节流，里程碑音色无条件抢占且无 AudioContext 时安全降级', () => {
    const first = triggerRearSound('pet_tap', false, 1000);
    expect(first.cue).toBe('pet_tap');
    // Node 无头测试环境无 window.AudioContext，played=false 但应记录遥测且不抛错
    expect(getLastRearSoundTelemetry()?.cue).toBe('pet_tap');

    // 20ms 后再次单点应被节流，不刷新最后遥测时间戳
    const throttled = triggerRearSound('combo_tick_t2', false, 1020);
    expect(throttled.played).toBe(false);
    expect(getLastRearSoundTelemetry()?.triggeredAt).toBe(1000);

    // 里程碑音色不受 55ms 节流限制
    triggerRearSound('level_up', false, 1025);
    expect(getLastRearSoundTelemetry()?.cue).toBe('level_up');
    expect(getLastRearSoundTelemetry()?.triggeredAt).toBe(1025);
  });

  it('支持模拟器开关与音量安全钳位（0.15 ~ 1.0）', () => {
    setRearSoundEnabled(false, false);
    expect(isRearSoundEnabled(false)).toBe(false);
    triggerRearSound('coin_drop', false, 2000);
    expect(getLastRearSoundTelemetry()).toBeNull();

    setRearSoundVolume(0.02);
    expect(getRearSoundVolume()).toBe(0.15);
    setRearSoundVolume(2.5);
    expect(getRearSoundVolume()).toBe(1.0);
  });
});
