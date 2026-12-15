import { DecisionGuard } from './stage/decisionGuard.js';
import {
  DEFAULT_REAR_SCREEN_STYLE_MODE,
  REAR_SCREEN_PRESETS,
  type EvolutionPath,
  type PendingDecision,
  type PetAction,
  type PetStage,
  type PocketPetSnapshot,
  type RearScreenStyleMode,
  type VoiceState,
} from '@pocket-pet/protocol';
import { applyAction, createInitialSnapshot, deriveExpression, settleState } from '@pocket-pet/engine';
import {
  RearLiveBridgeClient,
  type RearLiveBridgeConfig,
  type RearLiveBridgeStatus,
} from './liveBridge.js';
import {
  MamlBridge,
  type RearScreenBridge,
  type SnapshotListener,
  type SnapshotMeta,
} from './mamlBridge.js';

export {
  MamlBridge,
  type RearScreenBridge,
  type SnapshotListener,
  type SnapshotMeta,
};

/** 桌面 1:1 调试模拟器桥接器：支持时间快进、机型切换、模拟事件注入与直连真实 Mac 桥接联调 */
export class SimulatorBridge implements RearScreenBridge {
  readonly confirmation = new DecisionGuard();
  readonly isMamlRuntime = false;
  private simulatedNowMs: number;
  private snapshot: PocketPetSnapshot;
  private readonly listeners = new Set<SnapshotListener>();
  private readonly liveClient: RearLiveBridgeClient;
  private readonly sending = new Set<string>();
  private readonly remoteIds = new Set<string>();

  constructor() {
    this.simulatedNowMs = Date.now();
    this.snapshot = createInitialSnapshot(this.simulatedNowMs);
    this.liveClient = new RearLiveBridgeClient({
      onStatusChange: status => {
        if (status.state === 'error' || status.state === 'disconnected') {
          const next = { ...this.snapshot, agentBridge: {
            connected: false, activeCount: 0, updatedAt: Date.now(),
            earnedCoinsThisSession: this.snapshot.agentBridge.earnedCoinsThisSession,
          }};
          this.snapshot = { ...next, expression: deriveExpression(next) };
        }
        this.emit();
      },
      onStateSynced: ({ agentBridge, pendingDecisions, voice }) => {
        this.sending.clear();
        this.remoteIds.clear();
        for (const d of pendingDecisions) this.remoteIds.add(d.decisionId);
        const next: PocketPetSnapshot = {
          ...this.snapshot,
          agentBridge,
          pendingDecisions,
          voice,
        };
        this.snapshot = { ...next, expression: deriveExpression(next) };
        this.emit({ fromRemote: true });
      },
      onDecisionCreated: (decision) => {
        this.remoteIds.add(decision.decisionId);
        const filtered = this.snapshot.pendingDecisions.filter(
          (d) => d.decisionId !== decision.decisionId,
        );
        const next: PocketPetSnapshot = {
          ...this.snapshot,
          pendingDecisions: [decision, ...filtered],
        };
        this.snapshot = { ...next, expression: deriveExpression(next) };
        this.emit({ fromRemote: true });
      },
      onDecisionResolved: (decisionId, deferredForMainScreen) => {
        this.sending.delete(decisionId);
        if (deferredForMainScreen) {
          this.emit({ feedback: '请回主屏查看' });
          return;
        }
        this.remoteIds.delete(decisionId);
        const next: PocketPetSnapshot = {
          ...this.snapshot,
          pendingDecisions: this.snapshot.pendingDecisions.filter(
            (d) => d.decisionId !== decisionId,
          ),
        };
        this.snapshot = { ...next, expression: deriveExpression(next) };
        this.emit({ fromRemote: true });
      },
      onDecisionExpired: (decisionId) => {
        this.sending.delete(decisionId);
        this.remoteIds.delete(decisionId);
        const next: PocketPetSnapshot = {
          ...this.snapshot,
          pendingDecisions: this.snapshot.pendingDecisions.filter(
            (d) => d.decisionId !== decisionId,
          ),
        };
        this.snapshot = { ...next, expression: deriveExpression(next) };
        this.emit({ fromRemote: true });
      },
      onAgentStatus: (agentBridge) => {
        const next: PocketPetSnapshot = {
          ...this.snapshot,
          agentBridge,
        };
        this.snapshot = { ...next, expression: deriveExpression(next) };
        this.emit({ fromRemote: true });
      },
      onVoiceState: (voice) => {
        const next: PocketPetSnapshot = {
          ...this.snapshot,
          voice,
        };
        this.snapshot = { ...next, expression: deriveExpression(next) };
        this.emit({ fromRemote: true });
      },
    });
  }

  getLiveBridgeStatus(): RearLiveBridgeStatus {
    return this.liveClient.getStatus();
  }

  connectLiveBridge(config: RearLiveBridgeConfig): void {
    this.liveClient.connect(config);
  }

  disconnectLiveBridge(): void {
    this.liveClient.disconnect();
  }

  getSnapshot(): PocketPetSnapshot {
    return settleState(this.snapshot, this.getNowMs());
  }

