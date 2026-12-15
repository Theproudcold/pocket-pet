import { AmbientMotion, WorkCues, blocksInteraction, displayStyle, isWorking, pendingCount, rearLayer, workProgress } from './stage/companion.js';
import { rearLayout } from './stage/layout.js';
import {
  ASCENSION_TIER_LABELS,
  EVOLUTION_PATH_LABELS,
  REAR_SCREEN_STYLE_LABELS,
  RIVE_STAGE_INDEX,
  type PendingDecision,
  type PetStage,
  type PocketPetSnapshot,
} from '@pocket-pet/protocol';
import {
  COMBO_BADGE_MIN_COUNT,
  comboCelebrationFor,
  comboTierFor,
  comboWindowMsFor,
  computeRearComboAnchor,
  shouldSettlePetTap,
  type ComboCelebration,
  type RearComboAnchor,
} from './combo.js';
import {
  rearComboHapticFor,
  type RearHapticKind,
  type RearHapticTelemetry,
} from './haptics.js';
import type { RearDisplayMode, RearScreenBridge } from './mamlBridge.js';
import {
  buildRiveInputs,
  type PetFaceOverride,
  type PetReactionKind,
} from './petCanvas.js';
import {
  CeramicVectorRendererAdapter,
  createRearPetRenderer,
  detectWebAssemblySupport,
  type RearPetRenderer,
  type RiveRuntimeLoader,
} from './petRenderer.js';
import { REAR_RIV_ASSET_MANIFEST } from './rivAssetManifest.js';
import type {
  SimulatorSidebarController,
  SimulatorUiHooks,
} from './simulator/panel.js';
import { bindDecisionText, renderDecisionOverlayMarkup } from './stage/decisionOverlay.js';
import { emitRearFxToLayer, type RearFxOptions } from './stage/fxLayer.js';
import {
  describeRearAodStatus,
  describeRearStatus,
  formatRearDate,
  renderRearClockMarkup,
  shouldShowRearStatsStrip,
} from './stage/styleModes.js';

declare global {
  interface Window {
    /** 可选外部注入的 Rive Canvas Runtime Loader（便于真机或宿主按需接入 @rive-app/canvas） */
    __POCKET_PET_RIVE_LOADER__?: RiveRuntimeLoader;
  }
}

export interface MountRearScreenOptions {
  bridge: RearScreenBridge;
  /** 仅开发模拟器入口传入；生产单文件构建不传入，从而 100% tree-shake 模拟器侧栏与 WS 客户端 */
  createSimulator?: (hooks: SimulatorUiHooks) => SimulatorSidebarController;
  onDismissVoice?: () => void;
}

const STAGE_LABELS: Record<PetStage, string> = {
  egg: '暖釉瓷蛋',
  baby: '初生雏雀',
  teen: '少年团雀',
  adult: '成年窑变',
};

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
  forceVectorFallback: boolean;
}

