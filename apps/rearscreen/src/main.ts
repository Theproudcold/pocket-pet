import './styles.css';
import {
  EVOLUTION_PATH_LABELS,
  RIVE_STAGE_INDEX,
  type EvolutionPath,
  type PendingDecision,
  type PetStage,
  type PocketPetSnapshot,
} from '@pocket-pet/protocol';
import { createRearScreenBridge, SimulatorBridge } from './bridge.js';
import {
  COMBO_BADGE_MIN_COUNT,
  comboCelebrationFor,
  comboTierFor,
  comboWindowMsFor,
  shouldSettlePetTap,
  type ComboCelebration,
} from './combo.js';
import {
  rearComboHapticFor,
  triggerRearHaptic,
  type RearHapticKind,
  type RearHapticTelemetry,
} from './haptics.js';
import {
  buildRiveInputs,
  PlaceholderPetRenderer,
  type PetFaceOverride,
  type PetReactionKind,
} from './petCanvas.js';

/** 高危决策背屏两段错位二次确认有效窗口（秒，完全避开小米背屏长按切壁纸冲突） */
const HIGH_RISK_ARM_WINDOW_SEC = 4;

interface UiState {
  dockOpen: boolean;
  decisionOpen: boolean;
  editMode: boolean;
  statsPeek: boolean;
  armedDecisionId: string | null;
  armedSecondsLeft: number;
  faceOverride: PetFaceOverride;
  showCutout: boolean;
  showSafeZone: boolean;
  promotionText: string | null;
  aodMode: boolean;
  aodShiftX: number;
  aodShiftY: number;
  lookX: number;
  lookY: number;
}

const ui: UiState = {
  dockOpen: false,
  decisionOpen: false,
  editMode: false,
  statsPeek: false,
  armedDecisionId: null,
  armedSecondsLeft: 0,
  faceOverride: null,
  showCutout: true,
  showSafeZone: false,
  promotionText: null,
  aodMode: false,
  aodShiftX: 0,
  aodShiftY: 0,
  lookX: 0,
  lookY: 0,
};

const bridge = createRearScreenBridge();
let renderer: PlaceholderPetRenderer | null = null;
let dockAutoHideTimer: number | null = null;
let highRiskArmTimer: number | null = null;
let faceOverrideTimer: number | null = null;
let lookResetTimer: number | null = null;
let statsPeekTimer: number | null = null;
let lastHaptic: RearHapticTelemetry | null = null;
let rearComboCount = 0;
let rearComboTimer: number | null = null;
let rearComboDeadlineMs = 0;
let lastPetGestureAt = 0;
let promotionCueTimer: number | null = null;

const STAGE_LABELS: Record<PetStage, string> = {
  egg: '暖釉瓷蛋',
  baby: '初生雏雀',
  teen: '少年团雀',
  adult: '成年窑变',
};

const TIER_LABELS = ['初成', '釉华', '器灵', '传世'] as const;

interface RearFxOptions {
  originPctX?: number;
  originPctY?: number;
  sparkCount?: number;
  comboTier?: number;
}

// 屏蔽 WebView 原生长按菜单，避免干扰背屏短按与系统壁纸编辑态
window.addEventListener('contextmenu', (e) => {
  e.preventDefault();
});

function clearHighRiskArmState(playCancelHaptic = false): void {
  const wasArmed = ui.armedDecisionId !== null;
  if (highRiskArmTimer !== null) {
    window.clearInterval(highRiskArmTimer);
    highRiskArmTimer = null;
  }
  ui.armedDecisionId = null;
  ui.armedSecondsLeft = 0;
  if (playCancelHaptic && wasArmed) {
    emitRearFx('decision_deny');
  }
}

function armHighRiskDecision(decisionId: string): void {
  clearHighRiskArmState(false);
  ui.armedDecisionId = decisionId;
  ui.armedSecondsLeft = HIGH_RISK_ARM_WINDOW_SEC;
  emitRearFx('hold_50');
  render(bridge.getSnapshot(), bridge.getNowMs());

  highRiskArmTimer = window.setInterval(() => {
    ui.armedSecondsLeft -= 1;
    if (ui.armedSecondsLeft <= 0) {
      clearHighRiskArmState(false);
    }
    render(bridge.getSnapshot(), bridge.getNowMs());
  }, 1000);
}

function emitRearFx(
  hapticKind: RearHapticKind,
  floatText?: string,
  options: RearFxOptions = {},
): void {
  lastHaptic = triggerRearHaptic(hapticKind, bridge.isMamlRuntime);
  const telemetryEl = document.getElementById('hapticTelemetry');
  if (telemetryEl && lastHaptic) {
    telemetryEl.textContent = `${lastHaptic.label} [${lastHaptic.timelineMs.join(', ')}ms]`;
  }
  const fxLayer = document.getElementById('rearFxLayer');
  if (!fxLayer) return;

  const originX = options.originPctX ?? 50;
  const originY = options.originPctY ?? 50;

  const ripple = document.createElement('div');
  ripple.className = 'rear-ripple';
  ripple.style.left = `${originX.toFixed(1)}%`;
  ripple.style.top = `${originY.toFixed(1)}%`;
  fxLayer.appendChild(ripple);
  window.setTimeout(() => ripple.remove(), 660);

  const comboTier = options.comboTier ?? 1;
  // T3 起追加外圈暖金扩散波纹，增强高连击冲击张力
  if (comboTier >= 3) {
    const outerRipple = document.createElement('div');
    outerRipple.className = 'rear-ripple secondary';
    outerRipple.style.left = `${originX.toFixed(1)}%`;
    outerRipple.style.top = `${originY.toFixed(1)}%`;
    fxLayer.appendChild(outerRipple);
    window.setTimeout(() => outerRipple.remove(), 780);
  }

  const sparkCount = options.sparkCount ?? 0;
  for (let i = 0; i < sparkCount; i += 1) {
    const spark = document.createElement('div');
    spark.className = comboTier >= 2 && i % 3 === 0 ? 'rear-spark star' : 'rear-spark';
    const angle = (Math.PI * 2 * i) / sparkCount - Math.PI / 2 + (Math.random() - 0.5) * 0.4;
    const distance = 46 + comboTier * 8 + Math.random() * 32;
    spark.style.left = `${originX.toFixed(1)}%`;
    spark.style.top = `${originY.toFixed(1)}%`;
    spark.style.setProperty('--dx', `${(Math.cos(angle) * distance).toFixed(1)}px`);
    spark.style.setProperty('--dy', `${(Math.sin(angle) * distance - 14).toFixed(1)}px`);
    fxLayer.appendChild(spark);
    window.setTimeout(() => spark.remove(), 760);
  }

  if (floatText) {
    const note = document.createElement('div');
    note.className = 'rear-float-note';
    note.textContent = floatText;
    fxLayer.appendChild(note);
    window.setTimeout(() => note.remove(), 900);
  }
}

/** 连击角标是否允许显示：仅常态舞台，AOD / 壁纸编辑 / 决策浮层下彻底隐藏 */
function isRearComboHudAllowed(): boolean {
  return !ui.aodMode && !ui.editMode && !ui.decisionOpen;
}

function clearRearComboTimeout(): void {
  if (rearComboTimer !== null) {
    window.clearTimeout(rearComboTimer);
    rearComboTimer = null;
  }
}

