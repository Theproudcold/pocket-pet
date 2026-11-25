import type { BandSnapshotLite } from '@pocket-pet/protocol';

const MOOD_STATUS_LABELS: Record<number, string> = {
  0: '安静陪伴中',
  1: '心情很不错',
  2: '有点饿了',
  3: '犯困小憩中',
  4: '有点没精神',
  5: '专注伴工中',
  6: '等你轻拍板',
  7: 'Mac 收音中',
  8: '轻声回复中',
};

export function getBandMoodLabel(snapshot: BandSnapshotLite): string {
  if (snapshot.voice.st === 'listening') return 'Mac 麦收音中';
  if (snapshot.voice.st === 'speaking' && snapshot.voice.sub) {
    return snapshot.voice.sub;
  }
  if (snapshot.pet.sick) return '需要照料';
  if (snapshot.agent.on && snapshot.agent.cnt > 0 && snapshot.agent.task) {
    return snapshot.agent.task;
  }
  return MOOD_STATUS_LABELS[snapshot.pet.mood] ?? '安静陪伴中';
}

/**
 * 方向 A 纯黑 OLED 轻量化陶瓷釉丸静帧渲染器：
 * 严禁在手环端加载 Rive WASM；以极简 SVG/静态轮廓 + CSS 呼吸过渡保持黑底清晰度。
 */
export function renderBandPetSvg(snapshot: BandSnapshotLite): string {
  const { mood, stage, sick } = snapshot.pet;
  const isWaiting = mood === 6;
  const isHappy = mood === 1;
  const isSleepy = mood === 3;
  const isWorking = mood === 5;
  const isEgg = stage === 0;

  // 纯黑画布下用温润瓷白渐变 + 暖琥珀微点，绝不堆砌高饱和色块
  const rimStroke = sick
    ? '#D64545'
    : isWaiting || isWorking
      ? '#D97736'
      : 'rgba(247,246,242,0.45)';

  if (isEgg) {
    return `
      <svg viewBox="0 0 120 120" class="pet-svg" aria-hidden="true">
        <defs>
          <radialGradient id="eggGlow" cx="42%" cy="32%" r="65%">
            <stop offset="0%" stop-color="#FDFBF7"/>
            <stop offset="72%" stop-color="#E5DDD1"/>
            <stop offset="100%" stop-color="#BFB5A6"/>
          </radialGradient>
        </defs>
        <ellipse cx="60" cy="64" rx="34" ry="42" fill="url(#eggGlow)" stroke="${rimStroke}" stroke-width="2"/>
        <circle cx="51" cy="46" r="4" fill="#FFFFFF" opacity="0.8"/>
        <circle cx="72" cy="70" r="4" fill="#D97736" opacity="0.85"/>
      </svg>
    `;
  }

  let eyes = `
    <circle cx="46" cy="58" r="4.5" fill="#1C1B1A"/>
    <circle cx="74" cy="58" r="4.5" fill="#1C1B1A"/>
    <circle cx="47.5" cy="56.5" r="1.4" fill="#FFFFFF"/>
    <circle cx="75.5" cy="56.5" r="1.4" fill="#FFFFFF"/>
  `;
  if (isHappy) {
    eyes = `
      <path d="M40 59 Q46 53 52 59" fill="none" stroke="#1C1B1A" stroke-width="3" stroke-linecap="round"/>
      <path d="M68 59 Q74 53 80 59" fill="none" stroke="#1C1B1A" stroke-width="3" stroke-linecap="round"/>
    `;
  } else if (isSleepy) {
    eyes = `
      <path d="M41 59 H51" stroke="#1C1B1A" stroke-width="2.6" stroke-linecap="round"/>
      <path d="M69 59 H79" stroke="#1C1B1A" stroke-width="2.6" stroke-linecap="round"/>
    `;
  } else if (sick) {
    eyes = `
      <path d="M42 55 L50 61 M50 55 L42 61" stroke="#1C1B1A" stroke-width="2.4" stroke-linecap="round"/>
      <path d="M70 55 L78 61 M78 55 L70 61" stroke="#1C1B1A" stroke-width="2.4" stroke-linecap="round"/>
    `;
  }

  const beak = isWaiting
    ? `<polygon points="56,64 64,64 60,71" fill="#D97736"/>`
    : `<ellipse cx="60" cy="66" rx="4.2" ry="2.8" fill="#D97736"/>`;

  const crestDot = isWaiting || isWorking
    ? `<circle cx="60" cy="21" r="4.2" fill="#D97736"/>`
    : `<path d="M56 24 Q60 16 64 24" fill="none" stroke="#D97736" stroke-width="2.4" stroke-linecap="round"/>`;

  return `
    <svg viewBox="0 0 120 120" class="pet-svg" aria-hidden="true">
      <defs>
        <radialGradient id="ceramicBody" cx="38%" cy="28%" r="72%">
          <stop offset="0%" stop-color="#FFFDF9"/>
          <stop offset="68%" stop-color="#EBE5DA"/>
          <stop offset="100%" stop-color="#C8BFB2"/>
        </radialGradient>
      </defs>
      ${crestDot}
      <ellipse cx="60" cy="64" rx="40" ry="38" fill="url(#ceramicBody)" stroke="${rimStroke}" stroke-width="2.2"/>
      <ellipse cx="44" cy="40" rx="12" ry="6" fill="#FFFFFF" opacity="0.52" transform="rotate(-18 44 40)"/>
      ${eyes}
      ${beak}
      <circle cx="38" cy="66" r="4" fill="#D97736" opacity="0.22"/>
      <circle cx="82" cy="66" r="4" fill="#D97736" opacity="0.22"/>
    </svg>
  `;
}
