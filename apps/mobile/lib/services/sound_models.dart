import 'haptic_director.dart';

/// 音效语义分类（用于用户按需单独静默互动轻音或决策提示音）
enum PetSoundCategory {
  /// 抚摸、连击、喂食、清洁、虚弱轻颤等日常养宠微声
  interaction('互动与照料'),

  /// 待拍板到达、高危蓄力与确认、拒绝与 Mac 连线提示音
  decision('决策与协同'),

  /// 金币入袋、明信片签发、升级与成就庆贺清响
  celebration('奖励与晋级');

  const PetSoundCategory(this.label);
  final String label;
}

/// 方向 A「温润窑瓷微声」全量 19 组语义音效枚举
///
/// 全部与 `scripts/build-sound-assets.py` 生成的 `assets/sounds/sfx_<wireKey>.wav`
/// 一一对应，且与 `PetHapticPattern` 共享触觉—听觉同步语义。
enum PetSoundCue {
  petTap(
    wireKey: 'pet_tap',
    label: '轻触瓷音',
    subtitle: '指腹轻叩哑光白瓷 · C5',
    category: PetSoundCategory.interaction,
    defaultGain: 0.90,
    isThrottledTap: true,
  ),
  comboTickT2(
    wireKey: 'combo_tick_t2',
    label: '连击升温',
    subtitle: '连击 10+ 顺阶攀升 · D5',
    category: PetSoundCategory.interaction,
    defaultGain: 0.92,
    isThrottledTap: true,
  ),
  comboTickT3(
    wireKey: 'combo_tick_t3',
    label: '琥珀连击',
    subtitle: '连击 25+ 温润渐明 · E5',
    category: PetSoundCategory.interaction,
    defaultGain: 0.94,
    isThrottledTap: true,
  ),
  comboTickT4(
    wireKey: 'combo_tick_t4',
    label: '窑火连击',
    subtitle: '连击 50+ 双叩陶铃 · G5',
    category: PetSoundCategory.interaction,
    defaultGain: 0.96,
    isThrottledTap: true,
  ),
  comboTickT5(
    wireKey: 'combo_tick_t5',
    label: '满格清响',
    subtitle: '连击 99+ 五度星芒 · A5',
    category: PetSoundCategory.interaction,
    defaultGain: 1.00,
    isThrottledTap: true,
  ),
  petCombo(
    wireKey: 'pet_combo',
    label: '连戳撒娇',
    subtitle: '双音雀鸣瓷铃 · E5→A5',
    category: PetSoundCategory.interaction,
    defaultGain: 0.95,
  ),
  careFeed(
    wireKey: 'care_feed',
    label: '喂食满足',
    subtitle: '瓷碗轻碰与温润咀嚼',
    category: PetSoundCategory.interaction,
    defaultGain: 0.92,
  ),
  careClean(
    wireKey: 'care_clean',
    label: '水釉清洁',
    subtitle: '清透水釉上滑泛音',
    category: PetSoundCategory.interaction,
    defaultGain: 0.90,
  ),
  coinDrop(
    wireKey: 'coin_drop',
    label: '金币落袋',
    subtitle: '釉币三连清脆落袋',
    category: PetSoundCategory.celebration,
    defaultGain: 0.94,
  ),
  holdTickLight(
    wireKey: 'hold_tick_light',
    label: '蓄力刻度 · 轻',
    subtitle: '高危长按 25% 木石刻度',
    category: PetSoundCategory.decision,
    defaultGain: 0.72,
  ),
  holdTickMedium(
    wireKey: 'hold_tick_medium',
    label: '蓄力刻度 · 中',
    subtitle: '高危长按 50% 木石刻度',
    category: PetSoundCategory.decision,
    defaultGain: 0.84,
  ),
  holdTickStrong(
    wireKey: 'hold_tick_strong',
    label: '蓄力刻度 · 强',
    subtitle: '高危长按 75% 临界刻度',
    category: PetSoundCategory.decision,
    defaultGain: 0.94,
  ),
  holdConfirm(
    wireKey: 'hold_confirm',
    label: '高危确认锁定',
    subtitle: '低沉木石锚点 + 五度合鸣',
    category: PetSoundCategory.decision,
    defaultGain: 1.00,
    isHighRiskAlert: true,
  ),
  decisionArrive(
    wireKey: 'decision_arrive',
    label: '待拍板轻唤',
    subtitle: '柔和暖琥珀双音轻唤',
    category: PetSoundCategory.decision,
    defaultGain: 0.92,
  ),
  decisionHighRisk(
    wireKey: 'decision_high_risk',
    label: '高危双叩警示',
    subtitle: '克制沉稳低音双叩',
    category: PetSoundCategory.decision,
    defaultGain: 1.00,
    isHighRiskAlert: true,
  ),
  decisionDeny(
    wireKey: 'decision_deny',
    label: '拒绝与取消',
    subtitle: '柔和下沉木石轻顿',
    category: PetSoundCategory.decision,
    defaultGain: 0.86,
  ),
  sickShiver(
    wireKey: 'sick_shiver',
    label: '虚弱轻颤',
    subtitle: '低频柔和空灵微鸣',
    category: PetSoundCategory.interaction,
    defaultGain: 0.78,
  ),
  levelUp(
    wireKey: 'level_up',
    label: '成长晋级清响',
    subtitle: '五声窑瓷清雅琶音',
    category: PetSoundCategory.celebration,
    defaultGain: 1.00,
  ),
  syncPulse(
    wireKey: 'sync_pulse',
    label: '跨端连线握手',
    subtitle: '轻透双音晶体脉冲',
    category: PetSoundCategory.decision,
    defaultGain: 0.80,
  );

