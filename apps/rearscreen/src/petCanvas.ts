import { RIVE_MOOD_INDEX, RIVE_STAGE_INDEX, type PetMoodExpression, type PetStage } from '@pocket-pet/protocol';

/**
 * 与 docs/TECH_STACK.md 第 3 节严格一致的 Rive PetStateMachine Inputs 契约。
 * 当前占位渲染器消费同一套输入接口；待并行会话产出 pet.riv 后直接切换 Rive Runtime，业务层零改动。
 */
export interface PetStateMachineInputs {
  mood: number;
  stage: number;
  isDarkCanvas: boolean;
  isAod: boolean;
  lookX: number;
  lookY: number;
}

export function buildRiveInputs(params: {
  expression: PetMoodExpression;
  stage: PetStage;
  isDarkCanvas: boolean;
  isAod: boolean;
  lookX?: number;
  lookY?: number;
}): PetStateMachineInputs {
  return {
    mood: RIVE_MOOD_INDEX[params.expression],
    stage: RIVE_STAGE_INDEX[params.stage],
    isDarkCanvas: params.isDarkCanvas,
    isAod: params.isAod,
    lookX: params.lookX ?? 0,
    lookY: params.lookY ?? 0,
  };
}

/** 方向 A 温润极简占位渲染器（磨砂微立体光影 + AOD 极细单色睡姿线稿） */
export class PlaceholderPetRenderer {
  private container: HTMLElement;
  private inputs: PetStateMachineInputs;
  private expression: PetMoodExpression = 'idle';
  private bounceTimeoutId: number | null = null;

  constructor(container: HTMLElement, initial: PetStateMachineInputs) {
    this.container = container;
    this.inputs = initial;
    this.render();
  }

  update(expression: PetMoodExpression, inputs: PetStateMachineInputs): void {
    this.expression = expression;
    this.inputs = inputs;
    this.render();
  }

  /** 触发抚摸/喂食时的物理挤压回弹 */
  triggerPulse(kind: 'tap' | 'feed'): void {
    const svg = this.container.querySelector('.pet-figure');
    if (!svg) return;
    svg.classList.remove('pulse-tap', 'pulse-feed');
    // 强制重排以重新播放 CSS 弹簧关键帧
    void (svg as HTMLElement).offsetWidth;
    svg.classList.add(kind === 'feed' ? 'pulse-feed' : 'pulse-tap');
    if (this.bounceTimeoutId !== null) {
      window.clearTimeout(this.bounceTimeoutId);
    }
    this.bounceTimeoutId = window.setTimeout(() => {
      svg.classList.remove('pulse-tap', 'pulse-feed');
    }, 520);
  }

  private render(): void {
    if (this.inputs.isAod) {
      this.container.innerHTML = this.renderAodLineArt();
      return;
    }

    const eyeDx = Math.max(-5, Math.min(5, this.inputs.lookX * 0.05));
    const eyeDy = Math.max(-4, Math.min(4, this.inputs.lookY * 0.04));
    const tiltDeg = this.expression === 'waiting_decision' ? -8 : this.expression === 'sick' ? 5 : 0;
    const scaleByStage = 0.86 + this.inputs.stage * 0.07;

    this.container.innerHTML = `
      <svg class="pet-figure" viewBox="-120 -120 240 240" width="286" height="286" aria-label="Pocket Pet 占位角色">
        <defs>
          <radialGradient id="petMatte" cx="32%" cy="22%" r="74%">
            <stop offset="0%" stop-color="#ffffff"/>
            <stop offset="44%" stop-color="#efeae1"/>
            <stop offset="80%" stop-color="#beb4a7"/>
            <stop offset="100%" stop-color="#7c7368"/>
          </radialGradient>
          <radialGradient id="petBlush" cx="50%" cy="50%" r="50%">
            <stop offset="0%" stop-color="#e58d73" stop-opacity="0.46"/>
            <stop offset="100%" stop-color="#e58d73" stop-opacity="0"/>
          </radialGradient>
          <radialGradient id="petEye" cx="34%" cy="28%" r="68%">
            <stop offset="0%" stop-color="#3c3835"/>
            <stop offset="55%" stop-color="#141211"/>
            <stop offset="100%" stop-color="#050505"/>
          </radialGradient>
          <radialGradient id="amberDot" cx="30%" cy="26%" r="70%">
            <stop offset="0%" stop-color="#f8c890"/>
            <stop offset="55%" stop-color="#d97736"/>
            <stop offset="100%" stop-color="#8c4215"/>
          </radialGradient>
          <radialGradient id="floorAmber" cx="50%" cy="50%" r="50%">
            <stop offset="0%" stop-color="#e5a066" stop-opacity="0.22"/>
            <stop offset="58%" stop-color="#d97736" stop-opacity="0.06"/>
            <stop offset="100%" stop-color="#000000" stop-opacity="0"/>
          </radialGradient>
        </defs>

        <ellipse cx="0" cy="90" rx="84" ry="18" fill="url(#floorAmber)"/>

        <g class="pet-breathe" transform="rotate(${tiltDeg}) scale(${scaleByStage.toFixed(2)})">
          <!-- 极简磨砂微立体主体（待并行设计会话产出最终物种与 .riv 后替换） -->
          <path d="M-54 -28 C-64 -70 -50 -84 -20 -58 Z" fill="url(#petMatte)"/>
          <path d="M54 -28 C64 -70 50 -84 20 -58 Z" fill="url(#petMatte)"/>
          <rect x="-72" y="-58" width="144" height="142" rx="66" fill="url(#petMatte)"/>
          <ellipse cx="-24" cy="-36" rx="36" ry="12" fill="#ffffff" fill-opacity="0.56" transform="rotate(-14 -24 -36)"/>
          <ellipse cx="-42" cy="14" rx="18" ry="12" fill="url(#petBlush)"/>
          <ellipse cx="42" cy="14" rx="18" ry="12" fill="url(#petBlush)"/>

          ${this.renderFace(eyeDx, eyeDy)}

          <!-- 暖琥珀唯一强调点睛 -->
          <circle cx="0" cy="64" r="9.5" fill="url(#amberDot)"/>
          ${this.renderStatusBadge()}
        </g>
      </svg>
    `;
  }

