import {
  ACCESSORY_SLOT_MAX,
  RIVE_MOOD_INDEX,
  RIVE_STAGE_INDEX,
  type PetMoodExpression,
  type PetStage,
} from '@pocket-pet/protocol';
import { REAR_PET_BODY_SPRITES } from './assets/petSprites3d.generated.js';
import {
  computeRearAccessoryLayout,
  resolveRearPet3dBodySpec,
  type RearAccessoryLayout,
  type RearPet3dBodySpec,
} from './pet3dSpec.js';
import { renderAodPetLineArt } from './stage/aodArt.js';

/**
 * 与 docs/TECH_STACK.md 及 design/pet-concepts/youwan-rive-spec.md 严格一致的
 * Rive PetStateMachine Inputs 契约（釉丸 Youwan · 3D 棚拍陶瓷银喉团雀）。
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
  /** 模块化服饰与微配饰槽位：head 0~4 / face 0~3 / neck 0~5 */
  accHead: number;
  accFace: number;
  accNeck: number;
}

/** 整数区间钳位（与 TS/Dart 状态机 clampInt 语义一致，避免越界值直接进入 DOM） */
function clampInt(value: number | undefined, min: number, max: number): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) return min;
  return Math.min(max, Math.max(min, Math.round(value)));
}

/** 背屏宠物可触发的丰富短时动作类型（与主屏 PetReactionKind 对齐） */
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
  | 'coin'
  | 'stretch'
  | 'dance'
  | 'roll'
  | 'bow'
  | 'fluff'
  | 'peek';

/** 交互瞬间临时表情覆盖（不修改权威状态机，定时柔和恢复） */
export type PetFaceOverride =
  | 'happy_squint'
  | 'shy'
  | 'wow'
  | 'purr'
  | 'chomp'
  | 'sparkle'
  | 'wink'
  | 'proud'
  | 'drowsy'
  | 'dizzy'
  | 'cozy'
  | null;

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
  stretch: 'anim-stretch',
  dance: 'anim-dance',
  roll: 'anim-roll',
  bow: 'anim-bow',
  fluff: 'anim-fluff',
  peek: 'anim-peek',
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
  stretch: 920,
  dance: 860,
  roll: 840,
  bow: 760,
  fluff: 780,
  peek: 800,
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
    accHead: clampInt(params.accessories?.head, 0, ACCESSORY_SLOT_MAX.head),
    accFace: clampInt(params.accessories?.face, 0, ACCESSORY_SLOT_MAX.face),
    accNeck: clampInt(params.accessories?.neck, 0, ACCESSORY_SLOT_MAX.neck),
  };
}

/**
 * 釉丸（Youwan · 3D 棚拍陶瓷银喉团雀）背屏合成渲染器
 *
 * 与主屏 Flutter（Pet3dBodyLayer + PetAccessoryLayer + MatteCeramicPetPainter）同源：
 * - 非 AOD 模式使用 7 组 3D 棚拍透明 WebP 主体 + 12 件 3D 配饰 + 眼窝 AO 活体五官；
 * - AOD 模式独占 1.4px 极细单色睡姿线稿（不嵌入任何 3D 位图，严守 <8% 亮像素防烧屏红线）。
 */
export class CeramicSvgPetRenderer {
  private container: HTMLElement;
  private inputs: PetStateMachineInputs;
  private expression: PetMoodExpression = 'idle';
  private faceOverride: PetFaceOverride = null;
  private reactionTimeoutId: number | null = null;
  private lastSvgSignature = '';
  private cachedSvgEl: SVGElement | null = null;
  private cachedEyesGroup: SVGGElement | null = null;

  constructor(
    container: HTMLElement,
    initial: PetStateMachineInputs,
    expression: PetMoodExpression = 'idle',
    faceOverride: PetFaceOverride = null,
  ) {
    this.container = container;
    this.inputs = { ...initial };
    this.expression = expression;
    this.faceOverride = faceOverride;
    this.render();
  }

  private buildSvgSignature(
    expression: PetMoodExpression,
    inputs: PetStateMachineInputs,
    faceOverride: PetFaceOverride,
  ): string {
    return [
      expression,
      faceOverride ?? '',
      inputs.stage,
      inputs.isDarkCanvas ? 1 : 0,
      inputs.isAod ? 1 : 0,
      inputs.evolutionPath,
      inputs.ascensionTier,
      inputs.accHead,
      inputs.accFace,
      inputs.accNeck,
    ].join('|');
  }

  update(
    expression: PetMoodExpression,
    inputs: PetStateMachineInputs,
    faceOverride: PetFaceOverride = null,
  ): void {
    const nextSig = this.buildSvgSignature(expression, inputs, faceOverride);
    const lookChanged =
      inputs.lookX !== this.inputs.lookX || inputs.lookY !== this.inputs.lookY;
    this.expression = expression;
    this.inputs = { ...inputs };
    this.faceOverride = faceOverride;

    // 视觉结构未变时零 innerHTML 重建，保留正在播放的呼吸/互动 CSS 动画
    if (nextSig === this.lastSvgSignature) {
      if (lookChanged) {
        this.setLook(inputs.lookX, inputs.lookY);
      }
      return;
    }
    this.render();
  }

