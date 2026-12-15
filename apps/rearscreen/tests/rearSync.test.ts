import { afterEach, expect, it, vi } from 'vitest';
import { createInitialSnapshot } from '@pocket-pet/engine';
import { MamlBridge } from '../src/mamlBridge.js';

function mount() {
  vi.useFakeTimers();
  const doc = Object.assign(new EventTarget(), { hidden: false });
  const host = { doAction: vi.fn(), getString: vi.fn(), putString: vi.fn() };
  vi.stubGlobal('document', doc);
  vi.stubGlobal('window', Object.assign(new EventTarget(), { maml: host, setTimeout, setInterval }));
  const bridge = new MamlBridge();
  host.getString.mockClear();
  const snap = createInitialSnapshot(Date.now());
  const push = (revision: number, name: string, seq = revision, version = 1) =>
    window.__POCKET_PET_PUSH_SNAPSHOT__!(JSON.stringify({ ...snap, rearVersion: version,
      revision, delivery: seq, redacted: true, pendingCount: 0, pendingDeadlines: [],
      pet: { ...snap.pet, name }, travelDestinationIds: [] }));
  return { host, doc, bridge, snap, push };
}
afterEach(() => { vi.useRealTimers(); vi.unstubAllGlobals(); });

it('重复、乱序和回退旧包不覆盖最新修订，未知版本关闭操作', () => {
  const { bridge, push, snap } = mount();
  push(2, '最新');
  push(2, '重复');
  push(1, '旧');
  window.__POCKET_PET_PUSH_SNAPSHOT__!(snap);
  expect(bridge.getSnapshot().pet.name).toBe('最新');
  const hints: string[] = [];
  bridge.subscribe((_s, _t, m) => { if (m?.feedback) hints.push(m.feedback); });
  push(3, '新版', 3, 99);
  expect(hints.join('')).toContain('更新');
  expect(bridge.dispatch({ type: 'feed' })).toBe(false);
});
it('初始、焦点、可见合并为一次同步，推送后不再轮询变量', () => {
  const { host, doc, push } = mount();
  window.dispatchEvent(new Event('focus'));
  doc.dispatchEvent(new Event('visibilitychange'));
  vi.advanceTimersByTime(120);
  push(1, '同步');
  host.getString.mockClear();
  vi.advanceTimersByTime(60_000);
  expect(host.doAction.mock.calls.filter(([key]) => key === 'rear_sync')).toHaveLength(1);
  expect(host.getString).not.toHaveBeenCalled();
});
it('隐藏即取消启动任务，息屏期间不拉数据、不发送触摸', () => {
  const { bridge, doc, host, push } = mount();
  push(1, '开始');
  doc.hidden = true;
  doc.dispatchEvent(new Event('visibilitychange'));
  vi.advanceTimersByTime(5000);
  window.__POCKET_PET_PULL_MAML__!();
  expect(host.getString).not.toHaveBeenCalled();
  expect(host.doAction).not.toHaveBeenCalled();
  expect(bridge.dispatch({ type: 'feed' })).toBe(false);
});

it.each([true, false])('AOD 设置 %s 不影响宿主息屏拦截，恢复前拒绝旧缓存', enabled => {
  const { bridge, host, snap } = mount();
  const initial = { ...snap, calibration: { ...snap.calibration, aodEnabled: enabled },
    rearVersion: 1, revision: 1, delivery: 10, pendingDeadlines: [], pendingCount: 0,
    travelDestinationIds: [], redacted: true };
  window.__POCKET_PET_PUSH_SNAPSHOT__!(JSON.stringify(initial));
  for (let i = 0; i < 2; i++) {
    window.__setAod!(1);
    window.__setRearPaused!(1);
    window.dispatchEvent(new Event('focus'));
  }
  expect(bridge.displayMode).toBe(enabled ? 'aod' : 'black');
  vi.advanceTimersByTime(120_000);
  expect(bridge.dispatch({ type: 'feed' })).toBe(false);
  bridge.triggerVoice();
  expect(host.doAction).not.toHaveBeenCalled();
  expect(host.getString).not.toHaveBeenCalled();
  window.__setRearPaused!(0);
  expect(bridge.displayMode).toBe(enabled ? 'aod' : 'black');
  window.__setAod!(0);
  window.__setAod!(0);
  window.dispatchEvent(new Event('focus'));
  vi.advanceTimersByTime(100);
  expect(host.doAction).toHaveBeenCalledTimes(1);
  window.__POCKET_PET_PUSH_SNAPSHOT__!(JSON.stringify(initial));
  expect(bridge.displayMode).toBe('waiting');
  window.__POCKET_PET_PUSH_SNAPSHOT__!(JSON.stringify({ ...initial, delivery: 11 }));
  expect(bridge.displayMode).toBe('active');
  expect(bridge.dispatch({ type: 'feed' })).toBe(true);
});

