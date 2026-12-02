import { BRIDGE_APP_VERSION, GITHUB_RELEASES_URL } from '../updateCheck.js';

/**
 * Pocket Pet 桌面连接器内置 Web 控制中心（方向 A · 温润极简）
 * 零外部 CDN / 框架依赖，纯静态内联 HTML，严禁在 HTML 源码中嵌入任何 Bearer Token 或 API Key。
 * 本机回环访问可通过受 127.0.0.1/::1 限制的 /v1/local-session 一键解锁；局域网访问需手动输入 Token 或配对链接。
 */
export function renderConnectorConsoleHtml(options: { bridgeId: string }): string {
  const safeBridgeId = escapeHtml(options.bridgeId);
  return `<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Pocket Pet · 桌面连接器控制中心</title>
  <style>
    :root {
      --bg: #F7F6F2;
      --mist: #EAE5DC;
      --card: rgba(255, 255, 255, 0.9);
      --ink: #1C1B1A;
      --sub: #474440;
      --muted: #75716B;
      --line: rgba(28, 27, 26, 0.09);
      --amber: #D97736;
      --amber-soft: rgba(217, 119, 54, 0.12);
      --crimson: #D64545;
      --crimson-soft: rgba(214, 69, 69, 0.11);
      --radius-lg: 22px;
      --radius-md: 14px;
      --radius-pill: 999px;
      --shadow: 0 10px 30px rgba(28, 27, 26, 0.045);
      --font-sans: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", sans-serif;
      --font-mono: ui-monospace, "SF Mono", Menlo, Monaco, Consolas, monospace;
    }
    * { box-sizing: border-box; }
    html, body {
      margin: 0;
      padding: 0;
      background: radial-gradient(1200px 600px at 18% -10%, #FFFFFF 0%, var(--bg) 56%, #EFECE5 100%);
      color: var(--ink);
      font-family: var(--font-sans);
      -webkit-font-smoothing: antialiased;
      min-height: 100%;
    }
    .shell {
      max-width: 1180px;
      margin: 0 auto;
      padding: 22px 20px 44px;
    }
    .topbar {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 16px;
      flex-wrap: wrap;
      margin-bottom: 22px;
    }
    .brand {
      display: flex;
      align-items: center;
      gap: 12px;
    }
    .brand-mark {
      width: 40px;
      height: 40px;
      border-radius: 14px;
      background: linear-gradient(155deg, #FFFFFF 0%, #EFEAE0 100%);
      border: 1px solid var(--line);
      box-shadow: var(--shadow);
      display: grid;
      place-items: center;
      position: relative;
    }
    .brand-mark::after {
      content: "";
      width: 10px;
      height: 10px;
      border-radius: 50%;
      background: var(--amber);
      box-shadow: 0 0 0 4px var(--amber-soft);
    }
    .brand-title {
      font-size: 19px;
      font-weight: 600;
      letter-spacing: -0.02em;
      margin: 0;
    }
    .brand-sub {
      font-size: 12px;
      color: var(--muted);
      margin-top: 2px;
    }
    .top-actions {
      display: flex;
      align-items: center;
      gap: 8px;
      flex-wrap: wrap;
    }
    .pill {
      display: inline-flex;
      align-items: center;
      gap: 7px;
      padding: 7px 13px;
      border-radius: var(--radius-pill);
      background: var(--card);
      border: 1px solid var(--line);
      font-size: 12px;
      color: var(--sub);
      font-weight: 500;
    }
    .dot {
      width: 7px;
      height: 7px;
      border-radius: 50%;
      background: var(--muted);
      flex-shrink: 0;
    }
    .dot.live { background: var(--amber); box-shadow: 0 0 0 4px var(--amber-soft); }
    .dot.danger { background: var(--crimson); box-shadow: 0 0 0 4px var(--crimson-soft); }
    button {
      font-family: inherit;
      cursor: pointer;
      border: none;
      transition: transform 0.14s ease, background 0.16s ease, opacity 0.16s ease, border-color 0.16s ease;
    }
    button:active:not(:disabled) { transform: scale(0.98); }
    button:disabled { opacity: 0.48; cursor: not-allowed; }
    .btn {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      gap: 6px;
      padding: 9px 15px;
      border-radius: var(--radius-pill);
      font-size: 12.5px;
      font-weight: 600;
      line-height: 1;
    }
    .btn-primary {
      background: var(--ink);
      color: #FFFFFF;
    }
    .btn-primary:hover:not(:disabled) { background: #2D2B29; }
    .btn-amber {
      background: var(--amber);
      color: #FFFFFF;
    }
    .btn-amber:hover:not(:disabled) { opacity: 0.92; }
    .btn-ghost {
      background: rgba(255, 255, 255, 0.72);
      color: var(--ink);
      border: 1px solid var(--line);
    }
    .btn-ghost:hover:not(:disabled) { background: #FFFFFF; }
    .btn-danger {
      background: var(--crimson-soft);
      color: var(--crimson);
      border: 1px solid rgba(214, 69, 69, 0.25);
    }
    .btn-danger:hover:not(:disabled) { background: rgba(214, 69, 69, 0.17); }
    .btn-sm { padding: 6px 11px; font-size: 11.5px; }
    .card {
      background: var(--card);
      border: 1px solid var(--line);
      border-radius: var(--radius-lg);
      box-shadow: var(--shadow);
      padding: 18px 20px;
    }
    .card-header {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 10px;
      margin-bottom: 14px;
    }
    .card-title {
      font-size: 15px;
      font-weight: 600;
      margin: 0;
      letter-spacing: -0.01em;
    }
    .card-subtitle {
      font-size: 12px;
      color: var(--muted);
      margin: 2px 0 0;
    }
    .auth-gate {
      max-width: 520px;
      margin: 56px auto;
      text-align: left;
    }
    .field {
      width: 100%;
      padding: 11px 14px;
      border-radius: var(--radius-md);
      border: 1px solid var(--line);
      background: #FFFFFF;
      color: var(--ink);
      font-family: inherit;
      font-size: 13px;
      outline: none;
    }
    .field:focus { border-color: var(--ink); }
    .grid {
      display: grid;
      grid-template-columns: minmax(0, 1.32fr) minmax(320px, 0.92fr);
      gap: 18px;
      align-items: start;
    }
    .col {
      display: flex;
      flex-direction: column;
      gap: 18px;
      min-width: 0;
    }
    .kpi-row {
      display: grid;
      grid-template-columns: repeat(4, minmax(0, 1fr));
      gap: 10px;
    }
    .kpi {
      background: rgba(234, 229, 220, 0.45);
      border-radius: var(--radius-md);
      padding: 11px 12px;
    }
    .kpi-label { font-size: 11px; color: var(--muted); }
    .kpi-value { font-size: 17px; font-weight: 600; margin-top: 3px; letter-spacing: -0.02em; }
    .tag {
      display: inline-flex;
      align-items: center;
      padding: 3px 9px;
      border-radius: var(--radius-pill);
      font-size: 11px;
      font-weight: 600;
      background: var(--mist);
      color: var(--sub);
    }
    .tag.amber { background: var(--amber-soft); color: var(--amber); }
    .tag.crimson { background: var(--crimson-soft); color: var(--crimson); }
    .decision-item {
      border: 1px solid var(--line);
      border-radius: 18px;
      background: #FFFFFF;
      padding: 15px 16px;
      margin-bottom: 12px;
    }
    .decision-item:last-child { margin-bottom: 0; }
    .decision-meta {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 8px;
      flex-wrap: wrap;
      margin-bottom: 8px;
    }
    .decision-title {
      font-size: 15px;
      font-weight: 600;
      margin: 0 0 4px;
    }
    .decision-summary {
      font-size: 12.5px;
      color: var(--sub);
      line-height: 1.5;
      margin: 0 0 10px;
    }
    .code-box {
      background: #1C1B1A;
      color: #F4F1EA;
      border-radius: 12px;
      padding: 10px 12px;
      font-family: var(--font-mono);
      font-size: 11.5px;
      line-height: 1.5;
      overflow-x: auto;
      white-space: pre-wrap;
      word-break: break-word;
      margin-bottom: 10px;
    }
    .diff-line-add { color: #9CE0B4; }
    .diff-line-del { color: #F59D9D; }
    .actions-row {
      display: flex;
      align-items: center;
      gap: 8px;
      flex-wrap: wrap;
      margin-top: 10px;
    }
    .hold-btn {
      position: relative;
      overflow: hidden;
      user-select: none;
      -webkit-user-select: none;
      background: var(--crimson);
      color: #FFFFFF;
      min-width: 154px;
    }
    .hold-fill {
      position: absolute;
      inset: 0;
      width: 0%;
      background: rgba(255, 255, 255, 0.28);
      pointer-events: none;
    }
    .hold-label { position: relative; z-index: 1; }
    .qr-wrap {
      display: flex;
      gap: 16px;
      align-items: center;
      flex-wrap: wrap;
    }
    .qr-box {
      width: 152px;
      height: 152px;
      border-radius: 16px;
      background: #FFFFFF;
      border: 1px solid var(--line);
      padding: 8px;
      display: grid;
      place-items: center;
      flex-shrink: 0;
    }
    .qr-box svg { width: 100%; height: 100%; display: block; }
    .pair-info {
      flex: 1;
      min-width: 180px;
      display: flex;
      flex-direction: column;
      gap: 8px;
    }
    .mono-line {
      font-family: var(--font-mono);
      font-size: 11.5px;
      background: rgba(234, 229, 220, 0.55);
      border-radius: 10px;
      padding: 8px 10px;
      word-break: break-all;
      color: var(--sub);
    }
    .list-row {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 10px;
      padding: 10px 0;
      border-bottom: 1px solid var(--line);
    }
    .list-row:last-child { border-bottom: none; padding-bottom: 0; }
    .list-row:first-child { padding-top: 0; }
    .row-main { min-width: 0; flex: 1; }
    .row-title { font-size: 13px; font-weight: 600; display: flex; align-items: center; gap: 7px; flex-wrap: wrap; }
    .row-desc { font-size: 11.5px; color: var(--muted); margin-top: 2px; line-height: 1.4; word-break: break-all; }
    .stat-bars {
      display: grid;
      grid-template-columns: repeat(2, minmax(0, 1fr));
      gap: 8px 12px;
      margin-top: 10px;
    }
    .stat-label {
      display: flex;
      justify-content: space-between;
      font-size: 11.5px;
      color: var(--sub);
      margin-bottom: 4px;
    }
    .bar-track {
      height: 6px;
      border-radius: 99px;
      background: var(--mist);
      overflow: hidden;
    }
    .bar-fill {
      height: 100%;
      border-radius: 99px;
      background: var(--ink);
      transition: width 0.25s ease;
    }
    .bar-fill.warn { background: var(--amber); }
    .log-list {
      max-height: 230px;
      overflow-y: auto;
      font-family: var(--font-mono);
      font-size: 11px;
      line-height: 1.55;
      background: rgba(234, 229, 220, 0.36);
      border-radius: 14px;
      padding: 10px 12px;
    }
    .log-line {
      padding: 3px 0;
      border-bottom: 1px dashed rgba(28, 27, 26, 0.07);
      display: flex;
      gap: 8px;
      align-items: baseline;
    }
    .log-line:last-child { border-bottom: none; }
    .log-time { color: var(--muted); flex-shrink: 0; }
    .log-cat { color: var(--amber); font-weight: 600; flex-shrink: 0; }
    .log-cat.warn { color: var(--amber); }
    .log-cat.error { color: var(--crimson); }
    .log-cat.debug { color: var(--muted); }
    .log-fields { color: var(--muted); font-size: 10.5px; word-break: break-all; }
    .log-toolbar {
      display: flex;
      flex-wrap: wrap;
      gap: 6px;
      align-items: center;
      margin-bottom: 10px;
    }
    .log-chip {
      border: 1px solid var(--line);
      background: #FFFFFF;
      color: var(--sub);
      border-radius: var(--radius-pill);
      padding: 4px 10px;
      font-size: 11px;
      font-family: inherit;
      cursor: pointer;
    }
    .log-chip.active {
      background: var(--ink);
      color: #FFFFFF;
      border-color: var(--ink);
    }
    .log-search {
      flex: 1 1 120px;
      min-width: 110px;
      padding: 5px 10px;
      border-radius: var(--radius-pill);
      border: 1px solid var(--line);
      background: #FFFFFF;
      color: var(--ink);
      font-size: 11.5px;
      font-family: inherit;
      outline: none;
    }
    .log-search:focus { border-color: var(--ink); }
    .toast {
      position: fixed;
      left: 50%;
      bottom: 22px;
      transform: translateX(-50%) translateY(16px);
      background: var(--ink);
      color: #FFFFFF;
      padding: 10px 18px;
      border-radius: var(--radius-pill);
      font-size: 12.5px;
      font-weight: 500;
      opacity: 0;
      pointer-events: none;
      transition: opacity 0.2s ease, transform 0.2s ease;
      box-shadow: 0 12px 26px rgba(28, 27, 26, 0.22);
      z-index: 40;
    }
    .toast.show { opacity: 1; transform: translateX(-50%) translateY(0); }
    .empty {
      padding: 20px 12px;
      text-align: center;
      color: var(--muted);
      font-size: 12.5px;
      background: rgba(234, 229, 220, 0.3);
      border-radius: 14px;
    }
    .hidden { display: none !important; }
    .modal-backdrop {
      position: fixed;
      inset: 0;
      background: rgba(28, 27, 26, 0.38);
      display: grid;
      place-items: center;
      padding: 16px;
      z-index: 50;
    }
    .modal-card {
      width: min(640px, 100%);
      max-height: 82vh;
      overflow-y: auto;
      background: var(--bg);
      border-radius: 24px;
      padding: 20px 22px;
      box-shadow: 0 24px 60px rgba(28, 27, 26, 0.22);
    }
    .quickstart-card {
      margin-bottom: 18px;
      background: linear-gradient(135deg, rgba(255, 255, 255, 0.96) 0%, rgba(217, 119, 54, 0.09) 100%);
      border: 1px solid rgba(217, 119, 54, 0.24);
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 14px;
      flex-wrap: wrap;
    }
    .more-tools {
      margin-top: 10px;
      border-top: 1px solid var(--line);
      padding-top: 8px;
    }
    .more-tools summary {
      cursor: pointer;
      font-size: 12px;
      color: var(--muted);
      list-style: none;
      user-select: none;
      padding: 4px 0;
    }
    .more-tools summary::-webkit-details-marker { display: none; }
    .chip-row {
      display: flex;
      gap: 6px;
      flex-wrap: wrap;
      margin-top: 8px;
    }
    @media (max-width: 900px) {
      .grid { grid-template-columns: 1fr; }
      .kpi-row { grid-template-columns: repeat(2, minmax(0, 1fr)); }
    }
  </style>
</head>
<body>
  <div class="shell">
    <header class="topbar">
      <div class="brand">
        <div class="brand-mark" aria-hidden="true"></div>
        <div>
          <h1 class="brand-title">Pocket Pet · 桌面连接器</h1>
          <div class="brand-sub">节点 <span id="header-bridge-id">${safeBridgeId}</span> · 私网安全协同 · 零明文密钥落盘</div>
        </div>
      </div>
      <div class="top-actions">
        <span class="pill" id="ws-pill"><span class="dot" id="ws-dot"></span><span id="ws-label">未解锁</span></span>
        <span class="pill" id="platform-pill">平台检测中</span>
        <a class="pill" id="github-release-link" href="${GITHUB_RELEASES_URL}" target="_blank" rel="noopener noreferrer" style="text-decoration:none;">v${BRIDGE_APP_VERSION} · GitHub</a>
        <button class="btn btn-ghost btn-sm hidden" id="btn-check-update">检查更新</button>
        <button class="btn btn-ghost btn-sm hidden" id="btn-refresh">刷新</button>
        <button class="btn btn-ghost btn-sm hidden" id="btn-lock">锁定</button>
      </div>
    </header>

    <section id="auth-gate" class="card auth-gate">
      <h2 class="card-title">解锁桌面连接器控制中心</h2>
      <p class="card-subtitle" style="margin-bottom:14px;">仅允许局域网或 Tailscale 私网访问；页面静态源码不包含任何密钥。</p>
      <div style="display:flex;flex-direction:column;gap:10px;">
        <button class="btn btn-primary" id="btn-local-unlock">本机一键解锁（127.0.0.1 专用）</button>
        <div style="text-align:center;font-size:11.5px;color:var(--muted);">或从局域网设备输入配对链接 / Bearer Token</div>
        <input class="field" id="token-input" type="password" placeholder="粘贴 pocketpet://pair?... 或 pp_..." />
        <button class="btn btn-ghost" id="btn-manual-unlock">使用密钥解锁</button>
        <div id="auth-error" style="font-size:12px;color:var(--crimson);min-height:16px;"></div>
      </div>
    </section>

    <main id="workspace" class="hidden">
      <section id="quickstart-banner" class="card quickstart-card hidden">
        <div style="min-width:220px;flex:1;">
          <div style="font-size:14.5px;font-weight:600;color:var(--ink);">开箱一键就绪</div>
          <div id="quickstart-summary" style="font-size:12px;color:var(--sub);margin-top:3px;line-height:1.45;">自动接入本机已安装的 AI 编程工具并探测免 Key 本地模型，不污染未安装目录。</div>
        </div>
        <div style="display:flex;gap:8px;align-items:center;flex-wrap:wrap;">
          <label style="display:inline-flex;align-items:center;gap:6px;font-size:12px;color:var(--sub);cursor:pointer;">
            <input type="checkbox" id="quickstart-service-checkbox" /> 同时启用开机自启
          </label>
          <button class="btn btn-amber" id="btn-quickstart">一键全部就绪</button>
        </div>
      </section>

      <section class="kpi-row" style="margin-bottom:18px;">
        <div class="kpi"><div class="kpi-label">在线协同终端</div><div class="kpi-value" id="kpi-clients">0</div></div>
        <div class="kpi"><div class="kpi-label">活跃伴工 Agent</div><div class="kpi-value" id="kpi-agents">0</div></div>
        <div class="kpi"><div class="kpi-label">待拍板队列</div><div class="kpi-value" id="kpi-pending">0</div></div>
        <div class="kpi"><div class="kpi-label">本次伴工收益</div><div class="kpi-value" id="kpi-coins">0 釉币</div></div>
      </section>

      <div class="grid">
        <div class="col">
          <section class="card">
            <div class="card-header">
              <div>
                <h2 class="card-title">桌面协同与待拍板中心</h2>
                <p class="card-subtitle">高危操作支持长按 1 秒蓄力确认，极高危操作需显式二次确认解锁</p>
              </div>
              <div style="display:flex;gap:6px;flex-wrap:wrap;">
                <button class="btn btn-ghost btn-sm" id="btn-sim-low">模拟常规</button>
                <button class="btn btn-ghost btn-sm" id="btn-sim-high">模拟高危</button>
                <button class="btn btn-ghost btn-sm" id="btn-sim-choice">模拟多选</button>
              </div>
            </div>
            <div id="active-agents-box" style="margin-bottom:12px;"></div>
            <div id="pending-decisions-box"></div>
          </section>

          <section class="card">
            <div class="card-header">
              <div>
                <h2 class="card-title">桌边语音与意图分流</h2>
                <p class="card-subtitle">默认遵循「办公静音仅字幕」，支持云端 Whisper 与本地 mlx-whisper 切换</p>
              </div>
              <span class="tag" id="mic-backend-tag">采音检测中</span>
            </div>
            <div style="display:flex;gap:8px;flex-wrap:wrap;margin-bottom:12px;">
              <button class="btn btn-primary btn-sm" id="btn-stt-cloud">云端 Whisper</button>
              <button class="btn btn-ghost btn-sm" id="btn-stt-mlx">本地 mlx-whisper</button>
              <button class="btn btn-ghost btn-sm" id="btn-toggle-silent">静音仅字幕：开</button>
              <button class="btn btn-amber btn-sm" id="btn-capture-mic">桌面麦收音 4s</button>
            </div>
            <div style="display:flex;gap:8px;">
              <input class="field" id="voice-text-input" placeholder="输入一句口令测试意图分流（如：同意执行 / 给釉丸喂点吃的）" />
              <button class="btn btn-primary" id="btn-send-voice" style="flex-shrink:0;">发送</button>
            </div>
            <div id="voice-subtitle-box" class="mono-line" style="margin-top:10px;">暂无最新语音字幕</div>
          </section>

          <section class="card" id="approval-rules-card">
            <div class="card-header">
              <div>
                <h2 class="card-title">低/中危白名单减噪</h2>
                <p class="card-subtitle">仅支持低/中危命令自动放行；高危与极高危硬编码禁止加入白名单</p>
              </div>
              <span class="tag" id="rules-count-tag">0 条规则</span>
            </div>
            <div style="display:grid;grid-template-columns:minmax(0,1.4fr) minmax(0,0.9fr);gap:8px;margin-bottom:8px;">
              <input class="field" style="padding:8px 11px;font-size:12px;" id="rule-command-input" placeholder="命令前缀（必填，如 pnpm test）" />
              <input class="field" style="padding:8px 11px;font-size:12px;" id="rule-source-input" placeholder="来源（可选，如 Claude Code）" />
            </div>
            <div style="display:grid;grid-template-columns:minmax(0,1.4fr) auto auto;gap:8px;margin-bottom:10px;align-items:center;">
              <input class="field" style="padding:8px 11px;font-size:12px;" id="rule-cwd-input" placeholder="项目目录前缀（可选，如 /Users/me/repo）" />
              <select class="field" style="padding:8px 10px;font-size:12px;width:auto;" id="rule-risk-select">
                <option value="medium">中危及以下</option>
                <option value="low">仅低危</option>
              </select>
              <button class="btn btn-primary btn-sm" id="btn-add-rule">添加规则</button>
            </div>
            <div id="rule-feedback" style="font-size:11.5px;color:var(--crimson);margin-bottom:8px;" class="hidden"></div>
            <div id="approval-rules-box"></div>
          </section>

          <section class="card" id="companion-recap-card">
            <div class="card-header">
              <div>
                <h2 class="card-title">伴工复盘</h2>
                <p class="card-subtitle" id="companion-recap-sub">按日与 Agent 汇总伴工专注时长与决策记录</p>
              </div>
              <div style="display:flex;gap:6px;">
                <button class="btn btn-primary btn-sm" id="btn-recap-today">今日</button>
                <button class="btn btn-ghost btn-sm" id="btn-recap-week">近 7 天</button>
              </div>
            </div>
            <div id="companion-recap-box"></div>
          </section>

          <section class="card">
            <div class="card-header">
              <div>
                <h2 class="card-title">最近决策归档</h2>
                <p class="card-subtitle">跨手机主屏、小米背屏、小米手环与桌面端统一归档</p>
              </div>
            </div>
            <div id="history-box"></div>
          </section>
        </div>

        <div class="col">
          <section class="card">
            <div class="card-header">
              <div>
                <h2 class="card-title">釉丸跨端实时镜像</h2>
                <p class="card-subtitle" id="pet-sync-meta">等待手机端或桌面版同步宠物快照</p>
              </div>
              <span class="tag amber" id="pet-expression-tag">待机</span>
            </div>
            <div id="pet-mirror-box"></div>
          </section>

          <section class="card">
            <div class="card-header">
              <div>
                <h2 class="card-title">手机 / 桌面扫码配对</h2>
                <p class="card-subtitle">主屏 App「设置 → Mac 协同」扫码或粘贴链接即可建连</p>
              </div>
              <button class="btn btn-danger btn-sm" id="btn-rotate-token">轮换密钥</button>
            </div>
            <div class="qr-wrap">
              <div class="qr-box" id="qr-svg-box"><span style="font-size:11px;color:var(--muted);">加载二维码…</span></div>
              <div class="pair-info">
                <div class="mono-line" id="pair-lan-url">局域网：--</div>
                <div class="mono-line hidden" id="pair-ts-url">Tailscale：--</div>
                <button class="btn btn-primary btn-sm" id="btn-copy-uri">复制 pocketpet:// 配对链接</button>
                <div style="font-size:11px;color:var(--muted);line-height:1.45;">轮换密钥将立即吊销旧配对码并断开旧连接。</div>
              </div>
            </div>
          </section>

          <section class="card">
            <div class="card-header">
              <div>
                <h2 class="card-title">AI 工具一键接入</h2>
                <p class="card-subtitle">优先显示本机已安装工具，安全合并并自动 .bak 备份，零明文密钥</p>
              </div>
              <div style="display:flex;gap:6px;flex-wrap:wrap;">
                <button class="btn btn-amber btn-sm" id="btn-apply-detected">接入已装工具</button>
                <button class="btn btn-ghost btn-sm" id="btn-apply-all">全部写入</button>
              </div>
            </div>
            <div id="integrations-box"></div>
          </section>

          <section class="card">
            <div class="card-header">
              <div>
                <h2 class="card-title">AI 大模型连接（OpenAI 兼容）</h2>
                <p class="card-subtitle">可选增强：支持自动探测本机 Ollama / LM Studio 免 Key 启用</p>
              </div>
              <span class="tag" id="ai-status-tag">未配置</span>
            </div>
            <div style="display:flex;gap:6px;flex-wrap:wrap;margin-bottom:10px;">
              <button class="btn btn-ghost btn-sm" data-ai-preset="deepseek">DeepSeek</button>
              <button class="btn btn-ghost btn-sm" data-ai-preset="openai">OpenAI</button>
              <button class="btn btn-ghost btn-sm" data-ai-preset="qwen">通义千问</button>
              <button class="btn btn-ghost btn-sm" data-ai-preset="openrouter">OpenRouter</button>
              <button class="btn btn-ghost btn-sm" data-ai-preset="ollama">本地 Ollama</button>
              <button class="btn btn-ghost btn-sm" data-ai-preset="lmstudio">LM Studio</button>
              <button class="btn btn-amber btn-sm" id="btn-ai-discover">探测本机模型</button>
            </div>
            <div id="ai-discovered-box" class="chip-row hidden" style="margin-top:0;margin-bottom:10px;"></div>
            <div style="display:flex;flex-direction:column;gap:8px;">
              <input class="field" id="ai-base-url" placeholder="Base URL，如 https://api.deepseek.com/v1" />
              <input class="field" id="ai-model" placeholder="模型名称，如 deepseek-chat / gpt-4o-mini / qwen2.5:7b" />
              <input class="field" id="ai-api-key" type="password" placeholder="API Key（留空保持已有密钥；本机 Ollama/LM Studio 可不填）" />
            </div>
            <div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:10px;">
              <button class="btn btn-ghost btn-sm" id="btn-ai-test">测试连通</button>
              <button class="btn btn-primary btn-sm" id="btn-ai-save">保存并启用</button>
              <button class="btn btn-danger btn-sm hidden" id="btn-ai-clear-key">清除密钥</button>
            </div>
            <div id="ai-feedback" style="font-size:11.5px;color:var(--sub);margin-top:8px;min-height:16px;"></div>
          </section>

          <section class="card">
            <div class="card-header">
              <div>
                <h2 class="card-title">开机常驻与环境体检</h2>
                <p class="card-subtitle" id="service-meta">检测系统守护服务中…</p>
              </div>
              <div style="display:flex;gap:6px;">
                <button class="btn btn-primary btn-sm" id="btn-service-install">启用自启</button>
                <button class="btn btn-ghost btn-sm" id="btn-service-uninstall">移除自启</button>
              </div>
            </div>
            <div id="diagnostics-box"></div>
          </section>

          <section class="card">
            <div class="card-header">
              <div>
                <h2 class="card-title">实时脱敏运行日志</h2>
                <p class="card-subtitle">自动过滤 Bearer Token 与 API Key · 已持久化滚动归档</p>
              </div>
              <div style="display:flex;gap:6px;flex-wrap:wrap;">
                <button class="btn btn-primary btn-sm" id="btn-export-logs">导出排查包</button>
                <button class="btn btn-ghost btn-sm" id="btn-copy-logs-summary">复制摘要</button>
                <button class="btn btn-ghost btn-sm" id="btn-clear-logs">清空</button>
              </div>
            </div>
            <div class="log-toolbar">
              <button class="log-chip active" id="log-filter-all" type="button">全部</button>
              <button class="log-chip" id="log-filter-warn" type="button">告警与错误</button>
              <button class="log-chip" id="btn-toggle-debug-log" type="button">调试日志：关</button>
              <input class="log-search" id="log-search-input" type="search" placeholder="筛选分类或关键词…" />
            </div>
            <div class="log-list" id="logs-box"></div>
          </section>
        </div>
      </div>
    </main>
  </div>

  <div id="snippet-modal" class="modal-backdrop hidden">
    <div class="modal-card">
      <div class="card-header">
        <div>
          <h3 class="card-title" id="modal-title">配置片段预览</h3>
          <p class="card-subtitle" id="modal-path"></p>
        </div>
        <button class="btn btn-ghost btn-sm" id="modal-close">关闭</button>
      </div>
      <div class="code-box" id="modal-code"></div>
      <div style="display:flex;justify-content:flex-end;gap:8px;">
        <button class="btn btn-primary btn-sm" id="modal-copy">复制片段</button>
      </div>
    </div>
  </div>

  <div id="toast" class="toast" role="status" aria-live="polite"></div>

  <script>
    (function () {
      const STORAGE_KEY = 'pocket_pet_connector_token_v1';
      const state = {
        token: sessionStorage.getItem(STORAGE_KEY) || '',
        pairingUri: '',
        bridgeState: null,
        diagnostics: null,
        aiConfig: null,
        aiDiscovery: null,
        integrations: [],
        approvalRules: [],
        companionSummary: null,
        recapRange: 'today',
        logs: [],
        logLevel: 'info',
        logFilterLevel: '',
        logSearch: '',
        ws: null,
        reconnectTimer: null,
        criticalUnlocked: new Set(),
      };

      const $ = (id) => document.getElementById(id);
      let toastTimer = null;
      function showToast(msg) {
        const el = $('toast');
        el.textContent = msg;
        el.classList.add('show');
        clearTimeout(toastTimer);
        toastTimer = setTimeout(() => el.classList.remove('show'), 2600);
      }

      function esc(str) {
        return String(str ?? '')
          .replace(/&/g, '&amp;')
          .replace(/</g, '&lt;')
          .replace(/>/g, '&gt;')
          .replace(/"/g, '&quot;');
      }

      function parseTokenInput(raw) {
        const trimmed = (raw || '').trim();
        if (!trimmed) return '';
        if (trimmed.startsWith('pocketpet://pair')) {
          try {
            const parsed = new URL(trimmed);
            return (parsed.searchParams.get('token') || '').trim();
          } catch (_) {
            return '';
          }
        }
        if (trimmed.startsWith('{')) {
          try {
            const obj = JSON.parse(trimmed);
            return String(obj.token || obj.bearerToken || '').trim();
          } catch (_) {
            return '';
          }
        }
        return trimmed;
      }

      async function api(path, opts) {
        const headers = Object.assign(
          { Authorization: 'Bearer ' + state.token },
          opts && opts.body ? { 'Content-Type': 'application/json' } : {},
          (opts && opts.headers) || {}
        );
        const res = await fetch(path, Object.assign({}, opts || {}, { headers }));
        if (res.status === 401) {
          lockConsole('密钥已失效，请重新解锁');
          throw new Error('UNAUTHORIZED');
        }
        return res;
      }

      function setWsBadge(text, mode) {
        $('ws-label').textContent = text;
        const dot = $('ws-dot');
        dot.className = 'dot' + (mode ? ' ' + mode : '');
      }

      function lockConsole(reason) {
        if (state.ws) {
          try { state.ws.close(); } catch (_) {}
          state.ws = null;
        }
        clearTimeout(state.reconnectTimer);
        state.token = '';
        sessionStorage.removeItem(STORAGE_KEY);
        $('workspace').classList.add('hidden');
        $('btn-check-update').classList.add('hidden');
        $('btn-refresh').classList.add('hidden');
        $('btn-lock').classList.add('hidden');
        $('auth-gate').classList.remove('hidden');
        setWsBadge('未解锁', '');
        if (reason) $('auth-error').textContent = reason;
      }

      async function unlockWithToken(token) {
        const cleaned = parseTokenInput(token);
        if (!cleaned) {
          $('auth-error').textContent = '请输入有效的 Bearer Token 或配对链接';
          return;
        }
        $('auth-error').textContent = '';
        state.token = cleaned;
        try {
          const check = await api('/v1/state');
          if (!check.ok) throw new Error('鉴权失败 (' + check.status + ')');
          state.bridgeState = await check.json();
          sessionStorage.setItem(STORAGE_KEY, cleaned);
          $('auth-gate').classList.add('hidden');
          $('workspace').classList.remove('hidden');
          $('btn-check-update').classList.remove('hidden');
          $('btn-refresh').classList.remove('hidden');
          $('btn-lock').classList.remove('hidden');
          await refreshAll();
          connectWs();
        } catch (err) {
          state.token = '';
          $('auth-error').textContent = err && err.message ? err.message : '连接失败';
        }
      }

      async function tryLocalUnlock(silent) {
        try {
          const res = await fetch('/v1/local-session');
          if (!res.ok) {
            if (!silent) $('auth-error').textContent = '当前非本机回环访问，请手动粘贴配对链接或 Bearer Token。';
            return false;
          }
          const data = await res.json();
          if (data && data.token) {
            await unlockWithToken(data.token);
            return true;
          }
        } catch (_) {}
        return false;
      }

      function connectWs() {
        if (!state.token) return;
        clearTimeout(state.reconnectTimer);
        if (state.ws) {
          try { state.ws.close(); } catch (_) {}
        }
        const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
        const ws = new WebSocket(proto + '//' + location.host + '/ws');
        state.ws = ws;
        setWsBadge('连线中…', '');

        ws.addEventListener('open', () => {
          ws.send(JSON.stringify({ type: 'auth', token: state.token }));
        });
        ws.addEventListener('message', (ev) => {
          let msg;
          try { msg = JSON.parse(ev.data); } catch (_) { return; }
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
                ...(state.bridgeState.pendingDecisions || []).filter((d) => d.decisionId !== msg.decision.decisionId),
              ];
              renderBridgeState();
              showToast('收到新待拍板：' + msg.decision.title);
            }
          } else if (msg.type === 'decision.resolved') {
            if (state.bridgeState && !msg.deferredForMainScreen) {
              state.bridgeState.pendingDecisions = (state.bridgeState.pendingDecisions || []).filter(
                (d) => d.decisionId !== msg.record.decision.decisionId
              );
              state.bridgeState.recentResolutions = [
                msg.record,
                ...(state.bridgeState.recentResolutions || []).filter(
                  (r) => r.decision.decisionId !== msg.record.decision.decisionId
                ),
              ].slice(0, 30);
              renderBridgeState();
              void refreshCompanionAndRules();
            }
          } else if (msg.type === 'decision.expired') {
            if (state.bridgeState) {
              state.bridgeState.pendingDecisions = (state.bridgeState.pendingDecisions || []).filter(
                (d) => d.decisionId !== msg.decisionId
              );
              renderBridgeState();
            }
          } else if (msg.type === 'agent.status') {
            if (state.bridgeState) {
              state.bridgeState.agentBridge = msg.agentBridge;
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
            state.logs = [msg.entry, ...state.logs.filter((l) => l.id !== msg.entry.id || l.sessionId !== msg.entry.sessionId)].slice(0, 300);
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

      async function refreshCompanionAndRules() {
        try {
          const [rulesRes, compRes] = await Promise.all([
            api('/v1/approval-rules'),
            api('/v1/companion/summary'),
          ]);
          if (rulesRes.ok) {
            const data = await rulesRes.json();
            state.approvalRules = data.rules || [];
            renderApprovalRules();
          }
          if (compRes.ok) {
            state.companionSummary = await compRes.json();
            renderCompanionRecap();
          }
        } catch (_) {}
      }

      async function refreshAll() {
        const [stateRes, diagRes, pairRes, qrRes, intRes, logRes, aiRes, discoverRes, rulesRes, compRes] = await Promise.all([
          api('/v1/state'),
          api('/v1/diagnostics'),
          api('/v1/pairing'),
          api('/v1/pairing/qr.svg'),
          api('/v1/integrations'),
          api('/v1/logs?limit=120'),
          api('/v1/ai/config'),
          api('/v1/ai/discover').catch(() => ({ ok: false })),
          api('/v1/approval-rules').catch(() => ({ ok: false })),
          api('/v1/companion/summary').catch(() => ({ ok: false })),
        ]);
        if (stateRes.ok) state.bridgeState = await stateRes.json();
        if (diagRes.ok) state.diagnostics = await diagRes.json();
        if (pairRes.ok) {
          const pair = await pairRes.json();
          state.pairingUri = pair.pairingUri || '';
          $('pair-lan-url').textContent = '局域网：' + (pair.payload && pair.payload.lanUrl ? pair.payload.lanUrl : '--');
          if (pair.payload && pair.payload.tailscaleUrl) {
            $('pair-ts-url').textContent = 'Tailscale：' + pair.payload.tailscaleUrl;
            $('pair-ts-url').classList.remove('hidden');
          } else {
            $('pair-ts-url').classList.add('hidden');
          }
        }
        if (qrRes.ok) {
          $('qr-svg-box').innerHTML = await qrRes.text();
        }
        if (intRes.ok) {
          const data = await intRes.json();
          state.integrations = data.integrations || [];
        }
        if (logRes.ok) {
          const data = await logRes.json();
          state.logs = data.logs || [];
          if (data.logLevel) state.logLevel = data.logLevel;
        }
        if (aiRes.ok) {
          const data = await aiRes.json();
          state.aiConfig = data.aiConfig || null;
        }
        if (discoverRes && discoverRes.ok) {
          state.aiDiscovery = await discoverRes.json();
        }
        if (rulesRes && rulesRes.ok) {
          const data = await rulesRes.json();
          state.approvalRules = data.rules || [];
        }
        if (compRes && compRes.ok) {
          state.companionSummary = await compRes.json();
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

      function renderBridgeState() {
        const bs = state.bridgeState;
        if (!bs) return;
        $('header-bridge-id').textContent = bs.bridgeId || '--';
        $('kpi-agents').textContent = String((bs.activeAgents || []).length);
        $('kpi-pending').textContent = String((bs.pendingDecisions || []).length);
        $('kpi-coins').textContent = String((bs.agentBridge && bs.agentBridge.earnedCoinsThisSession) || 0) + ' 釉币';

        const agents = bs.activeAgents || [];
        $('active-agents-box').innerHTML = agents.length === 0
          ? ''
          : '<div style="display:flex;gap:8px;flex-wrap:wrap;">' + agents.map((a) =>
              '<span class="tag amber">' + esc(a.source) + (a.taskSummary ? ' · ' + esc(a.taskSummary) : '') + '</span>'
            ).join('') + '</div>';

        const pending = bs.pendingDecisions || [];
        if (pending.length === 0) {
          $('pending-decisions-box').innerHTML = '<div class="empty">当前没有待拍板任务，釉丸正安静陪着你工作。</div>';
        } else {
          $('pending-decisions-box').innerHTML = pending.map((d) => renderDecisionCard(d)).join('');
          bindDecisionHandlers();
        }

        const recent = bs.recentResolutions || [];
        $('history-box').innerHTML = recent.length === 0
          ? '<div class="empty">尚无历史归档记录</div>'
          : recent.slice(0, 12).map((item) => {
              const outcomeText = item.resolution.outcome === 'approved' ? '已批准'
                : item.resolution.outcome === 'denied' ? '已拒绝'
                : item.resolution.outcome === 'selected' ? '已选定'
                : '已延后';
              const fromMap = { mac: '桌面端', mobile_app: '手机主屏', rearscreen: '小米背屏', band: '小米手环' };
              const fromText = fromMap[item.resolution.resolvedFrom] || item.resolution.resolvedFrom;
              return '<div class="list-row"><div class="row-main"><div class="row-title">' +
                esc(item.decision.title) +
                ' <span class="tag' + (item.resolution.outcome === 'denied' ? ' crimson' : ' amber') + '">' + outcomeText + '</span></div>' +
                '<div class="row-desc">' + esc(item.decision.source) + ' · 来自 ' + esc(fromText) +
                (item.resolution.voiceNote ? ' · 附注：' + esc(item.resolution.voiceNote) : '') +
                '</div></div></div>';
            }).join('');

        renderVoiceState();
        renderPetMirror();
      }

      function formatDurationLabel(totalSeconds) {
        const sec = Math.max(0, Math.round(totalSeconds || 0));
        if (sec < 60) return sec + 's';
        const mins = Math.floor(sec / 60);
        if (mins < 60) return mins + 'm';
        const h = Math.floor(mins / 60);
        const m = mins % 60;
        return m > 0 ? (h + 'h' + m + 'm') : (h + 'h');
      }

      function renderApprovalRules() {
        const rules = state.approvalRules || [];
        $('rules-count-tag').textContent = rules.length + ' 条规则';
        const box = $('approval-rules-box');
        if (rules.length === 0) {
          box.innerHTML = '<div class="empty">暂无白名单规则；可添加常见低/中危测试或只读检查命令以减少打扰。</div>';
          return;
        }
        box.innerHTML = rules.map((r) => {
          const riskTag = r.maxRiskLevel === 'low' ? '仅低危' : '中危及以下';
          const scopeParts = [];
          if (r.source) scopeParts.push('来源 ' + esc(r.source));
          if (r.cwdPrefix) scopeParts.push('目录 ' + esc(r.cwdPrefix));
          scopeParts.push('已免打扰 ' + (r.hitCount || 0) + ' 次');
          return '<div class="list-row">' +
            '<div class="row-main">' +
              '<div class="row-title">' +
                '<code>' + esc(r.commandPrefix) + '</code>' +
                '<span class="tag amber">' + riskTag + '</span>' +
                (r.enabled ? '<span class="tag">启用中</span>' : '<span class="tag">已停用</span>') +
              '</div>' +
              '<div class="row-desc">' + scopeParts.join(' · ') + '</div>' +
            '</div>' +
            '<div style="display:flex;gap:6px;flex-shrink:0;">' +
              '<button class="btn btn-ghost btn-sm" data-rule-toggle="' + esc(r.id) + '">' + (r.enabled ? '停用' : '启用') + '</button>' +
              '<button class="btn btn-ghost btn-sm" data-rule-del="' + esc(r.id) + '">删除</button>' +
            '</div>' +
          '</div>';
        }).join('');

        box.querySelectorAll('[data-rule-toggle]').forEach((btn) => {
          btn.addEventListener('click', async () => {
            const id = btn.getAttribute('data-rule-toggle');
            const target = (state.approvalRules || []).find((r) => r.id === id);
            if (!target) return;
            const res = await api('/v1/approval-rules/' + encodeURIComponent(id), {
              method: 'PATCH',
              body: JSON.stringify({ enabled: !target.enabled }),
            });
            const data = await res.json().catch(() => ({}));
            if (res.ok) {
              state.approvalRules = data.rules || [];
              renderApprovalRules();
              showToast(target.enabled ? '已停用该白名单规则' : '已启用该白名单规则');
            }
          });
        });
        box.querySelectorAll('[data-rule-del]').forEach((btn) => {
          btn.addEventListener('click', async () => {
            const id = btn.getAttribute('data-rule-del');
            const res = await api('/v1/approval-rules/' + encodeURIComponent(id), { method: 'DELETE' });
            const data = await res.json().catch(() => ({}));
            if (res.ok) {
              state.approvalRules = data.rules || [];
              renderApprovalRules();
              showToast('已删除白名单规则');
            }
          });
        });
      }

      function renderCompanionRecap() {
        const comp = state.companionSummary;
        const isWeek = state.recapRange === 'week';
        $('btn-recap-today').className = 'btn btn-sm ' + (!isWeek ? 'btn-primary' : 'btn-ghost');
        $('btn-recap-week').className = 'btn btn-sm ' + (isWeek ? 'btn-primary' : 'btn-ghost');

        if (!comp) {
          $('companion-recap-box').innerHTML = '<div class="empty">正在统计伴工时长与工作流记录…</div>';
          return;
        }
        const period = isWeek ? comp.last7Days : comp.today;
        $('companion-recap-sub').textContent = isWeek
          ? '最近 7 天跨 Agent 伴工汇总'
          : '今日（' + esc(comp.todayDate) + '）实时伴工统计';

        const kpiHtml = '<div class="kpi-row" style="margin-bottom:12px;">' +
          '<div class="kpi"><div class="kpi-label">伴工时长</div><div class="kpi-value">' + formatDurationLabel(period.activeSeconds) + '</div></div>' +
          '<div class="kpi"><div class="kpi-label">完成会话</div><div class="kpi-value">' + esc(period.completedSessions) + '</div></div>' +
          '<div class="kpi"><div class="kpi-label">拍板 / 免打扰</div><div class="kpi-value">' + esc(period.manualDecisions) + ' / ' + esc(period.autoApprovedDecisions) + '</div></div>' +
          '<div class="kpi"><div class="kpi-label">伴工釉币</div><div class="kpi-value">' + esc(period.earnedCoins) + '</div></div>' +
        '</div>';

        const agentsHtml = Array.isArray(period.byAgent) && period.byAgent.length > 0
          ? '<div class="chip-row" style="margin-bottom:12px;">' + period.byAgent.map((a) =>
              '<span class="tag amber">' + esc(a.source) + ' · ' + formatDurationLabel(a.activeSeconds) + ' · ' + esc(a.completedSessions) + '轮</span>'
            ).join('') + '</div>'
          : '';

        const timeline = comp.recentTimeline || [];
        const timelineHtml = timeline.length === 0
          ? '<div class="empty">尚无伴工任务完成或拍板记录</div>'
          : timeline.slice(0, 8).map((item) => {
              const badgeText = item.kind === 'decision_auto_approved' ? '白名单放行'
                : item.kind === 'decision_resolved' ? '人工拍板'
                : item.kind === 'session_error' ? '异常中断'
                : '会话完成';
              const tagCls = item.kind === 'session_error' ? ' crimson' : (item.kind === 'decision_auto_approved' ? '' : ' amber');
              const metaParts = [esc(item.source), new Date(item.timestamp).toLocaleTimeString()];
              if (item.durationSeconds) metaParts.push('耗时 ' + formatDurationLabel(item.durationSeconds));
              if (item.earnedCoins) metaParts.push('+' + item.earnedCoins + ' 釉币');
              if (item.detail) metaParts.push(esc(item.detail));
              return '<div class="list-row"><div class="row-main">' +
                '<div class="row-title">' + esc(item.title) + ' <span class="tag' + tagCls + '">' + badgeText + '</span></div>' +
                '<div class="row-desc">' + metaParts.join(' · ') + '</div>' +
              '</div></div>';
            }).join('');

        $('companion-recap-box').innerHTML = kpiHtml + agentsHtml + timelineHtml;
      }

      function renderDiffHtml(diff) {
        return esc(diff).split('\\n').map((line) => {
          if (line.startsWith('+') && !line.startsWith('+++')) return '<span class="diff-line-add">' + line + '</span>';
          if (line.startsWith('-') && !line.startsWith('---')) return '<span class="diff-line-del">' + line + '</span>';
          return line;
        }).join('\\n');
      }

      function renderDecisionCard(d) {
        const riskMap = { low: '常规确认', medium: '中风险', high: '高危 · 长按 1s', critical: '极高危 · 二次确认' };
        const riskClass = (d.riskLevel === 'high' || d.riskLevel === 'critical') ? ' crimson' : ' amber';
        const remainingMin = Math.max(0, Math.ceil((d.expiresAt - Date.now()) / 60000));
        const unlocked = state.criticalUnlocked.has(d.decisionId);
        let controls = '';

        if (d.kind === 'choice' && Array.isArray(d.options) && d.options.length > 0) {
          controls = d.options.map((opt) =>
            '<button class="btn ' + (opt.recommended ? 'btn-primary' : 'btn-ghost') + ' btn-sm" data-act="select" data-id="' + esc(d.decisionId) + '" data-opt="' + esc(opt.id) + '">' +
            esc(opt.label) + (opt.recommended ? '（推荐）' : '') + '</button>'
          ).join('');
        } else if (d.riskLevel === 'high') {
          controls = '<button class="btn hold-btn btn-sm" data-hold-id="' + esc(d.decisionId) + '"><span class="hold-fill"></span><span class="hold-label">长按 1s 批准高危</span></button>';
        } else if (d.riskLevel === 'critical') {
          controls = unlocked
            ? '<button class="btn btn-danger btn-sm" data-act="approve" data-id="' + esc(d.decisionId) + '">我已审阅 Diff，确认执行</button>'
            : '<button class="btn btn-ghost btn-sm" data-act="unlock-critical" data-id="' + esc(d.decisionId) + '">第一步：审阅并解锁极高危批准</button>';
        } else {
          controls = '<button class="btn btn-primary btn-sm" data-act="approve" data-id="' + esc(d.decisionId) + '">确认执行</button>';
        }

        return '<div class="decision-item">' +
          '<div class="decision-meta">' +
            '<span class="tag">' + esc(d.source) + '</span>' +
            '<div style="display:flex;gap:6px;align-items:center;">' +
              '<span style="font-size:11px;color:var(--muted);">剩余 ' + remainingMin + ' 分钟</span>' +
              '<span class="tag' + riskClass + '">' + (riskMap[d.riskLevel] || d.riskLevel) + '</span>' +
            '</div>' +
          '</div>' +
          '<h3 class="decision-title">' + esc(d.title) + '</h3>' +
          '<p class="decision-summary">' + esc(d.summary) + '</p>' +
          (d.commandPreview ? '<div class="code-box">$ ' + esc(d.commandPreview) + '</div>' : '') +
          (d.diffPreview ? '<div class="code-box">' + renderDiffHtml(d.diffPreview) + '</div>' : '') +
          '<input class="field" style="padding:8px 11px;font-size:12px;" data-note-id="' + esc(d.decisionId) + '" placeholder="附注一句给 Agent（可选）" />' +
          '<div class="actions-row">' +
            controls +
            '<button class="btn btn-ghost btn-sm" data-act="deny" data-id="' + esc(d.decisionId) + '">拒绝</button>' +
            '<button class="btn btn-ghost btn-sm" data-act="dismiss" data-id="' + esc(d.decisionId) + '">忽略撤单</button>' +
          '</div>' +
        '</div>';
      }

      async function resolveDecision(decisionId, outcome, selectedOptionId) {
        const noteEl = document.querySelector('[data-note-id="' + CSS.escape(decisionId) + '"]');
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
          const err = await res.json().catch(() => ({}));
          showToast(err.message || '拍板失败');
        }
      }

      function bindDecisionHandlers() {
        document.querySelectorAll('[data-act]').forEach((btn) => {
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
            else if (act === 'select') await resolveDecision(id, 'selected', btn.getAttribute('data-opt') || undefined);
            else if (act === 'dismiss') {
              const res = await api('/v1/decisions/' + encodeURIComponent(id), { method: 'DELETE' });
              if (res.ok) showToast('已静默忽略该待办');
            }
          });
        });

        // 高危审批 1000ms 长按蓄力交互（严禁单击直接批准）
        document.querySelectorAll('[data-hold-id]').forEach((btn) => {
          const id = btn.getAttribute('data-hold-id');
          const fill = btn.querySelector('.hold-fill');
          let raf = null;
          let start = 0;
          const reset = () => {
            if (raf) cancelAnimationFrame(raf);
            raf = null;
            start = 0;
            if (fill) fill.style.width = '0%';
          };
          const tick = (ts) => {
            if (!start) start = ts;
            const pct = Math.min(1, (ts - start) / 1000);
            if (fill) fill.style.width = (pct * 100).toFixed(1) + '%';
            if (pct >= 1) {
              reset();
              if (id) void resolveDecision(id, 'approved');
              return;
            }
            raf = requestAnimationFrame(tick);
          };
          btn.addEventListener('pointerdown', (e) => { e.preventDefault(); reset(); raf = requestAnimationFrame(tick); });
          btn.addEventListener('pointerup', reset);
          btn.addEventListener('pointerleave', reset);
          btn.addEventListener('pointercancel', reset);
        });
      }

      function renderVoiceState() {
        const bs = state.bridgeState;
        if (!bs) return;
        const vc = bs.voiceConfig || {};
        $('btn-stt-cloud').className = 'btn btn-sm ' + (vc.sttProvider !== 'mlx_whisper' ? 'btn-primary' : 'btn-ghost');
        $('btn-stt-mlx').className = 'btn btn-sm ' + (vc.sttProvider === 'mlx_whisper' ? 'btn-primary' : 'btn-ghost');
        $('btn-toggle-silent').textContent = '静音仅字幕：' + (vc.silentSubtitleOnly !== false ? '开' : '关');
        const v = bs.voice || {};
        if (v.transcript || v.replyText) {
          $('voice-subtitle-box').textContent =
            (v.transcript ? '你说：「' + v.transcript + '」\\n' : '') +
            (v.replyText ? '釉丸：' + v.replyText : '');
        }
      }

      function renderPetMirror() {
        const rec = state.bridgeState && state.bridgeState.petSnapshot;
        if (!rec || !rec.snapshot) {
          $('pet-sync-meta').textContent = '尚未收到手机端或桌面版快照同步（连线后自动同步）';
          $('pet-expression-tag').textContent = '等待同步';
          $('pet-mirror-box').innerHTML = '<div class="empty">打开手机主屏 App 或 Pocket Pet 桌面版并连上本连接器，即可在此实时查看釉丸状态。</div>';
          return;
        }
        const snap = rec.snapshot;
        const moodMap = {
          idle: '安静待机', happy: '心情愉悦', hungry: '有点饿了', sleepy: '困倦小憩',
          sick: '虚弱需照料', working: '专注伴工', waiting_decision: '等你拍板', listening: '倾听中', speaking: '轻声回应'
        };
        const srcMap = {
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
        const devHint = rec.deviceId ? ' (' + String(rec.deviceId).slice(-6) + ')' : '';
        $('pet-sync-meta').textContent = '来源 ' + srcText + devHint + ' · rev.' + rec.revision + ' · ' + new Date(rec.updatedAt).toLocaleTimeString();
        $('pet-expression-tag').textContent = moodMap[snap.expression] || snap.expression;
        const stats = [
          ['饱食', snap.stats.hunger],
          ['清洁', snap.stats.hygiene],
          ['心情', snap.stats.mood],
          ['健康', snap.stats.health],
        ];
        $('pet-mirror-box').innerHTML =
          '<div style="display:flex;justify-content:space-between;align-items:baseline;gap:10px;flex-wrap:wrap;">' +
            '<div style="font-size:16px;font-weight:600;">' + esc(snap.pet.name) + ' <span class="tag">LV.' + esc(snap.pet.level) + '</span></div>' +
            '<div style="font-size:12px;color:var(--sub);">釉币 ' + esc(snap.pet.coins) + ' · 窑晶 ' + esc(snap.pet.kilnShards || 0) + ' · 邮戳 ' + esc(snap.pet.travelStamps || 0) + '</div>' +
          '</div>' +
          '<div class="stat-bars">' + stats.map(([label, val]) =>
            '<div><div class="stat-label"><span>' + label + '</span><span>' + val + '</span></div>' +
            '<div class="bar-track"><div class="bar-fill' + (val < 40 ? ' warn' : '') + '" style="width:' + Math.max(0, Math.min(100, val)) + '%"></div></div></div>'
          ).join('') + '</div>';
      }

      function renderDiagnostics() {
        const d = state.diagnostics;
        if (!d) return;
        $('kpi-clients').textContent = String(d.connectedClients || 0);
        const platMap = { darwin: 'macOS', win32: 'Windows', linux: 'Linux' };
        $('platform-pill').textContent = (platMap[d.platform] || d.platform || 'Desktop') + ' · 运行 ' + Math.floor((d.uptimeSec || 0) / 60) + 'm';
        $('mic-backend-tag').textContent = d.canCaptureMacMic ? ('采音：' + d.recorderBackend) : '采音未安装';

        const svc = d.serviceStatus;
        if (svc) {
          $('service-meta').textContent =
            svc.manager + ' · ' + (svc.installed ? (svc.running ? '已安装并运行中' : '已安装（下次登录自启）') : '尚未配置开机自启');
        }
        const rows = [
          ['桌面采音后端', d.canCaptureMacMic ? d.recorderBackend : ('未检测到（' + (d.micInstallHint || '请安装 sox 或 ffmpeg') + '）')],
          ['STT 引擎', d.sttProvider + ' · 云端 Key ' + (d.cloudSttConfigured ? '已配置' : '未配置') + ' · mlx-whisper ' + (d.mlxWhisperAvailable ? '可用' : '未安装')],
          ['LLM 意图分流', d.llmConfigured ? 'OpenAI 兼容模型已启用' : '未配置 API Key（使用离线安全规则兜底）'],
          ['开机守护配置', svc ? svc.configPath : '--'],
        ];
        $('diagnostics-box').innerHTML = rows.map(([k, v]) =>
          '<div class="list-row"><div class="row-main"><div class="row-title">' + esc(k) + '</div><div class="row-desc">' + esc(v) + '</div></div></div>'
        ).join('');
      }

      function renderQuickstartBanner() {
        const list = state.integrations || [];
        const pendingInstalled = list.filter((i) => i.autoConfigurable && i.installed && !i.configured);
        const localAi = (state.aiDiscovery && Array.isArray(state.aiDiscovery.providers))
          ? state.aiDiscovery.providers.find((p) => p.source === 'local_service' && Array.isArray(p.models) && p.models.length > 0)
          : null;
        const canAutoAi = Boolean(localAi && !(state.aiConfig && state.aiConfig.llmReady));
        const banner = $('quickstart-banner');
        if (pendingInstalled.length === 0 && !canAutoAi) {
          banner.classList.add('hidden');
          return;
        }
        const parts = [];
        if (pendingInstalled.length > 0) {
          parts.push('检测到 ' + pendingInstalled.length + ' 个已安装待接入工具（' + pendingInstalled.map((i) => i.name).join(' / ') + '）');
        }
        if (canAutoAi) {
          parts.push('发现本机免 Key 模型 ' + localAi.label + ' (' + localAi.recommendedModel + ')');
        }
        $('quickstart-summary').textContent = parts.join('；') + '。点一下即可自动配置就绪。';
        banner.classList.remove('hidden');
      }

      function renderIntegrationRow(item) {
        const badgeClass = item.configured ? ' amber' : '';
        const badgeText = item.configured ? '已接入' : (item.installed ? '本机已安装' : '未检测到');
        return '<div class="list-row">' +
          '<div class="row-main">' +
            '<div class="row-title">' + esc(item.name) +
              ' <span class="tag' + badgeClass + '">' + badgeText + '</span></div>' +
            '<div class="row-desc">' + esc(item.description) + '</div>' +
          '</div>' +
          '<div style="display:flex;gap:6px;flex-shrink:0;">' +
            '<button class="btn btn-ghost btn-sm" data-preview-int="' + esc(item.id) + '">片段</button>' +
            (item.autoConfigurable
              ? '<button class="btn ' + (item.configured ? 'btn-ghost' : 'btn-primary') + ' btn-sm" data-apply-int="' + esc(item.id) + '">' + (item.configured ? '重合并' : '一键接入') + '</button>'
              : '') +
          '</div>' +
        '</div>';
      }

      function renderIntegrations() {
        const list = state.integrations || [];
        const primary = list.filter((i) => i.installed || i.configured);
        const others = list.filter((i) => !i.installed && !i.configured);
        let html = '';
        if (primary.length > 0) {
          html += primary.map(renderIntegrationRow).join('');
        } else {
          html += '<div class="empty" style="padding:14px 12px;">暂未检测到本机已安装的 AI 编程工具，可展开下方列表按需提前写入。</div>';
        }
        if (others.length > 0) {
          html += '<details class="more-tools"><summary>查看其他 ' + others.length + ' 个兼容工具</summary><div style="margin-top:6px;">' +
            others.map(renderIntegrationRow).join('') + '</div></details>';
        }
        $('integrations-box').innerHTML = html;

        const detectedPending = list.filter((i) => i.autoConfigurable && i.installed).length;
        const detectedBtn = $('btn-apply-detected');
        if (detectedBtn) {
          detectedBtn.textContent = detectedPending > 0 ? ('接入已装工具 (' + detectedPending + ')') : '接入已装工具';
          detectedBtn.disabled = detectedPending === 0;
        }

        document.querySelectorAll('[data-preview-int]').forEach((btn) => {
          btn.addEventListener('click', () => {
            const id = btn.getAttribute('data-preview-int');
            const found = state.integrations.find((i) => i.id === id);
            if (!found) return;
            $('modal-title').textContent = found.name + ' · 配置片段（零明文密钥）';
            $('modal-path').textContent = found.configPath;
            $('modal-code').textContent = found.snippetPreview;
            $('snippet-modal').classList.remove('hidden');
          });
        });
        document.querySelectorAll('[data-apply-int]').forEach((btn) => {
          btn.addEventListener('click', async () => {
            const target = btn.getAttribute('data-apply-int');
            if (!target) return;
            btn.disabled = true;
            try {
              const res = await api('/v1/integrations/apply', {
                method: 'POST',
                body: JSON.stringify({ target }),
              });
              const data = await res.json();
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

      function renderDiscoveredAi() {
        const box = $('ai-discovered-box');
        const providers = (state.aiDiscovery && Array.isArray(state.aiDiscovery.providers)) ? state.aiDiscovery.providers : [];
        const localItems = providers.filter((p) => p.source === 'local_service');
        if (localItems.length === 0) {
          box.classList.add('hidden');
          box.innerHTML = '';
          return;
        }
        const chips = [];
        localItems.forEach((p) => {
          const models = (p.models && p.models.length > 0 ? p.models.slice(0, 4) : [p.recommendedModel]);
          models.forEach((m) => {
            chips.push(
              '<button class="btn btn-ghost btn-sm" data-discovered-url="' + esc(p.baseUrl) + '" data-discovered-model="' + esc(m) + '">' +
                esc(p.label) + ' · ' + esc(m) + '（免 Key）</button>'
            );
          });
        });
        box.innerHTML = chips.join('');
        box.classList.remove('hidden');
        box.querySelectorAll('[data-discovered-url]').forEach((btn) => {
          btn.addEventListener('click', () => {
            $('ai-base-url').value = btn.getAttribute('data-discovered-url') || '';
            $('ai-model').value = btn.getAttribute('data-discovered-model') || '';
            $('ai-api-key').value = '';
            $('ai-feedback').textContent = '已选中本机免 Key 模型，点击「保存并启用」即可生效。';
          });
        });
      }

      function renderAiConfig() {
        const ai = state.aiConfig;
        if (!ai) return;
        if (!$('ai-base-url').value) $('ai-base-url').value = ai.baseUrl || '';
        if (!$('ai-model').value) $('ai-model').value = ai.model || '';
        const tag = $('ai-status-tag');
        tag.textContent = ai.llmReady ? ('已启用 · ' + (ai.model || '')) : '离线规则';
        tag.className = 'tag' + (ai.llmReady ? ' amber' : '');
        $('ai-api-key').placeholder = ai.apiKeyConfigured
          ? ('已配置密钥 ' + (ai.apiKeyMasked || '***') + '（留空保持不变）')
          : 'API Key（本机 Ollama 可留空）';
        $('btn-ai-clear-key').classList.toggle('hidden', !ai.apiKeyConfigured);
      }

      function renderLogs() {
        const isDebug = state.logLevel === 'debug';
        const debugBtn = $('btn-toggle-debug-log');
        if (debugBtn) {
          debugBtn.textContent = '调试日志：' + (isDebug ? '开' : '关');
          debugBtn.classList.toggle('active', isDebug);
        }
        const filterAll = $('log-filter-all');
        const filterWarn = $('log-filter-warn');
        if (filterAll) filterAll.classList.toggle('active', state.logFilterLevel !== 'warn');
        if (filterWarn) filterWarn.classList.toggle('active', state.logFilterLevel === 'warn');

        const query = (state.logSearch || '').trim().toLowerCase();
        const list = (state.logs || []).filter((item) => {
          if (state.logFilterLevel === 'warn' && item.level !== 'warn' && item.level !== 'error') {
            return false;
          }
          if (query) {
            const hay = (item.category + ' ' + item.message + ' ' + (item.fields ? JSON.stringify(item.fields) : '')).toLowerCase();
            if (!hay.includes(query)) return false;
          }
          return true;
        });

        if (list.length === 0) {
          $('logs-box').innerHTML = '<div style="color:var(--muted);">暂无匹配的运行日志</div>';
          return;
        }
        $('logs-box').innerHTML = list.map((item) => {
          const t = new Date(item.timestamp).toLocaleTimeString();
          const fieldsHtml = item.fields
            ? ' <span class="log-fields">' + esc(JSON.stringify(item.fields)) + '</span>'
            : '';
          return '<div class="log-line">' +
            '<span class="log-time">' + esc(t) + '</span>' +
            '<span class="log-cat ' + esc(item.level) + '">[' + esc(item.category) + ']</span>' +
            '<span>' + esc(item.message) + fieldsHtml + '</span>' +
          '</div>';
        }).join('');
      }

      // 绑定静态按钮事件
      $('btn-local-unlock').addEventListener('click', () => void tryLocalUnlock(false));
      $('btn-manual-unlock').addEventListener('click', () => void unlockWithToken($('token-input').value));
      $('token-input').addEventListener('keydown', (e) => { if (e.key === 'Enter') void unlockWithToken($('token-input').value); });
      $('btn-refresh').addEventListener('click', () => void refreshAll().then(() => showToast('状态已刷新')));
      $('btn-lock').addEventListener('click', () => lockConsole('已锁定当前控制台会话'));

      $('btn-copy-uri').addEventListener('click', async () => {
        if (!state.pairingUri) return;
        try {
          await navigator.clipboard.writeText(state.pairingUri);
          showToast('已复制 pocketpet:// 配对链接');
        } catch (_) {
          prompt('请手动复制配对链接：', state.pairingUri);
        }
      });

      $('btn-rotate-token').addEventListener('click', async () => {
        if (!confirm('确认轮换 Bearer Token？旧设备连接将立即断开，需重新扫码配对。')) return;
        const res = await api('/v1/pairing/rotate', { method: 'POST', body: '{}' });
        if (!res.ok) { showToast('轮换失败'); return; }
        const data = await res.json();
        const nextToken = data.payload && data.payload.token;
        if (nextToken) {
          state.token = nextToken;
          sessionStorage.setItem(STORAGE_KEY, nextToken);
          await refreshAll();
          connectWs();
          showToast('密钥已轮换并自动重连');
        }
      });

      $('btn-quickstart').addEventListener('click', async () => {
        const btn = $('btn-quickstart');
        btn.disabled = true;
        btn.textContent = '正在配置…';
        try {
          const installService = Boolean($('quickstart-service-checkbox') && $('quickstart-service-checkbox').checked);
          const res = await api('/v1/quickstart', {
            method: 'POST',
            body: JSON.stringify({
              applyDetectedIntegrations: true,
              installService,
              autoSelectLocalAi: true,
            }),
          });
          const data = await res.json().catch(() => ({}));
          if (res.ok) {
            await refreshAll();
            const firstStep = Array.isArray(data.steps) && data.steps.length > 0 ? data.steps[0] : '一键开箱配置已完成';
            showToast(firstStep);
          } else {
            showToast(data.message || '一键配置失败');
          }
        } finally {
          btn.disabled = false;
          btn.textContent = '一键全部就绪';
        }
      });

      $('btn-apply-detected').addEventListener('click', async () => {
        const res = await api('/v1/integrations/apply', {
          method: 'POST',
          body: JSON.stringify({ target: 'detected' }),
        });
        const data = await res.json().catch(() => ({}));
        if (res.ok) {
          state.integrations = data.integrations || state.integrations;
          renderIntegrations();
          renderQuickstartBanner();
          const count = Array.isArray(data.applied) ? data.applied.length : 0;
          showToast(count > 0 ? ('已接入本机 ' + count + ' 个已装 AI 工具') : '本机暂无待接入的已装 AI 工具');
        } else {
          showToast(data.message || '写入配置失败');
        }
      });

      $('btn-apply-all').addEventListener('click', async () => {
        const res = await api('/v1/integrations/apply', {
          method: 'POST',
          body: JSON.stringify({ target: 'all' }),
        });
        const data = await res.json().catch(() => ({}));
        if (res.ok) {
          state.integrations = data.integrations || state.integrations;
          renderIntegrations();
          renderQuickstartBanner();
          const count = Array.isArray(data.applied) ? data.applied.length : 0;
          showToast(count > 0 ? ('已完成 ' + count + ' 个 AI 工具配置合并') : '已完成全部 AI 工具配置合并');
        } else {
          showToast(data.message || '批量写入配置失败');
        }
      });

      const AI_PRESETS = {
        deepseek: { baseUrl: 'https://api.deepseek.com/v1', model: 'deepseek-chat' },
        openai: { baseUrl: 'https://api.openai.com/v1', model: 'gpt-4o-mini' },
        qwen: { baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1', model: 'qwen-plus' },
        openrouter: { baseUrl: 'https://openrouter.ai/api/v1', model: 'openai/gpt-4o-mini' },
        ollama: { baseUrl: 'http://127.0.0.1:11434/v1', model: 'qwen2.5:7b' },
        lmstudio: { baseUrl: 'http://127.0.0.1:1234/v1', model: 'local-model' },
      };
      document.querySelectorAll('[data-ai-preset]').forEach((btn) => {
        btn.addEventListener('click', () => {
          const preset = AI_PRESETS[btn.getAttribute('data-ai-preset')];
          if (!preset) return;
          $('ai-base-url').value = preset.baseUrl;
          $('ai-model').value = preset.model;
          $('ai-feedback').textContent = '已填入预设，填写密钥（本地模型可免填）后点击「保存并启用」。';
        });
      });
      $('btn-ai-discover').addEventListener('click', async () => {
        const btn = $('btn-ai-discover');
        btn.disabled = true;
        $('ai-feedback').textContent = '正在探测本机 Ollama / LM Studio…';
        try {
          const res = await api('/v1/ai/discover');
          const data = await res.json().catch(() => ({}));
          if (res.ok) {
            state.aiDiscovery = data;
            renderDiscoveredAi();
            renderQuickstartBanner();
            const rec = data.recommended;
            if (rec && rec.source === 'local_service') {
              $('ai-base-url').value = rec.baseUrl;
              $('ai-model').value = rec.recommendedModel;
              $('ai-feedback').textContent = rec.hint || ('已发现 ' + rec.label);
              showToast('已发现本机免 Key 模型：' + rec.recommendedModel);
            } else {
              $('ai-feedback').textContent = '未检测到运行中的本机 Ollama / LM Studio，可选择上方云端服务商填入 API Key。';
            }
          }
        } finally {
          btn.disabled = false;
        }
      });
      $('btn-ai-test').addEventListener('click', async () => {
        const btn = $('btn-ai-test');
        btn.disabled = true;
        $('ai-feedback').textContent = '正在测试 AI 模型连通性…';
        try {
          const payload = {
            baseUrl: $('ai-base-url').value.trim(),
            model: $('ai-model').value.trim(),
          };
          const key = $('ai-api-key').value.trim();
          if (key) payload.apiKey = key;
          const res = await api('/v1/ai/test', { method: 'POST', body: JSON.stringify(payload) });
          const data = await res.json().catch(() => ({}));
          $('ai-feedback').textContent = data.message || (data.ok ? '已连通' : '测试失败');
          showToast(data.ok ? 'AI 模型连通正常' : (data.message || 'AI 连通失败'));
        } finally {
          btn.disabled = false;
        }
      });
      $('btn-ai-save').addEventListener('click', async () => {
        const payload = {
          baseUrl: $('ai-base-url').value.trim(),
          model: $('ai-model').value.trim(),
        };
        const key = $('ai-api-key').value.trim();
        if (key) payload.apiKey = key;
        const res = await api('/v1/ai/config', { method: 'PATCH', body: JSON.stringify(payload) });
        const data = await res.json().catch(() => ({}));
        if (res.ok && data.aiConfig) {
          state.aiConfig = data.aiConfig;
          $('ai-api-key').value = '';
          renderAiConfig();
          $('ai-feedback').textContent = '已保存并热生效（' + data.aiConfig.model + '）。';
          showToast('AI 大模型配置已保存');
          void refreshAll();
        } else {
          $('ai-feedback').textContent = data.message || '保存失败';
        }
      });
      $('btn-ai-clear-key').addEventListener('click', async () => {
        const res = await api('/v1/ai/config', {
          method: 'PATCH',
          body: JSON.stringify({ clearApiKey: true }),
        });
        const data = await res.json().catch(() => ({}));
        if (res.ok && data.aiConfig) {
          state.aiConfig = data.aiConfig;
          $('ai-api-key').value = '';
          renderAiConfig();
          $('ai-feedback').textContent = '已清除 API Key。';
          showToast('已清除 API Key');
        }
      });

      $('btn-service-install').addEventListener('click', async () => {
        const res = await api('/v1/service/install', { method: 'POST', body: '{}' });
        const data = await res.json().catch(() => ({}));
        await refreshAll();
        showToast(data.ok ? '已启用开机常驻服务' : (data.message || '安装完成，请检查守护状态'));
      });

      $('btn-service-uninstall').addEventListener('click', async () => {
        const res = await api('/v1/service/uninstall', { method: 'POST', body: '{}' });
        const data = await res.json().catch(() => ({}));
        await refreshAll();
        showToast(data.message || '已移除开机自启配置');
      });

      $('btn-stt-cloud').addEventListener('click', async () => {
        await api('/v1/voice/config', { method: 'PATCH', body: JSON.stringify({ sttProvider: 'cloud' }) });
        showToast('已切换为云端 Whisper');
      });
      $('btn-stt-mlx').addEventListener('click', async () => {
        await api('/v1/voice/config', { method: 'PATCH', body: JSON.stringify({ sttProvider: 'mlx_whisper' }) });
        showToast('已切换为本地 mlx-whisper');
      });
      $('btn-toggle-silent').addEventListener('click', async () => {
        const current = !(state.bridgeState && state.bridgeState.voiceConfig && state.bridgeState.voiceConfig.silentSubtitleOnly === false);
        await api('/v1/voice/config', { method: 'PATCH', body: JSON.stringify({ silentSubtitleOnly: !current }) });
        showToast(!current ? '已开启办公静音仅字幕' : '已关闭静音仅字幕');
      });
      $('btn-capture-mic').addEventListener('click', async () => {
        const btn = $('btn-capture-mic');
        btn.disabled = true;
        btn.textContent = '正在收音 4s…';
        try {
          const res = await api('/v1/voice/capture-mac', { method: 'POST', body: JSON.stringify({ durationSec: 4 }) });
          const data = await res.json().catch(() => ({}));
          showToast(res.ok ? ('识别完成：' + (data.transcript || '')) : (data.message || '采音失败'));
        } finally {
          btn.disabled = false;
          btn.textContent = '桌面麦收音 4s';
        }
      });
      $('btn-send-voice').addEventListener('click', async () => {
        const input = $('voice-text-input');
        const text = input.value.trim();
        if (!text) return;
        input.value = '';
        const res = await api('/v1/voice/utterance', {
          method: 'POST',
          body: JSON.stringify({ text, route: 'mac_mic' }),
        });
        const data = await res.json().catch(() => ({}));
        showToast(res.ok ? ((data.intent && data.intent.replyText) || '已处理口令') : (data.message || '处理失败'));
      });
      $('voice-text-input').addEventListener('keydown', (e) => { if (e.key === 'Enter') $('btn-send-voice').click(); });

      async function injectSample(kind) {
        const presets = {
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
            diffPreview: '--- a/apps/mac-bridge/src/server.ts\\n+++ b/apps/mac-bridge/src/server.ts\\n@@ -84,1 +84,1 @@\\n-GET, POST, PATCH, OPTIONS\\n+GET, POST, PUT, PATCH, DELETE, OPTIONS',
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
        const res = await api('/v1/decisions', { method: 'POST', body: JSON.stringify(presets[kind]) });
        const data = await res.json().catch(() => ({}));
        if (res.ok) {
          if (data.autoApproved) {
            showToast('命中低/中危白名单规则，已自动放行');
            void refreshCompanionAndRules();
          } else {
            showToast('已推送模拟待拍板任务');
          }
        }
      }
      $('btn-sim-low').addEventListener('click', () => void injectSample('low'));
      $('btn-sim-high').addEventListener('click', () => void injectSample('high'));
      $('btn-sim-choice').addEventListener('click', () => void injectSample('choice'));

      $('btn-recap-today').addEventListener('click', () => { state.recapRange = 'today'; renderCompanionRecap(); });
      $('btn-recap-week').addEventListener('click', () => { state.recapRange = 'week'; renderCompanionRecap(); });
      $('btn-add-rule').addEventListener('click', async () => {
        const fb = $('rule-feedback');
        fb.classList.add('hidden');
        const commandPrefix = $('rule-command-input').value.trim();
        const source = $('rule-source-input').value.trim();
        const cwdPrefix = $('rule-cwd-input').value.trim();
        const maxRiskLevel = $('rule-risk-select').value;
        const res = await api('/v1/approval-rules', {
          method: 'POST',
          body: JSON.stringify({
            commandPrefix,
            maxRiskLevel,
            ...(source ? { source } : {}),
            ...(cwdPrefix ? { cwdPrefix } : {}),
          }),
        });
        const data = await res.json().catch(() => ({}));
        if (!res.ok) {
          fb.textContent = data.message || '规则创建失败';
          fb.classList.remove('hidden');
          return;
        }
        $('rule-command-input').value = '';
        state.approvalRules = data.rules || [];
        renderApprovalRules();
        showToast('已添加低/中危白名单规则');
      });

      $('log-filter-all').addEventListener('click', () => {
        state.logFilterLevel = '';
        renderLogs();
      });

      $('log-filter-warn').addEventListener('click', () => {
        state.logFilterLevel = 'warn';
        renderLogs();
      });

      $('log-search-input').addEventListener('input', (e) => {
        state.logSearch = (e.target && e.target.value) || '';
        renderLogs();
      });

      $('btn-toggle-debug-log').addEventListener('click', async () => {
        const nextLevel = state.logLevel === 'debug' ? 'info' : 'debug';
        const res = await api('/v1/logs/level', {
          method: 'PATCH',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ level: nextLevel }),
        });
        if (res.ok) {
          const data = await res.json();
          state.logLevel = data.logLevel || nextLevel;
          const logRes = await api('/v1/logs?limit=120');
          if (logRes.ok) {
            const logData = await logRes.json();
            state.logs = logData.logs || state.logs;
          }
          renderLogs();
          showToast(state.logLevel === 'debug' ? '已开启详细调试日志' : '已切回标准运行日志');
        }
      });

      $('btn-export-logs').addEventListener('click', async () => {
        try {
          const res = await api('/v1/logs/export');
          if (!res.ok) { showToast('导出排查包失败'); return; }
          const jsonText = await res.text();
          const blob = new Blob([jsonText], { type: 'application/json;charset=utf-8' });
          const url = URL.createObjectURL(blob);
          const a = document.createElement('a');
          const stamp = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
          a.href = url;
          a.download = 'pocket-pet-bridge-diagnostics-' + stamp + '.json';
          document.body.appendChild(a);
          a.click();
          a.remove();
          URL.revokeObjectURL(url);
          showToast('已下载脱敏排查包');
        } catch (_) {
          showToast('导出排查包失败');
        }
      });

      $('btn-copy-logs-summary').addEventListener('click', async () => {
        try {
          const res = await api('/v1/logs/export?format=text');
          if (!res.ok) { showToast('获取诊断摘要失败'); return; }
          const text = await res.text();
          await navigator.clipboard.writeText(text);
          showToast('已复制脱敏诊断摘要到剪贴板');
        } catch (_) {
          showToast('复制诊断摘要失败');
        }
      });

      $('btn-clear-logs').addEventListener('click', async () => {
        const res = await api('/v1/logs', { method: 'DELETE' });
        if (res.ok) { state.logs = []; renderLogs(); showToast('已清空日志缓冲'); }
      });

      $('btn-check-update').addEventListener('click', async () => {
        const btn = $('btn-check-update');
        btn.disabled = true;
        btn.textContent = '检查中…';
        try {
          const res = await api('/v1/update-check');
          const data = await res.json().catch(() => ({}));
          if (data.releaseUrl) {
            $('github-release-link').setAttribute('href', data.releaseUrl);
          }
          if (data.hasUpdate && data.latestVersion) {
            $('github-release-link').textContent = '发现新版本 v' + data.latestVersion + ' · GitHub';
            showToast('发现新版本 v' + data.latestVersion + '，点击右上角 GitHub 前往下载');
          } else {
            showToast(data.message || '当前已是最新版本');
          }
        } catch (_) {
          showToast('检查更新失败，请直接访问 GitHub Releases');
        } finally {
          btn.disabled = false;
          btn.textContent = '检查更新';
        }
      });

      $('modal-close').addEventListener('click', () => $('snippet-modal').classList.add('hidden'));
      $('snippet-modal').addEventListener('click', (e) => {
        if (e.target === $('snippet-modal')) $('snippet-modal').classList.add('hidden');
      });
      $('modal-copy').addEventListener('click', async () => {
        try {
          await navigator.clipboard.writeText($('modal-code').textContent || '');
          showToast('已复制配置片段');
        } catch (_) {}
      });

      // 启动自动尝试恢复会话或本机一键解锁
      if (state.token) {
        void unlockWithToken(state.token);
      } else {
        void tryLocalUnlock(true);
      }
    })();
  </script>
</body>
</html>`;
}

function escapeHtml(value: string): string {
  return value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}
