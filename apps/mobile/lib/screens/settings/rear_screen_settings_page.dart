import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../protocol/models.dart';
import '../../services/haptic_director.dart';
import '../../services/native_bridge.dart';
import '../../services/sound_director.dart';
import '../../services/sound_models.dart';
import '../../theme/direction_a_theme.dart';
import '../../widgets/pet_stage_view.dart';
import 'settings_widgets.dart';

// 二级设置页：小米妙享背屏（1:1 预览、机型校准、折叠位置微调与双通道部署）
class RearScreenSettingsPage extends StatefulWidget {
  const RearScreenSettingsPage({
    super.key,
    required this.dataListenable,
  });

  final ValueListenable<SettingsViewData> dataListenable;

  @override
  State<RearScreenSettingsPage> createState() => _RearScreenSettingsPageState();
}

class _RearScreenSettingsPageState extends State<RearScreenSettingsPage> {
  bool _offsetExpanded = false;
  bool _exporting = false;
  RearScreenExportResult? _lastExport;

  String _clockNow() {
    final now = DateTime.now();
    return '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _triggerExport(
    SettingsViewData data, {
    required bool preferShizuku,
  }) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    final res = await data.onExportRearScreen(
      data.snapshot.calibration,
      preferShizuku: preferShizuku,
    );
    if (!mounted) return;
    setState(() {
      _exporting = false;
      _lastExport = res;
    });
    HapticDirector.instance.play(
      res.success ? PetHapticPattern.careClean : PetHapticPattern.decisionDeny,
    );
    SoundDirector.instance.play(
      res.success ? PetSoundCue.careClean : PetSoundCue.decisionDeny,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SettingsViewData>(
      valueListenable: widget.dataListenable,
      builder: (context, data, _) {
        final cal = data.snapshot.calibration;
        final offsetSummary = (cal.offsetX == 0 && cal.offsetY == 0)
            ? '默认居中'
            : '${cal.offsetX >= 0 ? '+' : ''}${cal.offsetX}, ${cal.offsetY >= 0 ? '+' : ''}${cal.offsetY} px';

        return SettingsSubpageScaffold(
          title: '小米妙享背屏',
          trailing: Text(
            '${cal.canvasWidth} × ${cal.canvasHeight}',
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              color: DirectionATokens.mutedStone,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1:1 比例小米 17 Pro 妙享背屏实时微缩预览
              _RearScreenMiniPreview(
                calibration: cal,
                snapshot: data.snapshot,
                clockText: _clockNow(),
                petFxTrigger: data.petFxTrigger,
                isActive: data.isActive,
                onPetTap: data.onPetTap,
              ),

              const SizedBox(height: 18),
              const SettingsGroupHeader('显示与校准'),
              const SizedBox(height: 8),
              SettingsCard(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: SettingsPresetChip(
                            label: '17 Pro',
                            selected: cal.preset == 'mi17pro',
                            onTap: () => data.onUpdateCalibration(
                              RearScreenCalibration.mi17Pro.copyWith(
                                aodEnabled: cal.aodEnabled,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SettingsPresetChip(
                            label: '17 Pro Max',
                            selected: cal.preset == 'mi17promax',
                            onTap: () => data.onUpdateCalibration(
                              RearScreenCalibration.mi17ProMax.copyWith(
                                aodEnabled: cal.aodEnabled,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SettingsSwitchRow(
                      title: '息屏显示（AOD）',
                      subtitle: '纯黑极简线稿，亮灭屏自动防烧屏位移',
                      value: cal.aodEnabled,
                      onChanged: (enabled) => data.onUpdateCalibration(
                        cal.copyWith(aodEnabled: enabled),
                      ),
                    ),
                    const SettingsDivider(),
                    InkWell(
                      key: const ValueKey('rear_offset_toggle'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: () =>
                          setState(() => _offsetExpanded = !_offsetExpanded),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Text(
                                '位置微调',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: DirectionATokens.graphiteInk,
                                ),
                              ),
                            ),
                            Text(
                              offsetSummary,
                              style: const TextStyle(
                                fontSize: 12,
                                color: DirectionATokens.mutedStone,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              _offsetExpanded
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              size: 18,
                              color: DirectionATokens.mutedStone,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_offsetExpanded) ...[
                      const SizedBox(height: 4),
                      _OffsetSlider(
                        label: '左右微调',
                        value: cal.offsetX,
                        onChanged: (v) =>
                            data.onUpdateCalibration(cal.copyWith(offsetX: v)),
                      ),
                      _OffsetSlider(
                        label: '上下微调',
                        value: cal.offsetY,
                        onChanged: (v) =>
                            data.onUpdateCalibration(cal.copyWith(offsetY: v)),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 18),
              const SettingsGroupHeader('部署到背屏'),
              const SizedBox(height: 8),
              SettingsCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      data.capabilities.hasShizukuInstalled
                          ? '已检测到 Shizuku，支持免 Root 一键写入背屏主题；也可导出安装文件手动应用。'
                          : '支持免 Root 导出安装文件，或通过 Shizuku 一键写入。校准调整会自动实时同步。',
                      style: const TextStyle(
                        fontSize: 12,
                        color: DirectionATokens.mutedStone,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            key: const ValueKey('rear_export_bundle_button'),
                            onPressed: _exporting
                                ? null
                                : () => _triggerExport(
                                      data,
                                      preferShizuku: false,
                                    ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: DirectionATokens.graphiteInk,
                              side: const BorderSide(
                                color: DirectionATokens.subtleLine,
                              ),
                              shape: const StadiumBorder(),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              minimumSize: const Size(0, 42),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                _exporting ? '打包中…' : '导出安装文件',
                                maxLines: 1,
                                softWrap: false,
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            key: const ValueKey('rear_shizuku_write_button'),
                            onPressed: _exporting
                                ? null
                                : () => _triggerExport(
                                      data,
                                      preferShizuku: true,
                                    ),
                            style: FilledButton.styleFrom(
                              backgroundColor: DirectionATokens.graphiteInk,
                              shape: const StadiumBorder(),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              minimumSize: const Size(0, 42),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                data.capabilities.hasShizukuInstalled
                                    ? 'Shizuku 一键写入'
                                    : '检测 Shizuku 写入',
                                maxLines: 1,
                                softWrap: false,
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final ok =
                            await NativeBridge.instance.openRearScreenSettings();
                        if (!context.mounted) return;
                        if (!ok) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('请在小米 17 Pro 真机使用直达妙享背屏设置'),
                              duration: Duration(seconds: 2),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.open_in_new_rounded, size: 15),
                      label: const Text(
                        '前往系统妙享背屏设置',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: DirectionATokens.charcoalSub,
                        side: const BorderSide(
                          color: DirectionATokens.subtleLine,
                        ),
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        minimumSize: const Size(0, 42),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                    if (_lastExport != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _lastExport!.success
                              ? DirectionATokens.warmAmberSoft
                              : DirectionATokens.dangerSoft,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _lastExport!.message,
                              style: const TextStyle(
                                fontSize: 12,
                                color: DirectionATokens.graphiteInk,
                                height: 1.45,
                              ),
                            ),
                            if (_lastExport!.outputPath.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                '输出目录：${_lastExport!.outputPath}',
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                  color: DirectionATokens.mutedStone,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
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

class _RearScreenMiniPreview extends StatelessWidget {
  const _RearScreenMiniPreview({
    required this.calibration,
    required this.snapshot,
    required this.clockText,
    required this.isActive,
    this.petFxTrigger,
    this.onPetTap,
  });

  final RearScreenCalibration calibration;
  final PocketPetSnapshot snapshot;
  final String clockText;
  final bool isActive;
  final PetFxTrigger? petFxTrigger;
  final VoidCallback? onPetTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(34),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF323130), Color(0xFF171615), Color(0xFF0A0A0A)],
        ),
        boxShadow: DirectionATokens.softCardShadow,
      ),
      child: AspectRatio(
        aspectRatio: calibration.canvasWidth / calibration.canvasHeight,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: ColoredBox(
            color: Colors.black,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                final h = constraints.maxHeight;
                final cutoutW =
                    w * (calibration.cutoutWidth / calibration.canvasWidth);
                final safeLeft = (cutoutW + calibration.offsetX * 0.6)
                    .clamp(cutoutW * 0.85, w * 0.52);
                final availableRightW = math.max(80.0, w - safeLeft - 12);
                final petSize = math.min(h * 0.72, availableRightW * 0.56);
                return Stack(
                  children: [
                    // 左侧双摄哑光隐形示意
                    Positioned(
                      left: cutoutW * 0.17,
                      top: h * 0.12,
                      child: _MiniLens(size: h * 0.32),
                    ),
                    Positioned(
                      left: cutoutW * 0.17,
                      bottom: h * 0.12,
                      child: _MiniLens(size: h * 0.32),
                    ),
                    // 右侧安全区实时宠物与时钟
                    Positioned(
                      left: safeLeft,
                      top: calibration.offsetY * 0.6,
                      right: 12,
                      bottom: 8,
                      child: Row(
                        children: [
                          PetStageView(
                            expression: snapshot.expression,
                            stage: snapshot.pet.stage,
                            evolutionPath: snapshot.pet.evolutionPath,
                            ascensionTier: snapshot.pet.ascensionTier,
                            accessories: snapshot.pet.accessories,
                            fxTrigger: petFxTrigger,
                            isDarkCanvas: true,
                            isActive: isActive,
                            size: petSize,
                            onTap: () => onPetTap?.call(),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerRight,
                                  child: Text(
                                    clockText,
                                    maxLines: 1,
                                    softWrap: false,
                                    style: TextStyle(
                                      color: const Color(0xFFF5F3EF),
                                      fontSize: (h * 0.22).clamp(22.0, 56.0),
                                      fontWeight: FontWeight.w300,
                                      letterSpacing: -1.5,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  snapshot.pet.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFF8B857E),
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniLens extends StatelessWidget {
  const _MiniLens({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF0A0A0A),
        border: Border.all(color: const Color(0xFF1F1E1D), width: 1.5),
      ),
      child: Center(
        child: Container(
          width: size * 0.56,
          height: size * 0.56,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              center: Alignment(-0.3, -0.3),
              colors: [Color(0xFF232120), Color(0xFF080808)],
            ),
          ),
        ),
      ),
    );
  }
}

class _OffsetSlider extends StatelessWidget {
  const _OffsetSlider({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: DirectionATokens.mutedStone,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${value >= 0 ? '+' : ''}$value px',
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: DirectionATokens.graphiteInk,
              ),
            ),
          ],
        ),
        Slider(
          value: value.toDouble(),
          min: -16,
          max: 16,
          divisions: 32,
          activeColor: DirectionATokens.graphiteInk,
          inactiveColor: DirectionATokens.warmMist,
          onChanged: (v) => onChanged(v.round()),
        ),
      ],
    );
  }
}
