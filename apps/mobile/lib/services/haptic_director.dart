import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'native_bridge.dart';

// 方向 A 分级触觉语义类型（按交互重量映射至 iOS Taptic Engine / Android 线性马达）
enum PetHapticPattern {
  petTap('轻触抚摸', '单脉冲 · 轻弹', [12]),
  petCombo('连戳撒娇', '双连脉冲 · 轻盈', [10, 55, 14]),
  careFeed('喂食照料', '柔和递进 · 满足', [14, 80, 22]),
  careClean('深度清洁', '轻快双振 · 焕新', [10, 45, 12]),
  coinDrop('金币入袋', '清脆三连 · 落袋', [8, 42, 8, 42, 12]),
  holdTickLight('蓄力 25%', '微刻度 · 轻', [8]),
  holdTickMedium('蓄力 50%', '微刻度 · 中', [14]),
  holdTickStrong('蓄力 75%', '微刻度 · 强', [20]),
  holdConfirm('高危确认', '双段扎实 · 锁定', [28, 70, 20]),
  decisionDeny('拒绝 / 取消', '克制顿挫', [18, 95, 10]),
  sickShiver('虚弱轻颤', '低频提醒', [10, 75, 10]),
  levelUp('成长晋级', '四拍渐强 · 跃迁', [10, 50, 14, 50, 20, 65, 28]);

  const PetHapticPattern(this.label, this.profileLabel, this.timelineMs);
  final String label;
  final String profileLabel;
  // 交替表示 [振, 停, 振, 停...] 毫秒序列，供波形可视化与 Android 线性马达对照
  final List<int> timelineMs;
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
  final ValueNotifier<HapticPulseEvent?> lastPulse = ValueNotifier(null);

  void play(PetHapticPattern pattern) {
    if (!enabled) return;

    _seq++;
    lastPulse.value = HapticPulseEvent(
      pattern: pattern,
      triggeredAt: DateTime.now().millisecondsSinceEpoch,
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
      case PetHapticPattern.petCombo:
        _runSequence([
          (0, HapticFeedback.selectionClick),
          (65, HapticFeedback.lightImpact),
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
