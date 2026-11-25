import 'dart:math' as math;

import '../protocol/models.dart';

// 离线养宠纯函数状态机引擎（Dart 实现）
// 与 packages/engine/src/stateMachine.ts 保持 100% 数值一致，由 Golden Tests 交叉验证。

const int _msPerHour = 3600000;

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

const int _expPerLevel = 100;

// 窑变分化阈值（与 packages/engine/src/constants.ts 的 EVOLUTION_RULES 严格一致）
const int _inkWorkCountThreshold = 6;
const int _giltCareCountThreshold = 8;
const int _cloudIdleHoursThreshold = 24;

// 配饰与阶位红线（与 packages/protocol/types.ts 严格一致）
const int _accessoryHeadMax = 2;
const int _accessoryFaceMax = 1;
const int _accessoryNeckMax = 3;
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

/// 根据累计经验计算等级、成长阶段与阶位
({int level, PetStage stage, int ascensionTier}) resolveProgression(int exp) {
  final safeExp = math.max(0, exp);
  final level = (safeExp ~/ _expPerLevel) + 1;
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

  return (level: level, stage: stage, ascensionTier: ascensionTier);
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

  return pet.copyWith(
    evolutionPath: evolutionPath,
    ascensionTier: _clampSlotInt(pet.ascensionTier, 3),
    growthTraits: traits,
    unlockedPaths: List<int>.unmodifiable(nextUnlocked),
    accessories: accessories,
    maxTapCombo: math.max(0, pet.maxTapCombo),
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

/// 生成开箱默认状态快照
PocketPetSnapshot createInitialSnapshot(int nowMs, {String name = '糯米'}) {
  final base = PocketPetSnapshot(
    schemaVersion: 1,
    pet: PetProfile(
      name: name,
      species: 'origin',
      stage: PetStage.baby,
      level: 2,
      exp: 120,
      coins: 160,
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

PetProfile _addPetRewards(PetProfile pet, int expDelta, {int coinsDelta = 0}) {
  final nextExp = pet.exp + expDelta;
  final prog = resolveProgression(nextExp);
  return pet.copyWith(
    exp: nextExp,
    coins: pet.coins + coinsDelta,
    level: prog.level,
    stage: prog.stage,
    ascensionTier: prog.ascensionTier,
  );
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

  // 4. 结算到期挂机日程
  var nextPet = snapshot.pet;
  var nextActivity = snapshot.activity;
  if (snapshot.activity.type != PetActivityType.idle &&
      nowMs >= snapshot.activity.endsAt) {
    final reward = _activityReward(snapshot.activity.type);
    final durationHours = math.max(
      1,
      ((snapshot.activity.endsAt - snapshot.activity.startedAt) / _msPerHour)
          .round(),
    );
    // 伴工 / 学习日程完成计入行为倾向，用于成年窑变分化
    final isWorkActivity = snapshot.activity.type == PetActivityType.working ||
        snapshot.activity.type == PetActivityType.studying;
    nextPet = _addPetRewards(
      isWorkActivity ? _growTraits(snapshot.pet, work: 1) : snapshot.pet,
      durationHours * reward.expPerHour,
      coinsDelta: durationHours * reward.coinsPerHour,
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
  PocketPetSnapshot next = settled;

  switch (action) {
    case FeedAction():
      if (settled.inventory.food <= 0) return settled;
      next = settled.copyWith(
        pet: _addPetRewards(_growTraits(settled.pet, care: 1), 8),
        inventory: settled.inventory.copyWith(food: settled.inventory.food - 1),
        stats: settled.stats.copyWith(
          hunger: _clampInt(settled.stats.hunger + 30.0, 0, 100),
          mood: _clampInt(settled.stats.mood + 5.0, 0, 100),
        ),
      );
    case SnackAction():
      if (settled.inventory.snack <= 0) return settled;
      next = settled.copyWith(
        pet: _addPetRewards(_growTraits(settled.pet, care: 1), 5),
        inventory: settled.inventory.copyWith(snack: settled.inventory.snack - 1),
        stats: settled.stats.copyWith(
          hunger: _clampInt(settled.stats.hunger + 12.0, 0, 100),
          mood: _clampInt(settled.stats.mood + 15.0, 0, 100),
        ),
      );
    case CleanAction():
      next = settled.copyWith(
        pet: _addPetRewards(_growTraits(settled.pet, care: 1), 6),
        stats: settled.stats.copyWith(
          hygiene: _clampInt(settled.stats.hygiene + 35.0, 0, 100),
          mood: _clampInt(settled.stats.mood + 8.0, 0, 100),
        ),
        events: settled.events.copyWith(poopCount: 0),
      );
    case MedicineAction():
      if (settled.inventory.medicine <= 0) return settled;
      final nextHealth = _clampInt(settled.stats.health + 40.0, 0, 100);
      next = settled.copyWith(
        pet: _addPetRewards(_growTraits(settled.pet, care: 1), 4),
        inventory: settled.inventory.copyWith(
          medicine: settled.inventory.medicine - 1,
        ),
        stats: settled.stats.copyWith(
          health: nextHealth,
          isSick: nextHealth <= _sickHealthThreshold,
        ),
      );
    case PetTapAction():
      var nextPet = _addPetRewards(_growTraits(settled.pet, care: 1), 3);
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
      // 仅 LV.20 器灵及以上可窑变重塑；非法路径静默拒绝，保持两端一致
      if (settled.pet.ascensionTier < _evolutionSwitchMinTier ||
          !isEvolutionPath(action.path)) {
        next = settled;
      } else {
        final unlocked = settled.pet.unlockedPaths;
        next = settled.copyWith(
          pet: settled.pet.copyWith(
            evolutionPath: action.path,
            unlockedPaths: unlocked.contains(action.path)
                ? unlocked
                : [...unlocked, action.path],
          ),
        );
      }
    case ResolveDecisionAction():
      final targetId = action.resolution.decisionId;
      final exists = settled.pendingDecisions.any(
        (d) => d.decisionId == targetId,
      );
      if (!exists) return settled;
      final remaining = settled.pendingDecisions
          .where((d) => d.decisionId != targetId)
          .toList(growable: false);
      final isDeferred = action.resolution.outcome == 'deferred';
      // 非延后的拍板计入伴工倾向，支撑守夜枭雀分化
      final rewardedPet =
          isDeferred ? settled.pet : _growTraits(settled.pet, work: 1);
      next = settled.copyWith(
        pet: _addPetRewards(
          rewardedPet,
          isDeferred ? 0 : 15,
          coinsDelta: isDeferred ? 0 : 20,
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
  }

  // 统一收口：补齐缺省字段、钳位配饰，并在跨入成年时结算窑变分支
  final normalized = next.copyWith(pet: normalizeGrowth(next.pet));
  return normalized.copyWith(expression: deriveExpression(normalized));
}
