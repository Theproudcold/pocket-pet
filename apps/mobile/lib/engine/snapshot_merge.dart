import 'dart:convert';
import 'dart:math' as math;

import '../protocol/models.dart';
import 'pet_engine.dart';

int _readOptionalNonNegativeDay(int? value) {
  if (value == null || value < 0) return -1;
  return value;
}

/// 合并两份不可变旅途明信片集合：按 id 去重（primary 优先），按收集时间与 id 升序截断保留最新 24 张
List<TravelPostcard> _mergePostcards(
  List<TravelPostcard> primary,
  List<TravelPostcard> secondary,
) {
  final byId = <String, TravelPostcard>{};
  for (final card in primary) {
    if (card.id.isNotEmpty && !byId.containsKey(card.id)) {
      byId[card.id] = card;
    }
  }
  for (final card in secondary) {
    if (card.id.isNotEmpty && !byId.containsKey(card.id)) {
      byId[card.id] = card;
    }
  }
  final sorted = byId.values.toList()
    ..sort((a, b) {
      if (a.collectedAt != b.collectedAt) {
        return a.collectedAt.compareTo(b.collectedAt);
      }
      return a.id.compareTo(b.id);
    });
  final sliced = sorted.length > maxTravelPostcards
      ? sorted.sublist(sorted.length - maxTravelPostcards)
      : sorted;
  return List<TravelPostcard>.unmodifiable(sliced);
}

