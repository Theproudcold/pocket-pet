import { api, byId, esc, formatDurationLabel, setText, showToast, state } from './state.js';
import type {
  ApprovalRuleItem,
  ConsolePendingDecision,
  IntegrationDescriptor,
} from './types.js';

export interface RendererCallbacks {
  refreshCompanionAndRules: () => Promise<void>;
}

let callbacks: RendererCallbacks = {
  refreshCompanionAndRules: async () => {},
};

/** 绑定渲染层交互所需的上层刷新回调 */
export function registerRendererCallbacks(next: RendererCallbacks): void {
  callbacks = next;
}

function renderDiffHtml(diff: string): string {
  return esc(diff)
    .split('\n')
    .map((line) => {
      if (line.startsWith('+') && !line.startsWith('+++')) {
        return `<span class="diff-line-add">${line}</span>`;
      }
      if (line.startsWith('-') && !line.startsWith('---')) {
        return `<span class="diff-line-del">${line}</span>`;
      }
      return line;
    })
    .join('\n');
}

function renderDecisionCard(d: ConsolePendingDecision): string {
  const riskMap: Record<string, string> = {
    low: '常规确认',
    medium: '中风险',
    high: '高危 · 长按 1s',
    critical: '极高危 · 二次确认',
  };
  const riskClass = d.riskLevel === 'high' || d.riskLevel === 'critical' ? ' crimson' : ' amber';
  const remainingMin = Math.max(0, Math.ceil((d.expiresAt - Date.now()) / 60000));
  const unlocked = state.criticalUnlocked.has(d.decisionId);
  let controls = '';

  if (d.riskLevel === 'critical' && !unlocked) {
    controls = `<button class="btn btn-ghost btn-sm" data-act="unlock-critical" data-id="${esc(d.decisionId)}">审阅并解锁极高危操作</button>`;
  } else if (d.kind === 'choice') {
    controls = (d.options ?? []).map((opt) => {
      const label = esc(opt.label) + (opt.recommended ? '（推荐）' : '');
      const attrs = `data-opt="${esc(opt.id)}"`;
      if (d.riskLevel === 'high' || d.riskLevel === 'critical') {
        return `<button class="btn hold-btn btn-sm" data-hold-id="${esc(d.decisionId)}" ${attrs}><span class="hold-fill"></span><span class="hold-label">长按 1s 选定 · ${label}</span></button>`;
      }
      return `<button class="btn ${opt.recommended ? 'btn-primary' : 'btn-ghost'} btn-sm" data-act="select" data-id="${esc(d.decisionId)}" ${attrs}>${label}</button>`;
    }).join('');
  } else if (d.riskLevel === 'high') {
    controls = `<button class="btn hold-btn btn-sm" data-hold-id="${esc(d.decisionId)}"><span class="hold-fill"></span><span class="hold-label">长按 1s 批准高危</span></button>`;
  } else if (d.riskLevel === 'critical') {
    controls = `<button class="btn btn-danger btn-sm" data-act="approve" data-id="${esc(d.decisionId)}">我已审阅 Diff，确认执行</button>`;
  } else {
    controls = `<button class="btn btn-primary btn-sm" data-act="approve" data-id="${esc(d.decisionId)}">确认执行</button>`;
  }

  return (
    `<div class="decision-item">` +
    `<div class="decision-meta">` +
    `<span class="tag">${esc(d.source)}</span>` +
    `<div style="display:flex;gap:6px;align-items:center;">` +
    `<span style="font-size:11px;color:var(--muted);">剩余 ${remainingMin} 分钟</span>` +
    `<span class="tag${riskClass}">${riskMap[d.riskLevel] || esc(d.riskLevel)}</span>` +
    `</div>` +
    `</div>` +
    `<h3 class="decision-title">${esc(d.title)}</h3>` +
    `<p class="decision-summary">${esc(d.summary)}</p>` +
    (d.commandPreview ? `<div class="code-box">$ ${esc(d.commandPreview)}</div>` : '') +
    (d.diffPreview ? `<div class="code-box">${renderDiffHtml(d.diffPreview)}</div>` : '') +
    `<input class="field" style="padding:8px 11px;font-size:12px;" data-note-id="${esc(d.decisionId)}" placeholder="附注一句给 Agent（可选）" />` +
    `<div class="actions-row">` +
    controls +
    `<button class="btn btn-ghost btn-sm" data-act="deny" data-id="${esc(d.decisionId)}">拒绝</button>` +
    `<button class="btn btn-ghost btn-sm" data-act="dismiss" data-id="${esc(d.decisionId)}">忽略撤单</button>` +
    `</div>` +
    `</div>`
  );
}

