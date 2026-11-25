/**
 * 小米手环目标机型屏幕预设（默认聚焦小米手环 9 胶囊跑道屏）。
 */
export type BandModelId = 'mi_band_9' | 'mi_band_10' | 'mi_band_9_pro';

export interface BandScreenPreset {
  id: BandModelId;
  label: string;
  formFactor: 'pill' | 'rect';
  width: number;
  height: number;
  logicalDp: number;
  borderRadius: number;
  safeTop: number;
  safeBottom: number;
  safeSide: number;
}

export const DEFAULT_BAND_MODEL: BandModelId = 'mi_band_9';

export const BAND_SCREEN_PRESETS: Record<BandModelId, BandScreenPreset> = {
  mi_band_9: {
    id: 'mi_band_9',
    label: '小米手环 9 (192×490)',
    formFactor: 'pill',
    width: 192,
    height: 490,
    logicalDp: 96,
    borderRadius: 96,
    safeTop: 38,
    safeBottom: 38,
    safeSide: 12,
  },
  mi_band_10: {
    id: 'mi_band_10',
    label: '小米手环 10 (212×520)',
    formFactor: 'pill',
    width: 212,
    height: 520,
    logicalDp: 106,
    borderRadius: 106,
    safeTop: 40,
    safeBottom: 40,
    safeSide: 14,
  },
  mi_band_9_pro: {
    id: 'mi_band_9_pro',
    label: '小米手环 9 Pro (336×480)',
    formFactor: 'rect',
    width: 336,
    height: 480,
    logicalDp: 168,
    borderRadius: 48,
    safeTop: 24,
    safeBottom: 24,
    safeSide: 18,
  },
};
