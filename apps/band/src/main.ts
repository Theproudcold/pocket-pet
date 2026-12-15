import { BAND_SNAPSHOT_MAX_BYTES } from '@pocket-pet/protocol';
import { BandSimulatorBridge } from './bridge.js';
import {
  BandInteractionController,
  getActiveTopDecision,
} from './controller.js';
import { parseBandPairingInput } from './liveBridge.js';
import { getBandMoodLabel, renderBandPetSvg } from './petArt.js';
import {
  BAND_SCREEN_PRESETS,
  DEFAULT_BAND_MODEL,
  type BandModelId,
} from './presets.js';
import './styles.css';

const bridge = new BandSimulatorBridge();
const controller = new BandInteractionController();

let currentModel: BandModelId = DEFAULT_BAND_MODEL;
let pairingInputDraft = '';
let toastMessage = '';
let toastTimer: number | null = null;
let armResetTimer: number | null = null;
let tapAnimActive = false;

function showToast(msg: string): void {
  toastMessage = msg;
  if (toastTimer !== null) window.clearTimeout(toastTimer);
  toastTimer = window.setTimeout(() => {
    toastMessage = '';
    toastTimer = null;
    render();
  }, 1800);
  render();
}

function scheduleArmCleanup(expiresAt: number): void {
  if (armResetTimer !== null) window.clearTimeout(armResetTimer);
  const delay = Math.max(50, expiresAt - bridge.getNowMs() + 20);
  armResetTimer = window.setTimeout(() => {
    armResetTimer = null;
    render();
  }, delay);
}

function escapeHtml(raw: string): string {
  return raw
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
}

function formatClock(nowMs: number): string {
  const date = new Date(nowMs);
  const hh = String(date.getHours()).padStart(2, '0');
  const mm = String(date.getMinutes()).padStart(2, '0');
  return `${hh}:${mm}`;
}

