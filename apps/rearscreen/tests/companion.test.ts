import { afterEach, expect, it, vi } from 'vitest';
import { createInitialSnapshot } from '@pocket-pet/engine';
import { REAR_SCREEN_PRESETS, type RearScreenStyleMode } from '@pocket-pet/protocol';
import { SimulatorBridge } from '../src/bridge.js';
import fixture from '../../../packages/protocol/rear-layout-cases.json';
import { AmbientMotion, WorkCues, displayStyle, rearLayer, workProgress } from '../src/stage/companion.js';
import { rearLayout } from '../src/stage/layout.js';
import { describeRearStatus } from '../src/stage/styleModes.js';

afterEach(() => { vi.useRealTimers(); vi.unstubAllGlobals(); });

it.each(fixture.cases)('$preset $style 的逻辑预览、长摘要及按钮坐标', c => {
  const preset = REAR_SCREEN_PRESETS[c.preset as keyof typeof REAR_SCREEN_PRESETS];
  const style = c.style as RearScreenStyleMode;
  const layout = rearLayout({ ...preset, offsetX: c.x, offsetY: c.y }, style);
  expect(layout).toEqual(c.expected);
  const s = createInitialSnapshot(100);
  s.agentBridge = { ...s.agentBridge, connected: true, activeCount: 1, currentTaskSummary: fixture.task };
  expect(describeRearStatus(s).text).toBe(fixture.task);
  // 检查四个方向的极限偏移。只检查矩形的四个角即可证明整个热区在圆角画布内。
  for (const offsetX of [-16, 16]) for (const offsetY of [-16, 16]) {
    const m = rearLayout({ ...preset, offsetX, offsetY }, style);
    const r = preset.cornerRadius;
    const check = (x: number, y: number, w: number, h: number) => {
      expect(w).toBeGreaterThanOrEqual(120);
      expect(h).toBeGreaterThanOrEqual(76);
      expect(x).toBeGreaterThan(preset.cutoutWidth);
      for (const px of [x, x + w]) for (const py of [y, y + h]) {
        const dx = Math.max(0, px - preset.canvasWidth + r);
        const dy = Math.max(0, r - py, py - preset.canvasHeight + r);
        expect(Math.hypot(dx, dy)).toBeLessThanOrEqual(r);
      }
    };
    check(m.left + m.petLeft, m.top + (m.height - m.petSize) / 2, m.petSize, m.petSize);
    for (let i = 0; i < 4; i++) check(m.careLeft + i * (m.careWidth + 10), m.careTop, m.careWidth, 76);
    for (let i = 0; i < 2; i++) check(m.approvalLeft + i * (m.approvalWidth + 14), m.approvalTop, m.approvalWidth, 82);
    const clockY = style === 'zen' ? m.top + m.clockInset : m.top + (m.height - 76) / 2;
    check(m.left + m.width - m.clockRight - m.clockWidth, clockY, m.clockWidth, 76);
    if (style === 'zen') check(m.left + m.width - m.clockRight - m.clockWidth, m.top + m.height - 94, m.clockWidth, 76);
  }
});

it('默认手选，开启后本轮手选优先，下一轮重新切换，断连和结束恢复手选', () => {
  const s = createInitialSnapshot(100);
  const a = s.agentBridge = { ...s.agentBridge, connected: true, activeCount: 2, workStartedAt: 100 };
  s.calibration.styleMode = 'flip';
  expect(displayStyle(s)).toBe('flip');
  s.calibration.autoCompanion = true;
  expect(displayStyle(s)).toBe('companion');
  expect(workProgress(a, 90)).toBe('2 项进行中');
  expect(workProgress(a, 120100)).toBe('2 项进行中 · 2 分钟');
  s.calibration.manualWorkStartedAt = 100;
  expect(displayStyle(s)).toBe('flip');
  a.workStartedAt = 200;
  expect(displayStyle(s)).toBe('companion');
  a.connected = false;
  expect(displayStyle(s)).toBe('flip');
  a.connected = true;
  a.activeCount = 0;
  expect(displayStyle(s)).toBe('flip');
});