  /** 仅微调 2.5D 脸部视差组（五官 + 眼镜），60fps 跟手不触发整棵 DOM 重建 */
  setLook(lookX: number, lookY: number): void {
    this.inputs.lookX = lookX;
    this.inputs.lookY = lookY;
    const eyesGroup =
      this.cachedEyesGroup ??
      (this.container.querySelector('#petEyes') as SVGGElement | null);
    if (!eyesGroup) return;
    this.cachedEyesGroup = eyesGroup;
    const dx = Math.max(-7, Math.min(7, lookX * 0.07));
    const dy = Math.max(-4.5, Math.min(4.5, lookY * 0.045));
    eyesGroup.setAttribute('transform', `translate(${dx.toFixed(1)}, ${dy.toFixed(1)})`);
  }

  /** 停止当前演出，下一帧由最新快照决定表情。 */
  cancelReaction(): void {
    this.cachedSvgEl?.classList.remove(...ALL_REACTION_CLASS_NAMES);
    if (this.reactionTimeoutId !== null) clearTimeout(this.reactionTimeoutId);
    this.reactionTimeoutId = null;
  }

  dispose(): void {
    if (this.reactionTimeoutId !== null) window.clearTimeout(this.reactionTimeoutId);
    this.reactionTimeoutId = null;
    this.cachedSvgEl = null;
  }

