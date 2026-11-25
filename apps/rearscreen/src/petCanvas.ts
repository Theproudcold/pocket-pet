import { RIVE_MOOD_INDEX, RIVE_STAGE_INDEX, type PetMoodExpression, type PetStage } from '@pocket-pet/protocol';

/**
 * 与 docs/TECH_STACK.md 与 design/pet-concepts/youwan-rive-spec.md 严格一致的
 * Rive PetStateMachine Inputs 契约（釉丸 Youwan · 瓷釉银喉团雀）。
 */
export interface PetStateMachineInputs {
  mood: number;
  stage: number;
  isDarkCanvas: boolean;
  isAod: boolean;
  lookX: number;
  lookY: number;
  /** 窑变路径 0~3（仅成年阶段生效），与主屏 evolutionPath 同源 */
  evolutionPath: number;
  /** 阶位 0~3（初成 / 釉华 / 器灵 / 传世），仅驱动克制光韵 */
  ascensionTier: number;
  /** 模块化微配饰槽位：head 0~2 / face 0~1 / neck 0~3 */
  accHead: number;
  accFace: number;
  accNeck: number;
}

/** 整数区间钳位（与 TS/Dart 状态机 clampInt 语义一致，避免越界值直接进入 DOM） */
function clampInt(value: number | undefined, min: number, max: number): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) return min;
  return Math.min(max, Math.max(min, Math.round(value)));
}

/** 背屏宠物可触发的丰富短时动作类型 */
export type PetReactionKind =
  | 'headpat'
  | 'cheek_left'
  | 'cheek_right'
  | 'belly'
  | 'hop'
  | 'spin'
  | 'purr'
  | 'toss'
  | 'feed'
  | 'clean'
  | 'coin';

/** 交互瞬间临时表情覆盖（不修改权威状态机，定时柔和恢复） */
export type PetFaceOverride = 'happy_squint' | 'shy' | 'wow' | 'purr' | 'chomp' | null;

const REACTION_CLASSES: Record<PetReactionKind, string> = {
  headpat: 'anim-headpat',
  cheek_left: 'anim-cheek-left',
  cheek_right: 'anim-cheek-right',
  belly: 'anim-belly',
  hop: 'anim-hop',
  spin: 'anim-spin',
  purr: 'anim-purr',
  toss: 'anim-toss',
  feed: 'anim-feed',
  clean: 'anim-clean',
  coin: 'anim-coin',
};

const REACTION_DURATION_MS: Record<PetReactionKind, number> = {
  headpat: 620,
  cheek_left: 560,
  cheek_right: 560,
  belly: 620,
  hop: 700,
  spin: 820,
  purr: 860,
  toss: 760,
  feed: 680,
  clean: 700,
  coin: 660,
};

const ALL_REACTION_CLASS_NAMES = Object.values(REACTION_CLASSES);

export function buildRiveInputs(params: {
  expression: PetMoodExpression;
  stage: PetStage;
  isDarkCanvas: boolean;
  isAod: boolean;
  lookX?: number;
  lookY?: number;
  evolutionPath?: number;
  ascensionTier?: number;
  accessories?: { head?: number; face?: number; neck?: number };
}): PetStateMachineInputs {
  return {
    mood: RIVE_MOOD_INDEX[params.expression],
    stage: RIVE_STAGE_INDEX[params.stage],
    isDarkCanvas: params.isDarkCanvas,
    isAod: params.isAod,
    lookX: params.lookX ?? 0,
    lookY: params.lookY ?? 0,
    evolutionPath: clampInt(params.evolutionPath, 0, 3),
    ascensionTier: clampInt(params.ascensionTier, 0, 3),
    accHead: clampInt(params.accessories?.head, 0, 2),
    accFace: clampInt(params.accessories?.face, 0, 1),
    accNeck: clampInt(params.accessories?.neck, 0, 3),
  };
}

interface AdultPalette {
  body: readonly [string, string, string, string];
  wing: readonly [string, string, string];
  tail: readonly [string, string];
  isInk: boolean;
}

/** 四条窑变分支在纯黑 OLED 上的材质色阶（与 docs/DESIGN_SYSTEM.md 暖琥珀体系一致，不加高饱和色） */
const ADULT_PALETTES: Record<number, AdultPalette> = {
  0: {
    body: ['#FFFFFF', '#EFEAE1', '#BEB5A8', '#746B60'],
    wing: ['#F4EFE6', '#C8BFB2', '#7D7469'],
    tail: ['#C8BFB2', '#696158'],
    isInk: false,
  },
  1: {
    body: ['#F7F4EE', '#DBD5CC', '#9B9389', '#5A544E'],
    wing: ['#9A938B', '#5D5751', '#2D2A27'],
    tail: ['#9A938B', '#2D2A27'],
    isInk: true,
  },
  2: {
    body: ['#FFFBF2', '#F1E4CF', '#C6B194', '#82705A'],
    wing: ['#F1E4CF', '#C6B194', '#82705A'],
    tail: ['#E9D8C0', '#82705A'],
    isInk: false,
  },
  3: {
    body: ['#FFFFFF', '#ECEAE4', '#BCB8B0', '#76726B'],
    wing: ['#F4EFE6', '#C8BFB2', '#7D7469'],
    tail: ['#C8BFB2', '#696158'],
    isInk: false,
  },
};