it.each([true, false])('连续亮灭屏 100 次，AOD %s，休眠无轮询且每轮只同步一次', enabled => {
  const { bridge, host, snap } = mount();
  const push = (delivery: number) => window.__POCKET_PET_PUSH_SNAPSHOT__!(JSON.stringify({
    ...snap, calibration: { ...snap.calibration, aodEnabled: enabled },
    rearVersion: 1, revision: 1, delivery, pendingDeadlines: [], pendingCount: 0,
    travelDestinationIds: [], redacted: true,
  }));
  push(1);
  const onFrame = vi.fn();
  bridge.subscribe(onFrame);
  for (let i = 1; i <= 100; i++) {
    // 宿主暂停与息屏事件可能逆序或重复。每轮跨过整分，排除残留业务定时器。
    const events = [window.__setRearPaused!, window.__setAod!];
    if (i % 2) events.reverse();
    for (const event of events) event(1);
    window.dispatchEvent(new Event('focus'));
    expect(bridge.displayMode).toBe(enabled ? 'aod' : 'black');
    expect(vi.getTimerCount()).toBe(0);
    vi.advanceTimersByTime(65_000);
    expect(host.getString).not.toHaveBeenCalled();
    expect(bridge.dispatch({ type: 'feed' })).toBe(false);
    expect(host.doAction).toHaveBeenCalledTimes(i - 1);

    for (const event of events) event(0);
    window.dispatchEvent(new Event('focus'));
    vi.advanceTimersByTime(100);
    expect(host.doAction).toHaveBeenCalledTimes(i);
    expect(host.doAction).toHaveBeenLastCalledWith('rear_sync');
    onFrame.mockClear();
    push(i);
    expect(bridge.displayMode).toBe('waiting');
    push(i + 1);
    expect(bridge.displayMode).toBe('active');
    expect(onFrame).toHaveBeenCalledTimes(1);
    expect(onFrame.mock.calls[0]![1]).toBe(Date.now());
    expect(vi.getTimerCount()).toBe(1);
  }
});

it('漏推只补查两次，编辑期间无重试，退出再合并刷新', () => {
  const { host, bridge } = mount();
  vi.advanceTimersByTime(90_000);
  expect(host.doAction).toHaveBeenCalledTimes(3);
  expect(bridge.dispatch({ type: 'feed' })).toBe(false);
  window.__setEditMode!(1);
  window.dispatchEvent(new Event('focus'));
  vi.advanceTimersByTime(30_000);
  expect(host.doAction).toHaveBeenCalledTimes(3);
  window.__setEditMode!(0);
  window.__setEditMode!(0);
  vi.advanceTimersByTime(100);
  expect(host.doAction).toHaveBeenCalledTimes(4);
});

it('同一存档锁屏即撤去任务和字幕，拒绝迟到的解锁响应', () => {
  const { snap, bridge } = mount();
  const t = Date.now();
  const visible = { ...snap, rearVersion: 1, revision: 2, delivery: 5, pendingCount: 1,
    pendingDeadlines: [t + 3000], redacted: false, travelDestinationIds: [],
    pendingDecisions: [{ decisionId: 'd', source: 'local', title: '标题', summary: '任务',
      createdAt: t, expiresAt: t + 3000, kind: 'approval', riskLevel: 'low' }],
    voice: { ...snap.voice, replyText: '字幕' } };
  const hidden = { ...visible, redacted: true, delivery: 6, voice: snap.voice, pendingDecisions: [] };
  const push = (raw: unknown) => window.__POCKET_PET_PUSH_SNAPSHOT__!(JSON.stringify(raw));
  push(visible);
  expect(bridge.getSnapshot().pendingDecisions).toHaveLength(1);
  push(hidden);
  push(visible);
  expect(bridge.getSnapshot().pendingDecisions).toHaveLength(0);
  expect(bridge.getSnapshot().voice.replyText).toBeUndefined();
  expect(bridge.getSnapshot()).toMatchObject({ pendingCount: 1 });
  vi.advanceTimersByTime(3000);
  expect(bridge.getSnapshot()).toMatchObject({ pendingCount: 0 });
  push({ ...hidden, revision: 3, delivery: 7, inventory: undefined });
  expect(bridge.displayMode).toBe('waiting');
  expect(bridge.dispatch({ type: 'feed' })).toBe(false);
});

it('Dart 同源投影跨日和出游结算、照料收益与完整存档一致', async () => {
  const { default: fixture } = await import('@pocket-pet/protocol/rear-golden-case.json');
  const { settleState, applyAction } = await import('@pocket-pet/engine');
  const { decodeRearSnapshot, isLite } = await import('../src/rearSnapshot.js');
  const { describeRearStatus } = await import('../src/stage/styleModes.js');
  const full = decodeRearSnapshot(fixture.initialState);
  const lite = decodeRearSnapshot({ ...fixture.expected, revision: 1, delivery: 42 });
  if (!isLite(lite)) throw Error('缺少背屏投影');
  expect(describeRearStatus(lite).text).toContain('2 项');
  const { bridge } = mount();
  vi.setSystemTime(full.events.lastTickAt);
  window.__POCKET_PET_PUSH_SNAPSHOT__!(lite);
  const fields = (s: typeof full) => ({ stats: s.stats, events: s.events, inventory: s.inventory,
    activity: s.activity, level: s.pet.level, exp: s.pet.exp, coins: s.pet.coins, accessories: s.pet.accessories,
    traits: s.pet.growthTraits, travelStamps: s.pet.travelStamps, kilnShards: s.pet.kilnShards,
    stage: s.pet.stage, expression: s.expression, calibration: s.calibration });
  for (const at of [full.events.lastTickAt - 1, full.events.lastTickAt, full.activity.endsAt, full.activity.endsAt + 86400000]) {
    vi.setSystemTime(at);
    const current = bridge.getSnapshot();
    const expected = settleState(full, at);
    expect(fields(current)).toEqual(fields(expected));
    for (const type of ['feed', 'clean', 'medicine', 'collect_coins', 'pet_tap'] as const) {
      expect(fields(applyAction(current, { type }, at))).toEqual(fields(applyAction(expected, { type }, at)));
    }
  }
  expect(lite).not.toHaveProperty('postcards');
});

