/**
 * Pocket Pet 小米手环（Xiaomi Vela OS）共享状态存储与安全守卫。
 * 与 Android BandPacketProcessor.kt 及桌面端 BandInteractionController 保持 100% 协议一致：
 * - 零后台 setInterval 数值衰减，亮屏 onShow 仅做轻量时间展示并发 sync_req；
 * - 遵守 Xiaomi Vela system.interconnect 规范：connect.send({ data: Object }) 传纯对象；
 * - 兼容 onmessage 收到字符串或已解析对象，并在成功收发时自动更新 connected 状态；
 * - 高危决策采用两段错位二次确认（4 秒或 onHide 自动复位，严禁原地长按）；
 * - 极高危（critical）决策禁止手环直接批准；
 * - 蓝牙断连时禁止提交决策，防止“以为已批准”的误判。
 */

export const HIGH_RISK_ARM_TTL_MS = 4000;

const SPRITE_BY_MOOD = [
  '/common/sprites/idle.png',
  '/common/sprites/happy.png',
  '/common/sprites/hungry.png',
  '/common/sprites/sleepy.png',
  '/common/sprites/sick.png',
  '/common/sprites/working.png',
  '/common/sprites/waiting.png',
  '/common/sprites/listening.png',
  '/common/sprites/speaking.png',
];

const MOOD_STATUS_LABELS = [
  '安静陪伴中',
  '心情很不错',
  '有点饿了',
  '犯困小憩中',
  '有点没精神',
  '专注伴工中',
  '等你轻拍板',
  'Mac 收音中',
  '轻声回复中',
];

export function createDefaultBandSnapshot(nowMs = Date.now()) {
  return {
    v: 1,
    rev: 0,
    ts: nowMs,
    pet: {
      name: '釉丸',
      stage: 3,
      mood: 0,
      path: 0,
      tier: 0,
      lv: 1,
      coins: 0,
      sick: false,
    },
    stats: { h: 86, c: 90, m: 88, hp: 100 },
    inv: { food: 3, med: 1 },
    act: { type: 'idle', endsAt: 0 },
    agent: { on: false, cnt: 0 },
    pendingCount: 0,
    voice: { st: 'idle', at: nowMs },
  };
}

/** 按快照阶段与情绪映射唯一轻量化 144×144 静帧路径（单页仅常驻 1 张图，守住 Vela LMK 红线） */
export function resolveSpritePath(snapshot) {
  if (!snapshot || !snapshot.pet) return '/common/sprites/idle.png';
  if (snapshot.pet.stage === 0) return '/common/sprites/egg.png';
  if (snapshot.pet.sick) return '/common/sprites/sick.png';
  if (snapshot.voice && snapshot.voice.st === 'listening') {
    return '/common/sprites/listening.png';
  }
  if (snapshot.voice && snapshot.voice.st === 'speaking') {
    return '/common/sprites/speaking.png';
  }
  const idx = Number(snapshot.pet.mood);
  return SPRITE_BY_MOOD[idx] || '/common/sprites/idle.png';
}

export function resolveStatusText(snapshot, nowMs = Date.now()) {
  if (!snapshot) return '等待手机同步';
  if (snapshot.voice && snapshot.voice.st === 'listening') return 'Mac 麦收音中';
  if (snapshot.voice && snapshot.voice.st === 'speaking' && snapshot.voice.sub) {
    return snapshot.voice.sub;
  }
  if (snapshot.pet && snapshot.pet.sick) return '需要照料';
  if (snapshot.stats && snapshot.stats.h <= 35) return '有点饿了';
  if (snapshot.stats && snapshot.stats.c <= 35) return '需要清理';
  if (
    snapshot.act &&
    snapshot.act.type !== 'idle' &&
    snapshot.act.endsAt > 0 &&
    snapshot.act.endsAt <= nowMs
  ) {
    return '日程已结束';
  }
  if (snapshot.agent && snapshot.agent.on && snapshot.agent.cnt > 0 && snapshot.agent.task) {
    return snapshot.agent.task;
  }
  const idx = Number(snapshot.pet && snapshot.pet.mood);
  return MOOD_STATUS_LABELS[idx] || '安静陪伴中';
}

/** 结合手环当前时钟过滤已过期的待办（不等待手机推新包即可即时清理） */
export function getActiveTopDecision(snapshot, nowMs = Date.now()) {
  if (!snapshot || !snapshot.topDecision) return null;
  if (Number(snapshot.topDecision.expAt || 0) <= nowMs) return null;
  return snapshot.topDecision;
}

