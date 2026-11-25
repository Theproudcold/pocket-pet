import {
  REAR_SCREEN_PRESETS,
  type EvolutionPath,
  type PendingDecision,
  type PetAction,
  type PetStage,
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
      getString?: (name: string) => string;
      getDouble?: (name: string) => number;
      getDoubleByName?: (name: string) => number;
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

export type SnapshotListener = (
  snapshot: PocketPetSnapshot,
  simulatedNowMs: number,
  meta?: SnapshotMeta,
) => void;

interface SnapshotMeta {
  fromRemote?: boolean;
  /** 模拟器「触发晋升演出」：即使阶位未变化也播放一次演出 */
  promotionPreview?: boolean;
}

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
  private lastSnapshotJson = '';
  private lastLocalDispatchAt = 0;
  private hasReceivedRemote = false;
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
      window.maml?.doAction('rear_sync');
      window.__POCKET_PET_PULL_MAML__?.();
      // ContentProviderBinder 异步查询完成后再拉取一次，确保拿到最新快照
      window.setTimeout(() => window.__POCKET_PET_PULL_MAML__?.(), 180);
      window.setTimeout(() => window.__POCKET_PET_PULL_MAML__?.(), 520);
    };

    // 页面挂载及每次亮屏恢复可见时，立即向 MAML 请求刷新 ContentProvider 并双通道拉取权威快照
    window.setTimeout(requestSync, 100);
    window.setTimeout(requestSync, 700);
    document.addEventListener('visibilitychange', () => {
      if (!document.hidden) {
        requestSync();
      }
    });
    window.addEventListener('focus', requestSync);
    // 亮屏可见期间低频监听 MAML 变量表变更（仅用于 UI 同步，严禁做数值衰减结算；隐藏/息屏时直接跳过）
    window.setInterval(() => {
      if (!document.hidden) {
        window.__POCKET_PET_PULL_MAML__?.();
      }
    }, 1500);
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
    this.lastLocalDispatchAt = Date.now();
    const payload = encodeURIComponent(JSON.stringify(action));
    // 将动作类型与载荷写入 MAML 变量，再由 WebView 内 <Trigger action="rear_action"> 驱动 ContentProviderBinder
    window.maml?.putString?.('rear_action_type', action.type);
    window.maml?.putString?.('rear_action_payload', payload);
    window.maml?.doAction('rear_action');
    // 同步做本地乐观反馈，待宿主 ContentProvider 回推权威快照对齐
    this.snapshot = applyAction(this.snapshot, action, Date.now());
    this.emit(false);
  }

  private emit(fromRemote = false): void {
    const now = this.getNowMs();
    for (const listener of this.listeners) {
      listener(this.snapshot, now, { fromRemote });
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

  /** 桌面调试：直接切换成长阶段 / 窑变路径 / 阶位（不经过自然成长，仅用于视觉验收） */
  setGrowthPreview(patch: {
    stage?: PetStage;
    evolutionPath?: EvolutionPath;
    ascensionTier?: number;
  }): void {
    const stageLevels: Record<PetStage, number> = {
      egg: 1,
      baby: 3,
      teen: 8,
      adult: 12,
    };
    const pet = { ...this.snapshot.pet };
    if (patch.stage) {
      pet.stage = patch.stage;
      pet.level = Math.max(pet.level, stageLevels[patch.stage]);
    }
    if (patch.evolutionPath !== undefined) {
      pet.evolutionPath = patch.evolutionPath;
      const unlocked = pet.unlockedPaths ?? [];
      if (!unlocked.includes(patch.evolutionPath)) {
        pet.unlockedPaths = [...unlocked, patch.evolutionPath];
      }
    }
    if (patch.ascensionTier !== undefined) {
      pet.ascensionTier = Math.min(3, Math.max(0, Math.round(patch.ascensionTier)));
    }
    const next: PocketPetSnapshot = { ...this.snapshot, pet };
    this.snapshot = { ...next, expression: deriveExpression(next) };
    this.emit();
  }

  /** 桌面调试：强制播放一次晋升演出（阶位已满时保持传世再演一次） */
  triggerPromotionPreview(): void {
    const tier = this.snapshot.pet.ascensionTier ?? 0;
    const pet = { ...this.snapshot.pet, ascensionTier: tier >= 3 ? 3 : tier + 1 };
    const next: PocketPetSnapshot = { ...this.snapshot, pet };
    this.snapshot = { ...next, expression: deriveExpression(next) };
    this.emit({ promotionPreview: true });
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

  private emit(meta?: SnapshotMeta): void {
    for (const listener of this.listeners) {
      listener(this.snapshot, this.simulatedNowMs, meta);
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
