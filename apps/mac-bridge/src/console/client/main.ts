import {
  registerRendererCallbacks,
  renderAiConfig,
  renderApprovalRules,
  renderBridgeState,
  renderCompanionRecap,
  renderDiagnostics,
  renderDiscoveredAi,
  renderIntegrations,
  renderLogs,
  renderPetMirror,
  renderQuickstartBanner,
  renderVoiceState,
} from './renderers.js';
import {
  STORAGE_KEY,
  api,
  byId,
  parseTokenInput,
  registerUnauthorizedHandler,
  setText,
  setWsBadge,
  showToast,
  state,
} from './state.js';
import type {
  ApprovalRuleItem,
  CompanionSummaryPayload,
  ConsoleAiConfig,
  ConsoleAiDiscovery,
  ConsoleBridgeState,
  ConsoleDiagnostics,
  ConsoleLogEntry,
  ConsoleLogLevel,
  ConsolePairingResponse,
  ConsoleWsMessage,
  IntegrationDescriptor,
} from './types.js';

function lockConsole(reason?: string): void {
  if (state.ws) {
    try {
      state.ws.close();
    } catch {
      // 忽略已关闭 socket 异常
    }
    state.ws = null;
  }
  if (state.reconnectTimer) {
    clearTimeout(state.reconnectTimer);
    state.reconnectTimer = null;
  }
  state.token = '';
  sessionStorage.removeItem(STORAGE_KEY);
  byId('workspace')?.classList.add('hidden');
  byId('btn-check-update')?.classList.add('hidden');
  byId('btn-refresh')?.classList.add('hidden');
  byId('btn-lock')?.classList.add('hidden');
  byId('auth-gate')?.classList.remove('hidden');
  setWsBadge('未解锁', '');
  if (reason) setText('auth-error', reason);
}

registerUnauthorizedHandler(lockConsole);

async function refreshCompanionAndRules(): Promise<void> {
  try {
    const [rulesRes, compRes] = await Promise.all([
      api('/v1/approval-rules'),
      api('/v1/companion/summary'),
    ]);
    if (rulesRes.ok) {
      const data = (await rulesRes.json()) as { rules?: ApprovalRuleItem[] };
      state.approvalRules = data.rules || [];
      renderApprovalRules();
    }
    if (compRes.ok) {
      state.companionSummary = (await compRes.json()) as CompanionSummaryPayload;
      renderCompanionRecap();
    }
  } catch {
    // 忽略瞬时刷新失败
  }
}

registerRendererCallbacks({ refreshCompanionAndRules });

