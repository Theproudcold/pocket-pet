import {
  ACCESSORY_SHOP_CATALOG,
  ACCESSORY_SLOT_MAX,
  ACHIEVEMENT_REWARDS,
  ACHIEVEMENT_REWARD_BUNDLES,
  ASCENSION_TIER_LEVELS,
  CLEAN_EXP_HYGIENE_THRESHOLD,
  COASTER_CATALOG,
  DAILY_CHECKIN_REWARDS,
  DAILY_CHECKIN_TZ_OFFSET_MS,
  DAILY_TAP_EXP_CAP,
  DEEP_POSTCARD_TRAVEL_HOURS,
  DEFAULT_ACCESSORIES,
  DEFAULT_GROWTH_TRAITS,
  EARLY_EVOLUTION_SWITCH_SHARDS,
  EVOLUTION_SWITCH_MIN_TIER,
  KILN_TEA_RULE,
  LEVEL_UP_BASE_REWARD,
  LEVEL_UP_MILESTONE_BONUS,
  MASTER_OVERFLOW_LEVEL_BONUS,
  MAX_EQUIPPED_ACCESSORIES,
  MAX_TRAVEL_POSTCARDS,
  MIN_POSTCARD_TRAVEL_HOURS,
  REAR_SCREEN_PRESETS,
  STAMP_SHOP_CATALOG,
  TRAVEL_POSTCARD_CATALOG,
  WEEKLY_JOURNAL_REWARD,
  WEEKLY_JOURNAL_TARGETS,
  type AccessorySlot,
  type CoasterId,
  type EvolutionPath,
  type PetAccessories,
  type PetAction,
  type PetGrowthTraits,
  type PetMoodExpression,
  type PetProfile,
  type PetStage,
  type PetStats,
  type PocketPetSnapshot,
  type TravelPostcard,
} from '@pocket-pet/protocol';
import {
  ACTION_EFFECTS,
  ACTIVITY_REWARDS,
  DECAY_RATES_PER_HOUR,
  EVENT_RULES,
  EVOLUTION_RULES,
  STAGE_LEVEL_THRESHOLDS,
  STAT_THRESHOLDS,
  TAP_COMBO_MILESTONE_COINS,
} from './constants.js';

const MS_PER_HOUR = 3_600_000;
const MS_PER_DAY = 86_400_000;

/** 按固定东八区偏移计算确定性签到日序（TS 与 Dart 跨时区 100% 一致） */
export function resolveCheckInDay(nowMs: number): number {
  const shifted = nowMs + DAILY_CHECKIN_TZ_OFFSET_MS;
  return shifted < 0 ? 0 : Math.floor(shifted / MS_PER_DAY);
}

/** 按东八区周一 00:00 切分确定性自然周序（1970-01-01 为周四，偏移 +3 天对齐周一） */
export function resolveCheckInWeek(nowMs: number): number {
  return Math.floor((resolveCheckInDay(nowMs) + 3) / 7);
}

/** 预览当前自然周的窑口手札完成进度（跨周自动清零） */
export function previewWeeklyJournal(
  pet: PetProfile,
  nowMs: number,
): {
  week: number;
  feedCount: number;
  travelCount: number;
  workCount: number;
  rewardClaimed: boolean;
  canClaim: boolean;
} {
  const week = resolveCheckInWeek(nowMs);
  if (pet.weeklyJournalWeek !== week) {
    return {
      week,
      feedCount: 0,
      travelCount: 0,
      workCount: 0,
      rewardClaimed: false,
      canClaim: false,
    };
  }
  const feedCount = clampInt(pet.weeklyFeedCount ?? 0, 0, 9999);
  const travelCount = clampInt(pet.weeklyTravelCount ?? 0, 0, 9999);
  const workCount = clampInt(pet.weeklyWorkCount ?? 0, 0, 9999);
  const rewardClaimed = pet.weeklyRewardClaimed === true;
  const canClaim =
    !rewardClaimed &&
    feedCount >= WEEKLY_JOURNAL_TARGETS.feed &&
    travelCount >= WEEKLY_JOURNAL_TARGETS.travel &&
    workCount >= WEEKLY_JOURNAL_TARGETS.work;
  return { week, feedCount, travelCount, workCount, rewardClaimed, canClaim };
}

/** 累加本周窑口手札任务计数（保持不可变） */
function bumpWeeklyJournal(
  pet: PetProfile,
  nowMs: number,
  delta: { feed?: number; travel?: number; work?: number },
): PetProfile {
  const cur = previewWeeklyJournal(pet, nowMs);
  return {
    ...pet,
    weeklyJournalWeek: cur.week,
    weeklyFeedCount: clampInt(cur.feedCount + (delta.feed ?? 0), 0, 9999),
    weeklyTravelCount: clampInt(cur.travelCount + (delta.travel ?? 0), 0, 9999),
    weeklyWorkCount: clampInt(cur.workCount + (delta.work ?? 0), 0, 9999),
    weeklyRewardClaimed: cur.rewardClaimed,
  };
}

/** 构造配饰槽位唯一键（如 head:1 / face:1 / neck:2） */
export function accessoryKey(slot: AccessorySlot, value: number): string {
  return `${slot}:${value}`;
}

/** 校验指定轻成就 ID 在当前快照下是否已达成解锁条件（12 项，防客户端伪造领奖） */
export function isAchievementUnlocked(
  snapshot: PocketPetSnapshot,
  achievementId: string,
): boolean {
  const pet = snapshot.pet;
  const traits = readTraits(pet);
  switch (achievementId) {
    case 'first_care':
      return traits.careCount >= 1;
    case 'combo_25':
      return (pet.maxTapCombo ?? 0) >= 25;
    case 'adult_kiln':
      return pet.stage === 'adult';
    case 'travel_card':
      return (snapshot.postcards?.length ?? 0) >= 1;
    case 'ai_partner':
      return traits.workCount >= 1;
    case 'tier_spirit':
      return (pet.ascensionTier ?? 0) >= 2;
    case 'streak_7':
      return (pet.checkInStreak ?? 0) >= 7;
    case 'combo_99':
      return (pet.maxTapCombo ?? 0) >= 99;
    case 'postcard_6':
      return new Set((snapshot.postcards ?? []).map((c) => c.destinationId)).size >= 6;
    case 'paths_all':
      return (pet.unlockedPaths?.length ?? 0) >= 4;
    case 'work_25':
      return traits.workCount >= 25;
    case 'tier_master':
      return (pet.ascensionTier ?? 0) >= 3;
    default:
      return false;
  }
}

