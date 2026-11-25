export const MAX_RPK_BYTES: number;

export interface RpkValidationResult {
  ok: boolean;
  sizeBytes: number;
  packageName?: string | null;
  versionName?: string | null;
  errors: string[];
}

export interface RpkImportResult extends RpkValidationResult {
  targetPath: string;
  copied: boolean;
}

export function readAndroidApplicationId(repoRoot?: string): string | null;
export function extractZipEntryText(buffer: Buffer, targetPath: string): string | null;
export function validateRpkFile(
  rpkPath: string,
  expectedPackage?: string | null
): RpkValidationResult;
export function importBandRpk(
  rpkPath: string,
  options?: {
    repoRoot?: string;
    dryRun?: boolean;
    expectedPackage?: string | null;
    targetPath?: string;
  }
): RpkImportResult;
