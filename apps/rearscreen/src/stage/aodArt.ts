import type { PetMoodExpression } from '@pocket-pet/protocol';
import type { PetStateMachineInputs } from '../petCanvas.js';
import { resolveRearPet3dBodySpec, type RearPet3dBodySpec } from '../pet3dSpec.js';

export interface RenderAodPetLineArtParams {
  inputs: PetStateMachineInputs;
  expression: PetMoodExpression;
}

/**
 * 生成小米 17 Pro 背屏 AOD 息屏独占暗刻陶瓷细线稿（黑瓷金线雕刻感）
 *
 * 严格约束：
 * - 与亮屏 3D 主体共用完全一致的 viewBox="-96 -108 192 192" 与 stageScale，确保亮/息屏切换零位置跳变；
 * - 严禁引入任何 <image> 位图或高面积实心色块，全屏亮像素控制在 ~3% 以内（远低于 8% 防烧屏红线）；
 * - 覆盖全部 7 种成长/窑变轮廓、12 件微型配饰线稿及协同态极细暖琥珀微环。
 */
export function renderAodPetLineArt(params: RenderAodPetLineArtParams): string {
  const { inputs, expression } = params;
  const spec = resolveRearPet3dBodySpec(inputs.stage, inputs.evolutionPath);
  const isAgentActive =
    expression === 'working' ||
    expression === 'waiting_decision' ||
    expression === 'listening' ||
    expression === 'speaking';

  const defs = `
    <defs>
      <linearGradient id="aodRimStroke" x1="15%" y1="6%" x2="88%" y2="96%">
        <stop offset="0%" stop-color="#E5DDD2"/>
        <stop offset="48%" stop-color="#B4ACA2"/>
        <stop offset="100%" stop-color="#78726A"/>
      </linearGradient>
      <linearGradient id="aodInnerStroke" x1="15%" y1="10%" x2="85%" y2="95%">
        <stop offset="0%" stop-color="#ABA399"/>
        <stop offset="100%" stop-color="#68625B"/>
      </linearGradient>
      <linearGradient id="aodAmberStroke" x1="18%" y1="12%" x2="82%" y2="92%">
        <stop offset="0%" stop-color="#EE9F60"/>
        <stop offset="100%" stop-color="#CC6E2F"/>
      </linearGradient>
      <linearGradient id="aodBaseLine" x1="0%" y1="0%" x2="100%" y2="0%">
        <stop offset="0%" stop-color="#6E675F" stop-opacity="0"/>
        <stop offset="22%" stop-color="#6E675F" stop-opacity="0.78"/>
        <stop offset="78%" stop-color="#6E675F" stop-opacity="0.78"/>
        <stop offset="100%" stop-color="#6E675F" stop-opacity="0"/>
      </linearGradient>
    </defs>
  `;

  if (spec.key === 'egg') {
    return `
      <svg class="pet-figure aod-art" viewBox="-96 -108 192 192" width="100%" height="100%" data-aod-form="egg" aria-label="釉丸 AOD 休眠暗刻线稿">
        ${defs}
        <g transform="translate(0, 4)" fill="none" stroke-linecap="round" stroke-linejoin="round">
          <path d="M -38 14 C -40 -26 -20 -58 0 -58 C 20 -58 40 -26 38 14 C 36 44 21 56 0 56 C -21 56 -36 44 -38 14 Z" stroke="url(#aodRimStroke)" stroke-width="1.45"/>
          <path d="M -27 -24 C -22 -42 -11 -51 0 -52" stroke="url(#aodInnerStroke)" stroke-width="1.0" stroke-opacity="0.68"/>
          <path d="M -22 -8 L -11 -16 L -2 -6 L 9 -18 L 21 -9" stroke="url(#aodAmberStroke)" stroke-width="1.35"/>
          <path d="M -29 59 Q 0 61.5 29 59" stroke="url(#aodBaseLine)" stroke-width="1.05"/>
        </g>
      </svg>
    `;
  }

  const bodyLines = renderBodySilhouette(spec, isAgentActive);
  const faceLines = renderSleepingFace(spec, expression);
  const sleepCue = renderSleepCue(spec);
  const signalRing = isAgentActive ? renderAodSignalRing(spec) : '';
  const accessories = renderAodAccessories(spec, inputs);

  return `
    <svg class="pet-figure aod-art" viewBox="-96 -108 192 192" width="100%" height="100%" data-aod-form="${spec.key}" aria-label="釉丸 AOD 休眠暗刻线稿">
      ${defs}
      <g transform="translate(0, 4) scale(${spec.stageScale.toFixed(2)})" fill="none" stroke-linecap="round" stroke-linejoin="round">
        ${signalRing}
        ${bodyLines}
        ${faceLines}
        ${sleepCue}
        ${accessories}
        <path d="M -36 58.5 Q 0 61.5 36 58.5" stroke="url(#aodBaseLine)" stroke-width="1.0"/>
      </g>
    </svg>
  `;
}