/** 持久化背屏 DOM 骨架引用（首次挂载后全生命周期复用，杜绝整树 innerHTML 重建闪烁） */
interface RearAppShell {
  stageMeta: HTMLElement | null;
  rearBezel: HTMLElement | null;
  rearCanvas: HTMLElement;
  cameraCutoutSlot: HTMLElement | null;
  safeZoneGuide: HTMLElement | null;
  stageContent: HTMLElement;
  microDropSlot: HTMLElement;
  petSlot: HTMLElement;
  ambientGlow: HTMLElement;
  petArtMount: HTMLElement;
  rearFxLayer: HTMLElement;
  rearComboHud: HTMLElement;
  rearComboCount: HTMLElement | null;
  rearComboBarFill: HTMLElement | null;
  clockBlock: HTMLElement;
  clockTime: HTMLElement;
  clockDate: HTMLElement;
  clockStatus: HTMLElement;
  statsStripSlot: HTMLElement;
  promotionSlot: HTMLElement;
  teaserSlot: HTMLElement;
  dockSlot: HTMLElement;
  voiceSlot: HTMLElement;
  decisionSlot: HTMLElement;
  sidebarMount: HTMLElement | null;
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

function formatClockTime(nowMs: number): string {
  const dateObj = new Date(nowMs);
  const hh = String(dateObj.getHours()).padStart(2, '0');
  const mm = String(dateObj.getMinutes()).padStart(2, '0');
  return `${hh}:${mm}`;
}

function formatStatsPeekLine(snapshot: PocketPetSnapshot): string {
  return `LV.${snapshot.pet.level} · ${snapshot.pet.name}`;
}

/**
 * 渲染背屏极简图标化四维状态条（饱食 / 清洁 / 心情 / 健康）
 * 与主屏 PetStatusStrip 共用同一套图标语义与警戒阈值（<=45 / <=35 / isSick）。
 */
function renderRearStatsStrip(
  snapshot: PocketPetSnapshot,
  peekActive: boolean,
): string {
  const { hunger, hygiene, mood, health, isSick } = snapshot.stats;
  const items = [
    {
      key: 'hunger',
      label: '饱食',
      value: hunger,
      warn: hunger <= 45,
      svg: '<svg viewBox="0 0 18 18" aria-hidden="true"><path d="M3 9h12c0 3.3-2.5 5.6-6 5.6S3 12.3 3 9Z"/><path d="M6.2 6.2c0-1 .7-1.6.7-2.4M9 5.8c0-1 .7-1.6.7-2.4M11.8 6.2c0-1 .7-1.6.7-2.4"/></svg>',
    },
    {
      key: 'hygiene',
      label: '清洁',
      value: hygiene,
      warn: hygiene <= 45,
      svg: '<svg viewBox="0 0 18 18" aria-hidden="true"><path d="M9 2.6C6.4 6 4.6 8.3 4.6 10.7a4.4 4.4 0 1 0 8.8 0C13.4 8.3 11.6 6 9 2.6Z"/></svg>',
    },
    {
      key: 'mood',
      label: '心情',
      value: mood,
      warn: mood <= 35,
      svg: '<svg viewBox="0 0 18 18" aria-hidden="true"><circle cx="9" cy="9" r="6.3"/><path d="M6.7 10.6c.6 1.1 1.4 1.6 2.3 1.6s1.7-.5 2.3-1.6"/><circle cx="7" cy="7.6" r="0.7" fill="currentColor" stroke="none"/><circle cx="11" cy="7.6" r="0.7" fill="currentColor" stroke="none"/></svg>',
    },
    {
      key: 'health',
      label: isSick ? '虚弱' : '健康',
      value: health,
      warn: isSick || health <= 45,
      svg: '<svg viewBox="0 0 18 18" aria-hidden="true"><path d="M9 14.8s-5.3-3.4-5.3-7.2a3.1 3.1 0 0 1 5.3-2.1 3.1 3.1 0 0 1 5.3 2.1c0 3.8-5.3 7.2-5.3 7.2Z"/></svg>',
    },
  ];

  const cells = items
    .map((item) => {
      const pct = Math.max(0, Math.min(100, item.value));
      return `
        <span class="rear-stat-pill${item.warn ? ' warn' : ''}" data-stat="${item.key}" title="${item.label} ${item.value}">
          <span class="rear-stat-top">
            <span class="rear-stat-icon">${item.svg}</span>
            <span class="rear-stat-val">${item.value}</span>
          </span>
          <span class="rear-stat-track"><span class="rear-stat-fill" style="width:${pct}%"></span></span>
        </span>
      `;
    })
    .join('');

  return `<div class="rear-stats-strip${peekActive ? ' peek' : ''}">${cells}</div>`;
}

/** 挂载小米 17 Pro 妙享背屏舞台（真机生产与桌面 1:1 模拟器共用同一套交互与渲染核心） */
export function mountRearScreen(options: MountRearScreenOptions): void {
  const { bridge } = options;
  const wasmSupported = detectWebAssemblySupport();

  const ui: UiState = {
    dockOpen: false,
    decisionOpen: false,
    editMode: false,
    statsPeek: false,
    armedDecisionId: null,
    armedSecondsLeft: 0,
    faceOverride: null,
    showCutout: !bridge.isMamlRuntime,
    showSafeZone: false,
    promotionText: null,
    aodMode: false,
    aodShiftX: 0,
    aodShiftY: 0,
    lookX: 0,
    lookY: 0,
    forceVectorFallback: false,
  };

  let renderer: RearPetRenderer | null = null;
  let screenMode: RearDisplayMode | undefined;
  let resetGesture = () => {};
  let aodClock: number | undefined;
  let idleTimer: number | undefined;
  let simulatedSleep = false;
  let simulatedEdit = false;
  let renderMountSeq = 0;
  let dockAutoHideTimer: number | null = null;
  let highRiskArmTimer: number | null = null;
  let faceOverrideTimer: number | null = null;
  let lookResetTimer: number | null = null;
  let statsPeekTimer: number | null = null;
  let lastHaptic: RearHapticTelemetry | null = null;
  let rearComboCount = 0;
  let rearComboTimer: number | null = null;
  let rearComboDeadlineMs = 0;
  let rearComboAnchor: RearComboAnchor = computeRearComboAnchor(0.75, 0.35);
  let lastPetGestureAt = 0;
  let promotionCueTimer: number | null = null;

  let appShell: RearAppShell | null = null;
  const slotHtmlCache = new WeakMap<HTMLElement, string>();
  let latestRenderedSnapshot: PocketPetSnapshot = bridge.getSnapshot();
  let latestActiveDecision: PendingDecision | undefined;
  let touching = false;
  let lastTouchAt = -Infinity;
  const workCues = new WorkCues();
  const ambient = new AmbientMotion(kind => {
    if (screenMode !== 'active' || touching || ui.faceOverride || ui.statsPeek || ui.dockOpen) return;
    const current = bridge.getSnapshot();
    if (current.calibration.ambientMotion === false || isWorking(current.agentBridge) ||
        pendingCount(current) || current.activity.type !== 'idle' ||
        rearLayer(current, true, false, false) !== 'pet') return;
    // 仅驱动渲染器，不计入连击、奖励或远端动作队列。
    renderer?.triggerReaction(kind);
  }, () => {
    if (!ui.faceOverride) renderer?.cancelReaction?.();
  });
  let prevRenderedSnapshot: PocketPetSnapshot | null = null;
  let cachedCanvasRect: DOMRect | null = null;
  let lookRafId: number | null = null;
  let pendingLookX = 0;
  let pendingLookY = 0;

  // 屏蔽 WebView 原生长按菜单，避免干扰背屏短按与系统壁纸编辑态
  window.addEventListener('contextmenu', (e) => {
    e.preventDefault();
  });

  function emitRearFx(
    hapticKind: RearHapticKind,
    floatText?: string,
    fxOptions?: RearFxOptions,
  ): void {
    lastHaptic = emitRearFxToLayer({
      fxLayer: appShell?.rearFxLayer ?? document.getElementById('rearFxLayer'),
      hapticKind,
      isMamlRuntime: bridge.isMamlRuntime,
      floatText,
      options: fxOptions,
    });
  }

  function clearHighRiskArmState(playCancelHaptic = false): void {
    const wasArmed = ui.armedDecisionId !== null;
    if (highRiskArmTimer !== null) {
      window.clearInterval(highRiskArmTimer);
      highRiskArmTimer = null;
    }
    bridge.confirmation.clear();
    ui.armedDecisionId = null;
    ui.armedSecondsLeft = 0;
    if (playCancelHaptic && wasArmed) {
      emitRearFx('decision_deny');
    }
  }

  function armHighRiskDecision(decision: PendingDecision): void {
    clearHighRiskArmState(false);
    bridge.confirmation.arm(decision, bridge.getNowMs());
    ui.armedDecisionId = decision.decisionId;
    emitRearFx('hold_50');
    // 回调只负责刷新文案，休眠或卡顿均不会延长窗口。
    highRiskArmTimer = window.setInterval(() => {
      render(bridge.getSnapshot(), bridge.getNowMs());
    }, 1000);
    render(bridge.getSnapshot(), bridge.getNowMs());
  }

  function setAodMode(entering: boolean): void {
    simulatedSleep = entering;
    render(bridge.getSnapshot(), bridge.getNowMs());
  }

  function setEditMode(entering: boolean): void {
    simulatedEdit = entering;
    render(bridge.getSnapshot(), bridge.getNowMs());
  }

  function markActive(): void {
    if (screenMode !== 'active' || !appShell) return;
    appShell.rearCanvas.classList.remove('quiet');
    clearTimeout(idleTimer);
    idleTimer = window.setTimeout(() => appShell?.rearCanvas.classList.add('quiet'), 15000);
  }

  // 息屏只校正时钟文本，不查询宿主、不推进宠物状态，也不重绘整页。
  function tickAodClock(): void {
    if (screenMode !== 'aod' || !appShell || document.hidden) return;
    const now = bridge.getNowMs();
    appShell.clockTime.textContent = formatClockTime(now);
    slotHtmlCache.delete(appShell.clockTime);
    aodClock = window.setTimeout(tickAodClock, 60000 - now % 60000);
  }

  function changeScreenMode(mode: RearDisplayMode): void {
    if (screenMode === mode) return;
    screenMode = mode;
    clearTimeout(aodClock);
    clearTimeout(idleTimer);
    ambient.stop();
    resetGesture();
    clearHighRiskArmState(false);
    clearRearComboTimeout();
    rearComboCount = rearComboDeadlineMs = 0;
    for (const t of [dockAutoHideTimer, faceOverrideTimer, lookResetTimer, statsPeekTimer, promotionCueTimer]) {
      if (t !== null) clearTimeout(t);
    }
    dockAutoHideTimer = faceOverrideTimer = lookResetTimer = statsPeekTimer = promotionCueTimer = null;
    if (lookRafId !== null) window.cancelAnimationFrame(lookRafId);
    lookRafId = null;
    ui.faceOverride = ui.promotionText = null;
    ui.lookX = ui.lookY = 0;
    ui.editMode = mode === 'edit';
    ui.aodMode = mode === 'aod' || mode === 'black';
    ui.dockOpen = ui.decisionOpen = ui.statsPeek = false;
    ui.aodShiftX = mode === 'aod' ? Math.floor(Math.random() * 13) - 6 : 0;
    ui.aodShiftY = mode === 'aod' ? Math.floor(Math.random() * 13) - 6 : 0;
    appShell?.rearFxLayer.replaceChildren();
    renderMountSeq++;
    renderer?.dispose?.();
    renderer = null;
    if (mode === 'active') markActive();
    if (mode === 'aod') tickAodClock();
  }

  function isRearComboHudAllowed(): boolean {
    return !ui.aodMode && !ui.editMode && !ui.decisionOpen && !ui.dockOpen &&
      !blocksInteraction(rearLayer(latestRenderedSnapshot, true, ui.decisionOpen, ui.dockOpen));
  }

  function clearRearComboTimeout(): void {
    if (rearComboTimer !== null) {
      window.clearTimeout(rearComboTimer);
      rearComboTimer = null;
    }
  }

  function resetRearCombo(): void {
    clearRearComboTimeout();
    const endedCount = rearComboCount;
    rearComboCount = 0;
    rearComboDeadlineMs = 0;
    updateRearComboHud();
    if (endedCount > 0) {
      window.setTimeout(() => flushRearComboRecord(endedCount), 0);
    }
  }

  function dispatchRearTap(comboCount: number): number {
    const coinsBefore = bridge.getSnapshot().pet.coins;
    bridge.dispatch(
      comboCount >= COMBO_BADGE_MIN_COUNT
        ? { type: 'pet_tap', comboCount }
        : { type: 'pet_tap' },
    );
    return bridge.getSnapshot().pet.coins - coinsBefore;
  }

  function flushRearComboRecord(count: number): void {
    if (count < COMBO_BADGE_MIN_COUNT) return;
    const recorded = bridge.getSnapshot().pet.maxTapCombo ?? 0;
    if (count <= recorded) return;
    bridge.dispatch({ type: 'pet_tap', comboCount: count });
    render(bridge.getSnapshot(), bridge.getNowMs());
  }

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

  function renderComboHudMarkup(): string {
    const visible =
      isRearComboHudAllowed() && rearComboCount >= COMBO_BADGE_MIN_COUNT;
    const tier = comboTierFor(rearComboCount);
    const alignCls = rearComboAnchor.alignRight ? 'align-right' : 'align-left';
    return `
      <div
        class="rear-combo-hud tier-${tier} ${alignCls}${visible ? ' visible' : ''}"
        id="rearComboHud"
        style="--hud-x:${rearComboAnchor.x}px;--hud-y:${rearComboAnchor.y}px"
      >
        <span class="rear-combo-count" data-count="${rearComboCount}">${visible ? `×${rearComboCount}` : ''}</span>
        <span class="rear-combo-bar"><span class="rear-combo-bar-fill"></span></span>
      </div>
    `;
  }

  function updateRearComboHud(forcePop = false): void {
    const hud = appShell?.rearComboHud ?? document.getElementById('rearComboHud');
    if (!hud) return;

    const visible =
      isRearComboHudAllowed() && rearComboCount >= COMBO_BADGE_MIN_COUNT;
    const tier = comboTierFor(rearComboCount);
    const alignCls = rearComboAnchor.alignRight ? 'align-right' : 'align-left';
    const nextCls = `rear-combo-hud tier-${tier} ${alignCls}${visible ? ' visible' : ''}`;
    if (hud.className !== nextCls) {
      hud.className = nextCls;
    }
    hud.style.setProperty('--hud-x', `${rearComboAnchor.x}px`);
    hud.style.setProperty('--hud-y', `${rearComboAnchor.y}px`);
    const nextTierAttr = visible ? String(tier) : '0';
    if (hud.parentElement?.getAttribute('data-combo-tier') !== nextTierAttr) {
      hud.parentElement?.setAttribute('data-combo-tier', nextTierAttr);
    }

    const countEl = appShell?.rearComboCount ?? hud.querySelector<HTMLElement>('.rear-combo-count');
    if (countEl) {
      const countStr = String(rearComboCount);
      const countChanged = countEl.dataset.count !== countStr;
      countEl.dataset.count = countStr;
      const nextText = visible ? `×${rearComboCount}` : '';
      if (countEl.textContent !== nextText) {
        countEl.textContent = nextText;
      }
      if (visible && (countChanged || forcePop)) {
        countEl.style.setProperty(
          '--combo-wobble',
          rearComboCount % 2 === 0 ? '4deg' : '-4deg',
        );
        countEl.classList.remove('pop');
        void countEl.offsetWidth;
        countEl.classList.add('pop');
      }
    }

    const fill = appShell?.rearComboBarFill ?? hud.querySelector<HTMLElement>('.rear-combo-bar-fill');
    if (fill) {
      const deadlineStr = String(rearComboDeadlineMs);
      if (visible && fill.dataset.deadline !== deadlineStr) {
        fill.dataset.deadline = deadlineStr;
        const remainingMs = Math.max(0, rearComboDeadlineMs - performance.now());
        fill.style.animation = 'none';
        void fill.offsetWidth;
        fill.style.animation = `comboBarDrain ${remainingMs.toFixed(0)}ms linear forwards`;
      } else if (!visible && fill.dataset.deadline) {
        delete fill.dataset.deadline;
        fill.style.animation = 'none';
      }
    }
  }

  function cancelReaction(): void {
    if (faceOverrideTimer !== null) clearTimeout(faceOverrideTimer);
    faceOverrideTimer = null;
    ui.faceOverride = null;
    renderer?.cancelReaction?.();
  }

  function setTemporaryFace(face: PetFaceOverride, durationMs: number): void {
    ui.faceOverride = face;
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

  function scheduleDockAutoHide(): void {
    if (dockAutoHideTimer !== null) {
      window.clearTimeout(dockAutoHideTimer);
    }
    dockAutoHideTimer = window.setTimeout(() => {
      ui.dockOpen = false;
      render(bridge.getSnapshot(), bridge.getNowMs());
    }, 6000);
  }

  function scheduleLookUpdate(lookX: number, lookY: number): void {
    ui.lookX = lookX;
    ui.lookY = lookY;
    pendingLookX = lookX;
    pendingLookY = lookY;
    if (lookRafId !== null) return;
    lookRafId = window.requestAnimationFrame(() => {
      lookRafId = null;
      renderer?.setLook(pendingLookX, pendingLookY);
    });
  }

  function patchSlotHtml(slot: HTMLElement | null, nextHtml: string): void {
    if (!slot || slotHtmlCache.get(slot) === nextHtml) return;
    slotHtmlCache.set(slot, nextHtml);
    slot.innerHTML = nextHtml;
  }

  const simulator = options.createSimulator?.({
    getShowCutout: () => ui.showCutout,
    setShowCutout: (value) => {
      ui.showCutout = value;
      render(bridge.getSnapshot(), bridge.getNowMs());
    },
    getShowSafeZone: () => ui.showSafeZone,
    setShowSafeZone: (value) => {
      ui.showSafeZone = value;
      render(bridge.getSnapshot(), bridge.getNowMs());
    },
    getAodMode: () => simulatedSleep,
    setAodMode,
    getEditMode: () => ui.editMode,
    setEditMode,
    getForceVectorFallback: () => ui.forceVectorFallback,
    toggleForceVectorFallback: () => {
      ui.forceVectorFallback = !ui.forceVectorFallback;
      renderer?.dispose?.();
      renderer = null;
      render(bridge.getSnapshot(), bridge.getNowMs());
    },
    openDecision: () => {
      ui.decisionOpen = true;
      render(bridge.getSnapshot(), bridge.getNowMs());
    },
    resetUiState: () => {
      simulatedSleep = simulatedEdit = false;
      ui.dockOpen = false;
      ui.decisionOpen = false;
      clearHighRiskArmState(false);
    },
    requestRender: () => render(bridge.getSnapshot(), bridge.getNowMs()),
    getRenderer: () => renderer,
    getLastHaptic: () => lastHaptic,
    isWasmSupported: () => wasmSupported,
    playEmote: (reaction, face, note) => {
      performPetTouchReaction({
        reaction,
        face,
        faceDurationMs: 1300,
        haptic: 'pet_combo',
        note,
        sparkCount: 6,
        dispatchTap: false,
      });
    },
  });

  if (bridge.isMamlRuntime) {
    document.body.classList.add('maml-mode');
    ui.showCutout = false;
  }

  function ensureAppShell(root: HTMLElement): RearAppShell {
    if (appShell) return appShell;

    const canvasInnerHtml = `
      <div class="rear-canvas" id="rearCanvas">
        ${simulator ? '<div id="cameraCutoutSlot"></div><div class="safe-zone-guide" id="safeZoneGuide"></div>' : ''}
        <div class="stage-content" id="stageContent">
          <div id="microDropSlot"></div>

          <div class="hero-row">
            <div class="pet-slot" id="petSlot">
              <div class="ambient-glow" id="ambientGlow"></div>
              <div id="petArtMount"></div>
              <div class="rear-fx-layer" id="rearFxLayer"></div>
              ${renderComboHudMarkup()}
            </div>

            <div class="clock-block" id="clockBlock">
              <div class="clock-header-row">
                <div class="clock-time" id="clockTime"></div>
                <div class="clock-date" id="clockDate"></div>
              </div>
              <div class="clock-status" id="clockStatus"></div>
              <div id="statsStripSlot"></div>
              <div id="promotionSlot"></div>
              <div id="teaserSlot"></div>
            </div>
          </div>

          <div id="dockSlot"></div>
          <div id="voiceSlot"></div>
          <div id="decisionSlot"></div>
        </div>
      </div>
    `;

    root.innerHTML = simulator
      ? `
        <div class="workbench">
          <div class="stage-column">
            <div class="stage-header">
              <h1>小米 17 Pro 妙享背屏 · 1:1 交互模拟器</h1>
              <span class="stage-meta" id="stageMeta"></span>
            </div>
            <div class="rear-bezel" id="rearBezel">${canvasInnerHtml}</div>
          </div>
          <div id="sidebarMount"></div>
        </div>
      `
      : canvasInnerHtml;

    const byId = <T extends HTMLElement>(id: string): T =>
      document.getElementById(id) as T;
    const maybeById = <T extends HTMLElement>(id: string): T | null =>
      document.getElementById(id) as T | null;

    const rearComboHud = byId<HTMLElement>('rearComboHud');
    appShell = {
      stageMeta: maybeById('stageMeta'),
      rearBezel: maybeById('rearBezel'),
      rearCanvas: byId('rearCanvas'),
      cameraCutoutSlot: maybeById('cameraCutoutSlot'),
      safeZoneGuide: maybeById('safeZoneGuide'),
      stageContent: byId('stageContent'),
      microDropSlot: byId('microDropSlot'),
      petSlot: byId('petSlot'),
      ambientGlow: byId('ambientGlow'),
      petArtMount: byId('petArtMount'),
      rearFxLayer: byId('rearFxLayer'),
      rearComboHud,
      rearComboCount: rearComboHud.querySelector<HTMLElement>('.rear-combo-count'),
      rearComboBarFill: rearComboHud.querySelector<HTMLElement>('.rear-combo-bar-fill'),
      clockBlock: byId('clockBlock'),
      clockTime: byId('clockTime'),
      clockDate: byId('clockDate'),
      clockStatus: byId('clockStatus'),
      statsStripSlot: byId('statsStripSlot'),
      promotionSlot: byId('promotionSlot'),
      teaserSlot: byId('teaserSlot'),
      dockSlot: byId('dockSlot'),
      voiceSlot: byId('voiceSlot'),
      decisionSlot: byId('decisionSlot'),
      sidebarMount: maybeById('sidebarMount'),
    };

    bindPersistentInteractions(appShell);
    return appShell;
  }

  function render(snapshot: PocketPetSnapshot, nowMs: number): void {
    const root = document.getElementById('app');
    if (!root) return;

    const shell = ensureAppShell(root);
    const mode = bridge.displayMode ?? (document.hidden ? 'black' :
      simulatedSleep ? (snapshot.calibration.aodEnabled ? 'aod' : 'black') :
      simulatedEdit ? 'edit' : 'active');
    const waking = mode === 'active' && screenMode !== 'active';
    changeScreenMode(mode);
    shell.rearCanvas.dataset.display = mode;
    shell.rearCanvas.dataset.hint = mode === 'waiting' ? bridge.syncHint ?? '正在同步' : '';
    const time = formatClockTime(nowMs);
    const activeDecision = mode === 'active' ? snapshot.pendingDecisions[0] : undefined;
    const changedTask = activeDecision?.decisionId !== latestActiveDecision?.decisionId ||
      activeDecision?.expiresAt !== latestActiveDecision?.expiresAt ||
      activeDecision?.riskLevel !== latestActiveDecision?.riskLevel ||
      activeDecision?.kind !== latestActiveDecision?.kind;
    if (!activeDecision || (changedTask && latestActiveDecision)) {
      ui.decisionOpen = false;
      clearHighRiskArmState(false);
    } else if (ui.armedDecisionId) {
      ui.armedSecondsLeft = bridge.confirmation.secondsLeft(activeDecision, nowMs);
      if (!ui.armedSecondsLeft) clearHighRiskArmState();
    }
    const layer = rearLayer(snapshot, mode === 'active', ui.decisionOpen, ui.dockOpen);
    const priority = blocksInteraction(layer);
    if (priority) {
      ui.dockOpen = ui.statsPeek = false;
      ui.promotionText = null;
      if (changedTask || shell.rearCanvas.dataset.layer !== layer) {
        resetGesture();
        cancelReaction();
        shell.rearFxLayer.replaceChildren();
      }
    }
    if (layer === 'dock') ui.statsPeek = false;
    shell.rearCanvas.dataset.layer = layer;
    const working = isWorking(snapshot.agentBridge);
    ambient.update(layer === 'pet' && !ui.statsPeek && !touching && !working &&
      snapshot.activity.type === 'idle' && snapshot.calibration.ambientMotion !== false, waking);
    latestRenderedSnapshot = snapshot;
    latestActiveDecision = activeDecision;

    const expression = activeDecision || layer === 'count' ? 'waiting_decision' : snapshot.expression;
    const riveInputs = buildRiveInputs({
      expression,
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
    const styleMode = ui.aodMode ? 'editorial' : displayStyle(snapshot);
    const layout = rearLayout(cal, styleMode);
    const tx = layout.left - cal.cutoutWidth - 16 + (ui.aodMode ? ui.aodShiftX : 0);
    const ty = layout.top - 34 + (ui.aodMode ? ui.aodShiftY : 0);
    const stageTransform = `translate3d(${tx}px, ${ty}px, 0)`;

    const vw = Math.max(document.documentElement.clientWidth || 0, window.innerWidth || 0);
    const vh = Math.max(document.documentElement.clientHeight || 0, window.innerHeight || 0);
    const scaleX = vw > 0 ? vw / cal.canvasWidth : 1;
    const scaleY = vh > 0 ? vh / cal.canvasHeight : 1;

    const overlayAllowed = mode === 'active';
    if ((!overlayAllowed || ui.decisionOpen) && (rearComboCount > 0 || rearComboTimer !== null)) {
      resetRearCombo();
    }

    const voiceVisible = layer === 'voice';
    const teaserVisible = layer === 'teaser';
    const dockVisible = layer === 'dock';
    const eventLabel = [snapshot.events.poopCount ? '待清理' : '', snapshot.events.coinDrop ? '有金币' : '']
      .filter(Boolean).join(' · ');

    // 1. 增量更新外框、画布尺寸与安全区 CSS 变量（统一由 --cutout-width 派生，零双处硬编码）
    if (shell.stageMeta) {
      const metaText = `${cal.canvasWidth} × ${cal.canvasHeight} · R=${cal.cornerRadius} · ${REAR_SCREEN_STYLE_LABELS[styleMode]}`;
      if (shell.stageMeta.textContent !== metaText) {
        shell.stageMeta.textContent = metaText;
      }
    }
    if (shell.rearBezel) {
      shell.rearBezel.style.borderRadius = `${cal.cornerRadius + 12}px`;
    }
    shell.rearCanvas.classList.toggle('aod-mode', ui.aodMode);
    if (shell.rearCanvas.dataset.styleMode !== styleMode) {
      shell.rearCanvas.dataset.styleMode = styleMode;
    }
    shell.rearCanvas.style.setProperty('--cutout-width', `${cal.cutoutWidth}px`);
    shell.rearCanvas.style.width = `${cal.canvasWidth}px`;
    shell.rearCanvas.style.height = `${cal.canvasHeight}px`;
    if (bridge.isMamlRuntime) {
      shell.rearCanvas.style.transformOrigin = 'top left';
      shell.rearCanvas.style.transform = `scale(${scaleX.toFixed(5)}, ${scaleY.toFixed(5)})`;
      shell.rearCanvas.style.borderRadius = '0';
    } else {
      shell.rearCanvas.style.transformOrigin = '';
      shell.rearCanvas.style.transform = '';
      shell.rearCanvas.style.borderRadius = `${cal.cornerRadius}px`;
    }

    if (shell.cameraCutoutSlot) {
      patchSlotHtml(
        shell.cameraCutoutSlot,
        ui.showCutout
          ? `
              <div class="camera-cutout">
                <div class="lens top"></div>
                <div class="lens bottom"></div>
              </div>
            `
          : '',
      );
    }
    if (shell.safeZoneGuide) {
      const { width: safeW, height: safeH } = layout;
      shell.safeZoneGuide.style.transform = stageTransform;
      shell.safeZoneGuide.classList.toggle('visible', ui.showSafeZone);
      shell.safeZoneGuide.dataset.guideLabel = `安全交互区 ${safeW}×${safeH}（左侧 ${cal.cutoutWidth}px 双摄禁区）`;
    }

    shell.stageContent.style.transform = stageTransform;
    shell.stageContent.style.setProperty('--stage-height', layout.height + 'px');
    shell.stageContent.style.setProperty('--pet-size', layout.petSize + 'px');
    shell.stageContent.style.setProperty('--clock-right', layout.clockRight + 'px');
    shell.stageContent.style.setProperty('--clock-inset', layout.clockInset + 'px');
    shell.stageContent.style.setProperty('--clock-width', layout.clockWidth + 'px');
    shell.stageContent.style.setProperty('--care-width', layout.careWidth + 'px');
    shell.stageContent.style.setProperty('--approval-width', layout.approvalWidth + 'px');
    shell.ambientGlow.classList.toggle(
      'promotion-glow',
      Boolean(ui.promotionText && overlayAllowed),
    );

    // 2. 增量更新文本与按需浮层槽位
    patchSlotHtml(
      shell.microDropSlot,
      layer === 'events' && !ui.statsPeek
        ? `<div class="micro-drop-bar"><button class="micro-pill" data-act="open-care">${eventLabel}</button></div>`
        : '',
    );
    patchSlotHtml(shell.clockTime, renderRearClockMarkup(time, styleMode));
    const progress = styleMode === 'companion' ? workProgress(snapshot.agentBridge, nowMs) : '';
    const dateText = progress || formatRearDate(nowMs, styleMode);
    shell.clockDate.hidden = layer === 'decision' || ui.aodMode || styleMode === 'zen';
    if (shell.clockDate.textContent !== dateText) shell.clockDate.textContent = dateText;
    const peekActive = ui.statsPeek && overlayAllowed;
    const statusSummary = !overlayAllowed
      ? describeRearAodStatus(snapshot)
      : describeRearStatus(snapshot);
    shell.clockStatus.classList.toggle('stats-peek', peekActive);
    shell.clockStatus.classList.toggle(
      'muted-quiet',
      styleMode === 'zen' && !ui.aodMode && !peekActive && statusSummary.tone === 'idle',
    );
    const statusTone = peekActive ? 'accent' : statusSummary.tone;
    if (shell.clockStatus.dataset.tone !== statusTone) {
      shell.clockStatus.dataset.tone = statusTone;
    }
    const statusText = peekActive
      ? formatStatsPeekLine(snapshot)
      : statusSummary.text;
    shell.clockStatus.hidden = !overlayAllowed || (priority && layer !== 'count') || dockVisible || (!peekActive &&
      (statusSummary.tone === 'idle' || layer === 'events' || Boolean(ui.promotionText)));
    if (shell.clockStatus.textContent !== statusText) {
      shell.clockStatus.textContent = statusText;
    }
    const showStatsStrip = shouldShowRearStatsStrip({
      mode: styleMode,
      snapshot,
      overlayAllowed: overlayAllowed && !priority && !dockVisible,
      peekActive,
    });
    patchSlotHtml(
      shell.statsStripSlot,
      showStatsStrip ? renderRearStatsStrip(snapshot, peekActive) : '',
    );
    patchSlotHtml(
      shell.promotionSlot,
      layer === 'pet' && !peekActive && ui.promotionText
        ? `<div class="promotion-toast">${ui.promotionText}</div>`
        : '',
    );
    const isDangerDecision =
      activeDecision?.riskLevel === 'high' || activeDecision?.riskLevel === 'critical';
    patchSlotHtml(
      shell.teaserSlot,
      teaserVisible && activeDecision
        ? `
            <button class="decision-teaser${isDangerDecision ? ' is-danger' : ''}" data-act="open-decision">
              <span class="amber-dot${isDangerDecision ? ' danger' : ''}"></span>
              <span class="decision-teaser-label"></span>
              <svg class="decision-teaser-chevron" viewBox="0 0 16 16" aria-hidden="true"><path d="M6 3.5 10.5 8 6 12.5"/></svg>
            </button>
          `
        : '',
    );
    const teaser = shell.teaserSlot.querySelector('.decision-teaser-label');
    if (teaser && activeDecision) {
      teaser.textContent = pendingCount(snapshot) > 1
        ? pendingCount(snapshot) + ' 项待确认' : activeDecision.source + ' · 待确认';
    }
    const isSick = snapshot.stats.isSick;
    patchSlotHtml(
      shell.dockSlot,
      dockVisible
        ? `
            <div class="care-dock" data-stop-prop="true">
              <button class="care-btn" data-act="feed">
                <span class="care-btn-head">
                  <svg class="care-btn-icon" viewBox="0 0 18 18" aria-hidden="true"><path d="M3 9h12c0 3.3-2.5 5.6-6 5.6S3 12.3 3 9Z"/><path d="M6.2 6.2c0-1 .7-1.6.7-2.4M9 5.8c0-1 .7-1.6.7-2.4M11.8 6.2c0-1 .7-1.6.7-2.4"/></svg>
                  <span>喂食</span>
                </span>
                <small>${snapshot.inventory.food} 份</small>
              </button>
              <button class="care-btn" data-act="clean">
                <span class="care-btn-head">
                  <svg class="care-btn-icon" viewBox="0 0 18 18" aria-hidden="true"><path d="M9 2.6C6.4 6 4.6 8.3 4.6 10.7a4.4 4.4 0 1 0 8.8 0C13.4 8.3 11.6 6 9 2.6Z"/></svg>
                  <span>清洁</span>
                </span>
                <small>${snapshot.events.poopCount ? '待清理 ×' + snapshot.events.poopCount : '清洁 ' + snapshot.stats.hygiene}</small>
              </button>
              <button class="care-btn" data-act="${isSick ? 'medicine' : 'work'}">
                <span class="care-btn-head">
                  ${isSick ? '<svg class="care-btn-icon" viewBox="0 0 18 18" aria-hidden="true"><path d="M9 14.8s-5.3-3.4-5.3-7.2a3.1 3.1 0 0 1 5.3-2.1 3.1 3.1 0 0 1 5.3 2.1c0 3.8-5.3 7.2-5.3 7.2Z"/></svg>' : '<svg class="care-btn-icon" viewBox="0 0 18 18" aria-hidden="true"><rect x="3" y="5.5" width="12" height="9" rx="2"/><path d="M6.5 5.5V4.2A1.2 1.2 0 0 1 7.7 3h2.6a1.2 1.2 0 0 1 1.2 1.2v1.3"/></svg>'}
                  <span>${isSick ? '用药' : '打工'}</span>
                </span>
                <small>${isSick ? `${snapshot.inventory.medicine} 份` : snapshot.activity.type === 'working' ? '进行中' : '2 小时'}</small>
              </button>
              ${snapshot.events.coinDrop > 0 ? `<button class="care-btn" data-act="collect_coins"><span>拾取金币</span><small>+${snapshot.events.coinDrop}</small></button>` : ''}
              <button class="care-btn" data-act="trigger-voice">
                <span class="care-btn-head">
                  <svg class="care-btn-icon" viewBox="0 0 18 18" aria-hidden="true"><rect x="6.6" y="2.8" width="4.8" height="7.6" rx="2.4"/><path d="M4.2 8.8a4.8 4.8 0 0 0 9.6 0M9 13.6v2.1"/></svg>
                  <span>语音</span>
                </span>
                <small>单击收音</small>
              </button>
            </div>
          `
        : '',
    );
    patchSlotHtml(
      shell.voiceSlot,
      voiceVisible
        ? `
            <div class="voice-banner" data-stop-prop="true" data-act="dismiss-voice">
              <span class="voice-lead"><span class="voice-dot" aria-hidden="true"></span><span class="voice-text"></span></span>
              <span class="voice-route-tag">${snapshot.voice.silentSubtitleOnly ? '静音字幕' : snapshot.voice.route === 'mac_mic' ? '电脑麦' : '本机麦'}</span>
            </div>
          `
        : '',
    );
    patchSlotHtml(
      shell.decisionSlot,
      layer === 'decision' && activeDecision
        ? renderDecisionOverlayMarkup({
            decision: activeDecision,
            armedDecisionId: ui.armedDecisionId,
            armedSecondsLeft: ui.armedSecondsLeft,
          })
        : '',
    );

    const subtitle = shell.voiceSlot.querySelector('.voice-text');
    if (subtitle) subtitle.textContent = snapshot.voice.replyText ?? snapshot.voice.transcript ?? '正在聆听…';
    if (ui.decisionOpen && activeDecision) bindDecisionText(shell.decisionSlot, activeDecision);

    // 3. 桌面模拟器侧栏增量刷新（仅开发入口挂载；正在编辑输入框时由模拟器自行跳过）
    if (simulator && shell.sidebarMount && !simulator.isEditingInput()) {
      patchSlotHtml(shell.sidebarMount, simulator.renderSidebar(snapshot, riveInputs));
    }

    // 4. 复用同一个宠物渲染器实例
    const effectiveFace = overlayAllowed ? ui.faceOverride : null;
    if (mode === 'black' || mode === 'waiting') {
      shell.petArtMount.replaceChildren();
      return;
    }
    if (!renderer) {
      renderMountSeq += 1;
      const mountSeq = renderMountSeq;
      renderer = new CeramicVectorRendererAdapter(
        shell.petArtMount,
        riveInputs,
        expression,
        effectiveFace,
      );
      const riveLoader = window.__POCKET_PET_RIVE_LOADER__;
      if (
        mode === 'active' && REAR_RIV_ASSET_MANIFEST.hasRivAsset &&
        !ui.forceVectorFallback &&
        wasmSupported &&
        riveLoader
      ) {
        void createRearPetRenderer({
          container: shell.petArtMount,
          initialInputs: riveInputs,
          expression,
          faceOverride: effectiveFace,
          rivAssetSrc: REAR_RIV_ASSET_MANIFEST.rivAssetSrc,
          riveLoader,
          forceVectorFallback: ui.forceVectorFallback,
          wasmDetector: () => wasmSupported,
        }).then((upgraded) => {
          if (mountSeq !== renderMountSeq) {
            upgraded.dispose?.();
            return;
          }
          renderer = upgraded;
          const backendBadge = document.getElementById('renderBackendValue');
          if (backendBadge) {
            backendBadge.textContent = `${upgraded.backend} · WASM ${wasmSupported ? 'ON' : 'OFF'}`;
          }
        });
      }
    } else {
      renderer.update(expression, riveInputs, effectiveFace);
    }

    updateRearComboHud();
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

  function playRearPetTap(
    params: RearPetTapParams,
    settle: boolean,
    comboCount: number,
  ): void {
    if (settle) {
      const working = isWorking(bridge.getSnapshot().agentBridge);
      setTemporaryFace(working && comboCount === 1 ? 'wink' : params.face, params.faceDurationMs);
      dispatchRearTap(comboCount);
      renderer?.triggerReaction(working && comboCount === 1 ? 'peek' : params.reaction);
    } else {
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

  function playRearComboCelebration(
    celebration: Exclude<ComboCelebration, 'none'>,
    count: number,
    originPctX: number,
    originPctY: number,
  ): void {
    const settle = shouldSettlePetTap(count);
    const isFullGlow = celebration === 'full_glow';
    const face: PetFaceOverride =
      celebration === 'warm_hop'
        ? 'wink'
        : celebration === 'spark_burst'
          ? 'sparkle'
          : celebration === 'ring_spin'
            ? 'proud'
            : 'sparkle';
    setTemporaryFace(face, isFullGlow ? 1500 : 1150);

    let bonusCoins = 0;
    if (settle) {
      bonusCoins = dispatchRearTap(count);
    } else {
      render(bridge.getSnapshot(), bridge.getNowMs());
    }

    const reaction: PetReactionKind =
      celebration === 'warm_hop'
        ? 'dance'
        : celebration === 'spark_burst'
          ? 'fluff'
          : 'spin';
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
    const snapshot = bridge.getSnapshot();
    const slotSize = rearLayout(snapshot.calibration, displayStyle(snapshot)).petSize;
    rearComboAnchor = computeRearComboAnchor(relX, relY, slotSize);
    scheduleRearComboTimeout(count);

    const originPctX = relX * 100;
    const originPctY = relY * 100;
    const settle = shouldSettlePetTap(count);
    const celebration = comboCelebrationFor(count);

    updateRearComboHud();

    if (celebration !== 'none') {
      playRearComboCelebration(celebration, count, originPctX, originPctY);
      return;
    }

    const tier = comboTierFor(count);
    const tieredHaptic = rearComboHapticFor(count);
    const tieredSparkCount = 3 + tier * 2;

    if (relY < 0.36) {
      playRearPetTap(
        {
          reaction: 'headpat',
          face: count >= 6 ? 'cozy' : 'happy_squint',
          faceDurationMs: 950,
          haptic: tieredHaptic,
          note: `摸摸头`,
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
          face: count >= 6 ? 'wink' : 'wow',
          faceDurationMs: 900,
          haptic: tieredHaptic,
          note: `痒痒的~`,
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
        face: count >= 8 ? 'dizzy' : 'shy',
        faceDurationMs: 900,
        haptic: tieredHaptic,
        note: `别戳脸啦`,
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
    let cachedPetRect: DOMRect | null = null;

    const updateLookFromClient = (clientX: number, clientY: number) => {
      const rect = cachedPetRect ?? petSlot.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) return;
      const lookX = ((clientX - rect.left) / rect.width - 0.5) * 140;
      const lookY = ((clientY - rect.top) / rect.height - 0.5) * 140;
      scheduleLookUpdate(lookX, lookY);
      scheduleLookReset();
    };

    const resetPointer = () => {
      touching = false;
      pointerId = null;
      cachedPetRect = null;
      petSlot.classList.remove('pressing');
    };

    resetGesture = () => {
      resetPointer();
      suppressNextClick = false;
    };
    petSlot.addEventListener('pointerdown', (e) => {
      e.stopPropagation();
      if (ui.editMode || blocksInteraction(rearLayer(bridge.getSnapshot(), true, ui.decisionOpen, ui.dockOpen))) return;
      touching = true;
      ambient.stop();
      cancelReaction();
      render(bridge.getSnapshot(), bridge.getNowMs());
      pointerId = e.pointerId;
      petSlot.setPointerCapture(e.pointerId);
      startX = e.clientX;
      startY = e.clientY;
      startTime = performance.now();
      maxMove = 0;
      cachedPetRect = petSlot.getBoundingClientRect();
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
      const rect = cachedPetRect ?? petSlot.getBoundingClientRect();
      const relX =
        rect.width > 0 ? Math.min(1, Math.max(0, (e.clientX - rect.left) / rect.width)) : 0.5;
      const relY =
        rect.height > 0 ? Math.min(1, Math.max(0, (e.clientY - rect.top) / rect.height)) : 0.5;
      resetPointer();
      lastTouchAt = performance.now();
      render(bridge.getSnapshot(), bridge.getNowMs());
      suppressNextClick = true;
      lastPetGestureAt = performance.now();

      // 超过 480ms 视为长按/中途放弃，不与系统壁纸切换手势冲突
      if (durationMs > 480 && maxMove < 20) return;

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

      if (dy <= -24 && Math.abs(dy) > Math.abs(dx) * 1.15) {
        if (ui.dockOpen) ui.dockOpen = false;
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

      if (dy >= 24 && Math.abs(dy) > Math.abs(dx) * 1.15) {
        ui.dockOpen = !ui.dockOpen;
        if (ui.dockOpen) scheduleDockAutoHide();
        render(bridge.getSnapshot(), bridge.getNowMs());
        emitRearFx('hold_25', ui.dockOpen ? '照料栏' : undefined);
        return;
      }

      if (maxMove < 20) {
        handlePetShortTap(relX, relY);
      }
    });

    petSlot.addEventListener('lostpointercapture', e => {
      if (pointerId !== e.pointerId) return;
      resetPointer();
      render(bridge.getSnapshot(), bridge.getNowMs());
    });
    petSlot.addEventListener('pointercancel', () => {
      resetPointer();
      render(bridge.getSnapshot(), bridge.getNowMs());
    });
    petSlot.addEventListener('pointerleave', () => {
      petSlot.classList.remove('pressing');
    });
    petSlot.addEventListener('click', (e) => {
      e.stopPropagation();
      if (suppressNextClick) suppressNextClick = false;
    });
  }

  function handleRearActionClick(
    btn: HTMLElement,
    activeDecision?: PendingDecision,
  ): void {
    const act = btn.dataset.act;
    if (document.hidden || screenMode !== 'active' || ui.editMode || ui.aodMode) {
      clearHighRiskArmState();
      return;
    }
    switch (act) {
      case 'disarm-high-risk':
        clearHighRiskArmState(true);
        render(bridge.getSnapshot(), bridge.getNowMs());
        break;
      case 'arm-high-risk':
      case 'confirm-high-risk':
      case 'approve-decision':
      case 'deny-decision':
      case 'defer-decision':
      case 'select-option': {
        const current = bridge.getSnapshot().pendingDecisions[0];
        if (!ui.decisionOpen || !current || !activeDecision ||
            current.decisionId !== activeDecision.decisionId ||
            current.riskLevel !== activeDecision.riskLevel ||
            current.kind !== activeDecision.kind ||
            current.createdAt !== activeDecision.createdAt ||
            current.expiresAt !== activeDecision.expiresAt ||
            (act === 'confirm-high-risk' && current.riskLevel !== 'high') ||
            (act === 'approve-decision' && current.riskLevel === 'high')) {
          clearHighRiskArmState();
          render(bridge.getSnapshot(), bridge.getNowMs());
          break;
        }
        if (act === 'arm-high-risk') {
          armHighRiskDecision(current);
          break;
        }
        const outcome = act === 'deny-decision' ? 'denied' :
          act === 'defer-decision' ? 'deferred' : act === 'select-option' ? 'selected' : 'approved';
        ui.decisionOpen = false;
        const sent = bridge.dispatch({
          type: 'resolve_decision',
          resolution: {
            decisionId: current.decisionId, outcome,
            ...(outcome === 'selected' ? { selectedOptionId: btn.dataset.optionId } : {}),
            resolvedFrom: 'rearscreen', resolvedAt: bridge.getNowMs(),
          },
        });
        clearHighRiskArmState();
        if (!sent) {
          ui.decisionOpen = true;
          render(bridge.getSnapshot(), bridge.getNowMs());
        } else if (!bridge.isMamlRuntime && !bridge.getSnapshot().pendingDecisions.some(
          d => d.decisionId === current.decisionId)) {
          emitRearFx('pet_tap', outcome === 'approved' ? '已批准' : outcome === 'selected' ? '已选定' : '已拒绝');
        }
        break;
      }
      case 'feed':
      case 'medicine': {
        const before = bridge.getSnapshot();
        const feed = act === 'feed';
        if ((feed ? before.inventory.food : before.inventory.medicine) <= 0) {
          emitRearFx('pet_tap', feed ? '缺少食物' : '缺少药品');
          break;
        }
        if (!bridge.dispatch({ type: act })) break;
        setTemporaryFace(feed ? 'chomp' : 'happy_squint', 1100);
        renderer?.triggerReaction(feed ? 'feed' : 'headpat');
        if (!bridge.isMamlRuntime) {
          const after = bridge.getSnapshot();
          const delta = feed ? after.stats.hunger - before.stats.hunger : after.stats.health - before.stats.health;
          emitRearFx('care_feed', '+' + delta + (feed ? ' 饱食' : ' 健康'), { sparkCount: 4 });
        }
        scheduleDockAutoHide();
        break;
      }
      case 'clean':
        setTemporaryFace('happy_squint', 1000);
        if (!bridge.dispatch({ type: 'clean' })) break;
        renderer?.triggerReaction('clean');
        if (!bridge.isMamlRuntime) emitRearFx('care_clean', '焕然一新', { sparkCount: 5 });
        scheduleDockAutoHide();
        break;
      case 'work':
        if (!bridge.dispatch({
          type: 'start_activity',
          activityType: 'working',
          label: '安静桌面打工中',
          durationHours: 2,
        })) break;
        ui.dockOpen = false;
        render(bridge.getSnapshot(), bridge.getNowMs());
        renderer?.triggerReaction('hop');
        if (!bridge.isMamlRuntime) emitRearFx('pet_tap', '开始 2h 打工', { sparkCount: 3 });
        break;
      case 'collect_coins':
        setTemporaryFace('happy_squint', 1000);
        if (!bridge.dispatch({ type: 'collect_coins' })) break;
        renderer?.triggerReaction('coin');
        if (!bridge.isMamlRuntime) emitRearFx('coin_drop', '金币入袋', { sparkCount: 5 });
        break;
      case 'trigger-voice':
        ui.dockOpen = false;
        bridge.triggerVoice();
        if (!bridge.isMamlRuntime) emitRearFx('pet_tap');
        break;
      case 'dismiss-voice':
        options.onDismissVoice?.();
        break;
      case 'open-care':
        ui.dockOpen = true;
        scheduleDockAutoHide();
        render(bridge.getSnapshot(), bridge.getNowMs());
        break;
      case 'open-decision':
        emitRearFx('pet_tap');
        ui.decisionOpen = true;
        ui.dockOpen = false;
        render(bridge.getSnapshot(), bridge.getNowMs());
        break;
    }
  }

  function bindPersistentInteractions(shell: RearAppShell): void {
    const { rearCanvas: canvas, petSlot, clockBlock, sidebarMount } = shell;

    // 真机只能由宿主唤醒。跨入编辑或息屏时丢弃未结束的触摸。
    for (const name of ['pointerdown', 'pointermove', 'pointerup', 'click']) {
      canvas.addEventListener(name, event => {
        if (screenMode !== 'active') {
          event.stopImmediatePropagation();
          event.preventDefault();
        } else if (name === 'pointerdown') markActive();
      }, true);
    }
    bindPetGestures(petSlot);

    // 轻点右侧时钟区：3.5 秒高亮四维状态速览并显示等级与昵称
    clockBlock.addEventListener('click', (e) => {
      if ((e.target as HTMLElement | null)?.closest('[data-act]')) {
        return;
      }
      e.stopPropagation();
      if (ui.editMode || ui.decisionOpen) return;
      toggleStatsPeek();
    });

    canvas.addEventListener('click', (e) => {
      const target = e.target as HTMLElement | null;
      const actEl = target?.closest<HTMLElement>('[data-act]');
      if (actEl) {
        e.stopPropagation();
        handleRearActionClick(actEl, latestActiveDecision);
        return;
      }
      if (target?.closest('[data-stop-prop="true"]')) {
        e.stopPropagation();
        return;
      }
      if (performance.now() - lastPetGestureAt < 350) return;
      if (ui.editMode || ui.decisionOpen) return;
      ui.dockOpen = !ui.dockOpen;
      if (ui.dockOpen) scheduleDockAutoHide();
      render(bridge.getSnapshot(), bridge.getNowMs());
    });

    canvas.addEventListener('pointerenter', () => {
      cachedCanvasRect = canvas.getBoundingClientRect();
    });
    canvas.addEventListener('pointermove', (e) => {
      if (ui.aodMode || e.pointerType === 'touch') return;
      const rect = cachedCanvasRect ?? canvas.getBoundingClientRect();
      cachedCanvasRect = rect;
      if (rect.width <= 0 || rect.height <= 0) return;
      const lookX = ((e.clientX - rect.left) / rect.width - 0.5) * 100;
      const lookY = ((e.clientY - rect.top) / rect.height - 0.5) * 100;
      scheduleLookUpdate(lookX, lookY);
    });
    window.addEventListener('resize', () => {
      cachedCanvasRect = null;
    });

    if (simulator && sidebarMount) {
      simulator.bindSidebarEvents(sidebarMount, () => latestRenderedSnapshot);
    }
  }

  function showPromotionCue(text: string): void {
    if (screenMode !== 'active' || rearLayer(bridge.getSnapshot(), true, ui.decisionOpen, ui.dockOpen) !== 'pet') return;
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
      : `阶位晋升 · ${ASCENSION_TIER_LABELS[next.pet.ascensionTier ?? 0] ?? '初成'}`;
    showPromotionCue(text);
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
      emitRearFx('care_feed', '主屏喂食 +' + (next.stats.hunger - prev.stats.hunger), { sparkCount: 4 });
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
      emitRearFx('care_feed', '主屏照料 +' + (next.stats.health - prev.stats.health), { sparkCount: 4 });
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

  if (!bridge.isMamlRuntime) document.addEventListener('visibilitychange', () => {
    render(bridge.getSnapshot(), bridge.getNowMs());
  });

  bridge.subscribe((snapshot, nowMs, meta) => {
    const prev = prevRenderedSnapshot;
    const wasActive = screenMode === 'active';
    prevRenderedSnapshot = snapshot;
    render(snapshot, nowMs);
    const active = screenMode === 'active';
    const layer = rearLayer(snapshot, active, ui.decisionOpen, ui.dockOpen);
    const free = active && wasActive && !touching && performance.now() - lastTouchAt > 1300 &&
      !ui.statsPeek && !ui.faceOverride && !pendingCount(snapshot) && layer === 'pet';
    const cue = workCues.observe(snapshot.agentBridge, nowMs, free && !meta?.feedback);
    if (!active) return;
    if (meta?.feedback) {
      emitRearFx('pet_tap', meta.feedback);
    }
    if (cue) {
      setTemporaryFace(cue === 'completed' ? 'proud' : 'shy', 1200);
      render(bridge.getSnapshot(), bridge.getNowMs());
      if (cue === 'completed') renderer?.triggerReaction('hop');
      emitRearFx('pet_tap', cue === 'completed' ? '任务完成' : '任务未完成');
      return;
    }
    if (prev && free && !meta?.promotionPreview && (!bridge.isMamlRuntime || meta?.fromRemote)) {
      announcePromotion(prev, snapshot);
    }
    if (meta?.promotionPreview) {
      const tier = snapshot.pet.ascensionTier ?? 0;
      showPromotionCue(`阶位晋升 · ${ASCENSION_TIER_LABELS[tier] ?? '初成'}`);
    }
    if (meta?.fromRemote && prev && free && !ui.promotionText) {
      reactToRemoteMainAppDelta(prev, snapshot);
    }
  });

  if (bridge.isMamlRuntime) {
    const syncViewport = () => render(bridge.getSnapshot(), bridge.getNowMs());
    window.addEventListener('resize', syncViewport);
    window.requestAnimationFrame(syncViewport);
    window.setTimeout(syncViewport, 250);
  }
}
