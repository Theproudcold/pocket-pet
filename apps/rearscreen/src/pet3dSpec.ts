import {
  REAR_PET_ACCESSORY_SPRITES,
  type RearPetAccessorySpriteKey,
  type RearPetBodySpriteKey,
} from './assets/petSprites3d.generated.js';

/** 釉丸 3D 棚拍陶瓷主体几何锚点规格（与主屏 Pet3dBodySpec 共用 172 单位坐标系） */
export interface RearPet3dBodySpec {
  readonly key: RearPetBodySpriteKey;
  readonly stageScale: number;
  readonly spriteSizeUnits: number;
  readonly spriteOffsetYUnits: number;
  readonly faceCenterYUnits: number;
  readonly eyeSpacingUnits: number;
  readonly eyeRadiusUnits: number;
  readonly headTopYUnits: number;
  readonly neckYUnits: number;
  readonly crownWidthUnits: number;
  readonly headWidthUnits: number;
  readonly neckWidthUnits: number;
  readonly shoulderWidthUnits: number;
}

export const REAR_PET_3D_BODY_SPECS: Record<RearPetBodySpriteKey, RearPet3dBodySpec> = {
  egg: {
    key: 'egg',
    stageScale: 1.0,
    spriteSizeUnits: 128,
    spriteOffsetYUnits: 2,
    faceCenterYUnits: -18,
    eyeSpacingUnits: 17,
    eyeRadiusUnits: 7.4,
    headTopYUnits: -56,
    neckYUnits: 10,
    crownWidthUnits: 68,
    headWidthUnits: 78,
    neckWidthUnits: 92,
    shoulderWidthUnits: 98,
  },
  baby: {
    key: 'baby',
    stageScale: 0.88,
    spriteSizeUnits: 146,
    spriteOffsetYUnits: 2,
    faceCenterYUnits: -24,
    eyeSpacingUnits: 17.5,
    eyeRadiusUnits: 7.6,
    headTopYUnits: -50,
    neckYUnits: 8,
    crownWidthUnits: 74,
    headWidthUnits: 80,
    neckWidthUnits: 98,
    shoulderWidthUnits: 117,
  },
  teen: {
    key: 'teen',
    stageScale: 0.94,
    spriteSizeUnits: 158,
    spriteOffsetYUnits: -6,
    faceCenterYUnits: -20,
    eyeSpacingUnits: 15.5,
    eyeRadiusUnits: 6.8,
    headTopYUnits: -50,
    neckYUnits: 6,
    crownWidthUnits: 60,
    headWidthUnits: 70,
    neckWidthUnits: 91,
    shoulderWidthUnits: 104,
  },
  adultPlain: {
    key: 'adultPlain',
    stageScale: 1.0,
    spriteSizeUnits: 158,
    spriteOffsetYUnits: -4,
    faceCenterYUnits: -22,
    eyeSpacingUnits: 16.0,
    eyeRadiusUnits: 6.8,
    headTopYUnits: -48,
    neckYUnits: 6,
    crownWidthUnits: 67,
    headWidthUnits: 73,
    neckWidthUnits: 98,
    shoulderWidthUnits: 107,
  },
  adultInk: {
    key: 'adultInk',
    stageScale: 1.0,
    spriteSizeUnits: 152,
    spriteOffsetYUnits: -2,
    faceCenterYUnits: -24,
    eyeSpacingUnits: 17.0,
    eyeRadiusUnits: 7.0,
    headTopYUnits: -50,
    neckYUnits: 6,
    crownWidthUnits: 79.5,
    headWidthUnits: 91.5,
    neckWidthUnits: 108,
    shoulderWidthUnits: 114,
  },
  adultKintsugi: {
    key: 'adultKintsugi',
    stageScale: 1.0,
    spriteSizeUnits: 158,
    spriteOffsetYUnits: -5,
    faceCenterYUnits: -22,
    eyeSpacingUnits: 15.5,
    eyeRadiusUnits: 6.8,
    headTopYUnits: -50,
    neckYUnits: 6,
    crownWidthUnits: 65,
    headWidthUnits: 75,
    neckWidthUnits: 98,
    shoulderWidthUnits: 106.5,
  },
  adultCloud: {
    key: 'adultCloud',
    stageScale: 1.0,
    spriteSizeUnits: 156,
    spriteOffsetYUnits: -5,
    faceCenterYUnits: -28,
    eyeSpacingUnits: 15.5,
    eyeRadiusUnits: 6.8,
    headTopYUnits: -52,
    neckYUnits: -2,
    crownWidthUnits: 64,
    headWidthUnits: 73.5,
    neckWidthUnits: 85,
    shoulderWidthUnits: 108,
  },
};

