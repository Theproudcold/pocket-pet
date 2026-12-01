import 'dart:math' as math;

import '../protocol/models.dart';

export 'snapshot_merge.dart';

// 离线养宠纯函数状态机引擎（Dart 实现）
// 与 packages/engine/src/stateMachine.ts 保持 100% 数值一致，由 Golden Tests 交叉验证。

const int _msPerHour = 3600000;
const int _msPerDay = 86400000;

/// 按固定东八区偏移计算确定性签到日序（与 TS resolveCheckInDay 严格一致）
int resolveCheckInDay(int nowMs) {
  final shifted = nowMs + dailyCheckInTzOffsetMs;
  return shifted < 0 ? 0 : shifted ~/ _msPerDay;
}

/// 按东八区周一 00:00 切分确定性自然周序（与 TS resolveCheckInWeek 严格一致）
int resolveCheckInWeek(int nowMs) => (resolveCheckInDay(nowMs) + 3) ~/ 7;

/// 预览当前自然周的窑口手札完成进度（跨周自动清零）
({
  int week,
  int feedCount,
  int travelCount,
  int workCount,
  bool rewardClaimed,
  bool canClaim,
}) previewWeeklyJournal(PetProfile pet, int nowMs) {
  final week = resolveCheckInWeek(nowMs);
  if (pet.weeklyJournalWeek != week) {
    return (
      week: week,
      feedCount: 0,
      travelCount: 0,
      workCount: 0,
      rewardClaimed: false,
      canClaim: false,
    );
  }
  final feedCount = pet.weeklyFeedCount.clamp(0, 9999);
  final travelCount = pet.weeklyTravelCount.clamp(0, 9999);
  final workCount = pet.weeklyWorkCount.clamp(0, 9999);
  final rewardClaimed = pet.weeklyRewardClaimed;
  final canClaim = !rewardClaimed &&
      feedCount >= weeklyJournalTargetFeed &&
      travelCount >= weeklyJournalTargetTravel &&
      workCount >= weeklyJournalTargetWork;
  return (
    week: week,
    feedCount: feedCount,
    travelCount: travelCount,
    workCount: workCount,
    rewardClaimed: rewardClaimed,
    canClaim: canClaim,
  );
}

PetProfile _bumpWeeklyJournal(
  PetProfile pet,
  int nowMs, {
  int feed = 0,
  int travel = 0,
  int work = 0,
}) {
  final cur = previewWeeklyJournal(pet, nowMs);
  return pet.copyWith(
    weeklyJournalWeek: cur.week,
    weeklyFeedCount: (cur.feedCount + feed).clamp(0, 9999),
    weeklyTravelCount: (cur.travelCount + travel).clamp(0, 9999),
    weeklyWorkCount: (cur.workCount + work).clamp(0, 9999),
    weeklyRewardClaimed: cur.rewardClaimed,
  );
}

/// 推算某次签到（或今日待领）对应的下一次连签天数与奖励内容
({int nextStreak, DailyCheckInReward reward, bool canClaimToday})
    previewDailyCheckIn(PetProfile pet, int nowMs) {
  final today = resolveCheckInDay(nowMs);
  final lastDay = pet.lastCheckInDay;
  final canClaim = lastDay == null || today > lastDay;
  final nextStreak = canClaim
      ? ((lastDay != null && today == lastDay + 1) ? pet.checkInStreak + 1 : 1)
      : math.max(1, pet.checkInStreak);
  final rewardIdx = math.min(nextStreak - 1, dailyCheckInRewards.length - 1);
  return (
    nextStreak: nextStreak,
    reward: dailyCheckInRewards[rewardIdx],
    canClaimToday: canClaim,
  );
}

/// 校验指定轻成就 ID 在当前快照下是否已达成解锁条件（12 项，与 TS isAchievementUnlocked 严格一致）
bool isAchievementUnlocked(PocketPetSnapshot snapshot, String achievementId) {
  final pet = snapshot.pet;
  final traits = _readTraits(pet);
  return switch (achievementId) {
    'first_care' => traits.careCount >= 1,
    'combo_25' => pet.maxTapCombo >= 25,
    'adult_kiln' => pet.stage == PetStage.adult,
    'travel_card' => snapshot.postcards.isNotEmpty,
    'ai_partner' => traits.workCount >= 1,
    'tier_spirit' => pet.ascensionTier >= 2,
    'streak_7' => pet.checkInStreak >= 7,
    'combo_99' => pet.maxTapCombo >= 99,
    'postcard_6' =>
      snapshot.postcards.map((e) => e.destinationId).toSet().length >= 6,
    'paths_all' => pet.unlockedPaths.length >= 4,
    'work_25' => traits.workCount >= 25,
    'tier_master' => pet.ascensionTier >= 3,
    _ => false,
  };
}

// 衰减与阈值常量对外可见，供通知规划器反推未来触发时刻，禁止在别处复制魔法数
const double petHungerDecayPerHour = 5.0;
const double petHygieneDecayPerHour = 3.0;
const double _moodDecayPerHour = 2.0;
const double _healthPenaltyPerHour = 2.5;
const double petHygienePenaltyPerPoop = 1.0;

const int _minHealthFloor = 15;
const int _minMoodFloor = 10;
const int _neglectThreshold = 25;
const int _sickHealthThreshold = 40;
const int petHungryExpressionThreshold = 35;
const int _sleepyExpressionThreshold = 35;
const int _happyThreshold = 80;

const int _poopIntervalHours = 4;
const int _maxPoopCount = 3;
const int _coinDropIntervalHours = 4;
const int _coinDropPerInterval = 10;
const int _maxCoinDrop = 50;

// 窑变分化阈值（与 packages/engine/src/constants.ts 的 EVOLUTION_RULES 严格一致）
const int _inkWorkCountThreshold = 6;
const int _giltCareCountThreshold = 8;
const int _cloudIdleHoursThreshold = 24;

