import 'dart:async';

import 'package:flutter/foundation.dart';

import 'haptic_director.dart';

/// 全局轻语通知胶囊的视觉与动效语义（严格恪守方向 A 色板：暖琥珀主强调 + 仅高危克制朱红）
enum WhisperTone {
  /// 常态陪伴与照料（暖琥珀微点 / 触觉波形）
  calm,

  /// 喜讯庆贺：升级、金币入袋、成就、新明信片（暖琥珀星芒 + 柔光扫过）
  celebrate,

  /// 常规 / 中风险待拍板到达（暖琥珀铃铛脉冲 + 可点击快捷动作）
  decision,

  /// 高危 / 极高危待拍板（克制朱红 `#D64545` 警示点 + 微顿挫提示）
  highRisk,

  /// 设备连线 / 背屏动作回流 / 系统通知送达（双端联动微标）
  sync,

  /// 温和提醒 / 缺货 / 权限未开（中性石色，克制不刺眼）
  notice,
}

/// 可被事件联动呼应的界面节点（实现「一处触发，多端呼应」）
enum LinkageTarget {
  /// 客厅顶栏「Mac 在线 / 独立模式」协同状态胶囊
  statusBadge,

  /// 客厅成长等级条与窑印徽标
  levelStrip,

  /// 客厅底部待拍板预览条
  decisionBar,

  /// 客厅即时照料栏（配合 careActionKey 精准高亮对应按钮）
  careBar,

  /// 底部 Dock · 商场 Tab
  dockShop,

  /// 底部 Dock · 中央语音胶囊
  dockVoice,

  /// 底部 Dock · 信箱 Tab 与角标
  dockInbox,

  /// 底部 Dock · 设置 Tab
  dockSettings,
}