async function resolveDecision(
  decisionId: string,
  outcome: 'approved' | 'denied' | 'selected',
  selectedOptionId?: string,
): Promise<void> {
  const noteEl = document.querySelector<HTMLInputElement>(
    `[data-note-id="${CSS.escape(decisionId)}"]`,
  );
  const voiceNote = noteEl ? noteEl.value.trim() : '';
  const res = await api('/v1/decisions/resolve', {
    method: 'POST',
    body: JSON.stringify({
      decisionId,
      outcome,
      ...(selectedOptionId ? { selectedOptionId } : {}),
      ...(voiceNote ? { voiceNote } : {}),
      resolvedFrom: 'mac',
      resolvedAt: Date.now(),
    }),
  });
  if (res.ok) {
    state.criticalUnlocked.delete(decisionId);
    showToast('已拍板并同步各端');
  } else {
    const err = (await res.json().catch(() => ({}))) as { message?: string };
    showToast(err.message || '拍板失败');
  }
}

function bindDecisionHandlers(): void {
  document.querySelectorAll<HTMLButtonElement>('[data-act]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const act = btn.getAttribute('data-act');
      const id = btn.getAttribute('data-id');
      if (!id) return;
      if (act === 'unlock-critical') {
        state.criticalUnlocked.add(id);
        renderBridgeState();
        return;
      }
      if (act === 'approve') await resolveDecision(id, 'approved');
      else if (act === 'deny') await resolveDecision(id, 'denied');
      else if (act === 'select') {
        await resolveDecision(id, 'selected', btn.getAttribute('data-opt') || undefined);
      } else if (act === 'dismiss') {
        const res = await api(`/v1/decisions/${encodeURIComponent(id)}`, { method: 'DELETE' });
        if (res.ok) showToast('已静默忽略该待办');
      }
    });
  });

  // 高危审批 1000ms 长按蓄力交互（严禁单击直接批准）
  document.querySelectorAll<HTMLButtonElement>('[data-hold-id]').forEach((btn) => {
    const id = btn.getAttribute('data-hold-id');
    const fill = btn.querySelector<HTMLElement>('.hold-fill');
    let raf: number | null = null;
    let start = 0;
    const reset = () => {
      if (raf !== null) cancelAnimationFrame(raf);
      raf = null;
      start = 0;
      if (fill) fill.style.width = '0%';
    };
    const tick = (ts: number) => {
      if (!start) start = ts;
      const pct = Math.min(1, (ts - start) / 1000);
      if (fill) fill.style.width = `${(pct * 100).toFixed(1)}%`;
      if (pct >= 1) {
        reset();
        const option = btn.getAttribute('data-opt');
        if (id && btn.isConnected) void resolveDecision(id, option ? 'selected' : 'approved', option ?? undefined);
        return;
      }
      raf = requestAnimationFrame(tick);
    };
    btn.addEventListener('pointerdown', (e) => {
      e.preventDefault();
      reset();
      raf = requestAnimationFrame(tick);
    });
    btn.addEventListener('pointerup', reset);
    btn.addEventListener('pointerleave', reset);
    btn.addEventListener('pointercancel', reset);
  });
}

