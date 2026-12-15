import { DecisionGuard } from './stage/decisionGuard.js';
import type { PetAction, PocketPetSnapshot } from '@pocket-pet/protocol';
import { createInitialSnapshot, deriveExpression, settleState } from '@pocket-pet/engine';

declare global {
  interface Window {
    /** 小米 MAML WebView 注入的宿主通信通道 */
    maml?: {
      doAction: (actionName: string) => void;
      putString?: (name: string, value: string) => void;
      getString?: (name: string) => string;
      getStringByName?: (name: string) => string;
      getVariable?: (name: string) => unknown;
      getStringValue?: (name: string) => string;
    };
    /** 兼容旧宿主和调试器主动传递的快照 */
    __POCKET_PET_PUSH_SNAPSHOT__?: (payload: string | PocketPetSnapshot) => void;
    /** 从 MAML 变量表读取数据，不把快照拼入脚本 */
    __POCKET_PET_PULL_MAML__?: () => void;
    /** MAML enterAod / exitAod 生命周期回调 */
    __setAod?: (flag: number | boolean) => void;
    /** MAML enterEdit / exitEdit（系统长按切换/编辑壁纸态）生命周期回调 */
    __setEditMode?: (flag: number | boolean) => void;
  }
}

export interface SnapshotMeta {
  fromRemote?: boolean;
  feedback?: string;
  /** 模拟器「触发晋升演出」：即使阶位未变化也播放一次演出 */
  promotionPreview?: boolean;
}

export type SnapshotListener = (
  snapshot: PocketPetSnapshot,
  simulatedNowMs: number,
  meta?: SnapshotMeta,
) => void;

/** 背屏通信抽象接口（真机 MAML 与桌面模拟器共用同一上层 UI） */
export interface RearScreenBridge {
  readonly isMamlRuntime: boolean;
  getSnapshot(): PocketPetSnapshot;
  getNowMs(): number;
  subscribe(listener: SnapshotListener): () => void;
  readonly confirmation: DecisionGuard;
  dispatch(action: PetAction): boolean;
  /** 单击触发语音收音（真机经 ContentProvider 异步触发 Mac 麦，严禁背屏调浏览器麦克风） */
  triggerVoice(): void;
  /** 通知桥接当前是否处于 AOD 息屏低功耗态，便于暂停低频同步轮询 */
  setAodActive?(active: boolean): void;
}

interface RearReceipt {
  id: string;
  type: string;
  decisionId?: string;
  expiresAt?: number;
  status: string;
  detail?: string;
  updatedAt: number;
}

const terminalDecisions = new Set(['other', 'approved', 'denied', 'selected', 'expired', 'withdrawn']);
const messages = new Map(Object.entries({
  queued: '正在同步', sending: '正在同步', offline: '等待连接',
  approved: '已批准', denied: '已拒绝', selected: '已选定', other: '已在其他设备处理',
  withdrawn: '已撤回', expired: '已过期', deferred: '请回主屏查看', review: '请回主屏查看',
  voice_failed: '收音失败，请检查连接', voice_done: '已完成收音',
}));

/** 真机 MAML 环境桥接器：通过自有 ContentProvider 读写，零外部中间件 */
export class MamlBridge implements RearScreenBridge {
  readonly confirmation = new DecisionGuard();
  readonly isMamlRuntime = true;
  private snapshot: PocketPetSnapshot;
  private lastSnapshotJson = '';
  private receiptsJson = '';
  private readonly recent = new Map<string, RearReceipt>();
  private clockTimer?: number;
  private lastLocalDispatchAt = 0;
  private hasReceivedRemote = false;
  private aodActive = false;
  private readonly requestSyncFn: () => void;
  private readonly listeners = new Set<SnapshotListener>();

