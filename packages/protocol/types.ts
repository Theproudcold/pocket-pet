/**
 * Pocket Pet 跨端共享数据契约
 * 供主屏 Flutter App、小米 17 Pro 背屏 WebView 以及 Mac 协同桥接服务共同遵循。
 */

/** 宠物成长阶段 */
export type PetStage = 'egg' | 'baby' | 'teen' | 'adult';

/** 宠物当前表现姿态（与 Rive PetStateMachine.mood 数值一一对应） */
export type PetMoodExpression =
  | 'idle'
  | 'happy'
  | 'hungry'
  | 'sleepy'
  | 'sick'
  | 'working'
  | 'waiting_decision'
  | 'listening'
  | 'speaking';

/** Rive PetStateMachine 的 mood 数值映射表 */
export const RIVE_MOOD_INDEX: Record<PetMoodExpression, number> = {
  idle: 0,
  happy: 1,
  hungry: 2,
  sleepy: 3,
  sick: 4,
  working: 5,
  waiting_decision: 6,
  listening: 7,
  speaking: 8,
};

/** Rive PetStateMachine 的 stage 数值映射表 */
export const RIVE_STAGE_INDEX: Record<PetStage, number> = {
  egg: 0,
  baby: 1,
  teen: 2,
  adult: 3,
};

/** 宠物当前挂机日程类型 */
export type PetActivityType = 'idle' | 'working' | 'studying' | 'traveling';

/** 成年窑变成长路径（0 素釉晨雀 / 1 墨窑守夜枭雀 / 2 金缮晴冠雀 / 3 云团静眠雀） */
export type EvolutionPath = 0 | 1 | 2 | 3;

/** 行为倾向累计：决定成年后自然窑变到哪一条分支 */
export interface PetGrowthTraits {
  careCount: number;
  workCount: number;
  idleHours: number;
}

/** 模块化微型配饰/服饰佩戴槽位（head 0~4 / face 0~3 / neck 0~5） */
export interface PetAccessories {
  head: number;
  face: number;
  neck: number;
}

/** 行为倾向默认值（旧存档缺省时补齐） */
export const DEFAULT_GROWTH_TRAITS: PetGrowthTraits = {
  careCount: 0,
  workCount: 0,
  idleHours: 0,
};

/** 配饰佩戴默认值（全部不佩戴） */
export const DEFAULT_ACCESSORIES: PetAccessories = {
  head: 0,
  face: 0,
  neck: 0,
};

/** 各配饰槽位取值上限（与 youwan-rive-spec.md §1.5 严格一致） */
export const ACCESSORY_SLOT_MAX = {
  head: 4,
  face: 3,
  neck: 5,
} as const;

/** 方向 A 极简配饰红线：任意时刻同时佩戴的非零配饰不超过 2 件 */
export const MAX_EQUIPPED_ACCESSORIES = 2;

/** 配饰槽位名称类型 */
export type AccessorySlot = keyof PetAccessories;

/** 配饰提前购入可用货币类型（暖琥珀釉币 / 青釉窑晶） */
export type AccessoryCurrency = 'coins' | 'kiln_shards';

/** 单件配饰的免费阶位门槛、釉币价与青釉窑晶价 */
export interface AccessoryShopRule {
  slot: AccessorySlot;
  value: number;
  requiredTier: number;
  price: number;
  shardPrice: number;
}