/** 渲染桌面协同与待拍板队列、活跃 Agent 及历史归档 */
export function renderBridgeState(): void {
  const bs = state.bridgeState;
  if (!bs) return;
  setText('header-bridge-id', bs.bridgeId || '--');
  setText('kpi-agents', String((bs.activeAgents || []).length));
  setText('kpi-pending', String((bs.pendingDecisions || []).length));
  setText('kpi-coins', `${(bs.agentBridge && bs.agentBridge.earnedCoinsThisSession) || 0} 釉币`);

  const agents = bs.activeAgents || [];
  const agentsBox = byId('active-agents-box');
  if (agentsBox) {
    agentsBox.innerHTML =
      agents.length === 0
        ? ''
        : `<div style="display:flex;gap:8px;flex-wrap:wrap;">${agents
            .map(
              (a) =>
                `<span class="tag amber">${esc(a.source)}${a.taskSummary ? ` · ${esc(a.taskSummary)}` : ''}</span>`,
            )
            .join('')}</div>`;
  }

  const pending = bs.pendingDecisions || [];
  const pendingBox = byId('pending-decisions-box');
  if (pendingBox) {
    if (pending.length === 0) {
      pendingBox.innerHTML =
        '<div class="empty">当前没有待拍板任务，釉丸正安静陪着你工作。</div>';
    } else {
      pendingBox.innerHTML = pending.map((d) => renderDecisionCard(d)).join('');
      bindDecisionHandlers();
    }
  }

  const recent = bs.recentResolutions || [];
  const historyBox = byId('history-box');
  if (historyBox) {
    const fromMap: Record<string, string> = {
      mac: '桌面端',
      mobile_app: '手机主屏',
      rearscreen: '小米背屏',
      band: '小米手环',
    };
    historyBox.innerHTML =
      recent.length === 0
        ? '<div class="empty">尚无历史归档记录</div>'
        : recent
            .slice(0, 12)
            .map((item) => {
              const outcomeText =
                item.resolution.outcome === 'approved'
                  ? '已批准'
                  : item.resolution.outcome === 'denied'
                    ? '已拒绝'
                    : item.resolution.outcome === 'selected'
                      ? '已选定'
                      : '已延后';
              const fromText =
                fromMap[item.resolution.resolvedFrom] || item.resolution.resolvedFrom;
              return (
                `<div class="list-row"><div class="row-main"><div class="row-title">` +
                `${esc(item.decision.title)}` +
                ` <span class="tag${item.resolution.outcome === 'denied' ? ' crimson' : ' amber'}">${outcomeText}</span></div>` +
                `<div class="row-desc">${esc(item.decision.source)} · 来自 ${esc(fromText)}` +
                `${item.resolution.voiceNote ? ` · 附注：${esc(item.resolution.voiceNote)}` : ''}` +
                `</div></div></div>`
              );
            })
            .join('');
  }

  renderVoiceState();
  renderPetMirror();
}

/** 渲染低/中危白名单减噪列表并绑定启停/删除操作 */
export function renderApprovalRules(): void {
  const rules: ApprovalRuleItem[] = state.approvalRules || [];
  setText('rules-count-tag', `${rules.length} 条规则`);
  const box = byId('approval-rules-box');
  if (!box) return;
  if (rules.length === 0) {
    box.innerHTML =
      '<div class="empty">暂无白名单规则；可添加常见低/中危测试或只读检查命令以减少打扰。</div>';
    return;
  }
  box.innerHTML = rules
    .map((r) => {
      const riskTag = r.maxRiskLevel === 'low' ? '仅低危' : '中危及以下';
      const scopeParts: string[] = [];
      if (r.source) scopeParts.push(`来源 ${esc(r.source)}`);
      if (r.cwdPrefix) scopeParts.push(`目录 ${esc(r.cwdPrefix)}`);
      scopeParts.push(`已免打扰 ${r.hitCount || 0} 次`);
      return (
        `<div class="list-row">` +
        `<div class="row-main">` +
        `<div class="row-title">` +
        `<code>${esc(r.commandPrefix)}</code>` +
        `<span class="tag amber">${riskTag}</span>` +
        (r.enabled ? '<span class="tag">启用中</span>' : '<span class="tag">已停用</span>') +
        `</div>` +
        `<div class="row-desc">${scopeParts.join(' · ')}</div>` +
        `</div>` +
        `<div style="display:flex;gap:6px;flex-shrink:0;">` +
        `<button class="btn btn-ghost btn-sm" data-rule-toggle="${esc(r.id)}">${r.enabled ? '停用' : '启用'}</button>` +
        `<button class="btn btn-ghost btn-sm" data-rule-del="${esc(r.id)}">删除</button>` +
        `</div>` +
        `</div>`
      );
    })
    .join('');

  box.querySelectorAll<HTMLButtonElement>('[data-rule-toggle]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const id = btn.getAttribute('data-rule-toggle');
      if (!id) return;
      const target = (state.approvalRules || []).find((r) => r.id === id);
      if (!target) return;
      const res = await api(`/v1/approval-rules/${encodeURIComponent(id)}`, {
        method: 'PATCH',
        body: JSON.stringify({ enabled: !target.enabled }),
      });
      const data = (await res.json().catch(() => ({}))) as { rules?: ApprovalRuleItem[] };
      if (res.ok) {
        state.approvalRules = data.rules || [];
        renderApprovalRules();
        showToast(target.enabled ? '已停用该白名单规则' : '已启用该白名单规则');
      }
    });
  });

  box.querySelectorAll<HTMLButtonElement>('[data-rule-del]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const id = btn.getAttribute('data-rule-del');
      if (!id) return;
      const res = await api(`/v1/approval-rules/${encodeURIComponent(id)}`, {
        method: 'DELETE',
      });
      const data = (await res.json().catch(() => ({}))) as { rules?: ApprovalRuleItem[] };
      if (res.ok) {
        state.approvalRules = data.rules || [];
        renderApprovalRules();
        showToast('已删除白名单规则');
      }
    });
  });
}