  constructor() {
    this.snapshot = createInitialSnapshot(Date.now());
    const applyIncoming = (payload: string | PocketPetSnapshot) => {
      try {
        const rawJson = typeof payload === 'string' ? payload : JSON.stringify(payload);
        if (!rawJson || rawJson === '{}' || rawJson === this.lastSnapshotJson) {
          return;
        }
        const parsed =
          typeof payload === 'string'
            ? (JSON.parse(payload) as PocketPetSnapshot)
            : payload;
        if (parsed && parsed.schemaVersion === 1) {
          const isSubsequentRemote =
            this.hasReceivedRemote && Date.now() - this.lastLocalDispatchAt > 1200;
          this.hasReceivedRemote = true;
          this.lastSnapshotJson = rawJson;
          this.snapshot = parsed;
          this.emit(isSubsequentRemote);
        }
      } catch {
        // 忽略非法增量推送，保留上一次有效快照
      }
    };

    window.__POCKET_PET_PUSH_SNAPSHOT__ = applyIncoming;
    window.__POCKET_PET_PULL_MAML__ = () => {
      const maml = window.maml;
      if (!maml) return;
      // 兼容 HyperOS MAML WebView 各版本原生桥接方法名
      const read = (key: string) => maml.getString?.(key) ?? maml.getStringByName?.(key) ??
        maml.getStringValue?.(key) ?? maml.getVariable?.(key);
      const receipts = read('receipts_json');
      if (typeof receipts === 'string' && receipts !== this.receiptsJson) this.receiveReceipts(receipts);
      const raw = read('snapshot_json');
      if (typeof raw === 'string' && raw.startsWith('{')) applyIncoming(raw);
    };

    const requestSync = () => {
      this.emit();
      window.maml?.doAction('rear_sync');
      window.__POCKET_PET_PULL_MAML__?.();
      // ContentProviderBinder 异步查询完成后再拉取一次，确保拿到最新快照
      window.setTimeout(() => window.__POCKET_PET_PULL_MAML__?.(), 180);
      window.setTimeout(() => window.__POCKET_PET_PULL_MAML__?.(), 520);
    };
    this.requestSyncFn = requestSync;

    // 页面挂载及每次亮屏恢复可见时，立即向 MAML 请求刷新 ContentProvider 并双通道拉取权威快照
    window.setTimeout(requestSync, 100);
    window.setTimeout(requestSync, 700);
    document.addEventListener('visibilitychange', () => {
      if (document.hidden) {
        this.confirmation.clear();
        clearTimeout(this.clockTimer);
      }
      if (!document.hidden && !this.aodActive) {
        requestSync();
      }
    });
    window.addEventListener('focus', () => {
      if (!this.aodActive) {
        requestSync();
      }
    });
    // 亮屏可见且非 AOD 期间低频监听 MAML 变量表变更（仅用于 UI 同步，严禁做数值衰减结算）
    window.setInterval(() => {
      if (!document.hidden && !this.aodActive) {
        window.__POCKET_PET_PULL_MAML__?.();
      }
    }, 1500);
  }

  setAodActive(active: boolean): void {
    const wasAod = this.aodActive;
    this.aodActive = active;
    if (active) {
      this.confirmation.clear();
      clearTimeout(this.clockTimer);
    }
    if (wasAod && !active) {
      this.requestSyncFn();
    }
  }

  getSnapshot(): PocketPetSnapshot {
    const snapshot = settleState(this.snapshot, this.getNowMs());
    const pendingDecisions = snapshot.pendingDecisions.filter(decision =>
      !Array.from(this.recent.values()).some(receipt =>
        receipt.decisionId === decision.decisionId && receipt.expiresAt === decision.expiresAt &&
        terminalDecisions.has(receipt.status)));
    if (pendingDecisions.length === snapshot.pendingDecisions.length) return snapshot;
    const next = { ...snapshot, pendingDecisions };
    return { ...next, expression: deriveExpression(next) };
  }

  getNowMs(): number {
    return Date.now();
  }

  subscribe(listener: SnapshotListener): () => void {
    this.listeners.add(listener);
    listener(this.getSnapshot(), this.getNowMs());
    return () => this.listeners.delete(listener);
  }

  dispatch(action: PetAction): boolean {
    if (document.hidden || this.aodActive) return false;
    const now = this.getNowMs();
    const snapshot = this.getSnapshot();
    if (action.type !== 'resolve_decision') return this.sendMamlAction(action);
    const target = snapshot.pendingDecisions[0];
    const armedAt = this.confirmation.armedAt;
    if (!target || !this.confirmation.accept(target, action.resolution, now)) {
      this.emit();
      return false;
    }
    const pending = Array.from(this.recent.values()).find(r => r.decisionId === target.decisionId &&
      r.expiresAt === target.expiresAt && ['sending', 'offline', 'review'].includes(r.status));
    if (pending) {
      this.emit(false, messages.get(pending.status));
      return false;
    }
    return this.sendMamlAction({ ...action, armedAt, expiresAt: target.expiresAt });
  }

