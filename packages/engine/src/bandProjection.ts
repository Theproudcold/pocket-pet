import {
  BAND_TEXT_LIMITS,
  RIVE_MOOD_INDEX,
  RIVE_STAGE_INDEX,
  type BandDecisionLite,
  type BandDecisionOptionLite,
  type BandSnapshotLite,
  type DecisionRiskLevel,
  type EvolutionPath,
  type PendingDecision,
  type PocketPetSnapshot,
} from '@pocket-pet/protocol';
import { settleState } from './stateMachine.js';

const RISK_PRIORITY: Record<DecisionRiskLevel, number> = {
  critical: 3,
  high: 2,
  medium: 1,
  low: 0,
};

/**
 * 按 Unicode 码点安全截断文本，确保 TS 与 Dart 双端在中文与多字节符号下输出 100% 一致。
 */
export function truncateCodePoints(raw: string, maxLen: number): string {
  const trimmed = raw.trim();
  const points = Array.from(trimmed);
  if (points.length <= maxLen) return trimmed;
  if (maxLen <= 1) return '…';
  return `${points.slice(0, maxLen - 1).join('')}…`;
}

function compareDecisionsForBand(a: PendingDecision, b: PendingDecision): number {
  const riskDiff = RISK_PRIORITY[b.riskLevel] - RISK_PRIORITY[a.riskLevel];
  if (riskDiff !== 0) return riskDiff;
  if (a.createdAt !== b.createdAt) return a.createdAt - b.createdAt;
  if (a.decisionId < b.decisionId) return -1;
  if (a.decisionId > b.decisionId) return 1;
  return 0;
}

function projectDecision(decision: PendingDecision): BandDecisionLite {
  const projected: BandDecisionLite = {
    id: decision.decisionId,
    src: truncateCodePoints(decision.source, BAND_TEXT_LIMITS.decisionSource),
    kind: decision.kind,
    risk: decision.riskLevel,
    title: truncateCodePoints(decision.title, BAND_TEXT_LIMITS.decisionTitle),
    summary: truncateCodePoints(decision.summary, BAND_TEXT_LIMITS.decisionSummary),
    expAt: Math.round(decision.expiresAt),
  };

  if (decision.kind === 'choice' && decision.options && decision.options.length > 0) {
    const options: BandDecisionOptionLite[] = decision.options
      .slice(0, BAND_TEXT_LIMITS.maxOptions)
      .map((opt) => {
        const entry: BandDecisionOptionLite = {
          id: opt.id,
          label: truncateCodePoints(opt.label, BAND_TEXT_LIMITS.optionLabel),
        };
        if (opt.recommended === true) {
          entry.rec = true;
        }
        return entry;
      });
    projected.options = options;
  }

  return projected;
}

/**
 * 纯函数：将权威快照先结算至 nowMs，再投影为适合小米手环 Interconnect 传输的精简快照（≤ 1.2 KB）。
 * 严禁包含明信片列表、commandPreview、diffPreview 或背屏校准参数。
 */
export function projectBandSnapshot(
  snapshot: PocketPetSnapshot,
  nowMs: number
): BandSnapshotLite {
  const settled = settleState(snapshot, nowMs);
  const activeDecisions = settled.pendingDecisions
    .filter((item) => item.expiresAt > nowMs)
    .sort(compareDecisionsForBand);

  const rawStage = RIVE_STAGE_INDEX[settled.pet.stage] ?? 0;
  const rawMood = RIVE_MOOD_INDEX[settled.expression] ?? 0;
  const rawPath = settled.pet.evolutionPath ?? 0;
  const path = (rawPath >= 0 && rawPath <= 3 ? Math.round(rawPath) : 0) as EvolutionPath;
  const tier = Math.max(0, Math.min(3, Math.round(settled.pet.ascensionTier ?? 0)));

  const agentTaskRaw = settled.agentBridge.currentTaskSummary?.trim() ?? '';
  const agent: BandSnapshotLite['agent'] = {
    on: settled.agentBridge.connected,
    cnt: Math.max(0, Math.round(settled.agentBridge.activeCount)),
  };
  if (agentTaskRaw.length > 0) {
    agent.task = truncateCodePoints(agentTaskRaw, BAND_TEXT_LIMITS.agentTask);
  }

  const rawSub =
    settled.voice.replyText?.trim() || settled.voice.transcript?.trim() || '';
  const voice: BandSnapshotLite['voice'] = {
    st: settled.voice.status,
    at: Math.round(settled.voice.updatedAt),
  };
  if (rawSub.length > 0) {
    voice.sub = truncateCodePoints(rawSub, BAND_TEXT_LIMITS.voiceSubtitle);
  }

  const rev = Math.max(
    Math.round(settled.events.lastTickAt),
    Math.round(settled.agentBridge.updatedAt),
    Math.round(settled.voice.updatedAt)
  );

  const lite: BandSnapshotLite = {
    v: 1,
    rev,
    ts: Math.round(settled.events.lastTickAt),
    pet: {
      name: truncateCodePoints(settled.pet.name, BAND_TEXT_LIMITS.petName),
      stage: rawStage as 0 | 1 | 2 | 3,
      mood: rawMood as 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8,
      path,
      tier,
      lv: Math.max(1, Math.round(settled.pet.level)),
      coins: Math.max(0, Math.round(settled.pet.coins)),
      sick: settled.stats.isSick,
    },
    stats: {
      h: Math.round(settled.stats.hunger),
      c: Math.round(settled.stats.hygiene),
      m: Math.round(settled.stats.mood),
      hp: Math.round(settled.stats.health),
    },
    inv: {
      food: Math.max(0, Math.round(settled.inventory.food)),
      med: Math.max(0, Math.round(settled.inventory.medicine)),
    },
    act: {
      type: settled.activity.type,
      endsAt: Math.round(settled.activity.endsAt),
    },
    agent,
    pendingCount: activeDecisions.length,
    voice,
  };

  const firstDecision = activeDecisions[0];
  if (firstDecision) {
    lite.topDecision = projectDecision(firstDecision);
  }

  return lite;
}
