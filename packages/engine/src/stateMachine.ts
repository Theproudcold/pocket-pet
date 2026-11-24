import {
  REAR_SCREEN_PRESETS,
  type PetAction,
  type PetMoodExpression,
  type PetStage,
  type PocketPetSnapshot,
} from '@pocket-pet/protocol';
import {
  ACTION_EFFECTS,
  ACTIVITY_REWARDS,
  DECAY_RATES_PER_HOUR,
  EVENT_RULES,
  EXP_PER_LEVEL,
  STAGE_LEVEL_THRESHOLDS,
  STAT_THRESHOLDS,
} from './constants.js';

const MS_PER_HOUR = 3_600_000;

/** 将数值钳位到指定区间并取整，避免跨语言浮点漂移 */
function clampInt(value: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, Math.round(value)));
}

/** 根据累计经验计算等级与成长阶段 */
export function resolveProgression(exp: number): { level: number; stage: PetStage } {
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
  return { level, stage };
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
  const nextExp = snapshot.pet.exp + durationHours * rewardConfig.expPerHour;
  const nextCoins = snapshot.pet.coins + durationHours * rewardConfig.coinsPerHour;
  const { level, stage } = resolveProgression(nextExp);

  return {
    pet: {
      ...snapshot.pet,
      exp: nextExp,
      coins: nextCoins,
      level,
      stage,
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
  const activeDecisions = snapshot.pendingDecisions.filter((d) => d.expiresAt > nowMs);

  const nextSnapshot: PocketPetSnapshot = {
    ...snapshot,
    pet,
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

/** 辅助更新经验并重算等级阶段 */
function addPetRewards(
  pet: PocketPetSnapshot['pet'],
  expDelta: number,
  coinsDelta = 0,
): PocketPetSnapshot['pet'] {
  const nextExp = pet.exp + expDelta;
  const { level, stage } = resolveProgression(nextExp);
  return {
    ...pet,
    exp: nextExp,
    coins: pet.coins + coinsDelta,
    level,
    stage,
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
        pet: addPetRewards(settled.pet, ACTION_EFFECTS.feed.exp),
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
        pet: addPetRewards(settled.pet, ACTION_EFFECTS.snack.exp),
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
        pet: addPetRewards(settled.pet, ACTION_EFFECTS.clean.exp),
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
        pet: addPetRewards(settled.pet, ACTION_EFFECTS.medicine.exp),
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
      next = {
        ...settled,
        pet: addPetRewards(settled.pet, ACTION_EFFECTS.petTap.exp),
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

    case 'resolve_decision': {
      const targetId = action.resolution.decisionId;
      const exists = settled.pendingDecisions.some((d) => d.decisionId === targetId);
      if (!exists) return settled;

      const remaining = settled.pendingDecisions.filter((d) => d.decisionId !== targetId);
      const rewardCoins =
        action.resolution.outcome === 'deferred' ? 0 : ACTION_EFFECTS.resolveDecision.coins;
      const rewardExp =
        action.resolution.outcome === 'deferred' ? 0 : ACTION_EFFECTS.resolveDecision.exp;
      const rewardMood =
        action.resolution.outcome === 'deferred' ? 0 : ACTION_EFFECTS.resolveDecision.mood;

      next = {
        ...settled,
        pet: addPetRewards(settled.pet, rewardExp, rewardCoins),
        stats: {
          ...settled.stats,
          mood: clampInt(settled.stats.mood + rewardMood, 0, 100),
        },
        pendingDecisions: remaining,
      };
      break;
    }
  }

  return {
    ...next,
    expression: deriveExpression(next),
  };
}
