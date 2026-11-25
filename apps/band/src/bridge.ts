import {
  applyAction,
  createInitialSnapshot,
  projectBandSnapshot,
  settleState,
} from '@pocket-pet/engine';
import type {
  BandOutboundAction,
  BandSnapshotLite,
  DecisionKind,
  DecisionOption,
  DecisionRiskLevel,
  PendingDecision,
  PocketPetSnapshot,
} from '@pocket-pet/protocol';
import {
  BandLiveBridgeClient,
  type BandLiveBridgeCallbacks,
  type BandLiveBridgeClientLike,
  type BandLiveBridgeConfig,
  type BandLiveBridgeStatus,
} from './liveBridge.js';

export type BandBridgeListener = (snapshot: BandSnapshotLite, nowMs: number) => void;

export interface BandBridgeStatus {
  connected: boolean;
  runtime: 'vela_interconnect' | 'desktop_simulator';
  lastSyncAt: number;
  lastError?: string;
}

/**
 * 小米手环统一跨端桥接抽象（对标 apps/rearscreen/src/bridge.ts 的 RearScreenBridge）。
 * 真机 Vela 端接入 @system.interconnect，桌面端接入 BandSimulatorBridge 共享同一套上层视图与状态机。
 */
export interface BandBridge {
  readonly isVelaRuntime: boolean;
  getSnapshot(): BandSnapshotLite;
  getNowMs(): number;
  getStatus(): BandBridgeStatus;
  requestSync(): void;
  sendAction(action: BandOutboundAction, msgId: string): boolean;
  subscribe(listener: BandBridgeListener): () => void;
}

/** 模拟注入待决策参数 */
export interface DemoDecisionInput {
  decisionId: string;
  source: string;
  kind: DecisionKind;
  riskLevel: DecisionRiskLevel;
  title: string;
  summary: string;
  options?: DecisionOption[];
}

/** Xiaomi Vela @system.interconnect 精简运行时声明 */
export interface VelaInterconnectLike {
  onopen?: () => void;
  onclose?: () => void;
  onerror?: (err: unknown) => void;
  onmessage?: (packet: { data?: string | Record<string, unknown> }) => void;
  getReadyState?(opts: {
    success?: (res: { status: number }) => void;
    fail?: () => void;
  }): void;
  send(opts: {
    data: string;
    success?: () => void;
    fail?: (data: unknown, code: number) => void;
  }): void;
}

/**
 * 真机 Xiaomi Vela Interconnect 桥接实现。
 */
export class VelaInterconnectBridge implements BandBridge {
  readonly isVelaRuntime = true;
  private readonly listeners = new Set<BandBridgeListener>();
  private snapshot: BandSnapshotLite;
  private connected = false;
  private lastSyncAt = Date.now();
  private lastError?: string;

  constructor(
    private readonly connect: VelaInterconnectLike,
    initialSnapshot?: BandSnapshotLite
  ) {
    const now = Date.now();
    this.snapshot =
      initialSnapshot ?? projectBandSnapshot(createInitialSnapshot(now), now);
    this.bindEvents();
  }

  private bindEvents(): void {
    this.connect.onopen = () => {
      this.connected = true;
      this.lastError = undefined;
      this.requestSync();
    };
    this.connect.onclose = () => {
      this.connected = false;
      this.notify();
    };
    this.connect.onerror = (err) => {
      this.lastError = String(err ?? 'interconnect_error');
      this.notify();
    };
    this.connect.onmessage = (packet) => {
      const raw = packet?.data;
      if (!raw) return;
      try {
        const parsed =
          typeof raw === 'string'
            ? (JSON.parse(raw) as Record<string, unknown>)
            : raw;
        if (parsed.t === 'snapshot' && parsed.data && typeof parsed.data === 'object') {
          this.snapshot = parsed.data as BandSnapshotLite;
          this.lastSyncAt = Date.now();
          this.lastError = undefined;
          this.notify();
        } else if (parsed.t === 'ack' && parsed.ok === false) {
          this.lastError = String(parsed.msg ?? parsed.code ?? 'action_rejected');
          this.notify();
        }
      } catch {
        this.lastError = 'invalid_packet';
      }
    };
  }

  getSnapshot(): BandSnapshotLite {
    return this.snapshot;
  }

  getNowMs(): number {
    return Date.now();
  }

  getStatus(): BandBridgeStatus {
    return {
      connected: this.connected,
      runtime: 'vela_interconnect',
      lastSyncAt: this.lastSyncAt,
      lastError: this.lastError,
    };
  }

  requestSync(): void {
    const now = Date.now();
    this.connect.send({
      data: JSON.stringify({
        t: 'sync_req',
        id: `sync_${now}`,
        rev: this.snapshot.rev,
      }),
      fail: (_data, code) => {
        this.lastError = `sync_fail_${code}`;
      },
    });
  }

  sendAction(action: BandOutboundAction, msgId: string): boolean {
    if (!this.connected) return false;
    this.connect.send({
      data: JSON.stringify({
        t: 'action',
        id: msgId,
        action,
      }),
      fail: (_data, code) => {
        this.lastError = `send_fail_${code}`;
        this.notify();
      },
    });
    return true;
  }