/** 全部 12 件 3D 服饰与微配饰的双轨解锁规则（达对应阶位免费解锁，或用釉币 / 青釉窑晶提前购入） */
export const ACCESSORY_SHOP_CATALOG: Record<string, AccessoryShopRule> = {
  'head:1': { slot: 'head', value: 1, requiredTier: 1, price: 120, shardPrice: 6 },
  'head:2': { slot: 'head', value: 2, requiredTier: 2, price: 180, shardPrice: 9 },
  'head:3': { slot: 'head', value: 3, requiredTier: 0, price: 0, shardPrice: 0 },
  'head:4': { slot: 'head', value: 4, requiredTier: 3, price: 280, shardPrice: 13 },
  'face:1': { slot: 'face', value: 1, requiredTier: 2, price: 180, shardPrice: 9 },
  'face:2': { slot: 'face', value: 2, requiredTier: 1, price: 140, shardPrice: 7 },
  'face:3': { slot: 'face', value: 3, requiredTier: 2, price: 180, shardPrice: 9 },
  'neck:1': { slot: 'neck', value: 1, requiredTier: 1, price: 120, shardPrice: 6 },
  'neck:2': { slot: 'neck', value: 2, requiredTier: 2, price: 160, shardPrice: 8 },
  'neck:3': { slot: 'neck', value: 3, requiredTier: 3, price: 260, shardPrice: 12 },
  'neck:4': { slot: 'neck', value: 4, requiredTier: 0, price: 0, shardPrice: 0 },
  'neck:5': { slot: 'neck', value: 5, requiredTier: 1, price: 130, shardPrice: 6 },
};

/** 每日暖灶签到单日梯度奖励（第 1~7 天，满 7 天封顶并额外赠小零食与青釉窑晶） */
export interface DailyCheckInReward {
  coins: number;
  exp: number;
  snack: number;
  kilnShards: number;
}

/** 每日签到 7 天梯度奖励表（TS 与 Dart 严格一致） */
export const DAILY_CHECKIN_REWARDS: readonly DailyCheckInReward[] = [
  { coins: 30, exp: 10, snack: 0, kilnShards: 0 },
  { coins: 35, exp: 12, snack: 0, kilnShards: 0 },
  { coins: 40, exp: 15, snack: 0, kilnShards: 0 },
  { coins: 45, exp: 15, snack: 0, kilnShards: 0 },
  { coins: 50, exp: 18, snack: 0, kilnShards: 0 },
  { coins: 55, exp: 20, snack: 0, kilnShards: 0 },
  { coins: 70, exp: 25, snack: 1, kilnShards: 3 },
] as const;

/** 每日签到与每日经验节律固定东八区日界偏移（毫秒），保证 TS 与 Dart 跨时区确定性一致 */
export const DAILY_CHECKIN_TZ_OFFSET_MS = 8 * 3_600_000;

/** 轻成就三币赏金组合 */
export interface AchievementRewardBundle {
  coins: number;
  kilnShards: number;
  travelStamps: number;
}

/** 日常轻成就一次性金币赏金表（12 项，与 Dart 严格一致，由状态机二次校验解锁条件） */
export const ACHIEVEMENT_REWARDS: Record<string, number> = {
  first_care: 25,
  combo_25: 35,
  adult_kiln: 60,
  travel_card: 45,
  ai_partner: 40,
  tier_spirit: 80,
  streak_7: 65,
  combo_99: 60,
  postcard_6: 90,
  paths_all: 100,
  work_25: 95,
  tier_master: 160,
};

/** 日常轻成就全量三币赏金表（12 项，TS 与 Dart 严格一致） */
export const ACHIEVEMENT_REWARD_BUNDLES: Record<string, AchievementRewardBundle> = {
  first_care: { coins: 25, kilnShards: 2, travelStamps: 0 },
  combo_25: { coins: 35, kilnShards: 2, travelStamps: 0 },
  adult_kiln: { coins: 60, kilnShards: 4, travelStamps: 0 },
  travel_card: { coins: 45, kilnShards: 3, travelStamps: 1 },
  ai_partner: { coins: 40, kilnShards: 3, travelStamps: 0 },
  tier_spirit: { coins: 80, kilnShards: 5, travelStamps: 0 },
  streak_7: { coins: 65, kilnShards: 4, travelStamps: 0 },
  combo_99: { coins: 60, kilnShards: 4, travelStamps: 0 },
  postcard_6: { coins: 90, kilnShards: 5, travelStamps: 2 },
  paths_all: { coins: 100, kilnShards: 6, travelStamps: 0 },
  work_25: { coins: 95, kilnShards: 6, travelStamps: 0 },
  tier_master: { coins: 160, kilnShards: 10, travelStamps: 2 },
};