/// 跨端快照语义安全合并纯函数（与 packages/engine/src/snapshotMerge.ts 严格一致）：
/// - 以 lastTickAt 严格更新的一方作为主时间线（primary），保留实时四维、货币、背包与日程；
/// - 对不可逆收藏（明信片、轻成就、已购配饰、已购茶托、已解锁窑变路径）做有序并集；
/// - 对单调成长项（等级/经验词典序、最高连击、行为倾向、签到与周期计数）做防回退合并；
/// - 严格保留 base 端的本机设备态（calibration、agentBridge、pendingDecisions、voice）。
PocketPetSnapshot mergeRemoteSnapshot(
  PocketPetSnapshot base,
  PocketPetSnapshot incoming,
) {
  final incomingIsNewer = incoming.events.lastTickAt > base.events.lastTickAt;
  final primary = incomingIsNewer ? incoming : base;
  final secondary = incomingIsNewer ? base : incoming;

  final pPet = primary.pet;
  final sPet = secondary.pet;

  final useSecondaryProg = sPet.level > pPet.level ||
      (sPet.level == pPet.level && sPet.exp > pPet.exp);
  final progPet = useSecondaryProg ? sPet : pPet;
  final evolutionPath = useSecondaryProg &&
          pPet.stage != PetStage.adult &&
          sPet.stage == PetStage.adult
      ? sPet.evolutionPath
      : pPet.evolutionPath;

  final growthTraits = PetGrowthTraits(
    careCount: math.max(
      0,
      math.max(pPet.growthTraits.careCount, sPet.growthTraits.careCount),
    ),
    workCount: math.max(
      0,
      math.max(pPet.growthTraits.workCount, sPet.growthTraits.workCount),
    ),
    idleHours: math.max(
      0,
      math.max(pPet.growthTraits.idleHours, sPet.growthTraits.idleHours),
    ),
  );

  // 每日签到：以较新日序为准，同日取较高连签天数
  final pCheckDay = _readOptionalNonNegativeDay(pPet.lastCheckInDay);
  final sCheckDay = _readOptionalNonNegativeDay(sPet.lastCheckInDay);
  final int? lastCheckInDay;
  final int checkInStreak;
  if (sCheckDay > pCheckDay) {
    lastCheckInDay = sCheckDay;
    checkInStreak = math.max(0, sPet.checkInStreak);
  } else if (pCheckDay > sCheckDay) {
    lastCheckInDay = pCheckDay;
    checkInStreak = math.max(0, pPet.checkInStreak);
  } else if (pCheckDay >= 0) {
    lastCheckInDay = pCheckDay;
    checkInStreak = math.max(
      0,
      math.max(pPet.checkInStreak, sPet.checkInStreak),
    );
  } else {
    lastCheckInDay = null;
    checkInStreak = math.max(
      0,
      math.max(pPet.checkInStreak, sPet.checkInStreak),
    );
  }

  // 每日经验节律：以较新东八区日序为准，同日取并集与较大连点上限
  final pExpDay = _readOptionalNonNegativeDay(pPet.dailyExpDay);
  final sExpDay = _readOptionalNonNegativeDay(sPet.dailyExpDay);
  final int? dailyExpDay;
  var dailyFirstFeedClaimed = false;
  var dailyFirstDecisionClaimed = false;
  var dailyTapExpEarned = 0;
  if (sExpDay > pExpDay) {
    dailyExpDay = sExpDay;
    dailyFirstFeedClaimed = sPet.dailyFirstFeedClaimed;
    dailyFirstDecisionClaimed = sPet.dailyFirstDecisionClaimed;
    dailyTapExpEarned = sPet.dailyTapExpEarned.clamp(0, dailyTapExpCap);
  } else if (pExpDay > sExpDay) {
    dailyExpDay = pExpDay;
    dailyFirstFeedClaimed = pPet.dailyFirstFeedClaimed;
    dailyFirstDecisionClaimed = pPet.dailyFirstDecisionClaimed;
    dailyTapExpEarned = pPet.dailyTapExpEarned.clamp(0, dailyTapExpCap);
  } else if (pExpDay >= 0) {
    dailyExpDay = pExpDay;
    dailyFirstFeedClaimed =
        pPet.dailyFirstFeedClaimed || sPet.dailyFirstFeedClaimed;
    dailyFirstDecisionClaimed =
        pPet.dailyFirstDecisionClaimed || sPet.dailyFirstDecisionClaimed;
    dailyTapExpEarned = math.max(
      pPet.dailyTapExpEarned.clamp(0, dailyTapExpCap),
      sPet.dailyTapExpEarned.clamp(0, dailyTapExpCap),
    );
  } else {
    dailyExpDay = null;
  }

  // 每周窑口手札：以较新周序为准，同周取各项目标较高进度与防重复领奖
  final pWeek = _readOptionalNonNegativeDay(pPet.weeklyJournalWeek);
  final sWeek = _readOptionalNonNegativeDay(sPet.weeklyJournalWeek);
  final int? weeklyJournalWeek;
  var weeklyFeedCount = 0;
  var weeklyTravelCount = 0;
  var weeklyWorkCount = 0;
  var weeklyRewardClaimed = false;
  if (sWeek > pWeek) {
    weeklyJournalWeek = sWeek;
    weeklyFeedCount = sPet.weeklyFeedCount.clamp(0, 9999);
    weeklyTravelCount = sPet.weeklyTravelCount.clamp(0, 9999);
    weeklyWorkCount = sPet.weeklyWorkCount.clamp(0, 9999);
    weeklyRewardClaimed = sPet.weeklyRewardClaimed;
  } else if (pWeek > sWeek) {
    weeklyJournalWeek = pWeek;
    weeklyFeedCount = pPet.weeklyFeedCount.clamp(0, 9999);
    weeklyTravelCount = pPet.weeklyTravelCount.clamp(0, 9999);
    weeklyWorkCount = pPet.weeklyWorkCount.clamp(0, 9999);
    weeklyRewardClaimed = pPet.weeklyRewardClaimed;
  } else if (pWeek >= 0) {
    weeklyJournalWeek = pWeek;
    weeklyFeedCount = math.max(
      pPet.weeklyFeedCount.clamp(0, 9999),
      sPet.weeklyFeedCount.clamp(0, 9999),
    );
    weeklyTravelCount = math.max(
      pPet.weeklyTravelCount.clamp(0, 9999),
      sPet.weeklyTravelCount.clamp(0, 9999),
    );
    weeklyWorkCount = math.max(
      pPet.weeklyWorkCount.clamp(0, 9999),
      sPet.weeklyWorkCount.clamp(0, 9999),
    );
    weeklyRewardClaimed =
        pPet.weeklyRewardClaimed || sPet.weeklyRewardClaimed;
  } else {
    weeklyJournalWeek = null;
  }

  final rawMergedPet = PetProfile(
    name: pPet.name,
    species: pPet.species,
    stage: progPet.stage,
    level: progPet.level,
    exp: progPet.exp,
    coins: pPet.coins,
    skinId: pPet.skinId,
    evolutionPath: evolutionPath,
    ascensionTier: progPet.ascensionTier,
    growthTraits: growthTraits,
    unlockedPaths: [...pPet.unlockedPaths, ...sPet.unlockedPaths],
    accessories: PetAccessories(
      head: pPet.accessories.head,
      face: pPet.accessories.face,
      neck: pPet.accessories.neck,
    ),
    maxTapCombo: math.max(0, math.max(pPet.maxTapCombo, sPet.maxTapCombo)),
    lastCheckInDay: lastCheckInDay,
    checkInStreak: checkInStreak,
    claimedAchievements: [
      ...pPet.claimedAchievements,
      ...sPet.claimedAchievements,
    ],
    ownedAccessories: [
      ...pPet.ownedAccessories,
      ...sPet.ownedAccessories,
    ],
    kilnShards: math.max(0, pPet.kilnShards),
    travelStamps: math.max(0, pPet.travelStamps),
    dailyExpDay: dailyExpDay,
    dailyFirstFeedClaimed: dailyFirstFeedClaimed,
    dailyFirstDecisionClaimed: dailyFirstDecisionClaimed,
    dailyTapExpEarned: dailyTapExpEarned,
    weeklyJournalWeek: weeklyJournalWeek,
    weeklyFeedCount: weeklyFeedCount,
    weeklyTravelCount: weeklyTravelCount,
    weeklyWorkCount: weeklyWorkCount,
    weeklyRewardClaimed: weeklyRewardClaimed,
    equippedCoaster: pPet.equippedCoaster,
    ownedCoasters: [...pPet.ownedCoasters, ...sPet.ownedCoasters],
  );

  final merged = PocketPetSnapshot(
    schemaVersion: 1,
    pet: normalizeGrowth(rawMergedPet),
    stats: PetStats(
      hunger: primary.stats.hunger,
      hygiene: primary.stats.hygiene,
      mood: primary.stats.mood,
      health: primary.stats.health,
      isSick: primary.stats.isSick,
    ),
    expression: primary.expression,
    activity: PetActivity(
      type: primary.activity.type,
      label: primary.activity.label,
      startedAt: primary.activity.startedAt,
      endsAt: primary.activity.endsAt,
    ),
    events: PetEvents(
      poopCount: primary.events.poopCount,
      coinDrop: primary.events.coinDrop,
      lastTickAt: primary.events.lastTickAt,
    ),
    inventory: PetInventory(
      food: primary.inventory.food,
      snack: primary.inventory.snack,
      medicine: primary.inventory.medicine,
    ),
    agentBridge: base.agentBridge,
    pendingDecisions: List<PendingDecision>.unmodifiable(base.pendingDecisions),
    voice: base.voice,
    calibration: base.calibration,
    postcards: _mergePostcards(primary.postcards, secondary.postcards),
  );

  return merged.copyWith(expression: deriveExpression(merged));
}

