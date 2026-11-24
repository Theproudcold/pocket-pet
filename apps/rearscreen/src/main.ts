import './styles.css';
import type { PendingDecision, PocketPetSnapshot } from '@pocket-pet/protocol';
import { createRearScreenBridge, SimulatorBridge } from './bridge.js';
import { buildRiveInputs, PlaceholderPetRenderer } from './petCanvas.js';

/** 高危决策背屏强制长按防误触时长（毫秒） */
const HIGH_RISK_HOLD_MS = 1000;

interface UiState {
  dockOpen: boolean;
  decisionOpen: boolean;
  showCutout: boolean;
  showSafeZone: boolean;
  aodMode: boolean;
  aodShiftX: number;
  aodShiftY: number;
  lookX: number;
  lookY: number;
}

const ui: UiState = {
  dockOpen: false,
  decisionOpen: false,
  showCutout: true,
  showSafeZone: false,
  aodMode: false,
  aodShiftX: 0,
  aodShiftY: 0,
  lookX: 0,
  lookY: 0,
};

const bridge = createRearScreenBridge();
let renderer: PlaceholderPetRenderer | null = null;
let dockAutoHideTimer: number | null = null;

if (bridge.isMamlRuntime) {
  document.body.classList.add('maml-mode');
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

function mountDecisionHoldButton(
  button: HTMLButtonElement,
  onConfirmed: () => void,
): void {
  const fill = button.querySelector('.hold-fill') as HTMLElement | null;
  let rafId: number | null = null;
  let startAt = 0;

  const reset = () => {
    if (rafId !== null) {
      window.cancelAnimationFrame(rafId);
      rafId = null;
    }
    if (fill) fill.style.width = '0%';
  };

  const step = (ts: number) => {
    const progress = Math.min(1, (ts - startAt) / HIGH_RISK_HOLD_MS);
    if (fill) fill.style.width = `${(progress * 100).toFixed(1)}%`;
    if (progress >= 1) {
      reset();
      onConfirmed();
      return;
    }
    rafId = window.requestAnimationFrame(step);
  };

  button.addEventListener('pointerdown', (e) => {
    e.stopPropagation();
    startAt = performance.now();
    rafId = window.requestAnimationFrame(step);
  });
  button.addEventListener('pointerup', reset);
  button.addEventListener('pointerleave', reset);
  button.addEventListener('pointercancel', reset);
}

function renderDecisionOverlay(decision: PendingDecision): string {
  const riskLabelMap: Record<PendingDecision['riskLevel'], string> = {
    low: '常规确认',
    medium: '中风险',
    high: '高危 · 需长按 1s',
    critical: '极高危 · 强制主屏',
  };

  let controlsHtml = '';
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
    controlsHtml = `
      <div class="decision-actions">
        <button class="decision-btn" data-act="deny-decision"><span class="btn-label">拒绝</span></button>
        <button class="decision-btn hold-danger" data-act="hold-approve">
          <div class="hold-fill"></div>
          <span class="btn-label">长按 1s 批准</span>
        </button>
      </div>
    `;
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
  }

  const riveInputs = buildRiveInputs({
    expression: snapshot.expression,
    stage: snapshot.pet.stage,
    isDarkCanvas: true,
    isAod: ui.aodMode,
    lookX: ui.lookX,
    lookY: ui.lookY,
  });

  const cal = snapshot.calibration;
  const stageTransform = ui.aodMode
    ? `translate(${ui.aodShiftX}px, ${ui.aodShiftY}px)`
    : 'translate(0px, 0px)';

  const microDrops: string[] = [];
  if (!ui.aodMode && snapshot.events.poopCount > 0) {
    microDrops.push(
      `<button class="micro-pill" data-act="clean">待清理 ×${snapshot.events.poopCount}</button>`,
    );
  }
  if (!ui.aodMode && snapshot.events.coinDrop > 0) {
    microDrops.push(
      `<button class="micro-pill" data-act="collect_coins">拾取 +${snapshot.events.coinDrop} 金币</button>`,
    );
  }

  const voiceVisible = !ui.aodMode && snapshot.voice.status !== 'idle';
  const teaserVisible = !ui.aodMode && !ui.dockOpen && !ui.decisionOpen && !voiceVisible && Boolean(activeDecision);
  const dockVisible = !ui.aodMode && ui.dockOpen && !ui.decisionOpen && !voiceVisible;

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
            style="width:${cal.canvasWidth}px;height:${cal.canvasHeight}px;border-radius:${cal.cornerRadius}px"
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
              <div class="ambient-glow"></div>

              ${microDrops.length > 0 ? `<div class="micro-drop-bar">${microDrops.join('')}</div>` : ''}

              <div class="pet-slot" id="petSlot"></div>

              <div class="clock-block">
                <div class="clock-time">${time}</div>
                <div class="clock-subtitle">${date} · ${describeStatusLine(snapshot)}</div>
              </div>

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

              ${ui.decisionOpen && activeDecision ? renderDecisionOverlay(activeDecision) : ''}
            </div>
          </div>
        </div>
      </div>

      ${renderSidebar(snapshot, riveInputs)}
    </div>
  `;

  // 挂载宠物渲染器
  const petSlot = document.getElementById('petSlot');
  if (petSlot) {
    renderer = new PlaceholderPetRenderer(petSlot, riveInputs);
  }

  bindInteractions(snapshot, activeDecision);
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
          <button class="sim-btn" data-sim="dec-high">高危审批（长按 1s）</button>
          <button class="sim-btn" data-sim="dec-critical">极高危（拦截）</button>
          <button class="sim-btn" data-sim="dec-choice">多选决策（3 选 1）</button>
          <button class="sim-btn ${snapshot.agentBridge.activeCount > 0 ? 'active' : ''}" data-sim="toggle-agent">切换伴工态</button>
          <button class="sim-btn" data-sim="toggle-voice">模拟静音字幕</button>
          <button class="sim-btn" data-sim="reset" style="grid-column: span 2">重置初始状态</button>
        </div>
      </div>

      <div class="sim-section">
        <h3>状态机 & Rive Inputs 监视</h3>
        <dl class="kv-table">
          <dt>LV / 阶段</dt><dd>LV.${snapshot.pet.level} (${snapshot.pet.stage})</dd>
          <dt>经验 / 金币</dt><dd>${snapshot.pet.exp} EXP / ${snapshot.pet.coins}</dd>
          <dt>四维数值</dt><dd>饱 ${snapshot.stats.hunger} · 洁 ${snapshot.stats.hygiene} · 乐 ${snapshot.stats.mood} · 健 ${snapshot.stats.health}</dd>
          <dt>expression</dt><dd>${snapshot.expression}</dd>
          <dt>Rive.mood</dt><dd>${riveInputs.mood}</dd>
          <dt>Rive.stage</dt><dd>${riveInputs.stage}</dd>
          <dt>Rive.isAod</dt><dd>${String(riveInputs.isAod)}</dd>
        </dl>
      </div>
    </aside>
  `;
}