  private renderFace(dx: number, dy: number): string {
    if (this.expression === 'sleepy') {
      return `
        <path d="M-38 -2 Q-27 4 -16 -2" fill="none" stroke="#262220" stroke-width="3.2" stroke-linecap="round"/>
        <path d="M16 -2 Q27 4 38 -2" fill="none" stroke="#262220" stroke-width="3.2" stroke-linecap="round"/>
        <circle cx="0" cy="14" r="3.5" fill="#4d443e"/>
      `;
    }

    if (this.expression === 'sick') {
      return `
        <path d="M-34 -7 L-20 4 M-20 -7 L-34 4" stroke="#3c342e" stroke-width="3" stroke-linecap="round"/>
        <path d="M20 -7 L34 4 M34 -7 L20 4" stroke="#3c342e" stroke-width="3" stroke-linecap="round"/>
        <path d="M-9 17 Q0 10 9 17" fill="none" stroke="#4d443e" stroke-width="2.6" stroke-linecap="round"/>
      `;
    }

    if (this.expression === 'happy') {
      return `
        <path d="M-38 0 Q-27 -10 -16 0" fill="none" stroke="#262220" stroke-width="3.4" stroke-linecap="round"/>
        <path d="M16 0 Q27 -10 38 0" fill="none" stroke="#262220" stroke-width="3.4" stroke-linecap="round"/>
        <path d="M-9 10 Q0 18 9 10" fill="none" stroke="#3c342e" stroke-width="2.8" stroke-linecap="round"/>
      `;
    }

    const mouth =
      this.expression === 'hungry'
        ? '<ellipse cx="0" cy="14" rx="6" ry="5" fill="#4d443e"/>'
        : this.expression === 'speaking'
          ? '<ellipse cx="0" cy="14" rx="8" ry="6" fill="#3c342e"/>'
          : this.expression === 'waiting_decision'
            ? '<path d="M-6 13 Q0 12 6 14" fill="none" stroke="#3c342e" stroke-width="2.6" stroke-linecap="round"/>'
            : '<path d="M-7 10 Q0 16 7 10" fill="none" stroke="#3c342e" stroke-width="2.8" stroke-linecap="round"/>';

    return `
      <g transform="translate(${dx.toFixed(1)}, ${dy.toFixed(1)})">
        <circle cx="-27" cy="-2" r="11.5" fill="url(#petEye)"/>
        <circle cx="-31" cy="-6" r="3.8" fill="#ffffff" fill-opacity="0.94"/>
        <circle cx="-24" cy="2" r="1.5" fill="#ffffff" fill-opacity="0.52"/>
        <circle cx="27" cy="-2" r="11.5" fill="url(#petEye)"/>
        <circle cx="23" cy="-6" r="3.8" fill="#ffffff" fill-opacity="0.94"/>
        <circle cx="30" cy="2" r="1.5" fill="#ffffff" fill-opacity="0.52"/>
      </g>
      ${mouth}
    `;
  }

  private renderStatusBadge(): string {
    if (this.expression === 'working') {
      return '<circle cx="56" cy="-58" r="7" fill="#d97736" opacity="0.9"/>';
    }
    if (this.expression === 'listening') {
      return `
        <circle cx="0" cy="-76" r="6" fill="#d97736"/>
        <circle cx="0" cy="-76" r="13" fill="none" stroke="#d97736" stroke-opacity="0.45" stroke-width="2"/>
      `;
    }
    return '';
  }

  /** AOD 低亮单色线稿（严格控制总亮像素占比 < 8%） */
  private renderAodLineArt(): string {
    return `
      <svg class="pet-figure aod-art" viewBox="-120 -120 240 240" width="256" height="256" aria-label="AOD 休眠线稿">
        <path d="M-46 -22 C-54 -56 -42 -68 -18 -48" fill="none" stroke="#706b65" stroke-width="2" stroke-linecap="round"/>
        <path d="M46 -22 C54 -56 42 -68 18 -48" fill="none" stroke="#706b65" stroke-width="2" stroke-linecap="round"/>
        <rect x="-64" y="-48" width="128" height="122" rx="58" fill="none" stroke="#706b65" stroke-width="2"/>
        <path d="M-32 0 Q-22 6 -12 0" fill="none" stroke="#706b65" stroke-width="2" stroke-linecap="round"/>
        <path d="M12 0 Q22 6 32 0" fill="none" stroke="#706b65" stroke-width="2" stroke-linecap="round"/>
        <circle cx="0" cy="54" r="5" fill="none" stroke="#9d643c" stroke-width="1.8"/>
      </svg>
    `;
  }
}