/** 按成长阶段与窑变路径解析 3D 主体几何规格 */
export function resolveRearPet3dBodySpec(
  stage: number,
  evolutionPath: number,
): RearPet3dBodySpec {
  if (stage <= 0) return REAR_PET_3D_BODY_SPECS.egg;
  if (stage === 1) return REAR_PET_3D_BODY_SPECS.baby;
  if (stage === 2) return REAR_PET_3D_BODY_SPECS.teen;
  switch (evolutionPath) {
    case 1:
      return REAR_PET_3D_BODY_SPECS.adultInk;
    case 2:
      return REAR_PET_3D_BODY_SPECS.adultKintsugi;
    case 3:
      return REAR_PET_3D_BODY_SPECS.adultCloud;
    default:
      return REAR_PET_3D_BODY_SPECS.adultPlain;
  }
}

export type RearAccessorySlot = 'head' | 'face' | 'neck';

export interface RearAccessoryLayout {
  readonly key: RearPetAccessorySpriteKey;
  readonly href: string;
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
  readonly followFaceLook: boolean;
  readonly contactShadow?: {
    readonly cx: number;
    readonly cy: number;
    readonly rx: number;
    readonly ry: number;
  };
}

interface RawAccessorySpec {
  key: RearPetAccessorySpriteKey;
  centerX: number;
  centerY: number;
  targetWidth: number;
  targetHeight: number;
  bbox: readonly [number, number, number, number];
  followFaceLook: boolean;
  contactShadow?: {
    shadowDy: number;
    shadowWidth: number;
  };
}

function clampNumber(value: number, min: number, max: number): number {
  return Math.min(max, Math.max(min, value));
}