/** 干净复位连击：断连超时、进入 AOD / 编辑态 / 决策浮层时统一调用 */
function resetRearCombo(): void {
  clearRearComboTimeout();
  const endedCount = rearComboCount;
  rearComboCount = 0;
  rearComboDeadlineMs = 0;
  updateRearComboHud();
  if (endedCount > 0) {
    // 延迟到当前渲染栈之外，避免 dispatch → 快照回调 → 重入 render
    window.setTimeout(() => flushRearComboRecord(endedCount), 0);
  }
}

/** 派发一次携带当前击数的 pet_tap，返回本次获得的里程碑金币（0 表示普通击数） */
function dispatchRearTap(comboCount: number): number {
  const coinsBefore = bridge.getSnapshot().pet.coins;
  // 单次轻点不算「连击」，仅在 ×2 起携带 comboCount，避免把历史最高连击记成 1
  bridge.dispatch(
    comboCount >= COMBO_BADGE_MIN_COUNT
      ? { type: 'pet_tap', comboCount }
      : { type: 'pet_tap' },
  );
  return bridge.getSnapshot().pet.coins - coinsBefore;
}

/** 一轮连击结束：仅在刷新历史最高纪录且尚未结算时补一次 pet_tap，落盘历史最高连击 */
function flushRearComboRecord(count: number): void {
  if (count < COMBO_BADGE_MIN_COUNT) return;
  const recorded = bridge.getSnapshot().pet.maxTapCombo ?? 0;
  if (count <= recorded) return;
  bridge.dispatch({ type: 'pet_tap', comboCount: count });
  render(bridge.getSnapshot(), bridge.getNowMs());
}

/** 按当前击数刷新动态窗口与绝对截止时刻（供倒计时条按剩余时间续画） */
function scheduleRearComboTimeout(count: number): void {
  clearRearComboTimeout();
  const windowMs = comboWindowMsFor(count);
  rearComboDeadlineMs = performance.now() + windowMs;
  rearComboTimer = window.setTimeout(() => {
    rearComboTimer = null;
    const endedCount = rearComboCount;
    rearComboCount = 0;
    rearComboDeadlineMs = 0;
    flushRearComboRecord(endedCount);
    render(bridge.getSnapshot(), bridge.getNowMs());
  }, windowMs);
}

/** 生成连击角标初始 DOM（只在全量 render 时拼进页面，连点过程绝不重建） */
function renderComboHudMarkup(): string {
  const visible =
    isRearComboHudAllowed() && rearComboCount >= COMBO_BADGE_MIN_COUNT;
  const tier = comboTierFor(rearComboCount);
  return `
    <div class="rear-combo-hud tier-${tier}${visible ? ' visible' : ''}" id="rearComboHud">
      <span class="rear-combo-count" data-count="${rearComboCount}">${visible ? `×${rearComboCount}` : ''}</span>
      <span class="rear-combo-bar"><span class="rear-combo-bar-fill"></span></span>
    </div>
  `;
}

/**
 * 局部刷新连击角标：只改独立 `#rearComboHud` 节点的文案、档位与倒计时条，
 * 绝不执行 root.innerHTML 全量重建，避免冲掉连击动画与真机闪烁。
 *
 * @param forcePop 结算 / 庆祝击数触发过全量重建时，强制在新节点上重放一次过冲弹跳
 */
function updateRearComboHud(forcePop = false): void {
  const hud = document.getElementById('rearComboHud');
  if (!hud) return;

  const visible =
    isRearComboHudAllowed() && rearComboCount >= COMBO_BADGE_MIN_COUNT;
  const tier = comboTierFor(rearComboCount);
  hud.className = `rear-combo-hud tier-${tier}${visible ? ' visible' : ''}`;
  // 舞台柔光晕随连击档位克制增亮（T5 交由 CSS 做暖金呼吸）
  hud.parentElement?.setAttribute(
    'data-combo-tier',
    visible ? String(tier) : '0',
  );

  const countEl = hud.querySelector<HTMLElement>('.rear-combo-count');
  if (countEl) {
    const countChanged = countEl.dataset.count !== String(rearComboCount);
    countEl.dataset.count = String(rearComboCount);
    countEl.textContent = visible ? `×${rearComboCount}` : '';
    if (visible && (countChanged || forcePop)) {
      // 奇偶击交替 ±4° 微摆，方向通过 CSS 变量交给关键帧
      countEl.style.setProperty(
        '--combo-wobble',
        rearComboCount % 2 === 0 ? '4deg' : '-4deg',
      );
      // 只有真正点击（或结算后重建）才重放过冲弹跳，表情恢复等无关重建不误触发
      countEl.classList.remove('pop');
      void countEl.offsetWidth;
      countEl.classList.add('pop');
    }
  }

  const fill = hud.querySelector<HTMLElement>('.rear-combo-bar-fill');
  if (fill) {
    // 以绝对截止时刻计算剩余窗口，全量重建后也不会凭空延长连击时间
    if (visible && fill.dataset.deadline !== String(rearComboDeadlineMs)) {
      fill.dataset.deadline = String(rearComboDeadlineMs);
      const remainingMs = Math.max(0, rearComboDeadlineMs - performance.now());
      fill.style.animation = 'none';
      void fill.offsetWidth;
      fill.style.animation = `comboBarDrain ${remainingMs.toFixed(0)}ms linear forwards`;
    } else if (!visible) {
      delete fill.dataset.deadline;
      fill.style.animation = 'none';
    }
  }
}

function setTemporaryFace(face: PetFaceOverride, durationMs: number): void {  ui.faceOverride = face;
  if (faceOverrideTimer !== null) {
    window.clearTimeout(faceOverrideTimer);
  }
  faceOverrideTimer = window.setTimeout(() => {
    ui.faceOverride = null;
    faceOverrideTimer = null;
    render(bridge.getSnapshot(), bridge.getNowMs());
  }, durationMs);
}

function scheduleLookReset(): void {
  if (lookResetTimer !== null) {
    window.clearTimeout(lookResetTimer);
  }
  lookResetTimer = window.setTimeout(() => {
    ui.lookX = 0;
    ui.lookY = 0;
    renderer?.setLook(0, 0);
    lookResetTimer = null;
  }, 1800);
}

function toggleStatsPeek(): void {
  ui.statsPeek = !ui.statsPeek;
  if (statsPeekTimer !== null) {
    window.clearTimeout(statsPeekTimer);
    statsPeekTimer = null;
  }
  if (ui.statsPeek) {
    statsPeekTimer = window.setTimeout(() => {
      ui.statsPeek = false;
      statsPeekTimer = null;
      render(bridge.getSnapshot(), bridge.getNowMs());
    }, 3500);
  }
  render(bridge.getSnapshot(), bridge.getNowMs());
  emitRearFx('hold_25');
}

function formatStatsPeekLine(snapshot: PocketPetSnapshot): string {
  return `LV.${snapshot.pet.level} · 饱 ${snapshot.stats.hunger} · 洁 ${snapshot.stats.hygiene} · 乐 ${snapshot.stats.mood}`;
}