/** 旅途邮戳驿站可兑换条目 ID */
export type StampShopItemId = 'stamp_ration' | 'stamp_tea' | 'stamp_shard';

/** 旅途邮戳驿站兑换项规则 */
export interface StampShopItemRule {
  id: StampShopItemId;
  title: string;
  subtitle: string;
  costStamps: number;
  food: number;
  snack: number;
  medicine: number;
  coins: number;
  exp: number;
  kilnShards: number;
}

/** 旅途邮戳独立兑换商店目录（TS 与 Dart 严格一致） */
export const STAMP_SHOP_CATALOG: Record<StampShopItemId, StampShopItemRule> = {
  stamp_ration: {
    id: 'stamp_ration',
    title: '驿站干粮包',
    subtitle: '温热主食 ×2 · 琥珀小零食 ×2',
    costStamps: 1,
    food: 2,
    snack: 2,
    medicine: 0,
    coins: 0,
    exp: 0,
    kilnShards: 0,
  },
  stamp_tea: {
    id: 'stamp_tea',
    title: '旅途茶歇礼',
    subtitle: '+80 釉币 · +45 经验（享元气加成）',
    costStamps: 2,
    food: 0,
    snack: 0,
    medicine: 0,
    coins: 80,
    exp: 45,
    kilnShards: 0,
  },
  stamp_shard: {
    id: 'stamp_shard',
    title: '窑口纪念玉',
    subtitle: '+3 青釉窑晶 · 恢复药剂 ×1',
    costStamps: 3,
    food: 0,
    snack: 0,
    medicine: 1,
    coins: 0,
    exp: 0,
    kilnShards: 3,
  },
};

/** 窑火灵感茶：消耗青釉窑晶换取即时成长经验与心情 */
export const KILN_TEA_RULE = {
  costShards: 3,
  baseExp: 60,
  mood: 30,
} as const;

/** LV.10~19 成年阶段提前窑变重塑所需青釉窑晶（LV.20 器灵起永久免费） */
export const EARLY_EVOLUTION_SWITCH_SHARDS = 5;

/** 单日纯抚摸连点可获得的经验上限（防机械刷级，超限仍涨心情与连击纪录） */
export const DAILY_TAP_EXP_CAP = 60;

/** 清洁动作可获得经验的清洁度门槛（无便便且高于此值时清洁仅作轻抚动画，不发经验） */
export const CLEAN_EXP_HYGIENE_THRESHOLD = 85;

/** 出游带回常规明信片与深度稀有明信片的最短排班小时数 */
export const MIN_POSTCARD_TRAVEL_HOURS = 4;
export const DEEP_POSTCARD_TRAVEL_HOURS = 6;

/** 每周窑口手札三项轻量目标（每周一 00:00 东八区自动轮换） */
export const WEEKLY_JOURNAL_TARGETS = {
  feed: 5,
  travel: 2,
  work: 3,
} as const;

/** 每周窑口手札完结礼盒（窑晶匣）奖励 */
export const WEEKLY_JOURNAL_REWARD = {
  coins: 120,
  kilnShards: 5,
  travelStamps: 2,
  baseExp: 50,
} as const;

/** 客厅陶瓷茶托底座 ID */
export type CoasterId = 'none' | 'celadon_mat' | 'walnut_tray' | 'kintsugi_disc';

/** 茶托底座支持的购入货币 */
export type CoasterCurrency = 'coins' | 'kiln_shards' | 'travel_stamps';

/** 客厅茶托底座目录条目 */
export interface CoasterRule {
  id: CoasterId;
  title: string;
  subtitle: string;
  priceCoins: number;
  priceShards: number;
  priceStamps: number;
}