function buildAccessorySpec(
  slot: RearAccessorySlot,
  value: number,
  spec: RearPet3dBodySpec,
): RawAccessorySpec | null {
  if (value <= 0) return null;

  if (slot === 'head') {
    switch (value) {
      case 1: {
        const targetWidth = spec.headWidthUnits / 0.695;
        const targetHeight = targetWidth / 1.618;
        return {
          key: 'head_1',
          centerX: 0,
          centerY: spec.faceCenterYUnits - targetHeight * 0.26,
          targetWidth,
          targetHeight,
          bbox: [0.035, 0.213, 0.965, 0.787],
          followFaceLook: false,
        };
      }
      case 2: {
        const targetWidth = clampNumber(spec.crownWidthUnits * 1.12, 72.0, 92.0);
        const targetHeight = targetWidth / 1.472;
        return {
          key: 'head_2',
          centerX: -2.0,
          centerY: spec.headTopYUnits - 9.0,
          targetWidth,
          targetHeight,
          bbox: [0.035, 0.184, 0.965, 0.814],
          followFaceLook: false,
          contactShadow: { shadowDy: 0.42, shadowWidth: 0.86 },
        };
      }
      case 3: {
        const targetWidth = clampNumber(spec.crownWidthUnits * 1.18, 78.0, 98.0);
        const targetHeight = targetWidth / 1.472;
        return {
          key: 'head_3',
          centerX: 0,
          centerY: spec.headTopYUnits - 10.5,
          targetWidth,
          targetHeight,
          bbox: [0.035, 0.184, 0.965, 0.814],
          followFaceLook: false,
          contactShadow: { shadowDy: 0.44, shadowWidth: 0.88 },
        };
      }
      default: {
        const targetWidth = clampNumber(spec.crownWidthUnits * 0.68, 44.0, 56.0);
        const targetHeight = targetWidth / 1.257;
        return {
          key: 'head_4',
          centerX: 0,
          centerY: spec.headTopYUnits - 12.0,
          targetWidth,
          targetHeight,
          bbox: [0.035, 0.129, 0.965, 0.869],
          followFaceLook: false,
          contactShadow: { shadowDy: 0.48, shadowWidth: 0.74 },
        };
      }
    }
  }

  if (slot === 'face') {
    switch (value) {
      case 1: {
        const targetWidth = spec.eyeSpacingUnits / 0.2706;
        const targetHeight = targetWidth / 2.485;
        return {
          key: 'face_1',
          centerX: 0,
          centerY: spec.faceCenterYUnits,
          targetWidth,
          targetHeight,
          bbox: [0.035, 0.312, 0.965, 0.688],
          followFaceLook: true,
        };
      }
      case 2: {
        const targetWidth = 31.0;
        const targetHeight = targetWidth / 0.596;
        return {
          key: 'face_2',
          centerX: spec.eyeSpacingUnits,
          centerY: spec.faceCenterYUnits + targetHeight * 0.247,
          targetWidth,
          targetHeight,
          bbox: [0.223, 0.035, 0.777, 0.965],
          followFaceLook: true,
        };
      }
      default: {
        const targetWidth = spec.eyeSpacingUnits / 0.2237;
        const targetHeight = targetWidth / 2.944;
        return {
          key: 'face_3',
          centerX: 0,
          centerY: spec.faceCenterYUnits,
          targetWidth,
          targetHeight,
          bbox: [0.035, 0.342, 0.965, 0.658],
          followFaceLook: true,
        };
      }
    }
  }

  // 颈部配饰起点对齐圆喙下方喉颈线（faceCenterYUnits + 16）
  const throatY = spec.faceCenterYUnits + 16.0;
  switch (value) {
    case 1: {
      const targetWidth = spec.neckWidthUnits * 1.0;
      const targetHeight = targetWidth / 1.321;
      return {
        key: 'neck_1',
        centerX: 0,
        centerY: throatY - 7.5 + targetHeight * 0.44,
        targetWidth,
        targetHeight,
        bbox: [0.035, 0.148, 0.965, 0.852],
        followFaceLook: false,
        contactShadow: { shadowDy: 0.26, shadowWidth: 0.88 },
      };
    }
    case 2: {
      const targetWidth = spec.neckWidthUnits * 0.94;
      const targetHeight = targetWidth / 2.119;
      return {
        key: 'neck_2',
        centerX: 0,
        centerY: throatY - 6.0 + targetHeight * 0.5,
        targetWidth,
        targetHeight,
        bbox: [0.035, 0.279, 0.965, 0.719],
        followFaceLook: false,
        contactShadow: { shadowDy: 0.44, shadowWidth: 0.34 },
      };
    }
    case 3: {
      const targetWidth = clampNumber(spec.neckWidthUnits * 0.42, 38.0, 46.0);
      const targetHeight = targetWidth / 1.702;
      return {
        key: 'neck_3',
        centerX: 0,
        centerY: throatY + 10.0,
        targetWidth,
        targetHeight,
        bbox: [0.035, 0.227, 0.965, 0.773],
        followFaceLook: false,
        contactShadow: { shadowDy: 0.5, shadowWidth: 1.06 },
      };
    }
    case 4: {
      const targetWidth = spec.shoulderWidthUnits * 1.05;
      const targetHeight = targetWidth / 1.941;
      return {
        key: 'neck_4',
        centerX: 0,
        centerY: throatY - 5.5 + targetHeight * 0.5,
        targetWidth,
        targetHeight,
        bbox: [0.035, 0.26, 0.965, 0.738],
        followFaceLook: false,
        contactShadow: { shadowDy: 0.42, shadowWidth: 0.92 },
      };
    }
    default: {
      const targetWidth = spec.neckWidthUnits * 1.01;
      const targetHeight = targetWidth / 1.575;
      return {
        key: 'neck_5',
        centerX: 0,
        centerY: throatY - 4.5 + targetHeight * 0.48,
        targetWidth,
        targetHeight,
        bbox: [0.035, 0.205, 0.965, 0.795],
        followFaceLook: false,
        contactShadow: { shadowDy: 0.36, shadowWidth: 0.74 },
      };
    }
  }
}

/** 计算单件 3D 配饰在 SVG 内部坐标系（stageScale 内）的精确图像框与接触柔影 */
export function computeRearAccessoryLayout(
  slot: RearAccessorySlot,
  value: number,
  spec: RearPet3dBodySpec,
): RearAccessoryLayout | null {
  const raw = buildAccessorySpec(slot, value, spec);
  if (!raw) return null;

  const [bboxLeft, bboxTop, bboxRight, bboxBottom] = raw.bbox;
  const contentWidth = bboxRight - bboxLeft;
  const contentHeight = bboxBottom - bboxTop;
  if (contentWidth <= 0 || contentHeight <= 0) return null;

  const width = raw.targetWidth / contentWidth;
  const height = raw.targetHeight / contentHeight;
  const x = raw.centerX - (bboxLeft + contentWidth / 2) * width;
  const y = raw.centerY - (bboxTop + contentHeight / 2) * height;

  return {
    key: raw.key,
    href: REAR_PET_ACCESSORY_SPRITES[raw.key],
    x,
    y,
    width,
    height,
    followFaceLook: raw.followFaceLook,
    contactShadow: raw.contactShadow
      ? {
          cx: raw.centerX,
          cy: raw.centerY + raw.targetHeight * raw.contactShadow.shadowDy,
          rx: (raw.targetWidth * raw.contactShadow.shadowWidth) / 2,
          ry: raw.targetHeight * 0.16,
        }
      : undefined,
  };
}
