/**
 * Pocket Pet 小米手环（Xiaomi Vela OS）共享状态存储与安全守卫。
 * 与 Android BandPacketProcessor.kt 及桌面端 BandInteractionController 保持 100% 协议一致：
 * - 零后台 setInterval 数值衰减，亮屏 onShow 仅做轻量时间展示并发 sync_req；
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
  if (snapshot.act && snapshot.act.type !== 'idle' && snapshot.act.endsAt > 0 && snapshot.act.endsAt <= nowMs) {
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
    if (nowProvider() >= highRiskArm.expiresAt) {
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
    if (!decision || decision.risk !== 'high' || Number(decision.expAt || 0) <= now) {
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
    if (!raw) return;
    let parsed = raw;
    if (typeof raw === 'string') {
      try {
        parsed = JSON.parse(raw);
      } catch (_err) {
        lastError = '报文解析失败';
        emit();
        return;
      }
    }
    if (!parsed || typeof parsed !== 'object') return;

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

  function requestSync() {
    if (!connect || typeof connect.send !== 'function') return false;
    connect.send({
      data: JSON.stringify({
        t: 'sync_req',
        id: nextMsgId(),
        rev: Number(snapshot.rev || 0),
      }),
      fail: (_data, code) => {
        lastError = `同步失败 (${code})`;
        emit();
      },
    });
    return true;
  }

  function sendAction(action) {
    if (!connected) {
      lastError = '手机未连接';
      emit();
      return { allowed: false, reason: 'disconnected' };
    }
    if (!connect || typeof connect.send !== 'function') {
      return { allowed: false, reason: 'disconnected' };
    }
    connect.send({
      data: JSON.stringify({
        t: 'action',
        id: nextMsgId(),
        action,
      }),
      fail: (_data, code) => {
        lastError = `发送失败 (${code})`;
        emit();
      },
    });
    return { allowed: true };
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
    if (top.risk === 'critical' && outcome === 'approved') {
      resetHighRiskArm();
      lastError = '极高危任务禁止手环批准';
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
    if (typeof connect.getReadyState === 'function') {
      connect.getReadyState({
        success: (res) => {
          connected = Boolean(res && res.status === 1);
          if (connected) requestSync();
          emit();
        },
        fail: () => {
          connected = false;
          emit();
        },
      });
    }
    connect.onopen = () => {
      connected = true;
      lastError = '';
      requestSync();
      emit();
    };
    connect.onclose = () => {
      connected = false;
      resetHighRiskArm();
      emit();
    };
    connect.onerror = (err) => {
      lastError = err ? String(err.data || err.message || err) : '互联通道异常';
      emit();
    };
    connect.onmessage = (packet) => {
      handleInboundMessage(packet && packet.data);
    };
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
