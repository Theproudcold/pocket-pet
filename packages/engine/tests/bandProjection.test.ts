import { describe, expect, it } from 'vitest';
import {
  BAND_SNAPSHOT_MAX_BYTES,
  type PocketPetSnapshot,
} from '@pocket-pet/protocol';
import bandGoldenFixture from '@pocket-pet/protocol/band-golden-cases.json';
import { projectBandSnapshot } from '../src/bandProjection.js';

describe('projectBandSnapshot 跨语言 Golden Tests（小米手环精简投影）', () => {
  for (const testCase of bandGoldenFixture.cases) {
    it(`${testCase.name}: ${testCase.description}`, () => {
      const initial = structuredClone(testCase.initialState) as unknown as PocketPetSnapshot;
      const before = JSON.stringify(initial);

      const actual = projectBandSnapshot(initial, testCase.nowMs);
      expect(actual).toEqual(testCase.expected);

      // 不变量：严禁修改入参快照
      expect(JSON.stringify(initial)).toBe(before);

      // 红线：单包 UTF-8 字节体积 <= 1200 字节，且绝不泄露命令或 Diff 明文
      const encoded = JSON.stringify(actual);
      const byteLength = Buffer.byteLength(encoded, 'utf8');
      expect(byteLength).toBeLessThanOrEqual(BAND_SNAPSHOT_MAX_BYTES);
      expect(encoded).not.toContain('commandPreview');
      expect(encoded).not.toContain('diffPreview');
      expect(encoded).not.toContain('secret_diff');
    });
  }
});
