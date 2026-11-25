/** 由 scripts/import-riv-asset.mjs 维护；未导入终稿 pet.riv 前默认 hasRivAsset = false，自动降级陶瓷矢量渲染器 */
export interface RearRivAssetManifest {
  readonly hasRivAsset: boolean;
  readonly rivAssetSrc: string;
  readonly sizeBytes: number;
  readonly sha256: string;
  readonly importedAt: string | null;
  readonly detectedCoreSymbols: readonly string[];
  readonly detectedOptionalSymbols: readonly string[];
}

export const REAR_RIV_ASSET_MANIFEST: RearRivAssetManifest = {
  hasRivAsset: false,
  rivAssetSrc: './pet.riv',
  sizeBytes: 0,
  sha256: '',
  importedAt: null,
  detectedCoreSymbols: [],
  detectedOptionalSymbols: [],
};