  getNowMs(): number {
    // 连接真实协同桥时，决策有效期随墙钟推进，离线演示仍使用手动时钟。
    return this.liveClient.isConnected() ? Math.max(Date.now(), this.simulatedNowMs) : this.simulatedNowMs;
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
    if (action.type === 'resolve_decision' && this.liveClient.isConnected()) {
      const id = action.resolution.decisionId;
      if (this.sending.has(id) || !this.liveClient.sendResolution(action.resolution)) return false;
      this.sending.add(id);
      this.emit({ feedback: '正在同步' });
      return true;
    }
    if (action.type === 'resolve_decision') {
      if (this.remoteIds.has(action.resolution.decisionId) || this.sending.has(action.resolution.decisionId)) {
        this.emit({ feedback: '等待连接' });
        return false;
      }
      if (action.resolution.outcome === 'deferred') {
        this.emit({ feedback: '请回主屏查看' });
        return true;
      }
    }
    this.simulatedNowMs = now;
    this.snapshot = applyAction(this.snapshot, action, now);
    this.emit();
    return true;
  }

  triggerVoice(): void {
    if (this.liveClient.isConnected()) {
      const sent = this.liveClient.triggerMacVoiceCapture(this.snapshot.pet.name, 4);
      this.emit({ feedback: sent ? '正在同步' : '收音失败，请检查连接' });
      return;
    }

    if (this.snapshot.voice.status !== 'idle') {
      this.setVoicePreview({
        status: 'idle',
        transcript: undefined,
        replyText: undefined,
      });
      return;
    }

    const hasDecision = this.snapshot.pendingDecisions.length > 0;
    this.setVoicePreview({
      status: 'listening',
      route: 'mac_mic',
      silentSubtitleOnly: true,
      transcript: hasDecision
        ? '「帮我核对一下当前待拍板任务」'
        : `「给${this.snapshot.pet.name}喂点吃的」`,
      replyText: undefined,
    });
  }

  /** 推进模拟时间并执行纯函数离线时间戳结算 */
  fastForwardHours(hours: number): void {
    this.simulatedNowMs += Math.round(hours * 3_600_000);
    this.snapshot = settleState(this.snapshot, this.simulatedNowMs);
    this.emit();
  }

  /** 切换小米 17 Pro / 17 Pro Max 机型画布参数（保留当前样式模式与 AOD 开关） */
  setDevicePreset(preset: 'mi17pro' | 'mi17promax'): void {
    this.snapshot = {
      ...this.snapshot,
      calibration: {
        ...this.snapshot.calibration,
        ...REAR_SCREEN_PRESETS[preset],
        aodEnabled: this.snapshot.calibration.aodEnabled,
        showTaskDetails: this.snapshot.calibration.showTaskDetails ?? false,
        styleMode: this.snapshot.calibration.styleMode ?? DEFAULT_REAR_SCREEN_STYLE_MODE,
      },
    };
    this.emit();
  }

  /** 切换背屏视觉样式模式 */
  setStyleMode(styleMode: RearScreenStyleMode): void {
    this.snapshot = {
      ...this.snapshot,
      calibration: {
        ...this.snapshot.calibration,
        styleMode,
        manualWorkStartedAt: this.snapshot.agentBridge.workStartedAt ?? 0,
      },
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

  toggleCompanionSetting(key: 'autoCompanion' | 'ambientMotion'): void {
    const cal = this.snapshot.calibration;
    this.snapshot = {
      ...this.snapshot, calibration: key === 'autoCompanion'
        ? { ...cal, autoCompanion: !cal.autoCompanion, manualWorkStartedAt: 0 }
        : { ...cal, ambientMotion: cal.ambientMotion === false },
    };
    this.emit();
  }

  finishAgent(state: 'completed' | 'error'): void {
    const current = this.snapshot.agentBridge;
    if (!current.connected || !current.activeCount) return;
    const now = this.getNowMs();
    const next = { ...this.snapshot, agentBridge: {
      connected: true, activeCount: 0, updatedAt: now, earnedCoinsThisSession: current.earnedCoinsThisSession,
      taskResult: { state, at: now, id: 'sim-' + performance.now() },
    }};
    this.snapshot = { ...next, expression: deriveExpression(next) };
    this.emit();
  }

  /** 切换 Mac 伴工运行态 */
  toggleAgentWorking(): void {
    const currentlyActive = this.snapshot.agentBridge.connected && this.snapshot.agentBridge.activeCount > 0;
    // 模拟器的时钟可能冻结，每轮伴工仍需不同的开始时间。
    if (!currentlyActive) this.simulatedNowMs += 1;
    const next: PocketPetSnapshot = {
      ...this.snapshot,
      agentBridge: {
        connected: !currentlyActive,
        workStartedAt: currentlyActive ? undefined : this.simulatedNowMs,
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
    this.sending.clear();
    this.remoteIds.clear();
    this.simulatedNowMs = Date.now();
    this.snapshot = createInitialSnapshot(this.simulatedNowMs);
    this.emit();
  }

  private emit(meta?: SnapshotMeta): void {
    const projected = this.getSnapshot();
    this.confirmation.secondsLeft(projected.pendingDecisions[0], this.getNowMs());
    for (const listener of this.listeners) {
      listener(projected, this.getNowMs(), meta);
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