/** 解析跨端连击计数：仅接受有限非负数值，其余一律视为未携带（保持原 pet_tap 语义） */
function readComboCount(raw: number | undefined): number | null {
  if (typeof raw !== 'number' || !Number.isFinite(raw) || raw < 0) return null;
  return Math.round(raw);
}

/** 将数值钳位到指定区间并取整，避免跨语言浮点漂移 */
function clampInt(value: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, Math.round(value)));
}

/** 读取行为倾向并补齐旧存档缺省值（非负整数） */
function readTraits(pet: PetProfile): PetGrowthTraits {
  const raw = pet.growthTraits;
  return {
    careCount: clampInt(raw?.careCount ?? DEFAULT_GROWTH_TRAITS.careCount, 0, Number.MAX_SAFE_INTEGER),
    workCount: clampInt(raw?.workCount ?? DEFAULT_GROWTH_TRAITS.workCount, 0, Number.MAX_SAFE_INTEGER),
    idleHours: clampInt(raw?.idleHours ?? DEFAULT_GROWTH_TRAITS.idleHours, 0, Number.MAX_SAFE_INTEGER),
  };
}

/** 单个配饰槽位钳位取整 */
function clampAccessory(value: number | undefined, max: number): number {
  return Number.isFinite(value) ? clampInt(value as number, 0, max) : 0;
}

/**
 * 方向 A 极简配饰红线：按 head → face → neck 顺序保留前 2 件非零配饰，其余归零。
 * TS 与 Dart 必须使用完全相同的顺序，保证跨语言结果一致。
 */
export function normalizeAccessories(accessories: PetAccessories): PetAccessories {
  const slots: Array<[keyof PetAccessories, number]> = [
    ['head', clampAccessory(accessories.head, ACCESSORY_SLOT_MAX.head)],
    ['face', clampAccessory(accessories.face, ACCESSORY_SLOT_MAX.face)],
    ['neck', clampAccessory(accessories.neck, ACCESSORY_SLOT_MAX.neck)],
  ];
  const result: PetAccessories = { ...DEFAULT_ACCESSORIES };
  let equipped = 0;
  for (const [slot, value] of slots) {
    if (value > 0 && equipped < MAX_EQUIPPED_ACCESSORIES) {
      result[slot] = value;
      equipped += 1;
    }
  }
  return result;
}

/** 判断数值是否为合法窑变路径（0~3 整数） */
export function isEvolutionPath(value: unknown): value is EvolutionPath {
  return value === 0 || value === 1 || value === 2 || value === 3;
}

/**
 * 窑变分化纯函数：依据照料 / 伴工 / 挂机行为权重确定成年分支。
 * 判定顺序固定为 墨窑 → 金缮 → 云团 → 素釉，两端保持一致。
 */
export function resolveEvolutionPath(traits: PetGrowthTraits): EvolutionPath {
  if (
    traits.workCount >= EVOLUTION_RULES.inkWorkCount &&
    traits.workCount >= traits.careCount
  ) {
    return 1;
  }
  if (
    traits.careCount >= EVOLUTION_RULES.giltCareCount &&
    traits.careCount > traits.workCount
  ) {
    return 2;
  }
  if (
    traits.idleHours >= EVOLUTION_RULES.cloudIdleHours &&
    traits.careCount < EVOLUTION_RULES.giltCareCount &&
    traits.workCount < EVOLUTION_RULES.inkWorkCount
  ) {
    return 3;
  }
  return 0;
}

/** 分段渐进升级曲线：从 level 升至 level + 1 所需经验（纯整数，TS 与 Dart 严格一致） */
export function expRequiredForLevel(level: number): number {
  const safeLv = Math.max(1, Math.floor(level));
  if (safeLv < 5) return 60 + (safeLv - 1) * 10; // 60, 70, 80, 90
  if (safeLv < 10) return 110 + (safeLv - 5) * 10; // 110..150
  if (safeLv < 20) return 160 + (safeLv - 10) * 15; // 160..295
  if (safeLv < 30) return 320 + (safeLv - 20) * 18; // 320..482
  return 500;
}

/** 根据累计经验计算等级、成长阶段、阶位与本级进度（TS 与 Dart 严格一致） */
export function resolveProgression(exp: number): {
  level: number;
  stage: PetStage;
  ascensionTier: number;
  levelExp: number;
  nextLevelExp: number;
} {
  let remaining = Math.max(0, Math.floor(exp));
  let level = 1;
  while (true) {
    const need = expRequiredForLevel(level);
    if (remaining < need) break;
    remaining -= need;
    level += 1;
  }

  let stage: PetStage = 'egg';
  if (level >= STAGE_LEVEL_THRESHOLDS.adult) {
    stage = 'adult';
  } else if (level >= STAGE_LEVEL_THRESHOLDS.teen) {
    stage = 'teen';
  } else if (level >= STAGE_LEVEL_THRESHOLDS.baby) {
    stage = 'baby';
  }

  let ascensionTier = 0;
  if (level >= ASCENSION_TIER_LEVELS.tier3) {
    ascensionTier = 3;
  } else if (level >= ASCENSION_TIER_LEVELS.tier2) {
    ascensionTier = 2;
  } else if (level >= ASCENSION_TIER_LEVELS.tier1) {
    ascensionTier = 1;
  }

  return {
    level,
    stage,
    ascensionTier,
    levelExp: remaining,
    nextLevelExp: expRequiredForLevel(level),
  };
}

/** 温润元气状态联动经验倍率（整数百分比：125 / 100 / 85 / 50，零浮点误差） */
export function resolveExpMultiplierPercent(stats: PetStats): number {
  if (stats.isSick) return 50;
  if (
    stats.hunger >= STAT_THRESHOLDS.happyThreshold &&
    stats.hygiene >= STAT_THRESHOLDS.happyThreshold &&
    stats.mood >= STAT_THRESHOLDS.happyThreshold
  ) {
    return 125;
  }
  if (
    stats.hunger <= STAT_THRESHOLDS.hungryExpressionThreshold ||
    stats.mood <= STAT_THRESHOLDS.sleepyExpressionThreshold
  ) {
    return 85;
  }
  return 100;
}

/** 按元气状态倍率换算实际经验（纯整数四舍五入，TS 与 Dart 100% 数值一致） */
export function scaleExpByStats(baseExp: number, stats: PetStats): number {
  if (baseExp <= 0) return 0;
  const pct = resolveExpMultiplierPercent(stats);
  return Math.max(1, Math.floor((baseExp * pct + 50) / 100));
}

