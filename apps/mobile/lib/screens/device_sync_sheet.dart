import 'package:flutter/material.dart';

import '../protocol/models.dart';
import '../theme/direction_a_theme.dart';
import '../widgets/frosted_surface.dart';
import '../widgets/pet_stage_view.dart';

// 设备联动与背屏校准抽屉（同时呈现 Android 小米背屏实时微缩校准、iOS 灵动岛与 Mac 协同状态）
class DeviceSyncSheet extends StatefulWidget {
  const DeviceSyncSheet({
    super.key,
    required this.snapshot,
    required this.iosLiveActivityEnabled,
    required this.onUpdateCalibration,
    required this.onToggleIosLiveActivity,
    required this.onToggleMacBridge,
  });

  final PocketPetSnapshot snapshot;
  final bool iosLiveActivityEnabled;
  final ValueChanged<RearScreenCalibration> onUpdateCalibration;
  final ValueChanged<bool> onToggleIosLiveActivity;
  final VoidCallback onToggleMacBridge;

  @override
  State<DeviceSyncSheet> createState() => _DeviceSyncSheetState();
}

class _DeviceSyncSheetState extends State<DeviceSyncSheet> {
  late RearScreenCalibration _cal;
  late bool _iosLiveActivity;
  late bool _macConnected;

  @override
  void initState() {
    super.initState();
    _cal = widget.snapshot.calibration;
    _iosLiveActivity = widget.iosLiveActivityEnabled;
    _macConnected = widget.snapshot.agentBridge.connected;
  }

  void _applyCalibration(RearScreenCalibration next) {
    setState(() => _cal = next);
    widget.onUpdateCalibration(next);
  }

