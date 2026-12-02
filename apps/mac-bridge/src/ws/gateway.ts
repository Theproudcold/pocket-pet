import type { IncomingMessage } from 'node:http';
import type { Duplex } from 'node:stream';
import type { WebSocket, WebSocketServer } from 'ws';
import { extractBearerFromHeader, isRemoteIpAllowed, verifyBearerToken } from '../auth.js';
import { normalizeResolutionPayload, type BridgeStore } from '../store.js';
import type { BridgeConfig, BridgeWsClientMessage, BridgeWsServerEvent } from '../types.js';
import type { VoicePipeline } from '../voice/pipeline.js';

/** 仅允许本机/局域网/Tailscale 浏览器页面进行 CORS 联调（如桌面 1:1 背屏模拟器） */
export function isPrivateOrigin(origin: string): boolean {
  try {
    const parsed = new URL(origin);
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return false;
    const host = parsed.hostname.toLowerCase();
    if (host === 'localhost' || host === '::1' || host === '[::1]') return true;
    return isRemoteIpAllowed(host, false);
  } catch {
    return false;
  }
}

export function broadcastToSockets(
  sockets: Set<WebSocket>,
  event: BridgeWsServerEvent,
): void {
  const encoded = JSON.stringify(event);
  for (const ws of sockets) {
    if (ws.readyState === ws.OPEN) {
      ws.send(encoded);
    }
  }
}

function sendWs(ws: WebSocket, event: BridgeWsServerEvent): void {
  if (ws.readyState === ws.OPEN) {
    ws.send(JSON.stringify(event));
  }
}

/** 处理 HTTP -> WebSocket `/ws` 升级请求，并挂载双轨鉴权（Header 或 5s 首帧 auth）与消息分发 */
export function handleWebSocketUpgrade(ctx: {
  req: IncomingMessage;
  socket: Duplex;
  head: Buffer;
  wss: WebSocketServer;
  config: BridgeConfig;
  store: BridgeStore;
  authenticatedSockets: Set<WebSocket>;
  voicePipeline: VoicePipeline;
}): void {
  const { req, socket, head, wss, config, store, authenticatedSockets, voicePipeline } = ctx;
  const urlPath = (req.url ?? '').split('?')[0];
  if (urlPath !== '/ws') {
    socket.destroy();
    return;
  }
  const remoteIp = req.socket.remoteAddress;
  if (!isRemoteIpAllowed(remoteIp, config.allowNonPrivateRemote)) {
    store.appendLog('warn', 'ws', '拦截非私网 WebSocket 连接请求', {
      ip: remoteIp ?? 'unknown',
    });
    socket.write('HTTP/1.1 403 Forbidden\r\n\r\n');
    socket.destroy();
    return;
  }

  const headerToken = extractBearerFromHeader(req.headers.authorization);
  const preAuthenticated = verifyBearerToken(config.bearerToken, headerToken);

  wss.handleUpgrade(req, socket, head, (ws) => {
    attachWebSocketHandlers({
      ws,
      preAuthenticated,
      remoteIp: remoteIp ?? 'unknown',
      config,
      store,
      authenticatedSockets,
      voicePipeline,
    });
  });
}

