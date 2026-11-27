import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../services/haptic_director.dart';
import '../../services/notification_planner.dart';
import '../../services/sound_director.dart';
import '../../services/sound_models.dart';
import '../../theme/direction_a_theme.dart';
import 'settings_widgets.dart';

// 二级设置页：音效反馈（方向 A · 温润窑瓷微声）
// 提供总开关、三档温润音量预设与精细滑杆、分类开关、系统静音/免打扰联动以及 8 组经典窑瓷音色试听台。
class SoundSettingsPage extends StatelessWidget {
  const SoundSettingsPage({
    super.key,
    required this.dataListenable,
  });

  final ValueListenable<SettingsViewData> dataListenable;

  static const List<({String label, double value, String key})> _volumePresets =
      [
    (label: '轻柔 45%', value: 0.45, key: 'sound_preset_soft'),
    (label: '温润 68%', value: 0.68, key: 'sound_preset_warm'),
    (label: '清晰 90%', value: 0.90, key: 'sound_preset_clear'),
  ];

  static const List<({PetSoundCue cue, PetHapticPattern haptic, bool isDanger})>
      _auditionCues = [
    (cue: PetSoundCue.petTap, haptic: PetHapticPattern.petTap, isDanger: false),
    (
      cue: PetSoundCue.petCombo,
      haptic: PetHapticPattern.petCombo,
      isDanger: false,
    ),
    (
      cue: PetSoundCue.careFeed,
      haptic: PetHapticPattern.careFeed,
      isDanger: false,
    ),
    (
      cue: PetSoundCue.careClean,
      haptic: PetHapticPattern.careClean,
      isDanger: false,
    ),
    (
      cue: PetSoundCue.coinDrop,
      haptic: PetHapticPattern.coinDrop,
      isDanger: false,
    ),
    (
      cue: PetSoundCue.decisionArrive,
      haptic: PetHapticPattern.petTap,
      isDanger: false,
    ),
    (
      cue: PetSoundCue.decisionHighRisk,
      haptic: PetHapticPattern.holdTickStrong,
      isDanger: true,
    ),
    (
      cue: PetSoundCue.levelUp,
      haptic: PetHapticPattern.levelUp,
      isDanger: false,
    ),
  ];

  void _update(SettingsViewData data, SoundPreferences next) {
    data.onUpdateSoundPreferences?.call(next);
  }