/**
 * 釉丸（Youwan · 瓷釉银喉团雀）定稿背屏渲染器
 * 严格遵循 design/pet-concepts/youwan-rive-spec.md 双底光影 Tokens、4 成长阶段、9 表情与 4.2% 亮像素 AOD 线稿规范。
 */
export class PlaceholderPetRenderer {
  private container: HTMLElement;
  private inputs: PetStateMachineInputs;
  private expression: PetMoodExpression = 'idle';
  private faceOverride: PetFaceOverride = null;
  private reactionTimeoutId: number | null = null;

  constructor(
    container: HTMLElement,
    initial: PetStateMachineInputs,
    expression: PetMoodExpression = 'idle',
    faceOverride: PetFaceOverride = null,
  ) {
    this.container = container;
    this.inputs = initial;
    this.expression = expression;
    this.faceOverride = faceOverride;
    this.render();
  }

  update(
    expression: PetMoodExpression,
    inputs: PetStateMachineInputs,
    faceOverride: PetFaceOverride = null,
  ): void {
    this.expression = expression;
    this.inputs = inputs;
    this.faceOverride = faceOverride;
    this.render();
  }

  /** 仅微调 2.5D 脸部视差组（Face_LookRig），60fps 跟手不触发整棵 DOM 重建 */
  setLook(lookX: number, lookY: number): void {
    this.inputs.lookX = lookX;
    this.inputs.lookY = lookY;
    const eyesGroup = this.container.querySelector('#petEyes') as SVGGElement | null;
    if (!eyesGroup) return;
    const dx = Math.max(-7, Math.min(7, lookX * 0.07));
    const dy = Math.max(-4.5, Math.min(4.5, lookY * 0.045));
    eyesGroup.setAttribute('transform', `translate(${dx.toFixed(1)}, ${dy.toFixed(1)})`);
  }

  /** 触发背屏丰富物理动画（摸头、戳脸、弹肚、撒娇跳、转圈、蹭蹭、抛起、喂食、清洁等） */
  triggerReaction(kind: PetReactionKind): void {
    const svg = this.container.querySelector('.pet-figure');
    if (!svg) return;
    svg.classList.remove(...ALL_REACTION_CLASS_NAMES);
    void (svg as HTMLElement).offsetWidth;
    const cls = REACTION_CLASSES[kind];
    svg.classList.add(cls);

    if (this.reactionTimeoutId !== null) {
      window.clearTimeout(this.reactionTimeoutId);
    }
    this.reactionTimeoutId = window.setTimeout(() => {
      svg.classList.remove(cls);
      this.reactionTimeoutId = null;
    }, REACTION_DURATION_MS[kind]);
  }

  triggerPulse(kind: 'tap' | 'feed'): void {
    this.triggerReaction(kind === 'feed' ? 'feed' : 'belly');
  }

