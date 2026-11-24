/**
 * Pocket Pet 跨端共享数据契约
 * 供主屏 Flutter App、小米 17 Pro 背屏 WebView 以及 Mac 协同桥接服务共同遵循。
 */

/** 宠物成长阶段 */
export type PetStage = 'egg' | 'baby' | 'teen' | 'adult';

/** 宠物当前表现姿态（与 Rive PetStateMachine.mood 数值一一对应） */
export type PetMoodExpression =
  | 'idle'
  | 'happy'
  | 'hungry'
  | 'sleepy'
  | 'sick'
  | 'working'
  | 'waiting_decision'
  | 'listening'
  | 'speaking';

/** Rive PetStateMachine 的 mood 数值映射表 */
export const RIVE_MOOD_INDEX: Record<PetMoodExpression, number> = {
  idle: 0,
  happy: 1,
  hungry: 2,
  sleepy: 3,
  sick: 4,
  working: 5,
  waiting_decision: 6,
  listening: 7,
  speaking: 8,
};

/** Rive PetStateMachine 的 stage 数值映射表 */
export const RIVE_STAGE_INDEX: Record<PetStage, number> = {
  egg: 0,
  baby: 1,
  teen: 2,
  adult: 3,
};

/** 宠物当前挂机日程类型 */
export type PetActivityType = 'idle' | 'working' | 'studying' | 'traveling';

/** 宠物基础档案 */
export interface PetProfile {
  name: string;
  species: string;
  stage: PetStage;
  level: number;
  exp: number;
  coins: number;
  skinId: string;
}

/** 宠物四维养成数值（范围 0-100） */
export interface PetStats {
  hunger: number;
  hygiene: number;
  mood: number;
  health: number;
  isSick: boolean;
}

/** 挂机日程状态（按时间戳结算） */
export interface PetActivity {
  type: PetActivityType;
  label?: string;
  startedAt: number;
  endsAt: number;
}

/** 随机微事件与离线结算游标 */
export interface PetEvents {
  poopCount: number;
  coinDrop: number;
  lastTickAt: number;
}

/** 道具背包 */
export interface PetInventory {
  food: number;
  snack: number;
  medicine: number;
}

/** 决策风险等级：high 需在背屏长按 1s，critical 强制回主屏/电脑 */
export type DecisionRiskLevel = 'low' | 'medium' | 'high' | 'critical';

/** 决策交互类型 */
export type DecisionKind = 'approval' | 'choice';

/** 多选决策中的单个精简选项（背屏建议 label <= 12 字） */
export interface DecisionOption {
  id: string;
  label: string;
  detail?: string;
  recommended?: boolean;
}

/** 待用户拍板的决策任务 */
export interface PendingDecision {
  decisionId: string;
  source: string;
  kind: DecisionKind;
  riskLevel: DecisionRiskLevel;
  title: string;
  summary: string;
  commandPreview?: string;
  diffPreview?: string;
  options?: DecisionOption[];
  createdAt: number;
  expiresAt: number;
}

/** 用户提交给桥接服务的决策回执 */
export interface DecisionResolution {
  decisionId: string;
  outcome: 'approved' | 'denied' | 'selected' | 'deferred';
  selectedOptionId?: string;
  voiceNote?: string;
  resolvedFrom: 'rearscreen' | 'mobile_app' | 'mac';
  resolvedAt: number;
}

/** 语音交互实时状态 */
export interface VoiceState {
  status: 'idle' | 'listening' | 'thinking' | 'speaking';
  route: 'mac_mic' | 'phone_mic';
  silentSubtitleOnly: boolean;
  transcript?: string;
  replyText?: string;
  updatedAt: number;
}

/** Mac Agent 运行态摘要 */
export interface AgentBridgeStatus {
  connected: boolean;
  activeCount: number;
  currentTaskSummary?: string;
  earnedCoinsThisSession: number;
  updatedAt: number;
}

/** 小米背屏机型与孔位安全区校准参数 */
export interface RearScreenCalibration {
  preset: 'mi17pro' | 'mi17promax' | 'custom';
  canvasWidth: number;
  canvasHeight: number;
  cutoutWidth: number;
  cornerRadius: number;
  offsetX: number;
  offsetY: number;
  aodEnabled: boolean;
}

/** 内置小米背屏校准预设 */
export const REAR_SCREEN_PRESETS: Record<'mi17pro' | 'mi17promax', RearScreenCalibration> = {
  mi17pro: {
    preset: 'mi17pro',
    canvasWidth: 904,
    canvasHeight: 572,
    cutoutWidth: 282,
    cornerRadius: 92,
    offsetX: 0,
    offsetY: 0,
    aodEnabled: true,
  },
  mi17promax: {
    preset: 'mi17promax',
    canvasWidth: 976,
    canvasHeight: 596,
    cutoutWidth: 296,
    cornerRadius: 96,
    offsetX: 0,
    offsetY: 0,
    aodEnabled: true,
  },
};

/** 经由自有 ContentProvider 向背屏下发的完整状态快照 */
export interface PocketPetSnapshot {
  schemaVersion: 1;
  pet: PetProfile;
  stats: PetStats;
  expression: PetMoodExpression;
  activity: PetActivity;
  events: PetEvents;
  inventory: PetInventory;
  agentBridge: AgentBridgeStatus;
  pendingDecisions: PendingDecision[];
  voice: VoiceState;
  calibration: RearScreenCalibration;
}

/** 跨端统一用户动作指令（背屏、主屏与模拟器共用） */
export type PetAction =
  | { type: 'feed' }
  | { type: 'snack' }
  | { type: 'clean' }
  | { type: 'medicine' }
  | { type: 'pet_tap' }
  | { type: 'collect_coins' }
  | { type: 'start_activity'; activityType: Exclude<PetActivityType, 'idle'>; label?: string; durationHours?: number }
  | { type: 'cancel_activity' }
  | { type: 'resolve_decision'; resolution: DecisionResolution };