function renderBodySilhouette(
  spec: RearPet3dBodySpec,
  isAgentActive: boolean,
): string {
  switch (spec.key) {
    case 'baby':
      return `
        <!-- 初生雏雀：矮胖圆团轮廓与贴身小短翼 -->
        <path d="M -52 10 C -53 -24 -36 -51 0 -51 C 36 -51 53 -24 52 10 C 51 39 30 53 0 53 C -30 53 -51 39 -52 10 Z" stroke="url(#aodRimStroke)" stroke-width="1.45"/>
        <path d="M -46 -4 C -59 10 -58 31 -41 37" stroke="url(#aodInnerStroke)" stroke-width="1.25"/>
        <path d="M 46 -4 C 59 10 58 31 41 37" stroke="url(#aodInnerStroke)" stroke-width="1.25"/>
        <path d="M -24 53 C -23 58 -15 58 -13 53 M 13 53 C 15 58 23 58 24 53" stroke="url(#aodInnerStroke)" stroke-width="1.15"/>
      `;

    case 'teen':
      return `
        <!-- 少年团雀：水滴弯卷呆毛与微梨形身姿 -->
        <path d="M -50 10 C -50 -22 -34 -50 0 -50 C 34 -50 50 -22 50 10 C 49 38 29 52 0 52 C -29 52 -49 38 -50 10 Z" stroke="url(#aodRimStroke)" stroke-width="1.45"/>
        <path d="M -3 -50 C 4 -56 12 -64 4 -73 C -3 -73 -5 -63 1 -55" stroke="url(#aodRimStroke)" stroke-width="1.35"/>
        <path d="M -43 -4 C -54 11 -53 31 -39 37" stroke="url(#aodInnerStroke)" stroke-width="1.2"/>
        <path d="M 43 -4 C 54 11 53 31 39 37" stroke="url(#aodInnerStroke)" stroke-width="1.2"/>
        <path d="M -21 52 C -20 57 -13 57 -11 52 M 11 52 C 13 57 20 57 21 52" stroke="url(#aodInnerStroke)" stroke-width="1.15"/>
      `;

    case 'adultInk': {
      const idleStarHalo = !isAgentActive
        ? `
          <circle cx="0" cy="${(spec.headTopYUnits - 26).toFixed(1)}" r="8.5" stroke="url(#aodAmberStroke)" stroke-width="1.1" stroke-opacity="0.78"/>
          <circle cx="0" cy="${(spec.headTopYUnits - 26).toFixed(1)}" r="3.0" stroke="url(#aodAmberStroke)" stroke-width="1.15"/>
        `
        : '';
      return `
        <!-- 墨窑守夜枭雀：双尖枭耳、额顶 V 字眉羽线、收拢双翼与头顶星环 -->
        <path d="M -42 12 C -46 -12 -39 -36 -31 -49 C -34 -59 -36 -66 -32 -69 C -23 -67 -14 -59 0 -59 C 14 -59 23 -67 32 -69 C 36 -66 34 -59 31 -49 C 39 -36 46 -12 42 12 C 39 40 24 53 0 53 C -24 53 -39 40 -42 12 Z" stroke="url(#aodRimStroke)" stroke-width="1.45"/>
        <path d="M -29 -51 C -15 -49 -5 -41 0 -33 C 5 -41 15 -49 29 -51" stroke="url(#aodInnerStroke)" stroke-width="1.2"/>
        <path d="M -40 -14 C -56 4 -56 32 -40 42" stroke="url(#aodInnerStroke)" stroke-width="1.25"/>
        <path d="M 40 -14 C 56 4 56 32 40 42" stroke="url(#aodInnerStroke)" stroke-width="1.25"/>
        <path d="M -21 53 C -20 57.5 -13 57.5 -11 53 M 11 53 C 13 57.5 20 57.5 21 53" stroke="url(#aodInnerStroke)" stroke-width="1.15"/>
        ${idleStarHalo}
      `;
    }

    case 'adultKintsugi':
      return `
        <!-- 金缮晴冠雀：柔和双圆耳与腹际蜿蜒暖琥珀金缮细纹 -->
        <path d="M -48 12 C -48 -20 -33 -49 0 -49 C 33 -49 48 -20 48 12 C 47 40 28 53 0 53 C -28 53 -47 40 -48 12 Z" stroke="url(#aodRimStroke)" stroke-width="1.45"/>
        <path d="M -13 -48 C -15 -61 -6 -62 -3 -50 M 3 -50 C 6 -62 15 -61 13 -48" stroke="url(#aodRimStroke)" stroke-width="1.3"/>
        <path d="M -11 -59 Q -9 -61 -7 -59 M 7 -59 Q 9 -61 11 -59" stroke="url(#aodAmberStroke)" stroke-width="1.25"/>
        <path d="M -43 -10 C -55 7 -54 30 -39 36 M 43 -10 C 55 7 54 30 39 36" stroke="url(#aodInnerStroke)" stroke-width="1.2"/>
        <path d="M -37 19 Q -12 31 19 29 Q 31 27 37 0 M 19 29 L 17 48 M 34 11 L 45 14" stroke="url(#aodAmberStroke)" stroke-width="1.25"/>
        <path d="M -21 53 C -20 57.5 -13 57.5 -11 53 M 11 53 C 13 57.5 20 57.5 21 53" stroke="url(#aodInnerStroke)" stroke-width="1.15"/>
      `;

    case 'adultCloud':
      return `
        <!-- 云团静眠雀：三瓣蓬松云冠与颈肩四瓣波浪云领 -->
        <path d="M -52 14 C -53 -14 -40 -48 0 -48 C 40 -48 53 -14 52 14 C 50 40 31 53 0 53 C -31 53 -50 40 -52 14 Z" stroke="url(#aodRimStroke)" stroke-width="1.45"/>
        <path d="M -14 -47 C -19 -58 -8 -61 -5 -56 C -4 -66 5 -66 6 -56 C 10 -61 19 -57 14 -47" stroke="url(#aodRimStroke)" stroke-width="1.3"/>
        <path d="M -38 -6 C -30 4 -20 4 -14 -2 C -8 6 8 6 14 -2 C 20 4 30 4 38 -6" stroke="url(#aodInnerStroke)" stroke-width="1.2"/>
        <path d="M -49 -1 C -59 12 -58 31 -43 37 M 49 -1 C 59 12 58 31 43 37" stroke="url(#aodInnerStroke)" stroke-width="1.2"/>
        <path d="M -22 53 C -21 57.5 -14 57.5 -12 53 M 12 53 C 14 57.5 21 57.5 22 53" stroke="url(#aodInnerStroke)" stroke-width="1.15"/>
      `;

    case 'adultPlain':
    default:
      return `
        <!-- 素釉晨雀：对称双飞羽冠与腹际暖琥珀空心胸扣微环 -->
        <path d="M -47 12 C -47 -22 -32 -49 0 -49 C 32 -49 47 -22 47 12 C 46 40 27 53 0 53 C -27 53 -46 40 -47 12 Z" stroke="url(#aodRimStroke)" stroke-width="1.45"/>
        <path d="M -5 -48 C -15 -59 -27 -63 -34 -69 C -32 -58 -24 -51 -11 -48" stroke="url(#aodRimStroke)" stroke-width="1.3"/>
        <path d="M 5 -48 C 15 -59 27 -63 34 -69 C 32 -58 24 -51 11 -48" stroke="url(#aodRimStroke)" stroke-width="1.3"/>
        <path d="M -43 -12 C -57 6 -56 32 -40 39 M 43 -12 C 57 6 56 32 40 39" stroke="url(#aodInnerStroke)" stroke-width="1.25"/>
        <circle cx="0" cy="31" r="4.6" stroke="url(#aodAmberStroke)" stroke-width="1.3"/>
        <path d="M -21 53 C -20 57.5 -13 57.5 -11 53 M 11 53 C 13 57.5 20 57.5 21 53" stroke="url(#aodInnerStroke)" stroke-width="1.15"/>
      `;
  }
}