function formatInterconnectFail(prefix, errOrData, codeArg) {
  let code = codeArg;
  let detail = '';
  if (errOrData && typeof errOrData === 'object') {
    if (code === undefined && errOrData.code !== undefined) {
      code = errOrData.code;
    }
    if (errOrData.data !== undefined && errOrData.data !== null) {
      detail = String(errOrData.data);
    } else if (errOrData.message) {
      detail = String(errOrData.message);
    }
  } else if (errOrData !== undefined && errOrData !== null && String(errOrData).trim() !== '') {
    detail = String(errOrData);
  }
  if (code !== undefined && detail) return `${prefix} (${code}: ${detail})`;
  if (code !== undefined) return `${prefix} (${code})`;
  if (detail) return `${prefix}: ${detail}`;
  return prefix;
}

function unwrapInboundPayload(raw) {
  let current = raw;
  for (let depth = 0; depth < 3; depth += 1) {
    if (typeof current === 'string') {
      const trimmed = current.trim();
      if (!trimmed) return null;
      current = JSON.parse(trimmed);
      continue;
    }
    if (
      current &&
      typeof current === 'object' &&
      !('t' in current) &&
      'data' in current &&
      current.data !== undefined
    ) {
      current = current.data;
      continue;
    }
    break;
  }
  return current && typeof current === 'object' ? current : null;
}

/**
 * 创建手环全局通信与安全状态存储（支持注入 mock interconnect 便于单测）。
 */