// 配饰与阶位红线（与 packages/protocol/types.ts 严格一致，复用 models.dart 槽位上限常量）
const int _accessoryHeadMax = accessoryHeadMax;
const int _accessoryFaceMax = accessoryFaceMax;
const int _accessoryNeckMax = accessoryNeckMax;
const int _maxEquippedAccessories = 2;
const int _evolutionSwitchMinTier = 2;
const int _ascensionTier1Level = 15;
const int _ascensionTier2Level = 20;
const int _ascensionTier3Level = 30;

// 连击里程碑额外金币（与 packages/engine/src/constants.ts 的 TAP_COMBO_MILESTONE_COINS 严格一致）
// 仅在精确命中且刷新历史最高连击时发放，避免高频连点或超 99 的常规连击无限刷钱
const Map<int, int> tapComboMilestoneCoins = {25: 5, 50: 10, 99: 20};

int _clampInt(double value, int minValue, int maxValue) {
  final rounded = value.round();
  if (rounded < minValue) return minValue;
  if (rounded > maxValue) return maxValue;
  return rounded;
}

int _clampSlotInt(int value, int maxValue) {
  if (value < 0) return 0;
  if (value > maxValue) return maxValue;
  return value;
}

/// 读取连击击数：缺省、负数或非法值视为「未携带」，保持旧语义。
/// Dart 侧 comboCount 在协议解析时已取整，与 TS 的 Math.round 行为一致。
int? _readComboCount(int? raw) {
  if (raw == null || raw < 0) return null;
  return raw;
}

/// 读取行为倾向并补齐旧存档缺省值（非负整数）
PetGrowthTraits _readTraits(PetProfile pet) {
  final raw = pet.growthTraits;
  return PetGrowthTraits(
    careCount: raw.careCount < 0 ? 0 : raw.careCount,
    workCount: raw.workCount < 0 ? 0 : raw.workCount,
    idleHours: raw.idleHours < 0 ? 0 : raw.idleHours,
  );
}

/// 方向 A 极简配饰红线：按 head → face → neck 顺序保留前 2 件非零配饰，其余归零。
/// 与 TypeScript normalizeAccessories 使用完全相同的顺序，保证跨语言结果一致。
PetAccessories normalizeAccessories(PetAccessories accessories) {
  final values = [
    _clampSlotInt(accessories.head, _accessoryHeadMax),
    _clampSlotInt(accessories.face, _accessoryFaceMax),
    _clampSlotInt(accessories.neck, _accessoryNeckMax),
  ];
  var equipped = 0;
  final kept = [0, 0, 0];
  for (var i = 0; i < values.length; i++) {
    final value = values[i];
    if (value > 0 && equipped < _maxEquippedAccessories) {
      kept[i] = value;
      equipped++;
    }
  }
  return PetAccessories(head: kept[0], face: kept[1], neck: kept[2]);
}

bool isEvolutionPath(int value) => value >= 0 && value <= 3;

/// 窑变分化纯函数：判定顺序固定为 墨窑 → 金缮 → 云团 → 素釉。
int resolveEvolutionPath(PetGrowthTraits traits) {
  if (traits.workCount >= _inkWorkCountThreshold &&
      traits.workCount >= traits.careCount) {
    return 1;
  }
  if (traits.careCount >= _giltCareCountThreshold &&
      traits.careCount > traits.workCount) {
    return 2;
  }
  if (traits.idleHours >= _cloudIdleHoursThreshold &&
      traits.careCount < _giltCareCountThreshold &&
      traits.workCount < _inkWorkCountThreshold) {
    return 3;
  }
  return 0;
}

/// 分段渐进升级曲线：从 level 升至 level + 1 所需经验（与 TS expRequiredForLevel 严格一致）
int expRequiredForLevel(int level) {
  final safeLv = math.max(1, level);
  if (safeLv < 5) return 60 + (safeLv - 1) * 10;
  if (safeLv < 10) return 110 + (safeLv - 5) * 10;
  if (safeLv < 20) return 160 + (safeLv - 10) * 15;
  if (safeLv < 30) return 320 + (safeLv - 20) * 18;
  return 500;
}

/// 根据累计经验计算等级、成长阶段、阶位与本级经验进度（与 TS resolveProgression 严格一致）
({int level, PetStage stage, int ascensionTier, int levelExp, int nextLevelExp})
    resolveProgression(int exp) {
  var remaining = math.max(0, exp);
  var level = 1;
  while (true) {
    final need = expRequiredForLevel(level);
    if (remaining < need) break;
    remaining -= need;
    level += 1;
  }

  final PetStage stage;
  if (level >= 10) {
    stage = PetStage.adult;
  } else if (level >= 5) {
    stage = PetStage.teen;
  } else if (level >= 2) {
    stage = PetStage.baby;
  } else {
    stage = PetStage.egg;
  }

  final int ascensionTier;
  if (level >= _ascensionTier3Level) {
    ascensionTier = 3;
  } else if (level >= _ascensionTier2Level) {
    ascensionTier = 2;
  } else if (level >= _ascensionTier1Level) {
    ascensionTier = 1;
  } else {
    ascensionTier = 0;
  }

  return (
    level: level,
    stage: stage,
    ascensionTier: ascensionTier,
    levelExp: remaining,
    nextLevelExp: expRequiredForLevel(level),
  );
}

/// 温润元气状态联动经验倍率（整数百分比：125 / 100 / 85 / 50，与 TS 100% 一致）
int resolveExpMultiplierPercent(PetStats stats) {
  if (stats.isSick) return 50;
  if (stats.hunger >= _happyThreshold &&
      stats.hygiene >= _happyThreshold &&
      stats.mood >= _happyThreshold) {
    return 125;
  }
  if (stats.hunger <= petHungryExpressionThreshold ||
      stats.mood <= _sleepyExpressionThreshold) {
    return 85;
  }
  return 100;
}

/// 按元气状态倍率换算实际经验（纯整数四舍五入，零浮点偏差）
int scaleExpByStats(int baseExp, PetStats stats) {
  if (baseExp <= 0) return 0;
  final pct = resolveExpMultiplierPercent(stats);
  return math.max(1, (baseExp * pct + 50) ~/ 100);
}