  private render(): void {
    if (this.inputs.isAod) {
      this.container.innerHTML = this.renderAodLineArt();
      return;
    }

    if (this.inputs.stage === 0) {
      this.container.innerHTML = this.renderEggStage();
      return;
    }

    const eyeDx = Math.max(-7, Math.min(7, this.inputs.lookX * 0.07));
    const eyeDy = Math.max(-4.5, Math.min(4.5, this.inputs.lookY * 0.045));
    const tiltDeg =
      this.expression === 'waiting_decision'
        ? 10
        : this.expression === 'listening'
          ? -7
          : this.expression === 'sick'
            ? 4
            : 0;
    const scaleByStage = this.inputs.stage === 1 ? 0.86 : this.inputs.stage === 2 ? 0.94 : 1.0;
    const isSick = this.expression === 'sick';
    const isAgentActive =
      this.expression === 'working' ||
      this.expression === 'waiting_decision' ||
      this.expression === 'listening' ||
      this.expression === 'speaking';
    const blushOpacity =
      this.faceOverride === 'shy' || this.faceOverride === 'purr'
        ? '0.62'
        : this.faceOverride === 'happy_squint' || this.expression === 'happy'
          ? '0.48'
          : '0.34';
    const bodyAnimClass = isSick ? 'pet-breathe pet-sick-shiver' : 'pet-breathe';

    // 根据情绪与阶段选择翅膀与羽冠形态（与 youwan-spec-v1.html 保持几何一致）
    const leftWingPath =
      this.expression === 'happy' || this.faceOverride === 'happy_squint'
        ? 'M -45 -8 C -72 -16 -76 8 -54 20 C -44 24 -36 12 -38 0 Z'
        : isSick
          ? 'M -42 -2 C -54 12 -46 34 -26 32 C -20 30 -24 14 -32 4 Z'
          : this.inputs.stage === 1
            ? 'M -46 2 C -58 10 -56 26 -42 28 Z'
            : 'M -47 -6 C -64 4 -64 30 -44 34 C -36 34 -34 18 -38 4 Z';

    const rightWingPath =
      this.expression === 'happy' || this.faceOverride === 'happy_squint'
        ? 'M 45 -8 C 72 -16 76 8 54 20 C 44 24 36 12 38 0 Z'
        : this.expression === 'waiting_decision' || this.expression === 'speaking'
          ? 'M 46 -8 C 68 -12 72 10 52 22 C 42 26 36 14 38 2 Z'
          : isSick
            ? 'M 42 -2 C 54 12 46 34 26 32 C 20 30 24 14 32 4 Z'
            : this.inputs.stage === 1
              ? 'M 46 2 C 58 10 56 26 42 28 Z'
              : 'M 47 -6 C 64 4 64 30 44 34 C 36 34 34 18 38 4 Z';

    const tailHtml =
      this.inputs.stage === 1
        ? ''
        : this.inputs.stage === 2
          ? '<g class="pet-tail"><path d="M 38 24 C 54 20 60 10 54 4 C 46 0 38 10 32 16 Z" fill="url(#ywTail)"/></g>'
          : '<g class="pet-tail"><path d="M 38 22 C 62 18 72 4 64 -4 C 55 -10 42 4 32 10 Z" fill="url(#ywTail)"/></g>';

    // 成年阶段启用窑变路径外观（未成年前保持素釉线稿）
    const path = this.inputs.stage >= 3 ? this.inputs.evolutionPath : 0;
    const adultPalette = ADULT_PALETTES[path] ?? ADULT_PALETTES[0]!;
    const bodyStops = isSick
      ? ['#EFEFED', '#D4D2CE', '#9F9D98', '#64625E']
      : adultPalette.body;
    const wingStops = isSick
      ? ['#F4EFE6', '#C8BFB2', '#7D7469']
      : adultPalette.wing;
    const tailStops = isSick
      ? ['#C8BFB2', '#696158']
      : adultPalette.tail;
    const renderStops = (colors: readonly string[], offsets: readonly number[]): string =>
      colors
        .map((color, index) => `<stop offset="${offsets[index]}%" stop-color="${color}"/>`)
        .join('');

    const tuftHtml =
      this.inputs.stage === 1
        ? ''
        : this.inputs.stage === 2
          ? '<g class="pet-tuft"><path d="M -6 -52 C -10 -66 4 -68 5 -52 Z" fill="url(#ywBody)"/></g>'
          : this.inputs.stage >= 3
            ? this.renderAdultHeadpiece(path)
            : '<g class="pet-tuft"><path d="M -9 -52 C -15 -69 -1 -73 4 -58 C 10 -68 19 -62 12 -50 Z" fill="url(#ywBody)"/></g>';

    const adultChestHtml =
      this.inputs.stage >= 3 ? this.renderAdultChest(path) : '';
    const ascensionAuraHtml =
      this.inputs.stage >= 3 ? this.renderAscensionAura(this.inputs.ascensionTier) : '';
    const accessoriesHtml =
      this.inputs.stage >= 3 ? this.renderAccessories() : '';
    const bodyPath =
      path === 3
        ? 'M -62 8 C -62 -30 -36 -48 0 -48 C 36 -48 62 -30 62 8 C 62 40 38 50 0 50 C -38 50 -62 40 -62 8 Z'
        : 'M -56 4 C -56 -38 -32 -56 0 -56 C 32 -56 56 -38 56 4 C 56 40 34 54 0 54 C -34 54 -56 40 -56 4 Z';

    this.container.innerHTML = `
      <svg class="pet-figure" viewBox="-108 -114 216 206" width="286" height="286" aria-label="釉丸 Youwan 瓷釉银喉团雀">
        <defs>
          <radialGradient id="ywBody" cx="32%" cy="21%" r="76%">
            ${renderStops(bodyStops, [0, 44, 78, 100])}
          </radialGradient>
          <radialGradient id="ywWing" cx="32%" cy="24%" r="76%">
            ${renderStops(wingStops, [0, 65, 100])}
          </radialGradient>
          <radialGradient id="ywTail" cx="30%" cy="30%" r="76%">
            ${renderStops(tailStops, [0, 100])}
          </radialGradient>
          <radialGradient id="ywEye" cx="34%" cy="28%" r="68%">
            <stop offset="0%" stop-color="#45403D"/>
            <stop offset="55%" stop-color="#171514"/>
            <stop offset="100%" stop-color="#060505"/>
          </radialGradient>
          <radialGradient id="ywBeak" cx="32%" cy="28%" r="70%">
            <stop offset="0%" stop-color="#F9C98E"/>
            <stop offset="52%" stop-color="#D97736"/>
            <stop offset="100%" stop-color="#9A4B19"/>
          </radialGradient>
          <radialGradient id="ywOrb" cx="32%" cy="26%" r="72%">
            <stop offset="0%" stop-color="#FDE3BC"/>
            <stop offset="48%" stop-color="#E3853C"/>
            <stop offset="100%" stop-color="#A14B16"/>
          </radialGradient>
          <radialGradient id="ywOrbGlow" cx="50%" cy="50%" r="50%">
            <stop offset="0%" stop-color="#E58B42" stop-opacity="0.46"/>
            <stop offset="58%" stop-color="#D97736" stop-opacity="0.14"/>
            <stop offset="100%" stop-color="#D97736" stop-opacity="0"/>
          </radialGradient>
          <radialGradient id="ywBlush" cx="50%" cy="50%" r="50%">
            <stop offset="0%" stop-color="#E48A70" stop-opacity="${blushOpacity}"/>
            <stop offset="100%" stop-color="#E48A70" stop-opacity="0"/>
          </radialGradient>
          <radialGradient id="ywFloor" cx="50%" cy="50%" r="50%">
            <stop offset="0%" stop-color="#E39D63" stop-opacity="0.24"/>
            <stop offset="65%" stop-color="#D97736" stop-opacity="0.06"/>
            <stop offset="100%" stop-color="#000000" stop-opacity="0"/>
          </radialGradient>
        </defs>

        <!-- 底部暖琥珀漫反射光斑 -->
        <ellipse class="pet-floor-shadow" cx="0" cy="64" rx="64" ry="12" fill="url(#ywFloor)"/>

        <g transform="translate(0, 6) rotate(${tiltDeg}) scale(${(scaleByStage * 1.18).toFixed(2)})">
          <g class="${bodyAnimClass}">
            ${isAgentActive ? this.renderAmberSignalOrb() : ''}
            ${ascensionAuraHtml}
            ${tailHtml}

            <!-- 温润小爪 -->
            <ellipse cx="-16" cy="52" rx="7.2" ry="3.8" fill="#9E958A"/>
            <ellipse cx="16" cy="52" rx="7.2" ry="3.8" fill="#9E958A"/>

            ${tuftHtml}

            <!-- 白瓷微梨形团雀主身（云团分支更圆扁软糯） -->
            <path d="${bodyPath}" fill="url(#ywBody)"/>

            ${isAgentActive ? '<ellipse cx="1" cy="-49" rx="22" ry="7.5" fill="#F2A45E" fill-opacity="0.28"/>' : ''}

            <!-- isDarkCanvas=true 顶弧轮廓光（保证纯黑 OLED 上雕塑边界清晰） -->
            <path d="M -53 -6 C -51 -38 -29 -54 0 -54 C 24 -54 44 -42 51 -20" fill="none" stroke="#FFF6EA" stroke-opacity="0.38" stroke-width="2" stroke-linecap="round"/>
            <ellipse cx="-18" cy="-35" rx="22" ry="8" fill="#FFFFFF" fill-opacity="0.54" transform="rotate(-16 -18 -35)"/>

            <!-- 左右短翼（支持轻拍/开心微扑） -->
            <g class="pet-wing pet-wing-left">
              <path d="${leftWingPath}" fill="url(#ywWing)"/>
            </g>
            <g class="pet-wing pet-wing-right">
              <path d="${rightWingPath}" fill="url(#ywWing)"/>
            </g>

            <!-- 腮红 -->
            <ellipse class="pet-blush" cx="-30" cy="4" rx="12" ry="7.5" fill="url(#ywBlush)"/>
            <ellipse class="pet-blush" cx="30" cy="4" rx="12" ry="7.5" fill="url(#ywBlush)"/>

            ${this.renderFace(eyeDx, eyeDy)}
            ${adultChestHtml}
            ${accessoriesHtml}
          </g>
        </g>
      </svg>
    `;
  }

