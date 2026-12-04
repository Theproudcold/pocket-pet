import {
  DEFAULT_REAR_SCREEN_STYLE_MODE,
  REAR_SCREEN_STYLE_MODES,
  type PocketPetSnapshot,
  type RearScreenStyleMode,
} from '@pocket-pet/protocol';

export interface RearStatusSummary {
  text: string;
  tone: 'idle' | 'accent' | 'danger';
}

const STYLE_MODE_SET = new Set<string>(REAR_SCREEN_STYLE_MODES);

/** 归一化背屏视觉样式标识，缺省或未知值统一回退默认杂志留白 */
export function resolveRearStyleMode(raw?: string): RearScreenStyleMode {
  if (raw && STYLE_MODE_SET.has(raw)) {
    return raw as RearScreenStyleMode;
  }
  return DEFAULT_REAR_SCREEN_STYLE_MODE;
}

/** 任一核心指标处于低水位警戒或虚弱态时返回 true（与主屏门槛保持一致） */
export function hasLowStatWarning(snapshot: PocketPetSnapshot): boolean {
  const { hunger, hygiene, mood, health, isSick } = snapshot.stats;
  return isSick || hunger <= 45 || hygiene <= 45 || mood <= 35 || health <= 45;
}

/** 判定当前帧是否渲染四维状态条：AOD/编辑态一律隐藏；伴工看板常驻；其余仅速览或低水位浮现 */
export function shouldShowRearStatsStrip(params: {
  mode: RearScreenStyleMode;
  snapshot: PocketPetSnapshot;
  overlayAllowed: boolean;
  peekActive: boolean;
}): boolean {
  if (!params.overlayAllowed) return false;
  if (params.mode === 'companion') return true;
  return params.peekActive || hasLowStatWarning(params.snapshot);
}

/** 按模式格式化日期文案：角标与看板用紧凑形式，留白与翻页时钟保持舒展呼吸感 */
export function formatRearDate(nowMs: number, mode: RearScreenStyleMode): string {
  const dateObj = new Date(nowMs);
  const month = dateObj.getMonth() + 1;
  const day = dateObj.getDate();
  if (mode === 'zen' || mode === 'companion') {
    return `${month}月${day}日`;
  }
  return `${month} 月 ${day} 日`;
}

/** 生成去冗余后的背屏状态轻提示与语义色调 */
export function describeRearStatus(snapshot: PocketPetSnapshot): RearStatusSummary {
  if (snapshot.pendingDecisions.length > 0) {
    const hasHighOrCritical = snapshot.pendingDecisions.some(
      (item) => item.riskLevel === 'high' || item.riskLevel === 'critical',
    );
    return {
      text: `有 ${snapshot.pendingDecisions.length} 项待确认`,
      tone: hasHighOrCritical ? 'danger' : 'accent',
    };
  }
  if (snapshot.stats.isSick) {
    return { text: '有点虚弱 · 需要照料', tone: 'danger' };
  }
  if (snapshot.agentBridge.connected && snapshot.agentBridge.activeCount > 0) {
    return {
      text: snapshot.agentBridge.currentTaskSummary ?? '安静伴工中',
      tone: 'accent',
    };
  }
  if (snapshot.activity.type !== 'idle') {
    return {
      text: snapshot.activity.label ?? '日程进行中',
      tone: 'accent',
    };
  }
  if (snapshot.stats.hunger <= 35) {
    return { text: '肚子饿了', tone: 'accent' };
  }
  return { text: '静静陪着你', tone: 'idle' };
}

/** 生成 AOD 息屏极简轻提示：常态彻底清零留白，仅待拍板/虚弱/伴工时克制显露 */
export function describeRearAodStatus(snapshot: PocketPetSnapshot): RearStatusSummary {
  if (snapshot.pendingDecisions.length > 0) {
    const hasHighOrCritical = snapshot.pendingDecisions.some(
      (item) => item.riskLevel === 'high' || item.riskLevel === 'critical',
    );
    return {
      text: `有 ${snapshot.pendingDecisions.length} 项待确认`,
      tone: hasHighOrCritical ? 'danger' : 'accent',
    };
  }
  if (snapshot.stats.isSick) {
    return { text: '需要照料', tone: 'danger' };
  }
  if (snapshot.agentBridge.connected && snapshot.agentBridge.activeCount > 0) {
    return {
      text: snapshot.agentBridge.currentTaskSummary ?? '安静伴工中',
      tone: 'accent',
    };
  }
  return { text: '', tone: 'idle' };
}

/** 根据模式渲染时钟区结构：翻页模式拆分为机械双卡，其余模式输出紧凑文本 */
export function renderRearClockMarkup(time: string, mode: RearScreenStyleMode): string {
  if (mode !== 'flip') {
    return time;
  }
  const [rawHh = '00', rawMm = '00'] = time.split(':');
  const hh = /^\d{2}$/.test(rawHh) ? rawHh : rawHh.padStart(2, '0').slice(-2);
  const mm = /^\d{2}$/.test(rawMm) ? rawMm : rawMm.padStart(2, '0').slice(-2);
  return `<span class="flip-clock" aria-label="${hh}:${mm}"><span class="flip-card"><span class="flip-digits">${hh}</span></span><span class="flip-colon" aria-hidden="true"><span></span><span></span></span><span class="flip-card"><span class="flip-digits">${mm}</span></span></span>`;
}
