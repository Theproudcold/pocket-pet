import type { AgentBridgeStatus, PocketPetSnapshot, RearScreenStyleMode } from '@pocket-pet/protocol';
import { isLite } from '../rearSnapshot.js';
import { hasLowStatWarning, resolveRearStyleMode } from './styleModes.js';

export function isWorking(agent: AgentBridgeStatus): boolean {
  return agent.connected && agent.activeCount > 0;
}

/** 只覆盖当前显示值。工作结束后直接使用原来的手选样式。 */
export function displayStyle({ calibration: cal, agentBridge: agent }: PocketPetSnapshot): RearScreenStyleMode {
  return cal.autoCompanion && isWorking(agent) && (agent.workStartedAt ?? 0) > 0 &&
    agent.workStartedAt !== cal.manualWorkStartedAt ? 'companion' : resolveRearStyleMode(cal.styleMode);
}

export type RearLayer = 'none' | 'count' | 'decision' | 'teaser' | 'voice' | 'dock' | 'events' | 'warning' | 'pet';

export function blocksInteraction(layer: RearLayer): boolean {
  return layer === 'count' || layer === 'decision' || layer === 'teaser' || layer === 'voice';
}

/** 入口和详情互斥。无正文的锁屏待办仅显示计数，不创建可批准的按钮。 */
export function rearLayer(s: PocketPetSnapshot, active: boolean, open: boolean, dock: boolean): RearLayer {
  if (!active) return 'none';
  if (s.pendingDecisions.length) return open ? 'decision' : 'teaser';
  if (pendingCount(s)) return 'count';
  if (s.voice.status !== 'idle') return 'voice';
  if (dock) return 'dock';
  if (s.events.coinDrop > 0 || s.events.poopCount > 0) return 'events';
  return hasLowStatWarning(s) ? 'warning' : 'pet';
}

export function pendingCount(s: PocketPetSnapshot): number {
  return isLite(s) ? s.pendingCount : s.pendingDecisions.length;
}

export function workProgress(agent: AgentBridgeStatus, now: number): string {
  if (!isWorking(agent)) return '';
  const start = agent.workStartedAt;
  const count = agent.activeCount + ' 项进行中';
  if (!start || start < 0 || now < start) return count;
  const minutes = Math.floor((now - start) / 60000);
  return count + (minutes ? ' · ' + minutes + ' 分钟' : ' · 刚开始');
}

// 完成和失败只对当前亮屏期间新收到的事件响应。唤醒、重连和高优先级操作不补播。
export class WorkCues {
  private readonly seen = new Set<string>();
  private wasWorking = false;

  observe(agent: AgentBridgeStatus, now: number, canPlay: boolean) {
    // WS 鉴权成功可能先于全量同步到达。必须确实见过运行态，才能播放结束动作。
    const previous = this.wasWorking;
    this.wasWorking = isWorking(agent);
    const event = agent.taskResult;
    if (!event || !event.id || this.seen.has(event.id)) return;
    this.seen.add(event.id);
    if (this.seen.size > 64) this.seen.delete(this.seen.values().next().value!);
    if (!previous || !agent.connected || !canPlay || !Number.isSafeInteger(event.at) ||
        now < event.at || now - event.at >= 8000) return;
    return event.state === 'completed' || event.state === 'error' ? event.state : undefined;
  }
}

/** 只编排动作，不派发 PetAction。下次演出前必须重新检查当前画面。 */
export class AmbientMotion {
  private timer?: number;
  private enabled = false;

  constructor(
    private readonly play: (kind: 'peek' | 'stretch' | 'bow') => void,
    private readonly cancel?: () => void,
  ) {}

  update(allowed: boolean, welcome = false): void {
    if (this.enabled === allowed && !welcome) return;
    this.stop();
    if (!allowed) return;
    this.enabled = true;
    this.schedule(welcome);
  }

  stop(): void {
    if (this.enabled) this.cancel?.();
    this.enabled = false;
    clearTimeout(this.timer);
    this.timer = undefined;
  }

  private schedule(welcome: boolean): void {
    this.timer = window.setTimeout(() => {
      if (!this.enabled) return;
      this.play(welcome ? 'peek' : Math.random() < 0.5 ? 'stretch' : 'bow');
      if (this.enabled) this.schedule(false);
    }, welcome ? 180 : 24000 + Math.floor(Math.random() * 21000));
  }
}