/** 客厅 4 款方向 A 茶托底座目录（TS 与 Dart 严格一致，用于消化中后期溢出货币） */
export const COASTER_CATALOG: Record<CoasterId, CoasterRule> = {
  none: {
    id: 'none',
    title: '素瓷微影',
    subtitle: '极简瓷白留白接触影（默认）',
    priceCoins: 0,
    priceShards: 0,
    priceStamps: 0,
  },
  celadon_mat: {
    id: 'celadon_mat',
    title: '青石茶托',
    subtitle: '冷青瓷薄盘 · 温润弧光衬底',
    priceCoins: 220,
    priceShards: 8,
    priceStamps: 0,
  },
  walnut_tray: {
    id: 'walnut_tray',
    title: '胡桃木座',
    subtitle: '暖褐胡桃木圆托 · 静雅桌席感',
    priceCoins: 260,
    priceShards: 10,
    priceStamps: 0,
  },
  kintsugi_disc: {
    id: 'kintsugi_disc',
    title: '金缮云盘',
    subtitle: '墨玉圆盘缀暖琥珀金缮细脉',
    priceCoins: 0,
    priceShards: 14,
    priceStamps: 6,
  },
};

/** 常规升级基础回馈（每跨 1 级固定发放） */
export const LEVEL_UP_BASE_REWARD = {
  coins: 15,
  kilnShards: 1,
} as const;

/** 关键成长里程碑额外贺礼（与 LV.2/5/10/15/20/30 对应） */
export const LEVEL_UP_MILESTONE_BONUS: Record<number, { coins: number; kilnShards: number }> = {
  2: { coins: 25, kilnShards: 2 },
  5: { coins: 40, kilnShards: 3 },
  10: { coins: 60, kilnShards: 4 },
  15: { coins: 80, kilnShards: 5 },
  20: { coins: 100, kilnShards: 6 },
  30: { coins: 150, kilnShards: 10 },
};

/** LV.30 传世之后每级追加余韵回馈（叠加基础回馈合计 +50 釉币、+2 窑晶） */
export const MASTER_OVERFLOW_LEVEL_BONUS = {
  coins: 35,
  kilnShards: 1,
} as const;

/** 窑变重塑开启的阶位门槛（LV.20 器灵） */
export const EVOLUTION_SWITCH_MIN_TIER = 2;

/** 阶位晋升等级阈值（LV.15 釉华 / LV.20 器灵 / LV.30 传世） */
export const ASCENSION_TIER_LEVELS = {
  tier1: 15,
  tier2: 20,
  tier3: 30,
} as const;

/** 四条窑变分支中文名称（主屏与背屏共用同一份文案） */
export const EVOLUTION_PATH_LABELS: Record<EvolutionPath, string> = {
  0: '素釉 · 晨雀',
  1: '墨窑 · 守夜枭雀',
  2: '金缮 · 晴冠雀',
  3: '云团 · 静眠雀',
};

/** 阶位等级名称（0 初成 / 1 釉华 / 2 器灵 / 3 传世） */
export const ASCENSION_TIER_LABELS = ['初成', '釉华', '器灵', '传世'] as const;

/** 出游带回的单张旅途明信片（TS/Dart 双端离线确定性签发） */
export interface TravelPostcard {
  id: string;
  destinationId: string;
  title: string;
  note: string;
  collectedAt: number;
  durationHours: number;
}

/** 明信片内置目录条目 */
export interface TravelPostcardTemplate {
  destinationId: string;
  title: string;
  note: string;
  /** 触发该目的地所需最短出游小时数（4 = 常规 6 地；6 = 深度稀有 6 地） */
  minHours: number;
}

/** 快照最多保留的明信片数量，避免背屏 JSON 膨胀 */
export const MAX_TRAVEL_POSTCARDS = 24;

