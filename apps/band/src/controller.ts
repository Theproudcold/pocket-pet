import type {
  BandDecisionLite,
  BandOutboundAction,
  BandSnapshotLite,
} from '@pocket-pet/protocol';

/** 高危决策两段错位确认有效期（毫秒），超时或息屏自动复位 */
export const HIGH_RISK_ARM_TTL_MS = 4000;

export type BandPageId = 'home' | 'care' | 'decision' | 'status';

export interface HighRiskArmState {
  decisionId: string;
  armedAt: number;
  expiresAt: number;
}

export interface BandActionAttemptResult {
  allowed: boolean;
  reason?: 'disconnected' | 'expired' | 'critical_forbidden' | 'high_risk_not_armed';
  action?: BandOutboundAction;
}

/**
 * 判断手环当前顶部决策在 nowMs 时刻是否仍有效。
 */
export function getActiveTopDecision(
  snapshot: BandSnapshotLite,
  nowMs: number
): BandDecisionLite | null {
  const top = snapshot.topDecision;
  if (!top) return null;
  if (top.expAt <= nowMs) return null;
  return top;
}

/**
 * 小米手环纯状态交互控制器：
 * - 统一管理高危两段错位 4 秒复位；
 * - 强制执行 critical 禁批与蓝牙断连保护；
 * - 零 DOM 依赖，供真机 Vela 端与桌面 1:1 模拟器共用并全量单测。
 */
export class BandInteractionController {
  private page: BandPageId = 'home';
  private highRiskArm: HighRiskArmState | null = null;
  private msgSeq = 0;

  getPage(): BandPageId {
    return this.page;
  }

  navigate(target: BandPageId): void {
    if (target !== 'decision') {
      this.resetHighRiskArm();
    }
    this.page = target;
  }

  /** 手环息屏或切出页面（onHide）时立即复位所有高危解锁态，防止误触残留 */
  onHide(): void {
    this.resetHighRiskArm();
  }

  resetHighRiskArm(): void {
    this.highRiskArm = null;
  }

  /** 返回当前仍然有效的高危二段确认态（超时自动清零） */
  getHighRiskArm(nowMs: number, decisionId?: string): HighRiskArmState | null {
    if (!this.highRiskArm) return null;
    if (nowMs < this.highRiskArm.armedAt || nowMs >= this.highRiskArm.expiresAt) {
      this.highRiskArm = null;
      return null;
    }
    if (decisionId && this.highRiskArm.decisionId !== decisionId) {
      this.highRiskArm = null;
      return null;
    }
    return this.highRiskArm;
  }

  /** 高危任务第一段点击：解锁 4 秒倒计时，按钮上下/左右错位 */
  armHighRisk(decision: BandDecisionLite, nowMs: number): HighRiskArmState | null {
    if (decision.risk !== 'high' || decision.kind !== 'approval' || decision.expAt <= nowMs) {
      return null;
    }
    this.highRiskArm = {
      decisionId: decision.id,
      armedAt: nowMs,
      expiresAt: nowMs + HIGH_RISK_ARM_TTL_MS,
    };
    return this.highRiskArm;
  }

  nextMessageId(nowMs: number): string {
    this.msgSeq += 1;
    return `${Math.round(nowMs)}_${this.msgSeq}`;
  }

  /**
   * 校验并构造决策拍板出站动作（始终绑定 resolvedFrom: 'band'）。
   */
  tryBuildDecisionAction(params: {
    snapshot: BandSnapshotLite;
    connected: boolean;
    outcome: 'approved' | 'denied' | 'selected' | 'deferred';
    selectedOptionId?: string;
    nowMs: number;
  }): BandActionAttemptResult {
    if (!params.connected) {
      this.resetHighRiskArm();
      return { allowed: false, reason: 'disconnected' };
    }

    const decision = getActiveTopDecision(params.snapshot, params.nowMs);
    if (!decision) {
      this.resetHighRiskArm();
      return { allowed: false, reason: 'expired' };
    }

    // 红线 1：极高危任务严禁从手环直接批准
    if (params.outcome !== 'deferred' && (decision.risk === 'critical' ||
        (decision.kind === 'choice' && decision.risk === 'high') ||
        (params.outcome === 'selected' && !decision.options?.some(o => o.id === params.selectedOptionId)) ||
        (decision.kind === 'choice' && params.outcome === 'approved'))) {
      this.resetHighRiskArm();
      return { allowed: false, reason: 'critical_forbidden' };
    }

    // 红线 2：高危任务批准前必须在 4 秒窗口内完成第一段解锁
    if (decision.risk === 'high' && params.outcome === 'approved') {
      const armed = this.getHighRiskArm(params.nowMs, decision.id);
      if (!armed) {
        return { allowed: false, reason: 'high_risk_not_armed' };
      }
    }

    this.resetHighRiskArm();
    return {
      allowed: true,
      action: {
        type: 'resolve_decision',
        resolution: {
          decisionId: decision.id,
          outcome: params.outcome,
          selectedOptionId: params.selectedOptionId,
          resolvedFrom: 'band',
          resolvedAt: Math.round(params.nowMs),
        },
      },
    };
  }
}