/** 渲染伴工复盘卡片 */
export function renderCompanionRecap(): void {
  const comp = state.companionSummary;
  const isWeek = state.recapRange === 'week';
  const todayBtn = byId('btn-recap-today');
  const weekBtn = byId('btn-recap-week');
  if (todayBtn) todayBtn.className = `btn btn-sm ${!isWeek ? 'btn-primary' : 'btn-ghost'}`;
  if (weekBtn) weekBtn.className = `btn btn-sm ${isWeek ? 'btn-primary' : 'btn-ghost'}`;

  const box = byId('companion-recap-box');
  if (!box) return;
  if (!comp) {
    box.innerHTML = '<div class="empty">正在统计伴工时长与工作流记录…</div>';
    return;
  }
  const period = isWeek ? comp.last7Days : comp.today;
  setText(
    'companion-recap-sub',
    isWeek ? '最近 7 天跨 Agent 伴工汇总' : `今日（${comp.todayDate}）实时伴工统计`,
  );

  const kpiHtml =
    `<div class="kpi-row" style="margin-bottom:12px;">` +
    `<div class="kpi"><div class="kpi-label">伴工时长</div><div class="kpi-value">${formatDurationLabel(period.activeSeconds)}</div></div>` +
    `<div class="kpi"><div class="kpi-label">完成会话</div><div class="kpi-value">${esc(period.completedSessions)}</div></div>` +
    `<div class="kpi"><div class="kpi-label">拍板 / 免打扰</div><div class="kpi-value">${esc(period.manualDecisions)} / ${esc(period.autoApprovedDecisions)}</div></div>` +
    `<div class="kpi"><div class="kpi-label">伴工釉币</div><div class="kpi-value">${esc(period.earnedCoins)}</div></div>` +
    `</div>`;

  const agentsHtml =
    Array.isArray(period.byAgent) && period.byAgent.length > 0
      ? `<div class="chip-row" style="margin-bottom:12px;">${period.byAgent
          .map(
            (a) =>
              `<span class="tag amber">${esc(a.source)} · ${formatDurationLabel(a.activeSeconds)} · ${esc(a.completedSessions)}轮</span>`,
          )
          .join('')}</div>`
      : '';

  const timeline = comp.recentTimeline || [];
  const timelineHtml =
    timeline.length === 0
      ? '<div class="empty">尚无伴工任务完成或拍板记录</div>'
      : timeline
          .slice(0, 8)
          .map((item) => {
            const badgeText =
              item.kind === 'decision_auto_approved'
                ? '白名单放行'
                : item.kind === 'decision_resolved'
                  ? '人工拍板'
                  : item.kind === 'session_error'
                    ? '异常中断'
                    : '会话完成';
            const tagCls =
              item.kind === 'session_error'
                ? ' crimson'
                : item.kind === 'decision_auto_approved'
                  ? ''
                  : ' amber';
            const metaParts = [esc(item.source), new Date(item.timestamp).toLocaleTimeString()];
            if (item.durationSeconds) metaParts.push(`耗时 ${formatDurationLabel(item.durationSeconds)}`);
            if (item.earnedCoins) metaParts.push(`+${item.earnedCoins} 釉币`);
            if (item.detail) metaParts.push(esc(item.detail));
            return (
              `<div class="list-row"><div class="row-main">` +
              `<div class="row-title">${esc(item.title)} <span class="tag${tagCls}">${badgeText}</span></div>` +
              `<div class="row-desc">${metaParts.join(' · ')}</div>` +
              `</div></div>`
            );
          })
          .join('');

  box.innerHTML = kpiHtml + agentsHtml + timelineHtml;
}