if (bridge.isMamlRuntime) {
  document.body.classList.add('maml-mode');
  // 真机物理双摄已位于背屏左侧，关闭模拟遮罩避免重复绘制
  ui.showCutout = false;
  window.__setAod = (flag: number | boolean) => {
    const entering = Boolean(flag) && bridge.getSnapshot().calibration.aodEnabled;
    ui.aodMode = entering;
    ui.dockOpen = false;
    ui.decisionOpen = false;
    clearHighRiskArmState(false);
    if (entering) {
      ui.editMode = false;
      // 每次进入 AOD 随机 ±6px 平移防 OLED 烧屏
      ui.aodShiftX = Math.floor(Math.random() * 13) - 6;
      ui.aodShiftY = Math.floor(Math.random() * 13) - 6;
    } else {
      ui.aodShiftX = 0;
      ui.aodShiftY = 0;
    }
    render(bridge.getSnapshot(), bridge.getNowMs());
  };
  window.__setEditMode = (flag: number | boolean) => {
    const entering = Boolean(flag);
    ui.editMode = entering;
    if (entering) {
      // 小米系统长按切入壁纸编辑/切换态时，自动收起一切交互浮层并清空高危预备态
      ui.dockOpen = false;
      ui.decisionOpen = false;
      clearHighRiskArmState(false);
    }
    render(bridge.getSnapshot(), bridge.getNowMs());
  };
}

function formatClock(nowMs: number): { time: string; date: string } {
  const dateObj = new Date(nowMs);
  const hh = String(dateObj.getHours()).padStart(2, '0');
  const mm = String(dateObj.getMinutes()).padStart(2, '0');
  const month = dateObj.getMonth() + 1;
  const day = dateObj.getDate();
  return { time: `${hh}:${mm}`, date: `${month} 月 ${day} 日` };
}

function describeStatusLine(snapshot: PocketPetSnapshot): string {
  if (snapshot.pendingDecisions.length > 0) {
    return `${snapshot.pet.name} 等你拍板 · ${snapshot.pendingDecisions.length} 项待办`;
  }
  if (snapshot.stats.isSick) {
    return `${snapshot.pet.name} 有点虚弱 · 需要照料`;
  }
  if (snapshot.agentBridge.connected && snapshot.agentBridge.activeCount > 0) {
    return snapshot.agentBridge.currentTaskSummary ?? '正在安静伴工中';
  }
  if (snapshot.activity.type !== 'idle') {
    return snapshot.activity.label ?? '外出日程进行中';
  }
  if (snapshot.stats.hunger <= 35) {
    return `${snapshot.pet.name} 肚子饿了`;
  }
  return `${snapshot.pet.name} 状态正好`;
}

function scheduleDockAutoHide(): void {
  if (dockAutoHideTimer !== null) {
    window.clearTimeout(dockAutoHideTimer);
  }
  dockAutoHideTimer = window.setTimeout(() => {
    ui.dockOpen = false;
    render(bridge.getSnapshot(), bridge.getNowMs());
  }, 6000);
}