/** 计算从 prevLevel 跨到 nextLevel 应获得的累计升级即时回馈（釉币 + 青釉窑晶） */
export function computeLevelUpBonus(
  prevLevel: number,
  nextLevel: number,
): { coins: number; kilnShards: number } {
  if (nextLevel <= prevLevel) return { coins: 0, kilnShards: 0 };
  let coins = 0;
  let kilnShards = 0;
  for (let lv = prevLevel + 1; lv <= nextLevel; lv += 1) {
    coins += LEVEL_UP_BASE_REWARD.coins;
    kilnShards += LEVEL_UP_BASE_REWARD.kilnShards;
    const milestone = LEVEL_UP_MILESTONE_BONUS[lv];
    if (milestone) {
      coins += milestone.coins;
      kilnShards += milestone.kilnShards;
    } else if (lv > 30) {
      coins += MASTER_OVERFLOW_LEVEL_BONUS.coins;
      kilnShards += MASTER_OVERFLOW_LEVEL_BONUS.kilnShards;
    }
  }
  return { coins, kilnShards };
}

/** 读取当日经验节律状态（跨日自动归零） */
function readDailyExpState(
  pet: PetProfile,
  today: number,
): { firstFeedClaimed: boolean; firstDecisionClaimed: boolean; tapExpEarned: number } {
  if (pet.dailyExpDay !== today) {
    return { firstFeedClaimed: false, firstDecisionClaimed: false, tapExpEarned: 0 };
  }
  return {
    firstFeedClaimed: pet.dailyFirstFeedClaimed === true,
    firstDecisionClaimed: pet.dailyFirstDecisionClaimed === true,
    tapExpEarned: clampInt(pet.dailyTapExpEarned ?? 0, 0, DAILY_TAP_EXP_CAP),
  };
}

/**
 * 统一补齐旧存档缺省字段、钳位配饰，并在首次成年时确定窑变分支。
 * 幂等纯函数：任意时刻都可以安全地重复调用。
 */
export function normalizeGrowth(pet: PetProfile): PetProfile {
  const traits = readTraits(pet);
  const accessories = normalizeAccessories(pet.accessories ?? DEFAULT_ACCESSORIES);

  const seen = new Set<EvolutionPath>();
  const unlocked: EvolutionPath[] = [];
  for (const path of pet.unlockedPaths ?? []) {
    if (isEvolutionPath(path) && !seen.has(path)) {
      seen.add(path);
      unlocked.push(path);
    }
  }

  let evolutionPath: EvolutionPath = isEvolutionPath(pet.evolutionPath)
    ? pet.evolutionPath
    : (unlocked[0] ?? 0);
  let nextUnlocked = unlocked;

  if (unlocked.length === 0) {
    if (pet.stage === 'adult') {
      // 从非 adult 首次晋升到 adult，或旧存档成年快照首次结算：按行为权重自然窑变
      evolutionPath = resolveEvolutionPath(traits);
      nextUnlocked = [evolutionPath];
    } else {
      evolutionPath = 0;
    }
  } else if (!seen.has(evolutionPath)) {
    // 保证 evolutionPath 始终出现在图鉴解锁列表中
    nextUnlocked = [...unlocked, evolutionPath];
  }

  const ascensionTier = clampInt(pet.ascensionTier ?? 0, 0, 3);

  const lastCheckInDay =
    typeof pet.lastCheckInDay === 'number' &&
    Number.isFinite(pet.lastCheckInDay) &&
    pet.lastCheckInDay >= 0
      ? Math.round(pet.lastCheckInDay)
      : undefined;
  const checkInStreak = clampInt(pet.checkInStreak ?? 0, 0, Number.MAX_SAFE_INTEGER);

  const claimedSet = new Set<string>();
  const claimedAchievements: string[] = [];
  for (const id of pet.claimedAchievements ?? []) {
    if (typeof id === 'string' && id in ACHIEVEMENT_REWARDS && !claimedSet.has(id)) {
      claimedSet.add(id);
      claimedAchievements.push(id);
    }
  }

  const ownedSet = new Set<string>();
  const ownedAccessories: string[] = [];
  for (const key of pet.ownedAccessories ?? []) {
    if (typeof key === 'string' && key in ACCESSORY_SHOP_CATALOG && !ownedSet.has(key)) {
      ownedSet.add(key);
      ownedAccessories.push(key);
    }
  }

  const dailyExpDay =
    typeof pet.dailyExpDay === 'number' &&
    Number.isFinite(pet.dailyExpDay) &&
    pet.dailyExpDay >= 0
      ? Math.round(pet.dailyExpDay)
      : undefined;

  const weeklyJournalWeek =
    typeof pet.weeklyJournalWeek === 'number' &&
    Number.isFinite(pet.weeklyJournalWeek) &&
    pet.weeklyJournalWeek >= 0
      ? Math.round(pet.weeklyJournalWeek)
      : undefined;

  const coasterSet = new Set<CoasterId>();
  const ownedCoasters: CoasterId[] = [];
  for (const id of pet.ownedCoasters ?? []) {
    if (
      typeof id === 'string' &&
      id !== 'none' &&
      id in COASTER_CATALOG &&
      !coasterSet.has(id as CoasterId)
    ) {
      coasterSet.add(id as CoasterId);
      ownedCoasters.push(id as CoasterId);
    }
  }
  const rawCoaster = pet.equippedCoaster;
  const equippedCoaster: CoasterId =
    rawCoaster && rawCoaster !== 'none' && coasterSet.has(rawCoaster)
      ? rawCoaster
      : 'none';

  return {
    ...pet,
    evolutionPath,
    ascensionTier,
    growthTraits: traits,
    unlockedPaths: nextUnlocked,
    accessories,
    maxTapCombo: clampInt(pet.maxTapCombo ?? 0, 0, Number.MAX_SAFE_INTEGER),
    ...(lastCheckInDay !== undefined ? { lastCheckInDay } : {}),
    checkInStreak,
    claimedAchievements,
    ownedAccessories,
    kilnShards: clampInt(pet.kilnShards ?? 0, 0, Number.MAX_SAFE_INTEGER),
    travelStamps: clampInt(pet.travelStamps ?? 0, 0, Number.MAX_SAFE_INTEGER),
    ...(dailyExpDay !== undefined ? { dailyExpDay } : {}),
    dailyFirstFeedClaimed: pet.dailyFirstFeedClaimed === true,
    dailyFirstDecisionClaimed: pet.dailyFirstDecisionClaimed === true,
    dailyTapExpEarned: clampInt(pet.dailyTapExpEarned ?? 0, 0, DAILY_TAP_EXP_CAP),
    ...(weeklyJournalWeek !== undefined ? { weeklyJournalWeek } : {}),
    weeklyFeedCount: clampInt(pet.weeklyFeedCount ?? 0, 0, 9999),
    weeklyTravelCount: clampInt(pet.weeklyTravelCount ?? 0, 0, 9999),
    weeklyWorkCount: clampInt(pet.weeklyWorkCount ?? 0, 0, 9999),
    weeklyRewardClaimed: pet.weeklyRewardClaimed === true,
    equippedCoaster,
    ownedCoasters,
  };
}

