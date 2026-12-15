import type { PocketPetSnapshot, RearScreenSnapshotLite } from '@pocket-pet/protocol';

export function isLite(snapshot: PocketPetSnapshot): snapshot is RearScreenSnapshotLite {
  return 'rearVersion' in snapshot && snapshot.rearVersion === 1;
}

function integers(obj: unknown, keys: string[]): boolean {
  return !!obj && typeof obj === 'object' &&
    keys.every(k => Number.isSafeInteger((obj as Record<string, unknown>)[k]));
}

/** 只接受可独立结算的数据。旧整包兼容读，缺字段时禁止合并初始宠物数值。 */
export function decodeRearSnapshot(input: unknown): PocketPetSnapshot {
  const s = input as Partial<RearScreenSnapshotLite>;
  if (!s || s.schemaVersion !== 1 || (s.rearVersion !== undefined && s.rearVersion !== 1)) {
    throw new RangeError('请更新背屏包');
  }
  if (!integers(s.pet, ['exp', 'level', 'coins']) || !s.pet?.stage ||
      !integers(s.stats, ['hunger', 'hygiene', 'mood', 'health']) || typeof s.stats?.isSick !== 'boolean' ||
      !integers(s.inventory, ['food', 'snack', 'medicine']) ||
      !integers(s.events, ['lastTickAt', 'poopCount', 'coinDrop']) ||
      !integers(s.activity, ['startedAt', 'endsAt']) ||
      !['idle', 'working', 'studying', 'traveling'].includes(s.activity?.type ?? '') ||
      !integers(s.calibration, ['canvasWidth', 'canvasHeight', 'cutoutWidth', 'offsetX', 'offsetY']) ||
      typeof s.calibration?.aodEnabled !== 'boolean' || !s.voice?.status || !s.agentBridge ||
      !Array.isArray(s.pendingDecisions) || s.pendingDecisions.some(d =>
        !integers(d, ['createdAt', 'expiresAt']) || !d.decisionId || !d.riskLevel || !d.kind)) {
    throw new Error('等待主屏同步');
  }
  if (s.rearVersion === 1 && (
    !integers(s, ['revision', 'delivery', 'pendingCount']) || !s.revision || !s.delivery ||
    typeof s.redacted !== 'boolean' || !Array.isArray(s.pendingDeadlines) ||
    !s.pendingDeadlines.every(Number.isSafeInteger) || s.pendingDeadlines.length !== s.pendingCount ||
    s.pendingDecisions.length > (s.redacted ? 0 : 1) ||
    !Array.isArray(s.travelDestinationIds) || !s.travelDestinationIds.every(id => typeof id === 'string') ||
    !integers(s.pet.growthTraits, ['careCount', 'workCount', 'idleHours']) ||
    (s.pet.dailyExpDay !== undefined && (!integers(s.pet, ['dailyExpDay', 'dailyTapExpEarned']) ||
      typeof s.pet.dailyFirstDecisionClaimed !== 'boolean' || typeof s.pet.dailyFirstFeedClaimed !== 'boolean')) ||
    (s.pet.weeklyJournalWeek !== undefined &&
      (!integers(s.pet, ['weeklyJournalWeek', 'weeklyFeedCount', 'weeklyTravelCount', 'weeklyWorkCount']) ||
       typeof s.pet.weeklyRewardClaimed !== 'boolean')) ||
    !integers(s.pet, ['kilnShards', 'travelStamps']) || !s.pet.accessories ||
    !Array.isArray(s.pet.unlockedPaths))) throw new Error('等待主屏同步');
  return s as PocketPetSnapshot;
}
