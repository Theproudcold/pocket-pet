import { describe, expect, it } from 'vitest';
import { BAND_SNAPSHOT_MAX_BYTES } from '@pocket-pet/protocol';
import { BandSimulatorBridge } from '../src/bridge.js';
import {
  BandInteractionController,
  HIGH_RISK_ARM_TTL_MS,
  getActiveTopDecision,
} from '../src/controller.js';
import { BAND_SCREEN_PRESETS, DEFAULT_BAND_MODEL } from '../src/presets.js';

describe('小米手环 9 预设与交互安全控制器', () => {
  it('默认机型预设锁定为小米手环 9（192×490 胶囊屏）', () => {
    expect(DEFAULT_BAND_MODEL).toBe('mi_band_9');
    expect(BAND_SCREEN_PRESETS.mi_band_9.width).toBe(192);
    expect(BAND_SCREEN_PRESETS.mi_band_9.height).toBe(490);
    expect(BAND_SCREEN_PRESETS.mi_band_9.formFactor).toBe('pill');
  });

  it('高危决策禁止单击批准，需在 4 秒窗口内二段确认且息屏/超时自动复位', () => {
    const baseMs = 1_700_000_000_000;
    const bridge = new BandSimulatorBridge(baseMs);
    const ctrl = new BandInteractionController();

    bridge.injectDecision({
      decisionId: 'dec-high-1',
      source: 'Codex',
      kind: 'approval',
      riskLevel: 'high',
      title: '推送分支？',
      summary: '触发生产流水线',
    });

    // 未解锁直接批准必须拦截
    const firstTry = ctrl.tryBuildDecisionAction({
      snapshot: bridge.getSnapshot(),
      connected: true,
      outcome: 'approved',
      nowMs: baseMs,
    });
    expect(firstTry.allowed).toBe(false);
    expect(firstTry.reason).toBe('high_risk_not_armed');

    // 第一段解锁后超过 4 秒自动复位
    const top = getActiveTopDecision(bridge.getSnapshot(), baseMs)!;
    ctrl.armHighRisk(top, baseMs);
    expect(ctrl.getHighRiskArm(baseMs + HIGH_RISK_ARM_TTL_MS)).toBeNull();

    // 重新解锁后模拟息屏 onHide，同样立即复位
    ctrl.armHighRisk(top, baseMs + 5000);
    ctrl.onHide();
    expect(ctrl.getHighRiskArm(baseMs + 5100)).toBeNull();

    // 在 4 秒窗口内完成二段确认成功构建 resolvedFrom=band 回执
    ctrl.armHighRisk(top, baseMs + 6000);
    const secondTry = ctrl.tryBuildDecisionAction({
      snapshot: bridge.getSnapshot(),
      connected: true,
      outcome: 'approved',
      nowMs: baseMs + 7500,
    });
    expect(secondTry.allowed).toBe(true);
    expect(secondTry.action?.type).toBe('resolve_decision');
    if (secondTry.action?.type === 'resolve_decision') {
      expect(secondTry.action.resolution.resolvedFrom).toBe('band');
      expect(secondTry.action.resolution.outcome).toBe('approved');
    }
  });

  it.each(['critical', 'high'] as const)('%s 多选即使直接构造手环动作也不能通过', riskLevel => {
    const nowMs = 1_700_000_000_000;
    const bridge = new BandSimulatorBridge(nowMs);
    const ctrl = new BandInteractionController();
    bridge.injectDecision({
      decisionId: 'choice', source: '测试', kind: 'choice', riskLevel, title: '方案', summary: '审阅',
      options: [{id:'one',label:'一'}, {id:'two',label:'二'}],
    });
    const attempt = ctrl.tryBuildDecisionAction({snapshot: bridge.getSnapshot(), connected: true,
      outcome: 'selected', selectedOptionId: 'one', nowMs});
    expect(attempt.allowed).toBe(false);
    expect(bridge.sendAction({type: 'resolve_decision', resolution: {decisionId: 'choice',
      resolvedAt: nowMs, resolvedFrom: 'band', outcome: 'selected', selectedOptionId: 'one'}}, 'select')).toBe(false);
    expect(bridge.getSnapshot().pendingCount).toBe(1);
  });

  it('极高危决策严禁从手环批准，仅允许 deferred', () => {
    const baseMs = 1_700_000_000_000;
    const bridge = new BandSimulatorBridge(baseMs);
    const ctrl = new BandInteractionController();

    bridge.injectDecision({
      decisionId: 'dec-crit-1',
      source: 'T3 Code',
      kind: 'approval',
      riskLevel: 'critical',
      title: '清空生产库？',
      summary: '不可逆危险操作',
    });

    const approveAttempt = ctrl.tryBuildDecisionAction({
      snapshot: bridge.getSnapshot(),
      connected: true,
      outcome: 'approved',
      nowMs: baseMs,
    });
    expect(approveAttempt.allowed).toBe(false);
    expect(approveAttempt.reason).toBe('critical_forbidden');

    // 即使绕过控制器直接发给桥接层也会被拒绝
    const directSend = bridge.sendAction(
      {
        type: 'resolve_decision',
        resolution: {
          decisionId: 'dec-crit-1',
          outcome: 'approved',
          resolvedFrom: 'band',
          resolvedAt: baseMs,
        },
      },
      'direct_1'
    );
    expect(directSend).toBe(false);
    expect(bridge.getSnapshot().pendingCount).toBe(1);

    // deferred 允许发送且保留主屏待办
    const deferAttempt = ctrl.tryBuildDecisionAction({
      snapshot: bridge.getSnapshot(),
      connected: true,
      outcome: 'deferred',
      nowMs: baseMs,
    });
    expect(deferAttempt.allowed).toBe(true);
    expect(bridge.sendAction(deferAttempt.action!, 'defer_1')).toBe(true);
    expect(bridge.getSnapshot().pendingCount).toBe(1);
  });

  it('断连态阻止决策提交，过期决策自动隐藏，且精简快照体积始终 <= 1200 字节', () => {
    const baseMs = 1_700_000_000_000;
    const bridge = new BandSimulatorBridge(baseMs);
    const ctrl = new BandInteractionController();

    bridge.injectDecision({
      decisionId: 'dec-low-1',
      source: 'Claude Code',
      kind: 'approval',
      riskLevel: 'low',
      title: '运行单测',
      summary: '执行回归验证',
    });

    const bytes = new TextEncoder().encode(JSON.stringify(bridge.getSnapshot())).length;
    expect(bytes).toBeLessThanOrEqual(BAND_SNAPSHOT_MAX_BYTES);

    // 断连态禁止提交
    bridge.setConnected(false);
    const disconnectedTry = ctrl.tryBuildDecisionAction({
      snapshot: bridge.getSnapshot(),
      connected: false,
      outcome: 'approved',
      nowMs: baseMs,
    });
    expect(disconnectedTry.allowed).toBe(false);
    expect(disconnectedTry.reason).toBe('disconnected');

    // 超过 15 分钟过期后自动隐藏
    expect(getActiveTopDecision(bridge.getSnapshot(), baseMs + 20 * 60_000)).toBeNull();
  });
});
