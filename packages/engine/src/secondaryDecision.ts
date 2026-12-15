import type { DecisionResolution, PendingDecision } from '@pocket-pet/protocol';

/** 副屏必须能完整展示所有选项及其区别，不能用截断后的文案代替原文。 */
export function requiresDecisionReview(decision: PendingDecision): boolean {
  if (!['low', 'medium', 'high'].includes(decision.riskLevel)) return true;
  if (decision.kind === 'approval') return false;
  if (decision.riskLevel === 'high' || decision.kind !== 'choice') return true;
  const options = decision.options ?? [];
  if (options.length < 2 || options.length > 3 || decision.diffPreview || decision.commandPreview) return true;
  if (options.some(o => typeof o?.label !== 'string' || typeof o.id !== 'string' || o.detail?.trim())) return true;
  const labels = options.map(o => o.label.trim().normalize('NFKC').replace(/\s+/gu, ' '));
  return options.some(o => !o.id.trim() || o.id.length > 128 || !o.label.trim() ||
    /[\r\n]/u.test(o.label) || [...o.label].length > 12) ||
    new Set(options.map(o => o.id)).size !== options.length ||
    new Set(labels).size !== options.length;
}

/** 本地确认手势由各端单独验证，这里只校验决策本身允许的结果。 */
export function acceptsDecisionOutcome(target: PendingDecision, res: DecisionResolution): boolean {
  if (res.outcome !== 'selected' && res.selectedOptionId !== undefined) return false;
  if (res.outcome === 'deferred') return true;
  if ((res.resolvedFrom === 'band' || res.resolvedFrom === 'rearscreen') &&
      requiresDecisionReview(target)) return false;
  if (res.outcome === 'denied') return true;
  return target.kind === 'approval' ? res.outcome === 'approved' :
    res.outcome === 'selected' && !!res.selectedOptionId &&
      target.options?.filter(o => o.id === res.selectedOptionId).length === 1;
}