/// 计算跨级即时回馈（常规每级 +15 釉币/+1 窑晶，关键里程碑与传世余韵额外追加）
({int coins, int kilnShards}) computeLevelUpBonus(
  int prevLevel,
  int nextLevel,
) {
  if (nextLevel <= prevLevel) return (coins: 0, kilnShards: 0);
  var coins = 0;
  var kilnShards = 0;
  for (var lv = prevLevel + 1; lv <= nextLevel; lv++) {
    coins += levelUpBaseCoins;
    kilnShards += levelUpBaseShards;
    final milestone = levelUpMilestoneBonus[lv];
    if (milestone != null) {
      coins += milestone.coins;
      kilnShards += milestone.kilnShards;
    } else if (lv > 30) {
      coins += masterOverflowCoins;
      kilnShards += masterOverflowShards;
    }
  }
  return (coins: coins, kilnShards: kilnShards);
}

/// 读取指定日期的每日经验节律状态（跨日自动归零，供引擎与 UI 共用）
({bool firstFeedClaimed, bool firstDecisionClaimed, int tapExpEarned})
    previewDailyExpState(PetProfile pet, int nowMs) {
  final today = resolveCheckInDay(nowMs);
  if (pet.dailyExpDay != today) {
    return (
      firstFeedClaimed: false,
      firstDecisionClaimed: false,
      tapExpEarned: 0,
    );
  }
  return (
    firstFeedClaimed: pet.dailyFirstFeedClaimed,
    firstDecisionClaimed: pet.dailyFirstDecisionClaimed,
    tapExpEarned: pet.dailyTapExpEarned.clamp(0, dailyTapExpCap),
  );
}

/// 统一补齐旧存档缺省字段、钳位配饰，并在首次成年时确定窑变分支（幂等纯函数）。
PetProfile normalizeGrowth(PetProfile pet) {
  final traits = _readTraits(pet);
  final accessories = normalizeAccessories(pet.accessories);

  final unlocked = <int>[];
  final seen = <int>{};
  for (final path in pet.unlockedPaths) {
    if (isEvolutionPath(path) && seen.add(path)) {
      unlocked.add(path);
    }
  }

  var evolutionPath = isEvolutionPath(pet.evolutionPath)
      ? pet.evolutionPath
      : (unlocked.isNotEmpty ? unlocked.first : 0);
  var nextUnlocked = unlocked;

  if (unlocked.isEmpty) {
    if (pet.stage == PetStage.adult) {
      evolutionPath = resolveEvolutionPath(traits);
      nextUnlocked = [evolutionPath];
    } else {
      evolutionPath = 0;
    }
  } else if (!seen.contains(evolutionPath)) {
    nextUnlocked = [...unlocked, evolutionPath];
  }

  final claimedSet = <String>{};
  final claimedAchievements = <String>[];
  for (final id in pet.claimedAchievements) {
    if (achievementRewards.containsKey(id) && claimedSet.add(id)) {
      claimedAchievements.add(id);
    }
  }

  final ownedSet = <String>{};
  final ownedAccessories = <String>[];
  for (final key in pet.ownedAccessories) {
    if (accessoryShopCatalog.containsKey(key) && ownedSet.add(key)) {
      ownedAccessories.add(key);
    }
  }

  final validLastCheckIn =
      pet.lastCheckInDay != null && pet.lastCheckInDay! >= 0
          ? pet.lastCheckInDay
          : null;
  final validDailyExpDay =
      pet.dailyExpDay != null && pet.dailyExpDay! >= 0 ? pet.dailyExpDay : null;
  final validWeeklyWeek =
      pet.weeklyJournalWeek != null && pet.weeklyJournalWeek! >= 0
          ? pet.weeklyJournalWeek
          : null;

  final coasterSet = <String>{};
  final ownedCoasters = <String>[];
  for (final id in pet.ownedCoasters) {
    if (id != 'none' && coasterCatalog.containsKey(id) && coasterSet.add(id)) {
      ownedCoasters.add(id);
    }
  }
  final equippedCoaster =
      pet.equippedCoaster != 'none' && coasterSet.contains(pet.equippedCoaster)
          ? pet.equippedCoaster
          : 'none';

  return pet.copyWith(
    evolutionPath: evolutionPath,
    ascensionTier: _clampSlotInt(pet.ascensionTier, 3),
    growthTraits: traits,
    unlockedPaths: List<int>.unmodifiable(nextUnlocked),
    accessories: accessories,
    maxTapCombo: math.max(0, pet.maxTapCombo),
    lastCheckInDay: validLastCheckIn,
    clearLastCheckInDay: validLastCheckIn == null,
    checkInStreak: math.max(0, pet.checkInStreak),
    claimedAchievements: List<String>.unmodifiable(claimedAchievements),
    ownedAccessories: List<String>.unmodifiable(ownedAccessories),
    kilnShards: math.max(0, pet.kilnShards),
    travelStamps: math.max(0, pet.travelStamps),
    dailyExpDay: validDailyExpDay,
    clearDailyExpDay: validDailyExpDay == null,
    dailyFirstFeedClaimed: pet.dailyFirstFeedClaimed,
    dailyFirstDecisionClaimed: pet.dailyFirstDecisionClaimed,
    dailyTapExpEarned: pet.dailyTapExpEarned.clamp(0, dailyTapExpCap),
    weeklyJournalWeek: validWeeklyWeek,
    clearWeeklyJournalWeek: validWeeklyWeek == null,
    weeklyFeedCount: pet.weeklyFeedCount.clamp(0, 9999),
    weeklyTravelCount: pet.weeklyTravelCount.clamp(0, 9999),
    weeklyWorkCount: pet.weeklyWorkCount.clamp(0, 9999),
    weeklyRewardClaimed: pet.weeklyRewardClaimed,
    equippedCoaster: equippedCoaster,
    ownedCoasters: List<String>.unmodifiable(ownedCoasters),
  );
}

/// 累加单项行为倾向（保持不可变）
PetProfile _growTraits(
  PetProfile pet, {
  int care = 0,
  int work = 0,
  int idle = 0,
}) {
  final traits = _readTraits(pet);
  return pet.copyWith(
    growthTraits: PetGrowthTraits(
      careCount: traits.careCount + math.max(0, care),
      workCount: traits.workCount + math.max(0, work),
      idleHours: traits.idleHours + math.max(0, idle),
    ),
  );
}

