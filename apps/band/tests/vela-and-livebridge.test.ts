import { describe, expect, it } from 'vitest';
import type { DecisionResolution } from '@pocket-pet/protocol';
import { BandSimulatorBridge } from '../src/bridge.js';
import {
  buildBandBridgeWsUrl,
  dispatchBandLiveMessage,
  parseBandPairingInput,
  type BandLiveBridgeCallbacks,
  type BandLiveBridgeClientLike,
  type BandLiveBridgeStatus,
} from '../src/liveBridge.js';
import {
  createBandStore,
  HIGH_RISK_ARM_TTL_MS,
  resolveSpritePath,
} from '../vela/src/common/bandStore.js';

describe('Vela 快应用 common/bandStore.js 核心安全与通信不变量', () => {
  it('联通后自动拉取 sync_req（对象负载），接收 snapshot，且严格执行高危 4s 复位与 critical 禁批', () => {
    let now = 1_700_000_000_000;
    const sent: Array<Record<string, unknown> | string> = [];
    const mockConn: {
      onopen?: () => void;
      onclose?: () => void;
      onerror?: (err: unknown) => void;
      onmessage?: (pkt: { data?: string | Record<string, unknown> }) => void;
      send: (opts: {
        data: Record<string, unknown> | string;
        success?: () => void;
        fail?: (err: unknown, code?: number) => void;
      }) => void;
    } = {
      send: (opts) => {
        sent.push(opts.data);
        opts.success?.();
      },
    };

    const parseSent = (entry: Record<string, unknown> | string | undefined): Record<string, any> =>
      typeof entry === 'string' ? JSON.parse(entry) : ((entry ?? {}) as Record<string, any>);

    const store = createBandStore(mockConn, () => now);
    mockConn.onopen?.();
    expect(sent).toHaveLength(1);
    expect(typeof sent[0]).toBe('object');
    expect(parseSent(sent[0]).t).toBe('sync_req');

    // 手动强制同步应发送 rev: 0
    store.requestSync(true);
    expect(parseSent(sent[sent.length - 1]).rev).toBe(0);

    // 推送一条极高危任务，直接审批必须拦截
    mockConn.onmessage?.({
      data: JSON.stringify({
        t: 'snapshot',
        id: 'snap-1',
        data: {
          v: 1,
          rev: 10,
          ts: now,
          pet: { name: '釉丸', stage: 3, mood: 6, path: 0, tier: 1, lv: 15, coins: 80, sick: false },
          stats: { h: 80, c: 80, m: 80, hp: 100 },
          inv: { food: 2, med: 1 },
          act: { type: 'idle', endsAt: 0 },
          agent: { on: true, cnt: 1 },
          pendingCount: 1,
          topDecision: {
            id: 'dec-crit',
            src: 'Codex',
            kind: 'approval',
            risk: 'critical',
            title: '清空生产库',
            summary: '不可逆操作',
            expAt: now + 60_000,
          },
          voice: { st: 'idle', at: now },
        },
      }),
    });

    const critRes = store.submitDecision('approved');
    expect(critRes.allowed).toBe(false);
    expect(critRes.reason).toBe('critical_forbidden');
    expect(sent).toHaveLength(2);

    // 推送一条高危任务（验证 onmessage 既支持字符串也支持已解析对象）
    mockConn.onmessage?.({
      data: {
        t: 'snapshot',
        id: 'snap-2',
        data: {
          ...store.getState().snapshot,
          rev: 11,
          topDecision: {
            id: 'dec-high',
            src: 'Claude Code',
            kind: 'approval',
            risk: 'high',
            title: '强制推送',
            summary: '需要二次确认',
            expAt: now + 60_000,
          },
        },
      },
    });

    expect(store.submitDecision('approved').reason).toBe('high_risk_not_armed');
    const arm = store.armHighRisk(store.getState().topDecision);
    expect(arm).not.toBeNull();

    // 模拟 onHide（息屏）立即复位
    store.onHide();
    expect(store.getState().highRiskArm).toBeNull();

    // 重新解锁并超时复位
    store.armHighRisk(store.getState().topDecision);
    now += HIGH_RISK_ARM_TTL_MS + 10;
    expect(store.submitDecision('approved').reason).toBe('high_risk_not_armed');

    // 4 秒内二次确认放行
    store.armHighRisk(store.getState().topDecision);
    now += 1500;
    const okRes = store.submitDecision('approved');
    expect(okRes.allowed).toBe(true);
    const payload = parseSent(sent[sent.length - 1]);
    expect(payload.t).toBe('action');
    expect(payload.action.type).toBe('resolve_decision');
    expect(payload.action.resolution.resolvedFrom).toBe('band');

    // 校验精灵路径映射（雏蛋 / 生病 / 收音）
    expect(resolveSpritePath({ pet: { stage: 0, mood: 0, sick: false } })).toBe('/common/sprites/egg.png');
    expect(resolveSpritePath({ pet: { stage: 3, mood: 1, sick: true } })).toBe('/common/sprites/sick.png');
    expect(
      resolveSpritePath({ pet: { stage: 3, mood: 0, sick: false }, voice: { st: 'listening' } })
    ).toBe('/common/sprites/listening.png');
  });

  it('未触发 onopen 时收到手机端快照报文后自动置为已连接并正确格式化对象错误回调', () => {
    let failCb: ((err: unknown, code?: number) => void) | undefined;
    const mockConn: {
      onmessage?: (pkt: { data?: string | Record<string, unknown> }) => void;
      send: (opts: {
        data: Record<string, unknown> | string;
        fail?: (err: unknown, code?: number) => void;
      }) => void;
    } = {
      send: (opts) => {
        failCb = opts.fail;
      },
    };

    const store = createBandStore(mockConn, () => 1_700_000_000_000);
    expect(store.getState().connected).toBe(false);

    // 模拟 Vela 单参对象 fail 回调
    store.requestSync();
    failCb?.({ code: 1001, data: 'channel closed' });
    expect(store.getState().lastError).toBe('同步失败 (1001: channel closed)');

    // 收到手机端推送的快照后自动标记已连接并清空错误
    mockConn.onmessage?.({
      data: JSON.stringify({
        t: 'snapshot',
        id: 'snap-live',
        data: {
          ...store.getState().snapshot,
          rev: 123456,
        },
      }),
    });
    expect(store.getState().connected).toBe(true);
    expect(store.getState().lastError).toBe('');
    expect(store.getState().snapshot.rev).toBe(123456);
  });
});

