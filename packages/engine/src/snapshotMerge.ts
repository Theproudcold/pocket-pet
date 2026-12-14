import {
  DAILY_TAP_EXP_CAP,
  MAX_TRAVEL_POSTCARDS,
  type EvolutionPath,
  type PetProfile,
  type PocketPetSnapshot,
  type TravelPostcard,
} from '@pocket-pet/protocol';
import { deriveExpression, normalizeGrowth } from './stateMachine.js';

function clampInt(value: number, min: number, max: number): number {
  if (!Number.isFinite(value)) return min;
  return Math.max(min, Math.min(max, Math.round(value)));
}

function readOptionalNonNegativeDay(value: number | undefined): number {
  if (typeof value !== 'number' || !Number.isFinite(value) || value < 0) {
    return -1;
  }
  return Math.round(value);
}

/** 合并两份不可变旅途明信片集合：按 id 去重（primary 优先），按收集时间与 id 升序截断保留最新 24 张 */
function mergePostcards(
  primary: readonly TravelPostcard[] | undefined,
  secondary: readonly TravelPostcard[] | undefined,
): TravelPostcard[] {
  const byId = new Map<string, TravelPostcard>();
  for (const card of primary ?? []) {
    if (card?.id && !byId.has(card.id)) {
      byId.set(card.id, { ...card });
    }
  }
  for (const card of secondary ?? []) {
    if (card?.id && !byId.has(card.id)) {
      byId.set(card.id, { ...card });
    }
  }
  const sorted = Array.from(byId.values()).sort((a, b) => {
    if (a.collectedAt !== b.collectedAt) {
      return a.collectedAt - b.collectedAt;
    }
    return a.id < b.id ? -1 : a.id > b.id ? 1 : 0;
  });
  return sorted.length > MAX_TRAVEL_POSTCARDS
    ? sorted.slice(sorted.length - MAX_TRAVEL_POSTCARDS)
    : sorted;
}

/**
 * 跨端快照语义安全合并纯函数（TS 与 Dart 保持 100% 数值与结构一致）：
 * - 以 lastTickAt 严格更新的一方作为主时间线（primary），保留实时四维、货币、背包与日程；
 * - 对不可逆收藏（明信片、轻成就、已购配饰、已购茶托、已解锁窑变路径）做有序并集；
 * - 对单调成长项（等级/经验词典序、最高连击、行为倾向、签到与周期计数）做防回退合并；
 * - 严格保留 base 端的本机设备态（calibration、agentBridge、pendingDecisions、voice）。
 */
