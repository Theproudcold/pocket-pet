import { DecisionGuard } from './stage/decisionGuard.js';
import type { PetAction, PocketPetSnapshot } from '@pocket-pet/protocol';
import { applyAction, createInitialSnapshot, deriveExpression, settleState } from '@pocket-pet/engine';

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
    /** MAML ContentProviderBinder 通过 runjs paramsExp 推入的最新快照（兼容对象与 JSON 字符串） */
    __POCKET_PET_PUSH_SNAPSHOT__?: (payload: string | PocketPetSnapshot) => void;
    /** 兜底主动从 MAML 变量表拉取 snapshot_json，避免特殊字符转义问题 */
    __POCKET_PET_PULL_MAML__?: () => void;
    /** MAML enterAod / exitAod 生命周期回调 */
    __setAod?: (flag: number | boolean) => void;
    /** MAML enterEdit / exitEdit（系统长按切换/编辑壁纸态）生命周期回调 */
    __setEditMode?: (flag: number | boolean) => void;
  }
}

export interface SnapshotMeta {
  fromRemote?: boolean;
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

/** 真机 MAML 环境桥接器：通过自有 ContentProvider 读写，零外部中间件 */
export class MamlBridge implements RearScreenBridge {
  readonly confirmation = new DecisionGuard();
  readonly isMamlRuntime = true;
  private snapshot: PocketPetSnapshot;
  private lastSnapshotJson = '';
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
      const candidate =
        maml.getString?.('snapshot_json') ??
        maml.getStringByName?.('snapshot_json') ??
        maml.getStringValue?.('snapshot_json') ??
        maml.getVariable?.('snapshot_json');
      const raw = typeof candidate === 'string' ? candidate : '';
      if (raw && raw.startsWith('{')) {
        applyIncoming(raw);
      }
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
      if (document.hidden) this.confirmation.clear();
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
    if (active) this.confirmation.clear();
    if (wasAod && !active) {
      this.requestSyncFn();
    }
  }

  getSnapshot(): PocketPetSnapshot {
    return settleState(this.snapshot, this.getNowMs());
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
    const now = this.getNowMs();
    if (action.type === 'resolve_decision' &&
        !this.confirmation.accept(this.getSnapshot().pendingDecisions[0], action.resolution, now)) {
      this.emit();
      return false;
    }
    this.lastLocalDispatchAt = now;
    this.sendMamlAction(action.type, action);
    // 同步做本地乐观反馈，待宿主 ContentProvider 回推权威快照对齐
    this.snapshot = applyAction(this.snapshot, action, now);
    this.emit(false);
    return true;
  }

  triggerVoice(): void {
    this.lastLocalDispatchAt = Date.now();
    this.sendMamlAction('trigger_voice', {
      type: 'trigger_voice',
      durationSec: 4,
      petName: this.snapshot.pet.name,
    });

    const now = Date.now();
    const next: PocketPetSnapshot = {
      ...this.snapshot,
      voice: {
        ...this.snapshot.voice,
        status: 'listening',
        route: 'mac_mic',
        silentSubtitleOnly: true,
        transcript: '正在触发 Mac 麦克风收音…',
        replyText: undefined,
        updatedAt: now,
      },
    };
    this.snapshot = { ...next, expression: deriveExpression(next) };
    this.emit(false);

    window.setTimeout(() => {
      if (this.snapshot.voice.status === 'listening' && this.snapshot.voice.updatedAt === now) {
        const settled: PocketPetSnapshot = {
          ...this.snapshot,
          voice: {
            ...this.snapshot.voice,
            status: 'idle',
            updatedAt: Date.now(),
          },
        };
        this.snapshot = { ...settled, expression: deriveExpression(settled) };
        this.emit(false);
      }
    }, 5500);
  }

  /** 将动作类型与载荷写入 MAML 变量，驱动 <Trigger action="rear_action"> 写入 ContentProvider */
  private sendMamlAction(actionType: string, payloadObj: unknown): void {
    const payload = encodeURIComponent(JSON.stringify(payloadObj));
    window.maml?.putString?.('rear_action_type', actionType);
    window.maml?.putString?.('rear_action_payload', payload);
    window.maml?.doAction('rear_action');
  }

  private emit(fromRemote = false): void {
    const now = this.getNowMs();
    const projected = this.getSnapshot();
    this.confirmation.secondsLeft(projected.pendingDecisions[0], this.getNowMs());
    for (const listener of this.listeners) {
      listener(projected, now, { fromRemote });
    }
  }
}