  subscribe(listener: BandBridgeListener): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  private notify(): void {
    const now = this.getNowMs();
    for (const fn of this.listeners) {
      fn(this.snapshot, now);
    }
  }
}

/**
 * 桌面 1:1 小米手环模拟器桥接：
 * 在浏览器内直接跑真实状态机 + projectBandSnapshot 精简投影，可演练断连、时间快进与全风险决策。
 */
export class BandSimulatorBridge implements BandBridge {
  readonly isVelaRuntime = false;
  private readonly listeners = new Set<BandBridgeListener>();
  private fullSnapshot: PocketPetSnapshot;
  private liteSnapshot: BandSnapshotLite;
  private nowMs: number;
  private connected = true;
  private lastSyncAt: number;
  private lastError?: string;
  private readonly seenMessageIds = new Set<string>();
  private readonly liveClient: BandLiveBridgeClientLike;
  private liveStatus: BandLiveBridgeStatus = { state: 'disconnected' };

  constructor(
    seedNowMs = Date.now(),
    liveClientFactory?: (callbacks: BandLiveBridgeCallbacks) => BandLiveBridgeClientLike
  ) {
    this.nowMs = seedNowMs;
    this.lastSyncAt = seedNowMs;
    this.fullSnapshot = createInitialSnapshot(seedNowMs);
    this.fullSnapshot = {
      ...this.fullSnapshot,
      pet: {
        ...this.fullSnapshot.pet,
        name: '釉丸',
        stage: 'adult',
        level: 16,
        evolutionPath: 0,
        ascensionTier: 1,
      },
      agentBridge: {
        ...this.fullSnapshot.agentBridge,
        connected: true,
        activeCount: 1,
        currentTaskSummary: '整理小米手环 9 精简快照协议',
        updatedAt: seedNowMs,
      },
    };
    this.liteSnapshot = projectBandSnapshot(this.fullSnapshot, this.nowMs);

    const callbacks: BandLiveBridgeCallbacks = {
      onStatusChange: (status) => {
        this.liveStatus = status;
        if (status.state === 'error' && status.error) {
          this.lastError = status.error;
        } else if (status.state === 'connected') {
          this.lastError = undefined;
        }
        this.notify();
      },
      onStateSynced: ({ agentBridge, pendingDecisions, voice }) => {
        this.nowMs = Math.max(this.nowMs, Date.now());
        this.fullSnapshot = {
          ...this.fullSnapshot,
          agentBridge,
          pendingDecisions,
          voice,
        };
        this.reproject();
      },
      onDecisionCreated: (decision) => {
        this.nowMs = Math.max(this.nowMs, Date.now());
        const nextPending = [
          decision,
          ...this.fullSnapshot.pendingDecisions.filter(
            (item) => item.decisionId !== decision.decisionId
          ),
        ];
        this.fullSnapshot = {
          ...this.fullSnapshot,
          pendingDecisions: nextPending,
        };
        this.reproject();
      },
      onDecisionResolved: (decisionId, deferredForMainScreen) => {
        if (deferredForMainScreen) return;
        this.nowMs = Math.max(this.nowMs, Date.now());
        this.fullSnapshot = {
          ...this.fullSnapshot,
          pendingDecisions: this.fullSnapshot.pendingDecisions.filter(
            (item) => item.decisionId !== decisionId
          ),
        };
        this.reproject();
      },
      onDecisionExpired: (decisionId) => {
        this.nowMs = Math.max(this.nowMs, Date.now());
        this.fullSnapshot = {
          ...this.fullSnapshot,
          pendingDecisions: this.fullSnapshot.pendingDecisions.filter(
            (item) => item.decisionId !== decisionId
          ),
        };
        this.reproject();
      },
      onAgentStatus: (agentBridge) => {
        this.nowMs = Math.max(this.nowMs, Date.now());
        this.fullSnapshot = {
          ...this.fullSnapshot,
          agentBridge,
        };
        this.reproject();
      },
      onVoiceState: (voice) => {
        this.nowMs = Math.max(this.nowMs, Date.now());
        this.fullSnapshot = {
          ...this.fullSnapshot,
          voice,
        };
        this.reproject();
      },
    };

    this.liveClient = liveClientFactory
      ? liveClientFactory(callbacks)
      : new BandLiveBridgeClient(callbacks);
  }

  getLiveBridgeStatus(): BandLiveBridgeStatus {
    return { ...this.liveStatus };
  }

  connectLiveBridge(config: BandLiveBridgeConfig): void {
    this.liveClient.connect(config);
  }

  disconnectLiveBridge(): void {
    this.liveClient.disconnect();
  }

  getSnapshot(): BandSnapshotLite {
    return this.liteSnapshot;
  }

  getNowMs(): number {
    return this.nowMs;
  }

  getStatus(): BandBridgeStatus {
    return {
      connected: this.connected,
      runtime: 'desktop_simulator',
      lastSyncAt: this.lastSyncAt,
      lastError: this.lastError,
    };
  }