function renderSleepingFace(
  spec: RearPet3dBodySpec,
  expression: PetMoodExpression,
): string {
  const eyeCx = spec.eyeSpacingUnits;
  const eyeCy = spec.faceCenterYUnits;
  const beakY = eyeCy + 7.2;

  const leftEye = `M ${(-eyeCx - 6.8).toFixed(1)} ${(eyeCy - 0.5).toFixed(1)} Q ${(-eyeCx).toFixed(1)} ${(eyeCy + 3.8).toFixed(1)} ${(-eyeCx + 6.8).toFixed(1)} ${(eyeCy - 0.5).toFixed(1)}`;
  const rightEye = `M ${(eyeCx - 6.8).toFixed(1)} ${(eyeCy - 0.5).toFixed(1)} Q ${eyeCx.toFixed(1)} ${(eyeCy + 3.8).toFixed(1)} ${(eyeCx + 6.8).toFixed(1)} ${(eyeCy - 0.5).toFixed(1)}`;
  const leftLash = `M ${(-eyeCx - 7.5).toFixed(1)} ${(eyeCy + 0.5).toFixed(1)} L ${(-eyeCx - 9.2).toFixed(1)} ${(eyeCy - 1.2).toFixed(1)}`;
  const rightLash = `M ${(eyeCx + 7.5).toFixed(1)} ${(eyeCy + 0.5).toFixed(1)} L ${(eyeCx + 9.2).toFixed(1)} ${(eyeCy - 1.2).toFixed(1)}`;

  // 虚弱态改为轻忧微皱细线，常规与其余状态维持安详柔和闭眸
  const eyeMarkup =
    expression === 'sick'
      ? `
        <path d="M ${(-eyeCx - 4.8).toFixed(1)} ${(eyeCy - 2.5).toFixed(1)} L ${(-eyeCx + 4.8).toFixed(1)} ${(eyeCy + 2.5).toFixed(1)} M ${(-eyeCx + 4.8).toFixed(1)} ${(eyeCy - 2.5).toFixed(1)} L ${(-eyeCx - 4.8).toFixed(1)} ${(eyeCy + 2.5).toFixed(1)}" stroke="url(#aodInnerStroke)" stroke-width="1.35"/>
        <path d="M ${(eyeCx - 4.8).toFixed(1)} ${(eyeCy - 2.5).toFixed(1)} L ${(eyeCx + 4.8).toFixed(1)} ${(eyeCy + 2.5).toFixed(1)} M ${(eyeCx + 4.8).toFixed(1)} ${(eyeCy - 2.5).toFixed(1)} L ${(eyeCx - 4.8).toFixed(1)} ${(eyeCy + 2.5).toFixed(1)}" stroke="url(#aodInnerStroke)" stroke-width="1.35"/>
      `
      : `
        <path d="${leftEye}" stroke="url(#aodRimStroke)" stroke-width="1.45"/>
        <path d="${rightEye}" stroke="url(#aodRimStroke)" stroke-width="1.45"/>
        <path d="${leftLash}" stroke="url(#aodInnerStroke)" stroke-width="1.05" stroke-opacity="0.72"/>
        <path d="${rightLash}" stroke="url(#aodInnerStroke)" stroke-width="1.05" stroke-opacity="0.72"/>
      `;

  // 与亮屏雕塑圆喙同源的圆润细线小喙
  const beakMarkup = `
    <path d="M -6.2 ${(beakY - 1.8).toFixed(1)} C -3.2 ${(beakY - 5.2).toFixed(1)} 3.2 ${(beakY - 5.2).toFixed(1)} 6.2 ${(beakY - 1.8).toFixed(1)} C 4.2 ${(beakY + 3.0).toFixed(1)} 1.6 ${(beakY + 4.4).toFixed(1)} 0 ${(beakY + 4.4).toFixed(1)} C -1.6 ${(beakY + 4.4).toFixed(1)} -4.2 ${(beakY + 3.0).toFixed(1)} -6.2 ${(beakY - 1.8).toFixed(1)} Z" stroke="url(#aodAmberStroke)" stroke-width="1.3"/>
  `;

  return `${eyeMarkup}${beakMarkup}`;
}