function renderDecisionOverlay(decision: PendingDecision): string {
  const isHighRiskArmed =
    decision.riskLevel === 'high' &&
    ui.armedDecisionId === decision.decisionId &&
    ui.armedSecondsLeft > 0;

  const riskLabelMap: Record<PendingDecision['riskLevel'], string> = {
    low: '常规确认',
    medium: '中风险',
    high: isHighRiskArmed ? `二次确认 · ${ui.armedSecondsLeft}s` : '高危 · 需二次确认',
    critical: '极高危 · 强制主屏',
  };

  let controlsHtml = '';
  let armedTipHtml = '';
  if (decision.riskLevel === 'critical') {
    controlsHtml = `
      <div class="decision-actions">
        <button class="decision-btn" data-act="defer-decision"><span class="btn-label">稍后在主屏审阅完整 Diff</span></button>
      </div>
    `;
  } else if (decision.kind === 'choice' && decision.options && decision.options.length > 0) {
    const items = decision.options.slice(0, 3).map(
      (opt) => `
        <button class="choice-btn ${opt.recommended ? 'recommended' : ''}" data-act="select-option" data-option-id="${opt.id}">
          <span>${opt.label}</span>
          ${opt.recommended ? '<small style="color:#f3ae78">推荐</small>' : ''}
        </button>
      `,
    );
    controlsHtml = `<div class="choice-list">${items.join('')}</div>`;
  } else if (decision.riskLevel === 'high') {
    if (isHighRiskArmed) {
      // 错位交换确认热区：原右侧热区变为「取消」，左侧变为朱红「确认执行」，杜绝原地连点误批准且完全不触发系统长按
      armedTipHtml = `<div class="decision-armed-tip">按钮已错位防误触：请点击左侧朱红按钮最终批准（${ui.armedSecondsLeft}s 后自动取消）</div>`;
      controlsHtml = `
        <div class="decision-actions">
          <button class="decision-btn danger-armed" data-act="confirm-high-risk"><span class="btn-label">确认执行 (${ui.armedSecondsLeft}s)</span></button>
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
          <span>${decision.source}</span>
          <span class="risk-pill ${decision.riskLevel}">${riskLabelMap[decision.riskLevel]}</span>
        </div>
        <h2 class="decision-title">${decision.title}</h2>
        <p class="decision-summary">${decision.summary}</p>
        ${armedTipHtml}
      </div>
      ${controlsHtml}
    </div>
  `;
}

function render(snapshot: PocketPetSnapshot, nowMs: number): void {
  const root = document.getElementById('app');
  if (!root) return;

  const { time, date } = formatClock(nowMs);
  const activeDecision = snapshot.pendingDecisions[0];
  if (!activeDecision) {
    ui.decisionOpen = false;
    clearHighRiskArmState(false);
  } else if (ui.armedDecisionId && ui.armedDecisionId !== activeDecision.decisionId) {
    clearHighRiskArmState(false);
  }

  const riveInputs = buildRiveInputs({
    expression: snapshot.expression,
    stage: snapshot.pet.stage,
    isDarkCanvas: true,
    isAod: ui.aodMode,
    lookX: ui.lookX,
    lookY: ui.lookY,
    evolutionPath: snapshot.pet.evolutionPath,
    ascensionTier: snapshot.pet.ascensionTier,
    accessories: snapshot.pet.accessories,
  });

  const cal = snapshot.calibration;
  if (!cal.aodEnabled && ui.aodMode) {
    ui.aodMode = false;
  }
  // 实时同步主屏「硬件延伸」校准参数（offsetX / offsetY / preset / aodEnabled）
  const tx = cal.offsetX + (ui.aodMode ? ui.aodShiftX : 0);
  const ty = cal.offsetY + (ui.aodMode ? ui.aodShiftY : 0);
  const stageTransform = `translate(${tx}px, ${ty}px)`;
  // 真机 MAML WebView 的 CSS 视口为物理分辨率除以 DPR（如 904×572 -> ~321×203），按实际可视视口满屏等比铺满
  const vw = Math.max(document.documentElement.clientWidth || 0, window.innerWidth || 0);
  const vh = Math.max(document.documentElement.clientHeight || 0, window.innerHeight || 0);
  const scaleX = vw > 0 ? vw / cal.canvasWidth : 1;
  const scaleY = vh > 0 ? vh / cal.canvasHeight : 1;
  const mamlScaleStyle = bridge.isMamlRuntime
    ? `transform-origin:top left;transform:scale(${scaleX.toFixed(5)}, ${scaleY.toFixed(5)});border-radius:0;`
    : `border-radius:${cal.cornerRadius}px;`;

  const overlayAllowed = !ui.aodMode && !ui.editMode;
  // AOD 息屏 / 系统壁纸编辑 / 决策浮层打开时，立刻干净复位连击角标
  if ((!overlayAllowed || ui.decisionOpen) &&
      (rearComboCount > 0 || rearComboTimer !== null)) {
    resetRearCombo();
  }
  const microDrops: string[] = [];
  if (overlayAllowed && snapshot.events.poopCount > 0) {
    microDrops.push(
      `<button class="micro-pill" data-act="clean">待清理 ×${snapshot.events.poopCount}</button>`,
    );
  }
  if (overlayAllowed && snapshot.events.coinDrop > 0) {
    microDrops.push(
      `<button class="micro-pill" data-act="collect_coins">拾取 +${snapshot.events.coinDrop} 金币</button>`,
    );
  }

  const voiceVisible = overlayAllowed && snapshot.voice.status !== 'idle';
  const teaserVisible = overlayAllowed && !ui.dockOpen && !ui.decisionOpen && !voiceVisible && Boolean(activeDecision);
  const dockVisible = overlayAllowed && ui.dockOpen && !ui.decisionOpen && !voiceVisible;

  root.innerHTML = `
    <div class="workbench">
      <div class="stage-column">
        <div class="stage-header">
          <h1>小米 17 Pro 妙享背屏 · 1:1 交互模拟器</h1>
          <span class="stage-meta">${cal.canvasWidth} × ${cal.canvasHeight} · R=${cal.cornerRadius} · 避让区 ${cal.cutoutWidth}px</span>
        </div>

        <div class="rear-bezel" style="border-radius: ${cal.cornerRadius + 12}px">
          <div
            class="rear-canvas ${ui.aodMode ? 'aod-mode' : ''}"
            id="rearCanvas"
            style="width:${cal.canvasWidth}px;height:${cal.canvasHeight}px;${mamlScaleStyle}"
          >
            ${
              ui.showCutout
                ? `
                  <div class="camera-cutout" style="width:${cal.cutoutWidth}px">
                    <div class="lens top"></div>
                    <div class="lens bottom"></div>
                  </div>
                `
                : ''
            }
            <div class="safe-zone-guide ${ui.showSafeZone ? 'visible' : ''}" style="left:${cal.cutoutWidth + 16}px"></div>

            <div class="stage-content" style="left:${cal.cutoutWidth + 16}px;transform:${stageTransform}">
              ${microDrops.length > 0 ? `<div class="micro-drop-bar">${microDrops.join('')}</div>` : ''}

              <div class="hero-row">
                <div class="pet-slot" id="petSlot">
                  <div class="ambient-glow ${ui.promotionText && overlayAllowed ? 'promotion-glow' : ''}"></div>
                  <div id="petArtMount"></div>
                  <div class="rear-fx-layer" id="rearFxLayer"></div>
                  ${renderComboHudMarkup()}
                </div>

                <div class="clock-block" id="clockBlock">
                  <div class="clock-time">${time}</div>
                  <div class="clock-date">${date}</div>
                  <div class="clock-status ${ui.statsPeek && overlayAllowed ? 'stats-peek' : ''}">
                    ${ui.statsPeek && overlayAllowed ? formatStatsPeekLine(snapshot) : describeStatusLine(snapshot)}
                  </div>
                  ${
                    overlayAllowed && !ui.decisionOpen && ui.promotionText
                      ? `<div class="promotion-toast">${ui.promotionText}</div>`
                      : ''
                  }
                  ${
                    teaserVisible && activeDecision
                      ? `
                        <button class="decision-teaser" data-act="open-decision">
                          <span class="amber-dot ${activeDecision.riskLevel === 'high' || activeDecision.riskLevel === 'critical' ? 'danger' : ''}"></span>
                          <span>${activeDecision.source} · 待拍板</span>
                        </button>
                      `
                      : ''
                  }
                </div>
              </div>

              ${
                dockVisible
                  ? `
                    <div class="care-dock" data-stop-prop="true">
                      <button class="care-btn" data-act="feed">喂食<small>剩余 ${snapshot.inventory.food}</small></button>
                      <button class="care-btn" data-act="clean">清洁<small>清洁 ${snapshot.stats.hygiene}</small></button>
                      <button class="care-btn" data-act="${snapshot.stats.isSick ? 'medicine' : 'work'}">
                        ${snapshot.stats.isSick ? '用药' : '打工'}
                        <small>${snapshot.stats.isSick ? `剩余 ${snapshot.inventory.medicine}` : snapshot.activity.type === 'working' ? '进行中' : '2h 挂机'}</small>
                      </button>
                      <button class="care-btn" data-act="close-dock">收起<small>返回常态</small></button>
                    </div>
                  `
                  : ''
              }

              ${
                voiceVisible
                  ? `
                    <div class="voice-banner" data-stop-prop="true">
                      <span class="voice-text">${snapshot.voice.replyText ?? snapshot.voice.transcript ?? '正在聆听…'}</span>
                      <span class="voice-route-tag">${snapshot.voice.route === 'mac_mic' ? 'Mac 麦 · 静音字幕' : '本机麦'}</span>
                    </div>
                  `
                  : ''
              }

              ${overlayAllowed && ui.decisionOpen && activeDecision ? renderDecisionOverlay(activeDecision) : ''}
            </div>
          </div>
        </div>
      </div>

      ${renderSidebar(snapshot, riveInputs)}
    </div>
  `;

  // 挂载宠物渲染器（写入独立的 petArtMount，保留 ambient-glow 与 rearFxLayer）
  const petArtMount = document.getElementById('petArtMount');
  if (petArtMount) {
    renderer = new PlaceholderPetRenderer(
      petArtMount,
      riveInputs,
      snapshot.expression,
      overlayAllowed ? ui.faceOverride : null,
    );
  }

  bindInteractions(snapshot, activeDecision);

  // 全量重建后让角标沿用绝对截止时刻续画倒计时，避免重建时被凭空延长
  updateRearComboHud();
}

function renderSidebar(
  snapshot: PocketPetSnapshot,
  riveInputs: ReturnType<typeof buildRiveInputs>,
): string {
  const isSim = bridge instanceof SimulatorBridge;
  if (!isSim) return '';

  return `
    <aside class="sim-sidebar">
      <div class="sim-section">
        <h3>画布与机型预设</h3>
        <div class="btn-grid">
          <button class="sim-btn ${snapshot.calibration.preset === 'mi17pro' ? 'active' : ''}" data-sim="preset-17pro">17 Pro (904×572)</button>
          <button class="sim-btn ${snapshot.calibration.preset === 'mi17promax' ? 'active' : ''}" data-sim="preset-17promax">17 Pro Max (976×596)</button>
          <button class="sim-btn ${ui.showCutout ? 'active' : ''}" data-sim="toggle-cutout">双摄遮罩</button>
          <button class="sim-btn ${ui.showSafeZone ? 'active' : ''}" data-sim="toggle-safe">安全区标尺</button>
          <button class="sim-btn ${ui.aodMode ? 'active' : ''}" data-sim="toggle-aod">AOD 息屏模式</button>
          <button class="sim-btn" data-sim="aod-shift">模拟 ±6px 防烧屏偏移</button>
        </div>
      </div>

      <div class="sim-section">
        <h3>离线时间戳快进（settleState）</h3>
        <div class="btn-grid">
          <button class="sim-btn" data-sim="ff-1">+1 小时</button>
          <button class="sim-btn" data-sim="ff-4">+4 小时</button>
          <button class="sim-btn" data-sim="ff-12">+12 小时</button>
          <button class="sim-btn" data-sim="ff-48">+48 小时（虚弱）</button>
        </div>
      </div>

      <div class="sim-section">
        <h3>AI 协同与决策事件注入</h3>
        <div class="btn-grid">
          <button class="sim-btn" data-sim="dec-low">普通审批（单击）</button>
          <button class="sim-btn" data-sim="dec-high">高危审批（错位二次确认）</button>
          <button class="sim-btn" data-sim="dec-critical">极高危（拦截）</button>
          <button class="sim-btn" data-sim="dec-choice">多选决策（3 选 1）</button>
          <button class="sim-btn ${snapshot.agentBridge.activeCount > 0 ? 'active' : ''}" data-sim="toggle-agent">切换伴工态</button>
          <button class="sim-btn ${ui.editMode ? 'active' : ''}" data-sim="toggle-edit">模拟壁纸编辑态</button>
          <button class="sim-btn" data-sim="toggle-voice">模拟静音字幕</button>
          <button class="sim-btn" data-sim="reset">重置初始状态</button>
        </div>
      </div>

      <div class="sim-section">
        <h3>成长阶段 · 窑变 · 阶位</h3>
        <div class="btn-grid">
          ${(['egg', 'baby', 'teen', 'adult'] as PetStage[])
            .map(
              (stage) =>
                `<button class="sim-btn ${snapshot.pet.stage === stage ? 'active' : ''}" data-sim="stage-${stage}">${STAGE_LABELS[stage]}</button>`,
            )
            .join('')}
        </div>
        <div class="btn-grid" style="margin-top:8px">
          ${([0, 1, 2, 3] as EvolutionPath[])
            .map(
              (path) =>
                `<button class="sim-btn ${snapshot.pet.evolutionPath === path ? 'active' : ''}" data-sim="path-${path}">${EVOLUTION_PATH_LABELS[path]}</button>`,
            )
            .join('')}
        </div>
        <div class="btn-grid" style="margin-top:8px">
          ${TIER_LABELS.map(
            (label, tier) =>
              `<button class="sim-btn ${snapshot.pet.ascensionTier === tier ? 'active' : ''}" data-sim="tier-${tier}">${label} LV.${[1, 15, 20, 30][tier]}</button>`,
          ).join('')}
          <button class="sim-btn" data-sim="trigger-promotion">触发晋升演出</button>
        </div>
      </div>

      <div class="sim-section">
        <h3>状态机 & Rive Inputs 监视</h3>
        <dl class="kv-table">
          <dt>LV / 阶段</dt><dd>LV.${snapshot.pet.level} (${snapshot.pet.stage})</dd>
          <dt>窑变 / 阶位</dt><dd>${EVOLUTION_PATH_LABELS[snapshot.pet.evolutionPath ?? 0]} · ${TIER_LABELS[snapshot.pet.ascensionTier ?? 0] ?? '初成'}</dd>
          <dt>配饰</dt><dd>头 ${snapshot.pet.accessories?.head ?? 0} · 脸 ${snapshot.pet.accessories?.face ?? 0} · 颈 ${snapshot.pet.accessories?.neck ?? 0}</dd>
          <dt>经验 / 金币</dt><dd>${snapshot.pet.exp} EXP / ${snapshot.pet.coins}</dd>
          <dt>最高连击</dt><dd>×${snapshot.pet.maxTapCombo ?? 0}</dd>
          <dt>四维数值</dt><dd>饱 ${snapshot.stats.hunger} · 洁 ${snapshot.stats.hygiene} · 乐 ${snapshot.stats.mood} · 健 ${snapshot.stats.health}</dd>
          <dt>expression</dt><dd>${snapshot.expression}</dd>
          <dt>Rive.mood</dt><dd>${riveInputs.mood}</dd>
          <dt>Rive.stage</dt><dd>${riveInputs.stage}</dd>
          <dt>Rive.isAod</dt><dd>${String(riveInputs.isAod)}</dd>
          <dt>Rive.evolutionPath</dt><dd>${riveInputs.evolutionPath}</dd>
          <dt>Rive.ascensionTier</dt><dd>${riveInputs.ascensionTier}</dd>
          <dt>触觉马达波形</dt><dd id="hapticTelemetry">${lastHaptic ? `${lastHaptic.label} [${lastHaptic.timelineMs.join(', ')}ms]` : '待触发'}</dd>
        </dl>
      </div>
    </aside>
  `;
}

function performPetTouchReaction(params: {
  reaction: PetReactionKind;
  face: PetFaceOverride;
  faceDurationMs: number;
  haptic: RearHapticKind;
  note: string;
  originPctX?: number;
  originPctY?: number;
  sparkCount?: number;
  dispatchTap?: boolean;
}): void {
  setTemporaryFace(params.face, params.faceDurationMs);
  if (params.dispatchTap !== false) {
    bridge.dispatch({ type: 'pet_tap' });
  } else {
    render(bridge.getSnapshot(), bridge.getNowMs());
  }
  renderer?.triggerReaction(params.reaction);
  emitRearFx(params.haptic, params.note, {
    originPctX: params.originPctX,
    originPctY: params.originPctY,
    sparkCount: params.sparkCount,
  });
}

interface RearPetTapParams {
  reaction: PetReactionKind;
  face: PetFaceOverride;
  faceDurationMs: number;
  haptic: RearHapticKind;
  note?: string;
  originPctX: number;
  originPctY: number;
  sparkCount: number;
}

/** 普通分部位轻点：只做 CSS 反应 + 涟漪；需要结算时才触发一次全量 render */
function playRearPetTap(
  params: RearPetTapParams,
  settle: boolean,
  comboCount: number,
): void {
  if (settle) {
    // 表情变化属于允许全量 render 的时机，settle 击数极少（前 3 击 + 里程碑）
    setTemporaryFace(params.face, params.faceDurationMs);
    dispatchRearTap(comboCount);
    renderer?.triggerReaction(params.reaction);
  } else {
    // 高频连点仅走独立 DOM 的物理动画，不重建整棵页面
    renderer?.triggerReaction(params.reaction);
  }
  emitRearFx(params.haptic, params.note, {
    originPctX: params.originPctX,
    originPctY: params.originPctY,
    sparkCount: params.sparkCount,
    comboTier: comboTierFor(comboCount),
  });
  updateRearComboHud(settle);
}

/** 五档连击庆祝：跳跃 / 暖金微尘 / 环状光波 / 满格窑光，与主屏节奏一致 */
function playRearComboCelebration(
  celebration: Exclude<ComboCelebration, 'none'>,
  count: number,
  originPctX: number,
  originPctY: number,
): void {
  const settle = shouldSettlePetTap(count);
  const isFullGlow = celebration === 'full_glow';
  setTemporaryFace('happy_squint', isFullGlow ? 1500 : 1100);

  let bonusCoins = 0;
  if (settle) {
    bonusCoins = dispatchRearTap(count);
  } else {
    // 整十庆祝时表情需要变化，此处允许一次全量 render
    render(bridge.getSnapshot(), bridge.getNowMs());
  }

  const reaction: PetReactionKind =
    celebration === 'warm_hop' || celebration === 'spark_burst' ? 'hop' : 'spin';
  const haptic: RearHapticKind =
    celebration === 'warm_hop'
      ? 'pet_combo'
      : celebration === 'spark_burst'
        ? 'coin_drop'
        : 'level_up';

  renderer?.triggerReaction(reaction);
  const celebrationNote = isFullGlow
    ? `满格心动 ×${count}`
    : bonusCoins > 0
      ? `+${bonusCoins} 金币`
      : undefined;
  emitRearFx(haptic, celebrationNote, {
    originPctX,
    originPctY,
    sparkCount: celebration === 'spark_burst' ? 10 : isFullGlow ? 14 : 8,
    comboTier: comboTierFor(count),
  });
  updateRearComboHud(true);
}

function handlePetShortTap(relX: number, relY: number): void {
  rearComboCount += 1;
  const count = rearComboCount;
  scheduleRearComboTimeout(count);

  const originPctX = relX * 100;
  const originPctY = relY * 100;
  const settle = shouldSettlePetTap(count);
  const celebration = comboCelebrationFor(count);

  // 0 延迟局部刷新连击角标，绝不重建整棵 DOM
  updateRearComboHud();

  if (celebration !== 'none') {
    playRearComboCelebration(celebration, count, originPctX, originPctY);
    return;
  }

  // 仅前 3 击（真实结算收益）飘出 EXP 文案，后续高频连点保持轻量
  const noteSuffix = settle ? ' +3 EXP' : '';
  const tier = comboTierFor(count);
  const tieredHaptic = rearComboHapticFor(count);
  const tieredSparkCount = 3 + tier * 2;

  if (relY < 0.36) {
    playRearPetTap(
      {
        reaction: 'headpat',
        face: 'happy_squint',
        faceDurationMs: 950,
        haptic: tieredHaptic,
        note: `摸摸头${noteSuffix}`,
        originPctX,
        originPctY,
        sparkCount: tieredSparkCount,
      },
      settle,
      count,
    );
    return;
  }

  if (relY > 0.68) {
    playRearPetTap(
      {
        reaction: 'belly',
        face: 'wow',
        faceDurationMs: 900,
        haptic: tieredHaptic,
        note: `痒痒的~${noteSuffix}`,
        originPctX,
        originPctY,
        sparkCount: tieredSparkCount + 1,
      },
      settle,
      count,
    );
    return;
  }

  const pokedLeft = relX < 0.5;
  playRearPetTap(
    {
      reaction: pokedLeft ? 'cheek_left' : 'cheek_right',
      face: 'shy',
      faceDurationMs: 900,
      haptic: tieredHaptic,
      note: `别戳脸啦${noteSuffix}`,
      originPctX,
      originPctY,
      sparkCount: tieredSparkCount,
    },
    settle,
    count,
  );
}

function bindPetGestures(petSlot: HTMLElement): void {
  let pointerId: number | null = null;
  let startX = 0;
  let startY = 0;
  let startTime = 0;
  let maxMove = 0;
  let suppressNextClick = false;

  const updateLookFromClient = (clientX: number, clientY: number) => {
    const rect = petSlot.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) return;
    ui.lookX = ((clientX - rect.left) / rect.width - 0.5) * 140;
    ui.lookY = ((clientY - rect.top) / rect.height - 0.5) * 140;
    renderer?.setLook(ui.lookX, ui.lookY);
    scheduleLookReset();
  };

  const resetPointer = () => {
    pointerId = null;
    petSlot.classList.remove('pressing');
  };

  petSlot.addEventListener('pointerdown', (e) => {
    e.stopPropagation();
    if (ui.aodMode) {
      ui.aodMode = false;
      render(bridge.getSnapshot(), bridge.getNowMs());
      return;
    }
    if (ui.editMode || ui.decisionOpen) return;
    pointerId = e.pointerId;
    startX = e.clientX;
    startY = e.clientY;
    startTime = performance.now();
    maxMove = 0;
    petSlot.classList.add('pressing');
    updateLookFromClient(e.clientX, e.clientY);
  });

  petSlot.addEventListener('pointermove', (e) => {
    if (pointerId !== e.pointerId) return;
    const dist = Math.hypot(e.clientX - startX, e.clientY - startY);
    if (dist > maxMove) maxMove = dist;
    updateLookFromClient(e.clientX, e.clientY);
  });

  petSlot.addEventListener('pointerup', (e) => {
    if (pointerId !== e.pointerId) return;
    e.stopPropagation();
    const durationMs = performance.now() - startTime;
    const dx = e.clientX - startX;
    const dy = e.clientY - startY;
    const rect = petSlot.getBoundingClientRect();
    const relX = rect.width > 0 ? Math.min(1, Math.max(0, (e.clientX - rect.left) / rect.width)) : 0.5;
    const relY = rect.height > 0 ? Math.min(1, Math.max(0, (e.clientY - rect.top) / rect.height)) : 0.5;
    resetPointer();
    suppressNextClick = true;
    lastPetGestureAt = performance.now();

    // 超过 480ms 视为长按/中途放弃，不与系统壁纸切换手势冲突
    if (durationMs > 480 && maxMove < 20) return;

    // 水平轻抚（撸宠蹭蹭）
    if (Math.abs(dx) >= 22 && Math.abs(dx) > Math.abs(dy) * 1.15) {
      performPetTouchReaction({
        reaction: 'purr',
        face: 'purr',
        faceDurationMs: 1300,
        haptic: 'care_clean',
        note: '呼噜呼噜~ 心情 UP',
        originPctX: relX * 100,
        originPctY: relY * 100,
        sparkCount: 5,
      });
      return;
    }

    // 向上轻抛（抛起小跳；若照料栏开着则顺手收起）
    if (dy <= -24 && Math.abs(dy) > Math.abs(dx) * 1.15) {
      if (ui.dockOpen) {
        ui.dockOpen = false;
      }
      performPetTouchReaction({
        reaction: 'toss',
        face: 'wow',
        faceDurationMs: 1100,
        haptic: 'coin_drop',
        note: '起飞啦!',
        originPctX: 50,
        originPctY: 32,
        sparkCount: 5,
      });
      return;
    }

    // 向下轻滑：丝滑展开或收起底部照料栏
    if (dy >= 24 && Math.abs(dy) > Math.abs(dx) * 1.15) {
      ui.dockOpen = !ui.dockOpen;
      if (ui.dockOpen) scheduleDockAutoHide();
      render(bridge.getSnapshot(), bridge.getNowMs());
      emitRearFx('hold_25', ui.dockOpen ? '照料栏' : undefined);
      return;
    }

    // 短促轻点：按头顶 / 脸颊 / 肚子三分区响应并累加连击
    if (maxMove < 20) {
      handlePetShortTap(relX, relY);
    }
  });

  // 系统长按切壁纸或其他系统手势接管时会触发 pointercancel，干净复位不误触发
  petSlot.addEventListener('pointercancel', resetPointer);
  petSlot.addEventListener('pointerleave', () => {
    petSlot.classList.remove('pressing');
  });

  petSlot.addEventListener('click', (e) => {
    e.stopPropagation();
    if (suppressNextClick) {
      suppressNextClick = false;
    }
  });
}

function bindInteractions(snapshot: PocketPetSnapshot, activeDecision?: PendingDecision): void {
  const canvas = document.getElementById('rearCanvas');
  const petSlot = document.getElementById('petSlot');
  const clockBlock = document.getElementById('clockBlock');

  if (petSlot) {
    bindPetGestures(petSlot);
  }

  // 轻点右侧时钟区：3.5 秒按需浮现四维状态速览，保持常态极简大留白
  clockBlock?.addEventListener('click', (e) => {
    e.stopPropagation();
    if (ui.aodMode) {
      ui.aodMode = false;
      render(bridge.getSnapshot(), bridge.getNowMs());
      return;
    }
    if (ui.editMode || ui.decisionOpen) return;
    toggleStatsPeek();
  });

  canvas?.addEventListener('click', () => {
    if (performance.now() - lastPetGestureAt < 350) return;
    if (ui.aodMode) {
      ui.aodMode = false;
      render(bridge.getSnapshot(), bridge.getNowMs());
      return;
    }
    if (ui.editMode || ui.decisionOpen) return;
    ui.dockOpen = !ui.dockOpen;
    if (ui.dockOpen) {
      scheduleDockAutoHide();
    }
    render(bridge.getSnapshot(), bridge.getNowMs());
  });

  // 桌面端鼠标悬停时微调视线，不重建 DOM
  canvas?.addEventListener('pointermove', (e) => {
    if (ui.aodMode || e.pointerType === 'touch') return;
    const rect = canvas.getBoundingClientRect();
    ui.lookX = ((e.clientX - rect.left) / rect.width - 0.5) * 100;
    ui.lookY = ((e.clientY - rect.top) / rect.height - 0.5) * 100;
    renderer?.setLook(ui.lookX, ui.lookY);
  });

  document.querySelectorAll('[data-stop-prop="true"]').forEach((el) => {
    el.addEventListener('click', (e) => e.stopPropagation());
  });

  // 绑定背屏动作按钮（全部短按交互，彻底避开小米系统长按壁纸编辑手势冲突）
  document.querySelectorAll<HTMLButtonElement>('[data-act]').forEach((btn) => {
    const act = btn.dataset.act;

    btn.addEventListener('click', (e) => {
      e.stopPropagation();
      switch (act) {
        case 'arm-high-risk':
          if (activeDecision && activeDecision.riskLevel === 'high') {
            armHighRiskDecision(activeDecision.decisionId);
          }
          break;
        case 'disarm-high-risk':
          clearHighRiskArmState(true);
          render(bridge.getSnapshot(), bridge.getNowMs());
          break;
        case 'confirm-high-risk':
          if (
            activeDecision &&
            activeDecision.riskLevel === 'high' &&
            ui.armedDecisionId === activeDecision.decisionId
          ) {
            clearHighRiskArmState(false);
            ui.decisionOpen = false;
            bridge.dispatch({
              type: 'resolve_decision',
              resolution: {
                decisionId: activeDecision.decisionId,
                outcome: 'approved',
                resolvedFrom: 'rearscreen',
                resolvedAt: bridge.getNowMs(),
              },
            });
            emitRearFx('hold_confirm', '已锁定批准');
          }
          break;
        case 'feed':
          setTemporaryFace('chomp', 1100);
          bridge.dispatch({ type: 'feed' });
          renderer?.triggerReaction('feed');
          emitRearFx('care_feed', '+30 饱食', { sparkCount: 4 });
          scheduleDockAutoHide();
          break;
        case 'clean':
          setTemporaryFace('happy_squint', 1000);
          bridge.dispatch({ type: 'clean' });
          renderer?.triggerReaction('clean');
          emitRearFx('care_clean', '焕然一新', { sparkCount: 5 });
          scheduleDockAutoHide();
          break;
        case 'medicine':
          setTemporaryFace('happy_squint', 1000);
          bridge.dispatch({ type: 'medicine' });
          renderer?.triggerReaction('headpat');
          emitRearFx('care_feed', '+40 健康', { sparkCount: 4 });
          scheduleDockAutoHide();
          break;
        case 'work':
          bridge.dispatch({
            type: 'start_activity',
            activityType: 'working',
            label: '安静桌面打工中',
            durationHours: 2,
          });
          ui.dockOpen = false;
          render(bridge.getSnapshot(), bridge.getNowMs());
          renderer?.triggerReaction('hop');
          emitRearFx('pet_tap', '开始 2h 打工', { sparkCount: 3 });
          break;
        case 'collect_coins':
          setTemporaryFace('happy_squint', 1000);
          bridge.dispatch({ type: 'collect_coins' });
          renderer?.triggerReaction('coin');
          emitRearFx('coin_drop', '金币入袋', { sparkCount: 5 });
          break;
        case 'close-dock':
          ui.dockOpen = false;
          render(bridge.getSnapshot(), bridge.getNowMs());
          break;
        case 'open-decision':
          emitRearFx('pet_tap');
          ui.decisionOpen = true;
          ui.dockOpen = false;
          render(bridge.getSnapshot(), bridge.getNowMs());
          break;
        case 'approve-decision':
          if (activeDecision) {
            ui.decisionOpen = false;
            bridge.dispatch({
              type: 'resolve_decision',
              resolution: {
                decisionId: activeDecision.decisionId,
                outcome: 'approved',
                resolvedFrom: 'rearscreen',
                resolvedAt: bridge.getNowMs(),
              },
            });
            emitRearFx('coin_drop', '+20 金币');
          }
          break;
        case 'deny-decision':
          if (activeDecision) {
            ui.decisionOpen = false;
            bridge.dispatch({
              type: 'resolve_decision',
              resolution: {
                decisionId: activeDecision.decisionId,
                outcome: 'denied',
                resolvedFrom: 'rearscreen',
                resolvedAt: bridge.getNowMs(),
              },
            });
            emitRearFx('decision_deny');
          }
          break;
        case 'defer-decision':
          if (activeDecision) {
            ui.decisionOpen = false;
            bridge.dispatch({
              type: 'resolve_decision',
              resolution: {
                decisionId: activeDecision.decisionId,
                outcome: 'deferred',
                resolvedFrom: 'rearscreen',
                resolvedAt: bridge.getNowMs(),
              },
            });
          }
          break;
        case 'select-option':
          if (activeDecision) {
            ui.decisionOpen = false;
            bridge.dispatch({
              type: 'resolve_decision',
              resolution: {
                decisionId: activeDecision.decisionId,
                outcome: 'selected',
                selectedOptionId: btn.dataset.optionId,
                resolvedFrom: 'rearscreen',
                resolvedAt: bridge.getNowMs(),
              },
            });
          }
          break;
      }
    });
  });

  // 绑定右侧模拟调试器按钮
  if (bridge instanceof SimulatorBridge) {
    document.querySelectorAll<HTMLButtonElement>('[data-sim]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const sim = btn.dataset.sim;
        switch (sim) {
          case 'preset-17pro':
            bridge.setDevicePreset('mi17pro');
            break;
          case 'preset-17promax':
            bridge.setDevicePreset('mi17promax');
            break;
          case 'toggle-cutout':
            ui.showCutout = !ui.showCutout;
            render(bridge.getSnapshot(), bridge.getNowMs());
            break;
          case 'toggle-safe':
            ui.showSafeZone = !ui.showSafeZone;
            render(bridge.getSnapshot(), bridge.getNowMs());
            break;
          case 'toggle-aod':
            ui.aodMode = !ui.aodMode;
            ui.dockOpen = false;
            ui.decisionOpen = false;
            render(bridge.getSnapshot(), bridge.getNowMs());
            break;
          case 'aod-shift':
            ui.aodMode = true;
            ui.aodShiftX = Math.floor(Math.random() * 13) - 6;
            ui.aodShiftY = Math.floor(Math.random() * 13) - 6;
            render(bridge.getSnapshot(), bridge.getNowMs());
            break;
          case 'ff-1':
            bridge.fastForwardHours(1);
            break;
          case 'ff-4':
            bridge.fastForwardHours(4);
            break;
          case 'ff-12':
            bridge.fastForwardHours(12);
            break;
          case 'ff-48':
            bridge.fastForwardHours(48);
            break;
          case 'dec-low':
            bridge.injectDecision({
              decisionId: `dec-low-${Date.now()}`,
              source: 'Claude Code',
              kind: 'approval',
              riskLevel: 'low',
              title: '运行单元测试套件？',
              summary: '执行 pnpm test 验证离线状态机全部用例。',
            });
            ui.decisionOpen = true;
            render(bridge.getSnapshot(), bridge.getNowMs());
            break;
          case 'dec-high':
            bridge.injectDecision({
              decisionId: `dec-high-${Date.now()}`,
              source: 'Codex',
              kind: 'approval',
              riskLevel: 'high',
              title: '推送 main 分支并构建？',
              summary: '即将推送 3 个提交并触发生产构建流水线。',
            });
            ui.decisionOpen = true;
            render(bridge.getSnapshot(), bridge.getNowMs());
            break;
          case 'dec-critical':
            bridge.injectDecision({
              decisionId: `dec-crit-${Date.now()}`,
              source: 'T3 Code',
              kind: 'approval',
              riskLevel: 'critical',
              title: '删除生产数据库快照？',
              summary: '不可逆高风险操作，背屏仅提醒并禁止直接批准。',
            });
            ui.decisionOpen = true;
            render(bridge.getSnapshot(), bridge.getNowMs());
            break;
          case 'dec-choice':
            bridge.injectDecision({
              decisionId: `dec-choice-${Date.now()}`,
              source: 'T3 Code',
              kind: 'choice',
              riskLevel: 'medium',
              title: '选择缓存失效策略',
              summary: '当前接口响应偏慢，请拍板一种落地策略：',
              options: [
                { id: 'opt-ttl', label: '短 TTL 5 分钟', recommended: true },
                { id: 'opt-event', label: '写操作主动清缓存' },
                { id: 'opt-none', label: '暂不加缓存' },
              ],
            });
            ui.decisionOpen = true;
            render(bridge.getSnapshot(), bridge.getNowMs());
            break;
          case 'toggle-agent':
            bridge.toggleAgentWorking();
            break;
          case 'toggle-edit':
            ui.editMode = !ui.editMode;
            if (ui.editMode) {
              ui.dockOpen = false;
              ui.decisionOpen = false;
              clearHighRiskArmState(false);
            }
            render(bridge.getSnapshot(), bridge.getNowMs());
            break;
          case 'stage-egg':
          case 'stage-baby':
          case 'stage-teen':
          case 'stage-adult':
            bridge.setGrowthPreview({ stage: sim.replace('stage-', '') as PetStage });
            break;
          case 'path-0':
          case 'path-1':
          case 'path-2':
          case 'path-3':
            bridge.setGrowthPreview({
              evolutionPath: Number(sim.replace('path-', '')) as EvolutionPath,
            });
            break;
          case 'tier-0':
          case 'tier-1':
          case 'tier-2':
          case 'tier-3':
            bridge.setGrowthPreview({ ascensionTier: Number(sim.replace('tier-', '')) });
            break;
          case 'trigger-promotion':
            bridge.triggerPromotionPreview();
            break;
          case 'toggle-voice':
            if (snapshot.voice.status === 'idle') {
              bridge.setVoicePreview({
                status: 'listening',
                route: 'mac_mic',
                silentSubtitleOnly: true,
                transcript: '「帮我通过第一个方案，顺便给糯米喂点吃的」',
              });
            } else {
              bridge.setVoicePreview({
                status: 'idle',
                transcript: undefined,
                replyText: undefined,
              });
            }
            break;
          case 'reset':
            ui.aodMode = false;
            ui.editMode = false;
            ui.dockOpen = false;
            ui.decisionOpen = false;
            clearHighRiskArmState(false);
            bridge.reset();
            break;
        }
      });
    });
  }
}

