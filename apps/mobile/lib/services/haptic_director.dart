import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'native_bridge.dart';

// 方向 A 分级触觉语义类型（按交互重量映射至 iOS Taptic Engine / Android 线性马达）
enum PetHapticPattern {
  petTap('轻触抚摸', '单脉冲 · 清脆', [16]),
  comboTickT2('连击升温', '弹性单振 · 增强', [20]),
  comboTickT3('琥珀连击', '紧实单振 · 有力', [24]),
  comboTickT4('窑火连击', '双拍重击 · 饱满', [16, 26, 24]),
  comboTickT5('满格脉冲', '满幅双振 · 炽热', [18, 22, 28]),
  petCombo('连戳撒娇', '双连脉冲 · 跃动', [18, 46, 26]),
  careFeed('喂食照料', '柔和递进 · 满足', [16, 75, 24]),
  careClean('深度清洁', '轻快双振 · 焕新', [14, 42, 18]),
  coinDrop('金币入袋', '清脆三连 · 落袋', [14, 38, 18, 38, 26]),
  holdTickLight('蓄力 25%', '微刻度 · 轻', [12]),
  holdTickMedium('蓄力 50%', '微刻度 · 中', [18]),
  holdTickStrong('蓄力 75%', '微刻度 · 强', [24]),
  holdConfirm('高危确认', '双段扎实 · 锁定', [30, 65, 24]),
  decisionDeny('拒绝 / 取消', '克制顿挫', [20, 90, 14]),
  sickShiver('虚弱轻颤', '低频提醒', [12, 75, 12]),
  levelUp('成长晋级', '四拍渐强 · 跃迁', [16, 44, 22, 44, 28, 56, 36]);

  const PetHapticPattern(this.label, this.profileLabel, this.timelineMs);
  final String label;
  final String profileLabel;
  // 交替表示 [振, 停, 振, 停...] 毫秒序列，供波形可视化与 Android 线性马达对照
  final List<int> timelineMs;
}

/// 按当前连击数选择递进触觉模式（越连越有力，里程碑另行抢占播放）。
PetHapticPattern comboTapHapticFor(int comboCount) {
  if (comboCount >= 99) return PetHapticPattern.comboTickT5;
  if (comboCount >= 50) return PetHapticPattern.comboTickT4;
  if (comboCount >= 25) return PetHapticPattern.comboTickT3;
  if (comboCount >= 10) return PetHapticPattern.comboTickT2;
  return PetHapticPattern.petTap;
}

bool _isThrottledTapPattern(PetHapticPattern pattern) {
  return pattern == PetHapticPattern.petTap ||
      pattern == PetHapticPattern.comboTickT2 ||
      pattern == PetHapticPattern.comboTickT3 ||
      pattern == PetHapticPattern.comboTickT4 ||
      pattern == PetHapticPattern.comboTickT5;
}

// 触觉触发事件快照（用于开发预览态在界面上呈现细腻的振动波形反馈）
class HapticPulseEvent {
  const HapticPulseEvent({
    required this.pattern,
    required this.triggeredAt,
    required this.sequenceId,
  });

  final PetHapticPattern pattern;
  final int triggeredAt;
  final int sequenceId;
}

// 全局触觉导演：统一编排多拍触觉序列，支持一键静音关闭与测试环境安全隔离
class HapticDirector {
  HapticDirector._();
  static final HapticDirector instance = HapticDirector._();

  bool enabled = true;
  int _seq = 0;
  int _lastPetTapAtMs = 0;

  /// 常规单点/连击节拍的最小间隔：高速连点时既跟手又避免线性马达粘连发糊
  static const int _petTapMinGapMs = 55;
  final ValueNotifier<HapticPulseEvent?> lastPulse = ValueNotifier(null);

  void play(PetHapticPattern pattern) {
    if (!enabled) return;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    // 仅对常规单点与连击节拍做节流；里程碑（petCombo / coinDrop / levelUp 等）无条件抢占
    if (_isThrottledTapPattern(pattern)) {
      if (nowMs - _lastPetTapAtMs < _petTapMinGapMs) return;
      _lastPetTapAtMs = nowMs;
    }

    _seq++;
    lastPulse.value = HapticPulseEvent(
      pattern: pattern,
      triggeredAt: nowMs,
      sequenceId: _seq,
    );

    // 优先尝试原生线性马达（Android VibrationEffect / iOS Taptic Engine），未接管时平滑回退 Flutter HapticFeedback
    NativeBridge.instance
        .playLinearHaptic(
          patternKey: pattern.name,
          timelineMs: pattern.timelineMs,
        )
        .then((handledByNative) {
          if (!handledByNative && enabled) {
            _playFallbackFlutterHaptic(pattern);
          }
        });
  }

  void _playFallbackFlutterHaptic(PetHapticPattern pattern) {
    switch (pattern) {
      case PetHapticPattern.petTap:
        HapticFeedback.lightImpact();
      case PetHapticPattern.comboTickT2:
        HapticFeedback.mediumImpact();
      case PetHapticPattern.comboTickT3:
        HapticFeedback.mediumImpact();
      case PetHapticPattern.comboTickT4:
        HapticFeedback.heavyImpact();
      case PetHapticPattern.comboTickT5:
        _runSequence([
          (0, HapticFeedback.heavyImpact),
          (42, HapticFeedback.mediumImpact),
        ]);
      case PetHapticPattern.petCombo:
        _runSequence([
          (0, HapticFeedback.mediumImpact),
          (55, HapticFeedback.heavyImpact),
        ]);
      case PetHapticPattern.careFeed:
        _runSequence([
          (0, HapticFeedback.lightImpact),
          (90, HapticFeedback.mediumImpact),
        ]);
      case PetHapticPattern.careClean:
        _runSequence([
          (0, HapticFeedback.selectionClick),
          (55, HapticFeedback.lightImpact),
        ]);
      case PetHapticPattern.coinDrop:
        _runSequence([
          (0, HapticFeedback.selectionClick),
          (45, HapticFeedback.selectionClick),
          (90, HapticFeedback.lightImpact),
        ]);
      case PetHapticPattern.holdTickLight:
        HapticFeedback.selectionClick();
      case PetHapticPattern.holdTickMedium:
        HapticFeedback.lightImpact();
      case PetHapticPattern.holdTickStrong:
        HapticFeedback.mediumImpact();
      case PetHapticPattern.holdConfirm:
        _runSequence([
          (0, HapticFeedback.heavyImpact),
          (80, HapticFeedback.mediumImpact),
        ]);
      case PetHapticPattern.decisionDeny:
        _runSequence([
          (0, HapticFeedback.mediumImpact),
          (105, HapticFeedback.lightImpact),
        ]);
      case PetHapticPattern.sickShiver:
        _runSequence([
          (0, HapticFeedback.selectionClick),
          (85, HapticFeedback.selectionClick),
        ]);
      case PetHapticPattern.levelUp:
        _runSequence([
          (0, HapticFeedback.selectionClick),
          (55, HapticFeedback.lightImpact),
          (120, HapticFeedback.mediumImpact),
          (205, HapticFeedback.heavyImpact),
        ]);
    }
  }

  void _runSequence(List<(int, Future<void> Function())> steps) {
    for (final (delayMs, call) in steps) {
      if (delayMs == 0) {
        call();
      } else {
        Timer(Duration(milliseconds: delayMs), () {
          if (enabled) call();
        });
      }
    }
  }
}