/// 轻语胶囊上的按需快捷交互动作（无动作时胶囊保持穿透不挡手势）
class WhisperAction {
  const WhisperAction({
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;
}

/// 轻语胶囊渲染快照（独立通过 ValueNotifier 局部刷新，不触发主屏 4 个 Tab 重建）
class WhisperCapsuleState {
  const WhisperCapsuleState({
    this.banner,
    this.tone = WhisperTone.calm,
    this.hapticPulse,
    this.action,
    this.durationMs = 2200,
    this.revision = 0,
  });

  final String? banner;
  final WhisperTone tone;
  final HapticPulseEvent? hapticPulse;
  final WhisperAction? action;
  final int durationMs;
  final int revision;

  bool get visible => banner != null || hapticPulse != null;

  String get message =>
      banner ??
      (hapticPulse != null ? '触觉 · ${hapticPulse!.pattern.label}' : '');
}

/// 跨组件瞬时联动脉冲快照（全部驱动一次性有限时长动效，绝不常驻后台 Ticker）
class LinkagePulseState {
  const LinkagePulseState({
    this.statusBadgeSeq = 0,
    this.levelStripSeq = 0,
    this.levelStripIsLevelUp = false,
    this.decisionBarSeq = 0,
    this.decisionBarHighRisk = false,
    this.careBarSeq = 0,
    this.careActionKey,
    this.dockTarget,
    this.dockPulseSeq = 0,
    this.dockHighRisk = false,
  });

  final int statusBadgeSeq;
  final int levelStripSeq;
  final bool levelStripIsLevelUp;
  final int decisionBarSeq;
  final bool decisionBarHighRisk;
  final int careBarSeq;
  final String? careActionKey;
  final LinkageTarget? dockTarget;
  final int dockPulseSeq;
  final bool dockHighRisk;

  LinkagePulseState copyWith({
    int? statusBadgeSeq,
    int? levelStripSeq,
    bool? levelStripIsLevelUp,
    int? decisionBarSeq,
    bool? decisionBarHighRisk,
    int? careBarSeq,
    String? careActionKey,
    LinkageTarget? dockTarget,
    int? dockPulseSeq,
    bool? dockHighRisk,
  }) {
    return LinkagePulseState(
      statusBadgeSeq: statusBadgeSeq ?? this.statusBadgeSeq,
      levelStripSeq: levelStripSeq ?? this.levelStripSeq,
      levelStripIsLevelUp: levelStripIsLevelUp ?? this.levelStripIsLevelUp,
      decisionBarSeq: decisionBarSeq ?? this.decisionBarSeq,
      decisionBarHighRisk: decisionBarHighRisk ?? this.decisionBarHighRisk,
      careBarSeq: careBarSeq ?? this.careBarSeq,
      careActionKey: careActionKey ?? this.careActionKey,
      dockTarget: dockTarget ?? this.dockTarget,
      dockPulseSeq: dockPulseSeq ?? this.dockPulseSeq,
      dockHighRisk: dockHighRisk ?? this.dockHighRisk,
    );
  }
}

/// 全局反馈与通知动效编排器
///
/// 职责：
/// 1. 统一管理轻语胶囊的语义、倒计时、可点击快捷动作与触觉波形合流；
/// 2. 在高频连点期间抑制纯触觉占位文案（`触觉 · 连击升温`）打断留白，但保留有效文案的波形同步与设置页试震展示；
/// 3. 同步向顶栏状态胶囊、成长等级条、照料栏、决策预览条和底部 Dock 派发一次性联动脉冲，
///    让所有通知胶囊与界面动效形成协调一致的因果响应。
class FeedbackChoreographer {
  final ValueNotifier<WhisperCapsuleState> whisper =
      ValueNotifier<WhisperCapsuleState>(const WhisperCapsuleState());
  final ValueNotifier<LinkagePulseState> pulse =
      ValueNotifier<LinkagePulseState>(const LinkagePulseState());

  Timer? _bannerTimer;
  Timer? _hapticTimer;
  bool _disposed = false;

  /// 常规单点/连击节拍仅在已有轻语横幅时同步驱动波形，不单独弹出「触觉 · xxx」占位胶囊
  static bool isSilentStandaloneHaptic(PetHapticPattern pattern) {
    return pattern == PetHapticPattern.petTap ||
        pattern == PetHapticPattern.comboTickT2 ||
        pattern == PetHapticPattern.comboTickT3 ||
        pattern == PetHapticPattern.comboTickT4 ||
        pattern == PetHapticPattern.comboTickT5;
  }

  /// 展示轻语通知胶囊，并可同时联动点亮关联的界面胶囊 / Dock 节点
  void showWhisper(
    String text, {
    WhisperTone tone = WhisperTone.calm,
    WhisperAction? action,
    Duration? duration,
    Iterable<LinkageTarget> targets = const [],
    String? careActionKey,
    bool isLevelUp = false,
  }) {
    if (_disposed) return;
    final effectiveDuration =
        duration ??
        switch (tone) {
          WhisperTone.highRisk => const Duration(milliseconds: 3400),
          WhisperTone.decision => const Duration(milliseconds: 3000),
          WhisperTone.celebrate => const Duration(milliseconds: 2600),
          _ => const Duration(milliseconds: 2200),
        };

    _bannerTimer?.cancel();
    final cur = whisper.value;
    final nextRevision = cur.revision + 1;
    whisper.value = WhisperCapsuleState(
      banner: text,
      tone: tone,
      hapticPulse: cur.hapticPulse,
      action: action,
      durationMs: effectiveDuration.inMilliseconds,
      revision: nextRevision,
    );

    _bannerTimer = Timer(effectiveDuration, () {
      if (_disposed) return;
      final latest = whisper.value;
      if (latest.revision == nextRevision || latest.banner == text) {
        final keepHaptic =
            latest.hapticPulse != null &&
            !isSilentStandaloneHaptic(latest.hapticPulse!.pattern);
        whisper.value = WhisperCapsuleState(
          banner: null,
          tone: WhisperTone.calm,
          hapticPulse: keepHaptic ? latest.hapticPulse : null,
          action: null,
          durationMs: 1600,
          revision: latest.revision,
        );
      }
    });

    if (targets.isNotEmpty) {
      emitPulse(
        targets,
        highRisk: tone == WhisperTone.highRisk,
        careActionKey: careActionKey,
        isLevelUp: isLevelUp,
      );
    }
  }

  /// 立即收起轻语胶囊（例如用户点击了胶囊快捷动作或进入全屏晋升演出）
  void dismissWhisper() {
    if (_disposed) return;
    _bannerTimer?.cancel();
    _hapticTimer?.cancel();
    final cur = whisper.value;
    if (!cur.visible) return;
    whisper.value = WhisperCapsuleState(
      banner: null,
      tone: WhisperTone.calm,
      hapticPulse: null,
      action: null,
      revision: cur.revision,
    );
  }

  /// 接收 HapticDirector 的触觉脉冲：与当前轻语胶囊柔和合流，不抢话不闪断
  void handleHapticPulse(HapticPulseEvent event) {
    if (_disposed) return;
    final cur = whisper.value;
    // 无有效文案且属于高频连击节拍时，保持舞台留白，不在底部刷出「触觉 · 连击升温」
    if (cur.banner == null && isSilentStandaloneHaptic(event.pattern)) {
      return;
    }

    _hapticTimer?.cancel();
    final nextRevision = cur.banner == null ? cur.revision + 1 : cur.revision;
    whisper.value = WhisperCapsuleState(
      banner: cur.banner,
      tone: cur.banner != null ? cur.tone : WhisperTone.calm,
      hapticPulse: event,
      action: cur.action,
      durationMs: cur.banner != null ? cur.durationMs : 1600,
      revision: nextRevision,
    );

    _hapticTimer = Timer(const Duration(milliseconds: 1600), () {
      if (_disposed) return;
      final latest = whisper.value;
      if (latest.hapticPulse?.sequenceId == event.sequenceId) {
        whisper.value = WhisperCapsuleState(
          banner: latest.banner,
          tone: latest.tone,
          hapticPulse: null,
          action: latest.action,
          durationMs: latest.durationMs,
          revision: latest.revision,
        );
      }
    });
  }

  /// 向指定的一组界面节点广播联动脉冲
  void emitPulse(
    Iterable<LinkageTarget> targets, {
    bool highRisk = false,
    String? careActionKey,
    bool isLevelUp = false,
  }) {
    if (_disposed) return;
    var next = pulse.value;
    for (final target in targets) {
      switch (target) {
        case LinkageTarget.statusBadge:
          next = next.copyWith(statusBadgeSeq: next.statusBadgeSeq + 1);
        case LinkageTarget.levelStrip:
          next = next.copyWith(
            levelStripSeq: next.levelStripSeq + 1,
            levelStripIsLevelUp: isLevelUp,
          );
        case LinkageTarget.decisionBar:
          next = next.copyWith(
            decisionBarSeq: next.decisionBarSeq + 1,
            decisionBarHighRisk: highRisk,
          );
        case LinkageTarget.careBar:
          next = next.copyWith(
            careBarSeq: next.careBarSeq + 1,
            careActionKey: careActionKey,
          );
        case LinkageTarget.dockShop:
        case LinkageTarget.dockVoice:
        case LinkageTarget.dockInbox:
        case LinkageTarget.dockSettings:
          next = next.copyWith(
            dockTarget: target,
            dockPulseSeq: next.dockPulseSeq + 1,
            dockHighRisk: highRisk,
          );
      }
    }
    pulse.value = next;
  }

  void dispose() {
    _disposed = true;
    _bannerTimer?.cancel();
    _hapticTimer?.cancel();
    whisper.dispose();
    pulse.dispose();
  }
}
