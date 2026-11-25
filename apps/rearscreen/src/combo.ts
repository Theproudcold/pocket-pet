/**
 * 小米 17 Pro 妙享背屏 · 连击阶梯规则（与主屏 Flutter 同名函数逐项一致）
 *
 * 纯函数模块，不触碰 DOM 与宿主桥接，便于单元测试锁定双端节奏与节流语义。
 */

/** 连击视觉档位 T1 ~ T5 */
export type ComboTier = 1 | 2 | 3 | 4 | 5;

/** 连击角标从第 2 击开始浮现，第 1 击维持分部位反应与常态大留白 */
export const COMBO_BADGE_MIN_COUNT = 2;

/** 五档庆祝类型（只用暖琥珀与象牙色，不做页游彩虹特效） */
export type ComboCelebration =
  | 'none'
  | 'warm_hop'
  | 'spark_burst'
  | 'ring_spin'
  | 'full_glow';

/** 按点击次数取档位：×2 起 T1，×10 进 T2，×25 进 T3，×50 进 T4，×99 起 T5 */
export function comboTierFor(count: number): ComboTier {
  if (count >= 99) return 5;
  if (count >= 50) return 4;
  if (count >= 25) return 3;
  if (count >= 10) return 2;
  return 1;
}

/** 动态连击窗口：档位越高节奏越紧，超时即柔和淡出并清零 */
export function comboWindowMsFor(count: number): number {
  if (count >= 30) return 1100;
  if (count >= 10) return 1250;
  return 1400;
}

/**
 * 结算规则：单轮连击前 3 击正常结算 pet_tap，
 * 其后仅在 ×10 / ×25 / ×50 / ×99 与之后每满 50 击结算，避免高频连点刷级与写盘风暴。
 */
export function shouldSettlePetTap(count: number): boolean {
  if (count <= 3) return true;
  if (count === 10 || count === 25 || count === 50 || count === 99) return true;
  return count > 99 && count % 50 === 0;
}

/** 五档递进庆祝节奏，与主屏 `comboCelebrationFor` 完全同源 */
export function comboCelebrationFor(count: number): ComboCelebration {
  if (count === 99) return 'full_glow';
  if (count > 99 && count % 50 === 0) return 'full_glow';
  if (count >= 50 && count <= 98 && count % 10 === 0) return 'ring_spin';
  if (count === 25 || count === 30 || count === 40) return 'spark_burst';
  if (count === 10 || count === 20) return 'warm_hop';
  return 'none';
}
