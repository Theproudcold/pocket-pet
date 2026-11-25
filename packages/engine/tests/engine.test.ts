import { describe, expect, it } from 'vitest';
import goldenFixture from '@pocket-pet/protocol/golden-cases.json';
import type { PetAction, PocketPetSnapshot } from '@pocket-pet/protocol';
import { applyAction, createInitialSnapshot, settleState } from '../src/index.js';

interface GoldenCase {
  name: string;
  description: string;
  nowMs: number;
  initialState: PocketPetSnapshot;
  actions?: PetAction[];
  expected: {
    stats?: Partial<PocketPetSnapshot['stats']>;
    pet?: Partial<PocketPetSnapshot['pet']>;
    inventory?: Partial<PocketPetSnapshot['inventory']>;
    events?: Partial<PocketPetSnapshot['events']>;
    activityType?: PocketPetSnapshot['activity']['type'];
    pendingDecisionCount?: number;
    expression?: PocketPetSnapshot['expression'];
    postcardCount?: number;
    latestPostcardDestinationId?: string;
  };
}

describe('packages/engine 离线时间戳状态机（Golden Tests）', () => {
  const cases = goldenFixture.cases as GoldenCase[];

  for (const testCase of cases) {
    it(`${testCase.name}: ${testCase.description}`, () => {
      let current = settleState(testCase.initialState, testCase.nowMs);
      if (testCase.actions) {
        for (const action of testCase.actions) {
          current = applyAction(current, action, testCase.nowMs);
        }
      }

      if (testCase.expected.stats) {
        expect(current.stats).toMatchObject(testCase.expected.stats);
      }
      if (testCase.expected.pet) {
        expect(current.pet).toMatchObject(testCase.expected.pet);
      }
      if (testCase.expected.inventory) {
        expect(current.inventory).toMatchObject(testCase.expected.inventory);
      }
      if (testCase.expected.events) {
        expect(current.events).toMatchObject(testCase.expected.events);
      }
      if (testCase.expected.activityType) {
        expect(current.activity.type).toBe(testCase.expected.activityType);
      }
      if (typeof testCase.expected.pendingDecisionCount === 'number') {
        expect(current.pendingDecisions).toHaveLength(testCase.expected.pendingDecisionCount);
      }
      if (testCase.expected.expression) {
        expect(current.expression).toBe(testCase.expected.expression);
      }
      if (typeof testCase.expected.postcardCount === 'number') {
        expect(current.postcards ?? []).toHaveLength(testCase.expected.postcardCount);
      }
      if (testCase.expected.latestPostcardDestinationId) {
        const cards = current.postcards ?? [];
        expect(cards[cards.length - 1]?.destinationId).toBe(
          testCase.expected.latestPostcardDestinationId,
        );
      }
    });
  }

  it('保证纯函数不可变性且不会篡改入参快照', () => {
    const initial = createInitialSnapshot(1_700_000_000_000);
    const snapshotCopy = structuredClone(initial);
    const updated = applyAction(initial, { type: 'feed' }, 1_700_003_600_000);

    expect(initial).toEqual(snapshotCopy);
    expect(updated.inventory.food).toBe(initial.inventory.food - 1);
    expect(updated.events.lastTickAt).toBe(1_700_003_600_000);
  });
});