  void _audition(PetSoundCue cue, PetHapticPattern haptic) {
    HapticDirector.instance.play(haptic);
    SoundDirector.instance.preview(cue);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SettingsViewData>(
      valueListenable: dataListenable,
      builder: (context, data, _) {
        final prefs = data.soundPreferences;
        final pct = (prefs.volume.clamp(0.15, 1.0) * 100).round();
        final inQuietNow = prefs.enabled &&
            prefs.followQuietHours &&
            NotificationPlanner.isInQuietHours(
              DateTime.now(),
              data.notificationPreferences,
            );

        return SettingsSubpageScaffold(
          title: '音效反馈',
          trailing: Text(
            prefs.summaryLabel,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: DirectionATokens.mutedStone,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (inQuietNow) ...[
                Container(
                  key: const ValueKey('sound_quiet_hours_notice'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: DirectionATokens.warmAmberSoft,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: DirectionATokens.warmAmber.withValues(alpha: 0.25),
                    ),
                  ),
                  child: const Text(
                    '当前处于夜间免打扰时段，客厅互动音效已自动静默；下方试听台仍可按媒体音量发声，如需夜间也有互动音，可关闭「夜间免打扰静默」。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: DirectionATokens.graphiteInk,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              const SettingsGroupHeader('基础控制'),
              const SizedBox(height: 8),
              SettingsCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingsSwitchRow(
                      key: const ValueKey('switch_sound_enabled'),
                      title: '开启窑瓷音效',
                      subtitle: '抚摸、照料与待拍板时播放克制的白瓷与暖琥珀微声',
                      value: prefs.enabled,
                      onChanged: (enabled) {
                        _update(data, prefs.copyWith(enabled: enabled));
                        if (enabled) {
                          SoundDirector.instance.preview(PetSoundCue.petTap);
                        }
                      },
                    ),
                    if (prefs.enabled) ...[
                      const SettingsDivider(),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    '音量强度',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w500,
                                      color: DirectionATokens.graphiteInk,
                                    ),
                                  ),
                                ),
                                Text(
                                  '$pct%',
                                  key: const ValueKey('sound_volume_pct_label'),
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: DirectionATokens.warmAmber,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                for (var i = 0; i < _volumePresets.length; i++)
                                  ...[
                                    Expanded(
                                      child: SettingsPresetChip(
                                        key: ValueKey(_volumePresets[i].key),
                                        label: _volumePresets[i].label,
                                        selected: (prefs.volume -
                                                    _volumePresets[i].value)
                                                .abs() <
                                            0.04,
                                        onTap: () {
                                          _update(
                                            data,
                                            prefs.copyWith(
                                              volume: _volumePresets[i].value,
                                            ),
                                          );
                                          SoundDirector.instance.preview(
                                            PetSoundCue.petTap,
                                          );
                                        },
                                      ),
                                    ),
                                    if (i < _volumePresets.length - 1)
                                      const SizedBox(width: 8),
                                  ],
                              ],
                            ),
                            const SizedBox(height: 4),
                            SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                activeTrackColor: DirectionATokens.warmAmber,
                                inactiveTrackColor: DirectionATokens.warmMist,
                                thumbColor: DirectionATokens.graphiteInk,
                                overlayColor: DirectionATokens.warmAmberSoft,
                                trackHeight: 3,
                              ),
                              child: Slider(
                                key: const ValueKey('sound_volume_slider'),
                                value: prefs.volume.clamp(0.15, 1.0),
                                min: 0.15,
                                max: 1.0,
                                divisions: 17,
                                onChanged: (v) => _update(
                                  data,
                                  prefs.copyWith(volume: v),
                                ),
                                onChangeEnd: (_) => SoundDirector.instance
                                    .preview(PetSoundCue.petTap),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 18),
              const SettingsGroupHeader('分类与安静边界'),
              const SizedBox(height: 8),
              SettingsCard(
                child: Column(
                  children: [
                    SettingsSwitchRow(
                      key: const ValueKey('switch_sound_interaction'),
                      title: '抚摸与照料轻音',
                      subtitle: '轻触、连击五声攀升、喂食与清洁水釉音',
                      value: prefs.interactionSoundsEnabled,
                      onChanged: prefs.enabled
                          ? (v) => _update(
                                data,
                                prefs.copyWith(interactionSoundsEnabled: v),
                              )
                          : null,
                    ),
                    const SettingsDivider(),
                    SettingsSwitchRow(
                      key: const ValueKey('switch_sound_decision'),
                      title: '待拍板与协同提示音',
                      subtitle: '新任务轻唤、高危双叩警示、长按刻度与 Mac 连线',
                      value: prefs.decisionSoundsEnabled,
                      onChanged: prefs.enabled
                          ? (v) => _update(
                                data,
                                prefs.copyWith(decisionSoundsEnabled: v),
                              )
                          : null,
                    ),
                    const SettingsDivider(),
                    SettingsSwitchRow(
                      key: const ValueKey('switch_sound_respect_silent'),
                      title: '跟随系统静音模式',
                      subtitle: '手机开启静音或仅震动时自动静默，不打断音乐',
                      value: prefs.respectSilentMode,
                      onChanged: prefs.enabled
                          ? (v) => _update(
                                data,
                                prefs.copyWith(respectSilentMode: v),
                              )
                          : null,
                    ),
                    const SettingsDivider(),
                    SettingsSwitchRow(
                      key: const ValueKey('switch_sound_follow_quiet_hours'),
                      title: '夜间免打扰静默',
                      subtitle: '复用通知免打扰时段（默认 23:00–08:00）自动静音',
                      value: prefs.followQuietHours,
                      onChanged: prefs.enabled
                          ? (v) => _update(
                                data,
                                prefs.copyWith(followQuietHours: v),
                              )
                          : null,
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),
              const SettingsGroupHeader('窑瓷音色试听台'),
              const SizedBox(height: 8),
              SettingsCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '轻触下方音色即可试听并与线性马达波形同频呼应（峰值已限制在 -6 dBFS）：',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: DirectionATokens.mutedStone,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ValueListenableBuilder<SoundCueEvent?>(
                      valueListenable: SoundDirector.instance.lastCue,
                      builder: (context, lastEvent, _) {
                        return Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final item in _auditionCues)
                              _SoundAuditionChip(
                                key: ValueKey(
                                  'sound_audition_${item.cue.wireKey}',
                                ),
                                cue: item.cue,
                                isDanger: item.isDanger,
                                isActive: lastEvent?.cue == item.cue,
                                onTap: () =>
                                    _audition(item.cue, item.haptic),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SoundAuditionChip extends StatelessWidget {
  const _SoundAuditionChip({
    super.key,
    required this.cue,
    required this.isDanger,
    required this.isActive,
    required this.onTap,
  });

  final PetSoundCue cue;
  final bool isDanger;
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent =
        isDanger ? DirectionATokens.dangerCrimson : DirectionATokens.warmAmber;
    final soft =
        isDanger ? DirectionATokens.dangerSoft : DirectionATokens.warmAmberSoft;

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: isActive ? soft : DirectionATokens.canvasPorcelain,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isActive ? accent : DirectionATokens.subtleLine,
            width: isActive ? 1.1 : 0.9,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.graphic_eq_rounded,
              size: 14,
              color: isActive ? accent : DirectionATokens.mutedStone,
            ),
            const SizedBox(width: 6),
            Text(
              cue.label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                color: isActive ? accent : DirectionATokens.graphiteInk,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