export function createBandStore(connect, nowProvider = () => Date.now()) {
  const listeners = new Set();
  let snapshot = createDefaultBandSnapshot(nowProvider());
  let connected = false;
  let lastSyncAt = 0;
  let lastError = '';
  let lastAckMessage = '';
  let msgSeq = 0;
  let highRiskArm = null;

  function emit() {
    const view = getState();
    listeners.forEach((fn) => {
      try {
        fn(view);
      } catch (_err) {
        // 隔离单个页面回调异常
      }
    });
  }

  function nextMsgId() {
    msgSeq += 1;
    return `${Math.round(nowProvider())}_${msgSeq}`;
  }

  function resetHighRiskArm() {
    highRiskArm = null;
  }

  function getHighRiskArm(decisionId) {
    if (!highRiskArm) return null;
    if (nowProvider() < highRiskArm.armedAt || nowProvider() >= highRiskArm.expiresAt) {
      highRiskArm = null;
      return null;
    }
    if (decisionId && highRiskArm.decisionId !== decisionId) {
      highRiskArm = null;
      return null;
    }
    return highRiskArm;
  }

  function armHighRisk(decision) {
    const now = nowProvider();
    if (!decision || decision.risk !== 'high' || decision.kind !== 'approval' || Number(decision.expAt || 0) <= now) {
      return null;
    }
    highRiskArm = {
      decisionId: decision.id,
      armedAt: now,
      expiresAt: now + HIGH_RISK_ARM_TTL_MS,
    };
    emit();
    return highRiskArm;
  }

  function handleInboundMessage(raw) {
    if (raw === undefined || raw === null || raw === '') return;
    let parsed = null;
    try {
      parsed = unwrapInboundPayload(raw);
    } catch (_err) {
      lastError = '报文解析失败';
      emit();
      return;
    }
    if (!parsed) return;

    // 收到来自手机端的合法报文即证明链路已联通
    connected = true;

    if (parsed.t === 'snapshot' && parsed.data && typeof parsed.data === 'object') {
      snapshot = parsed.data;
      lastSyncAt = nowProvider();
      lastError = '';
      // 若顶部待办变化则自动复位高危二段确认态
      if (highRiskArm && (!snapshot.topDecision || snapshot.topDecision.id !== highRiskArm.decisionId)) {
        highRiskArm = null;
      }
      emit();
      return;
    }

    if (parsed.t === 'ack') {
      if (parsed.ok) {
        if (parsed.code === 'UP_TO_DATE') {
          lastSyncAt = nowProvider();
        }
        lastError = '';
        lastAckMessage = parsed.msg || '';
      } else {
        lastError = parsed.msg || parsed.code || '操作未受理';
      }
      emit();
    }
  }

  function probeReadyState(triggerSyncWhenConnected) {
    if (!connect || typeof connect.getReadyState !== 'function') return;
    try {
      connect.getReadyState({
        success: (res) => {
          const statusVal =
            res && typeof res === 'object'
              ? res.status !== undefined
                ? res.status
                : res.data && res.data.status
              : 0;
          const isOpen = Number(statusVal) === 1;
          connected = isOpen;
          if (isOpen) {
            lastError = '';
            if (triggerSyncWhenConnected) {
              sendEnvelope({
                t: 'sync_req',
                id: nextMsgId(),
                rev: Number(snapshot.rev || 0),
              });
            }
          }
          emit();
        },
        fail: (err, code) => {
          lastError = formatInterconnectFail('连接检测失败', err, code);
          emit();
        },
      });
    } catch (_err) {
      // 忽略部分模拟器未实现 getReadyState 的情况
    }
  }

  function sendEnvelope(payloadObj, errorPrefix = '发送失败') {
    if (!connect || typeof connect.send !== 'function') return false;
    try {
      connect.send({
        // Xiaomi Vela system.interconnect 规范要求 data 传纯对象，由底层统一序列化为 UTF-8 JSON
        data: payloadObj,
        success: () => {
          connected = true;
          lastError = '';
          emit();
        },
        fail: (err, code) => {
          lastError = formatInterconnectFail(errorPrefix, err, code);
          emit();
        },
      });
      return true;
    } catch (err) {
      lastError = formatInterconnectFail(errorPrefix, err);
      emit();
      return false;
    }
  }

  function requestSync(force = false) {
    if (!connect || typeof connect.send !== 'function') return false;
    probeReadyState(false);
    return sendEnvelope(
      {
        t: 'sync_req',
        id: nextMsgId(),
        rev: force ? 0 : Number(snapshot.rev || 0),
      },
      '同步失败'
    );
  }

  function sendAction(action) {
    if (!connected) {
      probeReadyState(false);
      lastError = '手机未连接';
      emit();
      return { allowed: false, reason: 'disconnected' };
    }
    if (!connect || typeof connect.send !== 'function') {
      return { allowed: false, reason: 'disconnected' };
    }
    const sent = sendEnvelope(
      {
        t: 'action',
        id: nextMsgId(),
        action,
      },
      '发送失败'
    );
    return sent ? { allowed: true } : { allowed: false, reason: 'disconnected' };
  }

  function submitDecision(outcome, selectedOptionId) {
    const now = nowProvider();
    if (!connected) {
      resetHighRiskArm();
      lastError = '手机未连接，请回主屏处理';
      emit();
      return { allowed: false, reason: 'disconnected' };
    }
    const top = getActiveTopDecision(snapshot, now);
    if (!top) {
      resetHighRiskArm();
      return { allowed: false, reason: 'expired' };
    }
    if (outcome !== 'deferred' && (top.risk === 'critical' ||
        (top.kind === 'choice' && (top.risk === 'high' || outcome === 'approved')) ||
        (outcome === 'selected' && (top.kind !== 'choice' || !Array.isArray(top.options) ||
          !top.options.some(o => o.id === selectedOptionId))))) {
      resetHighRiskArm();
      lastError = '请回主屏审阅完整决策';
      emit();
      return { allowed: false, reason: 'critical_forbidden' };
    }
    if (top.risk === 'high' && outcome === 'approved') {
      const armed = getHighRiskArm(top.id);
      if (!armed) {
        return { allowed: false, reason: 'high_risk_not_armed' };
      }
    }

    resetHighRiskArm();
    const resolution = {
      decisionId: top.id,
      outcome,
      resolvedFrom: 'band',
      resolvedAt: Math.round(now),
    };
    if (selectedOptionId) {
      resolution.selectedOptionId = selectedOptionId;
    }
    return sendAction({ type: 'resolve_decision', resolution });
  }

  function bindInterconnect() {
    if (!connect) return;
    connect.onopen = () => {
      connected = true;
      lastError = '';
      sendEnvelope(
        {
          t: 'sync_req',
          id: nextMsgId(),
          rev: Number(snapshot.rev || 0),
        },
        '同步失败'
      );
      emit();
    };
    connect.onclose = () => {
      connected = false;
      resetHighRiskArm();
      emit();
    };
    connect.onerror = (err) => {
      lastError = formatInterconnectFail('互联异常', err);
      emit();
    };
    connect.onmessage = (packet) => {
      handleInboundMessage(packet);
    };
    probeReadyState(true);
  }

  function getState() {
    const now = nowProvider();
    const topDecision = getActiveTopDecision(snapshot, now);
    return {
      snapshot,
      topDecision,
      connected,
      lastSyncAt,
      lastError,
      lastAckMessage,
      highRiskArm: topDecision ? getHighRiskArm(topDecision.id) : null,
      spritePath: resolveSpritePath(snapshot),
      statusText: resolveStatusText(snapshot, now),
    };
  }

  bindInterconnect();

  return {
    getState,
    subscribe(fn) {
      listeners.add(fn);
      return () => listeners.delete(fn);
    },
    requestSync,
    sendAction,
    armHighRisk,
    resetHighRiskArm,
    onHide() {
      resetHighRiskArm();
      emit();
    },
    submitDecision,
    handleInboundMessage,
  };
}