let prevRenderedSnapshot: PocketPetSnapshot | null = null;

/** 阶段 / 阶位跃迁时，在背屏右侧安全区轻量提示并配合一次升级触觉 */
function announcePromotion(prev: PocketPetSnapshot, next: PocketPetSnapshot): void {
  if (ui.aodMode || ui.editMode) return;
  const stageUp = RIVE_STAGE_INDEX[next.pet.stage] > RIVE_STAGE_INDEX[prev.pet.stage];
  const tierUp = (next.pet.ascensionTier ?? 0) > (prev.pet.ascensionTier ?? 0);
  if (!stageUp && !tierUp) return;

  const pathLabel = EVOLUTION_PATH_LABELS[next.pet.evolutionPath ?? 0];
  const text = stageUp
    ? next.pet.stage === 'adult'
      ? `窑变成年 · ${pathLabel}`
      : `阶段晋升 · ${STAGE_LABELS[next.pet.stage]}`
    : `阶位晋升 · ${TIER_LABELS[next.pet.ascensionTier ?? 0] ?? '初成'}`;
  showPromotionCue(text);
}

function showPromotionCue(text: string): void {
  // AOD 息屏与系统壁纸编辑态不叠加任何演出元素，避免干扰防烧屏与系统手势
  if (ui.aodMode || ui.editMode) return;
  ui.promotionText = text;
  if (promotionCueTimer !== null) {
    window.clearTimeout(promotionCueTimer);
  }
  render(bridge.getSnapshot(), bridge.getNowMs());
  emitRearFx('level_up', undefined, { originPctX: 50, originPctY: 38, sparkCount: 8 });
  promotionCueTimer = window.setTimeout(() => {
    ui.promotionText = null;
    promotionCueTimer = null;
    render(bridge.getSnapshot(), bridge.getNowMs());
  }, 2600);
}