  const PetSoundCue({
    required this.wireKey,
    required this.label,
    required this.subtitle,
    required this.category,
    this.defaultGain = 1.0,
    this.isThrottledTap = false,
    this.isHighRiskAlert = false,
  });

  final String wireKey;
  final String label;
  final String subtitle;
  final PetSoundCategory category;
  final double defaultGain;
  final bool isThrottledTap;
  final bool isHighRiskAlert;

  /// Flutter 资产路径（Android / iOS 原生层共用同一份 WAV 资产）
  String get assetPath => 'assets/sounds/sfx_$wireKey.wav';
}

/// 按当前连击数选择五声递增瓷音档位（与 `comboTapHapticFor` 严格对齐）
PetSoundCue comboTapSoundFor(int comboCount) {
  if (comboCount >= 99) return PetSoundCue.comboTickT5;
  if (comboCount >= 50) return PetSoundCue.comboTickT4;
  if (comboCount >= 25) return PetSoundCue.comboTickT3;
  if (comboCount >= 10) return PetSoundCue.comboTickT2;
  return PetSoundCue.petTap;
}

/// 为试听与兜底提供触觉语义到默认窑瓷音效的映射
PetSoundCue soundCueForHaptic(PetHapticPattern pattern) {
  return switch (pattern) {
    PetHapticPattern.petTap => PetSoundCue.petTap,
    PetHapticPattern.comboTickT2 => PetSoundCue.comboTickT2,
    PetHapticPattern.comboTickT3 => PetSoundCue.comboTickT3,
    PetHapticPattern.comboTickT4 => PetSoundCue.comboTickT4,
    PetHapticPattern.comboTickT5 => PetSoundCue.comboTickT5,
    PetHapticPattern.petCombo => PetSoundCue.petCombo,
    PetHapticPattern.careFeed => PetSoundCue.careFeed,
    PetHapticPattern.careClean => PetSoundCue.careClean,
    PetHapticPattern.coinDrop => PetSoundCue.coinDrop,
    PetHapticPattern.holdTickLight => PetSoundCue.holdTickLight,
    PetHapticPattern.holdTickMedium => PetSoundCue.holdTickMedium,
    PetHapticPattern.holdTickStrong => PetSoundCue.holdTickStrong,
    PetHapticPattern.holdConfirm => PetSoundCue.holdConfirm,
    PetHapticPattern.decisionDeny => PetSoundCue.decisionDeny,
    PetHapticPattern.sickShiver => PetSoundCue.sickShiver,
    PetHapticPattern.levelUp => PetSoundCue.levelUp,
  };
}

