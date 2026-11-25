import 'dart:async';

import 'package:flutter/foundation.dart';

import 'native_bridge.dart';
import 'notification_models.dart';
import 'notification_planner.dart';
import 'sound_models.dart';

typedef SoundPlayDelegate = Future<bool> Function({
  required String cueKey,
  required double volume,
  required bool respectSilentMode,
});

typedef SoundPreloadDelegate = Future<void> Function(List<String> cueKeys);

/// 全局窑瓷音效导演（对标 `HapticDirector`）
///
/// 职责：
/// 1. 统一管理本机音效偏好（总开关、音量、分类开关、系统静音与夜间免打扰联动）；
/// 2. 对高速连击单点施加 `55ms` 防粘连节流，与线性马达节拍严丝合缝，里程碑/决策音无条件抢占；
/// 3. 通过可注入的原生通道委托调用 Android `SoundPool` / iOS `AVAudioPlayer` 播放预生成窑瓷 WAV，
///    单元测试与无宿主 Web 预览环境下自动安全静默降级。
class SoundDirector {
  SoundDirector({
    SoundPlayDelegate? playDelegate,
    SoundPreloadDelegate? preloadDelegate,
    DateTime Function()? clock,
  })  : _playDelegate = playDelegate ?? _defaultPlayDelegate,
        _preloadDelegate = preloadDelegate ?? _defaultPreloadDelegate,
        _clock = clock ?? DateTime.now;

  static final SoundDirector instance = SoundDirector();

  /// 常规单点与连击节拍的最小间隔（与 HapticDirector 的 55ms 完全一致）
  static const int tapMinGapMs = 55;

  final SoundPlayDelegate _playDelegate;
  final SoundPreloadDelegate _preloadDelegate;
  final DateTime Function() _clock;

  SoundPreferences _preferences = const SoundPreferences();
  NotificationPreferences _notificationPrefs = const NotificationPreferences();
  int _seq = 0;
  int _lastTapAtMs = 0;
  bool _preloaded = false;

  final ValueNotifier<SoundCueEvent?> lastCue = ValueNotifier(null);

  SoundPreferences get preferences => _preferences;

  /// 更新本机音效偏好（由主屏冷启动与设置页改动驱动）
  void updatePreferences(SoundPreferences prefs) {
    _preferences = prefs;
    if (prefs.enabled && !_preloaded) {
      unawaited(warmUp());
    }
  }

  /// 同步通知免打扰时段，供 `followQuietHours` 判断复用
  void updateNotificationPreferences(NotificationPreferences prefs) {
    _notificationPrefs = prefs;
  }

  /// 预热高频窑瓷音频到原生内存池，消除首次轻触延迟
  Future<void> warmUp() async {
    if (_preloaded || !_preferences.enabled) return;
    _preloaded = true;
    const warmKeys = <String>[
      'pet_tap',
      'combo_tick_t2',
      'combo_tick_t3',
      'combo_tick_t4',
      'combo_tick_t5',
      'pet_combo',
      'care_feed',
      'care_clean',
      'coin_drop',
      'hold_tick_light',
      'hold_tick_medium',
      'hold_tick_strong',
      'hold_confirm',
      'decision_arrive',
      'decision_high_risk',
      'decision_deny',
      'sick_shiver',
      'level_up',
      'sync_pulse',
    ];
    await _preloadDelegate(warmKeys);
  }

  /// 判断当前时刻是否允许播放指定音效（纯规则检查，便于单测验证）
  bool shouldPlay(PetSoundCue cue, {DateTime? now, bool isPreview = false}) {
    if (!isPreview && !_preferences.enabled) return false;
    if (!isPreview) {
      if (cue.category == PetSoundCategory.interaction &&
          !_preferences.interactionSoundsEnabled) {
        return false;
      }
      if (cue.category == PetSoundCategory.decision &&
          !_preferences.decisionSoundsEnabled) {
        return false;
      }
      if (_preferences.followQuietHours) {
        final currentTime = now ?? _clock();
        final inQuiet =
            NotificationPlanner.isInQuietHours(currentTime, _notificationPrefs);
        if (inQuiet) {
          final allowBreakthrough = cue.isHighRiskAlert &&
              _notificationPrefs.allowHighRiskInQuietHours;
          if (!allowBreakthrough) return false;
        }
      }
    }
    return true;
  }

  /// 播放指定语义音效；返回是否通过节流与静音/免打扰校验并派发给原生层
  bool play(PetSoundCue cue) {
    final now = _clock();
    if (!shouldPlay(cue, now: now)) return false;

    final nowMs = now.millisecondsSinceEpoch;
    // 仅对常规单点与连击节拍做节流；里程碑/决策/庆贺无条件抢占
    if (cue.isThrottledTap) {
      if (nowMs - _lastTapAtMs < tapMinGapMs) return false;
      _lastTapAtMs = nowMs;
    }

    return _dispatch(
      cue,
      nowMs: nowMs,
      respectSilentMode: _preferences.respectSilentMode,
    );
  }

  /// 设置页试听专用：绕过免打扰时段与分类开关（便于夜间调音），仍按当前音量缩放
  bool preview(PetSoundCue cue) {
    final nowMs = _clock().millisecondsSinceEpoch;
    return _dispatch(
      cue,
      nowMs: nowMs,
      respectSilentMode: _preferences.respectSilentMode,
    );
  }

  bool _dispatch(
    PetSoundCue cue, {
    required int nowMs,
    required bool respectSilentMode,
  }) {
    final effectiveVolume =
        (_preferences.volume * cue.defaultGain).clamp(0.0, 1.0);
    if (effectiveVolume <= 0.001) return false;

    _seq++;
    lastCue.value = SoundCueEvent(
      cue: cue,
      volume: effectiveVolume,
      triggeredAt: nowMs,
      sequenceId: _seq,
    );

    unawaited(
      _playDelegate(
        cueKey: cue.wireKey,
        volume: effectiveVolume,
        respectSilentMode: respectSilentMode,
      ),
    );
    return true;
  }

  static Future<bool> _defaultPlayDelegate({
    required String cueKey,
    required double volume,
    required bool respectSilentMode,
  }) {
    return NativeBridge.instance.playSoundCue(
      cueKey: cueKey,
      volume: volume,
      respectSilentMode: respectSilentMode,
    );
  }

  static Future<void> _defaultPreloadDelegate(List<String> cueKeys) {
    return NativeBridge.instance.preloadSoundCues(cueKeys);
  }
}