function renderSleepCue(spec: RearPet3dBodySpec): string {
  const baseX = (spec.headWidthUnits * 0.5 + 8).toFixed(1);
  const baseY = (spec.headTopYUnits - 4).toFixed(1);
  const bx = Number(baseX);
  const by = Number(baseY);
  return `
    <g stroke="#6E675F" stroke-width="1.05" stroke-opacity="0.65">
      <path d="M ${bx} ${by} H ${bx + 6} L ${bx} ${by + 6} H ${bx + 6}"/>
      <path d="M ${bx + 9} ${by - 9} H ${bx + 13.5} L ${bx + 9} ${by - 4.5} H ${bx + 13.5}" stroke-opacity="0.4"/>
    </g>
  `;
}

function renderAodSignalRing(spec: RearPet3dBodySpec): string {
  const orbY = (spec.headTopYUnits - 26).toFixed(1);
  return `
    <g class="aod-signal-ring">
      <circle cx="0" cy="${orbY}" r="9.5" stroke="url(#aodAmberStroke)" stroke-width="1.15" stroke-opacity="0.7"/>
      <circle cx="0" cy="${orbY}" r="3.4" stroke="url(#aodAmberStroke)" stroke-width="1.2"/>
    </g>
  `;
}

function renderAodAccessories(
  spec: RearPet3dBodySpec,
  inputs: PetStateMachineInputs,
): string {
  if (spec.key === 'egg') return '';
  const parts: string[] = [];
  const throatY = spec.faceCenterYUnits + 16;

  if (inputs.accNeck > 0) {
    parts.push(renderAodNeckAccessory(inputs.accNeck, spec, throatY));
  }
  if (inputs.accHead > 0) {
    parts.push(renderAodHeadAccessory(inputs.accHead, spec));
  }
  if (inputs.accFace > 0) {
    parts.push(renderAodFaceAccessory(inputs.accFace, spec));
  }

  return parts.join('');
}

