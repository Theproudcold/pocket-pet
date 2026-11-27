import type { BandDecisionLite, BandOutboundAction, BandSnapshotLite } from '@pocket-pet/protocol';

export const HIGH_RISK_ARM_TTL_MS: number;

export interface BandStoreState {
  snapshot: BandSnapshotLite;
  topDecision: BandDecisionLite | null;
  connected: boolean;
  lastSyncAt: number;
  lastError: string;
  lastAckMessage: string;
  highRiskArm: { decisionId: string; armedAt: number; expiresAt: number } | null;
  spritePath: string;
  statusText: string;
}

export interface BandStore {
  getState(): BandStoreState;
  subscribe(fn: (state: BandStoreState) => void): () => void;
  requestSync(force?: boolean): boolean;
  sendAction(action: BandOutboundAction): { allowed: boolean; reason?: string };
  armHighRisk(
    decision: BandDecisionLite | null
  ): { decisionId: string; armedAt: number; expiresAt: number } | null;
  resetHighRiskArm(): void;
  onHide(): void;
  submitDecision(
    outcome: 'approved' | 'denied' | 'selected' | 'deferred',
    selectedOptionId?: string
  ): { allowed: boolean; reason?: string };
  handleInboundMessage(raw: unknown): void;
}

export function createDefaultBandSnapshot(nowMs?: number): BandSnapshotLite;
export function resolveSpritePath(snapshot: {
  pet?: { stage?: number; mood?: number; sick?: boolean };
  voice?: { st?: string };
}): string;
export function resolveStatusText(snapshot: BandSnapshotLite, nowMs?: number): string;
export function getActiveTopDecision(
  snapshot: BandSnapshotLite,
  nowMs?: number
): BandDecisionLite | null;
export function createBandStore(
  connect: {
    onopen?: () => void;
    onclose?: () => void;
    onerror?: (err: unknown) => void;
    onmessage?: (packet: { data?: string | Record<string, unknown> }) => void;
    getReadyState?: (opts: {
      success?: (res: { status?: number; data?: { status?: number } }) => void;
      fail?: (err?: unknown, code?: number) => void;
    }) => void;
    send: (opts: {
      data: Record<string, unknown> | string;
      success?: () => void;
      fail?: (data: unknown, code?: number) => void;
    }) => void;
  },
  nowProvider?: () => number
): BandStore;