  triggerVoice(): void {
    if (!document.hidden && !this.aodActive) this.sendMamlAction({ type: 'trigger_voice' });
  }

  /** 一次触摸只生成一个 ID。入队前不预支奖励，不篡改宿主快照。 */
  private sendMamlAction(action: (PetAction & { armedAt?: number; expiresAt?: number }) | { type: 'trigger_voice' }): boolean {
    const now = this.getNowMs();
    const voice = action.type === 'trigger_voice';
    const failure = voice ? '收音失败，请检查连接' : '请回主屏查看';
    const host = window.maml;
    if (!host?.putString || !host.doAction || !globalThis.crypto?.getRandomValues) {
      this.emit(false, failure);
      return false;
    }
    const id = 'rear:' + now + ':' + crypto.getRandomValues(new Uint32Array(3)).join('.');
    const receipt: RearReceipt = { id, type: action.type, status: 'sending', updatedAt: now };
    if (action.type === 'resolve_decision') {
      receipt.decisionId = action.resolution.decisionId;
      receipt.expiresAt = action.expiresAt;
    }
    this.recent.set(id, receipt);
    this.lastLocalDispatchAt = now;
    try {
      host.putString('rear_action_type', action.type);
      host.putString('rear_action_payload', encodeURIComponent(JSON.stringify({ ...action, actionId: id })));
      host.doAction('rear_action');
    } catch {
      this.recent.delete(id);
      this.emit(false, failure);
      return false;
    }
    if (this.recent.get(id) === receipt) this.emit(false, action.type === 'pet_tap' ? undefined : '正在同步');
    window.setTimeout(() => {
      const current = this.recent.get(id);
      if (!current || (current !== receipt && !(voice && current.status === 'sending'))) return;
      current.status = 'review';
      this.emit(false, failure);
    }, voice ? 20000 : 3000);
    return true;
  }

  private receiveReceipts(raw: string): void {
    let rows: RearReceipt[];
    try {
      rows = JSON.parse(raw);
      if (!Array.isArray(rows)) return;
    } catch {
      return;
    }
    this.receiptsJson = raw;
    let feedback: string | undefined;
    for (const row of rows) {
      if (!row || typeof row.id !== 'string' || typeof row.status !== 'string') continue;
      const previous = this.recent.get(row.id);
      if (previous && previous.updatedAt > row.updatedAt && previous.status !== 'sending') continue;
      if (previous && previous.status !== row.status && row.status === 'applied') {
        this.lastLocalDispatchAt = this.getNowMs();
      }
      if (previous && previous.status !== row.status && !feedback && row.status !== 'queued') {
        feedback = row.status === 'applied' ? row.detail : messages.get(row.status);
      }
      this.recent.set(row.id, row);
    }
    const now = this.getNowMs();
    for (const [id, row] of this.recent) {
      // 普通动作没有决策期限，SQLite 的空值在部分宿主中读作 0。
      const deadline = row.expiresAt || row.updatedAt + (row.status === 'queued' ? 300000 : 60000);
      if (deadline <= now) this.recent.delete(id);
    }
    this.emit(false, feedback);
  }

  /** 只唤醒显示层。下一次时刻取下一整分和最近待办到期时间的较早值。 */
  private emit(fromRemote = false, feedback?: string): void {
    const now = this.getNowMs();
    const projected = this.getSnapshot();
    this.confirmation.secondsLeft(projected.pendingDecisions[0], now);
    clearTimeout(this.clockTimer);
    if (!document.hidden && !this.aodActive) {
      const delay = projected.pendingDecisions.reduce((ms, d) =>
        Math.min(ms, d.expiresAt - now), 60000 - now % 60000);
      this.clockTimer = window.setTimeout(() => this.emit(), Math.max(1, delay));
    }
    for (const listener of this.listeners) listener(projected, now, { fromRemote, feedback });
  }
}