function renderAodHeadAccessory(head: number, spec: RearPet3dBodySpec): string {
  switch (head) {
    case 1: {
      const sideX = spec.headWidthUnits * 0.5 + 3.5;
      const earY = spec.faceCenterYUnits - 2;
      const archTopY = spec.headTopYUnits - 21;
      return `
        <g class="aod-acc-head" stroke="url(#aodRimStroke)" stroke-width="1.15">
          <path d="M ${(-sideX).toFixed(1)} ${(earY - 6).toFixed(1)} C ${(-sideX - 2).toFixed(1)} ${archTopY.toFixed(1)} ${(sideX + 2).toFixed(1)} ${archTopY.toFixed(1)} ${sideX.toFixed(1)} ${(earY - 6).toFixed(1)}"/>
          <rect x="${(-sideX - 5).toFixed(1)}" y="${(earY - 9).toFixed(1)}" width="8.5" height="19" rx="4.2" stroke="url(#aodInnerStroke)"/>
          <rect x="${(sideX - 3.5).toFixed(1)}" y="${(earY - 9).toFixed(1)}" width="8.5" height="19" rx="4.2" stroke="url(#aodInnerStroke)"/>
          <circle cx="${(sideX + 1.2).toFixed(1)}" cy="${earY.toFixed(1)}" r="2.2" stroke="url(#aodAmberStroke)" stroke-width="1.15"/>
        </g>
      `;
    }
    case 2: {
      const cy = spec.headTopYUnits - 4;
      const halfW = Math.min(38, spec.crownWidthUnits * 0.54);
      return `
        <g class="aod-acc-head" transform="translate(-2, ${cy.toFixed(1)}) rotate(-10)" stroke="url(#aodRimStroke)" stroke-width="1.15">
          <path d="M ${(-halfW).toFixed(1)} 4 C ${(-halfW - 3).toFixed(1)} -12 -14 -20 6 -18 C 24 -16 ${halfW.toFixed(1)} -6 ${(halfW - 3).toFixed(1)} 5 C 18 10 -18 10 ${(-halfW).toFixed(1)} 4 Z"/>
          <path d="M ${(-halfW + 4).toFixed(1)} 5 Q 0 11 ${(halfW - 5).toFixed(1)} 5" stroke="url(#aodInnerStroke)" stroke-width="1.0"/>
          <circle cx="3" cy="-21.5" r="2.8" stroke="url(#aodAmberStroke)" stroke-width="1.15"/>
        </g>
      `;
    }
    case 3: {
      const cy = spec.headTopYUnits - 4;
      const halfW = Math.min(41, spec.crownWidthUnits * 0.58);
      return `
        <g class="aod-acc-head" transform="translate(0, ${cy.toFixed(1)})" stroke="url(#aodRimStroke)" stroke-width="1.15">
          <path d="M ${(-halfW).toFixed(1)} 7 C -30 -3 -24 -7 -21 -18 C -17 -25 17 -25 21 -18 C 24 -7 30 -3 ${halfW.toFixed(1)} 7 C 20 13 -20 13 ${(-halfW).toFixed(1)} 7 Z"/>
          <path d="M -23 -6 Q 0 0 23 -6" stroke="url(#aodInnerStroke)" stroke-width="1.0"/>
          <circle cx="0" cy="-2.5" r="2.8" stroke="url(#aodAmberStroke)" stroke-width="1.15"/>
        </g>
      `;
    }
    default: {
      const cy = spec.headTopYUnits - 9;
      return `
        <g class="aod-acc-head" transform="translate(0, ${cy.toFixed(1)})" stroke="url(#aodRimStroke)" stroke-width="1.15">
          <path d="M -18 7 L -20 -9 C -16 -12 -11 -4 -7 0 C -3 -6 0 -11 0 -11 C 0 -11 3 -6 7 0 C 11 -4 16 -12 20 -9 L 18 7 C 7 10 -7 10 -18 7 Z"/>
          <circle cx="0" cy="-14.5" r="3.2" stroke="url(#aodAmberStroke)" stroke-width="1.2"/>
        </g>
      `;
    }
  }
}