async function refreshAll(): Promise<void> {
  const [
    stateRes,
    diagRes,
    pairRes,
    qrRes,
    intRes,
    logRes,
    aiRes,
    discoverRes,
    rulesRes,
    compRes,
  ] = await Promise.all([
    api('/v1/state'),
    api('/v1/diagnostics'),
    api('/v1/pairing'),
    api('/v1/pairing/qr.svg'),
    api('/v1/integrations'),
    api('/v1/logs?limit=120'),
    api('/v1/ai/config'),
    api('/v1/ai/discover').catch(() => null),
    api('/v1/approval-rules').catch(() => null),
    api('/v1/companion/summary').catch(() => null),
  ]);

  if (stateRes.ok) state.bridgeState = (await stateRes.json()) as ConsoleBridgeState;
  if (diagRes.ok) state.diagnostics = (await diagRes.json()) as ConsoleDiagnostics;
  if (pairRes.ok) {
    const pair = (await pairRes.json()) as ConsolePairingResponse;
    state.pairingUri = pair.pairingUri || '';
    setText('pair-lan-url', `局域网：${pair.payload?.lanUrl ? pair.payload.lanUrl : '--'}`);
    const tsEl = byId('pair-ts-url');
    if (pair.payload?.tailscaleUrl) {
      if (tsEl) {
        tsEl.textContent = `Tailscale：${pair.payload.tailscaleUrl}`;
        tsEl.classList.remove('hidden');
      }
    } else {
      tsEl?.classList.add('hidden');
    }
  }
  if (qrRes.ok) {
    const qrBox = byId('qr-svg-box');
    if (qrBox) qrBox.innerHTML = await qrRes.text();
  }
  if (intRes.ok) {
    const data = (await intRes.json()) as { integrations?: IntegrationDescriptor[] };
    state.integrations = data.integrations || [];
  }
  if (logRes.ok) {
    const data = (await logRes.json()) as {
      logs?: ConsoleLogEntry[];
      logLevel?: ConsoleLogLevel;
    };
    state.logs = data.logs || [];
    if (data.logLevel) state.logLevel = data.logLevel;
  }
  if (aiRes.ok) {
    const data = (await aiRes.json()) as { aiConfig?: ConsoleAiConfig | null };
    state.aiConfig = data.aiConfig || null;
  }
  if (discoverRes && discoverRes.ok) {
    state.aiDiscovery = (await discoverRes.json()) as ConsoleAiDiscovery;
  }
  if (rulesRes && rulesRes.ok) {
    const data = (await rulesRes.json()) as { rules?: ApprovalRuleItem[] };
    state.approvalRules = data.rules || [];
  }
  if (compRes && compRes.ok) {
    state.companionSummary = (await compRes.json()) as CompanionSummaryPayload;
  }

  renderBridgeState();
  renderApprovalRules();
  renderCompanionRecap();
  renderDiagnostics();
  renderIntegrations();
  renderAiConfig();
  renderDiscoveredAi();
  renderQuickstartBanner();
  renderLogs();
}

function connectWs(): void {
  if (!state.token) return;
  if (state.reconnectTimer) {
    clearTimeout(state.reconnectTimer);
    state.reconnectTimer = null;
  }
  if (state.ws) {
    try {
      state.ws.close();
    } catch {
      // 忽略关闭异常
    }
  }
  const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
  const ws = new WebSocket(`${proto}//${location.host}/ws`);
  state.ws = ws;
  setWsBadge('连线中…', '');

  ws.addEventListener('open', () => {
    ws.send(JSON.stringify({ type: 'auth', token: state.token }));
  });
  ws.addEventListener('message', (ev: MessageEvent<string>) => {
    let msg: ConsoleWsMessage;
    try {
      msg = JSON.parse(ev.data) as ConsoleWsMessage;
    } catch {
      return;
    }
    if (msg.type === 'auth.ok') {
      setWsBadge('实时已连线', 'live');
    } else if (msg.type === 'auth.error') {
      lockConsole(msg.message || '鉴权失败');
    } else if (msg.type === 'bridge.state') {
      state.bridgeState = msg.payload;
      renderBridgeState();
    } else if (msg.type === 'decision.created') {
      if (state.bridgeState) {
        state.bridgeState.pendingDecisions = [
          msg.decision,
          ...(state.bridgeState.pendingDecisions || []).filter(
            (d) => d.decisionId !== msg.decision.decisionId,
          ),
        ];
        renderBridgeState();
        showToast(`收到新待拍板：${msg.decision.title}`);
      }
    } else if (msg.type === 'decision.resolved') {
      if (state.bridgeState && !msg.deferredForMainScreen) {
        state.bridgeState.pendingDecisions = (state.bridgeState.pendingDecisions || []).filter(
          (d) => d.decisionId !== msg.record.decision.decisionId,
        );
        state.bridgeState.recentResolutions = [
          msg.record,
          ...(state.bridgeState.recentResolutions || []).filter(
            (r) => r.decision.decisionId !== msg.record.decision.decisionId,
          ),
        ].slice(0, 30);
        renderBridgeState();
        void refreshCompanionAndRules();
      }
    } else if (msg.type === 'decision.expired') {
      if (state.bridgeState) {
        state.bridgeState.pendingDecisions = (state.bridgeState.pendingDecisions || []).filter(
          (d) => d.decisionId !== msg.decisionId,
        );
        renderBridgeState();
      }
    } else if (msg.type === 'agent.status') {
      if (state.bridgeState) {
        if (msg.agentBridge) state.bridgeState.agentBridge = msg.agentBridge;
        if (Array.isArray(msg.activeAgents)) state.bridgeState.activeAgents = msg.activeAgents;
        renderBridgeState();
        void refreshCompanionAndRules();
      }
    } else if (msg.type === 'voice.state') {
      if (state.bridgeState) {
        state.bridgeState.voice = msg.voice;
        renderVoiceState();
      }
    } else if (msg.type === 'pet.snapshot') {
      if (state.bridgeState) {
        state.bridgeState.petSnapshot = msg.record;
        renderPetMirror();
      }
    } else if (msg.type === 'bridge.log') {
      state.logs = [
        msg.entry,
        ...state.logs.filter(
          (l) => l.id !== msg.entry.id || l.sessionId !== msg.entry.sessionId,
        ),
      ].slice(0, 300);
      renderLogs();
    }
  });
  ws.addEventListener('close', (ev) => {
    if (!state.token) return;
    if (ev.code === 4008 || ev.code === 4003) {
      lockConsole('连接密钥已被轮换，请重新解锁');
      return;
    }
    setWsBadge('重连中…', 'danger');
    state.reconnectTimer = setTimeout(connectWs, 2500);
  });
}