/** 累加单项行为倾向（保持不可变） */
function growTraits(pet: PetProfile, delta: Partial<PetGrowthTraits>): PetProfile {
  const traits = readTraits(pet);
  return {
    ...pet,
    growthTraits: {
      careCount: traits.careCount + Math.max(0, Math.floor(delta.careCount ?? 0)),
      workCount: traits.workCount + Math.max(0, Math.floor(delta.workCount ?? 0)),
      idleHours: traits.idleHours + Math.max(0, Math.floor(delta.idleHours ?? 0)),
    },
  };
}

/** 统一推导宠物表现姿态（供主屏 Rive 与背屏画布同步使用） */
export function deriveExpression(snapshot: PocketPetSnapshot): PetMoodExpression {
  if (snapshot.voice.status === 'listening') return 'listening';
  if (snapshot.voice.status === 'speaking') return 'speaking';
  if (snapshot.pendingDecisions.length > 0) return 'waiting_decision';
  if (snapshot.stats.isSick) return 'sick';
  if (snapshot.agentBridge.connected && snapshot.agentBridge.activeCount > 0) return 'working';
  if (snapshot.activity.type !== 'idle') return 'working';
  if (snapshot.stats.hunger <= STAT_THRESHOLDS.hungryExpressionThreshold) return 'hungry';
  if (snapshot.stats.mood <= STAT_THRESHOLDS.sleepyExpressionThreshold) return 'sleepy';
  if (
    snapshot.stats.hunger >= STAT_THRESHOLDS.happyThreshold &&
    snapshot.stats.hygiene >= STAT_THRESHOLDS.happyThreshold &&
    snapshot.stats.mood >= STAT_THRESHOLDS.happyThreshold
  ) {
    return 'happy';
  }
  return 'idle';
}

/** 生成开箱默认状态快照（LV.2 初生雏雀，本级进度 20/70，附开箱 3 枚青釉窑晶） */
export function createInitialSnapshot(nowMs: number, name = '糯米'): PocketPetSnapshot {
  const base: PocketPetSnapshot = {
    schemaVersion: 1,
    pet: {
      name,
      species: 'origin',
      stage: 'baby',
      level: 2,
      exp: 80,
      coins: 160,
      kilnShards: 3,
      travelStamps: 0,
      skinId: 'default',
      evolutionPath: 0,
      ascensionTier: 0,
      growthTraits: { ...DEFAULT_GROWTH_TRAITS },
      unlockedPaths: [],
      accessories: { ...DEFAULT_ACCESSORIES },
    },
    stats: {
      hunger: 86,
      hygiene: 92,
      mood: 88,
      health: 96,
      isSick: false,
    },
    expression: 'happy',
    activity: {
      type: 'idle',
      startedAt: 0,
      endsAt: 0,
    },
    events: {
      poopCount: 0,
      coinDrop: 0,
      lastTickAt: nowMs,
    },
    inventory: {
      food: 6,
      snack: 4,
      medicine: 2,
    },
    agentBridge: {
      connected: false,
      activeCount: 0,
      earnedCoinsThisSession: 0,
      updatedAt: nowMs,
    },
    pendingDecisions: [],
    voice: {
      status: 'idle',
      route: 'phone_mic',
      silentSubtitleOnly: true,
      updatedAt: nowMs,
    },
    calibration: { ...REAR_SCREEN_PRESETS.mi17pro },
    postcards: [],
  };
  return { ...base, expression: deriveExpression(base) };
}

/**
 * 出游到期确定性签发明信片（分级掉落：2h 轻出游不签发明信片；4h 常规 6 地；6h 深度优先稀有 6 地）
 * TS 与 Dart 保持完全一致，确保跨语言 Golden Test 零偏差。
 */
export function issueTravelPostcard(
  existing: readonly TravelPostcard[],
  endsAt: number,
  durationHours: number,
): TravelPostcard[] {
  if (durationHours < MIN_POSTCARD_TRAVEL_HOURS) {
    return [...existing];
  }
  const eligible = TRAVEL_POSTCARD_CATALOG.filter((entry) => entry.minHours <= durationHours);
  if (eligible.length === 0) return [...existing];

  const collected = new Set(existing.map((item) => item.destinationId));
  let chosen =
    durationHours >= DEEP_POSTCARD_TRAVEL_HOURS
      ? eligible.find(
          (entry) => entry.minHours >= DEEP_POSTCARD_TRAVEL_HOURS && !collected.has(entry.destinationId),
        )
      : undefined;
  chosen ??= eligible.find((entry) => !collected.has(entry.destinationId));
  if (!chosen) {
    const slot =
      (Math.floor(Math.max(0, endsAt) / MS_PER_HOUR) + existing.length) % eligible.length;
    chosen = eligible[slot] ?? eligible[0];
  }
  if (!chosen) return [...existing];
  const card: TravelPostcard = {
    id: `pc_${endsAt}_${chosen.destinationId}`,
    destinationId: chosen.destinationId,
    title: chosen.title,
    note: chosen.note,
    collectedAt: endsAt,
    durationHours,
  };
  const next = [...existing, card];
  return next.length > MAX_TRAVEL_POSTCARDS
    ? next.slice(next.length - MAX_TRAVEL_POSTCARDS)
    : next;
}

