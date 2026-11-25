/**
 * 小米 17 Pro 妙享背屏 · 连击阶梯规则（与主屏 Flutter 同名函数逐项一致）
 *
 * 纯函数模块，不触碰 DOM 与宿主桥接，便于单元测试锁定双端节奏与节流语义。
 */

/** 连击视觉档位 T1 ~ T5 */
export type ComboTier = 1 | 2 | 3 | 4 | 5;

/** 连击角标从第 2 击开始浮现，第 1 击维持分部位反应与常态大留白 */
export const COMBO_BADGE_MIN_COUNT = 2;

/** 五档庆祝类型（随连击档位 T1~T5 逐级递进光晕与粒子张力，与主屏 ComboBadgeOverlay 保持同源） */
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

/** 背屏连击角标的智能防遮挡锚点（严格落在 .pet-slot 右侧安全区内） */
export interface RearComboAnchor {
  /** 相对 .pet-slot 左缘的像素横坐标；alignRight=true 时为角标右缘 */
  x: number;
  /** 相对 .pet-slot 顶缘的像素纵坐标（始终位于触点上方以避开手指） */
  y: number;
  /** 是否右对齐 */
  alignRight: boolean;
}

/**
 * 根据点击在 .pet-slot 内的归一化坐标计算背屏连击角标锚点：
 * - 始终位于触点上方避开手指；
 * - 避开宠物中心五官；
 * - 左边界 >= 4px 绝不侵入左侧双摄避让区，右边界不侵入右侧时钟栏。
 */
export function computeRearComboAnchor(
  relX: number,
  relY: number,
  slotSize = 286,
): RearComboAnchor {
  const clampedX = Math.max(0, Math.min(1, relX));
  const clampedY = Math.max(0, Math.min(1, relY));
  const tapX = clampedX * slotSize;
  const tapY = clampedY * slotSize;
  const y = Math.round(Math.max(-8, Math.min(slotSize * 0.58, tapY - 76)));

  if (clampedX < 0.46) {
    const x = Math.round(Math.max(4, Math.min(slotSize * 0.24, tapX - 30)));
    return { x, y, alignRight: false };
  }
  const x = Math.round(Math.max(slotSize * 0.76, Math.min(slotSize + 4, tapX + 34)));
  return { x, y, alignRight: true };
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
