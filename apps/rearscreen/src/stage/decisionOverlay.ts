import { requiresDecisionReview } from '@pocket-pet/engine';
import type { PendingDecision } from '@pocket-pet/protocol';

/** 渲染背屏决策浮层（支持普通二元、多选方案、高危两段错位 4s 确认与极高危强拦截） */
export function renderDecisionOverlayMarkup(params: {
  decision: PendingDecision;
  armedDecisionId: string | null;
  armedSecondsLeft: number;
}): string {
  const { decision, armedDecisionId, armedSecondsLeft } = params;
  const isHighRiskArmed =
    decision.riskLevel === 'high' &&
    armedDecisionId === decision.decisionId &&
    armedSecondsLeft > 0;

  const riskLabelMap: Record<PendingDecision['riskLevel'], string> = {
    low: '常规确认',
    medium: '中风险',
    high: decision.kind === 'choice' ? '高危 · 回主屏审阅' : isHighRiskArmed ? `二次确认 · ${armedSecondsLeft}s` : '高危 · 需二次确认',
    critical: '极高危 · 仅限主屏',
  };

  let controlsHtml = '';
  let armedTipHtml = '';
  if (requiresDecisionReview(decision)) {
    controlsHtml = `
      <div class="decision-actions">
        <button class="decision-btn" data-act="defer-decision"><span class="btn-label">回主屏查看</span></button>
      </div>
    `;
  } else if (decision.kind === 'choice' && decision.options && decision.options.length > 0) {
    const items = decision.options.map(
      (opt) => `
        <button class="choice-btn ${opt.recommended ? 'recommended' : ''}" data-act="select-option">
          <span></span>
          ${opt.recommended ? '<small style="color:#f3ae78">推荐</small>' : ''}
        </button>
      `,
    );
    controlsHtml = `<div class="choice-list">${items.join('')}</div>`;
  } else if (decision.riskLevel === 'high') {
    if (isHighRiskArmed) {
      // 错位交换确认热区：原右侧热区变为「取消」，左侧变为朱红「确认执行」，杜绝原地连点误批准且完全不触发系统长按
      armedTipHtml = `<div class="decision-armed-tip">再点左侧确认执行（${armedSecondsLeft}s 后取消）</div>`;
      controlsHtml = `
        <div class="decision-actions">
          <button class="decision-btn danger-armed" data-act="confirm-high-risk"><span class="btn-label">确认执行 (${armedSecondsLeft}s)</span></button>
          <button class="decision-btn" data-act="disarm-high-risk"><span class="btn-label">取消</span></button>
        </div>
      `;
    } else {
      controlsHtml = `
        <div class="decision-actions">
          <button class="decision-btn" data-act="deny-decision"><span class="btn-label">拒绝</span></button>
          <button class="decision-btn danger-outline" data-act="arm-high-risk"><span class="btn-label">准备批准</span></button>
        </div>
      `;
    }
  } else {
    controlsHtml = `
      <div class="decision-actions">
        <button class="decision-btn" data-act="deny-decision"><span class="btn-label">拒绝</span></button>
        <button class="decision-btn primary" data-act="approve-decision"><span class="btn-label">确认执行</span></button>
      </div>
    `;
  }

  return `
    <div class="decision-overlay" data-stop-prop="true">
      <div>
        <div class="decision-head">
          <span class="decision-source"></span>
          <span class="risk-pill ${['low','medium','high','critical'].find(r => r === decision.riskLevel) ?? 'critical'}">${riskLabelMap[decision.riskLevel]}</span>
        </div>
        <h2 class="decision-title"></h2>
        <p class="decision-summary"></p>
        ${armedTipHtml}
      </div>
      ${controlsHtml}
    </div>
  `;
}

/** 相同结构的决策可复用节点，每次渲染仍需重新绑定文本与原始 ID。 */
export function bindDecisionText(root: HTMLElement, decision: PendingDecision): void {
  const set = (selector: string, text: string) => {
    const el = root.querySelector(selector);
    if (el) el.textContent = text;
  };
  set('.decision-source', decision.source);
  set('.decision-title', decision.title);
  set('.decision-summary', decision.summary);
  root.querySelectorAll<HTMLElement>('.choice-btn').forEach((button, index) => {
    const option = decision.options![index]!;
    button.dataset.optionId = option.id;
    button.querySelector('span')!.textContent = option.label;
  });
}