function attachWebSocketHandlers(ctx: {
  ws: WebSocket;
  preAuthenticated: boolean;
  remoteIp: string;
  config: BridgeConfig;
  store: BridgeStore;
  authenticatedSockets: Set<WebSocket>;
  voicePipeline: VoicePipeline;
}): void {
  const { ws, remoteIp, config, store, authenticatedSockets, voicePipeline } = ctx;
  let authed = ctx.preAuthenticated;

  const completeAuth = (): void => {
    authed = true;
    authenticatedSockets.add(ws);
    store.appendLog('info', 'ws', 'WebSocket 客户端已完成鉴权接入', {
      ip: remoteIp,
      clients: authenticatedSockets.size,
    });
    sendWs(ws, { type: 'auth.ok', bridgeId: config.bridgeId, serverTimeMs: Date.now() });
    sendWs(ws, { type: 'bridge.state', payload: store.getStatePayload() });
  };

  // 未携带 Authorization Header（如浏览器模拟器）时，限定 5 秒内完成首帧 auth 握手
  let authTimeout: NodeJS.Timeout | null = null;
  if (authed) {
    completeAuth();
  } else {
    authTimeout = setTimeout(() => {
      if (!authed) {
        store.appendLog('warn', 'ws', 'WebSocket 首帧鉴权超时断开', { ip: remoteIp });
        sendWs(ws, { type: 'auth.error', message: '鉴权超时，请提供有效 Bearer Token。' });
        ws.close(4001, 'Auth timeout');
      }
    }, 5_000);
    authTimeout.unref?.();
  }

  ws.on('message', (raw) => {
    let msg: BridgeWsClientMessage;
    try {
      msg = JSON.parse(raw.toString('utf8')) as BridgeWsClientMessage;
    } catch {
      store.appendLog('warn', 'ws', '收到无效 WebSocket JSON 消息', { ip: remoteIp });
      sendWs(ws, {
        type: 'error',
        code: 'INVALID_JSON',
        message: '无法解析 WebSocket JSON 消息。',
      });
      return;
    }

    if (!authed) {
      if (msg.type === 'auth' && verifyBearerToken(config.bearerToken, msg.token)) {
        if (authTimeout) clearTimeout(authTimeout);
        completeAuth();
      } else {
        store.appendLog('warn', 'ws', 'WebSocket Bearer Token 校验失败', { ip: remoteIp });
        sendWs(ws, { type: 'auth.error', message: 'Bearer Token 校验失败。' });
        ws.close(4003, 'Unauthorized');
      }
      return;
    }

    switch (msg.type) {
      case 'ping':
        sendWs(ws, { type: 'pong', serverTimeMs: Date.now() });
        break;
      case 'request_state':
        sendWs(ws, { type: 'bridge.state', payload: store.getStatePayload() });
        break;
      case 'pet.sync_snapshot': {
        const synced = store.syncPetSnapshot(msg.snapshot, {
          source: msg.source ?? 'client_ws',
          deviceId: msg.deviceId,
          force: msg.force,
        });
        if (!synced.ok) {
          sendWs(ws, {
            type: 'error',
            code: 'INVALID_PET_SNAPSHOT',
            message: synced.message,
          });
        }
        break;
      }
      case 'resolve_decision': {
        const resolution = normalizeResolutionPayload(msg);
        if (!resolution) {
          sendWs(ws, {
            type: 'error',
            code: 'INVALID_RESOLUTION',
            message: '决策回执格式无效。',
          });
          return;
        }
        const res = store.resolveDecision(resolution);
        if (!res.ok) {
          sendWs(ws, { type: 'error', code: res.code, message: res.message });
        }
        break;
      }
      case 'voice.utterance':
        void voicePipeline
          .handleUtterance({
            text: msg.text,
            audioBase64: msg.audioBase64,
            mimeType: msg.mimeType,
            route: msg.route,
            petName: msg.petName,
          })
          .catch((err) => {
            store.appendLog('error', 'voice', 'WebSocket 语音指令处理失败', {
              error: err instanceof Error ? err.message : String(err),
            });
            sendWs(ws, {
              type: 'error',
              code: 'VOICE_FAILED',
              message: err instanceof Error ? err.message : '语音处理失败',
            });
          });
        break;
      case 'voice.capture_mac':
        void voicePipeline
          .handleMacMicCapture({
            durationSec: msg.durationSec,
            petName: msg.petName,
          })
          .catch((err) => {
            store.appendLog('error', 'voice', 'WebSocket 触发桌面麦克风失败', {
              error: err instanceof Error ? err.message : String(err),
            });
            sendWs(ws, {
              type: 'error',
              code: 'MAC_MIC_CAPTURE_FAILED',
              message: err instanceof Error ? err.message : 'Mac 麦克风采音失败',
            });
          });
        break;
    }
  });

  ws.on('close', (code) => {
    if (authTimeout) clearTimeout(authTimeout);
    const wasAuthed = authenticatedSockets.delete(ws);
    if (wasAuthed && code !== 1000 && code !== 1001) {
      store.appendLog('warn', 'ws', `WebSocket 客户端异常断开（code=${code}）`, {
        ip: remoteIp,
        code,
        clients: authenticatedSockets.size,
      });
    }
  });
}