export function mergeRemoteSnapshot(
  base: PocketPetSnapshot,
  incoming: PocketPetSnapshot,
): PocketPetSnapshot {
  const incomingIsNewer = incoming.events.lastTickAt > base.events.lastTickAt;
  const primary = incomingIsNewer ? incoming : base;
  const secondary = incomingIsNewer ? base : incoming;

  const pPet = primary.pet;
  const sPet = secondary.pet;

  const useSecondaryProg =
    sPet.level > pPet.level ||
    (sPet.level === pPet.level && sPet.exp > pPet.exp);
  const progPet = useSecondaryProg ? sPet : pPet;
  const evolutionPath: EvolutionPath =
    useSecondaryProg && pPet.stage !== 'adult' && sPet.stage === 'adult'
      ? (sPet.evolutionPath ?? pPet.evolutionPath ?? 0)
      : (pPet.evolutionPath ?? 0);

  const pTraits = pPet.growthTraits;
  const sTraits = sPet.growthTraits;
  const growthTraits = {
    careCount: Math.max(0, Math.round(pTraits?.careCount ?? 0), Math.round(sTraits?.careCount ?? 0)),
    workCount: Math.max(0, Math.round(pTraits?.workCount ?? 0), Math.round(sTraits?.workCount ?? 0)),
    idleHours: Math.max(0, Math.round(pTraits?.idleHours ?? 0), Math.round(sTraits?.idleHours ?? 0)),
  };

  // 每日签到：以较新日序为准，同日取较高连签天数
  const pCheckDay = readOptionalNonNegativeDay(pPet.lastCheckInDay);
  const sCheckDay = readOptionalNonNegativeDay(sPet.lastCheckInDay);
  let lastCheckInDay: number | undefined;
  let checkInStreak: number;
  if (sCheckDay > pCheckDay) {
    lastCheckInDay = sCheckDay;
    checkInStreak = clampInt(sPet.checkInStreak ?? 0, 0, Number.MAX_SAFE_INTEGER);
  } else if (pCheckDay > sCheckDay) {
    lastCheckInDay = pCheckDay;
    checkInStreak = clampInt(pPet.checkInStreak ?? 0, 0, Number.MAX_SAFE_INTEGER);
  } else if (pCheckDay >= 0) {
    lastCheckInDay = pCheckDay;
    checkInStreak = Math.max(
      clampInt(pPet.checkInStreak ?? 0, 0, Number.MAX_SAFE_INTEGER),
      clampInt(sPet.checkInStreak ?? 0, 0, Number.MAX_SAFE_INTEGER),
    );
  } else {
    lastCheckInDay = undefined;
    checkInStreak = Math.max(
      clampInt(pPet.checkInStreak ?? 0, 0, Number.MAX_SAFE_INTEGER),
      clampInt(sPet.checkInStreak ?? 0, 0, Number.MAX_SAFE_INTEGER),
    );
  }

  // 每日经验节律：以较新东八区日序为准，同日按防重复领取逻辑取并集与较大连点上限
  const pExpDay = readOptionalNonNegativeDay(pPet.dailyExpDay);
  const sExpDay = readOptionalNonNegativeDay(sPet.dailyExpDay);
  let dailyExpDay: number | undefined;
  let dailyFirstFeedClaimed = false;
  let dailyFirstDecisionClaimed = false;
  let dailyTapExpEarned = 0;
  if (sExpDay > pExpDay) {
    dailyExpDay = sExpDay;
    dailyFirstFeedClaimed = sPet.dailyFirstFeedClaimed === true;
    dailyFirstDecisionClaimed = sPet.dailyFirstDecisionClaimed === true;
    dailyTapExpEarned = clampInt(sPet.dailyTapExpEarned ?? 0, 0, DAILY_TAP_EXP_CAP);
  } else if (pExpDay > sExpDay) {
    dailyExpDay = pExpDay;
    dailyFirstFeedClaimed = pPet.dailyFirstFeedClaimed === true;
    dailyFirstDecisionClaimed = pPet.dailyFirstDecisionClaimed === true;
    dailyTapExpEarned = clampInt(pPet.dailyTapExpEarned ?? 0, 0, DAILY_TAP_EXP_CAP);
  } else if (pExpDay >= 0) {
    dailyExpDay = pExpDay;
    dailyFirstFeedClaimed =
      pPet.dailyFirstFeedClaimed === true || sPet.dailyFirstFeedClaimed === true;
    dailyFirstDecisionClaimed =
      pPet.dailyFirstDecisionClaimed === true || sPet.dailyFirstDecisionClaimed === true;
    dailyTapExpEarned = Math.max(
      clampInt(pPet.dailyTapExpEarned ?? 0, 0, DAILY_TAP_EXP_CAP),
      clampInt(sPet.dailyTapExpEarned ?? 0, 0, DAILY_TAP_EXP_CAP),
    );
  }

  // 每周窑口手札：以较新周序为准，同周取各项目标较高进度与防重复领奖
  const pWeek = readOptionalNonNegativeDay(pPet.weeklyJournalWeek);
  const sWeek = readOptionalNonNegativeDay(sPet.weeklyJournalWeek);
  let weeklyJournalWeek: number | undefined;
  let weeklyFeedCount = 0;
  let weeklyTravelCount = 0;
  let weeklyWorkCount = 0;
  let weeklyRewardClaimed = false;
  if (sWeek > pWeek) {
    weeklyJournalWeek = sWeek;
    weeklyFeedCount = clampInt(sPet.weeklyFeedCount ?? 0, 0, 9999);
    weeklyTravelCount = clampInt(sPet.weeklyTravelCount ?? 0, 0, 9999);
    weeklyWorkCount = clampInt(sPet.weeklyWorkCount ?? 0, 0, 9999);
    weeklyRewardClaimed = sPet.weeklyRewardClaimed === true;
  } else if (pWeek > sWeek) {
    weeklyJournalWeek = pWeek;
    weeklyFeedCount = clampInt(pPet.weeklyFeedCount ?? 0, 0, 9999);
    weeklyTravelCount = clampInt(pPet.weeklyTravelCount ?? 0, 0, 9999);
    weeklyWorkCount = clampInt(pPet.weeklyWorkCount ?? 0, 0, 9999);
    weeklyRewardClaimed = pPet.weeklyRewardClaimed === true;
  } else if (pWeek >= 0) {
    weeklyJournalWeek = pWeek;
    weeklyFeedCount = Math.max(
      clampInt(pPet.weeklyFeedCount ?? 0, 0, 9999),
      clampInt(sPet.weeklyFeedCount ?? 0, 0, 9999),
    );
    weeklyTravelCount = Math.max(
      clampInt(pPet.weeklyTravelCount ?? 0, 0, 9999),
      clampInt(sPet.weeklyTravelCount ?? 0, 0, 9999),
    );
    weeklyWorkCount = Math.max(
      clampInt(pPet.weeklyWorkCount ?? 0, 0, 9999),
      clampInt(sPet.weeklyWorkCount ?? 0, 0, 9999),
    );
    weeklyRewardClaimed =
      pPet.weeklyRewardClaimed === true || sPet.weeklyRewardClaimed === true;
  }

  const rawMergedPet: PetProfile = {
    name: pPet.name,
    species: pPet.species,
    stage: progPet.stage,
    level: progPet.level,
    exp: progPet.exp,
    coins: pPet.coins,
    skinId: pPet.skinId,
    evolutionPath,
    ascensionTier: progPet.ascensionTier ?? 0,
    growthTraits,
    unlockedPaths: [...(pPet.unlockedPaths ?? []), ...(sPet.unlockedPaths ?? [])],
    accessories: {
      head: pPet.accessories?.head ?? 0,
      face: pPet.accessories?.face ?? 0,
      neck: pPet.accessories?.neck ?? 0,
    },
    maxTapCombo: Math.max(
      0,
      Math.round(pPet.maxTapCombo ?? 0),
      Math.round(sPet.maxTapCombo ?? 0),
    ),
    ...(lastCheckInDay !== undefined ? { lastCheckInDay } : {}),
    checkInStreak,
    claimedAchievements: [
      ...(pPet.claimedAchievements ?? []),
      ...(sPet.claimedAchievements ?? []),
    ],
    ownedAccessories: [
      ...(pPet.ownedAccessories ?? []),
      ...(sPet.ownedAccessories ?? []),
    ],
    kilnShards: clampInt(pPet.kilnShards ?? 0, 0, Number.MAX_SAFE_INTEGER),
    travelStamps: clampInt(pPet.travelStamps ?? 0, 0, Number.MAX_SAFE_INTEGER),
    ...(dailyExpDay !== undefined ? { dailyExpDay } : {}),
    dailyFirstFeedClaimed,
    dailyFirstDecisionClaimed,
    dailyTapExpEarned,
    ...(weeklyJournalWeek !== undefined ? { weeklyJournalWeek } : {}),
    weeklyFeedCount,
    weeklyTravelCount,
    weeklyWorkCount,
    weeklyRewardClaimed,
    equippedCoaster: pPet.equippedCoaster ?? 'none',
    ownedCoasters: [...(pPet.ownedCoasters ?? []), ...(sPet.ownedCoasters ?? [])],
  };

  const merged: PocketPetSnapshot = {
    schemaVersion: 1,
    pet: normalizeGrowth(rawMergedPet),
    stats: { ...primary.stats },
    expression: primary.expression,
    activity: { ...primary.activity },
    events: { ...primary.events },
    inventory: { ...primary.inventory },
    agentBridge: {
      ...base.agentBridge,
    },
    pendingDecisions: base.pendingDecisions.map((d) => ({
      ...d,
      ...(d.options ? { options: d.options.map((o) => ({ ...o })) } : {}),
    })),
    voice: { ...base.voice },
    calibration: { ...base.calibration },
    postcards: mergePostcards(primary.postcards, secondary.postcards),
  };

  return {
    ...merged,
    expression: deriveExpression(merged),
  };
}