/** 内置 12 张方向 A 陶瓷美学旅途明信片目录（前 6 张常规 4h+，后 6 张深度稀有 6h+；TS 与 Dart 严格同序） */
export const TRAVEL_POSTCARD_CATALOG: readonly TravelPostcardTemplate[] = [
  {
    destinationId: 'jingdezhen_kiln',
    title: '景德镇 · 清晨柴窑',
    note: '天刚泛白时蹲在窑口听木柴轻响，带回一缕温润松烟气。',
    minHours: 4,
  },
  {
    destinationId: 'arashiyama_tea',
    title: '岚山 · 竹影茶寮',
    note: '在廊下晒着微风小憩，茶碗边落了一片很轻的竹叶。',
    minHours: 4,
  },
  {
    destinationId: 'hakone_mist',
    title: '箱根 · 雾中汤泉',
    note: '山岚把石阶润得发亮，暖雾里把绒羽理得蓬松又干净。',
    minHours: 4,
  },
  {
    destinationId: 'kamakura_tram',
    title: '镰仓 · 海风电车',
    note: '守在平交道口数过三趟绿皮车，海面碎金像暖琥珀。',
    minHours: 4,
  },
  {
    destinationId: 'chiangmai_clay',
    title: '清迈 · 陶土市集',
    note: '在手拉坯作坊旁看了一整个下午，收集到一枚素陶小铃。',
    minHours: 4,
  },
  {
    destinationId: 'hokkaido_snow',
    title: '小樽 · 初雪木屋',
    note: '窗台积起薄薄一层新雪，窝在暖灯下写完这张明信片。',
    minHours: 4,
  },
  {
    destinationId: 'longquan_celadon',
    title: '龙泉 · 青瓷古窑',
    note: '山间古窑炉火初熄，捧回一枚泛着雨后天青色的试片。',
    minHours: 6,
  },
  {
    destinationId: 'kyoto_moss',
    title: '京都 · 苔寺微雨',
    note: '细雨把青苔洗得温润，在檐下静坐一整个午后。',
    minHours: 6,
  },
  {
    destinationId: 'yixing_teapot',
    title: '宜兴 · 紫砂老巷',
    note: '青石巷里飘着老茶香，学着匠人把壶盖轻轻合上。',
    minHours: 6,
  },
  {
    destinationId: 'dunhuang_dune',
    title: '敦煌 · 鸣沙落日',
    note: '沙丘被暮光染成暖琥珀，远方驼铃像一声轻轻的提醒。',
    minHours: 6,
  },
  {
    destinationId: 'hallstatt_lake',
    title: '哈尔施塔特 · 晨雾湖畔',
    note: '木船划开静默的镜面湖水，山影落在瓷白杯沿。',
    minHours: 6,
  },
  {
    destinationId: 'reykjavik_aurora',
    title: '雷克雅未克 · 极夜暖窗',
    note: '窗外星霜低垂，屋里炉火正暖，给熬夜写代码的你留了一盏灯。',
    minHours: 6,
  },
] as const;

