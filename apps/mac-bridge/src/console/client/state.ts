import type { ConsoleState } from './types.js';

export const STORAGE_KEY = 'pocket_pet_connector_token_v1';

export const state: ConsoleState = {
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
  criticalUnlocked: new Set<string>(),
};

let onUnauthorizedHandler: ((reason: string) => void) | null = null;
let toastTimer: ReturnType<typeof setTimeout> | null = null;

/** 注册 401 鉴权失效回调（避免 state 与主控逻辑循环依赖） */
export function registerUnauthorizedHandler(handler: (reason: string) => void): void {
  onUnauthorizedHandler = handler;
}

/** 按 ID 查找指定类型的 DOM 元素 */
export function byId<T extends HTMLElement = HTMLElement>(id: string): T | null {
  return document.getElementById(id) as T | null;
}

/** 安全设置元素文本内容 */
export function setText(id: string, value: string): void {
  const el = byId(id);
  if (el) el.textContent = value;
}

/** HTML 字符转义防 XSS 注入 */
export function esc(str: unknown): string {
  return String(str ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

/** 在顶部右下角提示条展示简短反馈 */
export function showToast(msg: string): void {
  const el = byId('toast');
  if (!el) return;
  el.textContent = msg;
  el.classList.add('show');
  if (toastTimer) clearTimeout(toastTimer);
  toastTimer = setTimeout(() => el.classList.remove('show'), 2600);
}

/** 更新右上角 WebSocket 状态徽章 */
export function setWsBadge(text: string, mode: '' | 'live' | 'danger'): void {
  setText('ws-label', text);
  const dot = byId('ws-dot');
  if (dot) dot.className = 'dot' + (mode ? ` ${mode}` : '');
}

/** 解析用户输入的 Bearer Token、pocketpet://pair URI 或 JSON 配对载荷 */
export function parseTokenInput(raw: string): string {
  const trimmed = (raw || '').trim();
  if (!trimmed) return '';
  if (trimmed.startsWith('pocketpet://pair')) {
    try {
      const parsed = new URL(trimmed);
      return (parsed.searchParams.get('token') || '').trim();
    } catch {
      return '';
    }
  }
  if (trimmed.startsWith('{')) {
    try {
      const obj = JSON.parse(trimmed) as { token?: unknown; bearerToken?: unknown };
      return String(obj.token || obj.bearerToken || '').trim();
    } catch {
      return '';
    }
  }
  return trimmed;
}

/** 格式化伴工秒数为可读时长标签 */
export function formatDurationLabel(totalSeconds: number | undefined): string {
  const sec = Math.max(0, Math.round(totalSeconds || 0));
  if (sec < 60) return `${sec}s`;
  const mins = Math.floor(sec / 60);
  if (mins < 60) return `${mins}m`;
  const h = Math.floor(mins / 60);
  const m = mins % 60;
  return m > 0 ? `${h}h${m}m` : `${h}h`;
}

/** 发起携带 Bearer Token 的控制中心 API 请求 */
export async function api(path: string, opts?: RequestInit): Promise<Response> {
  const extraHeaders =
    opts && opts.headers && typeof opts.headers === 'object' && !Array.isArray(opts.headers)
      ? (opts.headers as Record<string, string>)
      : {};
  const headers: Record<string, string> = Object.assign(
    { Authorization: `Bearer ${state.token}` },
    opts && opts.body ? { 'Content-Type': 'application/json' } : {},
    extraHeaders,
  );
  const res = await fetch(path, Object.assign({}, opts || {}, { headers }));
  if (res.status === 401) {
    onUnauthorizedHandler?.('密钥已失效，请重新解锁');
    throw new Error('UNAUTHORIZED');
  }
  return res;
}