/// 统一推导宠物表现姿态（供主屏 Rive 与背屏画布同步使用）
PetMoodExpression deriveExpression(PocketPetSnapshot snapshot) {
  if (snapshot.voice.status == 'listening') return PetMoodExpression.listening;
  if (snapshot.voice.status == 'speaking') return PetMoodExpression.speaking;
  if (snapshot.pendingDecisions.isNotEmpty) {
    return PetMoodExpression.waitingDecision;
  }
  if (snapshot.stats.isSick) return PetMoodExpression.sick;
  if (snapshot.agentBridge.connected && snapshot.agentBridge.activeCount > 0) {
    return PetMoodExpression.working;
  }
  if (snapshot.activity.type != PetActivityType.idle) {
    return PetMoodExpression.working;
  }
  if (snapshot.stats.hunger <= petHungryExpressionThreshold) {
    return PetMoodExpression.hungry;
  }
  if (snapshot.stats.mood <= _sleepyExpressionThreshold) {
    return PetMoodExpression.sleepy;
  }
  if (snapshot.stats.hunger >= _happyThreshold &&
      snapshot.stats.hygiene >= _happyThreshold &&
      snapshot.stats.mood >= _happyThreshold) {
    return PetMoodExpression.happy;
  }
  return PetMoodExpression.idle;
}

/// 生成开箱默认状态快照（LV.2 初生雏雀，本级进度 20/70，附开箱 3 枚青釉窑晶）
PocketPetSnapshot createInitialSnapshot(int nowMs, {String name = '糯米'}) {
  final base = PocketPetSnapshot(
    schemaVersion: 1,
    pet: PetProfile(
      name: name,
      species: 'origin',
      stage: PetStage.baby,
      level: 2,
      exp: 80,
      coins: 160,
      kilnShards: 3,
      travelStamps: 0,
      skinId: 'default',
      evolutionPath: 0,
      ascensionTier: 0,
      growthTraits: const PetGrowthTraits(),
      unlockedPaths: const [],
      accessories: const PetAccessories(),
    ),
    stats: const PetStats(
      hunger: 86,
      hygiene: 92,
      mood: 88,
      health: 96,
      isSick: false,
    ),
    expression: PetMoodExpression.happy,
    activity: const PetActivity(
      type: PetActivityType.idle,
      startedAt: 0,
      endsAt: 0,
    ),
    events: PetEvents(poopCount: 0, coinDrop: 0, lastTickAt: nowMs),
    inventory: const PetInventory(food: 6, snack: 4, medicine: 2),
    agentBridge: AgentBridgeStatus(
      connected: false,
      activeCount: 0,
      earnedCoinsThisSession: 0,
      updatedAt: nowMs,
    ),
    pendingDecisions: const [],
    voice: VoiceState(
      status: 'idle',
      route: 'phone_mic',
      silentSubtitleOnly: true,
      updatedAt: nowMs,
    ),
    calibration: RearScreenCalibration.mi17Pro,
  );
  return base.copyWith(expression: deriveExpression(base));
}

({int defaultHours, int coinsPerHour, int expPerHour}) _activityReward(
  PetActivityType type,
) =>
    switch (type) {
      PetActivityType.working => (
          defaultHours: 2,
          coinsPerHour: 40,
          expPerHour: 20,
        ),
      PetActivityType.studying => (
          defaultHours: 2,
          coinsPerHour: 10,
          expPerHour: 45,
        ),
      PetActivityType.traveling => (
          defaultHours: 4,
          coinsPerHour: 25,
          expPerHour: 30,
        ),
      PetActivityType.idle => (
          defaultHours: 0,
          coinsPerHour: 0,
          expPerHour: 0,
        ),
    };

PetProfile _addPetRewards(
  PetProfile pet,
  int expDelta, {
  int coinsDelta = 0,
  int kilnShardsDelta = 0,
  int travelStampsDelta = 0,
}) {
  final safeExpDelta = math.max(0, expDelta);
  final prevLevel = resolveProgression(pet.exp).level;
  final nextExp = pet.exp + safeExpDelta;
  final prog = resolveProgression(nextExp);
  final levelBonus = safeExpDelta > 0
      ? computeLevelUpBonus(prevLevel, prog.level)
      : (coins: 0, kilnShards: 0);
  return pet.copyWith(
    exp: nextExp,
    coins: pet.coins + coinsDelta + levelBonus.coins,
    kilnShards: pet.kilnShards + kilnShardsDelta + levelBonus.kilnShards,
    travelStamps: pet.travelStamps + travelStampsDelta,
    level: prog.level,
    stage: prog.stage,
    ascensionTier: prog.ascensionTier,
  );
}

/// 出游到期确定性签发明信片（分级掉落：2h 轻出游不签发明信片；4h 常规 6 地；6h 深度优先稀有 6 地）
List<TravelPostcard> issueTravelPostcard(
  List<TravelPostcard> existing,
  int endsAt,
  int durationHours,
) {
  if (durationHours < minPostcardTravelHours) {
    return List<TravelPostcard>.unmodifiable(existing);
  }
  final eligible = travelPostcardCatalog
      .where((e) => e.minHours <= durationHours)
      .toList(growable: false);
  if (eligible.isEmpty) {
    return List<TravelPostcard>.unmodifiable(existing);
  }
  final collected = existing.map((e) => e.destinationId).toSet();
  TravelPostcardTemplate? chosen;
  if (durationHours >= deepPostcardTravelHours) {
    for (final entry in eligible) {
      if (entry.minHours >= deepPostcardTravelHours &&
          !collected.contains(entry.destinationId)) {
        chosen = entry;
        break;
      }
    }
  }
  if (chosen == null) {
    for (final entry in eligible) {
      if (!collected.contains(entry.destinationId)) {
        chosen = entry;
        break;
      }
    }
  }
  chosen ??= eligible[
      ((math.max(0, endsAt) ~/ _msPerHour) + existing.length) % eligible.length];
  final card = TravelPostcard(
    id: 'pc_${endsAt}_${chosen.destinationId}',
    destinationId: chosen.destinationId,
    title: chosen.title,
    note: chosen.note,
    collectedAt: endsAt,
    durationHours: durationHours,
  );
  final next = [...existing, card];
  if (next.length > maxTravelPostcards) {
    return List<TravelPostcard>.unmodifiable(
      next.sublist(next.length - maxTravelPostcards),
    );
  }
  return List<TravelPostcard>.unmodifiable(next);
}