  /** stage=0：暖釉瓷蛋（裂纹透出暖琥珀微光） */
  private renderEggStage(): string {
    return `
      <svg class="pet-figure" viewBox="-108 -114 216 206" width="286" height="286" aria-label="釉丸 暖釉瓷蛋">
        <defs>
          <radialGradient id="ywEggBody" cx="32%" cy="22%" r="76%">
            <stop offset="0%" stop-color="#FFFFFF"/>
            <stop offset="46%" stop-color="#EFEAE1"/>
            <stop offset="80%" stop-color="#BEB5A8"/>
            <stop offset="100%" stop-color="#746B60"/>
          </radialGradient>
          <radialGradient id="ywEggGlow" cx="50%" cy="52%" r="50%">
            <stop offset="0%" stop-color="#F4B272" stop-opacity="0.44"/>
            <stop offset="100%" stop-color="#D97736" stop-opacity="0"/>
          </radialGradient>
          <radialGradient id="ywFloor" cx="50%" cy="50%" r="50%">
            <stop offset="0%" stop-color="#E39D63" stop-opacity="0.24"/>
            <stop offset="100%" stop-color="#000000" stop-opacity="0"/>
          </radialGradient>
        </defs>
        <ellipse class="pet-floor-shadow" cx="0" cy="64" rx="52" ry="10" fill="url(#ywFloor)"/>
        <g transform="translate(0, 6) scale(1.42)">
          <g class="pet-breathe">
            <path d="M -30 8 C -30 -24 -16 -42 0 -42 C 16 -42 30 -24 30 8 C 30 30 18 40 0 40 C -18 40 -30 30 -30 8 Z" fill="url(#ywEggBody)"/>
            <path d="M -27 2 C -26 -22 -14 -40 0 -40 C 12 -40 22 -28 26 -12" fill="none" stroke="#FFF6EA" stroke-opacity="0.38" stroke-width="1.6" stroke-linecap="round"/>
            <ellipse cx="-9" cy="-22" rx="10" ry="5" fill="#FFFFFF" fill-opacity="0.65" transform="rotate(-24 -9 -22)"/>
            <circle cx="2" cy="-2" r="18" fill="url(#ywEggGlow)"/>
            <path d="M -14 -4 L -4 -10 L 4 -2 L 15 -9" fill="none" stroke="#D97736" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/>
          </g>
        </g>
      </svg>
    `;
  }

