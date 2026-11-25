/**
 * 离线养宠数值平衡常量表
 * 与 Dart 主屏端保持严格一致，通过 packages/protocol/golden-cases.json 校验。
 */

/** 每小时基础衰减速率 */
export const DECAY_RATES_PER_HOUR = {
  hunger: 5,
  hygiene: 3,
  mood: 2,
  /** 当饱食或清洁低于虚弱阈值时，每小时健康额外衰减 */
  healthPenaltyWhenNeglected: 2.5,
  /** 存在便便时，每颗便便每小时对清洁度的额外惩罚 */
  hygienePenaltyPerPoop: 1,
} as const;

/** 虚弱与情绪阈值 */
export const STAT_THRESHOLDS = {
  /** 虚弱保护最低健康值（不设永久死亡删档） */
  minHealthFloor: 15,
  /** 最低心情保底值 */
  minMoodFloor: 10,
  /** 低于该值时开始拉低健康 */
  neglectThreshold: 25,
  /** 低于该健康值自动进入虚弱生病态 */
  sickHealthThreshold: 40,
  /** 饱食低于该值时展示 hungry 表情 */
  hungryExpressionThreshold: 35,
  /** 心情低于该值时展示 sleepy 表情 */
  sleepyExpressionThreshold: 35,
  /** 三维良好时展示 happy 表情 */
  happyThreshold: 80,
} as const;

/** 离线微事件生成规则 */
export const EVENT_RULES = {
  /** 每累计满 4 小时生成 1 颗便便 */
  poopIntervalHours: 4,
  /** 最大同时堆叠便便数量 */
  maxPoopCount: 3,
  /** 每累计满 4 小时掉落 10 金币 */
  coinDropIntervalHours: 4,
  coinDropPerInterval: 10,
  /** 离线掉落金币上限 */
  maxCoinDrop: 50,
} as const;

/** 单次交互收益配置 */
export const ACTION_EFFECTS = {
  feed: { hunger: 30, mood: 5, exp: 8 },
  snack: { hunger: 12, mood: 15, exp: 5 },
  clean: { hygiene: 35, mood: 8, exp: 6 },
  medicine: { health: 40, exp: 4 },
  petTap: { mood: 6, exp: 3 },
  resolveDecision: { coins: 20, exp: 15, mood: 6 },
} as const;

/**
 * 连击里程碑额外金币（确定性常量表，与 Dart 端严格一致）。
 * 仅在精确命中且刷新历史最高连击时发放，避免高频连点或超 99 的常规连击无限刷钱。
 */
export const TAP_COMBO_MILESTONE_COINS: Record<number, number> = {
  25: 5,
  50: 10,
  99: 20,
};

/** 挂机日程每小时奖励与默认时长 */
export const ACTIVITY_REWARDS = {
  working: { defaultHours: 2, coinsPerHour: 40, expPerHour: 20 },
  studying: { defaultHours: 2, coinsPerHour: 10, expPerHour: 45 },
  traveling: { defaultHours: 4, coinsPerHour: 25, expPerHour: 30 },
} as const;

/** 每级所需累计经验跨度（level = floor(exp / 100) + 1） */
export const EXP_PER_LEVEL = 100;

/** 成长阶段等级阈值 */
export const STAGE_LEVEL_THRESHOLDS = {
  baby: 2,
  teen: 5,
  adult: 10,
} as const;

/** 窑变分化阈值（行为倾向权重，纯函数确定性结算） */
export const EVOLUTION_RULES = {
  /** 伴工/深夜拍板高频，且伴工权重不低于照料权重 → 墨窑守夜枭雀 */
  inkWorkCount: 6,
  /** 高频照料喂养，且照料权重高于伴工权重 → 金缮晴冠雀 */
  giltCareCount: 8,
  /** 长期低打扰挂机（离线满 24 小时）→ 云团静眠雀 */
  cloudIdleHours: 24,
} as const;
