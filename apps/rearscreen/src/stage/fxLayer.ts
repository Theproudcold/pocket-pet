import {
  triggerRearHaptic,
  type RearHapticKind,
  type RearHapticTelemetry,
} from '../haptics.js';
import { triggerRearSound } from '../sound.js';

export interface RearFxOptions {
  originPctX?: number;
  originPctY?: number;
  sparkCount?: number;
  comboTier?: number;
}

/** 同时在场的背屏 DOM 特效节点上限，防止高速连点在受限 WebView 堆积掉帧 */
const MAX_REAR_FX_NODES = 24;

/** 触发背屏分级触觉、涟漪波纹、火花粒子与浮字反馈，并返回最新触觉遥测 */
export function emitRearFxToLayer(params: {
  fxLayer: HTMLElement | null;
  hapticKind: RearHapticKind;
  isMamlRuntime: boolean;
  floatText?: string;
  options?: RearFxOptions;
}): RearHapticTelemetry {
  const { fxLayer, hapticKind, isMamlRuntime, floatText, options = {} } = params;
  const lastHaptic = triggerRearHaptic(hapticKind, isMamlRuntime);
  const lastSound = triggerRearSound(hapticKind, isMamlRuntime);
  const telemetryEl = document.getElementById('hapticTelemetry');
  if (telemetryEl && lastHaptic) {
    telemetryEl.textContent = `${lastHaptic.label} [${lastHaptic.timelineMs.join(', ')}ms]`;
  }
  const soundTelemetryEl = document.getElementById('soundTelemetry');
  if (soundTelemetryEl) {
    soundTelemetryEl.textContent = lastSound.played
      ? `${lastSound.label} (${lastSound.cue})`
      : '静音 / 待触发';
  }
  if (!fxLayer) return lastHaptic;

  const originX = options.originPctX ?? 50;
  const originY = options.originPctY ?? 50;
  const comboTier = options.comboTier ?? 1;
  const sparkCount = options.sparkCount ?? 0;
  const incomingCount =
    1 + (comboTier >= 3 ? 1 : 0) + sparkCount + (floatText ? 1 : 0);

  // 超出并发上限时先回收最早特效节点，保持 WebView 合成层轻量稳定
  while (
    fxLayer.childElementCount + incomingCount > MAX_REAR_FX_NODES &&
    fxLayer.firstElementChild
  ) {
    fxLayer.firstElementChild.remove();
  }

  const fragment = document.createDocumentFragment();
  const originLeft = `${originX.toFixed(1)}%`;
  const originTop = `${originY.toFixed(1)}%`;

  const ripple = document.createElement('div');
  ripple.className = `rear-ripple tier-${comboTier}`;
  ripple.style.left = originLeft;
  ripple.style.top = originTop;
  fragment.appendChild(ripple);
  window.setTimeout(() => ripple.remove(), 660);

  // T3 起追加外圈副色扩散波纹，增强高连击冲击张力
  if (comboTier >= 3) {
    const outerRipple = document.createElement('div');
    outerRipple.className = `rear-ripple secondary tier-${comboTier}`;
    outerRipple.style.left = originLeft;
    outerRipple.style.top = originTop;
    fragment.appendChild(outerRipple);
    window.setTimeout(() => outerRipple.remove(), 780);
  }

  for (let i = 0; i < sparkCount; i += 1) {
    const spark = document.createElement('div');
    spark.className =
      comboTier >= 2 && i % 3 === 0
        ? `rear-spark star tier-${comboTier}`
        : `rear-spark tier-${comboTier}`;
    const angle =
      (Math.PI * 2 * i) / sparkCount - Math.PI / 2 + (Math.random() - 0.5) * 0.4;
    const distance = 46 + comboTier * 8 + Math.random() * 32;
    spark.style.left = originLeft;
    spark.style.top = originTop;
    spark.style.setProperty('--dx', `${(Math.cos(angle) * distance).toFixed(1)}px`);
    spark.style.setProperty('--dy', `${(Math.sin(angle) * distance - 14).toFixed(1)}px`);
    fragment.appendChild(spark);
    window.setTimeout(() => spark.remove(), 760);
  }

  if (floatText) {
    const note = document.createElement('div');
    note.className = 'rear-float-note';
    note.textContent = floatText;
    fragment.appendChild(note);
    window.setTimeout(() => note.remove(), 900);
  }

  fxLayer.appendChild(fragment);
  return lastHaptic;
}
