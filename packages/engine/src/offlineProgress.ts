import type { PetAction, PetEvents, PetStats, PocketPetSnapshot } from '@pocket-pet/protocol';
import { DECAY_RATES_PER_HOUR as rates, EVENT_RULES as rules, STAT_THRESHOLDS as limits } from './constants.js';

const hour = 3_600_000;
const cycle = hour * rules.poopIntervalHours;
const coinCycle = hour * rules.coinDropIntervalHours;
// 用两倍速率表示每小时 2.5 点的健康衰减。读数恰好为 n + 0.5 时仍显示 n + 1。
const unit = 2 * hour;

function decay(value: number, carry: number, rate: number, ms: number, floor: number) {
  // 先限幅再乘，避免极长离线时间超过安全整数范围。
  const total = carry + Math.min(ms, Math.ceil(100 * unit / rate)) * rate;
  const loss = Math.floor((total + hour - 1) / unit);
  const next = Math.max(floor, Math.min(100, value - loss));
  return { value: next, carry: next === floor ? 0 : total - loss * unit };
}

/** 找出整数读数首次达到虚弱阈值的毫秒，之前的时间不扣健康。 */
function untilNeglect(value: number, carry: number, rate: number): number {
  if (value <= limits.neglectThreshold) return 0;
  return Math.floor(((value - limits.neglectThreshold) * unit - hour - carry) / rate) + 1;
}

export function advanceOffline(snapshot: PocketPetSnapshot, now: number) {
  const { events: prev, stats } = snapshot;
  const ms = now - prev.lastTickAt;
  const phase = Math.max(0, Math.min(cycle - 1, prev.cycleMs ?? 0));
  const hungerRate = 2 * rates.hunger;
  const hunger = decay(stats.hunger, prev.hungerRemainder ?? 0, hungerRate, ms, 0);
  const mood = decay(stats.mood, prev.moodRemainder ?? 0, 2 * rates.mood, ms, limits.minMoodFloor);
  let healthyMs = Math.min(ms, untilNeglect(stats.hunger, prev.hungerRemainder ?? 0, hungerRate));
  let hygiene = { value: stats.hygiene, carry: prev.hygieneRemainder ?? 0 };
  let poopCount = Math.min(rules.maxPoopCount, Math.max(0, prev.poopCount));
  let elapsed = 0;
  // 每次掉落后才改变清洁速率。达到上限后一次跳至终点，循环次数有界。
  while (elapsed < ms) {
    const untilDrop = cycle - ((phase + elapsed) % cycle);
    const span = poopCount >= rules.maxPoopCount ? ms - elapsed : Math.min(ms - elapsed, untilDrop);
    const rate = 2 * (rates.hygiene + poopCount * rates.hygienePenaltyPerPoop);
    healthyMs = Math.min(healthyMs, elapsed + untilNeglect(hygiene.value, hygiene.carry, rate));
    hygiene = decay(hygiene.value, hygiene.carry, rate, span, 0);
    if (span === untilDrop && poopCount < rules.maxPoopCount) poopCount++;
    elapsed += span;
  }

  const health = decay(stats.health, prev.healthRemainder ?? 0,
    2 * rates.healthPenaltyWhenNeglected, ms - healthyMs, limits.minHealthFloor);
  const coinSteps = Math.floor((phase + ms) / coinCycle);
  const cycleMs = (phase + ms) % cycle;
  const events: PetEvents = {
    poopCount, coinDrop: Math.min(rules.maxCoinDrop, prev.coinDrop + coinSteps * rules.coinDropPerInterval),
    lastTickAt: now,
    ...(cycleMs && { cycleMs }),
    ...(hunger.carry && { hungerRemainder: hunger.carry }),
    ...(hygiene.carry && { hygieneRemainder: hygiene.carry }),
    ...(mood.carry && { moodRemainder: mood.carry }),
    ...(health.carry && { healthRemainder: health.carry }),
  };
  return {
    idleHours: Math.floor(((phase % hour) + ms) / hour), events,
    stats: {
      hunger: hunger.value, hygiene: hygiene.value, mood: mood.value, health: health.value,
      isSick: stats.isSick || health.value <= limits.sickHealthThreshold,
    },
  };
}

/** 只清除本次补给封顶的属性余量，其他互动不能重置衰减。 */
export function afterCare(events: PetEvents, before: PetStats, after: PetStats, action: PetAction): PetEvents {
  if (before === after) return events;
  const next = { ...events };
  const feeding = action.type === 'feed' || action.type === 'snack';
  const liftsMood = feeding || action.type === 'clean' || action.type === 'pet_tap' ||
    action.type === 'use_kiln_tea' || action.type === 'claim_daily_checkin' ||
    (action.type === 'resolve_decision' && action.resolution.outcome !== 'deferred');
  if (after.hunger === 100 && feeding) delete next.hungerRemainder;
  if (after.hygiene === 100 && action.type === 'clean') delete next.hygieneRemainder;
  if (after.mood === 100 && liftsMood) delete next.moodRemainder;
  if (after.health === 100 && action.type === 'medicine') delete next.healthRemainder;
  return next;
}