function renderBandInner(): string {
  const snap = bridge.getSnapshot();
  const nowMs = bridge.getNowMs();
  const status = bridge.getStatus();
  const page = controller.getPage();
  const topDecision = getActiveTopDecision(snap, nowMs);
  const isRect = BAND_SCREEN_PRESETS[currentModel].formFactor === 'rect';

  if (page === 'home') {
    const isDangerBadge =
      topDecision?.risk === 'high' || topDecision?.risk === 'critical';
    const badgeHtml = topDecision
      ? `<button class="band-badge ${isDangerBadge ? 'is-danger' : ''}" data-nav="decision">
          <span class="band-dot"></span>
          <span>待拍板 (${snap.pendingCount})</span>
        </button>`
      : '';

    const lowStatHint =
      snap.stats.h <= 35
        ? '有点饿了'
        : snap.stats.c <= 35
          ? '需要清理'
          : getBandMoodLabel(snap);

    return `
      <div>
        <div class="band-clock">${formatClock(nowMs)}</div>
        <div style="text-align:center">${badgeHtml}</div>
      </div>
      <div class="pet-hero ${tapAnimActive ? 'is-tapped' : ''}" data-action="pet_tap">
        ${renderBandPetSvg(snap)}
        <div class="pet-name">${escapeHtml(snap.pet.name)}</div>
        <div class="pet-status-line">${escapeHtml(lowStatHint)}</div>
      </div>
      <div class="band-footer-actions ${isRect ? 'is-dual' : ''}">
        <button class="band-btn" data-nav="care">照料与语音</button>
        <button class="band-btn is-ghost" data-nav="status">${status.connected ? '已连手机' : '未连手机'}</button>
      </div>
    `;
  }

  if (page === 'care') {
    return `
      <div>
        <div class="band-sub-header">
          <span class="band-sub-title">照料 · ${escapeHtml(snap.pet.name)}</span>
          <button class="band-back-btn" data-nav="home">返回</button>
        </div>
        <div class="band-footer-actions">
          <button class="band-btn is-amber" data-action="feed" ${snap.inv.food <= 0 || !status.connected ? 'disabled' : ''}>
            喂食 (${snap.inv.food})
          </button>
          <button class="band-btn" data-action="clean" ${!status.connected ? 'disabled' : ''}>
            清理客厅
          </button>
          ${
            snap.pet.sick
              ? `<button class="band-btn is-danger" data-action="medicine" ${snap.inv.med <= 0 || !status.connected ? 'disabled' : ''}>喂药恢复 (${snap.inv.med})</button>`
              : ''
          }
          <button class="band-btn" data-action="trigger_voice" ${!status.connected ? 'disabled' : ''}>
            遥控 Mac 收音
          </button>
        </div>
      </div>
      <div>
        <div class="pet-status-line" style="margin-bottom:8px">
          饱食 ${snap.stats.h} · 心情 ${snap.stats.m}
        </div>
        <button class="band-btn is-ghost" data-nav="status">连接诊断</button>
      </div>
    `;
  }

  if (page === 'decision') {
    if (!topDecision) {
      return `
        <div>
          <div class="band-sub-header">
            <span class="band-sub-title">待办审批</span>
            <button class="band-back-btn" data-nav="home">返回</button>
          </div>
          <div class="decision-card">
            <div class="decision-title">暂无待拍板任务</div>
            <div class="decision-summary">任务已处理或已过期自动清理。</div>
          </div>
        </div>
        <button class="band-btn" data-nav="home">回到釉丸</button>
      `;
    }

    const armed = controller.getHighRiskArm(nowMs, topDecision.id);
    const riskLabel =
      topDecision.risk === 'critical'
        ? '极高危'
        : topDecision.risk === 'high'
          ? '高危'
          : topDecision.risk === 'medium'
            ? '中风险'
            : '低风险';
    const isDanger = topDecision.risk === 'high' || topDecision.risk === 'critical';

    let controlsHtml = '';
    if (!status.connected) {
      controlsHtml = `
        <div class="arm-hint">手机未连接 · 请回主屏处理</div>
        <button class="band-btn is-ghost" data-nav="home">返回</button>
      `;
    } else if (topDecision.risk === 'critical' ||
        (topDecision.kind === 'choice' && (topDecision.risk === 'high' || !topDecision.options?.length))) {
      controlsHtml = `
        <div class="arm-hint">请在主屏审阅完整决策</div>
        <button class="band-btn is-amber" data-decision="deferred">稍后回主屏审阅</button>
      `;
    } else if (topDecision.kind === 'choice' && topDecision.options && topDecision.options.length > 0) {
      controlsHtml = `
        ${topDecision.options
          .map(
            (opt) => `
          <button class="band-btn ${opt.rec ? 'is-amber' : ''}" data-option="${escapeHtml(opt.id)}">
            ${opt.rec ? '★ ' : ''}${escapeHtml(opt.label)}
          </button>
        `
          )
          .join('')}
        <button class="band-btn is-ghost" data-decision="deferred">回主屏查看详情</button>
      `;
    } else if (topDecision.risk === 'high') {
      if (armed) {
        const remainSec = Math.max(1, Math.ceil((armed.expiresAt - nowMs) / 1000));
        // 两段错位二次确认：第一段解锁后，按钮位置上下翻转，防止连续误点同一区域
        controlsHtml = `
          <div class="arm-hint">请确认批准（${remainSec}s 后自动复位）</div>
          <button class="band-btn" data-decision="denied">取消 / 拒绝</button>
          <button class="band-btn is-danger" data-decision="approved">确认高危批准</button>
        `;
      } else {
        controlsHtml = `
          <button class="band-btn is-amber" data-arm-high="1">准备批准（需二次确认）</button>
          <button class="band-btn" data-decision="denied">拒绝</button>
          <button class="band-btn is-ghost" data-decision="deferred">回主屏看 Diff</button>
        `;
      }
    } else {
      controlsHtml = `
        <button class="band-btn is-amber" data-decision="approved">批准执行</button>
        <button class="band-btn" data-decision="denied">拒绝</button>
      `;
    }

    return `
      <div>
        <div class="band-sub-header">
          <span class="band-sub-title">拍板 (${snap.pendingCount})</span>
          <button class="band-back-btn" data-nav="home">返回</button>
        </div>
        <div class="decision-card">
          <div class="decision-meta ${isDanger ? 'is-danger' : ''}">
            ${escapeHtml(topDecision.src)} · ${riskLabel}
          </div>
          <div class="decision-title">${escapeHtml(topDecision.title)}</div>
          <div class="decision-summary">${escapeHtml(topDecision.summary)}</div>
        </div>
      </div>
      <div class="band-footer-actions">
        ${controlsHtml}
      </div>
    `;
  }

  // status 诊断页
  const encodedBytes = new TextEncoder().encode(JSON.stringify(snap)).length;
  return `
    <div>
      <div class="band-sub-header">
        <span class="band-sub-title">连接诊断</span>
        <button class="band-back-btn" data-nav="home">返回</button>
      </div>
      <div class="diag-list">
        <div class="diag-row">
          <span class="diag-key">手机通道</span>
          <span>${status.connected ? '已连通' : '未连接'}</span>
        </div>
        <div class="diag-row">
          <span class="diag-key">快照体积</span>
          <span>${encodedBytes} B</span>
        </div>
        <div class="diag-row">
          <span class="diag-key">修订号</span>
          <span>${String(snap.rev).slice(-6)}</span>
        </div>
        <div class="diag-row">
          <span class="diag-key">Mac 桥接</span>
          <span>${snap.agent.on ? `在线 (${snap.agent.cnt})` : '离线'}</span>
        </div>
      </div>
    </div>
    <button class="band-btn is-amber" data-sync="1">立即同步快照</button>
  `;
}