/// 纯函数离线时间戳状态结算
PocketPetSnapshot settleState(PocketPetSnapshot snapshot, int nowMs) {
  final deltaMs = nowMs - snapshot.events.lastTickAt;

  // 时钟回拨保护
  if (deltaMs <= 0) {
    final activeDecisions = snapshot.pendingDecisions
        .where((d) => d.expiresAt > nowMs)
        .toList(growable: false);
    // 旧存档首次结算时补齐窑变图鉴，时钟回拨同样不做任何负向衰减
    final untouched = snapshot.copyWith(
      pet: normalizeGrowth(snapshot.pet),
      pendingDecisions: activeDecisions,
    );
    return untouched.copyWith(expression: deriveExpression(untouched));
  }

  final elapsedHours = deltaMs / _msPerHour;

  // 1. 基础四维衰减
  final poopPenalty = snapshot.events.poopCount * petHygienePenaltyPerPoop;
  final nextHunger = _clampInt(
    snapshot.stats.hunger - elapsedHours * petHungerDecayPerHour,
    0,
    100,
  );
  final nextHygiene = _clampInt(
    snapshot.stats.hygiene -
        elapsedHours * (petHygieneDecayPerHour + poopPenalty),
    0,
    100,
  );
  final nextMood = _clampInt(
    snapshot.stats.mood - elapsedHours * _moodDecayPerHour,
    _minMoodFloor,
    100,
  );

  // 2. 虚弱保护（不永久死亡）
  final isNeglected =
      nextHunger <= _neglectThreshold || nextHygiene <= _neglectThreshold;
  final healthDecay = isNeglected ? elapsedHours * _healthPenaltyPerHour : 0.0;
  final nextHealth = _clampInt(
    snapshot.stats.health - healthDecay,
    _minHealthFloor,
    100,
  );
  final nextIsSick =
      snapshot.stats.isSick || nextHealth <= _sickHealthThreshold;

  // 3. 离散离线事件
  final poopSteps = elapsedHours ~/ _poopIntervalHours;
  final nextPoopCount = math.min(
    _maxPoopCount,
    snapshot.events.poopCount + poopSteps,
  );

  final coinSteps = elapsedHours ~/ _coinDropIntervalHours;
  final nextCoinDrop = math.min(
    _maxCoinDrop,
    snapshot.events.coinDrop + coinSteps * _coinDropPerInterval,
  );

  // 4. 结算到期挂机日程（享元气倍率 + 升级即时回馈；出游必得邮戳，新目的地首登双邮戳 + 青釉窑晶）
  var nextPet = snapshot.pet;
  var nextActivity = snapshot.activity;
  var nextPostcards = snapshot.postcards;
  if (snapshot.activity.type != PetActivityType.idle &&
      nowMs >= snapshot.activity.endsAt) {
    final reward = _activityReward(snapshot.activity.type);
    final durationHours = math.max(
      1,
      ((snapshot.activity.endsAt - snapshot.activity.startedAt) / _msPerHour)
          .round(),
    );
    // 伴工 / 学习日程完成计入行为倾向与每周手札；出游计入每周手札并分级签发明信片
    final isWorkActivity = snapshot.activity.type == PetActivityType.working ||
        snapshot.activity.type == PetActivityType.studying;
    final isTravelActivity = snapshot.activity.type == PetActivityType.traveling;
    final expGain = scaleExpByStats(
      durationHours * reward.expPerHour,
      snapshot.stats,
    );
    var stampsGain = 0;
    var shardsGain = 0;
    if (isTravelActivity) {
      if (durationHours < minPostcardTravelHours) {
        stampsGain = 1;
        shardsGain = 0;
      } else {
        final collectedBefore =
            snapshot.postcards.map((e) => e.destinationId).toSet();
        nextPostcards = issueTravelPostcard(
          snapshot.postcards,
          snapshot.activity.endsAt,
          durationHours,
        );
        final latestCard =
            nextPostcards.isNotEmpty ? nextPostcards.last : null;
        final isNewDestination = latestCard != null &&
            !collectedBefore.contains(latestCard.destinationId);
        TravelPostcardTemplate? tpl;
        if (latestCard != null) {
          for (final entry in travelPostcardCatalog) {
            if (entry.destinationId == latestCard.destinationId) {
              tpl = entry;
              break;
            }
          }
        }
        final isDeepRare = isNewDestination &&
            (tpl?.minHours ?? minPostcardTravelHours) >= deepPostcardTravelHours;
        stampsGain = isDeepRare ? 3 : (isNewDestination ? 2 : 1);
        shardsGain = isDeepRare ? 2 : (isNewDestination ? 1 : 0);
      }
    }
    var baseRewardPet =
        isWorkActivity ? _growTraits(snapshot.pet, work: 1) : snapshot.pet;
    if (isWorkActivity) {
      baseRewardPet = _bumpWeeklyJournal(baseRewardPet, nowMs, work: 1);
    } else if (isTravelActivity) {
      baseRewardPet = _bumpWeeklyJournal(baseRewardPet, nowMs, travel: 1);
    }
    nextPet = _addPetRewards(
      baseRewardPet,
      expGain,
      coinsDelta: durationHours * reward.coinsPerHour,
      kilnShardsDelta: shardsGain,
      travelStampsDelta: stampsGain,
    );
    nextActivity = const PetActivity(
      type: PetActivityType.idle,
      startedAt: 0,
      endsAt: 0,
    );
  }
  // 离线挂机推进按整小时累计，用于云团静眠雀的佛系挂机判定
  nextPet = normalizeGrowth(
    _growTraits(nextPet, idle: elapsedHours.floor()),
  );

  final activeDecisions = snapshot.pendingDecisions
      .where((d) => d.expiresAt > nowMs)
      .toList(growable: false);

  final next = snapshot.copyWith(
    pet: nextPet,
    activity: nextActivity,
    stats: PetStats(
      hunger: nextHunger,
      hygiene: nextHygiene,
      mood: nextMood,
      health: nextHealth,
      isSick: nextIsSick,
    ),
    events: PetEvents(
      poopCount: nextPoopCount,
      coinDrop: nextCoinDrop,
      lastTickAt: nowMs,
    ),
    pendingDecisions: activeDecisions,
    postcards: nextPostcards,
  );
  return next.copyWith(expression: deriveExpression(next));
}

