import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  BridgeStore,
  T3CodeBridgeAdapter,
  buildT3DecisionId,
  loadOrCreateBridgeConfig,
  type T3ToolCaller,
} from '../src/index.js';

describe('T3 Code 双向实时协同适配器', () => {
  it.each([false, true])('同步伴工态和待决问题，按选项详情限制背屏答复并回写原文（含详情 %s）', async (detailed) => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-t3-adapter-'));
    try {
      const config = loadOrCreateBridgeConfig({
        host: '127.0.0.1',
        port: 0,
        configFilePath: path.join(tmpDir, 'bridge.json'),
        persistToDisk: false,
      });
      const store = new BridgeStore(config);

      let pendingOpen = true;
      const respondedCalls: Array<Record<string, unknown>> = [];

      const fakeCaller: T3ToolCaller = async (toolName, args) => {
        if (toolName === 't3_thread_list') {
          return {
            threads: [
              { threadId: 'th-run', title: '推进 M3 里程碑建设', status: 'running' },
              { threadId: 'th-wait', title: '选择背屏刷新策略', status: pendingOpen ? 'waiting' : 'running' },
            ],
          };
        }
        if (toolName === 't3_pending_request') {
          if (args.action === 'list') {
            return {
              requestIds: args.threadId === 'th-wait' && pendingOpen ? ['req-42'] : [],
            };
          }
          if (args.action === 'read') {
            return {
              questions: [
                {
                  id: 'q-refresh',
                  question: '请选择背屏默认刷新策略？',
                  options: [
                    { label: '(Recommended) 仅亮屏刷新', description: detailed ? '功耗最低' : undefined },
                    { label: '高危决策即时唤醒', description: detailed ? '实时性最高' : undefined },
                  ],
                },
              ],
            };
          }
          if (args.action === 'respond') {
            respondedCalls.push(args);
            pendingOpen = false;
            return { ok: true };
          }
        }
        return {};
      };

      const adapter = new T3CodeBridgeAdapter(store, {
        caller: fakeCaller,
        pollIntervalMs: 60_000,
      });
      adapter.start();
      await adapter.syncOnce();

      // 1. 验证运行中线程已同步为伴工态
      const agentStatus = store.getAgentBridgeStatus();
      expect(agentStatus.activeCount).toBe(1);
      expect(agentStatus.currentTaskSummary).toContain('推进 M3 里程碑建设');

      // 2. 验证 T3 Code 待决问题已推送为多选决策，且自动清理 (Recommended) 前缀但保留推荐标记
      const pending = store.listPendingDecisions();
      expect(pending).toHaveLength(1);
      const decisionId = buildT3DecisionId('th-wait', 'req-42');
      expect(pending[0]!.decisionId).toBe(decisionId);
      expect(pending[0]!.kind).toBe('choice');
      expect(pending[0]!.options).toHaveLength(2);
      expect(pending[0]!.options![0]!.label).toBe('仅亮屏刷新');
      expect(pending[0]!.options![0]!.recommended).toBe(true);

      // 详情无法在背屏完整呈现时，拒绝直答且保留原题，交由主屏审阅。
      const answer = {
        decisionId,
        outcome: 'selected' as const,
        selectedOptionId: 'opt-1',
        resolvedAt: Date.now(),
      };
      const deadline = pending[0]!.expiresAt;
      const rear = store.resolveDecision({ ...answer, resolvedFrom: 'rearscreen' }, deadline);
      if (detailed) {
        expect(rear).toMatchObject({ ok: false, code: 'INVALID_RESOLUTION' });
        expect(store.listPendingDecisions()).toEqual(pending);
        expect(respondedCalls).toHaveLength(0);
      }
      const resolveResult = detailed
        ? store.resolveDecision({ ...answer, resolvedFrom: 'mobile_app' }, deadline)
        : rear;
      expect(resolveResult.ok).toBe(true);

      await new Promise((r) => setTimeout(r, 20));
      expect(respondedCalls).toHaveLength(1);
      expect(respondedCalls[0]).toEqual({
        action: 'respond',
        threadId: 'th-wait',
        requestId: 'req-42',
        answers: {
          'q-refresh': '(Recommended) 仅亮屏刷新',
        },
      });

      adapter.stop();
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('若用户在 T3 Code 桌面端直接回答了问题，同步时自动消除手机与背屏待办', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-t3-dismiss-'));
    try {
      const config = loadOrCreateBridgeConfig({
        host: '127.0.0.1',
        port: 0,
        configFilePath: path.join(tmpDir, 'bridge.json'),
        persistToDisk: false,
      });
      const store = new BridgeStore(config);

      let requestStillPending = true;
      const fakeCaller: T3ToolCaller = async (toolName, args) => {
        if (toolName === 't3_thread_list') {
          return {
            threads: [{ threadId: 'th-1', title: '架构讨论', status: 'waiting' }],
          };
        }
        if (toolName === 't3_pending_request' && args.action === 'list') {
          return { requestIds: requestStillPending ? ['req-99'] : [] };
        }
        if (toolName === 't3_pending_request' && args.action === 'read') {
          return {
            prompt: '是否继续执行？',
            options: ['继续', '取消'],
          };
        }
        return {};
      };

      const adapter = new T3CodeBridgeAdapter(store, {
        caller: fakeCaller,
        pollIntervalMs: 60_000,
      });
      await adapter.syncOnce();
      expect(store.listPendingDecisions()).toHaveLength(1);

      // 模拟电脑端用户已手动回答：应静默消单且不伪造审批历史或额外金币
      requestStillPending = false;
      await adapter.syncOnce();
      expect(store.listPendingDecisions()).toHaveLength(0);
      expect(store.listRecentResolutions()).toHaveLength(0);
      expect(store.getAgentBridgeStatus().earnedCoinsThisSession).toBe(0);
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('运行中线程集合与标题无变化时重复轮询不会触发冗余 agent.status 广播', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-t3-dedupe-'));
    try {
      const config = loadOrCreateBridgeConfig({
        host: '127.0.0.1',
        port: 0,
        configFilePath: path.join(tmpDir, 'bridge.json'),
        persistToDisk: false,
      });
      const store = new BridgeStore(config);
      let statusBroadcastCount = 0;
      store.subscribe((ev) => {
        if (ev.type === 'agent.status') statusBroadcastCount += 1;
      });

      const fakeCaller: T3ToolCaller = async (toolName) => {
        if (toolName === 't3_thread_list') {
          return {
            threads: [{ threadId: 'th-steady', title: '持续编译任务', status: 'running' }],
          };
        }
        return { requestIds: [] };
      };

      const adapter = new T3CodeBridgeAdapter(store, {
        caller: fakeCaller,
        pollIntervalMs: 60_000,
      });
      await adapter.syncOnce();
      await adapter.syncOnce();
      await adapter.syncOnce();
      expect(statusBroadcastCount).toBe(1);
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('自动跳过通用英文占位标题并从真实问题字段提取卡片标题，同时去除重复 detail', async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'pocket-pet-t3-clean-'));
    try {
      const config = loadOrCreateBridgeConfig({
        host: '127.0.0.1',
        port: 0,
        configFilePath: path.join(tmpDir, 'bridge.json'),
        persistToDisk: false,
      });
      const store = new BridgeStore(config);

      const fakeCaller: T3ToolCaller = async (toolName, args) => {
        if (toolName === 't3_thread_list') {
          return {
            threads: [{ threadId: 'th-2', title: '推进 M3 里程碑建设', status: 'waiting' }],
          };
        }
        if (toolName === 't3_pending_request' && args.action === 'list') {
          return { requestIds: ['req-7'] };
        }
        if (toolName === 't3_pending_request' && args.action === 'read') {
          return {
            questions: [
              {
                id: 'q-1',
                question: 'The agent has a question.',
                header: '选择小米背屏默认刷新策略',
                options: [
                  { label: '(Recommended) 仅亮屏刷新', description: '(Recommended) 仅亮屏刷新' },
                  { label: '决策到达即时唤醒', description: '决策到达即时唤醒' },
                ],
              },
            ],
          };
        }
        return {};
      };

      const adapter = new T3CodeBridgeAdapter(store, {
        caller: fakeCaller,
        pollIntervalMs: 60_000,
      });
      await adapter.syncOnce();

      const pending = store.listPendingDecisions();
      expect(pending).toHaveLength(1);
      expect(pending[0]!.title).toBe('选择小米背屏默认刷新策略');
      expect(pending[0]!.options![0]!.label).toBe('仅亮屏刷新');
      expect(pending[0]!.options![0]!.detail).toBeUndefined();
      expect(pending[0]!.options![0]!.recommended).toBe(true);
    } finally {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });
});
