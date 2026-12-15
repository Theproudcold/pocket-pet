import { expect, it } from 'vitest';
import { BridgeStore } from '../src/store.js';
import { loadOrCreateBridgeConfig } from '../src/config.js';

it('心跳和并行任务共享工作起点，只有实际运行过的任务结束才发出演出事件', () => {
  let now = 100;
  const store = new BridgeStore(loadOrCreateBridgeConfig({ persistToDisk: false }), { nowProvider: () => now });
  const report = (agentId: string, state: 'working' | 'completed' | 'error' | 'idle') =>
    store.reportAgentStatus({ agentId, source: 'test', state });
  expect(report('a', 'working').workStartedAt).toBe(100);
  now = 200;
  expect(report('a', 'working').workStartedAt).toBe(100);
  expect(report('b', 'working').workStartedAt).toBe(100);
  const result = report('a', 'completed');
  expect(result).toMatchObject({ activeCount: 1, workStartedAt: 100, taskResult: { state: 'completed', at: 200 } });
  expect(report('a', 'completed').taskResult).toEqual(result.taskResult);
  const failed = report('b', 'error');
  expect(failed.taskResult?.state).toBe('error');
  expect(failed.taskResult?.id).not.toBe(result.taskResult?.id);
  expect(failed.workStartedAt).toBeUndefined();
  now = 300;
  expect(report('a', 'working').workStartedAt).toBe(300);
  expect(report('a', 'idle').taskResult?.state).not.toBe('completed');
});