  setConnected(next: boolean): void {
    this.connected = next;
    this.lastError = next ? undefined : '蓝牙连接已断开';
    if (next) {
      this.requestSync();
      return;
    }
    this.notify();
  }

  fastForwardHours(hours: number): void {
    this.nowMs += Math.round(hours * 3_600_000);
    this.fullSnapshot = settleState(this.fullSnapshot, this.nowMs);
    this.reproject();
  }

  injectDecision(input: DemoDecisionInput): void {
    const decision: PendingDecision = {
      decisionId: input.decisionId,
      source: input.source,
      kind: input.kind,
      riskLevel: input.riskLevel,
      title: input.title,
      summary: input.summary,
      options: input.options,
      createdAt: this.nowMs,
      expiresAt: this.nowMs + 15 * 60_000,
    };
    const nextPending = [
      decision,
      ...this.fullSnapshot.pendingDecisions.filter(
        (d) => d.decisionId !== decision.decisionId
      ),
    ];
    this.fullSnapshot = {
      ...this.fullSnapshot,
      pendingDecisions: nextPending,
    };
    this.reproject();
  }

  toggleVoicePreview(): void {
    const active = this.fullSnapshot.voice.status !== 'idle';
    this.fullSnapshot = {
      ...this.fullSnapshot,
      voice: active
        ? {
            status: 'idle',
            route: 'mac_mic',
            silentSubtitleOnly: true,
            updatedAt: this.nowMs,
          }
        : {
            status: 'speaking',
            route: 'mac_mic',
            silentSubtitleOnly: true,
            replyText: '已收到，Mac 正在继续跑测试，稍后推给你拍板。',
            updatedAt: this.nowMs,
          },
    };
    this.reproject();
  }

  reset(): void {
    const fresh = Date.now();
    this.nowMs = fresh;
    this.connected = true;
    this.lastError = undefined;
    this.seenMessageIds.clear();
    const base = createInitialSnapshot(fresh);
    this.fullSnapshot = {
      ...base,
      pet: {
        ...base.pet,
        name: '釉丸',
        stage: 'adult',
        level: 16,
        evolutionPath: 0,
        ascensionTier: 1,
      },
      agentBridge: {
        ...base.agentBridge,
        connected: true,
        activeCount: 1,
        currentTaskSummary: '整理小米手环 9 精简快照协议',
        updatedAt: fresh,
      },
    };
    this.reproject();
  }

  requestSync(): void {
    if (!this.connected) return;
    this.lastSyncAt = this.nowMs;
    this.reproject();
  }

  sendAction(action: BandOutboundAction, msgId: string): boolean {
    if (!this.connected) {
      this.lastError = '手机未连接';
      this.notify();
      return false;
    }
    if (this.seenMessageIds.has(msgId)) {
      return true;
    }
    this.seenMessageIds.add(msgId);
    if (this.seenMessageIds.size > 64) {
      const oldest = this.seenMessageIds.values().next().value;
      if (oldest) this.seenMessageIds.delete(oldest);
    }

    if (action.type === 'trigger_voice') {
      if (this.liveClient.isConnected()) {
        this.liveClient.triggerMacVoiceCapture(this.fullSnapshot.pet.name, 4);
      }
      this.fullSnapshot = {
        ...this.fullSnapshot,
        voice: {
          status: 'listening',
          route: 'mac_mic',
          silentSubtitleOnly: true,
          transcript: 'Mac 麦克风正在收音，说完自动整理…',
          updatedAt: this.nowMs,
        },
      };
      this.reproject();
      return true;
    }

    // 服务端/手机侧安全双保险：拒绝极高危来自手环的 approved 回执
    if (action.type === 'resolve_decision') {
      const target = this.fullSnapshot.pendingDecisions.find(
        (item) => item.decisionId === action.resolution.decisionId
      );
      if (
        target &&
        target.riskLevel === 'critical' &&
        action.resolution.outcome === 'approved'
      ) {
        this.lastError = '极高危任务禁止手环直接批准';
        this.notify();
        return false;
      }
      const bandResolution = {
        ...action.resolution,
        resolvedFrom: 'band' as const,
      };
      if (this.liveClient.isConnected()) {
        this.liveClient.sendResolution(bandResolution);
      }
      if (bandResolution.outcome === 'deferred') {
        // 标记稍后回主屏处理，不消除主屏待办，仅给出轻反馈
        this.lastError = undefined;
        this.notify();
        return true;
      }
    }

    this.fullSnapshot = applyAction(this.fullSnapshot, action, this.nowMs);
    this.lastError = undefined;
    this.reproject();
    return true;
  }

  subscribe(listener: BandBridgeListener): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  private reproject(): void {
    this.liteSnapshot = projectBandSnapshot(this.fullSnapshot, this.nowMs);
    this.lastSyncAt = this.nowMs;
    this.notify();
  }

  private notify(): void {
    for (const fn of this.listeners) {
      fn(this.liteSnapshot, this.nowMs);
    }
  }
}
