import type { RearScreenCalibration, RearScreenStyleMode } from '@pocket-pet/protocol';

// 与 Flutter 的 rear_layout.dart 由同一份两机型样例约束。所有坐标均为背屏逻辑像素。
export function rearLayout(cal: RearScreenCalibration, style: RearScreenStyleMode) {
  const { canvasWidth: w, canvasHeight: h, cornerRadius: radius } = cal;
  const cutout = Math.max(cal.cutoutWidth, cal.preset === 'mi17promax' ? 296 : 282);
  const dy = Math.max(-16, Math.min(16, cal.offsetY));
  // 最靠近圆角的审批框内缩 10px。向右校准不能让它离开圆弧。
  const distance = Math.max(0, radius - (44 - Math.abs(dy)));
  const inset = Math.ceil(radius - Math.sqrt(radius * radius - distance * distance));
  const dx = Math.max(-15, Math.min(16, 46 - inset, cal.offsetX));
  const width = w - cutout - 52;
  const height = h - 68;
  const left = cutout + 16 + dx;
  const top = 34 + dy;
  const petSize = { editorial: 288, zen: 338, companion: 248, flip: 228 }[style];
  const petLeft = style === 'zen' ? (width - petSize) / 2 - 22 : style === 'companion' ? 4 : 6;
  const clockRight = style === 'zen' ? 6 : style === 'editorial' ? 10 : 8;
  const gap = style === 'editorial' ? 18 : 16;
  const clockWidth = style === 'zen' ? 212 : width - petLeft - petSize - gap - clockRight;
  return {
    left, top, width, height, petSize, petLeft, clockWidth, clockRight,
    // 极简时钟不能贴在右上圆弧，需留足整个矩形热区。
    clockInset: style === 'zen' ? 14 : 0,
    // 照料栏左右各内缩 10，边框和内边距各 13，三个列间隙各 10。
    careLeft: left + 23, careTop: top + height - 101, careWidth: (width - 76) / 4,
    approvalLeft: left + 39, approvalTop: top + height - 117, approvalWidth: (width - 92) / 2,
  };
}
