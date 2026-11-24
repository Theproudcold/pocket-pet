import {
  REAR_SCREEN_PRESETS,
  type PendingDecision,
  type PetAction,
  type PocketPetSnapshot,
  type VoiceState,
} from '@pocket-pet/protocol';
import { applyAction, createInitialSnapshot, deriveExpression, settleState } from '@pocket-pet/engine';

declare global {
  interface Window {
    /** 小米 MAML WebView 注入的宿主通信通道 */
    maml?: {
      doAction: (actionName: string) => void;
      putString?: (name: string, value: string) => void;
      putInt?: (name: string, value: number) => void;
      getDoubleByName?: (name: string) => number;
    };
    /** MAML ContentProviderBinder 通过 runjs 推入的最新快照（兼容对象与 JSON 字符串） */
    __POCKET_PET_PUSH_SNAPSHOT__?: (payload: string | PocketPetSnapshot) => void;
    /** MAML enterAod / exitAod 生命周期回调 */
    __setAod?: (flag: number | boolean) => void;
  }
}

export type SnapshotListener = (snapshot: PocketPetSnapshot, simulatedNowMs: number) => void;

/** 背屏通信抽象接口（真机 MAML 与桌面模拟器共用同一上层 UI） */
export interface RearScreenBridge {
  readonly isMamlRuntime: boolean;
  getSnapshot(): PocketPetSnapshot;
  getNowMs(): number;
  subscribe(listener: SnapshotListener): () => void;
  dispatch(action: PetAction): void;
}

/** 真机 MAML 环境桥接器：通过自有 ContentProvider 读写，零外部中间件 */
export class MamlBridge implements RearScreenBridge {
  readonly isMamlRuntime = true;
  private snapshot: PocketPetSnapshot;
  private readonly listeners = new Set<SnapshotListener>();

  constructor() {
    this.snapshot = createInitialSnapshot(Date.now());
    window.__POCKET_PET_PUSH_SNAPSHOT__ = (payload: string | PocketPetSnapshot) => {
      try {
        const parsed =
          typeof payload === 'string'
            ? (JSON.parse(payload) as PocketPetSnapshot)
            : payload;
        if (parsed && parsed.schemaVersion === 1) {
          this.snapshot = parsed;
          this.emit();
        }
      } catch {
        // 忽略非法增量推送，保留上一次有效快照
      }
    };
    // 页面挂载完成后主动请求 MAML 刷新一次 ContentProvider，确保冷启动立刻与主屏 App 状态同步
    window.setTimeout(() => {
      window.maml?.doAction('rear_sync');
    }, 120);
  }

  getSnapshot(): PocketPetSnapshot {
    return this.snapshot;
  }

  getNowMs(): number {
    return Date.now();
  }

  subscribe(listener: SnapshotListener): () => void {
    this.listeners.add(listener);
    listener(this.snapshot, this.getNowMs());
    return () => this.listeners.delete(listener);
  }

  dispatch(action: PetAction): void {
    const payload = encodeURIComponent(JSON.stringify(action));
    // 将动作类型与载荷写入 MAML 变量，再由 WebView 内 <Trigger action="rear_action"> 驱动 ContentProviderBinder
    window.maml?.putString?.('rear_action_type', action.type);
    window.maml?.putString?.('rear_action_payload', payload);
    window.maml?.doAction('rear_action');
    // 同步做本地乐观反馈，待宿主 ContentProvider 回推权威快照对齐
    this.snapshot = applyAction(this.snapshot, action, Date.now());
    this.emit();
  }

  private emit(): void {
    const now = this.getNowMs();
    for (const listener of this.listeners) {
      listener(this.snapshot, now);
    }
  }
}

/** 桌面 1:1 调试模拟器桥接器：支持时间快进、机型切换与模拟事件注入 */
export class SimulatorBridge implements RearScreenBridge {
  readonly isMamlRuntime = false;
  private simulatedNowMs: number;
  private snapshot: PocketPetSnapshot;
  private readonly listeners = new Set<SnapshotListener>();