function render(): void {
  const root = document.getElementById('app');
  if (!root) return;

  const preset = BAND_SCREEN_PRESETS[currentModel];
  const snap = bridge.getSnapshot();
  const status = bridge.getStatus();
  const liveStatus = bridge.getLiveBridgeStatus();
  const liveStateText =
    liveStatus.state === 'connected'
      ? `已直连 (${liveStatus.baseUrl ?? 'mac-bridge'})`
      : liveStatus.state === 'connecting'
        ? '正在连接 mac-bridge…'
        : liveStatus.state === 'error'
          ? `连接失败：${liveStatus.error ?? '未知错误'}`
          : '未连接（当前为本地演练模式）';
  const serialized = JSON.stringify(snap, null, 2);
  const compactBytes = new TextEncoder().encode(JSON.stringify(snap)).length;
  const overBudget = compactBytes > BAND_SNAPSHOT_MAX_BYTES;

  root.innerHTML = `
    <main class="workspace">
      <section class="band-stage-wrap">
        <div class="band-bezel" style="border-radius:${preset.borderRadius + 12}px">
          <div
            class="band-screen ${preset.formFactor === 'rect' ? 'is-rect' : 'is-pill'}"
            style="width:${preset.width}px;height:${preset.height}px;border-radius:${preset.borderRadius}px"
          >
            <div
              class="band-inner"
              style="padding:${preset.safeTop}px ${preset.safeSide}px ${preset.safeBottom}px"
            >
              ${renderBandInner()}
            </div>
            ${toastMessage ? `<div class="band-toast">${escapeHtml(toastMessage)}</div>` : ''}
          </div>
        </div>
        <div style="font-size:12px;color:#75716b">${escapeHtml(preset.label)} · 逻辑宽度 ${preset.logicalDp}dp</div>
      </section>

      <section class="panel">
        <div>
          <h1>小米手环 9 腕上延伸模拟器</h1>
          <p class="panel-sub">
            纯黑 OLED 方向 A 极简表盘（零 Rive WASM、零后台定时器）。支持切换目标机型、演练高危两段错位 4 秒复位、极高危拦截与蓝牙断连保护。
          </p>
        </div>

        <div class="panel-group">
          <div class="panel-label">目标手环机型（默认小米手环 9）</div>
          <div class="chip-row">
            ${Object.values(BAND_SCREEN_PRESETS)
              .map(
                (item) => `
              <button class="chip ${item.id === currentModel ? 'is-active' : ''}" data-model="${item.id}">
                ${escapeHtml(item.label)}
              </button>
            `
              )
              .join('')}
          </div>
        </div>

        <div class="panel-group">
          <div class="panel-label">注入待拍板决策演练</div>
          <div class="chip-row">
            <button class="chip" data-sim="dec-low">普通审批 (low)</button>
            <button class="chip" data-sim="dec-high">高危两段确认 (high)</button>
            <button class="chip" data-sim="dec-critical">极高危禁批 (critical)</button>
            <button class="chip" data-sim="dec-choice">方案三选一 (choice)</button>
          </div>
        </div>

        <div class="panel-group">
          <div class="panel-label">时间结算与链路异常演练</div>
          <div class="chip-row">
            <button class="chip" data-sim="ff-4">离线快进 +4h</button>
            <button class="chip" data-sim="ff-48">离线 +48h 虚弱保护</button>
            <button class="chip ${!status.connected ? 'is-active' : ''}" data-sim="toggle-conn">
              ${status.connected ? '模拟蓝牙断连' : '恢复蓝牙连接'}
            </button>
            <button class="chip" data-sim="toggle-voice">切换语音字幕</button>
            <button class="chip" data-sim="on-hide">模拟抬腕息屏 (onHide)</button>
            <button class="chip" data-sim="reset">重置演示状态</button>
          </div>
        </div>

        <div class="panel-group">
          <div class="panel-label">直连本机 mac-bridge 实测（回执来源：band）</div>
          <div class="live-row">
            <input
              id="band-pair-input"
              class="pair-input"
              type="text"
              placeholder="粘贴 pocketpet://pair?... 或配对 JSON"
              value="${escapeHtml(pairingInputDraft)}"
            />
            ${
              liveStatus.state === 'connected' || liveStatus.state === 'connecting'
                ? `<button class="chip is-active" data-live="disconnect">断开</button>`
                : `<button class="chip is-active" data-live="connect">连接</button>`
            }
          </div>
          <div class="live-status ${liveStatus.state === 'error' ? 'is-error' : ''}">
            ${escapeHtml(liveStateText)}
          </div>
        </div>

        <div class="panel-group">
          <div class="panel-label">实时 BandSnapshotLite 精简投影（Interconnect 单包红线 ≤ 1200 B）</div>
          <div class="budget-bar">
            <span>当前 UTF-8 载荷体积</span>
            <span class="${overBudget ? 'budget-over' : 'budget-ok'}">
              ${compactBytes} / ${BAND_SNAPSHOT_MAX_BYTES} B ${overBudget ? '(超限)' : '(安全)'}
            </span>
          </div>
          <pre class="json-preview">${escapeHtml(serialized)}</pre>
        </div>
      </section>
    </main>
  `;
}