/** 宠物基础档案 */
export interface PetProfile {
  name: string;
  species: string;
  stage: PetStage;
  level: number;
  exp: number;
  coins: number;
  skinId: string;
  /** 成年窑变路径；缺省按 0（素釉晨雀）处理，完全兼容 M1 旧存档 */
  evolutionPath?: EvolutionPath;
  /** 阶位：0 初成 / 1 LV.15 釉华 / 2 LV.20 器灵 / 3 LV.30 传世 */
  ascensionTier?: number;
  /** 行为倾向累计（careCount 照料 / workCount 伴工拍板 / idleHours 离线挂机小时） */
  growthTraits?: PetGrowthTraits;
  /** 已解锁的窑变图鉴分支（按解锁先后去重） */
  unlockedPaths?: EvolutionPath[];
  /** 模块化微配饰佩戴槽位 */
  accessories?: PetAccessories;
  /** 历史最高单轮连击（非负整数；旧存档缺省按 0 归一化） */
  maxTapCombo?: number;
  /** 上次领取每日暖灶签到的日序编号（东八区确定性日号；未签过为 undefined） */
  lastCheckInDay?: number;
  /** 当前连续签到天数（非负整数；旧存档缺省按 0 归一化） */
  checkInStreak?: number;
  /** 已领取金币赏金的轻成就 ID 列表（幂等防重放；旧存档缺省按空数组处理） */
  claimedAchievements?: string[];
  /** 通过釉币或青釉窑晶提前购入永久拥有的配饰 key 列表（如 head:1；旧存档缺省按空数组处理） */
  ownedAccessories?: string[];
  /** 第二货币：青釉窑晶（稀缺匠心币；旧存档缺省按 0 归一化） */
  kilnShards?: number;
  /** 第三货币：旅途邮戳（出游与明信片专属兑换印记；旧存档缺省按 0 归一化） */
  travelStamps?: number;
  /** 每日经验节律所属东八区日序（用于首餐/首拍双倍与连点日上限） */
  dailyExpDay?: number;
  /** 当日首餐双倍灵感是否已触发 */
  dailyFirstFeedClaimed?: boolean;
  /** 当日首次 AI 拍板双倍灵感是否已触发 */
  dailyFirstDecisionClaimed?: boolean;
  /** 当日 pet_tap 已累计经验（上限 DAILY_TAP_EXP_CAP） */
  dailyTapExpEarned?: number;
  /** 每周窑口手札所属周序（东八区周一零点起算，跨周自动清零） */
  weeklyJournalWeek?: number;
  /** 本周喂食或小零食累计次数（目标 5） */
  weeklyFeedCount?: number;
  /** 本周完成出游累计次数（目标 2） */
  weeklyTravelCount?: number;
  /** 本周完成 AI 拍板 / 打工 / 学习累计次数（目标 3） */
  weeklyWorkCount?: number;
  /** 本周窑口手札大礼盒是否已领取 */
  weeklyRewardClaimed?: boolean;
  /** 当前客厅陈列的茶托底座（缺省 'none'） */
  equippedCoaster?: CoasterId;
  /** 已永久拥有的茶托底座 ID 列表（'none' 默认免费拥有） */
  ownedCoasters?: CoasterId[];
}

/** 宠物四维养成数值（范围 0-100） */
export interface PetStats {
  hunger: number;
  hygiene: number;
  mood: number;
  health: number;
  isSick: boolean;
}

/** 挂机日程状态（按时间戳结算） */
export interface PetActivity {
  type: PetActivityType;
  label?: string;
  startedAt: number;
  endsAt: number;
  /** 日程开始时的元气倍率，旧档在首次推进时补齐。 */
  expPercent?: number;
}

/** 随机微事件与离线结算游标 */
export interface PetEvents {
  poopCount: number;
  coinDrop: number;
  lastTickAt: number;
  /** 四小时掉落周期内已过的整毫秒，兼作整小时计数游标。 */
  cycleMs?: number;
  /** 各维度已累计但未体现在整数读数中的衰减，单位为 1/7,200,000 点。旧档缺省为零。 */
  hungerRemainder?: number;
  hygieneRemainder?: number;
  moodRemainder?: number;
  healthRemainder?: number;
}

/** 道具背包 */
export interface PetInventory {
  food: number;
  snack: number;
  medicine: number;
}

/** 决策风险等级：high 主屏长按 1s、背屏/手环两段错位 4s 确认；critical 强制回主屏/电脑 */
export type DecisionRiskLevel = 'low' | 'medium' | 'high' | 'critical';

/** 决策交互类型 */
export type DecisionKind = 'approval' | 'choice';

/** 多选决策中的单个精简选项（背屏建议 label <= 12 字） */
export interface DecisionOption {
  id: string;
  label: string;
  detail?: string;
  recommended?: boolean;
}

/** 待用户拍板的决策任务 */
export interface PendingDecision {
  decisionId: string;
  source: string;
  kind: DecisionKind;
  riskLevel: DecisionRiskLevel;
  title: string;
  summary: string;
  commandPreview?: string;
  diffPreview?: string;
  options?: DecisionOption[];
  createdAt: number;
  expiresAt: number;
}

/** 用户提交给桥接服务的决策回执 */
export interface DecisionResolution {
  decisionId: string;
  outcome: 'approved' | 'denied' | 'selected' | 'deferred';
  selectedOptionId?: string;
  voiceNote?: string;
  resolvedFrom: 'rearscreen' | 'band' | 'mobile_app' | 'mac';
  resolvedAt: number;
}