/** 渲染桌边语音状态与字幕框 */
export function renderVoiceState(): void {
  const bs = state.bridgeState;
  if (!bs) return;
  const vc = bs.voiceConfig || {};
  const cloudBtn = byId('btn-stt-cloud');
  const mlxBtn = byId('btn-stt-mlx');
  if (cloudBtn) {
    cloudBtn.className = `btn btn-sm ${vc.sttProvider !== 'mlx_whisper' ? 'btn-primary' : 'btn-ghost'}`;
  }
  if (mlxBtn) {
    mlxBtn.className = `btn btn-sm ${vc.sttProvider === 'mlx_whisper' ? 'btn-primary' : 'btn-ghost'}`;
  }
  setText('btn-toggle-silent', `静音仅字幕：${vc.silentSubtitleOnly !== false ? '开' : '关'}`);
  const v = bs.voice || {};
  if (v.transcript || v.replyText) {
    setText(
      'voice-subtitle-box',
      (v.transcript ? `你说：「${v.transcript}」\n` : '') +
        (v.replyText ? `釉丸：${v.replyText}` : ''),
    );
  }
}

/** 渲染跨端宠物实时镜像 */
export function renderPetMirror(): void {
  const rec = state.bridgeState && state.bridgeState.petSnapshot;
  const mirrorBox = byId('pet-mirror-box');
  if (!rec || !rec.snapshot) {
    setText('pet-sync-meta', '尚未收到手机端或桌面版快照同步（连线后自动同步）');
    setText('pet-expression-tag', '等待同步');
    if (mirrorBox) {
      mirrorBox.innerHTML =
        '<div class="empty">打开手机主屏 App 或 Pocket Pet 桌面版并连上本连接器，即可在此实时查看釉丸状态。</div>';
    }
    return;
  }
  const snap = rec.snapshot;
  const moodMap: Record<string, string> = {
    idle: '安静待机',
    happy: '心情愉悦',
    hungry: '有点饿了',
    sleepy: '困倦小憩',
    sick: '虚弱需照料',
    working: '专注伴工',
    waiting_decision: '等你拍板',
    listening: '倾听中',
    speaking: '轻声回应',
  };
  const srcMap: Record<string, string> = {
    mac: 'macOS 桌面端',
    macos: 'macOS 桌面端',
    macos_desktop: 'macOS 桌面端',
    windows: 'Windows 桌面端',
    linux: 'Linux 桌面端',
    android: 'Android 手机',
    ios: 'iOS 手机',
    mobile_app: '手机主屏',
  };
  const srcText = srcMap[rec.source] || rec.source;
  const devHint = rec.deviceId ? ` (${String(rec.deviceId).slice(-6)})` : '';
  setText(
    'pet-sync-meta',
    `来源 ${srcText}${devHint} · rev.${rec.revision} · ${new Date(rec.updatedAt).toLocaleTimeString()}`,
  );
  setText('pet-expression-tag', moodMap[snap.expression] || snap.expression);
  const stats: ReadonlyArray<readonly [string, number]> = [
    ['饱食', snap.stats.hunger],
    ['清洁', snap.stats.hygiene],
    ['心情', snap.stats.mood],
    ['健康', snap.stats.health],
  ];
  if (mirrorBox) {
    mirrorBox.innerHTML =
      `<div style="display:flex;justify-content:space-between;align-items:baseline;gap:10px;flex-wrap:wrap;">` +
      `<div style="font-size:16px;font-weight:600;">${esc(snap.pet.name)} <span class="tag">LV.${esc(snap.pet.level)}</span></div>` +
      `<div style="font-size:12px;color:var(--sub);">釉币 ${esc(snap.pet.coins)} · 窑晶 ${esc(snap.pet.kilnShards || 0)} · 邮戳 ${esc(snap.pet.travelStamps || 0)}</div>` +
      `</div>` +
      `<div class="stat-bars">${stats
        .map(
          ([label, val]) =>
            `<div><div class="stat-label"><span>${label}</span><span>${val}</span></div>` +
            `<div class="bar-track"><div class="bar-fill${val < 40 ? ' warn' : ''}" style="width:${Math.max(0, Math.min(100, val))}%"></div></div></div>`,
        )
        .join('')}</div>`;
  }
}

