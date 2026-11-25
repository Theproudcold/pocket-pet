import {
  ACCESSORY_SLOT_MAX,
  ASCENSION_TIER_LEVELS,
  DEFAULT_ACCESSORIES,
  DEFAULT_GROWTH_TRAITS,
  EVOLUTION_SWITCH_MIN_TIER,
  MAX_EQUIPPED_ACCESSORIES,
  REAR_SCREEN_PRESETS,
  type EvolutionPath,
  type PetAccessories,
  type PetAction,
  type PetGrowthTraits,
  type PetMoodExpression,
  type PetProfile,
  type PetStage,
  type PocketPetSnapshot,
} from '@pocket-pet/protocol';
import {
  ACTION_EFFECTS,
  ACTIVITY_REWARDS,
  DECAY_RATES_PER_HOUR,
  EVENT_RULES,
  EVOLUTION_RULES,
  EXP_PER_LEVEL,
  STAGE_LEVEL_THRESHOLDS,
  STAT_THRESHOLDS,
  TAP_COMBO_MILESTONE_COINS,
} from './constants.js';

const MS_PER_HOUR = 3_600_000;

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

/** 根据累计经验计算等级、成长阶段与阶位 */
export function resolveProgression(exp: number): {
  level: number;
  stage: PetStage;
  ascensionTier: number;
} {
  const safeExp = Math.max(0, Math.floor(exp));
  const level = Math.floor(safeExp / EXP_PER_LEVEL) + 1;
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

  return { level, stage, ascensionTier };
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

  return {
    ...pet,
    evolutionPath,
    ascensionTier,
    growthTraits: traits,
    unlockedPaths: nextUnlocked,
    accessories,
    maxTapCombo: clampInt(pet.maxTapCombo ?? 0, 0, Number.MAX_SAFE_INTEGER),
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

/** 生成开箱默认状态快照 */
export function createInitialSnapshot(nowMs: number, name = '糯米'): PocketPetSnapshot {
  const base: PocketPetSnapshot = {
    schemaVersion: 1,
    pet: {
      name,
      species: 'origin',
      stage: 'baby',
      level: 2,
      exp: 120,
      coins: 160,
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
  };
  return { ...base, expression: deriveExpression(base) };
}

/** 结算已到期的挂机日程（打工 / 学习 / 出游） */
function settleCompletedActivity(
  snapshot: PocketPetSnapshot,
  nowMs: number,
): Pick<PocketPetSnapshot, 'pet' | 'activity'> {
  if (snapshot.activity.type === 'idle' || nowMs < snapshot.activity.endsAt) {
    return { pet: { ...snapshot.pet }, activity: { ...snapshot.activity } };
  }

  const rewardConfig = ACTIVITY_REWARDS[snapshot.activity.type];
  const durationHours = Math.max(
    1,
    Math.round((snapshot.activity.endsAt - snapshot.activity.startedAt) / MS_PER_HOUR),
  );
  // 伴工 / 学习日程完成计入行为倾向，用于成年窑变分化
  const isWorkActivity =
    snapshot.activity.type === 'working' || snapshot.activity.type === 'studying';
  const rewardedPet = growTraits(snapshot.pet, { workCount: isWorkActivity ? 1 : 0 });
  const nextExp = rewardedPet.exp + durationHours * rewardConfig.expPerHour;
  const nextCoins = rewardedPet.coins + durationHours * rewardConfig.coinsPerHour;
  const { level, stage, ascensionTier } = resolveProgression(nextExp);

  return {
    pet: {
      ...rewardedPet,
      exp: nextExp,
      coins: nextCoins,
      level,
      stage,
      ascensionTier,
    },
    activity: {
      type: 'idle',
      startedAt: 0,
      endsAt: 0,
    },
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
  const { pet, activity } = settleCompletedActivity(snapshot, nowMs);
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
  };

  return {
    ...nextSnapshot,
    expression: deriveExpression(nextSnapshot),
  };
}

/** 辅助更新经验并重算等级、阶段与阶位 */
function addPetRewards(
  pet: PocketPetSnapshot['pet'],
  expDelta: number,
  coinsDelta = 0,
): PocketPetSnapshot['pet'] {
  const nextExp = pet.exp + expDelta;
  const { level, stage, ascensionTier } = resolveProgression(nextExp);
  return {
    ...pet,
    exp: nextExp,
    coins: pet.coins + coinsDelta,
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
  let next: PocketPetSnapshot = settled;

  switch (action.type) {
    case 'feed': {
      if (settled.inventory.food <= 0) return settled;
      next = {
        ...settled,
        pet: addPetRewards(growTraits(settled.pet, { careCount: 1 }), ACTION_EFFECTS.feed.exp),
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
      next = {
        ...settled,
        pet: addPetRewards(growTraits(settled.pet, { careCount: 1 }), ACTION_EFFECTS.snack.exp),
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
      next = {
        ...settled,
        pet: addPetRewards(growTraits(settled.pet, { careCount: 1 }), ACTION_EFFECTS.clean.exp),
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
      next = {
        ...settled,
        pet: addPetRewards(growTraits(settled.pet, { careCount: 1 }), ACTION_EFFECTS.medicine.exp),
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
      let nextPet = addPetRewards(
        growTraits(settled.pet, { careCount: 1 }),
        ACTION_EFFECTS.petTap.exp,
      );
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
      // 仅 LV.20 器灵及以上可窑变重塑；非法路径静默拒绝，保持两端一致
      if (tier < EVOLUTION_SWITCH_MIN_TIER || !isEvolutionPath(action.path)) {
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
        },
      };
      break;
    }

    case 'resolve_decision': {
      const targetId = action.resolution.decisionId;
      const exists = settled.pendingDecisions.some((d) => d.decisionId === targetId);
      if (!exists) return settled;

      const remaining = settled.pendingDecisions.filter((d) => d.decisionId !== targetId);
      const isDeferred = action.resolution.outcome === 'deferred';
      const rewardCoins = isDeferred ? 0 : ACTION_EFFECTS.resolveDecision.coins;
      const rewardExp = isDeferred ? 0 : ACTION_EFFECTS.resolveDecision.exp;
      const rewardMood = isDeferred ? 0 : ACTION_EFFECTS.resolveDecision.mood;
      // 非延后的拍板计入伴工倾向，支撑守夜枭雀分化
      const rewardedPet = isDeferred
        ? settled.pet
        : growTraits(settled.pet, { workCount: 1 });

      next = {
        ...settled,
        pet: addPetRewards(rewardedPet, rewardExp, rewardCoins),
        stats: {
          ...settled.stats,
          mood: clampInt(settled.stats.mood + rewardMood, 0, 100),
        },
        pendingDecisions: remaining,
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