/// 本机音效偏好设置（持久化于 `pocket_pet.db` 的 `app_preferences` 表，不污染跨端协议）
class SoundPreferences {
  const SoundPreferences({
    this.enabled = true,
    this.volume = 0.68,
    this.interactionSoundsEnabled = true,
    this.decisionSoundsEnabled = true,
    this.respectSilentMode = true,
    this.followQuietHours = true,
  });

  final bool enabled;
  final double volume;
  final bool interactionSoundsEnabled;
  final bool decisionSoundsEnabled;
  final bool respectSilentMode;
  final bool followQuietHours;

  /// 用于设置一级页右侧的紧凑摘要文案
  String get summaryLabel {
    if (!enabled) return '已静音';
    final pct = (volume.clamp(0.0, 1.0) * 100).round();
    if (volume <= 0.50) return '轻柔 · $pct%';
    if (volume >= 0.85) return '清晰 · $pct%';
    return '温润 · $pct%';
  }

  SoundPreferences copyWith({
    bool? enabled,
    double? volume,
    bool? interactionSoundsEnabled,
    bool? decisionSoundsEnabled,
    bool? respectSilentMode,
    bool? followQuietHours,
  }) {
    return SoundPreferences(
      enabled: enabled ?? this.enabled,
      volume: (volume ?? this.volume).clamp(0.15, 1.0),
      interactionSoundsEnabled:
          interactionSoundsEnabled ?? this.interactionSoundsEnabled,
      decisionSoundsEnabled:
          decisionSoundsEnabled ?? this.decisionSoundsEnabled,
      respectSilentMode: respectSilentMode ?? this.respectSilentMode,
      followQuietHours: followQuietHours ?? this.followQuietHours,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'volume': double.parse(volume.clamp(0.15, 1.0).toStringAsFixed(2)),
        'interactionSoundsEnabled': interactionSoundsEnabled,
        'decisionSoundsEnabled': decisionSoundsEnabled,
        'respectSilentMode': respectSilentMode,
        'followQuietHours': followQuietHours,
      };

  factory SoundPreferences.fromJson(Map<String, dynamic> json) {
    final rawVolume = (json['volume'] as num?)?.toDouble() ?? 0.68;
    return SoundPreferences(
      enabled: (json['enabled'] as bool?) ?? true,
      volume: rawVolume.isFinite ? rawVolume.clamp(0.15, 1.0) : 0.68,
      interactionSoundsEnabled:
          (json['interactionSoundsEnabled'] as bool?) ?? true,
      decisionSoundsEnabled: (json['decisionSoundsEnabled'] as bool?) ?? true,
      respectSilentMode: (json['respectSilentMode'] as bool?) ?? true,
      followQuietHours: (json['followQuietHours'] as bool?) ?? true,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SoundPreferences &&
        other.enabled == enabled &&
        (other.volume - volume).abs() < 0.001 &&
        other.interactionSoundsEnabled == interactionSoundsEnabled &&
        other.decisionSoundsEnabled == decisionSoundsEnabled &&
        other.respectSilentMode == respectSilentMode &&
        other.followQuietHours == followQuietHours;
  }

  @override
  int get hashCode => Object.hash(
        enabled,
        (volume * 100).round(),
        interactionSoundsEnabled,
        decisionSoundsEnabled,
        respectSilentMode,
        followQuietHours,
      );
}

/// 音效触发事件快照（供诊断与设置页试听动效使用）
class SoundCueEvent {
  const SoundCueEvent({
    required this.cue,
    required this.volume,
    required this.triggeredAt,
    required this.sequenceId,
  });

  final PetSoundCue cue;
  final double volume;
  final int triggeredAt;
  final int sequenceId;
}