/** 语音交互实时状态 */
export interface VoiceState {
  status: 'idle' | 'listening' | 'thinking' | 'speaking';
  route: 'mac_mic' | 'phone_mic';
  silentSubtitleOnly: boolean;
  transcript?: string;
  replyText?: string;
  updatedAt: number;
}

/** Mac Agent 运行态摘要 */
export interface AgentBridgeStatus {
  connected: boolean;
  activeCount: number;
  currentTaskSummary?: string;
  /** 一轮连续伴工的起点，并发任务或心跳不会重置。 */
  workStartedAt?: number;
  /** 匿名结果只用于一次性演出，不触发奖励或审批。 */
  taskResult?: { id: string; state: 'completed' | 'error'; at: number };
  earnedCoinsThisSession: number;
  updatedAt: number;
}

/** 小米妙享背屏视觉样式模式 */
export type RearScreenStyleMode = 'editorial' | 'zen' | 'companion' | 'flip';

export const DEFAULT_REAR_SCREEN_STYLE_MODE: RearScreenStyleMode = 'editorial';

export const REAR_SCREEN_STYLE_MODES: readonly RearScreenStyleMode[] = [
  'editorial',
  'zen',
  'companion',
  'flip',
] as const;

export const REAR_SCREEN_STYLE_LABELS: Record<RearScreenStyleMode, string> = {
  editorial: '杂志留白',
  zen: '极简伴宠',
  companion: '伴工看板',
  flip: '翻页时钟',
};

/** 小米背屏机型与孔位安全区校准参数 */
export interface RearScreenCalibration {
  preset: 'mi17pro' | 'mi17promax' | 'custom';
  canvasWidth: number;
  canvasHeight: number;
  cutoutWidth: number;
  cornerRadius: number;
  offsetX: number;
  offsetY: number;
  aodEnabled: boolean;
  /** 仅设备解锁且本机明确开启时显示任务与字幕。 */
  showTaskDetails?: boolean;
  /** 默认手选样式。手动切换只覆盖当前轮的自动看板。 */
  autoCompanion?: boolean;
  manualWorkStartedAt?: number;
  /** 缺省允许短暂的待机动作。 */
  ambientMotion?: boolean;
  /** 背屏视觉样式模式（缺省按 editorial 杂志留白处理，保持旧快照兼容） */
  styleMode?: RearScreenStyleMode;
}

/** 内置小米背屏校准预设 */
export const REAR_SCREEN_PRESETS: Record<'mi17pro' | 'mi17promax', RearScreenCalibration> = {
  mi17pro: {
    preset: 'mi17pro',
    canvasWidth: 904,
    canvasHeight: 572,
    cutoutWidth: 282,
    cornerRadius: 92,
    offsetX: 0,
    offsetY: 0,
    aodEnabled: true,
    styleMode: 'editorial',
  },
  mi17promax: {
    preset: 'mi17promax',
    canvasWidth: 976,
    canvasHeight: 596,
    cutoutWidth: 296,
    cornerRadius: 96,
    offsetX: 0,
    offsetY: 0,
    aodEnabled: true,
    styleMode: 'editorial',
  },
};

/** 经由自有 ContentProvider 向背屏下发的完整状态快照 */
export interface PocketPetSnapshot {
  schemaVersion: 1;
  pet: PetProfile;
  stats: PetStats;
  expression: PetMoodExpression;
  activity: PetActivity;
  events: PetEvents;
  inventory: PetInventory;
  agentBridge: AgentBridgeStatus;
  pendingDecisions: PendingDecision[];
  voice: VoiceState;
  calibration: RearScreenCalibration;
  /** 出游带回的旅途明信片相册（旧存档缺省按空数组处理） */
  postcards?: TravelPostcard[];
}

