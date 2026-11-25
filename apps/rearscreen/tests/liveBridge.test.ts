import { describe, expect, it, vi } from 'vitest';
import {
  buildBridgeWsUrl,
  dispatchLiveBridgeServerMessage,
  parseRearPairingInput,
  type RearLiveBridgeCallbacks,
} from '../src/liveBridge.js';

function createCallbacks(): RearLiveBridgeCallbacks {
  return {
    onStatusChange: vi.fn(),
    onStateSynced: vi.fn(),
    onDecisionCreated: vi.fn(),
    onDecisionResolved: vi.fn(),
    onDecisionExpired: vi.fn(),
    onAgentStatus: vi.fn(),
    onVoiceState: vi.fn(),
  };
}

describe('背屏桌面模拟器实时 Mac 桥接解析与事件分发', () => {
  it('可解析 pocketpet://pair 链接与 JSON 配对负载并拒绝非法输入', () => {
    const fromUri = parseRearPairingInput(
      'pocketpet://pair?url=http%3A%2F%2F192.168.1.8%3A18765%2F&token=pp_test_123&bridgeId=mac-1',
    );
    expect(fromUri).toEqual({
      baseUrl: 'http://192.168.1.8:18765',
      bearerToken: 'pp_test_123',
      bridgeId: 'mac-1',
    });

    const fromJson = parseRearPairingInput(
      JSON.stringify({
        lanUrl: 'http://127.0.0.1:18765/',
        token: 'pp_json_456',
        bridgeId: 'mac-2',
      }),
    );
    expect(fromJson).toEqual({
      baseUrl: 'http://127.0.0.1:18765',
      bearerToken: 'pp_json_456',
      bridgeId: 'mac-2',
    });

    expect(parseRearPairingInput('not-a-pairing-link')).toBeNull();
    expect(parseRearPairingInput('pocketpet://pair?url=http://127.0.0.1:18765')).toBeNull();
  });

  it('正确构造 http/https 对应的 ws/wss 地址', () => {
    expect(buildBridgeWsUrl('http://127.0.0.1:18765/')).toBe('ws://127.0.0.1:18765/ws');
    expect(buildBridgeWsUrl('https://mac.local:8443')).toBe('wss://mac.local:8443/ws');
  });

  it('正确分发 auth.ok、bridge.state、decision.created、decision.resolved 与 voice.state', () => {
    const cbs = createCallbacks();
    const cfg = { baseUrl: 'http://127.0.0.1:18765', bearerToken: 'pp_token' };

    dispatchLiveBridgeServerMessage(
      JSON.stringify({ type: 'auth.ok', bridgeId: 'mac-dev', serverTimeMs: 1000 }),
      cbs,
      cfg,
    );
    expect(cbs.onStatusChange).toHaveBeenCalledWith({
      state: 'connected',
      baseUrl: 'http://127.0.0.1:18765',
      bridgeId: 'mac-dev',
    });

    dispatchLiveBridgeServerMessage(
      JSON.stringify({
        type: 'decision.created',
        decision: {
          decisionId: 'dec-1',
          source: 'Codex',
          kind: 'approval',
          riskLevel: 'high',
          title: '推送主分支',
          summary: '包含 2 个提交',
          createdAt: 1000,
          expiresAt: 61000,
        },
      }),
      cbs,
      cfg,
    );
    expect(cbs.onDecisionCreated).toHaveBeenCalledTimes(1);

    dispatchLiveBridgeServerMessage(
      JSON.stringify({
        type: 'decision.resolved',
        record: { decision: { decisionId: 'dec-1' } },
        deferredForMainScreen: false,
      }),
      cbs,
      cfg,
    );
    expect(cbs.onDecisionResolved).toHaveBeenCalledWith('dec-1', false);

    dispatchLiveBridgeServerMessage(
      JSON.stringify({
        type: 'voice.state',
        voice: {
          status: 'speaking',
          route: 'mac_mic',
          silentSubtitleOnly: true,
          replyText: '已收到',
          updatedAt: 2000,
        },
      }),
      cbs,
      cfg,
    );
    expect(cbs.onVoiceState).toHaveBeenCalledTimes(1);
  });
});