function bindInteractions(snapshot: PocketPetSnapshot, activeDecision?: PendingDecision): void {
  const canvas = document.getElementById('rearCanvas');
  const petSlot = document.getElementById('petSlot');

  // 轻触宠物直接抚摸；轻触画布空白处按需浮出毛玻璃照料胶囊
  petSlot?.addEventListener('click', (e) => {
    e.stopPropagation();
    if (ui.aodMode) {
      ui.aodMode = false;
      render(bridge.getSnapshot(), bridge.getNowMs());
      return;
    }
    bridge.dispatch({ type: 'pet_tap' });
    renderer?.triggerPulse('tap');
  });

  canvas?.addEventListener('click', () => {
    if (ui.aodMode) {
      ui.aodMode = false;
      render(bridge.getSnapshot(), bridge.getNowMs());
      return;
    }
    if (ui.decisionOpen) return;
    ui.dockOpen = !ui.dockOpen;
    if (ui.dockOpen) {
      scheduleDockAutoHide();
    }
    render(bridge.getSnapshot(), bridge.getNowMs());
  });

  // 视线跟随指针微动（映射到 Rive lookX / lookY）
  canvas?.addEventListener('pointermove', (e) => {
    if (ui.aodMode) return;
    const rect = canvas.getBoundingClientRect();
    ui.lookX = ((e.clientX - rect.left) / rect.width - 0.5) * 100;
    ui.lookY = ((e.clientY - rect.top) / rect.height - 0.5) * 100;
  });

  document.querySelectorAll('[data-stop-prop="true"]').forEach((el) => {
    el.addEventListener('click', (e) => e.stopPropagation());
  });

  // 绑定背屏动作按钮
  document.querySelectorAll<HTMLButtonElement>('[data-act]').forEach((btn) => {
    const act = btn.dataset.act;
    if (act === 'hold-approve' && activeDecision) {
      mountDecisionHoldButton(btn, () => {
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
      });
      return;
    }

    btn.addEventListener('click', (e) => {
      e.stopPropagation();
      switch (act) {
        case 'feed':
          bridge.dispatch({ type: 'feed' });
          renderer?.triggerPulse('feed');
          scheduleDockAutoHide();
          break;
        case 'clean':
          bridge.dispatch({ type: 'clean' });
          scheduleDockAutoHide();
          break;
        case 'medicine':
          bridge.dispatch({ type: 'medicine' });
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
          break;
        case 'collect_coins':
          bridge.dispatch({ type: 'collect_coins' });
          break;
        case 'close-dock':
          ui.dockOpen = false;
          render(bridge.getSnapshot(), bridge.getNowMs());
          break;
        case 'open-decision':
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
            ui.dockOpen = false;
            ui.decisionOpen = false;
            bridge.reset();
            break;
        }
      });
    });
  }
}

bridge.subscribe((snapshot, nowMs) => {
  render(snapshot, nowMs);
});