/** 跨端统一用户动作指令（背屏、手环、主屏与模拟器共用） */
export type PetAction =
  | { type: 'feed' }
  | { type: 'snack' }
  | { type: 'clean' }
  | { type: 'medicine' }
  | { type: 'pet_tap'; comboCount?: number }
  | { type: 'collect_coins' }
  | { type: 'start_activity'; activityType: Exclude<PetActivityType, 'idle'>; label?: string; durationHours?: number }
  | { type: 'cancel_activity' }
  | { type: 'resolve_decision'; resolution: DecisionResolution }
  | { type: 'equip_accessories'; head?: number; face?: number; neck?: number }
  | { type: 'switch_evolution_path'; path: EvolutionPath; payWithShards?: boolean }
  | { type: 'claim_daily_checkin' }
  | { type: 'claim_achievement_reward'; achievementId: string }
  | { type: 'buy_accessory'; slot: AccessorySlot; value: number; currency?: AccessoryCurrency }
  | { type: 'redeem_stamp_item'; itemId: StampShopItemId }
  | { type: 'use_kiln_tea' }
  | { type: 'claim_weekly_journal' }
  | { type: 'buy_coaster'; coasterId: CoasterId; currency?: CoasterCurrency }
  | { type: 'equip_coaster'; coasterId: CoasterId };

/** 小米手环腕上精简快照字节体积红线（严格适配 BLE/SPP Interconnect 分帧与 Vela 内存上限） */
export const BAND_SNAPSHOT_MAX_BYTES = 1200;

/** 腕上精简投影的各字段码点截断上限（TS 与 Dart 双端共享常量） */
export const BAND_TEXT_LIMITS = {
  petName: 8,
  decisionSource: 12,
  decisionTitle: 18,
  decisionSummary: 36,
  optionLabel: 10,
  maxOptions: 3,
  agentTask: 20,
  voiceSubtitle: 48,
} as const;

/** 小米手环腕上精简多选选项 */
export interface BandDecisionOptionLite {
  id: string;
  label: string;
  rec?: boolean;
}

/** 小米手环腕上精简待办摘要（仅投影最紧急的 1 条，剥离命令与 Diff 明文） */
export interface BandDecisionLite {
  id: string;
  src: string;
  kind: DecisionKind;
  risk: DecisionRiskLevel;
  title: string;
  summary: string;
  options?: BandDecisionOptionLite[];
  expAt: number;
}

/** 经由 Xiaomi Interconnect 向小米手环 9 / 9 Pro / 10 下发的精简快照投影（≤ 1.2 KB） */
export interface BandSnapshotLite {
  v: 1;
  rev: number;
  ts: number;
  pet: {
    name: string;
    stage: 0 | 1 | 2 | 3;
    mood: 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8;
    path: EvolutionPath;
    tier: number;
    lv: number;
    coins: number;
    sick: boolean;
  };
  stats: {
    h: number;
    c: number;
    m: number;
    hp: number;
  };
  inv: {
    food: number;
    med: number;
  };
  act: {
    type: PetActivityType;
    endsAt: number;
  };
  agent: {
    on: boolean;
    cnt: number;
    task?: string;
  };
  pendingCount: number;
  topDecision?: BandDecisionLite;
  voice: {
    st: VoiceState['status'];
    sub?: string;
    at: number;
  };
}

/** 小米手环允许上报的白名单轻动作（拒绝重菜单与存档变更操作） */
export type BandOutboundAction =
  | { type: 'pet_tap'; comboCount?: number }
  | { type: 'feed' }
  | { type: 'clean' }
  | { type: 'medicine' }
  | { type: 'trigger_voice' }
  | { type: 'resolve_decision'; resolution: DecisionResolution };


/** 只读展示投影，使用 schemaVersion 兼容早期模板。独立回执列不参与存档去重。 */
export interface RearScreenSnapshotLite extends Omit<PocketPetSnapshot, 'postcards'> {
  rearVersion: 1;
  revision: number;
  /** 同一存档修订也可能发生锁屏或回执变化，按宿主单调时钟排序。 */
  delivery: number;
  redacted: boolean;
  pendingCount: number;
  pendingDeadlines: number[];
  travelDestinationIds: string[];
  postcards?: never;
}