  String _clockNow() {
    final now = DateTime.now();
    return '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.86;

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: const BoxDecoration(
        color: DirectionATokens.canvasPorcelain,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: DirectionATokens.subtleLine,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '设备联动与校准',
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                        fontSize: 21,
                      ),
                ),
                Text(
                  '${_cal.canvasWidth} × ${_cal.canvasHeight}',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: DirectionATokens.mutedStone,
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1:1 比例小米 17 Pro 妙享背屏实时微缩预览
                  Container(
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
                      aspectRatio: _cal.canvasWidth / _cal.canvasHeight,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(28),
                        child: ColoredBox(
                          color: Colors.black,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final w = constraints.maxWidth;
                              final h = constraints.maxHeight;
                              final cutoutW = w * (_cal.cutoutWidth / _cal.canvasWidth);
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
                                    left: cutoutW + _cal.offsetX * 0.6,
                                    top: _cal.offsetY * 0.6,
                                    right: 12,
                                    bottom: 8,
                                    child: Row(
                                      children: [
                                        PetStageView(
                                          expression: widget.snapshot.expression,
                                          stage: widget.snapshot.pet.stage,
                                          isDarkCanvas: true,
                                          size: h * 0.72,
                                          onTap: () {},
                                        ),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.end,
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Text(
                                                _clockNow(),
                                                style: TextStyle(
                                                  color: const Color(0xFFF5F3EF),
                                                  fontSize: h * 0.22,
                                                  fontWeight: FontWeight.w300,
                                                  letterSpacing: -1.5,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                widget.snapshot.pet.name,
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
                  ),

                  const SizedBox(height: 16),
                  FrostedSurface(
                    borderRadius: 22,
                    padding: const EdgeInsets.all(16),
                    opacity: 0.92,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '小米 17 Pro 妙享背屏校准',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.graphiteInk,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: _PresetChip(
                                label: '17 Pro (904×572)',
                                selected: _cal.preset == 'mi17pro',
                                onTap: () => _applyCalibration(
                                  RearScreenCalibration.mi17Pro,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _PresetChip(
                                label: '17 Pro Max (976×596)',
                                selected: _cal.preset == 'mi17promax',
                                onTap: () => _applyCalibration(
                                  const RearScreenCalibration(
                                    preset: 'mi17promax',
                                    canvasWidth: 976,
                                    canvasHeight: 596,
                                    cutoutWidth: 296,
                                    cornerRadius: 96,
                                    offsetX: 0,
                                    offsetY: 0,
                                    aodEnabled: true,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        _OffsetSlider(
                          label: '水平避让微调 (offsetX)',
                          value: _cal.offsetX,
                          onChanged: (v) => _applyCalibration(
                            RearScreenCalibration(
                              preset: _cal.preset,
                              canvasWidth: _cal.canvasWidth,
                              canvasHeight: _cal.canvasHeight,
                              cutoutWidth: _cal.cutoutWidth,
                              cornerRadius: _cal.cornerRadius,
                              offsetX: v,
                              offsetY: _cal.offsetY,
                              aodEnabled: _cal.aodEnabled,
                            ),
                          ),
                        ),
                        _OffsetSlider(
                          label: '垂直避让微调 (offsetY)',
                          value: _cal.offsetY,
                          onChanged: (v) => _applyCalibration(
                            RearScreenCalibration(
                              preset: _cal.preset,
                              canvasWidth: _cal.canvasWidth,
                              canvasHeight: _cal.canvasHeight,
                              cutoutWidth: _cal.cutoutWidth,
                              cornerRadius: _cal.cornerRadius,
                              offsetX: _cal.offsetX,
                              offsetY: v,
                              aodEnabled: _cal.aodEnabled,
                            ),
                          ),
                        ),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          activeTrackColor: DirectionATokens.graphiteInk,
                          title: const Text(
                            'AOD 息屏低亮线稿与 ±6px 防烧屏',
                            style: TextStyle(fontSize: 13.5),
                          ),
                          value: _cal.aodEnabled,
                          onChanged: (enabled) => _applyCalibration(
                            RearScreenCalibration(
                              preset: _cal.preset,
                              canvasWidth: _cal.canvasWidth,
                              canvasHeight: _cal.canvasHeight,
                              cutoutWidth: _cal.cutoutWidth,
                              cornerRadius: _cal.cornerRadius,
                              offsetX: _cal.offsetX,
                              offsetY: _cal.offsetY,
                              aodEnabled: enabled,
                            ),
                          ),
                        ),
                        const Divider(color: DirectionATokens.subtleLine, height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'M2 阶段接入：导出至 Download/PocketPet/rearscreen/',
                                      ),
                                    ),
                                  );
                                },
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: DirectionATokens.graphiteInk,
                                  side: const BorderSide(
                                    color: DirectionATokens.subtleLine,
                                  ),
                                  shape: const StadiumBorder(),
                                ),
                                child: const Text('导出 MAML 包', style: TextStyle(fontSize: 12.5)),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FilledButton(
                                onPressed: () {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'M2 阶段接入：Shizuku 无线调试免 Root 一键写入',
                                      ),
                                    ),
                                  );
                                },
                                style: FilledButton.styleFrom(
                                  backgroundColor: DirectionATokens.graphiteInk,
                                  shape: const StadiumBorder(),
                                ),
                                child: const Text('Shizuku 直写', style: TextStyle(fontSize: 12.5)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),
                  FrostedSurface(
                    borderRadius: 22,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    opacity: 0.92,
                    child: Column(
                      children: [
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          activeTrackColor: DirectionATokens.graphiteInk,
                          title: const Text(
                            'iOS 灵动岛与 WidgetKit 伴工同步',
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                          ),
                          subtitle: const Text(
                            '锁屏实时展示宠物伴工态与待拍板徽标',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          value: _iosLiveActivity,
                          onChanged: (v) {
                            setState(() => _iosLiveActivity = v);
                            widget.onToggleIosLiveActivity(v);
                          },
                        ),
                        const Divider(color: DirectionATokens.subtleLine, height: 8),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          activeTrackColor: DirectionATokens.warmAmber,
                          title: const Text(
                            'Mac 协同桥接（模拟伴工连线）',
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                          ),
                          subtitle: Text(
                            _macConnected
                                ? '已连线 · Codex 伴工中（桌边优先 Mac 麦）'
                                : '未连接 · 当前离线独立养宠模式',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          value: _macConnected,
                          onChanged: (_) {
                            setState(() => _macConnected = !_macConnected);
                            widget.onToggleMacBridge();
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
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

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? DirectionATokens.graphiteInk : DirectionATokens.warmMist,
          borderRadius: BorderRadius.circular(14),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : DirectionATokens.charcoalSub,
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
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: DirectionATokens.mutedStone,
              ),
            ),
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