  constructor() {
    this.simulatedNowMs = Date.now();
    this.snapshot = createInitialSnapshot(this.simulatedNowMs);
  }

  getSnapshot(): PocketPetSnapshot {
    return this.snapshot;
  }

  getNowMs(): number {
    return this.simulatedNowMs;
  }

  subscribe(listener: SnapshotListener): () => void {
    this.listeners.add(listener);
    listener(this.snapshot, this.simulatedNowMs);
    return () => this.listeners.delete(listener);
  }

  dispatch(action: PetAction): void {
    this.snapshot = applyAction(this.snapshot, action, this.simulatedNowMs);
    this.emit();
  }

  /** 推进模拟时间并执行纯函数离线时间戳结算 */
  fastForwardHours(hours: number): void {
    this.simulatedNowMs += Math.round(hours * 3_600_000);
    this.snapshot = settleState(this.snapshot, this.simulatedNowMs);
    this.emit();
  }

  /** 切换小米 17 Pro / 17 Pro Max 机型画布参数 */
  setDevicePreset(preset: 'mi17pro' | 'mi17promax'): void {
    this.snapshot = {
      ...this.snapshot,
      calibration: { ...REAR_SCREEN_PRESETS[preset] },
    };
    this.emit();
  }

  /** 注入一条测试决策任务 */
  injectDecision(decision: Omit<PendingDecision, 'createdAt' | 'expiresAt'>): void {
    const full: PendingDecision = {
      ...decision,
      createdAt: this.simulatedNowMs,
      expiresAt: this.simulatedNowMs + 30 * 60_000,
    };
    const next: PocketPetSnapshot = {
      ...this.snapshot,
      pendingDecisions: [full, ...this.snapshot.pendingDecisions.filter((d) => d.decisionId !== full.decisionId)],
    };
    this.snapshot = { ...next, expression: deriveExpression(next) };
    this.emit();
  }

  /** 切换 Mac 伴工运行态 */
  toggleAgentWorking(): void {
    const currentlyActive = this.snapshot.agentBridge.connected && this.snapshot.agentBridge.activeCount > 0;
    const next: PocketPetSnapshot = {
      ...this.snapshot,
      agentBridge: {
        connected: !currentlyActive,
        activeCount: currentlyActive ? 0 : 1,
        currentTaskSummary: currentlyActive ? undefined : 'Codex 正在重构背屏渲染层',
        earnedCoinsThisSession: this.snapshot.agentBridge.earnedCoinsThisSession + (currentlyActive ? 0 : 15),
        updatedAt: this.simulatedNowMs,
      },
    };
    this.snapshot = { ...next, expression: deriveExpression(next) };
    this.emit();
  }

  /** 模拟双路语音状态（默认遵守静音字幕模式） */
  setVoicePreview(voicePatch: Partial<VoiceState>): void {
    const next: PocketPetSnapshot = {
      ...this.snapshot,
      voice: {
        ...this.snapshot.voice,
        ...voicePatch,
        updatedAt: this.simulatedNowMs,
      },
    };
    this.snapshot = { ...next, expression: deriveExpression(next) };
    this.emit();
  }

  /** 重置为开箱健康状态 */
  reset(): void {
    this.simulatedNowMs = Date.now();
    this.snapshot = createInitialSnapshot(this.simulatedNowMs);
    this.emit();
  }

  private emit(): void {
    for (const listener of this.listeners) {
      listener(this.snapshot, this.simulatedNowMs);
    }
  }
}

/** 自动检测宿主环境并创建对应桥接实例 */
export function createRearScreenBridge(): RearScreenBridge {
  if (typeof window !== 'undefined' && typeof window.maml?.doAction === 'function') {
    return new MamlBridge();
  }
  return new SimulatorBridge();
}
