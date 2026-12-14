import type { DecisionResolution, PendingDecision } from '@pocket-pet/protocol';

const confirmationMs = 4000;

/** 用真实时钟限制确认窗口，决策的有效期仍由快照时钟决定（模拟器可独立推进）。 */
export class DecisionGuard {
  private armed: {
    id: string;
    createdAt: number;
    expiresAt: number;
    lastClock: number;
    end: number;
    monotonicEnd: number;
  } | null = null;

  clear(): void {
    this.armed = null;
  }

  arm(decision: PendingDecision, now: number): void {
    this.clear();
    if (decision.riskLevel !== 'high' || decision.kind !== 'approval' ||
        decision.expiresAt <= now || decision.createdAt > now) return;
    const start = Date.now();
    this.armed = {
      id: decision.decisionId, createdAt: decision.createdAt, expiresAt: decision.expiresAt,
      lastClock: start, end: start + confirmationMs,
      monotonicEnd: performance.now() + confirmationMs,
    };
  }

  secondsLeft(target: PendingDecision | undefined, now: number): number {
    const arm = this.armed;
    if (!arm) return 0;
    const clock = Date.now();
    // 系统时间覆盖睡眠，单调时钟防止两次观察之间的回拨延长有效期。
    const left = Math.min(arm.end - clock, arm.monotonicEnd - performance.now());
    if (clock < arm.lastClock || left <= 0 || !target || target.decisionId !== arm.id ||
        target.riskLevel !== 'high' || target.kind !== 'approval' ||
        target.createdAt !== arm.createdAt || target.expiresAt !== arm.expiresAt ||
        now < target.createdAt || now >= target.expiresAt) {
      this.clear();
      return 0;
    }
    arm.lastClock = clock;
    return Math.ceil(left / 1000);
  }

  /** 发送之前再次核对当前首项。一次准备最多提交一次。 */
  accept(target: PendingDecision | undefined, res: DecisionResolution, now: number): boolean {
    const confirmed = this.secondsLeft(target, now) > 0;
    this.clear();
    if (!target || target.decisionId !== res.decisionId || target.expiresAt <= now ||
        target.createdAt > now || res.resolvedAt >= target.expiresAt ||
        res.resolvedAt < target.createdAt) return false;
    if (res.outcome === 'deferred') return true;
    if (target.riskLevel === 'critical') return false;
    if (res.outcome === 'denied') return true;
    if (target.riskLevel === 'high') return confirmed && res.outcome === 'approved';
    if (target.kind === 'choice') {
      return res.outcome === 'selected' && !!target.options?.some(o => o.id === res.selectedOptionId);
    }
    return res.outcome === 'approved';
  }
}