describe('桌面 1:1 手环模拟器直连 mac-bridge 联调客户端', () => {
  it('支持解析 pocketpet://pair 链接与 JSON 配对负载并正确生成 ws:// 地址', () => {
    const fromUri = parseBandPairingInput(
      'pocketpet://pair?url=http%3A%2F%2F192.168.1.8%3A18765&token=tok_demo_1&bridgeId=mac-mini'
    );
    expect(fromUri).toEqual({
      baseUrl: 'http://192.168.1.8:18765',
      bearerToken: 'tok_demo_1',
      bridgeId: 'mac-mini',
    });
    expect(buildBandBridgeWsUrl('http://192.168.1.8:18765/')).toBe(
      'ws://192.168.1.8:18765/ws'
    );

    const fromJson = parseBandPairingInput(
      JSON.stringify({ lanUrl: 'https://mac.local:18765/', token: 'tok_demo_2' })
    );
    expect(fromJson?.baseUrl).toBe('https://mac.local:18765');
    expect(buildBandBridgeWsUrl(fromJson!.baseUrl)).toBe('wss://mac.local:18765/ws');
    expect(parseBandPairingInput('invalid')).toBeNull();
  });

  it('BandSimulatorBridge 直连后接收真实决策并以 resolvedFrom=band 回传且支持 Mac 麦收音', () => {
    const sentResolutions: DecisionResolution[] = [];
    const voiceCaptures: string[] = [];
    let liveCallbacks: BandLiveBridgeCallbacks | null = null;
    let liveConnected = false;
    let liveStatus: BandLiveBridgeStatus = { state: 'disconnected' };

    const bridge = new BandSimulatorBridge(1_700_000_000_000, (callbacks): BandLiveBridgeClientLike => {
      liveCallbacks = callbacks;
      return {
        getStatus: () => liveStatus,
        isConnected: () => liveConnected,
        connect: (cfg) => {
          liveConnected = true;
          liveStatus = { state: 'connected', baseUrl: cfg.baseUrl, bridgeId: cfg.bridgeId };
          callbacks.onStatusChange(liveStatus);
        },
        disconnect: () => {
          liveConnected = false;
          liveStatus = { state: 'disconnected' };
          callbacks.onStatusChange(liveStatus);
        },
        sendResolution: (res) => {
          sentResolutions.push(res);
          return true;
        },
        triggerMacVoiceCapture: (petName) => {
          voiceCaptures.push(petName);
          return true;
        },
      };
    });

    bridge.connectLiveBridge({ baseUrl: 'http://127.0.0.1:18765', bearerToken: 'tok_test' });
    expect(bridge.getLiveBridgeStatus().state).toBe('connected');

    // 通过纯消息派发函数推送一条真实决策
    dispatchBandLiveMessage(
      JSON.stringify({
        type: 'decision.created',
        decision: {
          decisionId: 'mac-dec-1',
          source: 'Claude Code',
          kind: 'approval',
          riskLevel: 'low',
          title: '运行回归测试',
          summary: '在本地工作区执行测试套件',
          createdAt: Date.now(),
          expiresAt: Date.now() + 60_000,
        },
      }),
      liveCallbacks!,
      { baseUrl: 'http://127.0.0.1:18765', bearerToken: 'tok_test' }
    );

    expect(bridge.getSnapshot().topDecision?.id).toBe('mac-dec-1');

    // 从手环模拟器批准并触发语音收音
    const ok = bridge.sendAction(
      {
        type: 'resolve_decision',
        resolution: {
          decisionId: 'mac-dec-1',
          outcome: 'approved',
          resolvedFrom: 'band',
          resolvedAt: Date.now(),
        },
      },
      'live-msg-1'
    );
    expect(ok).toBe(true);
    expect(sentResolutions).toHaveLength(1);
    expect(sentResolutions[0]?.decisionId).toBe('mac-dec-1');
    expect(sentResolutions[0]?.resolvedFrom).toBe('band');

    bridge.sendAction({ type: 'trigger_voice' }, 'live-msg-2');
    expect(voiceCaptures).toEqual(['釉丸']);
  });
});