/**
 * 生成跨端宠物存档语义指纹（剥离设备本地的 calibration/agentBridge/pendingDecisions/voice），
 * 用于判断两份快照在宠物进度、四维、背包与收藏上是否完全一致，防止同步乒乓回环。
 */
export function canonicalPetSyncKey(snapshot: PocketPetSnapshot): string {
  const pet = normalizeGrowth(snapshot.pet);
  const postcards = mergePostcards(snapshot.postcards, undefined);
  return JSON.stringify({
    pet: {
      name: pet.name,
      species: pet.species,
      stage: pet.stage,
      level: pet.level,
      exp: pet.exp,
      coins: pet.coins,
      skinId: pet.skinId,
      evolutionPath: pet.evolutionPath ?? 0,
      ascensionTier: pet.ascensionTier ?? 0,
      growthTraits: {
        careCount: pet.growthTraits?.careCount ?? 0,
        workCount: pet.growthTraits?.workCount ?? 0,
        idleHours: pet.growthTraits?.idleHours ?? 0,
      },
      unlockedPaths: pet.unlockedPaths ?? [],
      accessories: {
        head: pet.accessories?.head ?? 0,
        face: pet.accessories?.face ?? 0,
        neck: pet.accessories?.neck ?? 0,
      },
      maxTapCombo: pet.maxTapCombo ?? 0,
      lastCheckInDay: pet.lastCheckInDay ?? null,
      checkInStreak: pet.checkInStreak ?? 0,
      claimedAchievements: pet.claimedAchievements ?? [],
      ownedAccessories: pet.ownedAccessories ?? [],
      kilnShards: pet.kilnShards ?? 0,
      travelStamps: pet.travelStamps ?? 0,
      dailyExpDay: pet.dailyExpDay ?? null,
      dailyFirstFeedClaimed: pet.dailyFirstFeedClaimed === true,
      dailyFirstDecisionClaimed: pet.dailyFirstDecisionClaimed === true,
      dailyTapExpEarned: pet.dailyTapExpEarned ?? 0,
      weeklyJournalWeek: pet.weeklyJournalWeek ?? null,
      weeklyFeedCount: pet.weeklyFeedCount ?? 0,
      weeklyTravelCount: pet.weeklyTravelCount ?? 0,
      weeklyWorkCount: pet.weeklyWorkCount ?? 0,
      weeklyRewardClaimed: pet.weeklyRewardClaimed === true,
      equippedCoaster: pet.equippedCoaster ?? 'none',
      ownedCoasters: pet.ownedCoasters ?? [],
    },
    stats: {
      hunger: snapshot.stats.hunger,
      hygiene: snapshot.stats.hygiene,
      mood: snapshot.stats.mood,
      health: snapshot.stats.health,
      isSick: snapshot.stats.isSick,
    },
    activity: {
      type: snapshot.activity.type,
      label: snapshot.activity.label ?? null,
      startedAt: snapshot.activity.startedAt,
      endsAt: snapshot.activity.endsAt,
      expPercent: snapshot.activity.expPercent,
    },
    events: {
      poopCount: snapshot.events.poopCount,
      coinDrop: snapshot.events.coinDrop,
      lastTickAt: snapshot.events.lastTickAt,
      cycleMs: snapshot.events.cycleMs || undefined,
      hungerRemainder: snapshot.events.hungerRemainder || undefined,
      hygieneRemainder: snapshot.events.hygieneRemainder || undefined,
      moodRemainder: snapshot.events.moodRemainder || undefined,
      healthRemainder: snapshot.events.healthRemainder || undefined,
    },
    inventory: {
      food: snapshot.inventory.food,
      snack: snapshot.inventory.snack,
      medicine: snapshot.inventory.medicine,
    },
    postcards: postcards.map((card) => ({
      id: card.id,
      destinationId: card.destinationId,
      title: card.title,
      note: card.note,
      collectedAt: card.collectedAt,
      durationHours: card.durationHours,
    })),
  });
}