/// 生成跨端宠物存档语义指纹（剥离设备本地的 calibration/agentBridge/pendingDecisions/voice），
/// 用于判断两份快照在宠物进度、四维、背包与收藏上是否完全一致，防止同步乒乓回环。
String canonicalPetSyncKey(PocketPetSnapshot snapshot) {
  final pet = normalizeGrowth(snapshot.pet);
  final postcards = _mergePostcards(snapshot.postcards, const []);
  return jsonEncode({
    'pet': {
      'name': pet.name,
      'species': pet.species,
      'stage': pet.stage.wireValue,
      'level': pet.level,
      'exp': pet.exp,
      'coins': pet.coins,
      'skinId': pet.skinId,
      'evolutionPath': pet.evolutionPath,
      'ascensionTier': pet.ascensionTier,
      'growthTraits': {
        'careCount': pet.growthTraits.careCount,
        'workCount': pet.growthTraits.workCount,
        'idleHours': pet.growthTraits.idleHours,
      },
      'unlockedPaths': pet.unlockedPaths,
      'accessories': {
        'head': pet.accessories.head,
        'face': pet.accessories.face,
        'neck': pet.accessories.neck,
      },
      'maxTapCombo': pet.maxTapCombo,
      'lastCheckInDay': pet.lastCheckInDay,
      'checkInStreak': pet.checkInStreak,
      'claimedAchievements': pet.claimedAchievements,
      'ownedAccessories': pet.ownedAccessories,
      'kilnShards': pet.kilnShards,
      'travelStamps': pet.travelStamps,
      'dailyExpDay': pet.dailyExpDay,
      'dailyFirstFeedClaimed': pet.dailyFirstFeedClaimed,
      'dailyFirstDecisionClaimed': pet.dailyFirstDecisionClaimed,
      'dailyTapExpEarned': pet.dailyTapExpEarned,
      'weeklyJournalWeek': pet.weeklyJournalWeek,
      'weeklyFeedCount': pet.weeklyFeedCount,
      'weeklyTravelCount': pet.weeklyTravelCount,
      'weeklyWorkCount': pet.weeklyWorkCount,
      'weeklyRewardClaimed': pet.weeklyRewardClaimed,
      'equippedCoaster': pet.equippedCoaster,
      'ownedCoasters': pet.ownedCoasters,
    },
    'stats': {
      'hunger': snapshot.stats.hunger,
      'hygiene': snapshot.stats.hygiene,
      'mood': snapshot.stats.mood,
      'health': snapshot.stats.health,
      'isSick': snapshot.stats.isSick,
    },
    'activity': {
      'type': snapshot.activity.type.wireValue,
      'label': snapshot.activity.label,
      'startedAt': snapshot.activity.startedAt,
      'endsAt': snapshot.activity.endsAt,
    },
    'events': {
      'poopCount': snapshot.events.poopCount,
      'coinDrop': snapshot.events.coinDrop,
      'lastTickAt': snapshot.events.lastTickAt,
    },
    'inventory': {
      'food': snapshot.inventory.food,
      'snack': snapshot.inventory.snack,
      'medicine': snapshot.inventory.medicine,
    },
    'postcards': postcards
        .map(
          (card) => {
            'id': card.id,
            'destinationId': card.destinationId,
            'title': card.title,
            'note': card.note,
            'collectedAt': card.collectedAt,
            'durationHours': card.durationHours,
          },
        )
        .toList(growable: false),
  });
}