/** 渲染连接器与环境诊断 */
export function renderDiagnostics(): void {
  const d = state.diagnostics;
  if (!d) return;
  setText('kpi-clients', String(d.connectedClients || 0));
  const platMap: Record<string, string> = { darwin: 'macOS', win32: 'Windows', linux: 'Linux' };
  const platLabel = platMap[d.platform || ''] || d.platform || 'Desktop';
  setText('platform-pill', `${platLabel} · 运行 ${Math.floor((d.uptimeSec || 0) / 60)}m`);
  setText(
    'mic-backend-tag',
    d.canCaptureMacMic ? `采音：${d.recorderBackend || ''}` : '采音未安装',
  );

  const svc = d.serviceStatus;
  if (svc) {
    setText(
      'service-meta',
      `${svc.manager} · ${svc.installed ? (svc.running ? '已安装并运行中' : '已安装（下次登录自启）') : '尚未配置开机自启'}`,
    );
  }
  const rows: ReadonlyArray<readonly [string, string]> = [
    [
      '桌面采音后端',
      d.canCaptureMacMic
        ? d.recorderBackend || 'available'
        : `未检测到（${d.micInstallHint || '请安装 sox 或 ffmpeg'}）`,
    ],
    [
      'STT 引擎',
      `${d.sttProvider === 'mlx_whisper' ? 'mlx-whisper' : `${d.sttProvider || 'cloud'} (${d.cloudModel || 'whisper-1'})`} · 云端/自定义 ${d.cloudSttConfigured ? '就绪' : '未配置'} · mlx-whisper ${d.mlxWhisperAvailable ? '可用' : '未安装'}`,
    ],
    [
      'LLM 意图分流',
      d.llmConfigured ? 'OpenAI 兼容模型已启用' : '未配置 API Key（使用离线安全规则兜底）',
    ],
    ['开机守护配置', svc ? svc.configPath : '--'],
  ];
  const diagBox = byId('diagnostics-box');
  if (diagBox) {
    diagBox.innerHTML = rows
      .map(
        ([k, v]) =>
          `<div class="list-row"><div class="row-main"><div class="row-title">${esc(k)}</div><div class="row-desc">${esc(v)}</div></div></div>`,
      )
      .join('');
  }
}

/** 渲染顶部「开箱一键就绪」横幅 */
export function renderQuickstartBanner(): void {
  const list = state.integrations || [];
  const pendingInstalled = list.filter((i) => i.autoConfigurable && i.installed && !i.configured);
  const localAi =
    state.aiDiscovery && Array.isArray(state.aiDiscovery.providers)
      ? state.aiDiscovery.providers.find(
          (p) => p.source === 'local_service' && Array.isArray(p.models) && p.models.length > 0,
        )
      : undefined;
  const canAutoAi = Boolean(localAi && !(state.aiConfig && state.aiConfig.llmReady));
  const banner = byId('quickstart-banner');
  if (!banner) return;
  if (pendingInstalled.length === 0 && !canAutoAi) {
    banner.classList.add('hidden');
    return;
  }
  const parts: string[] = [];
  if (pendingInstalled.length > 0) {
    parts.push(
      `检测到 ${pendingInstalled.length} 个已安装待接入工具（${pendingInstalled.map((i) => i.name).join(' / ')}）`,
    );
  }
  if (localAi && canAutoAi) {
    parts.push(`发现本机免 Key 模型 ${localAi.label} (${localAi.recommendedModel})`);
  }
  setText('quickstart-summary', `${parts.join('；')}。点一下即可自动配置就绪。`);
  banner.classList.remove('hidden');
}

