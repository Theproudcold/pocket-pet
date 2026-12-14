import { describe, expect, it } from 'vitest';
import mergeFixture from '@pocket-pet/protocol/merge-golden-cases.json';
import type { PocketPetSnapshot } from '@pocket-pet/protocol';
import {
  canonicalPetSyncKey,
  createInitialSnapshot,
  mergeRemoteSnapshot,
  settleState,
} from '../src/index.js';

interface MergeGoldenCase {
  name: string;
  description: string;
  base: PocketPetSnapshot;
  incoming: PocketPetSnapshot;
  expected: {
    pet?: Record<string, unknown>;
    stats?: Partial<PocketPetSnapshot['stats']>;
    inventory?: Partial<PocketPetSnapshot['inventory']>;
    events?: Partial<PocketPetSnapshot['events']>;
    calibration?: Partial<PocketPetSnapshot['calibration']>;
    agentBridge?: Partial<PocketPetSnapshot['agentBridge']>;
    voice?: Partial<PocketPetSnapshot['voice']>;
    pendingDecisionIds?: string[];
    postcardIds?: string[];
    expression?: PocketPetSnapshot['expression'];
  };
}

describe('packages/engine 跨端快照语义合并（Golden Tests）', () => {
  const cases = mergeFixture.cases as MergeGoldenCase[];

  for (const testCase of cases) {
    it(`${testCase.name}: ${testCase.description}`, () => {
      const baseClone = structuredClone(testCase.base);
      const incomingClone = structuredClone(testCase.incoming);
      const merged = mergeRemoteSnapshot(testCase.base, testCase.incoming);

      // 不可变性守恒
      expect(testCase.base).toEqual(baseClone);
      expect(testCase.incoming).toEqual(incomingClone);

      if (testCase.expected.pet) {
        expect(merged.pet).toMatchObject(testCase.expected.pet);
      }
      if (testCase.expected.stats) {
        expect(merged.stats).toMatchObject(testCase.expected.stats);
      }
      if (testCase.expected.inventory) {
        expect(merged.inventory).toMatchObject(testCase.expected.inventory);
      }
      if (testCase.expected.events) {
        expect(merged.events).toMatchObject(testCase.expected.events);
      }
      if (testCase.expected.calibration) {
        expect(merged.calibration).toMatchObject(testCase.expected.calibration);
      }
      if (testCase.expected.agentBridge) {
        expect(merged.agentBridge).toMatchObject(testCase.expected.agentBridge);
      }
      if (testCase.expected.voice) {
        expect(merged.voice).toMatchObject(testCase.expected.voice);
      }
      if (testCase.expected.pendingDecisionIds) {
        expect(merged.pendingDecisions.map((d) => d.decisionId)).toEqual(
          testCase.expected.pendingDecisionIds,
        );
      }
      if (testCase.expected.postcardIds) {
        expect((merged.postcards ?? []).map((p) => p.id)).toEqual(
          testCase.expected.postcardIds,
        );
      }
      if (testCase.expected.expression) {
        expect(merged.expression).toBe(testCase.expected.expression);
      }
    });
  }

  it('离线进度只继承主时间线，单独变化也影响同步键', () => {
    const base = createInitialSnapshot(1_700_000_000_000);
    const earlier = settleState(base, base.events.lastTickAt + 120000);
    const latest = settleState(base, base.events.lastTickAt + 300000);
    const merged = mergeRemoteSnapshot(earlier, latest);
    expect(merged.events).toEqual(latest.events);
    const reset = { ...latest, events: { ...base.events, lastTickAt: latest.events.lastTickAt } };
    expect(canonicalPetSyncKey(reset)).not.toEqual(canonicalPetSyncKey(latest));
    expect(settleState(merged, base.events.lastTickAt + 14400000).stats.hunger).toBe(66);
  });

  it('canonicalPetSyncKey 仅追踪宠物存档语义，忽略设备本地字段变化', () => {
    const base = createInitialSnapshot(1_700_000_000_000);
    const localAdjusted: PocketPetSnapshot = {
      ...structuredClone(base),
      agentBridge: {
        connected: true,
        activeCount: 2,
        earnedCoinsThisSession: 30,
        updatedAt: 1_700_000_120_000,
      },
      voice: {
        status: 'listening',
        route: 'mac_mic',
        silentSubtitleOnly: false,
        updatedAt: 1_700_000_120_000,
      },
      calibration: {
        ...base.calibration,
        offsetX: 8,
      },
    };
    expect(canonicalPetSyncKey(base)).toBe(canonicalPetSyncKey(localAdjusted));
  });
});