/** 结算已到期的挂机日程（打工 / 学习 / 出游：按排班分级签发明信片并同步累加每周窑口手札） */
function settleCompletedActivity(
  snapshot: PocketPetSnapshot,
  nowMs: number,
): Pick<PocketPetSnapshot, 'pet' | 'activity' | 'postcards'> {
  const currentPostcards = snapshot.postcards ?? [];
  if (snapshot.activity.type === 'idle' || nowMs < snapshot.activity.endsAt) {
    return {
      pet: { ...snapshot.pet },
      activity: { ...snapshot.activity },
      postcards: currentPostcards,
    };
  }

  const rewardConfig = ACTIVITY_REWARDS[snapshot.activity.type];
  const durationHours = Math.max(
    1,
    Math.round((snapshot.activity.endsAt - snapshot.activity.startedAt) / MS_PER_HOUR),
  );
  // 伴工 / 学习日程完成计入行为倾向，用于成年窑变分化
  const isWorkActivity =
    snapshot.activity.type === 'working' || snapshot.activity.type === 'studying';
  const isTravelActivity = snapshot.activity.type === 'traveling';
  let rewardedBasePet = growTraits(snapshot.pet, { workCount: isWorkActivity ? 1 : 0 });
  if (isWorkActivity) {
    rewardedBasePet = bumpWeeklyJournal(rewardedBasePet, nowMs, { work: 1 });
  } else if (isTravelActivity) {
    rewardedBasePet = bumpWeeklyJournal(rewardedBasePet, nowMs, { travel: 1 });
  }
  const expGain = scaleExpByStats(durationHours * rewardConfig.expPerHour, snapshot.stats);
  const coinsGain = durationHours * rewardConfig.coinsPerHour;

  let nextPostcards = currentPostcards;
  let stampsGain = 0;
  let shardsGain = 0;
  if (isTravelActivity) {
    if (durationHours < MIN_POSTCARD_TRAVEL_HOURS) {
      // 2h 轻出游：不签发新明信片，保底 +1 旅途邮戳
      stampsGain = 1;
      shardsGain = 0;
    } else {
      const collectedBefore = new Set(currentPostcards.map((item) => item.destinationId));
      nextPostcards = issueTravelPostcard(
        currentPostcards,
        snapshot.activity.endsAt,
        durationHours,
      );
      const latestCard = nextPostcards[nextPostcards.length - 1];
      const isNewDestination =
        latestCard !== undefined && !collectedBefore.has(latestCard.destinationId);
      const tpl = latestCard
        ? TRAVEL_POSTCARD_CATALOG.find((e) => e.destinationId === latestCard.destinationId)
        : undefined;
      const isDeepRare = isNewDestination && (tpl?.minHours ?? 4) >= DEEP_POSTCARD_TRAVEL_HOURS;
      // 首次抵达 6h 稀有目的地：+3 邮戳 +2 窑晶；首次抵达 4h 常规新地：+2 邮戳 +1 窑晶；重访：+1 邮戳
      stampsGain = isDeepRare ? 3 : isNewDestination ? 2 : 1;
      shardsGain = isDeepRare ? 2 : isNewDestination ? 1 : 0;
    }
  }

  const nextPet = addPetRewards(rewardedBasePet, expGain, {
    coinsDelta: coinsGain,
    kilnShardsDelta: shardsGain,
    travelStampsDelta: stampsGain,
  });

  return {
    pet: nextPet,
    activity: {
      type: 'idle',
      startedAt: 0,
      endsAt: 0,
    },
    postcards: nextPostcards,
  };
}

/**
 * 纯函数离线时间戳状态结算
 * 严禁依赖前端 setInterval 累减，任何状态读取或用户动作前均先执行此结算。
 */
export function settleState(snapshot: PocketPetSnapshot, nowMs: number): PocketPetSnapshot {
  const deltaMs = nowMs - snapshot.events.lastTickAt;

  // 时钟回拨保护：不做负向计算，保留原游标
  if (deltaMs <= 0) {
    const activeDecisions = snapshot.pendingDecisions.filter((d) => d.expiresAt > nowMs);
    const untouched: PocketPetSnapshot = {
      ...snapshot,
      // 旧存档首次结算时补齐窑变图鉴，时钟回拨也不做任何负向衰减
      pet: normalizeGrowth(snapshot.pet),
      pendingDecisions: activeDecisions,
    };
    return { ...untouched, expression: deriveExpression(untouched) };
  }

  const elapsedHours = deltaMs / MS_PER_HOUR;

  // 1. 计算基础衰减
  const poopPenalty = snapshot.events.poopCount * DECAY_RATES_PER_HOUR.hygienePenaltyPerPoop;
  const nextHunger = clampInt(
    snapshot.stats.hunger - elapsedHours * DECAY_RATES_PER_HOUR.hunger,
    0,
    100,
  );
  const nextHygiene = clampInt(
    snapshot.stats.hygiene - elapsedHours * (DECAY_RATES_PER_HOUR.hygiene + poopPenalty),
    0,
    100,
  );
  const nextMood = clampInt(
    snapshot.stats.mood - elapsedHours * DECAY_RATES_PER_HOUR.mood,
    STAT_THRESHOLDS.minMoodFloor,
    100,
  );

  // 2. 长期未照料时的虚弱保护（最低保留 health = 15，不设永久死亡）
  const isNeglected =
    nextHunger <= STAT_THRESHOLDS.neglectThreshold ||
    nextHygiene <= STAT_THRESHOLDS.neglectThreshold;
  const healthDecay = isNeglected
    ? elapsedHours * DECAY_RATES_PER_HOUR.healthPenaltyWhenNeglected
    : 0;
  const nextHealth = clampInt(
    snapshot.stats.health - healthDecay,
    STAT_THRESHOLDS.minHealthFloor,
    100,
  );
  const nextIsSick = snapshot.stats.isSick || nextHealth <= STAT_THRESHOLDS.sickHealthThreshold;

  // 3. 离散离线事件（便便与随机金币掉落）
  const poopSteps = Math.floor(elapsedHours / EVENT_RULES.poopIntervalHours);
  const nextPoopCount = Math.min(EVENT_RULES.maxPoopCount, snapshot.events.poopCount + poopSteps);

  const coinSteps = Math.floor(elapsedHours / EVENT_RULES.coinDropIntervalHours);
  const nextCoinDrop = Math.min(
    EVENT_RULES.maxCoinDrop,
    snapshot.events.coinDrop + coinSteps * EVENT_RULES.coinDropPerInterval,
  );

  // 4. 结算到期日程与清理过期决策
  const { pet, activity, postcards } = settleCompletedActivity(snapshot, nowMs);
  // 离线挂机推进按整小时累计，用于云团静眠雀的佛系挂机判定
  const petWithIdle = growTraits(pet, { idleHours: Math.floor(elapsedHours) });
  const activeDecisions = snapshot.pendingDecisions.filter((d) => d.expiresAt > nowMs);

  const nextSnapshot: PocketPetSnapshot = {
    ...snapshot,
    pet: normalizeGrowth(petWithIdle),
    activity,
    stats: {
      hunger: nextHunger,
      hygiene: nextHygiene,
      mood: nextMood,
      health: nextHealth,
      isSick: nextIsSick,
    },
    events: {
      poopCount: nextPoopCount,
      coinDrop: nextCoinDrop,
      lastTickAt: nowMs,
    },
    pendingDecisions: activeDecisions,
    postcards,
  };

  return {
    ...nextSnapshot,
    expression: deriveExpression(nextSnapshot),
  };
}