async function unlockWithToken(token: string): Promise<void> {
  const cleaned = parseTokenInput(token);
  if (!cleaned) {
    setText('auth-error', '请输入有效的 Bearer Token 或配对链接');
    return;
  }
  setText('auth-error', '');
  state.token = cleaned;
  try {
    const check = await api('/v1/state');
    if (!check.ok) throw new Error(`鉴权失败 (${check.status})`);
    state.bridgeState = (await check.json()) as ConsoleBridgeState;
    sessionStorage.setItem(STORAGE_KEY, cleaned);
    byId('auth-gate')?.classList.add('hidden');
    byId('workspace')?.classList.remove('hidden');
    byId('btn-check-update')?.classList.remove('hidden');
    byId('btn-refresh')?.classList.remove('hidden');
    byId('btn-lock')?.classList.remove('hidden');
    await refreshAll();
    connectWs();
  } catch (err) {
    state.token = '';
    setText('auth-error', err instanceof Error && err.message ? err.message : '连接失败');
  }
}

async function tryLocalUnlock(silent: boolean): Promise<boolean> {
  try {
    const res = await fetch('/v1/local-session');
    if (!res.ok) {
      if (!silent) {
        setText('auth-error', '当前非本机回环访问，请手动粘贴配对链接或 Bearer Token。');
      }
      return false;
    }
    const data = (await res.json()) as { token?: string };
    if (data && data.token) {
      await unlockWithToken(data.token);
      return true;
    }
  } catch {
    // 忽略本机自动解锁试探异常
  }
  return false;
}

async function injectSample(kind: 'low' | 'high' | 'choice'): Promise<void> {
  const presets: Record<'low' | 'high' | 'choice', Record<string, unknown>> = {
    low: {
      source: 'Desktop Console',
      riskLevel: 'low',
      title: '运行全量单元测试？',
      summary: '执行 pnpm verify 检查双端状态机与桌面连接器。',
      commandPreview: 'pnpm verify',
    },
    high: {
      source: 'Codex',
      riskLevel: 'high',
      title: '推送特性分支到远端？',
      summary: '将 feat/desktop-connector 推送至 origin，需长按 1s 蓄力确认。',
      commandPreview: 'git push -u origin feat/desktop-connector',
      diffPreview:
        '--- a/apps/mac-bridge/src/server.ts\n+++ b/apps/mac-bridge/src/server.ts\n@@ -84,1 +84,1 @@\n-GET, POST, PATCH, OPTIONS\n+GET, POST, PUT, PATCH, DELETE, OPTIONS',
    },
    choice: {
      source: 'T3 Code',
      riskLevel: 'medium',
      title: '选择桌面版默认窗口形态',
      summary: '决定启动时默认打开宽屏工作台还是迷你悬浮桌宠。',
      options: [
        { id: 'opt-1', label: '标准工作台', recommended: true },
        { id: 'opt-2', label: '迷你桌宠' },
        { id: 'opt-3', label: '仅菜单栏' },
      ],
    },
  };
  const res = await api('/v1/decisions', {
    method: 'POST',
    body: JSON.stringify(presets[kind]),
  });
  const data = (await res.json().catch(() => ({}))) as { autoApproved?: boolean };
  if (res.ok) {
    if (data.autoApproved) {
      showToast('命中低/中危白名单规则，已自动放行');
      void refreshCompanionAndRules();
    } else {
      showToast('已推送模拟待拍板任务');
    }
  }
}