it('审批、语音、照料、警告互斥，锁屏计数不能打开审批', () => {
  const s = createInitialSnapshot(100);
  s.stats.hunger = 20;
  expect(rearLayer(s, true, false, false)).toBe('warning');
  s.events.coinDrop = s.events.poopCount = 1;
  expect(rearLayer(s, true, false, false)).toBe('events');
  expect(rearLayer(s, true, false, true)).toBe('dock');
  s.voice.status = 'listening';
  expect(rearLayer(s, true, false, true)).toBe('voice');
  s.pendingDecisions.push({ decisionId: 'one', source: 'test', riskLevel: 'high', title: 'a',
    summary: 'b', kind: 'approval', createdAt: 100, expiresAt: 200 });
  expect(rearLayer(s, true, false, true)).toBe('teaser');
  expect(rearLayer(s, true, true, true)).toBe('decision');
  expect(rearLayer(s, false, true, true)).toBe('none');
  const locked = { ...s, rearVersion: 1, pendingDecisions: [], pendingCount: 1 };
  expect(rearLayer(locked, true, true, true)).toBe('count');
});

it('新结果只播放一次，冷启动、重连、过期、触摸或息屏压住的事件不补播', () => {
  const cues = new WorkCues();
  const a = { ...createInitialSnapshot(100).agentBridge, connected: true, activeCount: 1 };
  const see = (id: string, state: 'completed' | 'error' = 'completed', at = 9000, allowed = true) =>
    cues.observe({ ...a, taskResult: { id, state, at } }, 9000, allowed);
  expect(see('cold')).toBeUndefined();
  expect(see('a')).toBe('completed');
  expect(see('a')).toBeUndefined();
  expect(see('b', 'error')).toBe('error');
  expect(see('a')).toBeUndefined();
  expect(see('old', 'completed', 1000)).toBeUndefined();
  expect(see('future', 'error', 9001)).toBeUndefined();
  expect(see('blocked', 'error', 9000, false)).toBeUndefined();
  expect(see('blocked', 'error')).toBeUndefined();
  a.connected = false;
  expect(see('offline')).toBeUndefined();
  a.connected = true;
  a.activeCount = 0;
  cues.observe(a, 9000, true); // 先收到 connected，再收到桥接全量同步。
  expect(see('reconnect')).toBeUndefined();
});

it('亮屏一次迎接，冷却期间不重播，触摸停止后重新等待', () => {
  vi.useFakeTimers();
  vi.stubGlobal('window', { setTimeout });
  const play = vi.fn();
  const cancel = vi.fn();
  const motion = new AmbientMotion(play, cancel);
  motion.update(true, true);
  vi.advanceTimersByTime(180);
  expect(play).toHaveBeenCalledWith('peek');
  motion.update(true);
  vi.advanceTimersByTime(23999);
  expect(play).toHaveBeenCalledTimes(1);
  motion.stop();
  expect(cancel).toHaveBeenCalledTimes(1);
  vi.advanceTimersByTime(60000);
  expect(play).toHaveBeenCalledTimes(1);
  motion.update(true);
  vi.advanceTimersByTime(45000);
  expect(play).toHaveBeenCalledTimes(2);
  motion.update(false);
  expect(vi.getTimerCount()).toBe(0);
});

it('模拟器同一时刻连续开工仍能覆盖手选再恢复，不写宠物奖励和库存', () => {
  const sim = new SimulatorBridge();
  const before = sim.getSnapshot();
  sim.toggleCompanionSetting('autoCompanion');
  sim.toggleCompanionSetting('ambientMotion');
  sim.toggleAgentWorking();
  expect(displayStyle(sim.getSnapshot())).toBe('companion');
  sim.setStyleMode('zen');
  sim.setDevicePreset('mi17promax');
  expect(displayStyle(sim.getSnapshot())).toBe('zen');
  expect(sim.getSnapshot().calibration.ambientMotion).toBe(false);
  sim.finishAgent('completed');
  expect(sim.getSnapshot().agentBridge.taskResult?.state).toBe('completed');
  sim.toggleAgentWorking();
  expect(displayStyle(sim.getSnapshot())).toBe('companion');
  sim.finishAgent('error');
  const after = sim.getSnapshot();
  expect(after.agentBridge.taskResult?.state).toBe('error');
  expect(displayStyle(after)).toBe('zen');
  expect(after.pet.coins).toBe(before.pet.coins);
  expect(after.inventory).toEqual(before.inventory);
});