/** 辅助更新经验与三币资产，并按新曲线自动发放跨级即时回馈（釉币 + 青釉窑晶） */
function addPetRewards(
  pet: PocketPetSnapshot['pet'],
  expDelta: number,
  options?: {
    coinsDelta?: number;
    kilnShardsDelta?: number;
    travelStampsDelta?: number;
  },
): PocketPetSnapshot['pet'] {
  const safeExpDelta = Math.max(0, Math.round(expDelta));
  const prevLevel = resolveProgression(pet.exp).level;
  const nextExp = pet.exp + safeExpDelta;
  const { level, stage, ascensionTier } = resolveProgression(nextExp);
  const levelBonus =
    safeExpDelta > 0 ? computeLevelUpBonus(prevLevel, level) : { coins: 0, kilnShards: 0 };
  return {
    ...pet,
    exp: nextExp,
    coins: pet.coins + (options?.coinsDelta ?? 0) + levelBonus.coins,
    kilnShards: (pet.kilnShards ?? 0) + (options?.kilnShardsDelta ?? 0) + levelBonus.kilnShards,
    travelStamps: (pet.travelStamps ?? 0) + (options?.travelStampsDelta ?? 0),
    level,
    stage,
    ascensionTier,
  };
}

/**
 * 纯函数应用用户动作（先执行 settleState 推进时间戳，再变更状态）
 */
