import crypto from 'node:crypto';
import { isPrivateOrLoopbackIp } from './config.js';

/** 使用常量时间比较校验 Bearer Token，防止时序侧信道泄露 */
export function verifyBearerToken(expectedToken: string, candidateToken: string | undefined): boolean {
  if (!candidateToken || !expectedToken) return false;
  const expectedBuf = Buffer.from(expectedToken, 'utf8');
  const candidateBuf = Buffer.from(candidateToken, 'utf8');
  if (expectedBuf.length !== candidateBuf.length) {
    return false;
  }
  return crypto.timingSafeEqual(expectedBuf, candidateBuf);
}

/** 从 Authorization 请求头提取 Bearer Token */
export function extractBearerFromHeader(authorizationHeader: string | string[] | undefined): string | undefined {
  const raw = Array.isArray(authorizationHeader) ? authorizationHeader[0] : authorizationHeader;
  if (!raw) return undefined;
  const match = /^Bearer\s+(.+)$/i.exec(raw.trim());
  return match?.[1]?.trim();
}

/** 校验来访 IP 是否处于允许的私网/回环范围 */
export function isRemoteIpAllowed(remoteIp: string | undefined, allowNonPrivateRemote: boolean): boolean {
  if (allowNonPrivateRemote) return true;
  if (!remoteIp) return false;
  return isPrivateOrLoopbackIp(remoteIp);
}