function renderAodFaceAccessory(face: number, spec: RearPet3dBodySpec): string {
  const eyeCx = spec.eyeSpacingUnits;
  const eyeCy = spec.faceCenterYUnits;

  switch (face) {
    case 1: {
      const r = 10.6;
      const bridge = eyeCx - r;
      return `
        <g class="aod-acc-face" stroke="url(#aodInnerStroke)" stroke-width="1.15">
          <circle cx="${(-eyeCx).toFixed(1)}" cy="${eyeCy.toFixed(1)}" r="${r}"/>
          <circle cx="${eyeCx.toFixed(1)}" cy="${eyeCy.toFixed(1)}" r="${r}"/>
          <path d="M ${(-bridge).toFixed(1)} ${eyeCy.toFixed(1)} Q 0 ${(eyeCy - 3.6).toFixed(1)} ${bridge.toFixed(1)} ${eyeCy.toFixed(1)}"/>
        </g>
      `;
    }
    case 2: {
      const r = 11;
      return `
        <g class="aod-acc-face">
          <circle cx="${eyeCx.toFixed(1)}" cy="${eyeCy.toFixed(1)}" r="${r}" stroke="url(#aodInnerStroke)" stroke-width="1.2"/>
          <path d="M ${(eyeCx + r).toFixed(1)} ${(eyeCy + 2).toFixed(1)} C ${(eyeCx + 15).toFixed(1)} ${(eyeCy + 11).toFixed(1)} ${(eyeCx + 12).toFixed(1)} ${(eyeCy + 21).toFixed(1)} ${(eyeCx + 14).toFixed(1)} ${(eyeCy + 29).toFixed(1)}" stroke="url(#aodInnerStroke)" stroke-width="1.0" stroke-dasharray="1.8 1.8"/>
          <circle cx="${(eyeCx + 14.5).toFixed(1)}" cy="${(eyeCy + 32).toFixed(1)}" r="2.2" stroke="url(#aodAmberStroke)" stroke-width="1.15"/>
        </g>
      `;
    }
    default: {
      const r = 11;
      const bridge = eyeCx - r;
      return `
        <g class="aod-acc-face" stroke="url(#aodRimStroke)" stroke-width="1.3">
          <circle cx="${(-eyeCx).toFixed(1)}" cy="${eyeCy.toFixed(1)}" r="${r}"/>
          <circle cx="${eyeCx.toFixed(1)}" cy="${eyeCy.toFixed(1)}" r="${r}"/>
          <path d="M ${(-bridge).toFixed(1)} ${eyeCy.toFixed(1)} Q 0 ${(eyeCy - 3.2).toFixed(1)} ${bridge.toFixed(1)} ${eyeCy.toFixed(1)}"/>
          <line x1="${(-eyeCx - 4).toFixed(1)}" y1="${(eyeCy - 4).toFixed(1)}" x2="${(-eyeCx - 1).toFixed(1)}" y2="${(eyeCy - 7).toFixed(1)}" stroke="url(#aodAmberStroke)" stroke-width="1.05" stroke-opacity="0.72"/>
          <line x1="${(eyeCx - 4).toFixed(1)}" y1="${(eyeCy - 4).toFixed(1)}" x2="${(eyeCx - 1).toFixed(1)}" y2="${(eyeCy - 7).toFixed(1)}" stroke="url(#aodAmberStroke)" stroke-width="1.05" stroke-opacity="0.72"/>
        </g>
      `;
    }
  }
}

