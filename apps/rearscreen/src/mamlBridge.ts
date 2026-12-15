import { decodeRearSnapshot, isLite } from './rearSnapshot.js';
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
    __setRearPaused?: (flag: number | boolean) => void;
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
export type RearDisplayMode = 'active' | 'waiting' | 'edit' | 'aod' | 'black';

export interface RearScreenBridge {
  readonly displayMode?: RearDisplayMode;
  readonly syncHint?: string;
  readonly isMamlRuntime: boolean;
  getSnapshot(): PocketPetSnapshot;
  getNowMs(): number;
  subscribe(listener: SnapshotListener): () => void;
  readonly confirmation: DecisionGuard;
  dispatch(action: PetAction): boolean;
  /** 单击触发语音收音（真机经 ContentProvider 异步触发 Mac 麦，严禁背屏调浏览器麦克风） */
  triggerVoice(): void;
  /** 宿主的息屏状态独立于用户是否允许显示线稿。 */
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
  private paused = false;
  private editing = false;
  private ready = false;
  private syncTimer?: number;
  private retryTimer?: number;
  private receiptCheck?: number;
  private readonly feedbackTimers = new Set<number>();
  private readonly listeners = new Set<SnapshotListener>();
  syncHint = '正在同步';

  constructor() {
    this.snapshot = createInitialSnapshot(Date.now());
    window.__POCKET_PET_PUSH_SNAPSHOT__ = raw => this.receive(raw);
    window.__POCKET_PET_PULL_MAML__ = () => this.pull();
    window.__setAod = flag => this.setAodActive(Boolean(flag));
    window.__setEditMode = flag => this.changeHost('editing', Boolean(flag));
    window.__setRearPaused = flag => this.changeHost('paused', Boolean(flag));
    document.addEventListener('visibilitychange', () => {
      if (document.hidden) this.suspend();
      else this.scheduleSync();
    });
    window.addEventListener('focus', () => this.scheduleSync());
    this.paused = this.readVariable('rear_paused') === '1';
    this.aodActive = this.readVariable('rear_sleep') === '1';
    this.editing = this.readVariable('rear_edit') === '1';
    this.scheduleSync();
  }

  get displayMode(): RearDisplayMode {
    if (document.hidden) return 'black';
    if (this.aodActive) return this.hasReceivedRemote && this.snapshot.calibration.aodEnabled ? 'aod' : 'black';
    if (this.paused) return 'black';
    if (this.editing) return 'edit';
    return this.ready ? 'active' : 'waiting';
  }

  private get visible(): boolean {
    return !document.hidden && !this.paused && !this.aodActive && !this.editing;
  }

  setAodActive(active: boolean): void {
    this.changeHost('aodActive', active);
  }

  private changeHost(key: 'paused' | 'editing' | 'aodActive', value: boolean): void {
    if (this[key] === value) return;
    this[key] = value;
    if (!this.visible) this.suspend();
    else this.scheduleSync();
  }

  private cancelSync(): void {
    clearTimeout(this.syncTimer);
    clearTimeout(this.retryTimer);
    this.syncTimer = this.retryTimer = undefined;
  }

  private suspend(): void {
    this.cancelSync();
    clearTimeout(this.clockTimer);
    this.confirmation.clear();
    this.ready = false;
    this.syncHint = '正在同步';
    for (const timer of this.feedbackTimers) clearTimeout(timer);
    this.feedbackTimers.clear();
    clearTimeout(this.receiptCheck);
    this.receiptCheck = undefined;
    this.emit();
  }

  /** 合并同一轮 init、focus、resume、visibilitychange。只在未收到有效推送时有限补读。 */
  private scheduleSync(): void {
    if (!this.visible || this.syncTimer !== undefined || this.retryTimer !== undefined) return;
    this.emit();
    this.syncTimer = window.setTimeout(() => {
      this.syncTimer = undefined;
      this.request(0);
    }, 64);
  }

  // 仅生产打包后带有独立页面标识。诊断失败不阻断状态、动作或回执。
  private reportDeployment(delivery: number): void {
    const host = window.maml;
    const page = document.querySelector?.<HTMLMetaElement>('meta[name="pocket-install"]')?.content;
    if (!host?.putString || !page || !/^[a-f0-9-]{36}:\d+$/.test(page)) return;
    try {
      host.putString('rear_page', page);
      host.putString('rear_delivery', String(delivery));
      host.doAction('rear_deployment');
    } catch {
      this.syncHint = '部署回报失败，请检查桥接';
    }
  }

  private request(attempt: number): void {
    if (!this.visible) return;
    this.retryTimer = window.setTimeout(() => {
      this.retryTimer = undefined;
      if (!this.visible || this.pull()) return;
      if (this.syncHint === '请更新背屏包') return;
      if (attempt < 2) this.request(attempt + 1);
      else if (!this.ready) {
        this.syncHint = '请打开主屏同步';
        this.emit();
      }
    }, [260, 700, 1600][attempt]);
    if (attempt === 0 && !this.ready) this.reportDeployment(0);
    window.maml?.doAction('rear_sync');
  }

  private readVariable(key: string): unknown {
    const host = window.maml;
    return host?.getString?.(key) ?? host?.getStringByName?.(key) ??
      host?.getStringValue?.(key) ?? host?.getVariable?.(key);
  }