  /** Agent 协同态悬浮暖琥珀微珠（working / waiting_decision / listening / speaking） */
  private renderAmberSignalOrb(): string {
    const pulseRing =
      this.expression === 'waiting_decision' || this.expression === 'listening'
        ? '<circle class="pet-work-dot" cx="2" cy="-84" r="14" fill="none" stroke="#E58B42" stroke-opacity="0.55" stroke-width="1.8"/>'
        : '';
    return `
      <g class="pet-signal-orb">
        <circle cx="2" cy="-84" r="22" fill="url(#ywOrbGlow)"/>
        ${pulseRing}
        <circle class="pet-work-dot" cx="2" cy="-84" r="6.8" fill="url(#ywOrb)"/>
        <ellipse cx="0.2" cy="-86.2" rx="2.1" ry="1.1" fill="#FFF4E2" fill-opacity="0.88" transform="rotate(-20 0.2 -86.2)"/>
      </g>
    `;
  }

  private renderFace(dx: number, dy: number): string {
    const eyeRadius = this.inputs.stage === 1 ? 8.4 : 7.4;

    // 暖琥珀雕塑小喙（支持闭合 / 开心微张 / 饥饿圆口 / 说话开合）
    const renderBeak = (mode: 'normal' | 'happy' | 'open' | 'small') => {
      if (mode === 'open') {
        return `
          <circle cx="0" cy="4" r="6.2" fill="url(#ywBeak)"/>
          <ellipse cx="-1.5" cy="1.8" rx="2" ry="1" fill="#FFE6C4" fill-opacity="0.72"/>
        `;
      }
      if (mode === 'happy') {
        return `
          <path d="M -8 -2 C -4 -7 4 -7 8 -2 C 5.5 6 2.5 8.5 0 8.5 C -2.5 8.5 -5.5 6 -8 -2 Z" fill="url(#ywBeak)"/>
          <ellipse cx="-2" cy="-2.6" rx="2.3" ry="1.1" fill="#FFE6C4" fill-opacity="0.75"/>
        `;
      }
      if (mode === 'small') {
        return `
          <path d="M -6.2 1.2 C -3 -2.2 3 -2.2 6.2 1.2 C 4 6 1.6 7.2 0 7.2 C -1.6 7.2 -4 6 -6.2 1.2 Z" fill="url(#ywBeak)" opacity="0.85"/>
        `;
      }
      return `
        <path d="M -7.5 -1.5 C -4 -6 4 -6 7.5 -1.5 C 5 4.8 2 6.8 0 6.8 C -2 6.8 -5 4.8 -7.5 -1.5 Z" fill="url(#ywBeak)"/>
        <ellipse cx="-2" cy="-2.2" rx="2.3" ry="1.1" fill="#FFE6C4" fill-opacity="0.75"/>
      `;
    };

    if (this.faceOverride === 'purr') {
      return `
        <g id="petEyes" transform="translate(${(dx * 0.4).toFixed(1)}, ${(dy * 0.4).toFixed(1)})">
          <path d="M -30 -5 Q -21 -13 -12 -5" fill="none" stroke="#262220" stroke-width="3.2" stroke-linecap="round"/>
          <path d="M 12 -5 Q 21 -13 30 -5" fill="none" stroke="#262220" stroke-width="3.2" stroke-linecap="round"/>
          ${renderBeak('happy')}
        </g>
      `;
    }

    if (this.faceOverride === 'happy_squint' || this.expression === 'happy') {
      return `
        <g id="petEyes" transform="translate(${(dx * 0.4).toFixed(1)}, ${(dy * 0.4).toFixed(1)})">
          <path d="M -29 -4 Q -21 -12 -13 -4" fill="none" stroke="#262220" stroke-width="3.2" stroke-linecap="round"/>
          <path d="M 13 -4 Q 21 -12 29 -4" fill="none" stroke="#262220" stroke-width="3.2" stroke-linecap="round"/>
          ${renderBeak('happy')}
        </g>
      `;
    }

    if (this.faceOverride === 'shy') {
      return `
        <g id="petEyes" transform="translate(${dx.toFixed(1)}, ${dy.toFixed(1)})">
          <path d="M -28 -9 L -16 -5 L -28 -1" fill="none" stroke="#262220" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"/>
          <path d="M 28 -9 L 16 -5 L 28 -1" fill="none" stroke="#262220" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"/>
          ${renderBeak('small')}
        </g>
      `;
    }

    if (this.faceOverride === 'wow') {
      return `
        <g id="petEyes" transform="translate(${dx.toFixed(1)}, ${dy.toFixed(1)})">
          <circle cx="-21" cy="-6" r="8.8" fill="url(#ywEye)"/>
          <circle cx="-23.6" cy="-9" r="3.1" fill="#FFFFFF" fill-opacity="0.96"/>
          <circle cx="-18.5" cy="-3.2" r="1.2" fill="#FFFFFF" fill-opacity="0.58"/>
          <circle cx="21" cy="-6" r="8.8" fill="url(#ywEye)"/>
          <circle cx="18.4" cy="-9" r="3.1" fill="#FFFFFF" fill-opacity="0.96"/>
          <circle cx="23.5" cy="-3.2" r="1.2" fill="#FFFFFF" fill-opacity="0.58"/>
          ${renderBeak('open')}
        </g>
      `;
    }

    if (this.faceOverride === 'chomp') {
      return `
        <g id="petEyes" transform="translate(${(dx * 0.4).toFixed(1)}, ${(dy * 0.4).toFixed(1)})">
          <path d="M -29 -5 Q -21 -11 -13 -5" fill="none" stroke="#262220" stroke-width="3" stroke-linecap="round"/>
          <path d="M 13 -5 Q 21 -11 29 -5" fill="none" stroke="#262220" stroke-width="3" stroke-linecap="round"/>
          ${renderBeak('open')}
        </g>
      `;
    }

    if (this.expression === 'sleepy') {
      return `
        <g id="petEyes">
          <path d="M -29 -6 Q -21 -1 -13 -6" fill="none" stroke="#262220" stroke-width="2.8" stroke-linecap="round"/>
          <path d="M 13 -6 Q 21 -1 29 -6" fill="none" stroke="#262220" stroke-width="2.8" stroke-linecap="round"/>
          ${renderBeak('small')}
        </g>
      `;
    }

    if (this.expression === 'sick') {
      return `
        <g id="petEyes">
          <path d="M -26 -10 L -16 -2 M -16 -10 L -26 -2" stroke="#3c342e" stroke-width="2.6" stroke-linecap="round"/>
          <path d="M 16 -10 L 26 -2 M 26 -10 L 16 -2" stroke="#3c342e" stroke-width="2.6" stroke-linecap="round"/>
          ${renderBeak('small')}
        </g>
      `;
    }

    const beakMode =
      this.expression === 'hungry' || this.expression === 'speaking' ? 'open' : 'normal';

    return `
      <g id="petEyes" transform="translate(${dx.toFixed(1)}, ${dy.toFixed(1)})">
        <g class="pet-eyes-blink">
          <circle cx="-21" cy="-6" r="${eyeRadius}" fill="url(#ywEye)"/>
          <circle cx="-23.4" cy="-8.6" r="2.5" fill="#FFFFFF" fill-opacity="0.95"/>
          <circle cx="-18.8" cy="-3.6" r="0.95" fill="#FFFFFF" fill-opacity="0.5"/>
          <circle cx="21" cy="-6" r="${eyeRadius}" fill="url(#ywEye)"/>
          <circle cx="18.6" cy="-8.6" r="2.5" fill="#FFFFFF" fill-opacity="0.95"/>
          <circle cx="23.2" cy="-3.6" r="0.95" fill="#FFFFFF" fill-opacity="0.5"/>
        </g>
        ${renderBeak(beakMode)}
      </g>
    `;
  }