function reactToRemoteMainAppDelta(
  prev: PocketPetSnapshot,
  next: PocketPetSnapshot,
): void {
  if (ui.aodMode || ui.editMode) return;
  if (next.stats.hunger > prev.stats.hunger) {
    setTemporaryFace('chomp', 1100);
    render(next, bridge.getNowMs());
    renderer?.triggerReaction('feed');
    emitRearFx('care_feed', '主屏喂食 +30', { sparkCount: 4 });
    return;
  }
  if (next.stats.hygiene > prev.stats.hygiene) {
    setTemporaryFace('happy_squint', 1000);
    render(next, bridge.getNowMs());
    renderer?.triggerReaction('clean');
    emitRearFx('care_clean', '主屏清洁', { sparkCount: 4 });
    return;
  }
  if (next.stats.health > prev.stats.health) {
    setTemporaryFace('happy_squint', 1000);
    render(next, bridge.getNowMs());
    renderer?.triggerReaction('headpat');
    emitRearFx('care_feed', '主屏照料', { sparkCount: 4 });
    return;
  }
  const expDelta = next.pet.exp - prev.pet.exp;
  if (expDelta > 0 || next.stats.mood > prev.stats.mood) {
    setTemporaryFace('happy_squint', 950);
    render(next, bridge.getNowMs());
    renderer?.triggerReaction(expDelta >= 15 ? 'hop' : 'headpat');
    emitRearFx(
      'pet_tap',
      expDelta > 0 ? `主屏互动 +${expDelta} EXP` : '主屏互动',
      { sparkCount: 3 },
    );
  }
}

bridge.subscribe((snapshot, nowMs, meta) => {
  const prev = prevRenderedSnapshot;
  prevRenderedSnapshot = snapshot;
  render(snapshot, nowMs);
  if (prev && !meta?.promotionPreview) {
    announcePromotion(prev, snapshot);
  }
  if (meta?.promotionPreview) {
    const tier = snapshot.pet.ascensionTier ?? 0;
    showPromotionCue(`阶位晋升 · ${TIER_LABELS[tier] ?? '初成'}`);
  }
  if (meta?.fromRemote && prev) {
    reactToRemoteMainAppDelta(prev, snapshot);
  }
});

if (bridge.isMamlRuntime) {
  const syncViewport = () => render(bridge.getSnapshot(), bridge.getNowMs());
  window.addEventListener('resize', syncViewport);
  window.requestAnimationFrame(syncViewport);
  window.setTimeout(syncViewport, 250);
}