function renderIntegrationRow(item: IntegrationDescriptor): string {
  const badgeClass = item.configured ? ' amber' : '';
  const badgeText = item.configured ? '已接入' : item.installed ? '本机已安装' : '未检测到';
  return (
    `<div class="list-row">` +
    `<div class="row-main">` +
    `<div class="row-title">${esc(item.name)} <span class="tag${badgeClass}">${badgeText}</span></div>` +
    `<div class="row-desc">${esc(item.description)}</div>` +
    `</div>` +
    `<div style="display:flex;gap:6px;flex-shrink:0;">` +
    `<button class="btn btn-ghost btn-sm" data-preview-int="${esc(item.id)}">片段</button>` +
    (item.autoConfigurable
      ? `<button class="btn ${item.configured ? 'btn-ghost' : 'btn-primary'} btn-sm" data-apply-int="${esc(item.id)}">${item.configured ? '重合并' : '一键接入'}</button>`
      : '') +
    `</div>` +
    `</div>`
  );
}

/** 渲染 AI 工具生态接入列表 */
export function renderIntegrations(): void {
  const list = state.integrations || [];
  const primary = list.filter((i) => i.installed || i.configured);
  const others = list.filter((i) => !i.installed && !i.configured);
  let html = '';
  if (primary.length > 0) {
    html += primary.map(renderIntegrationRow).join('');
  } else {
    html +=
      '<div class="empty" style="padding:14px 12px;">暂未检测到本机已安装的 AI 编程工具，可展开下方列表按需提前写入。</div>';
  }
  if (others.length > 0) {
    html +=
      `<details class="more-tools"><summary>查看其他 ${others.length} 个兼容工具</summary>` +
      `<div style="margin-top:6px;">${others.map(renderIntegrationRow).join('')}</div></details>`;
  }
  const intBox = byId('integrations-box');
  if (intBox) intBox.innerHTML = html;

  const detectedPending = list.filter((i) => i.autoConfigurable && i.installed).length;
  const detectedBtn = byId<HTMLButtonElement>('btn-apply-detected');
  if (detectedBtn) {
    detectedBtn.textContent =
      detectedPending > 0 ? `接入已装工具 (${detectedPending})` : '接入已装工具';
    detectedBtn.disabled = detectedPending === 0;
  }

  document.querySelectorAll<HTMLButtonElement>('[data-preview-int]').forEach((btn) => {
    btn.addEventListener('click', () => {
      const id = btn.getAttribute('data-preview-int');
      const found = state.integrations.find((i) => i.id === id);
      if (!found) return;
      setText('modal-title', `${found.name} · 配置片段（零明文密钥）`);
      setText('modal-path', found.configPath);
      setText('modal-code', found.snippetPreview);
      byId('snippet-modal')?.classList.remove('hidden');
    });
  });

  document.querySelectorAll<HTMLButtonElement>('[data-apply-int]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const target = btn.getAttribute('data-apply-int');
      if (!target) return;
      btn.disabled = true;
      try {
        const res = await api('/v1/integrations/apply', {
          method: 'POST',
          body: JSON.stringify({ target }),
        });
        const data = (await res.json()) as {
          integrations?: IntegrationDescriptor[];
          message?: string;
        };
        if (res.ok) {
          state.integrations = data.integrations || state.integrations;
          renderIntegrations();
          renderQuickstartBanner();
          showToast('已安全合并配置并自动生成 .bak 备份');
        } else {
          showToast(data.message || '写入配置失败');
        }
      } finally {
        btn.disabled = false;
      }
    });
  });
}