  /** 成年头饰：双簇羽冠 / 雕塑枭耳 + 星环 / 三瓣晴冠 / 柔卷云朵呆毛 */
  private renderAdultHeadpiece(path: number): string {
    switch (path) {
      case 1:
        return `
          <g class="pet-owl-ears">
            <path d="M -42 -30 C -49 -60 -32 -67 -16 -46 Z" fill="url(#ywWing)"/>
            <path d="M 42 -30 C 49 -60 32 -67 16 -46 Z" fill="url(#ywWing)"/>
            <path d="M -36 -40 C -40 -54 -33 -58 -26 -48" fill="none" stroke="#E58B42" stroke-opacity="0.55" stroke-width="1.4" stroke-linecap="round"/>
            <path d="M 36 -40 C 40 -54 33 -58 26 -48" fill="none" stroke="#E58B42" stroke-opacity="0.55" stroke-width="1.4" stroke-linecap="round"/>
          </g>
          <g class="pet-star-halo">
            <circle cx="2" cy="-80" r="10.5" fill="none" stroke="#D97736" stroke-opacity="0.6" stroke-width="1.5"/>
            <circle class="pet-halo-dust" cx="2" cy="-90.5" r="1.15" fill="#F3C38E" fill-opacity="0.9"/>
            <circle cx="2" cy="-80" r="4.4" fill="url(#ywOrb)"/>
          </g>
        `;
      case 2:
        return `
          <g class="pet-crown">
            <path d="M -16 -49 C -26 -68 -10 -74 -2 -56 C 0 -76 12 -75 10 -56 C 20 -70 30 -62 18 -48 Z" fill="url(#ywBody)"/>
            <circle cx="4" cy="-70" r="3.4" fill="url(#ywOrb)"/>
          </g>
        `;
      case 3:
        return `
          <g class="pet-tuft pet-cloud-tuft">
            <path d="M -12 -46 C -22 -64 4 -68 6 -52 C 12 -58 20 -52 12 -45 Z" fill="url(#ywBody)"/>
          </g>
        `;
      default:
        return `
          <g class="pet-tuft">
            <path d="M -9 -52 C -15 -69 -1 -73 4 -58 C 10 -68 19 -62 12 -50 Z" fill="url(#ywBody)"/>
          </g>
        `;
    }
  }