export function applyAction(
  snapshot: PocketPetSnapshot,
  action: PetAction,
  nowMs: number,
): PocketPetSnapshot {
  const settled = settleState(snapshot, nowMs);
  const today = resolveCheckInDay(nowMs);
  let next: PocketPetSnapshot = settled;

  switch (action.type) {
    case 'feed': {
      if (settled.inventory.food <= 0) return settled;
      const daily = readDailyExpState(settled.pet, today);
      const baseExp = daily.firstFeedClaimed
        ? ACTION_EFFECTS.feed.exp
        : ACTION_EFFECTS.feed.exp * 2;
      const expGain = scaleExpByStats(baseExp, settled.stats);
      const rewarded = addPetRewards(
        bumpWeeklyJournal(growTraits(settled.pet, { careCount: 1 }), nowMs, { feed: 1 }),
        expGain,
      );
      next = {
        ...settled,
        pet: {
          ...rewarded,
          dailyExpDay: today,
          dailyFirstFeedClaimed: true,
          dailyFirstDecisionClaimed: daily.firstDecisionClaimed,
          dailyTapExpEarned: daily.tapExpEarned,
        },
        inventory: { ...settled.inventory, food: settled.inventory.food - 1 },
        stats: {
          ...settled.stats,
          hunger: clampInt(settled.stats.hunger + ACTION_EFFECTS.feed.hunger, 0, 100),
          mood: clampInt(settled.stats.mood + ACTION_EFFECTS.feed.mood, 0, 100),
        },
      };
      break;
    }

    case 'snack': {
      if (settled.inventory.snack <= 0) return settled;
      const expGain = scaleExpByStats(ACTION_EFFECTS.snack.exp, settled.stats);
      next = {
        ...settled,
        pet: addPetRewards(
          bumpWeeklyJournal(growTraits(settled.pet, { careCount: 1 }), nowMs, { feed: 1 }),
          expGain,
        ),
        inventory: { ...settled.inventory, snack: settled.inventory.snack - 1 },
        stats: {
          ...settled.stats,
          hunger: clampInt(settled.stats.hunger + ACTION_EFFECTS.snack.hunger, 0, 100),
          mood: clampInt(settled.stats.mood + ACTION_EFFECTS.snack.mood, 0, 100),
        },
      };
      break;
    }

    case 'clean': {
      // 防刷经验门禁：仅在有便便或清洁度 ≤ 85 时发放清洁经验；洁净态清洁仅作轻抚互动
      const deservesExp =
        settled.events.poopCount > 0 ||
        settled.stats.hygiene <= CLEAN_EXP_HYGIENE_THRESHOLD;
      const expGain = deservesExp
        ? scaleExpByStats(ACTION_EFFECTS.clean.exp, settled.stats)
        : 0;
      next = {
        ...settled,
        pet: addPetRewards(growTraits(settled.pet, { careCount: 1 }), expGain),
        stats: {
          ...settled.stats,
          hygiene: clampInt(settled.stats.hygiene + ACTION_EFFECTS.clean.hygiene, 0, 100),
          mood: clampInt(settled.stats.mood + ACTION_EFFECTS.clean.mood, 0, 100),
        },
        events: {
          ...settled.events,
          poopCount: 0,
        },
      };
      break;
    }

    case 'medicine': {
      if (settled.inventory.medicine <= 0) return settled;
      const nextHealth = clampInt(settled.stats.health + ACTION_EFFECTS.medicine.health, 0, 100);
      const expGain = scaleExpByStats(ACTION_EFFECTS.medicine.exp, settled.stats);
      next = {
        ...settled,
        pet: addPetRewards(growTraits(settled.pet, { careCount: 1 }), expGain),
        inventory: { ...settled.inventory, medicine: settled.inventory.medicine - 1 },
        stats: {
          ...settled.stats,
          health: nextHealth,
          isSick: nextHealth <= STAT_THRESHOLDS.sickHealthThreshold,
        },
      };
      break;
    }

    case 'pet_tap': {
      const daily = readDailyExpState(settled.pet, today);
      const rawExp = scaleExpByStats(ACTION_EFFECTS.petTap.exp, settled.stats);
      const remainingCap = Math.max(0, DAILY_TAP_EXP_CAP - daily.tapExpEarned);
      const grantedExp = Math.min(rawExp, remainingCap);

      let nextPet: PetProfile = {
        ...addPetRewards(growTraits(settled.pet, { careCount: 1 }), grantedExp),
        dailyExpDay: today,
        dailyFirstFeedClaimed: daily.firstFeedClaimed,
        dailyFirstDecisionClaimed: daily.firstDecisionClaimed,
        dailyTapExpEarned: daily.tapExpEarned + grantedExp,
      };
      // 携带有效连击计数时刷新历史最高纪录，精确命中里程碑且刷新纪录才发放克制金币
      const comboCount = readComboCount(action.comboCount);
      if (comboCount !== null && comboCount > (settled.pet.maxTapCombo ?? 0)) {
        const bonusCoins = TAP_COMBO_MILESTONE_COINS[comboCount] ?? 0;
        nextPet = {
          ...nextPet,
          maxTapCombo: comboCount,
          coins: nextPet.coins + bonusCoins,
        };
      }
      next = {
        ...settled,
        pet: nextPet,
        stats: {
          ...settled.stats,
          mood: clampInt(settled.stats.mood + ACTION_EFFECTS.petTap.mood, 0, 100),
        },
      };
      break;
    }

    case 'collect_coins': {
      if (settled.events.coinDrop <= 0) return settled;
      next = {
        ...settled,
        pet: {
          ...settled.pet,
          coins: settled.pet.coins + settled.events.coinDrop,
        },
        events: {
          ...settled.events,
          coinDrop: 0,
        },
      };
      break;
    }

    case 'start_activity': {
      const cfg = ACTIVITY_REWARDS[action.activityType];
      const hours = Math.max(1, action.durationHours ?? cfg.defaultHours);
      next = {
        ...settled,
        activity: {
          type: action.activityType,
          label: action.label,
          startedAt: nowMs,
          endsAt: nowMs + hours * MS_PER_HOUR,
        },
      };
      break;
    }

    case 'cancel_activity': {
      next = {
        ...settled,
        activity: {
          type: 'idle',
          startedAt: 0,
          endsAt: 0,
        },
      };
      break;
    }

    case 'equip_accessories': {
      const current = settled.pet.accessories ?? DEFAULT_ACCESSORIES;
      // 未提供的槽位保持原样；显式传 0 表示卸下
      next = {
        ...settled,
        pet: {
          ...settled.pet,
          accessories: normalizeAccessories({
            head: action.head ?? current.head,
            face: action.face ?? current.face,
            neck: action.neck ?? current.neck,
          }),
        },
      };
      break;
    }

    case 'switch_evolution_path': {
      const tier = settled.pet.ascensionTier ?? 0;
      const isFreeTier = tier >= EVOLUTION_SWITCH_MIN_TIER;
      const canEarlyPay =
        !isFreeTier &&
        action.payWithShards === true &&
        settled.pet.stage === 'adult' &&
        action.path !== (settled.pet.evolutionPath ?? 0) &&
        (settled.pet.kilnShards ?? 0) >= EARLY_EVOLUTION_SWITCH_SHARDS;
      // LV.20 起永久免费重塑；LV.10~19 成年阶段仅显式使用 5 枚青釉窑晶方可提前体验
      if (!isEvolutionPath(action.path) || (!isFreeTier && !canEarlyPay)) {
        next = settled;
        break;
      }
      const unlocked = settled.pet.unlockedPaths ?? [];
      const nextUnlocked = unlocked.includes(action.path)
        ? unlocked
        : [...unlocked, action.path];
      next = {
        ...settled,
        pet: {
          ...settled.pet,
          evolutionPath: action.path,
          unlockedPaths: nextUnlocked,
          kilnShards:
            (settled.pet.kilnShards ?? 0) -
            (canEarlyPay ? EARLY_EVOLUTION_SWITCH_SHARDS : 0),
        },
      };
      break;
    }

    case 'resolve_decision': {
      const targetId = action.resolution.decisionId;
      const targetDecision = settled.pendingDecisions.find((d) => d.decisionId === targetId);
      if (!targetDecision) return settled;

      const remaining = settled.pendingDecisions.filter((d) => d.decisionId !== targetId);
      const isDeferred = action.resolution.outcome === 'deferred';
      const daily = readDailyExpState(settled.pet, today);
      const rewardCoins = isDeferred ? 0 : ACTION_EFFECTS.resolveDecision.coins;
      const baseExp = isDeferred
        ? 0
        : daily.firstDecisionClaimed
          ? ACTION_EFFECTS.resolveDecision.exp
          : ACTION_EFFECTS.resolveDecision.exp * 2;
      const rewardExp = scaleExpByStats(baseExp, settled.stats);
      const rewardMood = isDeferred ? 0 : ACTION_EFFECTS.resolveDecision.mood;
      const isHighRisk =
        targetDecision.riskLevel === 'high' || targetDecision.riskLevel === 'critical';
      const rewardShards = !isDeferred && isHighRisk ? 1 : 0;
      // 非延后的拍板计入伴工倾向与每周窑口手札，支撑守夜枭雀分化与周常沉淀
      const rewardedBasePet = isDeferred
        ? settled.pet
        : bumpWeeklyJournal(growTraits(settled.pet, { workCount: 1 }), nowMs, { work: 1 });
      const rewardedPet = addPetRewards(rewardedBasePet, rewardExp, {
        coinsDelta: rewardCoins,
        kilnShardsDelta: rewardShards,
      });

      next = {
        ...settled,
        pet: isDeferred
          ? rewardedPet
          : {
              ...rewardedPet,
              dailyExpDay: today,
              dailyFirstFeedClaimed: daily.firstFeedClaimed,
              dailyFirstDecisionClaimed: true,
              dailyTapExpEarned: daily.tapExpEarned,
            },
        stats: {
          ...settled.stats,
          mood: clampInt(settled.stats.mood + rewardMood, 0, 100),
        },
        pendingDecisions: remaining,
      };
      break;
    }

    case 'claim_daily_checkin': {
      const lastDay = settled.pet.lastCheckInDay;
      // 同一天重复领取或系统时钟回拨：幂等静默返回，严防刷币
      if (typeof lastDay === 'number' && today <= lastDay) {
        next = settled;
        break;
      }
      const prevStreak = settled.pet.checkInStreak ?? 0;
      const nextStreak =
        typeof lastDay === 'number' && today === lastDay + 1 ? prevStreak + 1 : 1;
      const rewardIdx = Math.min(nextStreak - 1, DAILY_CHECKIN_REWARDS.length - 1);
      const reward = DAILY_CHECKIN_REWARDS[rewardIdx] ?? DAILY_CHECKIN_REWARDS[0]!;
      const expGain = scaleExpByStats(reward.exp, settled.stats);
      const rewardedPet = addPetRewards(growTraits(settled.pet, { careCount: 1 }), expGain, {
        coinsDelta: reward.coins,
        kilnShardsDelta: reward.kilnShards,
      });
      next = {
        ...settled,
        pet: {
          ...rewardedPet,
          lastCheckInDay: today,
          checkInStreak: nextStreak,
        },
        stats: {
          ...settled.stats,
          mood: clampInt(settled.stats.mood + 5, 0, 100),
        },
        inventory:
          reward.snack > 0
            ? {
                ...settled.inventory,
                snack: settled.inventory.snack + reward.snack,
              }
            : settled.inventory,
      };
      break;
    }

    case 'claim_achievement_reward': {
      const id = action.achievementId;
      const bundle = ACHIEVEMENT_REWARD_BUNDLES[id];
      const claimed = settled.pet.claimedAchievements ?? [];
      // 二次校验白名单、解锁状态与未领取防重放
      if (!bundle || claimed.includes(id) || !isAchievementUnlocked(settled, id)) {
        next = settled;
        break;
      }
      next = {
        ...settled,
        pet: {
          ...settled.pet,
          coins: settled.pet.coins + bundle.coins,
          kilnShards: (settled.pet.kilnShards ?? 0) + bundle.kilnShards,
          travelStamps: (settled.pet.travelStamps ?? 0) + bundle.travelStamps,
          claimedAchievements: [...claimed, id],
        },
      };
      break;
    }

    case 'buy_accessory': {
      const key = accessoryKey(action.slot, Math.round(action.value));
      const rule = ACCESSORY_SHOP_CATALOG[key];
      if (!rule) {
        next = settled;
        break;
      }
      const owned = settled.pet.ownedAccessories ?? [];
      const tier = settled.pet.ascensionTier ?? 0;
      // 已通过阶位免费解锁或已购入：幂等不扣费
      if (tier >= rule.requiredTier || owned.includes(key)) {
        next = settled;
        break;
      }
      if (action.currency === 'kiln_shards') {
        const shards = settled.pet.kilnShards ?? 0;
        if (rule.shardPrice <= 0 || shards < rule.shardPrice) {
          next = settled;
          break;
        }
        next = {
          ...settled,
          pet: {
            ...settled.pet,
            kilnShards: shards - rule.shardPrice,
            ownedAccessories: [...owned, key],
          },
        };
      } else {
        if (rule.price <= 0 || settled.pet.coins < rule.price) {
          next = settled;
          break;
        }
        next = {
          ...settled,
          pet: {
            ...settled.pet,
            coins: settled.pet.coins - rule.price,
            ownedAccessories: [...owned, key],
          },
        };
      }
      break;
    }

    case 'redeem_stamp_item': {
      const rule = STAMP_SHOP_CATALOG[action.itemId];
      const stamps = settled.pet.travelStamps ?? 0;
      if (!rule || stamps < rule.costStamps) {
        next = settled;
        break;
      }
      const expGain = scaleExpByStats(rule.exp, settled.stats);
      const rewardedPet = addPetRewards(settled.pet, expGain, {
        coinsDelta: rule.coins,
        kilnShardsDelta: rule.kilnShards,
        travelStampsDelta: -rule.costStamps,
      });
      next = {
        ...settled,
        pet: rewardedPet,
        inventory: {
          food: settled.inventory.food + rule.food,
          snack: settled.inventory.snack + rule.snack,
          medicine: settled.inventory.medicine + rule.medicine,
        },
      };
      break;
    }

    case 'use_kiln_tea': {
      const shards = settled.pet.kilnShards ?? 0;
      if (shards < KILN_TEA_RULE.costShards) {
        next = settled;
        break;
      }
      const expGain = scaleExpByStats(KILN_TEA_RULE.baseExp, settled.stats);
      const rewardedPet = addPetRewards(settled.pet, expGain, {
        kilnShardsDelta: -KILN_TEA_RULE.costShards,
      });
      next = {
        ...settled,
        pet: rewardedPet,
        stats: {
          ...settled.stats,
          mood: clampInt(settled.stats.mood + KILN_TEA_RULE.mood, 0, 100),
        },
      };
      break;
    }

    case 'claim_weekly_journal': {
      const journal = previewWeeklyJournal(settled.pet, nowMs);
      if (!journal.canClaim) {
        next = settled;
        break;
      }
      const expGain = scaleExpByStats(WEEKLY_JOURNAL_REWARD.baseExp, settled.stats);
      const rewardedPet = addPetRewards(settled.pet, expGain, {
        coinsDelta: WEEKLY_JOURNAL_REWARD.coins,
        kilnShardsDelta: WEEKLY_JOURNAL_REWARD.kilnShards,
        travelStampsDelta: WEEKLY_JOURNAL_REWARD.travelStamps,
      });
      next = {
        ...settled,
        pet: {
          ...rewardedPet,
          weeklyJournalWeek: journal.week,
          weeklyFeedCount: journal.feedCount,
          weeklyTravelCount: journal.travelCount,
          weeklyWorkCount: journal.workCount,
          weeklyRewardClaimed: true,
        },
      };
      break;
    }

    case 'buy_coaster': {
      const rule = COASTER_CATALOG[action.coasterId];
      const owned = settled.pet.ownedCoasters ?? [];
      if (!rule || rule.id === 'none' || owned.includes(rule.id)) {
        next = settled;
        break;
      }
      const currency = action.currency ?? 'coins';
      if (currency === 'kiln_shards') {
        const shards = settled.pet.kilnShards ?? 0;
        if (rule.priceShards <= 0 || shards < rule.priceShards) {
          next = settled;
          break;
        }
        next = {
          ...settled,
          pet: {
            ...settled.pet,
            kilnShards: shards - rule.priceShards,
            ownedCoasters: [...owned, rule.id],
            equippedCoaster: rule.id,
          },
        };
      } else if (currency === 'travel_stamps') {
        const stamps = settled.pet.travelStamps ?? 0;
        if (rule.priceStamps <= 0 || stamps < rule.priceStamps) {
          next = settled;
          break;
        }
        next = {
          ...settled,
          pet: {
            ...settled.pet,
            travelStamps: stamps - rule.priceStamps,
            ownedCoasters: [...owned, rule.id],
            equippedCoaster: rule.id,
          },
        };
      } else {
        if (rule.priceCoins <= 0 || settled.pet.coins < rule.priceCoins) {
          next = settled;
          break;
        }
        next = {
          ...settled,
          pet: {
            ...settled.pet,
            coins: settled.pet.coins - rule.priceCoins,
            ownedCoasters: [...owned, rule.id],
            equippedCoaster: rule.id,
          },
        };
      }
      break;
    }

    case 'equip_coaster': {
      const id = action.coasterId;
      const owned = settled.pet.ownedCoasters ?? [];
      if (!(id in COASTER_CATALOG) || (id !== 'none' && !owned.includes(id))) {
        next = settled;
        break;
      }
      next = {
        ...settled,
        pet: {
          ...settled.pet,
          equippedCoaster: id,
        },
      };
      break;
    }
  }

  // 统一收口：补齐缺省字段、钳位配饰，并在跨入成年时结算窑变分支
  const normalized: PocketPetSnapshot = {
    ...next,
    pet: normalizeGrowth(next.pet),
  };
  return {
    ...normalized,
    expression: deriveExpression(normalized),
  };
}
