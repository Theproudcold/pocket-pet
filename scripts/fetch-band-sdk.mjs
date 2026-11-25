#!/usr/bin/env node
/**
 * 小米官方穿戴互联 SDK（xms-wearable-lib_1.4_release.aar）本地拉取与 SHA-256 校验脚本。
 *
 * 原则：
 * - 不将第三方闭源二进制提交进 Git（apps/mobile/android/app/libs/*.aar 已列入 .gitignore）；
 * - 从小米官方公开示例包 CDN 下载，强制校验 ZIP 与 AAR 的双层 SHA-256，防篡改。
 */

import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { inflateRawSync } from 'node:zlib';

const __dirname = dirname(fileURLToPath(import.meta.url));
const rootDir = resolve(__dirname, '..');

export const OFFICIAL_DEMO_ZIP_URL =
  'https://cdn.cnbj3-fusion.fds.api.mi-img.com/quickapp-vela/interconnect_dev_test_demo.zip';
export const EXPECTED_ZIP_SHA256 =
  '8e3d74eebda558e2bef45e32f0965c5b77ef939a06cdc55136929f9427a95ca7';
export const EXPECTED_AAR_ENTRY =
  'interconnect_dev_test_demo/libs/xms-wearable-lib_1.4_release.aar';
export const EXPECTED_AAR_SHA256 =
  '9c40fd1c5409bb948523d503af71e2978ae522c35636afe7d64f474c0f6bc195';
export const TARGET_AAR_PATH = resolve(
  rootDir,
  'apps/mobile/android/app/libs/xms-wearable-lib_1.4_release.aar'
);

const ZIP_LOCAL_HEADER_MAGIC = 0x04034b50;
const ZIP_CENTRAL_HEADER_MAGIC = 0x02014b50;
const ZIP_EOCD_MAGIC = 0x06054b50;

function sha256Hex(buffer) {
  return createHash('sha256').update(buffer).digest('hex');
}

function extractZipEntryBuffer(buffer, targetSuffix) {
  if (buffer.length < 22 || buffer.readUInt32LE(0) !== ZIP_LOCAL_HEADER_MAGIC) {
    return null;
  }
  const searchStart = Math.max(0, buffer.length - 65557);
  let eocdOffset = -1;
  for (let i = buffer.length - 22; i >= searchStart; i -= 1) {
    if (buffer.readUInt32LE(i) === ZIP_EOCD_MAGIC) {
      eocdOffset = i;
      break;
    }
  }
  if (eocdOffset < 0) return null;

  const centralDirSize = buffer.readUInt32LE(eocdOffset + 12);
  const centralDirOffset = buffer.readUInt32LE(eocdOffset + 16);
  const centralDirEnd = Math.min(buffer.length, centralDirOffset + centralDirSize);

  let cursor = centralDirOffset;
  while (cursor + 46 <= centralDirEnd) {
    if (buffer.readUInt32LE(cursor) !== ZIP_CENTRAL_HEADER_MAGIC) break;
    const compressionMethod = buffer.readUInt16LE(cursor + 10);
    const compressedSize = buffer.readUInt32LE(cursor + 20);
    const nameLen = buffer.readUInt16LE(cursor + 28);
    const extraLen = buffer.readUInt16LE(cursor + 30);
    const commentLen = buffer.readUInt16LE(cursor + 32);
    const localHeaderOffset = buffer.readUInt32LE(cursor + 42);

    const entryName = buffer
      .subarray(cursor + 46, cursor + 46 + nameLen)
      .toString('utf8')
      .replace(/^\/+/, '');

    if (entryName === targetSuffix || entryName.endsWith('/xms-wearable-lib_1.4_release.aar')) {
      if (localHeaderOffset + 30 > buffer.length) return null;
      const localNameLen = buffer.readUInt16LE(localHeaderOffset + 26);
      const localExtraLen = buffer.readUInt16LE(localHeaderOffset + 28);
      const dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen;
      const rawSlice = buffer.subarray(dataStart, dataStart + compressedSize);
      if (compressionMethod === 0) return Buffer.from(rawSlice);
      if (compressionMethod === 8) return inflateRawSync(rawSlice);
      return null;
    }

    cursor += 46 + nameLen + extraLen + commentLen;
  }
  return null;
}

async function main() {
  const force = process.argv.includes('--force');

  if (!force && existsSync(TARGET_AAR_PATH)) {
    const existingHash = sha256Hex(readFileSync(TARGET_AAR_PATH));
    if (existingHash === EXPECTED_AAR_SHA256) {
      console.log(`[ok] 官方 AAR 已就绪且 SHA-256 校验通过: ${TARGET_AAR_PATH}`);
      return;
    }
    console.warn('[warn] 现有 AAR SHA-256 不匹配，将重新从小米官方 CDN 拉取校验。');
  }

  console.log(`正在从小米官方 CDN 拉取示例包: ${OFFICIAL_DEMO_ZIP_URL}`);
  const resp = await fetch(OFFICIAL_DEMO_ZIP_URL);
  if (!resp.ok) {
    throw new Error(`下载失败: HTTP ${resp.status} ${resp.statusText}`);
  }
  const zipBuffer = Buffer.from(await resp.arrayBuffer());
  const actualZipHash = sha256Hex(zipBuffer);
  if (actualZipHash !== EXPECTED_ZIP_SHA256) {
    throw new Error(
      `官方示例 ZIP SHA-256 校验失败: expected=${EXPECTED_ZIP_SHA256}, actual=${actualZipHash}`
    );
  }
  console.log(`[ok] 官方 ZIP 校验通过 (${zipBuffer.length} bytes, sha256=${actualZipHash.slice(0, 16)}...)`);

  const aarBuffer = extractZipEntryBuffer(zipBuffer, EXPECTED_AAR_ENTRY);
  if (!aarBuffer) {
    throw new Error(`ZIP 内未找到 ${EXPECTED_AAR_ENTRY}`);
  }
  const actualAarHash = sha256Hex(aarBuffer);
  if (actualAarHash !== EXPECTED_AAR_SHA256) {
    throw new Error(
      `AAR SHA-256 校验失败: expected=${EXPECTED_AAR_SHA256}, actual=${actualAarHash}`
    );
  }

  mkdirSync(dirname(TARGET_AAR_PATH), { recursive: true });
  writeFileSync(TARGET_AAR_PATH, aarBuffer);
  console.log(
    `[ok] 已提取并落盘官方 AAR (${aarBuffer.length} bytes, sha256=${actualAarHash.slice(0, 16)}...) -> ${TARGET_AAR_PATH}`
  );
}

main().catch((err) => {
  console.error(`[error] ${err.message}`);
  process.exit(1);
});
