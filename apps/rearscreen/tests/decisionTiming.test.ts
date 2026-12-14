import { afterEach, describe, expect, it, vi } from 'vitest';
import { createInitialSnapshot } from '@pocket-pet/engine';
import type { PendingDecision, PetAction } from '@pocket-pet/protocol';
import { SimulatorBridge } from '../src/bridge.js';
import { MamlBridge } from '../src/mamlBridge.js';
import { renderDecisionOverlayMarkup } from '../src/stage/decisionOverlay.js';

const start = 1_700_000_000_000;
const decision: PendingDecision = {
  decisionId: 'test', source: 'Codex', kind: 'approval', riskLevel: 'high',
  title: '确认', summary: '查看', createdAt: start, expiresAt: start + 10000,
};
function approve(): PetAction {
  return { type: 'resolve_decision', resolution: {
    decisionId: decision.decisionId, outcome: 'approved', resolvedFrom: 'rearscreen', resolvedAt: Date.now(),
  } };
}

function setup() {
  vi.useFakeTimers();
  vi.setSystemTime(start);
  const host = vi.fn();
  const doc = new EventTarget();
  vi.stubGlobal('document', doc);
  vi.stubGlobal('window', {
    maml: { doAction: host, putString: vi.fn() },
    addEventListener: vi.fn(), setInterval, setTimeout,
  });
  const bridge = new MamlBridge();
  const snapshot = { ...createInitialSnapshot(start), pendingDecisions: [decision] };
  window.__POCKET_PET_PUSH_SNAPSHOT__!(snapshot);
  return { bridge, snapshot, host, doc };
}

afterEach(() => {
  vi.clearAllTimers();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('背屏确认窗口', () => {
  it('仅推进系统时钟，过期待办不会写入 MAML 或出现在唤醒投影中', () => {
    const { bridge, snapshot, host, doc } = setup();
    const listener = vi.fn();
    bridge.subscribe(listener);
    vi.setSystemTime(decision.expiresAt);
    doc.dispatchEvent(new Event('visibilitychange'));
    bridge.dispatch(approve());
    expect(host).not.toHaveBeenCalledWith('rear_action');
    expect(bridge.getSnapshot().pendingDecisions).toEqual([]);
    expect(listener.mock.calls.at(-1)?.[0].pendingDecisions).toEqual([]);
    expect(snapshot.pendingDecisions).toEqual([decision]);
  });

  it('高危多选不可通过一次点选直接提交', () => {
    const html = renderDecisionOverlayMarkup({
      decision: { ...decision, kind: 'choice', options: [{id: 'a', label: '执行'}] },
      armedDecisionId: null, armedSecondsLeft: 0,
    });
    expect(html).not.toContain('select-option');
    expect(html).toContain('defer-decision');
  });

  it.each([[3999,true], [4000,false], [4001,false], [-1,false]] as const)(
    '没有计时回调时经过 %d 毫秒的提交结果为 %s', (delta, accepted) => {
      const { bridge, host } = setup();
      bridge.confirmation.arm(decision, start);
      vi.setSystemTime(start + delta);
      expect(bridge.dispatch(approve())).toBe(accepted);
      expect(host.mock.calls.filter(([action]) => action === 'rear_action')).toHaveLength(accepted ? 1 : 0);
    },
  );

  it.each(['目标切换','风险变化','隐藏','AOD'])('%s 后恢复原目标也要重新准备', mode => {
    const { bridge, snapshot, doc, host } = setup();
    bridge.confirmation.arm(decision, start);
    if (mode === '隐藏') {
      Object.assign(doc, { hidden: true });
      doc.dispatchEvent(new Event('visibilitychange'));
      Object.assign(doc, { hidden: false });
      doc.dispatchEvent(new Event('visibilitychange'));
    } else if (mode === 'AOD') {
      bridge.setAodActive(true);
      bridge.setAodActive(false);
    } else {
      const next: PendingDecision = mode === '目标切换'
        ? { ...decision, decisionId: 'next' } : { ...decision, riskLevel: 'low' };
      window.__POCKET_PET_PUSH_SNAPSHOT__!({ ...snapshot, pendingDecisions: [next] });
      window.__POCKET_PET_PUSH_SNAPSHOT__!(snapshot);
    }
    expect(bridge.dispatch(approve())).toBe(false);
    expect(host).not.toHaveBeenCalledWith('rear_action');
  });

  it('进入系统壁纸编辑态再退出，旧确认无效', async () => {
    const { bridge, doc, host } = setup();
    Object.assign(doc, { body: { classList: { add: vi.fn() } }, getElementById: () => null });
    window.requestAnimationFrame = vi.fn();
    const { mountRearScreen } = await import('../src/main.js');
    mountRearScreen({ bridge });
    bridge.confirmation.arm(decision, start);
    window.__setEditMode!(true);
    window.__setEditMode!(false);
    expect(bridge.dispatch(approve())).toBe(false);
    expect(host).not.toHaveBeenCalledWith('rear_action');
  });

  it('窗口内回拨到上次刷新之前，原确认也失效', () => {
    const { bridge, host } = setup();
    bridge.confirmation.arm(decision, start);
    vi.setSystemTime(start + 3000);
    expect(bridge.confirmation.secondsLeft(decision, Date.now())).toBe(1);
    vi.setSystemTime(start + 2000);
    expect(bridge.dispatch(approve())).toBe(false);
    expect(host).not.toHaveBeenCalledWith('rear_action');
  });

  it('模拟时钟冻结时真实四秒仍然有效，快进也会清理过期目标', () => {
    vi.useFakeTimers();
    vi.setSystemTime(start);
    const bridge = new SimulatorBridge();
    bridge.injectDecision(decision);
    const target = bridge.getSnapshot().pendingDecisions[0]!;
    bridge.confirmation.arm(target, bridge.getNowMs());
    vi.setSystemTime(start + 4000);
    expect(bridge.dispatch(approve())).toBe(false);
    bridge.confirmation.arm(target, bridge.getNowMs());
    bridge.fastForwardHours(1);
    expect(bridge.getSnapshot().pendingDecisions).toEqual([]);
    expect(bridge.dispatch(approve())).toBe(false);
  });

  it('第一项过期后旧按钮不能确认下一项，普通有效决策仍可提交', () => {
    const { bridge, snapshot, host } = setup();
    const next: PendingDecision = { ...decision, riskLevel: 'low', decisionId: 'next', expiresAt: start + 20000 };
    window.__POCKET_PET_PUSH_SNAPSHOT__!({ ...snapshot, pendingDecisions: [decision, next] });
    bridge.confirmation.arm(decision, start);
    vi.setSystemTime(decision.expiresAt);
    expect(bridge.dispatch(approve())).toBe(false);
    expect(host).not.toHaveBeenCalledWith('rear_action');
    expect(bridge.dispatch({ type: 'resolve_decision', resolution: {
      decisionId: 'next', resolvedAt: Date.now(), resolvedFrom: 'rearscreen', outcome: 'approved',
    } })).toBe(true);
    expect(host).toHaveBeenCalledWith('rear_action');
  });

  it('仅凭高危 ID 不能单击通过', () => {
    const { bridge, host } = setup();
    bridge.dispatch(approve());
    expect(host).not.toHaveBeenCalledWith('rear_action');
  });
});
