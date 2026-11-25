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

/** 成年窑变成长路径（0 素釉晨雀 / 1 墨窑守夜枭雀 / 2 金缮晴冠雀 / 3 云团静眠雀） */
export type EvolutionPath = 0 | 1 | 2 | 3;

/** 行为倾向累计：决定成年后自然窑变到哪一条分支 */
export interface PetGrowthTraits {
  careCount: number;
  workCount: number;
  idleHours: number;
}

/** 模块化微型配饰佩戴槽位（head 0~2 / face 0~1 / neck 0~3） */
export interface PetAccessories {
  head: number;
  face: number;
  neck: number;
}

/** 行为倾向默认值（旧存档缺省时补齐） */
export const DEFAULT_GROWTH_TRAITS: PetGrowthTraits = {
  careCount: 0,
  workCount: 0,
  idleHours: 0,
};

/** 配饰佩戴默认值（全部不佩戴） */
export const DEFAULT_ACCESSORIES: PetAccessories = {
  head: 0,
  face: 0,
  neck: 0,
};

/** 各配饰槽位取值上限（与 youwan-rive-spec.md §1.5 严格一致） */
export const ACCESSORY_SLOT_MAX = {
  head: 2,
  face: 1,
  neck: 3,
} as const;

/** 方向 A 极简配饰红线：任意时刻同时佩戴的非零配饰不超过 2 件 */
export const MAX_EQUIPPED_ACCESSORIES = 2;

/** 窑变重塑开启的阶位门槛（LV.20 器灵） */
export const EVOLUTION_SWITCH_MIN_TIER = 2;

/** 阶位晋升等级阈值（LV.15 釉华 / LV.20 器灵 / LV.30 传世） */
export const ASCENSION_TIER_LEVELS = {
  tier1: 15,
  tier2: 20,
  tier3: 30,
} as const;

/** 四条窑变分支中文名称（主屏与背屏共用同一份文案） */
export const EVOLUTION_PATH_LABELS: Record<EvolutionPath, string> = {
  0: '素釉 · 晨雀',
  1: '墨窑 · 守夜枭雀',
  2: '金缮 · 晴冠雀',
  3: '云团 · 静眠雀',
};

/** 阶位等级名称（0 初成 / 1 釉华 / 2 器灵 / 3 传世） */
export const ASCENSION_TIER_LABELS = ['初成', '釉华', '器灵', '传世'] as const;

/** 宠物基础档案 */
export interface PetProfile {
  name: string;
  species: string;
  stage: PetStage;
  level: number;
  exp: number;
  coins: number;
  skinId: string;
  /** 成年窑变路径；缺省按 0（素釉晨雀）处理，完全兼容 M1 旧存档 */
  evolutionPath?: EvolutionPath;
  /** 阶位：0 初成 / 1 LV.15 釉华 / 2 LV.20 器灵 / 3 LV.30 传世 */
  ascensionTier?: number;
  /** 行为倾向累计（careCount 照料 / workCount 伴工拍板 / idleHours 离线挂机小时） */
  growthTraits?: PetGrowthTraits;
  /** 已解锁的窑变图鉴分支（按解锁先后去重） */
  unlockedPaths?: EvolutionPath[];
  /** 模块化微配饰佩戴槽位 */
  accessories?: PetAccessories;
  /** 历史最高单轮连击（非负整数；旧存档缺省按 0 归一化） */
  maxTapCombo?: number;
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
  | { type: 'pet_tap'; comboCount?: number }
  | { type: 'collect_coins' }
  | { type: 'start_activity'; activityType: Exclude<PetActivityType, 'idle'>; label?: string; durationHours?: number }
  | { type: 'cancel_activity' }
  | { type: 'resolve_decision'; resolution: DecisionResolution }
  | { type: 'equip_accessories'; head?: number; face?: number; neck?: number }
  | { type: 'switch_evolution_path'; path: EvolutionPath };
