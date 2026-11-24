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

int _clampInt(double value, int minValue, int maxValue) {
  final rounded = value.round();
  if (rounded < minValue) return minValue;
  if (rounded > maxValue) return maxValue;
  return rounded;
}

/// 根据累计经验计算等级与成长阶段
({int level, PetStage stage}) resolveProgression(int exp) {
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
  return (level: level, stage: stage);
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
    final untouched = snapshot.copyWith(pendingDecisions: activeDecisions);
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
    nextPet = _addPetRewards(
      snapshot.pet,
      durationHours * reward.expPerHour,
      coinsDelta: durationHours * reward.coinsPerHour,
    );
    nextActivity = const PetActivity(
      type: PetActivityType.idle,
      startedAt: 0,
      endsAt: 0,
    );
  }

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
        pet: _addPetRewards(settled.pet, 8),
        inventory: settled.inventory.copyWith(food: settled.inventory.food - 1),
        stats: settled.stats.copyWith(
          hunger: _clampInt(settled.stats.hunger + 30.0, 0, 100),
          mood: _clampInt(settled.stats.mood + 5.0, 0, 100),
        ),
      );
    case SnackAction():
      if (settled.inventory.snack <= 0) return settled;
      next = settled.copyWith(
        pet: _addPetRewards(settled.pet, 5),
        inventory: settled.inventory.copyWith(snack: settled.inventory.snack - 1),
        stats: settled.stats.copyWith(
          hunger: _clampInt(settled.stats.hunger + 12.0, 0, 100),
          mood: _clampInt(settled.stats.mood + 15.0, 0, 100),
        ),
      );
    case CleanAction():
      next = settled.copyWith(
        pet: _addPetRewards(settled.pet, 6),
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
        pet: _addPetRewards(settled.pet, 4),
        inventory: settled.inventory.copyWith(
          medicine: settled.inventory.medicine - 1,
        ),
        stats: settled.stats.copyWith(
          health: nextHealth,
          isSick: nextHealth <= _sickHealthThreshold,
        ),
      );
    case PetTapAction():
      next = settled.copyWith(
        pet: _addPetRewards(settled.pet, 3),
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
      next = settled.copyWith(
        pet: _addPetRewards(
          settled.pet,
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

  return next.copyWith(expression: deriveExpression(next));
}