  /** 成年胸前标记：素釉琥珀微珠 / 金缮釉纹 / 云领 */
  private renderAdultChest(path: number): string {
    if (path === 2) {
      return `
        <path d="M -28 34 Q 0 43 28 34" fill="none" stroke="#E2843C" stroke-opacity="0.86" stroke-width="2.2" stroke-linecap="round"/>
      `;
    }
    if (path === 3) {
      return `
        <path d="M -44 26 Q -22 38 0 32 Q 22 38 44 26" fill="none" stroke="#D2CBC1" stroke-opacity="0.5" stroke-width="7" stroke-linecap="round"/>
      `;
    }
    if (path === 0) {
      return '<g class="pet-amber-gem"><circle cx="0" cy="36" r="5.4" fill="url(#ywOrb)"/></g>';
    }
    return '';
  }

  /** 阶位光韵：釉华 / 器灵 / 传世逐级叠加，纯黑底色上仅用极细暖琥珀描边 */
  private renderAscensionAura(tier: number): string {
    if (tier <= 0) return '';
    const ringCount = tier === 1 ? 1 : tier === 2 ? 2 : 3;
    const rings = Array.from({ length: ringCount }, (_, index) => {
      const radius = 68 + index * 8;
      const opacity = (tier === 1 ? 0.34 : 0.4) * (1 - index * 0.18);
      return `<circle cx="0" cy="-4" r="${radius}" fill="none" stroke="#D97736" stroke-opacity="${opacity.toFixed(2)}" stroke-width="${(1.4 - index * 0.2).toFixed(1)}"/>`;
    }).join('');
    const dustCount = tier >= 3 ? 6 : tier >= 2 ? 4 : 0;
    const dust = Array.from({ length: dustCount }, (_, index) => {
      const angle = (Math.PI * 2 * index) / Math.max(dustCount, 1);
      const x = (Math.cos(angle) * 78).toFixed(1);
      const y = (-4 + Math.sin(angle) * 72).toFixed(1);
      return `<circle class="pet-tier-dust" cx="${x}" cy="${y}" r="${tier >= 3 ? 2 : 1.7}" fill="#F3C38E" fill-opacity="0.82"/>`;
    }).join('');
    return `<g class="pet-ascension-aura">${rings}${dust}</g>`;
  }