/// 纯函数应用用户动作（先执行 settleState 推进游标再应用动作）
PocketPetSnapshot applyAction(
  PocketPetSnapshot snapshot,
  PetAction action,
  int nowMs,
) {
  final settled = settleState(snapshot, nowMs);
  final today = resolveCheckInDay(nowMs);
  PocketPetSnapshot next = settled;

  switch (action) {
    case FeedAction():
      if (settled.inventory.food <= 0) return settled;
      final daily = previewDailyExpState(settled.pet, nowMs);
      final baseExp = daily.firstFeedClaimed ? 8 : 16;
      final expGain = scaleExpByStats(baseExp, settled.stats);
      final rewarded = _addPetRewards(
        _bumpWeeklyJournal(_growTraits(settled.pet, care: 1), nowMs, feed: 1),
        expGain,
      ).copyWith(
        dailyExpDay: today,
        dailyFirstFeedClaimed: true,
        dailyFirstDecisionClaimed: daily.firstDecisionClaimed,
        dailyTapExpEarned: daily.tapExpEarned,
      );
      next = settled.copyWith(
        pet: rewarded,
        inventory: settled.inventory.copyWith(food: settled.inventory.food - 1),
        stats: settled.stats.copyWith(
          hunger: _clampInt(settled.stats.hunger + 30.0, 0, 100),
          mood: _clampInt(settled.stats.mood + 5.0, 0, 100),
        ),
      );
    case SnackAction():
      if (settled.inventory.snack <= 0) return settled;
      final expGain = scaleExpByStats(5, settled.stats);
      next = settled.copyWith(
        pet: _addPetRewards(
          _bumpWeeklyJournal(_growTraits(settled.pet, care: 1), nowMs, feed: 1),
          expGain,
        ),
        inventory: settled.inventory.copyWith(snack: settled.inventory.snack - 1),
        stats: settled.stats.copyWith(
          hunger: _clampInt(settled.stats.hunger + 12.0, 0, 100),
          mood: _clampInt(settled.stats.mood + 15.0, 0, 100),
        ),
      );
    case CleanAction():
      // 防刷经验门禁：仅在有便便或清洁度 ≤ 85 时发放清洁经验；洁净态清洁仅作轻抚互动
      final deservesExp = settled.events.poopCount > 0 ||
          settled.stats.hygiene <= cleanExpHygieneThreshold;
      final expGain = deservesExp ? scaleExpByStats(6, settled.stats) : 0;
      next = settled.copyWith(
        pet: _addPetRewards(_growTraits(settled.pet, care: 1), expGain),
        stats: settled.stats.copyWith(
          hygiene: _clampInt(settled.stats.hygiene + 35.0, 0, 100),
          mood: _clampInt(settled.stats.mood + 8.0, 0, 100),
        ),
        events: settled.events.copyWith(poopCount: 0),
      );
    case MedicineAction():
      if (settled.inventory.medicine <= 0) return settled;
      final nextHealth = _clampInt(settled.stats.health + 40.0, 0, 100);
      final expGain = scaleExpByStats(4, settled.stats);
      next = settled.copyWith(
        pet: _addPetRewards(_growTraits(settled.pet, care: 1), expGain),
        inventory: settled.inventory.copyWith(
          medicine: settled.inventory.medicine - 1,
        ),
        stats: settled.stats.copyWith(
          health: nextHealth,
          isSick: nextHealth <= _sickHealthThreshold,
        ),
      );
    case PetTapAction():
      final daily = previewDailyExpState(settled.pet, nowMs);
      final rawExp = scaleExpByStats(3, settled.stats);
      final remainingCap = math.max(0, dailyTapExpCap - daily.tapExpEarned);
      final grantedExp = math.min(rawExp, remainingCap);
      var nextPet = _addPetRewards(
        _growTraits(settled.pet, care: 1),
        grantedExp,
      ).copyWith(
        dailyExpDay: today,
        dailyFirstFeedClaimed: daily.firstFeedClaimed,
        dailyFirstDecisionClaimed: daily.firstDecisionClaimed,
        dailyTapExpEarned: daily.tapExpEarned + grantedExp,
      );
      // 携带连击击数且刷新历史最高连击时，按里程碑常量表额外奖励金币（幂等防刷）
      final comboCount = _readComboCount(action.comboCount);
      if (comboCount != null && comboCount > settled.pet.maxTapCombo) {
        final bonusCoins = tapComboMilestoneCoins[comboCount] ?? 0;
        nextPet = nextPet.copyWith(
          maxTapCombo: comboCount,
          coins: nextPet.coins + bonusCoins,
        );
      }
      next = settled.copyWith(
        pet: nextPet,
        stats: settled.stats.copyWith(
          mood: _clampInt(settled.stats.mood + 6.0, 0, 100),
        ),
      );
    case CollectCoinsAction():
      if (settled.events.coinDrop <= 0) return settled;
      next = settled.copyWith(
        pet: settled.pet.copyWith(
          coins: settled.pet.coins + settled.events.coinDrop,
        ),
        events: settled.events.copyWith(coinDrop: 0),
      );
    case StartActivityAction():
      final reward = _activityReward(action.activityType);
      final hours = math.max(1, action.durationHours ?? reward.defaultHours);
      next = settled.copyWith(
        activity: PetActivity(
          type: action.activityType,
          label: action.label,
          startedAt: nowMs,
          endsAt: nowMs + hours * _msPerHour,
        ),
      );
    case CancelActivityAction():
      next = settled.copyWith(
        activity: const PetActivity(
          type: PetActivityType.idle,
          startedAt: 0,
          endsAt: 0,
        ),
      );
    case EquipAccessoriesAction():
      final current = settled.pet.accessories;
      // 未提供的槽位保持原样；显式传 0 表示卸下
      next = settled.copyWith(
        pet: settled.pet.copyWith(
          accessories: normalizeAccessories(
            PetAccessories(
              head: action.head ?? current.head,
              face: action.face ?? current.face,
              neck: action.neck ?? current.neck,
            ),
          ),
        ),
      );
    case SwitchEvolutionPathAction():
      final isFreeTier = settled.pet.ascensionTier >= _evolutionSwitchMinTier;
      final canEarlyPay = !isFreeTier &&
          action.payWithShards &&
          settled.pet.stage == PetStage.adult &&
          action.path != settled.pet.evolutionPath &&
          settled.pet.kilnShards >= earlyEvolutionSwitchShards;
      if (!isEvolutionPath(action.path) || (!isFreeTier && !canEarlyPay)) {
        next = settled;
      } else {
        final unlocked = settled.pet.unlockedPaths;
        next = settled.copyWith(
          pet: settled.pet.copyWith(
            evolutionPath: action.path,
            unlockedPaths: unlocked.contains(action.path)
                ? unlocked
                : [...unlocked, action.path],
            kilnShards: settled.pet.kilnShards -
                (canEarlyPay ? earlyEvolutionSwitchShards : 0),
          ),
        );
      }
    case ResolveDecisionAction():
      final targetId = action.resolution.decisionId;
      PendingDecision? targetDecision;
      for (final d in settled.pendingDecisions) {
        if (d.decisionId == targetId) {
          targetDecision = d;
          break;
        }
      }
      if (targetDecision == null) return settled;
      final remaining = settled.pendingDecisions
          .where((d) => d.decisionId != targetId)
          .toList(growable: false);
      final isDeferred = action.resolution.outcome == 'deferred';
      final daily = previewDailyExpState(settled.pet, nowMs);
      final baseExp =
          isDeferred ? 0 : (daily.firstDecisionClaimed ? 15 : 30);
      final rewardExp = scaleExpByStats(baseExp, settled.stats);
      final isHighRisk = targetDecision.riskLevel == DecisionRiskLevel.high ||
          targetDecision.riskLevel == DecisionRiskLevel.critical;
      final rewardShards = !isDeferred && isHighRisk ? 1 : 0;
      // 非延后的拍板计入伴工倾向与每周窑口手札，支撑守夜枭雀分化与周常沉淀
      final rewardedBasePet = isDeferred
          ? settled.pet
          : _bumpWeeklyJournal(_growTraits(settled.pet, work: 1), nowMs, work: 1);
      final rewardedPet = _addPetRewards(
        rewardedBasePet,
        rewardExp,
        coinsDelta: isDeferred ? 0 : 20,
        kilnShardsDelta: rewardShards,
      );
      next = settled.copyWith(
        pet: isDeferred
            ? rewardedPet
            : rewardedPet.copyWith(
                dailyExpDay: today,
                dailyFirstFeedClaimed: daily.firstFeedClaimed,
                dailyFirstDecisionClaimed: true,
                dailyTapExpEarned: daily.tapExpEarned,
              ),
        stats: settled.stats.copyWith(
          mood: _clampInt(
            settled.stats.mood + (isDeferred ? 0.0 : 6.0),
            0,
            100,
          ),
        ),
        pendingDecisions: remaining,
      );
    case ClaimDailyCheckInAction():
      final lastDay = settled.pet.lastCheckInDay;
      // 同一天重复领取或时钟回拨：幂等返回不发奖
      if (lastDay != null && today <= lastDay) {
        next = settled;
      } else {
        final nextStreak =
            lastDay != null && today == lastDay + 1
                ? settled.pet.checkInStreak + 1
                : 1;
        final rewardIdx = math.min(
          nextStreak - 1,
          dailyCheckInRewards.length - 1,
        );
        final reward = dailyCheckInRewards[rewardIdx];
        final expGain = scaleExpByStats(reward.exp, settled.stats);
        final rewardedPet = _addPetRewards(
          _growTraits(settled.pet, care: 1),
          expGain,
          coinsDelta: reward.coins,
          kilnShardsDelta: reward.kilnShards,
        ).copyWith(
          lastCheckInDay: today,
          checkInStreak: nextStreak,
        );
        next = settled.copyWith(
          pet: rewardedPet,
          stats: settled.stats.copyWith(
            mood: _clampInt(settled.stats.mood + 5.0, 0, 100),
          ),
          inventory: reward.snack > 0
              ? settled.inventory.copyWith(
                  snack: settled.inventory.snack + reward.snack,
                )
              : settled.inventory,
        );
      }
    case ClaimAchievementRewardAction():
      final id = action.achievementId;
      final bundle = achievementRewardBundles[id];
      final claimed = settled.pet.claimedAchievements;
      if (bundle == null ||
          claimed.contains(id) ||
          !isAchievementUnlocked(settled, id)) {
        next = settled;
      } else {
        next = settled.copyWith(
          pet: settled.pet.copyWith(
            coins: settled.pet.coins + bundle.coins,
            kilnShards: settled.pet.kilnShards + bundle.kilnShards,
            travelStamps: settled.pet.travelStamps + bundle.travelStamps,
            claimedAchievements: List<String>.unmodifiable([...claimed, id]),
          ),
        );
      }
    case BuyAccessoryAction():
      final key = '${action.slot}:${action.value}';
      final rule = accessoryShopCatalog[key];
      final owned = settled.pet.ownedAccessories;
      if (rule == null ||
          settled.pet.ascensionTier >= rule.requiredTier ||
          owned.contains(key)) {
        next = settled;
      } else if (action.currency == 'kiln_shards') {
        if (rule.shardPrice <= 0 || settled.pet.kilnShards < rule.shardPrice) {
          next = settled;
        } else {
          next = settled.copyWith(
            pet: settled.pet.copyWith(
              kilnShards: settled.pet.kilnShards - rule.shardPrice,
              ownedAccessories: List<String>.unmodifiable([...owned, key]),
            ),
          );
        }
      } else {
        if (rule.price <= 0 || settled.pet.coins < rule.price) {
          next = settled;
        } else {
          next = settled.copyWith(
            pet: settled.pet.copyWith(
              coins: settled.pet.coins - rule.price,
              ownedAccessories: List<String>.unmodifiable([...owned, key]),
            ),
          );
        }
      }
    case RedeemStampItemAction():
      final rule = stampShopCatalog[action.itemId];
      if (rule == null || settled.pet.travelStamps < rule.costStamps) {
        next = settled;
      } else {
        final expGain = scaleExpByStats(rule.exp, settled.stats);
        final rewardedPet = _addPetRewards(
          settled.pet,
          expGain,
          coinsDelta: rule.coins,
          kilnShardsDelta: rule.kilnShards,
          travelStampsDelta: -rule.costStamps,
        );
        next = settled.copyWith(
          pet: rewardedPet,
          inventory: settled.inventory.copyWith(
            food: settled.inventory.food + rule.food,
            snack: settled.inventory.snack + rule.snack,
            medicine: settled.inventory.medicine + rule.medicine,
          ),
        );
      }
    case UseKilnTeaAction():
      if (settled.pet.kilnShards < kilnTeaCostShards) {
        next = settled;
      } else {
        final expGain = scaleExpByStats(kilnTeaBaseExp, settled.stats);
        final rewardedPet = _addPetRewards(
          settled.pet,
          expGain,
          kilnShardsDelta: -kilnTeaCostShards,
        );
        next = settled.copyWith(
          pet: rewardedPet,
          stats: settled.stats.copyWith(
            mood: _clampInt(
              (settled.stats.mood + kilnTeaMoodBonus).toDouble(),
              0,
              100,
            ),
          ),
        );
      }
    case ClaimWeeklyJournalAction():
      final journal = previewWeeklyJournal(settled.pet, nowMs);
      if (!journal.canClaim) {
        next = settled;
      } else {
        final expGain = scaleExpByStats(
          weeklyJournalRewardBaseExp,
          settled.stats,
        );
        final rewardedPet = _addPetRewards(
          settled.pet,
          expGain,
          coinsDelta: weeklyJournalRewardCoins,
          kilnShardsDelta: weeklyJournalRewardShards,
          travelStampsDelta: weeklyJournalRewardStamps,
        ).copyWith(
          weeklyJournalWeek: journal.week,
          weeklyFeedCount: journal.feedCount,
          weeklyTravelCount: journal.travelCount,
          weeklyWorkCount: journal.workCount,
          weeklyRewardClaimed: true,
        );
        next = settled.copyWith(pet: rewardedPet);
      }
    case BuyCoasterAction():
      final rule = coasterCatalog[action.coasterId];
      final owned = settled.pet.ownedCoasters;
      if (rule == null || rule.id == 'none' || owned.contains(rule.id)) {
        next = settled;
      } else if (action.currency == coasterCurrencyKilnShards) {
        if (rule.priceShards <= 0 || settled.pet.kilnShards < rule.priceShards) {
          next = settled;
        } else {
          next = settled.copyWith(
            pet: settled.pet.copyWith(
              kilnShards: settled.pet.kilnShards - rule.priceShards,
              ownedCoasters: List<String>.unmodifiable([...owned, rule.id]),
              equippedCoaster: rule.id,
            ),
          );
        }
      } else if (action.currency == coasterCurrencyTravelStamps) {
        if (rule.priceStamps <= 0 ||
            settled.pet.travelStamps < rule.priceStamps) {
          next = settled;
        } else {
          next = settled.copyWith(
            pet: settled.pet.copyWith(
              travelStamps: settled.pet.travelStamps - rule.priceStamps,
              ownedCoasters: List<String>.unmodifiable([...owned, rule.id]),
              equippedCoaster: rule.id,
            ),
          );
        }
      } else {
        if (rule.priceCoins <= 0 || settled.pet.coins < rule.priceCoins) {
          next = settled;
        } else {
          next = settled.copyWith(
            pet: settled.pet.copyWith(
              coins: settled.pet.coins - rule.priceCoins,
              ownedCoasters: List<String>.unmodifiable([...owned, rule.id]),
              equippedCoaster: rule.id,
            ),
          );
        }
      }
    case EquipCoasterAction():
      final id = action.coasterId;
      final owned = settled.pet.ownedCoasters;
      if (!coasterCatalog.containsKey(id) ||
          (id != 'none' && !owned.contains(id))) {
        next = settled;
      } else {
        next = settled.copyWith(
          pet: settled.pet.copyWith(equippedCoaster: id),
        );
      }
  }

  // 统一收口：补齐缺省字段、钳位配饰，并在跨入成年时结算窑变分支
  final normalized = next.copyWith(pet: normalizeGrowth(next.pet));
  return normalized.copyWith(expression: deriveExpression(normalized));
}

/// 纯函数商店补给采买结算（严格先执行 settleState 推进时间戳游标，再原子扣币入库）
///
/// 若当前金币不足以支付总价，仅返回已结算的新快照并将 [purchased] 置为 false，不产生负金币。
({PocketPetSnapshot snapshot, bool purchased, int totalCost}) purchaseShopItem(
  PocketPetSnapshot snapshot, {
  required int unitPrice,
  required int quantity,
  required PetInventory Function(PetInventory inv, int qty) applyInventory,
  required int nowMs,
}) {
  final settled = settleState(snapshot, nowMs);
  final safeQty = quantity < 1 ? 1 : quantity;
  final totalCost = math.max(0, unitPrice) * safeQty;
  if (settled.pet.coins < totalCost) {
    return (snapshot: settled, purchased: false, totalCost: totalCost);
  }
  final next = settled.copyWith(
    pet: settled.pet.copyWith(coins: settled.pet.coins - totalCost),
    inventory: applyInventory(settled.inventory, safeQty),
  );
  return (
    snapshot: next.copyWith(expression: deriveExpression(next)),
    purchased: true,
    totalCost: totalCost,
  );
}