it('主题预览只读初始宠物，不触发照料或重试', () => {
  const { host, bridge } = mount();
  host.getString.mockImplementation(key => key === 'snapshot_json' ? '{"preview":true}' : '');
  window.__POCKET_PET_PULL_MAML__!();
  expect(bridge.displayMode).toBe('edit');
  expect(bridge.dispatch({ type: 'feed' })).toBe(false);
  vi.advanceTimersByTime(60000);
  expect(host.doAction).not.toHaveBeenCalled();
});

it('一次 Binder 更新只发布一帧，已办任务不在快照与回执之间闪现', () => {
  const { bridge, snap, host } = mount();
  const now = Date.now();
  const task = { decisionId: 'done', kind: 'approval', riskLevel: 'low', source: 'local',
    title: '已处理', summary: '已处理', createdAt: now - 2000, expiresAt: now + 5000 };
  const packet = { ...snap, rearVersion: 1, revision: 1, delivery: 1, redacted: false,
    calibration: { ...snap.calibration, showTaskDetails: true }, pendingDeadlines: [task.expiresAt],
    travelDestinationIds: [], pendingCount: 1, pendingDecisions: [task] };
  const rows = [{ id: 'rear:done', type: 'resolve_decision', decisionId: 'done',
    status: 'other', expiresAt: task.expiresAt, updatedAt: now }];
  host.getString.mockImplementation(key => JSON.stringify(key === 'snapshot_json' ? packet : rows));
  const frames: number[] = [];
  bridge.subscribe(s => frames.push(s.pendingDecisions.length));
  frames.length = 0;
  window.__POCKET_PET_PULL_MAML__!();
  expect(frames).toEqual([0]);
  packet.delivery++;
  window.__POCKET_PET_PULL_MAML__!();
  expect(frames).toEqual([0]);
});

it('旧快照仍更新状态，但结算刷新游标不能让迟到的远程演出复活', () => {
  const { bridge, push, snap } = mount();
  push(1, '初始');
  const remote: boolean[] = [];
  bridge.subscribe((_s, _t, meta) => remote.push(Boolean(meta?.fromRemote)));
  vi.advanceTimersByTime(9000);
  push(2, '迟到');
  expect(bridge.getSnapshot().pet.name).toBe('迟到');
  expect(bridge.getSnapshot().events.lastTickAt).toBe(Date.now());
  expect(remote.at(-1)).toBe(false);
  snap.events.lastTickAt = Date.now();
  push(3, '当前');
  expect(remote.at(-1)).toBe(true);
});

it('页面与快照分开回报，只确认实际解码过的本轮投影', () => {
  const { host, doc, snap } = mount();
  const page = '01234567-0123-4567-8901-0123456789ab:4';
  Object.assign(doc, { querySelector: () => ({ content: page }) });
  vi.advanceTimersByTime(65);
  expect(host.putString).toHaveBeenCalledWith('rear_page', page);
  expect(host.putString).toHaveBeenCalledWith('rear_delivery', '0');
  const reports = () => host.doAction.mock.calls.filter(([action]) => action === 'rear_deployment');
  expect(reports()).toHaveLength(1);
  host.getString.mockImplementation((key: string) => key === 'snapshot_json' ? '{}' : '[]');
  window.__POCKET_PET_PULL_MAML__!();
  expect(reports()).toHaveLength(1);
  const raw = JSON.stringify({ ...snap, rearVersion: 1, revision: 1, delivery: 128, redacted: true,
    pendingCount: 0, pendingDeadlines: [], travelDestinationIds: [] });
  host.getString.mockImplementation((key: string) => key === 'snapshot_json' ? raw : '[]');
  window.__POCKET_PET_PULL_MAML__!();
  window.__POCKET_PET_PULL_MAML__!();
  expect(host.putString).toHaveBeenCalledWith('rear_delivery', '128');
  expect(reports()).toHaveLength(2);
  // 已就绪页面获得焦点时不重复报到，否则会清空同一修订的同步确认。
  window.dispatchEvent(new Event('focus'));
  vi.advanceTimersByTime(65);
  expect(reports()).toHaveLength(2);
  doc.hidden = true;
  doc.dispatchEvent(new Event('visibilitychange'));
  window.__POCKET_PET_PULL_MAML__!();
  expect(reports()).toHaveLength(2);
});