  /** 模块化微配饰（仅成年阶段），材质限定拉丝钛金 / 暖燕麦 / 暖琥珀 */
  private renderAccessories(): string {
    const { accHead, accFace, accNeck } = this.inputs;
    const parts: string[] = [];

    if (accNeck === 1) {
      parts.push(`
        <g class="pet-acc-neck">
          <path d="M -34 24 Q 0 36 34 24" fill="none" stroke="#E0D3BE" stroke-width="8" stroke-linecap="round"/>
          <circle cx="20" cy="33" r="4" fill="url(#ywOrb)"/>
        </g>
      `);
    } else if (accNeck === 2) {
      parts.push(`
        <g class="pet-acc-neck">
          <path d="M -16 26 L 0 44 L 16 26" fill="none" stroke="#E8DFD0" stroke-opacity="0.95" stroke-width="1.5" stroke-linecap="round"/>
          <circle cx="0" cy="47" r="3.4" fill="url(#ywOrb)"/>
        </g>
      `);
    } else if (accNeck === 3) {
      parts.push(`
        <g class="pet-acc-neck">
          <path d="M 0 30 L -16 22 L -16 38 Z" fill="#2E2A26"/>
          <path d="M 0 30 L 16 22 L 16 38 Z" fill="#D97736"/>
          <circle cx="0" cy="30" r="2.6" fill="#F3C38E"/>
        </g>
      `);
    }

    if (accHead === 1) {
      parts.push(`
        <g class="pet-acc-head">
          <path d="M -33 -48 Q 0 -76 33 -48" fill="none" stroke="#D9CBB6" stroke-width="3.4" stroke-linecap="round"/>
          <rect x="-44.5" y="-43" width="13" height="18" rx="6" fill="#CBBBA2"/>
          <rect x="31.5" y="-43" width="13" height="18" rx="6" fill="#CBBBA2"/>
          <circle cx="38" cy="-31" r="2.1" fill="#D97736"/>
        </g>
      `);
    } else if (accHead === 2) {
      parts.push(`
        <g class="pet-acc-head">
          <ellipse cx="0" cy="-56" rx="33" ry="13" fill="#DDCFB7" transform="rotate(-6 0 -56)"/>
          <ellipse cx="0" cy="-47" rx="29" ry="4.5" fill="#C9B79B" fill-opacity="0.55" transform="rotate(-6 0 -47)"/>
          <circle cx="0" cy="-71" r="3.2" fill="url(#ywOrb)"/>
        </g>
      `);
    }

    if (accFace === 1) {
      parts.push(`
        <g class="pet-acc-face" fill="none" stroke="#E6D6BC" stroke-opacity="0.92" stroke-width="1.25">
          <circle cx="-21" cy="-6" r="11"/>
          <circle cx="21" cy="-6" r="11"/>
          <path d="M -10 -6 L 10 -6"/>
          <path d="M -32 -7 L -42 -9"/>
          <path d="M 32 -7 L 42 -9"/>
        </g>
      `);
    }

    return parts.join('');
  }

  /** AOD 极细单色睡姿线稿（亮像素占比 ~4.2%，严格低于 8% 防烧屏红线） */
  private renderAodLineArt(): string {
    return `
      <svg class="pet-figure aod-art" viewBox="-56 -56 112 112" width="256" height="256" aria-label="釉丸 AOD 休眠线稿">
        <g fill="none" stroke-linecap="round" stroke-linejoin="round">
          <path d="M -4 -28 C -7 -35 0 -36 2 -30 C 5 -34 10 -31 7 -27" stroke="#B7B0A6" stroke-width="1.3"/>
          <path d="M -32 3 C -32 -19 -18 -29 0 -29 C 18 -29 32 -19 32 3 C 32 22 19 29 0 29 C -19 29 -32 22 -32 3 Z" stroke="#CFC8BE" stroke-width="1.4"/>
          <path d="M 30 11 C 40 9 43 3 38 0 C 35 -2 30 3 28 7" stroke="#9B948B" stroke-width="1.25"/>
          <path d="M -18 -2 Q -13 2 -8 -2" stroke="#CFC8BE" stroke-width="1.35"/>
          <path d="M 8 -2 Q 13 2 18 -2" stroke="#CFC8BE" stroke-width="1.35"/>
          <path d="M -3.5 2.5 L 0 5.8 L 3.5 2.5 Z" stroke="#D97736" stroke-width="1.35"/>
        </g>
      </svg>
    `;
  }
}