  private pull(): boolean {
    if (!this.visible || !window.maml) return false;
    const raw = this.readVariable('snapshot_json');
    if (raw === '{"preview":true}' && !this.hasReceivedRemote) {
      // 主题管理器没有真实数据权限，只显示初始宠物，始终禁止业务动作。
      this.changeHost('editing', true);
      return true;
    }
    if (typeof raw === 'string' && raw.startsWith('{') && raw !== '{}') {
      return this.receive(raw, true);
    }
    // 老模板可能单独通知回执。新版只消费同一次有效查询的回执，避免乱序复活。
    if (!isLite(this.snapshot) && this.ready) {
      const update = this.readReceipts();
      if (update) this.emit(false, update.feedback);
    }
    return false;
  }

  private receive(payload: string | PocketPetSnapshot, fromBinder = false): boolean {
    if (!this.visible) return false;
    const raw = typeof payload === 'string' ? payload : JSON.stringify(payload);
    if (!raw || raw === '{}') return false;
    let decoded: PocketPetSnapshot;
    try {
      decoded = decodeRearSnapshot(typeof payload === 'string' ? JSON.parse(raw) : payload);
    } catch (error) {
      this.ready = false;
      this.confirmation.clear();
      this.syncHint = error instanceof RangeError ? '请更新背屏包' : '等待主屏同步';
      this.cancelSync();
      this.emit(false, this.syncHint);
      return false;
    }
    const next = decoded;
    const prev = this.snapshot;
    const lite = isLite(next);
    if (isLite(prev) && (!lite || next.revision < prev.revision || next.delivery <= prev.delivery)) return false;
    const changed = lite && isLite(prev)
      ? next.revision !== prev.revision || next.redacted !== prev.redacted
      : raw !== this.lastSnapshotJson;
    this.cancelSync();
    const wake = !this.ready;
    this.syncHint = '正在同步';
    this.ready = true;
    // 先应用同批回执，待办过滤和反馈一起发布，避免短暂展示已处理的操作入口。
    const update = fromBinder ? this.readReceipts() : undefined;
    // 必须在 settleState 推进游标前判断新鲜度。迟到的数据可以展示，不补播演出。
    const now = this.getNowMs();
    const age = now - next.events.lastTickAt;
    const remote = changed && this.hasReceivedRemote && !wake && now - this.lastLocalDispatchAt > 1200 &&
      age >= 0 && age < 8000;
    this.hasReceivedRemote = true;
    this.lastSnapshotJson = lite ? '' : raw;
    const accepted = changed ? next : lite ? { ...prev, delivery: next.delivery } : prev;
    this.snapshot = accepted;
    if (changed || wake || update) this.emit(remote, update?.feedback);
    if (lite && fromBinder && (changed || wake)) this.reportDeployment(next.delivery);
    return true;
  }

  getSnapshot(): PocketPetSnapshot {
    const now = this.getNowMs();
    const snapshot = settleState(this.snapshot, now, isLite(this.snapshot) ? this.snapshot.travelDestinationIds : undefined);
    const pendingDecisions = snapshot.pendingDecisions.filter(decision =>
      !Array.from(this.recent.values()).some(receipt =>
        receipt.decisionId === decision.decisionId && receipt.expiresAt === decision.expiresAt &&
        terminalDecisions.has(receipt.status)));
    if (isLite(snapshot)) {
      const deadlines = snapshot.pendingDeadlines.filter(t => t > now);
      const pendingCount = Math.max(0, deadlines.length - (snapshot.pendingDecisions.length - pendingDecisions.length));
      const { postcards: _album, ...display } = snapshot;
      const next = { ...display, pendingDecisions, pendingCount, pendingDeadlines: deadlines };
      return { ...next, expression: deriveExpression(next) };
    }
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
    if (this.displayMode !== 'active') return false;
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
    if (this.displayMode === 'active') this.sendMamlAction({ type: 'trigger_voice' });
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
    // 首次通知丢失时合并补查，仅刷新状态，不重发动作。
    if (this.receiptCheck === undefined) {
      this.receiptCheck = window.setTimeout(() => {
        this.receiptCheck = undefined;
        if ([...this.recent.values()].some(row => row.status === 'sending')) this.scheduleSync();
      }, 450);
    }
    const timer = window.setTimeout(() => {
      this.feedbackTimers.delete(timer);
      if (!this.visible) return;
      const current = this.recent.get(id);
      if (!current || (current !== receipt && !(voice && current.status === 'sending'))) return;
      current.status = 'review';
      this.emit(false, failure);
    }, voice ? 20000 : 3000);
    this.feedbackTimers.add(timer);
    return true;
  }

  private readReceipts(): { feedback?: string } | undefined {
    const raw = this.readVariable('receipts_json');
    if (typeof raw !== 'string' || raw === this.receiptsJson) return;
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
    return { feedback };
  }

  /** 只唤醒显示层。下一次时刻取下一整分和最近待办到期时间的较早值。 */
  private emit(fromRemote = false, feedback?: string): void {
    const now = this.getNowMs();
    const projected = this.getSnapshot();
    this.confirmation.secondsLeft(projected.pendingDecisions[0], now);
    clearTimeout(this.clockTimer);
    if (this.displayMode === 'active') {
      const deadlines = isLite(projected) ? projected.pendingDeadlines : projected.pendingDecisions.map(d => d.expiresAt);
      const delay = deadlines.reduce((ms, t) => Math.min(ms, t - now), 60000 - now % 60000);
      this.clockTimer = window.setTimeout(() => this.emit(), Math.max(1, delay));
    }
    for (const listener of this.listeners) listener(projected, now, { fromRemote, feedback });
  }
}