document.addEventListener('input', (event) => {
  const input = event.target as HTMLInputElement | null;
  if (input && input.id === 'band-pair-input') {
    pairingInputDraft = input.value;
  }
});

document.addEventListener('click', (event) => {
  const target = (event.target as HTMLElement | null)?.closest<HTMLElement>(
    '[data-nav], [data-action], [data-decision], [data-option], [data-arm-high], [data-sync], [data-model], [data-sim], [data-live]'
  );
  if (!target) return;

  const liveCmd = target.dataset.live as 'connect' | 'disconnect' | undefined;
  if (liveCmd === 'connect') {
    const parsed = parseBandPairingInput(pairingInputDraft);
    if (!parsed) {
      showToast('配对码格式无效，请粘贴 pocketpet://pair?...');
      return;
    }
    bridge.connectLiveBridge(parsed);
    render();
    return;
  }
  if (liveCmd === 'disconnect') {
    bridge.disconnectLiveBridge();
    render();
    return;
  }

  const nav = target.dataset.nav as 'home' | 'care' | 'decision' | 'status' | undefined;
  if (nav) {
    controller.navigate(nav);
    render();
    return;
  }

  const model = target.dataset.model as BandModelId | undefined;
  if (model && model in BAND_SCREEN_PRESETS) {
    currentModel = model;
    render();
    return;
  }

  if (target.dataset.sync) {
    bridge.requestSync();
    showToast(bridge.getStatus().connected ? '已同步最新快照' : '手机未连接');
    return;
  }

  if (target.dataset.armHigh) {
    const top = getActiveTopDecision(bridge.getSnapshot(), bridge.getNowMs());
    if (top) {
      const arm = controller.armHighRisk(top, bridge.getNowMs());
      if (arm) {
        scheduleArmCleanup(arm.expiresAt);
        render();
      }
    }
    return;
  }

  const decisionOutcome = target.dataset.decision as
    | 'approved'
    | 'denied'
    | 'deferred'
    | undefined;
  if (decisionOutcome) {
    const nowMs = bridge.getNowMs();
    const attempt = controller.tryBuildDecisionAction({
      snapshot: bridge.getSnapshot(),
      connected: bridge.getStatus().connected,
      outcome: decisionOutcome,
      nowMs,
    });
    if (!attempt.allowed || !attempt.action) {
      showToast(
        attempt.reason === 'critical_forbidden'
          ? '极高危禁止手环批准'
          : attempt.reason === 'disconnected'
            ? '手机未连接'
            : '请先完成二次解锁'
      );
      return;
    }
    const ok = bridge.sendAction(attempt.action, controller.nextMessageId(nowMs));
    if (ok) {
      controller.navigate('home');
      showToast(
        decisionOutcome === 'approved'
          ? '已批准并回传'
          : decisionOutcome === 'denied'
            ? '已拒绝该操作'
            : '已保留至主屏审阅'
      );
    }
    return;
  }

  const optionId = target.dataset.option;
  if (optionId) {
    const nowMs = bridge.getNowMs();
    const attempt = controller.tryBuildDecisionAction({
      snapshot: bridge.getSnapshot(),
      connected: bridge.getStatus().connected,
      outcome: 'selected',
      selectedOptionId: optionId,
      nowMs,
    });
    if (attempt.allowed && attempt.action) {
      bridge.sendAction(attempt.action, controller.nextMessageId(nowMs));
      controller.navigate('home');
      showToast('已选定方案并回传');
    }
    return;
  }

  const action = target.dataset.action as
    | 'pet_tap'
    | 'feed'
    | 'clean'
    | 'medicine'
    | 'trigger_voice'
    | undefined;
  if (action) {
    const nowMs = bridge.getNowMs();
    if (action === 'pet_tap') {
      tapAnimActive = true;
      window.setTimeout(() => {
        tapAnimActive = false;
        render();
      }, 180);
    }
    if (!bridge.getStatus().connected) {
      showToast(action === 'pet_tap' ? '轻触反馈（未连手机）' : '手机未连接');
      return;
    }
    bridge.sendAction({ type: action }, controller.nextMessageId(nowMs));
    showToast(
      action === 'pet_tap'
        ? '釉丸蹭了蹭你'
        : action === 'feed'
          ? '喂食成功'
          : action === 'clean'
            ? '客厅清理完成'
            : action === 'medicine'
              ? '已喂药照料'
              : '已触发 Mac 麦收音'
    );
    return;
  }

  const sim = target.dataset.sim;
  if (!sim) return;
  switch (sim) {
    case 'dec-low':
      bridge.injectDecision({
        decisionId: `band-low-${Date.now()}`,
        source: 'Claude Code',
        kind: 'approval',
        riskLevel: 'low',
        title: '运行单元测试？',
        summary: '执行 pnpm test 校验状态机与手环投影用例。',
      });
      controller.navigate('decision');
      render();
      break;
    case 'dec-high':
      bridge.injectDecision({
        decisionId: `band-high-${Date.now()}`,
        source: 'Codex',
        kind: 'approval',
        riskLevel: 'high',
        title: '推送 main 分支？',
        summary: '将推送 3 个提交并触发自动构建。',
      });
      controller.navigate('decision');
      render();
      break;
    case 'dec-critical':
      bridge.injectDecision({
        decisionId: `band-crit-${Date.now()}`,
        source: 'T3 Code',
        kind: 'approval',
        riskLevel: 'critical',
        title: '删除生产快照？',
        summary: '不可逆高风险操作，手环仅提醒并禁止直接批准。',
      });
      controller.navigate('decision');
      render();
      break;
    case 'dec-choice':
      bridge.injectDecision({
        decisionId: `band-choice-${Date.now()}`,
        source: 'T3 Code',
        kind: 'choice',
        riskLevel: 'medium',
        title: '选择缓存失效策略',
        summary: '请拍板当前接口的缓存落地方式：',
        options: [
          { id: 'opt-ttl', label: '短 TTL 5 分钟', recommended: true },
          { id: 'opt-event', label: '写操作清缓存' },
          { id: 'opt-none', label: '暂不加缓存' },
        ],
      });
      controller.navigate('decision');
      render();
      break;
    case 'ff-4':
      bridge.fastForwardHours(4);
      showToast('已模拟离线 +4 小时');
      break;
    case 'ff-48':
      bridge.fastForwardHours(48);
      showToast('已触发 +48 小时虚弱保护');
      break;
    case 'toggle-conn':
      bridge.setConnected(!bridge.getStatus().connected);
      render();
      break;
    case 'toggle-voice':
      bridge.toggleVoicePreview();
      controller.navigate('home');
      render();
      break;
    case 'on-hide':
      controller.onHide();
      showToast('模拟息屏：已复位高危解锁态');
      break;
    case 'reset':
      controller.navigate('home');
      bridge.reset();
      showToast('已重置演示状态');
      break;
  }
});

bridge.subscribe(() => render());
render();