function bindStaticListeners(): void {
  byId('btn-local-unlock')?.addEventListener('click', () => void tryLocalUnlock(false));
  byId('btn-manual-unlock')?.addEventListener(
    'click',
    () => void unlockWithToken(byId<HTMLInputElement>('token-input')?.value || ''),
  );
  byId<HTMLInputElement>('token-input')?.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') {
      void unlockWithToken(byId<HTMLInputElement>('token-input')?.value || '');
    }
  });
  byId('btn-refresh')?.addEventListener(
    'click',
    () => void refreshAll().then(() => showToast('状态已刷新')),
  );
  byId('btn-lock')?.addEventListener('click', () => lockConsole('已锁定当前控制台会话'));

  byId('btn-copy-uri')?.addEventListener('click', async () => {
    if (!state.pairingUri) return;
    try {
      await navigator.clipboard.writeText(state.pairingUri);
      showToast('已复制 pocketpet:// 配对链接');
    } catch {
      prompt('请手动复制配对链接：', state.pairingUri);
    }
  });

  byId('btn-rotate-token')?.addEventListener('click', async () => {
    if (!confirm('确认轮换 Bearer Token？旧设备连接将立即断开，需重新扫码配对。')) return;
    const res = await api('/v1/pairing/rotate', { method: 'POST', body: '{}' });
    if (!res.ok) {
      showToast('轮换失败');
      return;
    }
    const data = (await res.json()) as { payload?: { token?: string } };
    const nextToken = data.payload && data.payload.token;
    if (nextToken) {
      state.token = nextToken;
      sessionStorage.setItem(STORAGE_KEY, nextToken);
      await refreshAll();
      connectWs();
      showToast('密钥已轮换并自动重连');
    }
  });

  byId<HTMLButtonElement>('btn-quickstart')?.addEventListener('click', async () => {
    const btn = byId<HTMLButtonElement>('btn-quickstart');
    if (!btn) return;
    btn.disabled = true;
    btn.textContent = '正在配置…';
    try {
      const installService = Boolean(
        byId<HTMLInputElement>('quickstart-service-checkbox')?.checked,
      );
      const res = await api('/v1/quickstart', {
        method: 'POST',
        body: JSON.stringify({
          applyDetectedIntegrations: true,
          installService,
          autoSelectLocalAi: true,
        }),
      });
      const data = (await res.json().catch(() => ({}))) as {
        steps?: string[];
        message?: string;
      };
      if (res.ok) {
        await refreshAll();
        const firstStep =
          Array.isArray(data.steps) && data.steps.length > 0 && data.steps[0]
            ? data.steps[0]
            : '一键开箱配置已完成';
        showToast(firstStep);
      } else {
        showToast(data.message || '一键配置失败');
      }
    } finally {
      btn.disabled = false;
      btn.textContent = '一键全部就绪';
    }
  });

  byId('btn-apply-detected')?.addEventListener('click', async () => {
    const res = await api('/v1/integrations/apply', {
      method: 'POST',
      body: JSON.stringify({ target: 'detected' }),
    });
    const data = (await res.json().catch(() => ({}))) as {
      integrations?: IntegrationDescriptor[];
      applied?: unknown[];
      message?: string;
    };
    if (res.ok) {
      state.integrations = data.integrations || state.integrations;
      renderIntegrations();
      renderQuickstartBanner();
      const count = Array.isArray(data.applied) ? data.applied.length : 0;
      showToast(count > 0 ? `已接入本机 ${count} 个已装 AI 工具` : '本机暂无待接入的已装 AI 工具');
    } else {
      showToast(data.message || '写入配置失败');
    }
  });

  byId('btn-apply-all')?.addEventListener('click', async () => {
    const res = await api('/v1/integrations/apply', {
      method: 'POST',
      body: JSON.stringify({ target: 'all' }),
    });
    const data = (await res.json().catch(() => ({}))) as {
      integrations?: IntegrationDescriptor[];
      applied?: unknown[];
      message?: string;
    };
    if (res.ok) {
      state.integrations = data.integrations || state.integrations;
      renderIntegrations();
      renderQuickstartBanner();
      const count = Array.isArray(data.applied) ? data.applied.length : 0;
      showToast(count > 0 ? `已完成 ${count} 个 AI 工具配置合并` : '已完成全部 AI 工具配置合并');
    } else {
      showToast(data.message || '批量写入配置失败');
    }
  });

  const AI_PRESETS: Record<string, { baseUrl: string; model: string }> = {
    deepseek: { baseUrl: 'https://api.deepseek.com/v1', model: 'deepseek-chat' },
    openai: { baseUrl: 'https://api.openai.com/v1', model: 'gpt-4o-mini' },
    qwen: { baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1', model: 'qwen-plus' },
    openrouter: { baseUrl: 'https://openrouter.ai/api/v1', model: 'openai/gpt-4o-mini' },
    ollama: { baseUrl: 'http://127.0.0.1:11434/v1', model: 'qwen2.5:7b' },
    lmstudio: { baseUrl: 'http://127.0.0.1:1234/v1', model: 'local-model' },
  };
  document.querySelectorAll<HTMLButtonElement>('[data-ai-preset]').forEach((btn) => {
    btn.addEventListener('click', () => {
      const presetKey = btn.getAttribute('data-ai-preset');
      const preset = presetKey ? AI_PRESETS[presetKey] : undefined;
      if (!preset) return;
      const baseInput = byId<HTMLInputElement>('ai-base-url');
      const modelInput = byId<HTMLInputElement>('ai-model');
      if (baseInput) baseInput.value = preset.baseUrl;
      if (modelInput) modelInput.value = preset.model;
      setText('ai-feedback', '已填入预设，填写密钥（本地模型可免填）后点击「保存并启用」。');
    });
  });

  byId<HTMLButtonElement>('btn-ai-discover')?.addEventListener('click', async () => {
    const btn = byId<HTMLButtonElement>('btn-ai-discover');
    if (!btn) return;
    btn.disabled = true;
    setText('ai-feedback', '正在探测本机 Ollama / LM Studio…');
    try {
      const res = await api('/v1/ai/discover');
      const data = (await res.json().catch(() => ({}))) as ConsoleAiDiscovery;
      if (res.ok) {
        state.aiDiscovery = data;
        renderDiscoveredAi();
        renderQuickstartBanner();
        const rec = data.recommended;
        if (rec && rec.source === 'local_service') {
          const baseInput = byId<HTMLInputElement>('ai-base-url');
          const modelInput = byId<HTMLInputElement>('ai-model');
          if (baseInput) baseInput.value = rec.baseUrl;
          if (modelInput) modelInput.value = rec.recommendedModel;
          setText('ai-feedback', rec.hint || `已发现 ${rec.label}`);
          showToast(`已发现本机免 Key 模型：${rec.recommendedModel}`);
        } else {
          setText(
            'ai-feedback',
            '未检测到运行中的本机 Ollama / LM Studio，可选择上方云端服务商填入 API Key。',
          );
        }
      }
    } finally {
      btn.disabled = false;
    }
  });

  byId<HTMLButtonElement>('btn-ai-test')?.addEventListener('click', async () => {
    const btn = byId<HTMLButtonElement>('btn-ai-test');
    if (!btn) return;
    btn.disabled = true;
    setText('ai-feedback', '正在测试 AI 模型连通性…');
    try {
      const payload: Record<string, string> = {
        baseUrl: byId<HTMLInputElement>('ai-base-url')?.value.trim() || '',
        model: byId<HTMLInputElement>('ai-model')?.value.trim() || '',
      };
      const key = byId<HTMLInputElement>('ai-api-key')?.value.trim() || '';
      if (key) payload.apiKey = key;
      const res = await api('/v1/ai/test', { method: 'POST', body: JSON.stringify(payload) });
      const data = (await res.json().catch(() => ({}))) as { ok?: boolean; message?: string };
      setText('ai-feedback', data.message || (data.ok ? '已连通' : '测试失败'));
      showToast(data.ok ? 'AI 模型连通正常' : data.message || 'AI 连通失败');
    } finally {
      btn.disabled = false;
    }
  });

  byId('btn-ai-save')?.addEventListener('click', async () => {
    const payload: Record<string, string> = {
      baseUrl: byId<HTMLInputElement>('ai-base-url')?.value.trim() || '',
      model: byId<HTMLInputElement>('ai-model')?.value.trim() || '',
    };
    const key = byId<HTMLInputElement>('ai-api-key')?.value.trim() || '';
    if (key) payload.apiKey = key;
    const res = await api('/v1/ai/config', { method: 'PATCH', body: JSON.stringify(payload) });
    const data = (await res.json().catch(() => ({}))) as {
      aiConfig?: ConsoleAiConfig;
      message?: string;
    };
    if (res.ok && data.aiConfig) {
      state.aiConfig = data.aiConfig;
      const keyInput = byId<HTMLInputElement>('ai-api-key');
      if (keyInput) keyInput.value = '';
      renderAiConfig();
      setText('ai-feedback', `已保存并热生效（${data.aiConfig.model || ''}）。`);
      showToast('AI 大模型配置已保存');
      void refreshAll();
    } else {
      setText('ai-feedback', data.message || '保存失败');
    }
  });

  byId('btn-ai-clear-key')?.addEventListener('click', async () => {
    const res = await api('/v1/ai/config', {
      method: 'PATCH',
      body: JSON.stringify({ clearApiKey: true }),
    });
    const data = (await res.json().catch(() => ({}))) as { aiConfig?: ConsoleAiConfig };
    if (res.ok && data.aiConfig) {
      state.aiConfig = data.aiConfig;
      const keyInput = byId<HTMLInputElement>('ai-api-key');
      if (keyInput) keyInput.value = '';
      renderAiConfig();
      setText('ai-feedback', '已清除 API Key。');
      showToast('已清除 API Key');
    }
  });

  byId('btn-service-install')?.addEventListener('click', async () => {
    const res = await api('/v1/service/install', { method: 'POST', body: '{}' });
    const data = (await res.json().catch(() => ({}))) as { ok?: boolean; message?: string };
    await refreshAll();
    showToast(data.ok ? '已启用开机常驻服务' : data.message || '安装完成，请检查守护状态');
  });

  byId('btn-service-uninstall')?.addEventListener('click', async () => {
    const res = await api('/v1/service/uninstall', { method: 'POST', body: '{}' });
    const data = (await res.json().catch(() => ({}))) as { message?: string };
    await refreshAll();
    showToast(data.message || '已移除开机自启配置');
  });

  byId('btn-stt-cloud')?.addEventListener('click', async () => {
    await api('/v1/voice/config', {
      method: 'PATCH',
      body: JSON.stringify({ sttProvider: 'cloud' }),
    });
    showToast('已切换为云端 Whisper');
  });
  byId('btn-stt-mlx')?.addEventListener('click', async () => {
    await api('/v1/voice/config', {
      method: 'PATCH',
      body: JSON.stringify({ sttProvider: 'mlx_whisper' }),
    });
    showToast('已切换为本地 mlx-whisper');
  });
  byId('btn-toggle-silent')?.addEventListener('click', async () => {
    const current = !(
      state.bridgeState &&
      state.bridgeState.voiceConfig &&
      state.bridgeState.voiceConfig.silentSubtitleOnly === false
    );
    await api('/v1/voice/config', {
      method: 'PATCH',
      body: JSON.stringify({ silentSubtitleOnly: !current }),
    });
    showToast(!current ? '已开启办公静音仅字幕' : '已关闭静音仅字幕');
  });

  byId<HTMLButtonElement>('btn-capture-mic')?.addEventListener('click', async () => {
    const btn = byId<HTMLButtonElement>('btn-capture-mic');
    if (!btn) return;
    btn.disabled = true;
    btn.textContent = '正在收音 4s…';
    try {
      const res = await api('/v1/voice/capture-mac', {
        method: 'POST',
        body: JSON.stringify({ durationSec: 4 }),
      });
      const data = (await res.json().catch(() => ({}))) as {
        transcript?: string;
        message?: string;
      };
      showToast(res.ok ? `识别完成：${data.transcript || ''}` : data.message || '采音失败');
    } finally {
      btn.disabled = false;
      btn.textContent = '桌面麦收音 4s';
    }
  });

  byId('btn-send-voice')?.addEventListener('click', async () => {
    const input = byId<HTMLInputElement>('voice-text-input');
    if (!input) return;
    const text = input.value.trim();
    if (!text) return;
    input.value = '';
    const res = await api('/v1/voice/utterance', {
      method: 'POST',
      body: JSON.stringify({ text, route: 'mac_mic' }),
    });
    const data = (await res.json().catch(() => ({}))) as {
      intent?: { replyText?: string };
      message?: string;
    };
    showToast(res.ok ? data.intent?.replyText || '已处理口令' : data.message || '处理失败');
  });
  byId<HTMLInputElement>('voice-text-input')?.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') byId('btn-send-voice')?.click();
  });

  byId('btn-sim-low')?.addEventListener('click', () => void injectSample('low'));
  byId('btn-sim-high')?.addEventListener('click', () => void injectSample('high'));
  byId('btn-sim-choice')?.addEventListener('click', () => void injectSample('choice'));

  byId('btn-recap-today')?.addEventListener('click', () => {
    state.recapRange = 'today';
    renderCompanionRecap();
  });
  byId('btn-recap-week')?.addEventListener('click', () => {
    state.recapRange = 'week';
    renderCompanionRecap();
  });

  byId('btn-add-rule')?.addEventListener('click', async () => {
    const fb = byId('rule-feedback');
    fb?.classList.add('hidden');
    const commandInput = byId<HTMLInputElement>('rule-command-input');
    const sourceInput = byId<HTMLInputElement>('rule-source-input');
    const cwdInput = byId<HTMLInputElement>('rule-cwd-input');
    const riskSelect = byId<HTMLSelectElement>('rule-risk-select');
    const commandPrefix = commandInput?.value.trim() || '';
    const source = sourceInput?.value.trim() || '';
    const cwdPrefix = cwdInput?.value.trim() || '';
    const maxRiskLevel = riskSelect?.value || 'medium';
    const res = await api('/v1/approval-rules', {
      method: 'POST',
      body: JSON.stringify({
        commandPrefix,
        maxRiskLevel,
        ...(source ? { source } : {}),
        ...(cwdPrefix ? { cwdPrefix } : {}),
      }),
    });
    const data = (await res.json().catch(() => ({}))) as {
      rules?: ApprovalRuleItem[];
      message?: string;
    };
    if (!res.ok) {
      if (fb) {
        fb.textContent = data.message || '规则创建失败';
        fb.classList.remove('hidden');
      }
      return;
    }
    if (commandInput) commandInput.value = '';
    state.approvalRules = data.rules || [];
    renderApprovalRules();
    showToast('已添加低/中危白名单规则');
  });

  byId('log-filter-all')?.addEventListener('click', () => {
    state.logFilterLevel = '';
    renderLogs();
  });
  byId('log-filter-warn')?.addEventListener('click', () => {
    state.logFilterLevel = 'warn';
    renderLogs();
  });
  byId<HTMLInputElement>('log-search-input')?.addEventListener('input', (e) => {
    const target = e.target as HTMLInputElement | null;
    state.logSearch = target?.value || '';
    renderLogs();
  });
  byId('btn-toggle-debug-log')?.addEventListener('click', async () => {
    const nextLevel: ConsoleLogLevel = state.logLevel === 'debug' ? 'info' : 'debug';
    const res = await api('/v1/logs/level', {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ level: nextLevel }),
    });
    if (res.ok) {
      const data = (await res.json()) as { logLevel?: ConsoleLogLevel };
      state.logLevel = data.logLevel || nextLevel;
      const logRes = await api('/v1/logs?limit=120');
      if (logRes.ok) {
        const logData = (await logRes.json()) as { logs?: ConsoleLogEntry[] };
        state.logs = logData.logs || state.logs;
      }
      renderLogs();
      showToast(state.logLevel === 'debug' ? '已开启详细调试日志' : '已切回标准运行日志');
    }
  });

  byId('btn-export-logs')?.addEventListener('click', async () => {
    try {
      const res = await api('/v1/logs/export');
      if (!res.ok) {
        showToast('导出排查包失败');
        return;
      }
      const jsonText = await res.text();
      const blob = new Blob([jsonText], { type: 'application/json;charset=utf-8' });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      const stamp = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
      a.href = url;
      a.download = `pocket-pet-bridge-diagnostics-${stamp}.json`;
      document.body.appendChild(a);
      a.click();
      a.remove();
      URL.revokeObjectURL(url);
      showToast('已下载脱敏排查包');
    } catch {
      showToast('导出排查包失败');
    }
  });

  byId('btn-copy-logs-summary')?.addEventListener('click', async () => {
    try {
      const res = await api('/v1/logs/export?format=text');
      if (!res.ok) {
        showToast('获取诊断摘要失败');
        return;
      }
      const text = await res.text();
      await navigator.clipboard.writeText(text);
      showToast('已复制脱敏诊断摘要到剪贴板');
    } catch {
      showToast('复制诊断摘要失败');
    }
  });

  byId('btn-clear-logs')?.addEventListener('click', async () => {
    const res = await api('/v1/logs', { method: 'DELETE' });
    if (res.ok) {
      state.logs = [];
      renderLogs();
      showToast('已清空日志缓冲');
    }
  });

  byId<HTMLButtonElement>('btn-check-update')?.addEventListener('click', async () => {
    const btn = byId<HTMLButtonElement>('btn-check-update');
    if (!btn) return;
    btn.disabled = true;
    btn.textContent = '检查中…';
    try {
      const res = await api('/v1/update-check');
      const data = (await res.json().catch(() => ({}))) as {
        releaseUrl?: string;
        hasUpdate?: boolean;
        latestVersion?: string;
        message?: string;
      };
      const releaseLink = byId('github-release-link');
      if (data.releaseUrl && releaseLink) {
        releaseLink.setAttribute('href', data.releaseUrl);
      }
      if (data.hasUpdate && data.latestVersion) {
        if (releaseLink) releaseLink.textContent = `发现新版本 v${data.latestVersion} · GitHub`;
        showToast(`发现新版本 v${data.latestVersion}，点击右上角 GitHub 前往下载`);
      } else {
        showToast(data.message || '当前已是最新版本');
      }
    } catch {
      showToast('检查更新失败，请直接访问 GitHub Releases');
    } finally {
      btn.disabled = false;
      btn.textContent = '检查更新';
    }
  });

  byId('modal-close')?.addEventListener('click', () =>
    byId('snippet-modal')?.classList.add('hidden'),
  );
  byId('snippet-modal')?.addEventListener('click', (e) => {
    const modal = byId('snippet-modal');
    if (modal && e.target === modal) modal.classList.add('hidden');
  });
  byId('modal-copy')?.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(byId('modal-code')?.textContent || '');
      showToast('已复制配置片段');
    } catch {
      // 忽略剪贴板权限异常
    }
  });
}

bindStaticListeners();

// 启动自动尝试恢复会话或本机一键解锁
if (state.token) {
  void unlockWithToken(state.token);
} else {
  void tryLocalUnlock(true);
}
