import { isValidPetSnapshot } from '../src/storage/storeHelpers.js';
import { createInitialSnapshot } from '@pocket-pet/engine';
import { describe, expect, it } from 'vitest';
import { VoiceIntentRouter } from '../src/voice/intentRouter.js';
import { BridgeStore } from '../src/store.js';
import { loadOrCreateBridgeConfig } from '../src/config.js';

const options = ['同名前缀很长但不同的选项第一项', '第二项', '第三项', '第四项']
  .map((label, i) => ({ id: 'original-' + i, label }));
const input = { source: '测试', title: '选择', summary: '选项', options };
const resolve = { outcome: 'selected', selectedOptionId: options[0]!.id, resolvedAt: 100, resolvedFrom: 'rearscreen' } as const;
function setup() {
  return new BridgeStore(loadOrCreateBridgeConfig({ persistToDisk: false }), { nowProvider: () => 100 });
}

describe('背屏决策边界', () => {
  it('主屏保留长文和第四个原始 ID，副屏不能绕过复杂选项限制', () => {
    const store = setup();
    const { decisionId, options: stored } = store.createDecision(input);
    expect(stored).toEqual(options);
    expect(store.resolveDecision({ ...resolve, decisionId }).ok).toBe(false);
    expect(store.resolveDecision({ ...resolve, decisionId, resolvedFrom: 'mobile_app', selectedOptionId: options[3]!.id }).ok).toBe(true);
    expect(store.resolveDecision({ ...resolve, decisionId })).toMatchObject({ statusCode: 409, existingResolution: { selectedOptionId: options[3]!.id } });
  });
  it.each(['critical','high'] as const)('%s 多选只允许副屏转交主屏', riskLevel => {
    for (const resolvedFrom of ['band', 'rearscreen'] as const) {
      const store = setup();
      const { decisionId } = store.createDecision({ ...input, riskLevel });
      expect(store.resolveDecision({ ...resolve, decisionId, resolvedFrom }).ok).toBe(false);
      expect(store.resolveDecision({ decisionId, resolvedFrom, resolvedAt: 100, outcome: 'deferred' })).toMatchObject({ ok: true, deferredForMainScreen: true });
      expect(store.getDecision(decisionId).status).toBe('pending');
    }
  });
  it('审批和选择不能混用，短选项按原始 ID 生效', () => {
    const store = setup();
    const approval = store.createDecision({ ...input, options: undefined });
    expect(store.resolveDecision({ ...resolve, decisionId: approval.decisionId }).ok).toBe(false);
    const { decisionId } = store.createDecision({ ...input, options: options.slice(1) });
    expect(store.resolveDecision({ decisionId, resolvedAt: 100, resolvedFrom: 'band', outcome: 'approved' }).ok).toBe(false);
    expect(store.resolveDecision({ ...resolve, decisionId, selectedOptionId: options[2]!.id }).ok).toBe(true);
  });
  it.each([['high', '选第一个'], ['critical', '拒绝']] as const)(
    '%s 任务的口述「%s」只能记录备注', async (riskLevel, utterance) => {
      const store = setup();
      const decision = store.createDecision({ ...input, riskLevel });
      const router = new VoiceIntentRouter({ baseUrl: '', model: '', timeoutMs: 1000 });
      const result = await router.route({ utterance, pendingDecisions: [decision] });
      expect(result).toMatchObject({ action: 'note', blockedByRiskPolicy: true });
      expect(store.listPendingDecisions()).toHaveLength(1);
    },
  );
});

it('背屏投影不能通过存档接口覆盖主数据', () => {
  const full = createInitialSnapshot(1700000000000);
  expect(isValidPetSnapshot(full)).toBe(true);
  expect(isValidPetSnapshot({ ...full, rearVersion: 1 })).toBe(false);
});