/** 渲染探测到的本机免 Key 模型筹码 */
export function renderDiscoveredAi(): void {
  const box = byId('ai-discovered-box');
  if (!box) return;
  const providers =
    state.aiDiscovery && Array.isArray(state.aiDiscovery.providers)
      ? state.aiDiscovery.providers
      : [];
  const localItems = providers.filter((p) => p.source === 'local_service');
  if (localItems.length === 0) {
    box.classList.add('hidden');
    box.innerHTML = '';
    return;
  }
  const chips: string[] = [];
  localItems.forEach((p) => {
    const models = p.models && p.models.length > 0 ? p.models.slice(0, 4) : [p.recommendedModel];
    models.forEach((m) => {
      chips.push(
        `<button class="btn btn-ghost btn-sm" data-discovered-url="${esc(p.baseUrl)}" data-discovered-model="${esc(m)}">${esc(p.label)} · ${esc(m)}（免 Key）</button>`,
      );
    });
  });
  box.innerHTML = chips.join('');
  box.classList.remove('hidden');
  box.querySelectorAll<HTMLButtonElement>('[data-discovered-url]').forEach((btn) => {
    btn.addEventListener('click', () => {
      const baseInput = byId<HTMLInputElement>('ai-base-url');
      const modelInput = byId<HTMLInputElement>('ai-model');
      const keyInput = byId<HTMLInputElement>('ai-api-key');
      if (baseInput) baseInput.value = btn.getAttribute('data-discovered-url') || '';
      if (modelInput) modelInput.value = btn.getAttribute('data-discovered-model') || '';
      if (keyInput) keyInput.value = '';
      setText('ai-feedback', '已选中本机免 Key 模型，点击「保存并启用」即可生效。');
    });
  });
}

/** 渲染当前 OpenAI 兼容 AI 模型配置 */
export function renderAiConfig(): void {
  const ai = state.aiConfig;
  if (!ai) return;
  const baseInput = byId<HTMLInputElement>('ai-base-url');
  const modelInput = byId<HTMLInputElement>('ai-model');
  const keyInput = byId<HTMLInputElement>('ai-api-key');
  if (baseInput && !baseInput.value) baseInput.value = ai.baseUrl || '';
  if (modelInput && !modelInput.value) modelInput.value = ai.model || '';
  const tag = byId('ai-status-tag');
  if (tag) {
    tag.textContent = ai.llmReady ? `已启用 · ${ai.model || ''}` : '离线规则';
    tag.className = `tag${ai.llmReady ? ' amber' : ''}`;
  }
  if (keyInput) {
    keyInput.placeholder = ai.apiKeyConfigured
      ? `已配置密钥 ${ai.apiKeyMasked || '***'}（留空保持不变）`
      : 'API Key（本机 Ollama 可留空）';
  }
  byId('btn-ai-clear-key')?.classList.toggle('hidden', !ai.apiKeyConfigured);
}

/** 渲染实时脱敏运行日志 */
export function renderLogs(): void {
  const isDebug = state.logLevel === 'debug';
  const debugBtn = byId('btn-toggle-debug-log');
  if (debugBtn) {
    debugBtn.textContent = `调试日志：${isDebug ? '开' : '关'}`;
    debugBtn.classList.toggle('active', isDebug);
  }
  const filterAll = byId('log-filter-all');
  const filterWarn = byId('log-filter-warn');
  if (filterAll) filterAll.classList.toggle('active', state.logFilterLevel !== 'warn');
  if (filterWarn) filterWarn.classList.toggle('active', state.logFilterLevel === 'warn');

  const query = (state.logSearch || '').trim().toLowerCase();
  const list = (state.logs || []).filter((item) => {
    if (state.logFilterLevel === 'warn' && item.level !== 'warn' && item.level !== 'error') {
      return false;
    }
    if (query) {
      const hay = `${item.category} ${item.message} ${item.fields ? JSON.stringify(item.fields) : ''}`.toLowerCase();
      if (!hay.includes(query)) return false;
    }
    return true;
  });

  const logsBox = byId('logs-box');
  if (!logsBox) return;
  if (list.length === 0) {
    logsBox.innerHTML = '<div style="color:var(--muted);">暂无匹配的运行日志</div>';
    return;
  }
  logsBox.innerHTML = list
    .map((item) => {
      const t = new Date(item.timestamp).toLocaleTimeString();
      const fieldsHtml = item.fields
        ? ` <span class="log-fields">${esc(JSON.stringify(item.fields))}</span>`
        : '';
      return (
        `<div class="log-line">` +
        `<span class="log-time">${esc(t)}</span>` +
        `<span class="log-cat ${esc(item.level)}">[${esc(item.category)}]</span>` +
        `<span>${esc(item.message)}${fieldsHtml}</span>` +
        `</div>`
      );
    })
    .join('');
}

export { callbacks };
