import { describe, expect, it } from 'vitest';
import {
  COMBO_BADGE_MIN_COUNT,
  comboCelebrationFor,
  comboTierFor,
  comboWindowMsFor,
  shouldSettlePetTap,
} from '../src/combo.js';

describe('背屏连击阶梯规则', () => {
  it('×2 起显示角标，×99 后不截断继续累计', () => {
    expect(COMBO_BADGE_MIN_COUNT).toBe(2);
    expect(comboTierFor(2)).toBe(1);
    expect(comboTierFor(9)).toBe(1);
    expect(comboTierFor(10)).toBe(2);
    expect(comboTierFor(24)).toBe(2);
    expect(comboTierFor(25)).toBe(3);
    expect(comboTierFor(49)).toBe(3);
    expect(comboTierFor(50)).toBe(4);
    expect(comboTierFor(98)).toBe(4);
    expect(comboTierFor(99)).toBe(5);
    expect(comboTierFor(100)).toBe(5);
    expect(comboTierFor(128)).toBe(5);
  });

  it('动态窗口随档位收紧：1400 / 1250 / 1100ms', () => {
    expect(comboWindowMsFor(2)).toBe(1400);
    expect(comboWindowMsFor(9)).toBe(1400);
    expect(comboWindowMsFor(10)).toBe(1250);
    expect(comboWindowMsFor(29)).toBe(1250);
    expect(comboWindowMsFor(30)).toBe(1100);
    expect(comboWindowMsFor(128)).toBe(1100);
  });

  it('收益结算节流：前 3 击 + 里程碑 + 满 99 后每 50 击', () => {
    const settled = [1, 2, 3, 10, 25, 50, 99, 100, 150, 200];
    for (const count of settled) {
      expect(shouldSettlePetTap(count), `×${count} 应结算`).toBe(true);
    }
    for (const count of [4, 5, 9, 11, 20, 24, 26, 49, 51, 98, 101, 128]) {
      expect(shouldSettlePetTap(count), `×${count} 不应结算`).toBe(false);
    }
  });

  it('五档庆祝节奏与主屏一致', () => {
    expect(comboCelebrationFor(10)).toBe('warm_hop');
    expect(comboCelebrationFor(20)).toBe('warm_hop');
    expect(comboCelebrationFor(25)).toBe('spark_burst');
    expect(comboCelebrationFor(30)).toBe('spark_burst');
    expect(comboCelebrationFor(40)).toBe('spark_burst');
    expect(comboCelebrationFor(50)).toBe('ring_spin');
    expect(comboCelebrationFor(90)).toBe('ring_spin');
    expect(comboCelebrationFor(99)).toBe('full_glow');
    expect(comboCelebrationFor(100)).toBe('full_glow');
    expect(comboCelebrationFor(150)).toBe('full_glow');
    expect(comboCelebrationFor(45)).toBe('none');
    expect(comboCelebrationFor(98)).toBe('none');
  });
});
