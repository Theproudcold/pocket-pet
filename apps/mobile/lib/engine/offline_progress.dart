part of 'pet_engine.dart';

const _dropCycle = _msPerHour * _poopIntervalHours;
const _coinCycle = _msPerHour * _coinDropIntervalHours;
// 两倍速率表示每小时 2.5 点健康衰减，恰好为 n + 0.5 时仍显示 n + 1。
const _unit = 2 * _msPerHour;
final _hungerRate = (2 * petHungerDecayPerHour).round();
int _hygieneRate(int count) =>
    (2 * (petHygieneDecayPerHour + count * petHygienePenaltyPerPoop)).round();

/// 规划器按原有规则预约精确阈值时刻，沿用衰减余量和每次掉落后的速率。
({int hungerMs, int hygieneMs}) careThresholdDelays(
  PocketPetSnapshot snapshot,
  int threshold,
) {
  final events = snapshot.events;
  int remaining(int value, int carry) =>
      value <= threshold ? 0 : (value - threshold) * _unit - carry;
  int duration(int units, int rate) => (units + rate - 1) ~/ rate;

  final hunger = remaining(snapshot.stats.hunger, events.hungerRemainder);
  var hygiene = remaining(snapshot.stats.hygiene, events.hygieneRemainder);
  var count = events.poopCount.clamp(0, _maxPoopCount);
  var untilDrop = _dropCycle - events.cycleMs.clamp(0, _dropCycle - 1);
  var elapsed = 0;
  while (count < _maxPoopCount && hygiene > untilDrop * _hygieneRate(count)) {
    hygiene -= untilDrop * _hygieneRate(count);
    elapsed += untilDrop;
    count++;
    untilDrop = _dropCycle;
  }
  return (
    hungerMs: duration(hunger, _hungerRate),
    hygieneMs: elapsed + duration(hygiene, _hygieneRate(count)),
  );
}

({int value, int carry}) _decay(
  int value,
  int carry,
  int rate,
  int ms,
  int floor,
) {
  final total = carry + math.min(ms, (100 * _unit + rate - 1) ~/ rate) * rate;
  final loss = (total + _msPerHour - 1) ~/ _unit;
  final next = (value - loss).clamp(floor, 100);
  return (value: next, carry: next == floor ? 0 : total - loss * _unit);
}

/// 整数读数首次到达虚弱阈值的毫秒，在此之前不扣健康。
int _untilNeglect(int value, int carry, int rate) {
  if (value <= _neglectThreshold) return 0;
  return ((value - _neglectThreshold) * _unit - _msPerHour - carry) ~/ rate + 1;
}

({PetStats stats, PetEvents events, int idleHours}) _advanceOffline(
  PocketPetSnapshot snapshot,
  int now,
) {
  final prev = snapshot.events;
  final stats = snapshot.stats;
  final ms = now - prev.lastTickAt;
  final phase = prev.cycleMs.clamp(0, _dropCycle - 1);
  final hunger = _decay(stats.hunger, prev.hungerRemainder, _hungerRate, ms, 0);
  final mood = _decay(
    stats.mood,
    prev.moodRemainder,
    (2 * _moodDecayPerHour).round(),
    ms,
    _minMoodFloor,
  );
  var healthyMs = math.min(
    ms,
    _untilNeglect(stats.hunger, prev.hungerRemainder, _hungerRate),
  );
  var hygiene = (value: stats.hygiene, carry: prev.hygieneRemainder);
  var poopCount = prev.poopCount.clamp(0, _maxPoopCount);
  var elapsed = 0;
  // 每颗便便从掉落时刻起生效，到上限时跳到终点，避免按离线时长循环。
  while (elapsed < ms) {
    final untilDrop = _dropCycle - ((phase + elapsed) % _dropCycle);
    final span = poopCount >= _maxPoopCount
        ? ms - elapsed
        : math.min(ms - elapsed, untilDrop);
    final rate = _hygieneRate(poopCount);
    healthyMs = math.min(
      healthyMs,
      elapsed + _untilNeglect(hygiene.value, hygiene.carry, rate),
    );
    hygiene = _decay(hygiene.value, hygiene.carry, rate, span, 0);
    if (span == untilDrop && poopCount < _maxPoopCount) poopCount++;
    elapsed += span;
  }

  final health = _decay(
    stats.health,
    prev.healthRemainder,
    (2 * _healthPenaltyPerHour).round(),
    ms - healthyMs,
    _minHealthFloor,
  );
  final coinSteps = (phase + ms) ~/ _coinCycle;
  return (
    idleHours: ((phase % _msPerHour) + ms) ~/ _msPerHour,
    events: PetEvents(
      poopCount: poopCount,
      coinDrop: math.min(
        _maxCoinDrop,
        prev.coinDrop + coinSteps * _coinDropPerInterval,
      ),
      lastTickAt: now,
      cycleMs: (phase + ms) % _dropCycle,
      hungerRemainder: hunger.carry,
      hygieneRemainder: hygiene.carry,
      moodRemainder: mood.carry,
      healthRemainder: health.carry,
    ),
    stats: PetStats(
      hunger: hunger.value,
      hygiene: hygiene.value,
      mood: mood.value,
      health: health.value,
      isSick: stats.isSick || health.value <= _sickHealthThreshold,
    ),
  );
}

/// 只清零本次补给封顶的属性余量。
PetEvents _afterCare(
  PetEvents events,
  PetStats before,
  PetStats after,
  PetAction action,
) {
  if (identical(before, after)) return events;
  final feeding = action is FeedAction || action is SnackAction;
  final liftsMood =
      feeding ||
      action is CleanAction ||
      action is PetTapAction ||
      action is UseKilnTeaAction ||
      action is ClaimDailyCheckInAction ||
      (action is ResolveDecisionAction &&
          action.resolution.outcome != 'deferred');
  return events.copyWith(
    hungerRemainder: after.hunger == 100 && feeding ? 0 : null,
    hygieneRemainder: after.hygiene == 100 && action is CleanAction ? 0 : null,
    moodRemainder: after.mood == 100 && liftsMood ? 0 : null,
    healthRemainder: after.health == 100 && action is MedicineAction ? 0 : null,
  );
}