function renderAodNeckAccessory(
  neck: number,
  spec: RearPet3dBodySpec,
  throatY: number,
): string {
  const halfNeck = Math.min(41, spec.neckWidthUnits * 0.42);
  const topY = throatY + 4;

  switch (neck) {
    case 1:
      return `
        <g class="aod-acc-neck" stroke="url(#aodInnerStroke)" stroke-width="1.15">
          <path d="M ${(-halfNeck).toFixed(1)} ${topY.toFixed(1)} C -16 ${(topY + 12).toFixed(1)} 16 ${(topY + 12).toFixed(1)} ${halfNeck.toFixed(1)} ${topY.toFixed(1)} C ${(halfNeck + 1).toFixed(1)} ${(topY + 7).toFixed(1)} ${(halfNeck - 2).toFixed(1)} ${(topY + 13).toFixed(1)} ${(halfNeck - 8).toFixed(1)} ${(topY + 15).toFixed(1)} C 14 ${(topY + 21).toFixed(1)} -14 ${(topY + 21).toFixed(1)} ${(-halfNeck + 8).toFixed(1)} ${(topY + 15).toFixed(1)} Z"/>
          <path d="M 14 ${(topY + 14).toFixed(1)} C 21 ${(topY + 17).toFixed(1)} 25 ${(topY + 26).toFixed(1)} 21 ${(topY + 32).toFixed(1)} C 16 ${(topY + 33).toFixed(1)} 11 ${(topY + 28).toFixed(1)} 10 ${(topY + 19).toFixed(1)}"/>
          <circle cx="14" cy="${(topY + 21).toFixed(1)}" r="3.6" stroke="url(#aodAmberStroke)" stroke-width="1.2"/>
        </g>
      `;
    case 2:
      return `
        <g class="aod-acc-neck">
          <path d="M -23 ${(topY + 2).toFixed(1)} Q 0 ${(topY + 20).toFixed(1)} 23 ${(topY + 2).toFixed(1)}" stroke="url(#aodInnerStroke)" stroke-width="1.15"/>
          <circle cx="0" cy="${(topY + 20).toFixed(1)}" r="4.0" stroke="url(#aodAmberStroke)" stroke-width="1.25"/>
        </g>
      `;
    case 3:
      return `
        <g class="aod-acc-neck" transform="translate(0, ${(topY + 10).toFixed(1)})" stroke="url(#aodInnerStroke)" stroke-width="1.15">
          <path d="M -2 -1 C -10 -8 -18 -7 -17 0 C -18 7 -10 8 -2 1 Z"/>
          <path d="M 2 -1 C 10 -8 18 -7 17 0 C 18 7 10 8 2 1 Z" stroke="url(#aodAmberStroke)"/>
          <rect x="-3" y="-3.2" width="6" height="6.4" rx="2.6" stroke="url(#aodRimStroke)"/>
        </g>
      `;
    case 4: {
      const halfShoulder = Math.min(47, spec.shoulderWidthUnits * 0.43);
      return `
        <g class="aod-acc-neck" stroke="url(#aodInnerStroke)" stroke-width="1.15">
          <path d="M ${(-halfShoulder).toFixed(1)} ${(topY + 20).toFixed(1)} C -40 ${(topY + 4).toFixed(1)} -22 ${(topY - 1).toFixed(1)} 0 ${(topY - 1).toFixed(1)} C 22 ${(topY - 1).toFixed(1)} 40 ${(topY + 4).toFixed(1)} ${halfShoulder.toFixed(1)} ${(topY + 20).toFixed(1)} C 30 ${(topY + 28).toFixed(1)} 13 ${(topY + 28).toFixed(1)} 2 ${(topY + 23).toFixed(1)} L 0 ${(topY + 10).toFixed(1)} L -2 ${(topY + 23).toFixed(1)} C -13 ${(topY + 28).toFixed(1)} -30 ${(topY + 28).toFixed(1)} ${(-halfShoulder).toFixed(1)} ${(topY + 20).toFixed(1)} Z"/>
          <rect x="-6.5" y="${(topY + 7).toFixed(1)}" width="13" height="4.4" rx="2.2" stroke="url(#aodAmberStroke)" stroke-width="1.15"/>
        </g>
      `;
    }
    default:
      return `
        <g class="aod-acc-neck">
          <path d="M -32 ${(topY + 1).toFixed(1)} Q 0 ${(topY + 10).toFixed(1)} 32 ${(topY + 1).toFixed(1)} L 0 ${(topY + 28).toFixed(1)} Z" stroke="url(#aodInnerStroke)" stroke-width="1.2"/>
          <circle cx="0" cy="${(topY + 32.5).toFixed(1)}" r="3.6" stroke="url(#aodAmberStroke)" stroke-width="1.2"/>
        </g>
      `;
  }
}