  triggerReaction(kind: PetReactionKind): void {
    const svg =
      this.cachedSvgEl ??
      (this.container.querySelector('.pet-figure') as SVGElement | null);
    if (!svg) return;
    this.cachedSvgEl = svg;
    svg.classList.remove(...ALL_REACTION_CLASS_NAMES);
    void (svg as unknown as HTMLElement).offsetWidth;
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

  private render(): void {
    this.lastSvgSignature = this.buildSvgSignature(
      this.expression,
      this.inputs,
      this.faceOverride,
    );
    this.cachedSvgEl = null;
    this.cachedEyesGroup = null;

    if (this.inputs.isAod) {
      this.container.innerHTML = this.renderAodLineArt();
      this.cachedSvgEl = this.container.querySelector('.pet-figure') as SVGElement | null;
      return;
    }

    const spec = resolveRearPet3dBodySpec(this.inputs.stage, this.inputs.evolutionPath);
    if (this.inputs.stage === 0) {
      this.container.innerHTML = this.renderEggStage(spec);
      this.cachedSvgEl = this.container.querySelector('.pet-figure') as SVGElement | null;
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
    const isSick = this.expression === 'sick';
    const isAgentActive =
      this.expression === 'working' ||
      this.expression === 'waiting_decision' ||
      this.expression === 'listening' ||
      this.expression === 'speaking';
    const blushOpacity =
      this.faceOverride === 'shy' ||
      this.faceOverride === 'purr' ||
      this.faceOverride === 'cozy'
        ? '0.58'
        : this.faceOverride === 'happy_squint' ||
            this.faceOverride === 'wink' ||
            this.faceOverride === 'proud' ||
            this.expression === 'happy'
          ? '0.48'
          : '0.32';
    const bodyAnimClass = isSick ? 'pet-breathe pet-sick-shiver' : 'pet-breathe';

    const effectivePath = this.inputs.stage >= 3 ? this.inputs.evolutionPath : 0;
    const isInkVariant = effectivePath === 1;
    const spriteHref = REAR_PET_BODY_SPRITES[spec.key];
    const bodyHalf = spec.spriteSizeUnits / 2;
    const bodyX = (-bodyHalf).toFixed(1);
    const bodyY = (spec.spriteOffsetYUnits - bodyHalf).toFixed(1);
    const bodyDim = spec.spriteSizeUnits.toFixed(1);

    const ascensionAuraHtml =
      this.inputs.stage >= 3 ? this.renderAscensionAura(this.inputs.ascensionTier) : '';
    const neckAcc = computeRearAccessoryLayout('neck', this.inputs.accNeck, spec);
    const headAcc = computeRearAccessoryLayout('head', this.inputs.accHead, spec);
    const faceAcc = computeRearAccessoryLayout('face', this.inputs.accFace, spec);

    const floorRx = (53 * spec.stageScale).toFixed(1);
    const inkStarHaloHtml =
      isInkVariant && !isAgentActive ? this.renderInkStarHalo(spec.headTopYUnits - 26) : '';

    this.container.innerHTML = `
      <svg class="pet-figure" viewBox="-96 -108 192 192" width="100%" height="100%" aria-label="釉丸 Youwan 3D 瓷釉银喉团雀">
        <defs>
          <radialGradient id="ywStudioBacklight" cx="50%" cy="46%" r="54%">
            <stop offset="0%" stop-color="${isInkVariant ? '#F6E4CC' : '#F5DFC2'}" stop-opacity="${isInkVariant ? '0.26' : '0.16'}"/>
            <stop offset="56%" stop-color="#D97736" stop-opacity="${isInkVariant ? '0.09' : '0.05'}"/>
            <stop offset="100%" stop-color="#000000" stop-opacity="0"/>
          </radialGradient>
          <radialGradient id="ywFloor" cx="50%" cy="50%" r="50%">
            <stop offset="0%" stop-color="#E39D63" stop-opacity="0.28"/>
            <stop offset="65%" stop-color="#D97736" stop-opacity="0.08"/>
            <stop offset="100%" stop-color="#000000" stop-opacity="0"/>
          </radialGradient>
          <radialGradient id="ywContactFloor" cx="50%" cy="50%" r="50%">
            <stop offset="0%" stop-color="#0C0A08" stop-opacity="0.72"/>
            <stop offset="100%" stop-color="#0C0A08" stop-opacity="0"/>
          </radialGradient>
          <radialGradient id="ywEyeAo" cx="50%" cy="50%" r="50%">
            <stop offset="55%" stop-color="#3A322B" stop-opacity="0.24"/>
            <stop offset="100%" stop-color="#3A322B" stop-opacity="0"/>
          </radialGradient>
          <radialGradient id="ywBeakAo" cx="50%" cy="50%" r="50%">
            <stop offset="0%" stop-color="#3F2815" stop-opacity="0.22"/>
            <stop offset="100%" stop-color="#3F2815" stop-opacity="0"/>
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
          <radialGradient id="ywHeadGlow" cx="50%" cy="50%" r="50%">
            <stop offset="0%" stop-color="#D97736" stop-opacity="0.34"/>
            <stop offset="100%" stop-color="#D97736" stop-opacity="0"/>
          </radialGradient>
          <radialGradient id="ywBlush" cx="50%" cy="50%" r="50%">
            <stop offset="0%" stop-color="#E49078" stop-opacity="${blushOpacity}"/>
            <stop offset="100%" stop-color="#E49078" stop-opacity="0"/>
          </radialGradient>
          <radialGradient id="ywAccShadow" cx="50%" cy="50%" r="50%">
            <stop offset="0%" stop-color="#1C1B1A" stop-opacity="0.28"/>
            <stop offset="100%" stop-color="#1C1B1A" stop-opacity="0"/>
          </radialGradient>
        </defs>

        <!-- 纯黑 OLED 棚拍暖背光轮廓晕与双层落地漫反射 -->
        <ellipse class="pet-studio-backlight" cx="0" cy="-6" rx="76" ry="74" fill="url(#ywStudioBacklight)"/>
        <ellipse class="pet-floor-shadow" cx="0" cy="60" rx="${floorRx}" ry="11" fill="url(#ywFloor)"/>
        <ellipse cx="0" cy="57.5" rx="${(34 * spec.stageScale).toFixed(1)}" ry="4.5" fill="url(#ywContactFloor)"/>

        <g transform="translate(0, 4) rotate(${tiltDeg}) scale(${spec.stageScale.toFixed(2)})">
          <g class="${bodyAnimClass}">
            ${ascensionAuraHtml}
            ${inkStarHaloHtml}
            ${isAgentActive ? this.renderAmberSignalOrb(spec, isInkVariant) : ''}

            <!-- 3D 棚拍透明底磨砂陶瓷雕塑主体 -->
            <image
              class="pet-3d-body${isSick ? ' is-sick' : ''}"
              href="${spriteHref}"
              x="${bodyX}"
              y="${bodyY}"
              width="${bodyDim}"
              height="${bodyDim}"
              preserveAspectRatio="xMidYMid meet"
            />

            ${
              isAgentActive
                ? `<ellipse cx="0" cy="${(spec.headTopYUnits + 7).toFixed(1)}" rx="28" ry="11" fill="url(#ywHeadGlow)"/>`
                : ''
            }

            <!-- 柔和双颊瓷粉腮红 -->
            ${this.renderBlush(spec)}

            <!-- 3D 颈部 / 头部微配饰（颈部先于头部，避免肩领压住帽檐） -->
            ${neckAcc ? this.renderAccessoryMarkup('neck', neckAcc) : ''}
            ${headAcc ? this.renderAccessoryMarkup('head', headAcc) : ''}

            <!-- 活体动态五官 + 3D 面部眼镜（同受 #petEyes 60fps 视差驱动） -->
            ${this.renderFaceGroup(spec, eyeDx, eyeDy, faceAcc)}
          </g>
        </g>
      </svg>
    `;
    this.cachedSvgEl = this.container.querySelector('.pet-figure') as SVGElement | null;
    this.cachedEyesGroup = this.container.querySelector('#petEyes') as SVGGElement | null;
  }

  /** stage=0：3D 棚拍暖釉裂纹瓷蛋（叠合裂纹呼吸暖琥珀光晕） */
  private renderEggStage(spec: RearPet3dBodySpec): string {
    const bodyHalf = spec.spriteSizeUnits / 2;
    const bodyX = (-bodyHalf).toFixed(1);
    const bodyY = (spec.spriteOffsetYUnits - bodyHalf).toFixed(1);
    const bodyDim = spec.spriteSizeUnits.toFixed(1);

    return `
      <svg class="pet-figure" viewBox="-96 -108 192 192" width="100%" height="100%" aria-label="釉丸 3D 暖釉瓷蛋">
        <defs>
          <radialGradient id="ywEggGlow" cx="50%" cy="48%" r="50%">
            <stop offset="0%" stop-color="#F4B272" stop-opacity="0.34"/>
            <stop offset="62%" stop-color="#D97736" stop-opacity="0.1"/>
            <stop offset="100%" stop-color="#D97736" stop-opacity="0"/>
          </radialGradient>
          <radialGradient id="ywFloor" cx="50%" cy="50%" r="50%">
            <stop offset="0%" stop-color="#E39D63" stop-opacity="0.28"/>
            <stop offset="100%" stop-color="#000000" stop-opacity="0"/>
          </radialGradient>
        </defs>
        <ellipse class="pet-floor-shadow" cx="0" cy="61" rx="44" ry="9.5" fill="url(#ywFloor)"/>
        <g transform="translate(0, 4)">
          <g class="pet-breathe">
            <circle class="pet-egg-glow" cx="0" cy="-2" r="64" fill="url(#ywEggGlow)"/>
            <image
              class="pet-3d-body"
              href="${REAR_PET_BODY_SPRITES.egg}"
              x="${bodyX}"
              y="${bodyY}"
              width="${bodyDim}"
              height="${bodyDim}"
              preserveAspectRatio="xMidYMid meet"
            />
          </g>
        </g>
      </svg>
    `;
  }

  /** 墨窑守夜枭雀头顶微星环（空闲态常驻） */
  private renderInkStarHalo(cy: number): string {
    return `
      <g class="pet-star-halo">
        <circle cx="0" cy="${cy}" r="10.5" fill="none" stroke="#D97736" stroke-opacity="0.54" stroke-width="1.5"/>
        <circle class="pet-tier-dust" cx="-7" cy="${(cy - 7.8).toFixed(1)}" r="1.2" fill="#F3C38E" fill-opacity="0.9"/>
        <circle class="pet-tier-dust" cx="7.4" cy="${(cy + 7.2).toFixed(1)}" r="1.15" fill="#F3C38E" fill-opacity="0.86"/>
        <circle cx="0" cy="${cy}" r="4.4" fill="url(#ywOrb)"/>
      </g>
    `;
  }

  /** Agent 协同态悬浮暖琥珀微珠（working / waiting_decision / listening / speaking） */
  private renderAmberSignalOrb(spec: RearPet3dBodySpec, isInkVariant: boolean): string {
    const orbY = spec.headTopYUnits - 26;
    const pulseRing =
      this.expression === 'waiting_decision' || this.expression === 'listening'
        ? `<circle class="pet-work-dot" cx="0" cy="${orbY}" r="13.5" fill="none" stroke="#E58B42" stroke-opacity="0.55" stroke-width="1.7"/>`
        : '';
    const inkRing = isInkVariant
      ? `<circle cx="0" cy="${orbY}" r="10.5" fill="none" stroke="#D97736" stroke-opacity="0.58" stroke-width="1.4"/>`
      : '';

    const waveCy = spec.headTopYUnits - 4;
    const sideCue =
      this.expression === 'listening'
        ? `<g class="pet-voice-wave" fill="none" stroke="#D97736" stroke-linecap="round">
             <path d="M 38 ${waveCy - 8} A 9 9 0 0 1 44 ${waveCy + 4}" stroke-width="1.7" stroke-opacity="0.82"/>
             <path d="M 42 ${waveCy - 12} A 14 14 0 0 1 51 ${waveCy + 7}" stroke-width="1.6" stroke-opacity="0.6"/>
             <path d="M 46 ${waveCy - 16} A 19 19 0 0 1 58 ${waveCy + 10}" stroke-width="1.5" stroke-opacity="0.38"/>
           </g>`
        : this.expression === 'speaking'
          ? `<g class="pet-voice-dots" fill="#D97736">
               <circle cx="36" cy="${waveCy}" r="2.2" fill-opacity="0.86"/>
               <circle cx="44" cy="${waveCy - 4}" r="2.6" fill-opacity="0.92"/>
               <circle cx="52" cy="${waveCy + 1}" r="2.2" fill-opacity="0.72"/>
             </g>`
          : '';

    return `
      <g class="pet-signal-orb">
        <circle cx="0" cy="${orbY}" r="22" fill="url(#ywOrbGlow)"/>
        ${pulseRing}
        ${inkRing}
        <circle class="pet-work-dot" cx="0" cy="${orbY}" r="6.6" fill="url(#ywOrb)"/>
        <ellipse cx="-1.8" cy="${(orbY - 2.2).toFixed(1)}" rx="2.0" ry="1.05" fill="#FFF4E2" fill-opacity="0.88" transform="rotate(-20 -1.8 ${(orbY - 2.2).toFixed(1)})"/>
        ${sideCue}
      </g>
    `;
  }

  private renderBlush(spec: RearPet3dBodySpec): string {
    const blushY = (spec.faceCenterYUnits + 9.0).toFixed(1);
    const blushX = (spec.eyeSpacingUnits + 7.2).toFixed(1);
    return `
      <ellipse class="pet-blush" cx="-${blushX}" cy="${blushY}" rx="11" ry="6.75" fill="url(#ywBlush)"/>
      <ellipse class="pet-blush" cx="${blushX}" cy="${blushY}" rx="11" ry="6.75" fill="url(#ywBlush)"/>
    `;
  }

  private renderAccessoryMarkup(
    slot: 'head' | 'face' | 'neck',
    layout: RearAccessoryLayout,
  ): string {
    const shadowMarkup = layout.contactShadow
      ? `<ellipse class="pet-acc-contact-shadow" cx="${layout.contactShadow.cx.toFixed(1)}" cy="${layout.contactShadow.cy.toFixed(1)}" rx="${layout.contactShadow.rx.toFixed(1)}" ry="${layout.contactShadow.ry.toFixed(1)}" fill="url(#ywAccShadow)"/>`
      : '';
    return `
      <g class="pet-acc-${slot}" data-acc="${layout.key}">
        ${shadowMarkup}
        <image
          href="${layout.href}"
          x="${layout.x.toFixed(2)}"
          y="${layout.y.toFixed(2)}"
          width="${layout.width.toFixed(2)}"
          height="${layout.height.toFixed(2)}"
          preserveAspectRatio="none"
        />
      </g>
    `;
  }

  private renderFaceGroup(
    spec: RearPet3dBodySpec,
    dx: number,
    dy: number,
    faceAcc: RearAccessoryLayout | null,
  ): string {
    const eyeCx = spec.eyeSpacingUnits;
    const eyeCy = spec.faceCenterYUnits;
    const eyeRadius = spec.eyeRadiusUnits;
    const beakY = eyeCy + 7.2;
    const faceAccHtml = faceAcc ? this.renderAccessoryMarkup('face', faceAcc) : '';

    const renderBeak = (mode: 'normal' | 'happy' | 'open' | 'small') => {
      const beakAo = `<ellipse cx="0" cy="${(beakY + 1.8).toFixed(1)}" rx="7.75" ry="5.25" fill="url(#ywBeakAo)"/>`;
      if (mode === 'open') {
        const openR = this.faceOverride === 'drowsy' ? 5.0 : 5.8;
        const openCy = (beakY + 2.2).toFixed(1);
        return `
          ${beakAo}
          <circle cx="0" cy="${openCy}" r="${openR}" fill="url(#ywBeak)"/>
          <ellipse cx="-1.5" cy="${(beakY + 0.1).toFixed(1)}" rx="2" ry="0.95" fill="#FFE6C4" fill-opacity="0.72"/>
        `;
      }
      if (mode === 'happy') {
        return `
          ${beakAo}
          <path d="M -7.5 ${(beakY - 2.2).toFixed(1)} C -4 ${(beakY - 6.8).toFixed(1)} 4 ${(beakY - 6.8).toFixed(1)} 7.5 ${(beakY - 2.2).toFixed(1)} C 5.2 ${(beakY + 4.4).toFixed(1)} 2.2 ${(beakY + 6.4).toFixed(1)} 0 ${(beakY + 6.4).toFixed(1)} C -2.2 ${(beakY + 6.4).toFixed(1)} -5.2 ${(beakY + 4.4).toFixed(1)} -7.5 ${(beakY - 2.2).toFixed(1)} Z" fill="url(#ywBeak)"/>
          <ellipse cx="-2" cy="${(beakY - 3.1).toFixed(1)}" rx="2.2" ry="1.05" fill="#FFE6C4" fill-opacity="0.75"/>
        `;
      }
      if (mode === 'small') {
        return `
          ${beakAo}
          <path d="M -6.2 ${(beakY - 1.0).toFixed(1)} C -3 ${(beakY - 4.4).toFixed(1)} 3 ${(beakY - 4.4).toFixed(1)} 6.2 ${(beakY - 1.0).toFixed(1)} C 4 ${(beakY + 3.8).toFixed(1)} 1.6 ${(beakY + 5.0).toFixed(1)} 0 ${(beakY + 5.0).toFixed(1)} C -1.6 ${(beakY + 5.0).toFixed(1)} -4 ${(beakY + 3.8).toFixed(1)} -6.2 ${(beakY - 1.0).toFixed(1)} Z" fill="url(#ywBeak)" opacity="0.88"/>
        `;
      }
      return `
        ${beakAo}
        <path d="M -7.2 ${(beakY - 2.6).toFixed(1)} C -3.8 ${(beakY - 6.8).toFixed(1)} 3.8 ${(beakY - 6.8).toFixed(1)} 7.2 ${(beakY - 2.6).toFixed(1)} C 4.8 ${(beakY + 3.4).toFixed(1)} 1.9 ${(beakY + 5.2).toFixed(1)} 0 ${(beakY + 5.2).toFixed(1)} C -1.9 ${(beakY + 5.2).toFixed(1)} -4.8 ${(beakY + 3.4).toFixed(1)} -7.2 ${(beakY - 2.6).toFixed(1)} Z" fill="url(#ywBeak)"/>
        <ellipse cx="-1.9" cy="${(beakY - 3.3).toFixed(1)}" rx="2.25" ry="1.05" fill="#FFE6C4" fill-opacity="0.74"/>
      `;
    };

    const renderOpenEye = (
      side: -1 | 1,
      opts: {
        r?: number;
        hiShiftX?: number;
        hiShiftY?: number;
        hiR?: number;
        sparkle?: boolean;
        watery?: boolean;
        focusedBrow?: boolean;
      } = {},
    ): string => {
      const cx = side * eyeCx;
      const cy = eyeCy;
      const r = opts.r ?? eyeRadius;
      const aoR = (r * 1.32).toFixed(2);
      const hiX = cx + (opts.hiShiftX ?? -2.2);
      const hiY = cy + (opts.hiShiftY ?? -2.4);
      const hiR = opts.hiR ?? 2.3;

      const glint = opts.sparkle
        ? `
          <path d="M ${(cx - 1.6).toFixed(1)} ${(cy - 6.0).toFixed(1)} Q ${(cx - 0.4).toFixed(1)} ${(cy - 2.8).toFixed(1)} ${(cx + 2.6).toFixed(1)} ${(cy - 1.8).toFixed(1)} Q ${(cx - 0.4).toFixed(1)} ${(cy - 0.6).toFixed(1)} ${(cx - 1.6).toFixed(1)} ${(cy + 2.4).toFixed(1)} Q ${(cx - 2.8).toFixed(1)} ${(cy - 0.6).toFixed(1)} ${(cx - 5.8).toFixed(1)} ${(cy - 1.8).toFixed(1)} Q ${(cx - 2.8).toFixed(1)} ${(cy - 2.8).toFixed(1)} ${(cx - 1.6).toFixed(1)} ${(cy - 6.0).toFixed(1)} Z" fill="#FFF8EE"/>
          <circle cx="${(cx + 2.3).toFixed(1)}" cy="${(cy + 2.4).toFixed(1)}" r="1.15" fill="#F9C98E"/>
        `
        : `
          <circle cx="${hiX.toFixed(1)}" cy="${hiY.toFixed(1)}" r="${hiR}" fill="#FFFFFF" fill-opacity="0.95"/>
          <circle cx="${(cx + 2.0).toFixed(1)}" cy="${(cy + 2.2).toFixed(1)}" r="0.9" fill="#FFFFFF" fill-opacity="0.52"/>
        `;

      const wateryCue = opts.watery
        ? `<path d="M ${(cx - 4.4).toFixed(1)} ${(cy + 3.6).toFixed(1)} Q ${cx.toFixed(1)} ${(cy + 6.4).toFixed(1)} ${(cx + 4.4).toFixed(1)} ${(cy + 3.6).toFixed(1)}" fill="none" stroke="#FFF6EB" stroke-opacity="0.62" stroke-width="1.5" stroke-linecap="round"/>`
        : '';

      const browCue = opts.focusedBrow
        ? `<path d="M ${(cx - side * 6.5).toFixed(1)} ${(cy - r - 3.6).toFixed(1)} L ${(cx + side * 5.2).toFixed(1)} ${(cy - r - 1.6).toFixed(1)}" fill="none" stroke="#2B2623" stroke-opacity="0.82" stroke-width="2" stroke-linecap="round"/>`
        : '';

      return `
        <circle cx="${cx.toFixed(1)}" cy="${(cy + 1.1).toFixed(1)}" r="${aoR}" fill="url(#ywEyeAo)"/>
        <circle cx="${cx.toFixed(1)}" cy="${cy.toFixed(1)}" r="${r.toFixed(1)}" fill="url(#ywEye)"/>
        ${glint}
        ${wateryCue}
        ${browCue}
      `;
    };

    const tx = dx.toFixed(1);
    const ty = dy.toFixed(1);
    const softTx = (dx * 0.4).toFixed(1);
    const softTy = (dy * 0.4).toFixed(1);

    const smileLeft = `M ${(-eyeCx - 8).toFixed(1)} ${(eyeCy + 2).toFixed(1)} Q ${(-eyeCx).toFixed(1)} ${(eyeCy - 6.5).toFixed(1)} ${(-eyeCx + 8).toFixed(1)} ${(eyeCy + 2).toFixed(1)}`;
    const smileRight = `M ${(eyeCx - 8).toFixed(1)} ${(eyeCy + 2).toFixed(1)} Q ${eyeCx.toFixed(1)} ${(eyeCy - 6.5).toFixed(1)} ${(eyeCx + 8).toFixed(1)} ${(eyeCy + 2).toFixed(1)}`;

    if (this.faceOverride === 'purr' || this.faceOverride === 'cozy') {
      const heartCue =
        this.faceOverride === 'cozy'
          ? `<path d="M ${(eyeCx + 15).toFixed(1)} ${(eyeCy - 9).toFixed(1)} C ${(eyeCx + 10).toFixed(1)} ${(eyeCy - 13).toFixed(1)} ${(eyeCx + 11).toFixed(1)} ${(eyeCy - 18).toFixed(1)} ${(eyeCx + 15).toFixed(1)} ${(eyeCy - 14).toFixed(1)} C ${(eyeCx + 19).toFixed(1)} ${(eyeCy - 18).toFixed(1)} ${(eyeCx + 20).toFixed(1)} ${(eyeCy - 13).toFixed(1)} ${(eyeCx + 15).toFixed(1)} ${(eyeCy - 9).toFixed(1)} Z" fill="#D97736" fill-opacity="0.88"/>`
          : '';
      return `
        <g id="petEyes" transform="translate(${softTx}, ${softTy})">
          <path d="${smileLeft}" fill="none" stroke="#262220" stroke-width="3.0" stroke-linecap="round"/>
          <path d="${smileRight}" fill="none" stroke="#262220" stroke-width="3.0" stroke-linecap="round"/>
          ${heartCue}
          ${renderBeak('happy')}
          ${faceAccHtml}
        </g>
      `;
    }

    if (this.faceOverride === 'proud') {
      return `
        <g id="petEyes" transform="translate(${softTx}, ${softTy})">
          <path d="${smileLeft}" fill="none" stroke="#262220" stroke-width="3.0" stroke-linecap="round"/>
          <path d="${smileRight}" fill="none" stroke="#262220" stroke-width="3.0" stroke-linecap="round"/>
          <path d="M ${(-eyeCx - 6.5).toFixed(1)} ${(eyeCy - 8.5).toFixed(1)} Q ${(-eyeCx).toFixed(1)} ${(eyeCy - 12).toFixed(1)} ${(-eyeCx + 6.5).toFixed(1)} ${(eyeCy - 9).toFixed(1)}" fill="none" stroke="#2B2623" stroke-opacity="0.74" stroke-width="1.9" stroke-linecap="round"/>
          <path d="M ${(eyeCx - 6.5).toFixed(1)} ${(eyeCy - 9).toFixed(1)} Q ${eyeCx.toFixed(1)} ${(eyeCy - 12).toFixed(1)} ${(eyeCx + 6.5).toFixed(1)} ${(eyeCy - 8.5).toFixed(1)}" fill="none" stroke="#2B2623" stroke-opacity="0.74" stroke-width="1.9" stroke-linecap="round"/>
          ${renderBeak('happy')}
          ${faceAccHtml}
        </g>
      `;
    }

    if (this.faceOverride === 'wink') {
      return `
        <g id="petEyes" transform="translate(${(dx * 0.5).toFixed(1)}, ${(dy * 0.5).toFixed(1)})">
          ${renderOpenEye(-1)}
          <path d="${smileRight}" fill="none" stroke="#262220" stroke-width="3.0" stroke-linecap="round"/>
          ${renderBeak('happy')}
          ${faceAccHtml}
        </g>
      `;
    }

    if (this.faceOverride === 'sparkle') {
      return `
        <g id="petEyes" transform="translate(${tx}, ${ty})">
          ${renderOpenEye(-1, { r: eyeRadius + 0.9, sparkle: true })}
          ${renderOpenEye(1, { r: eyeRadius + 0.9, sparkle: true })}
          ${renderBeak('happy')}
          ${faceAccHtml}
        </g>
      `;
    }

    if (this.faceOverride === 'dizzy') {
      return `
        <g id="petEyes" transform="translate(${softTx}, ${softTy})">
          <path d="M ${(-eyeCx).toFixed(1)} ${eyeCy.toFixed(1)} m -1 0 a 1.5 1.5 0 1 1 3 0 a 3.4 3.4 0 1 1 -6.8 0 a 5.4 5.4 0 1 1 10.6 0" fill="none" stroke="#262220" stroke-width="2.1" stroke-linecap="round"/>
          <path d="M ${eyeCx.toFixed(1)} ${eyeCy.toFixed(1)} m 1 0 a 1.5 1.5 0 1 0 -3 0 a 3.4 3.4 0 1 0 6.8 0 a 5.4 5.4 0 1 0 -10.6 0" fill="none" stroke="#262220" stroke-width="2.1" stroke-linecap="round"/>
          ${renderBeak('small')}
          ${faceAccHtml}
        </g>
      `;
    }

    if (this.faceOverride === 'drowsy') {
      return `
        <g id="petEyes" transform="translate(${softTx}, ${softTy})">
          <path d="M ${(-eyeCx - 7.5).toFixed(1)} ${(eyeCy - 1.5).toFixed(1)} Q ${(-eyeCx).toFixed(1)} ${(eyeCy + 3.2).toFixed(1)} ${(-eyeCx + 7.5).toFixed(1)} ${(eyeCy - 1.5).toFixed(1)}" fill="none" stroke="#262220" stroke-width="2.8" stroke-linecap="round"/>
          <path d="M ${(eyeCx - 7.5).toFixed(1)} ${(eyeCy - 1.5).toFixed(1)} Q ${eyeCx.toFixed(1)} ${(eyeCy + 3.2).toFixed(1)} ${(eyeCx + 7.5).toFixed(1)} ${(eyeCy - 1.5).toFixed(1)}" fill="none" stroke="#262220" stroke-width="2.8" stroke-linecap="round"/>
          ${renderBeak('open')}
          ${faceAccHtml}
        </g>
      `;
    }

    if (
      this.faceOverride === 'happy_squint' ||
      (this.faceOverride === null && this.expression === 'happy')
    ) {
      return `
        <g id="petEyes" transform="translate(${softTx}, ${softTy})">
          <path d="${smileLeft}" fill="none" stroke="#262220" stroke-width="3.0" stroke-linecap="round"/>
          <path d="${smileRight}" fill="none" stroke="#262220" stroke-width="3.0" stroke-linecap="round"/>
          ${renderBeak('happy')}
          ${faceAccHtml}
        </g>
      `;
    }

    if (this.faceOverride === 'shy') {
      return `
        <g id="petEyes" transform="translate(${tx}, ${ty})">
          <path d="M ${(-eyeCx - 7).toFixed(1)} ${(eyeCy - 3).toFixed(1)} L ${(-eyeCx + 5).toFixed(1)} ${(eyeCy + 1).toFixed(1)} L ${(-eyeCx - 7).toFixed(1)} ${(eyeCy + 5).toFixed(1)}" fill="none" stroke="#262220" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"/>
          <path d="M ${(eyeCx + 7).toFixed(1)} ${(eyeCy - 3).toFixed(1)} L ${(eyeCx - 5).toFixed(1)} ${(eyeCy + 1).toFixed(1)} L ${(eyeCx + 7).toFixed(1)} ${(eyeCy + 5).toFixed(1)}" fill="none" stroke="#262220" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"/>
          ${renderBeak('small')}
          ${faceAccHtml}
        </g>
      `;
    }

    if (this.faceOverride === 'wow') {
      return `
        <g id="petEyes" transform="translate(${tx}, ${ty})">
          ${renderOpenEye(-1, { r: eyeRadius + 0.9, hiR: 2.8 })}
          ${renderOpenEye(1, { r: eyeRadius + 0.9, hiR: 2.8 })}
          ${renderBeak('open')}
          ${faceAccHtml}
        </g>
      `;
    }

    if (this.faceOverride === 'chomp') {
      return `
        <g id="petEyes" transform="translate(${softTx}, ${softTy})">
          <path d="${smileLeft}" fill="none" stroke="#262220" stroke-width="3.0" stroke-linecap="round"/>
          <path d="${smileRight}" fill="none" stroke="#262220" stroke-width="3.0" stroke-linecap="round"/>
          ${renderBeak('open')}
          ${faceAccHtml}
        </g>
      `;
    }

    if (this.expression === 'sleepy') {
      return `
        <g id="petEyes" transform="translate(${softTx}, ${softTy})">
          <path d="M ${(-eyeCx - 8).toFixed(1)} ${eyeCy.toFixed(1)} Q ${(-eyeCx).toFixed(1)} ${(eyeCy + 5).toFixed(1)} ${(-eyeCx + 8).toFixed(1)} ${eyeCy.toFixed(1)}" fill="none" stroke="#262220" stroke-width="2.8" stroke-linecap="round"/>
          <path d="M ${(eyeCx - 8).toFixed(1)} ${eyeCy.toFixed(1)} Q ${eyeCx.toFixed(1)} ${(eyeCy + 5).toFixed(1)} ${(eyeCx + 8).toFixed(1)} ${eyeCy.toFixed(1)}" fill="none" stroke="#262220" stroke-width="2.8" stroke-linecap="round"/>
          ${renderBeak('small')}
          ${faceAccHtml}
        </g>
      `;
    }

    if (this.expression === 'sick') {
      return `
        <g id="petEyes" transform="translate(${softTx}, ${softTy})">
          <path d="M ${(-eyeCx - 5).toFixed(1)} ${(eyeCy - 4).toFixed(1)} L ${(-eyeCx + 5).toFixed(1)} ${(eyeCy + 4).toFixed(1)} M ${(-eyeCx + 5).toFixed(1)} ${(eyeCy - 4).toFixed(1)} L ${(-eyeCx - 5).toFixed(1)} ${(eyeCy + 4).toFixed(1)}" stroke="#3c342e" stroke-width="2.6" stroke-linecap="round"/>
          <path d="M ${(eyeCx - 5).toFixed(1)} ${(eyeCy - 4).toFixed(1)} L ${(eyeCx + 5).toFixed(1)} ${(eyeCy + 4).toFixed(1)} M ${(eyeCx + 5).toFixed(1)} ${(eyeCy - 4).toFixed(1)} L ${(eyeCx - 5).toFixed(1)} ${(eyeCy + 4).toFixed(1)}" stroke="#3c342e" stroke-width="2.6" stroke-linecap="round"/>
          ${renderBeak('small')}
          ${faceAccHtml}
        </g>
      `;
    }

    const isWorking = this.expression === 'working';
    const isHungry = this.expression === 'hungry';
    const isWaiting = this.expression === 'waiting_decision';
    const openR = isHungry ? eyeRadius + 0.8 : eyeRadius;
    const hiShiftX = isWaiting ? 1.6 : -2.2;
    const hiShiftY = isWaiting ? -2.8 : -2.4;
    const beakMode =
      isHungry || this.expression === 'speaking' ? 'open' : 'normal';

    return `
      <g id="petEyes" transform="translate(${tx}, ${ty})">
        <g class="pet-eyes-blink">
          ${renderOpenEye(-1, {
            r: openR,
            hiShiftX,
            hiShiftY,
            watery: isHungry,
            focusedBrow: isWorking,
          })}
          ${renderOpenEye(1, {
            r: openR,
            hiShiftX,
            hiShiftY,
            watery: isHungry,
            focusedBrow: isWorking,
          })}
        </g>
        ${renderBeak(beakMode)}
        ${faceAccHtml}
      </g>
    `;
  }

  /** 阶位光韵：釉华 / 器灵 / 传世逐级叠加，纯黑底色上仅用极细暖琥珀描边 */
  private renderAscensionAura(tier: number): string {
    if (tier <= 0) return '';
    const ringCount = tier === 1 ? 1 : tier === 2 ? 2 : 3;
    const rings = Array.from({ length: ringCount }, (_, index) => {
      const radius = 68 + index * 7;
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

  /** AOD 极细单色暗刻睡姿线稿（与亮屏 3D 主体同构坐标，严守无位图与 <8% 亮像素红线） */
  private renderAodLineArt(): string {
    return renderAodPetLineArt({
      inputs: this.inputs,
      expression: this.expression,
    });
  }
}

/** 兼容历史命名的导出别名（请优先使用 CeramicSvgPetRenderer） */
export { CeramicSvgPetRenderer as PlaceholderPetRenderer };
