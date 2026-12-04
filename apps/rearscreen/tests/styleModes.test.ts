import { describe, expect, it } from 'vitest';
import { createInitialSnapshot } from '@pocket-pet/engine';
import {
  describeRearAodStatus,
  describeRearStatus,
  formatRearDate,
  hasLowStatWarning,
  renderRearClockMarkup,
  resolveRearStyleMode,
  shouldShowRearStatsStrip,
} from '../src/stage/styleModes.js';

describe('背屏多样式模式与 $ux-polish 规则', () => {
  it('resolveRearStyleMode 对缺省与非法值安全回退为 editorial', () => {
    expect(resolveRearStyleMode(undefined)).toBe('editorial');
    expect(resolveRearStyleMode('')).toBe('editorial');
    expect(resolveRearStyleMode('legacy_unknown')).toBe('editorial');
    expect(resolveRearStyleMode('editorial')).toBe('editorial');
    expect(resolveRearStyleMode('zen')).toBe('zen');
    expect(resolveRearStyleMode('companion')).toBe('companion');
    expect(resolveRearStyleMode('flip')).toBe('flip');
  });

  it('shouldShowRearStatsStrip 遵守按需留白与伴工看板常驻、AOD 强隐藏约束', () => {
    const base = createInitialSnapshot(1_700_000_000_000);
    const healthy = {
      ...base,
      stats: { ...base.stats, hunger: 80, hygiene: 80, mood: 80, health: 90, isSick: false },
    };
    const hungry = {
      ...healthy,
      stats: { ...healthy.stats, hunger: 40 },
    };

    // 非 companion 模式常态健康下隐藏四维条
    expect(
      shouldShowRearStatsStrip({ mode: 'editorial', snapshot: healthy, overlayAllowed: true, peekActive: false }),
    ).toBe(false);
    expect(
      shouldShowRearStatsStrip({ mode: 'zen', snapshot: healthy, overlayAllowed: true, peekActive: false }),
    ).toBe(false);
    expect(
      shouldShowRearStatsStrip({ mode: 'flip', snapshot: healthy, overlayAllowed: true, peekActive: false }),
    ).toBe(false);

    // 伴工看板模式在允许浮层时常驻展示
    expect(
      shouldShowRearStatsStrip({ mode: 'companion', snapshot: healthy, overlayAllowed: true, peekActive: false }),
    ).toBe(true);

    // 低水位预警或 3.5s peek 时在所有模式下浮现
    expect(hasLowStatWarning(hungry)).toBe(true);
    expect(
      shouldShowRearStatsStrip({ mode: 'editorial', snapshot: hungry, overlayAllowed: true, peekActive: false }),
    ).toBe(true);
    expect(
      shouldShowRearStatsStrip({ mode: 'zen', snapshot: healthy, overlayAllowed: true, peekActive: true }),
    ).toBe(true);

    // AOD 或壁纸编辑态（overlayAllowed=false）一律强制隐藏
    expect(
      shouldShowRearStatsStrip({ mode: 'companion', snapshot: hungry, overlayAllowed: false, peekActive: true }),
    ).toBe(false);
  });

  it('renderRearClockMarkup 在翻页模式下输出机械双卡结构并兼容边界文本', () => {
    expect(renderRearClockMarkup('09:41', 'editorial')).toBe('09:41');
    expect(renderRearClockMarkup('09:41', 'zen')).toBe('09:41');
    expect(renderRearClockMarkup('09:41', 'companion')).toBe('09:41');

    const flipHtml = renderRearClockMarkup('09:41', 'flip');
    expect(flipHtml).toContain('class="flip-clock"');
    expect(flipHtml).toContain('<span class="flip-digits">09</span>');
    expect(flipHtml).toContain('<span class="flip-digits">41</span>');
    expect(flipHtml).toContain('aria-label="09:41"');

    const fallbackFlip = renderRearClockMarkup('9:5', 'flip');
    expect(fallbackFlip).toContain('<span class="flip-digits">09</span>');
    expect(fallbackFlip).toContain('<span class="flip-digits">05</span>');
  });

  it('describeRearStatus 与 formatRearDate 按状态与模式生成去冗余短文案', () => {
    const base = createInitialSnapshot(1_700_000_000_000);
    expect(describeRearStatus(base)).toEqual({ text: '静静陪着你', tone: 'idle' });

    const starving = {
      ...base,
      stats: { ...base.stats, hunger: 30 },
    };
    expect(describeRearStatus(starving)).toEqual({ text: '肚子饿了', tone: 'accent' });

    const withHighDecision = {
      ...base,
      pendingDecisions: [
        {
          decisionId: 'd-1',
          source: 'Codex',
          kind: 'approval' as const,
          riskLevel: 'high' as const,
          title: '推送分支？',
          summary: '待确认',
          createdAt: 1_700_000_000_000,
          expiresAt: 1_700_000_600_000,
        },
      ],
    };
    expect(describeRearStatus(withHighDecision)).toEqual({
      text: '有 1 项待确认',
      tone: 'danger',
    });

    const ts = new Date(2026, 2, 8, 9, 41).getTime();
    expect(formatRearDate(ts, 'editorial')).toBe('3 月 8 日');
    expect(formatRearDate(ts, 'flip')).toBe('3 月 8 日');
    expect(formatRearDate(ts, 'zen')).toBe('3月8日');
    expect(formatRearDate(ts, 'companion')).toBe('3月8日');
  });

  it('describeRearAodStatus 在息屏常态清零留白，仅在待拍板/虚弱/伴工时显露精简提示', () => {
    const base = createInitialSnapshot(1_700_000_000_000);
    expect(describeRearAodStatus(base)).toEqual({ text: '', tone: 'idle' });

    const hungryNotSick = {
      ...base,
      stats: { ...base.stats, hunger: 30, isSick: false },
    };
    expect(describeRearAodStatus(hungryNotSick)).toEqual({ text: '', tone: 'idle' });

    const sick = {
      ...base,
      stats: { ...base.stats, isSick: true, health: 22 },
    };
    expect(describeRearAodStatus(sick)).toEqual({ text: '需要照料', tone: 'danger' });

    const working = {
      ...base,
      agentBridge: {
        connected: true,
        activeCount: 1,
        currentTaskSummary: 'Codex 运行测试中',
        earnedCoinsThisSession: 5,
        updatedAt: 1_700_000_000_000,
      },
    };
    expect(describeRearAodStatus(working)).toEqual({
      text: 'Codex 运行测试中',
      tone: 'accent',
    });

    const withDecision = {
      ...working,
      pendingDecisions: [
        {
          decisionId: 'd-aod',
          source: 'Codex',
          kind: 'approval' as const,
          riskLevel: 'high' as const,
          title: '合并？',
          summary: '待确认',
          createdAt: 1_700_000_000_000,
          expiresAt: 1_700_000_600_000,
        },
      ],
    };
    expect(describeRearAodStatus(withDecision)).toEqual({
      text: '有 1 项待确认',
      tone: 'danger',
    });
  });
});
