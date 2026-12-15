import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../protocol/models.dart';
import '../../services/haptic_director.dart';
import '../../services/native_bridge.dart';
import '../../services/sound_director.dart';
import '../../services/sound_models.dart';
import '../../theme/direction_a_theme.dart';
import '../../widgets/pet_stage_view.dart';
import 'settings_widgets.dart';

/// 将毫秒时间戳格式化为可读的更新日期标签（按本地自然日区分今天/昨天/同年/跨年）
String formatRearSlotTimestamp(int lastModifiedMs, {DateTime? now}) {
  if (lastModifiedMs <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(lastModifiedMs);
  final ref = now ?? DateTime.now();
  final todayUtc = DateTime.utc(ref.year, ref.month, ref.day);
  final targetUtc = DateTime.utc(dt.year, dt.month, dt.day);
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  final diffDays = todayUtc.difference(targetUtc).inDays;
  if (diffDays == 0) return '今天 $hh:$mm';
  if (diffDays == 1) return '昨天 $hh:$mm';
  if (dt.year == ref.year) return '${dt.month}月${dt.day}日 $hh:$mm';
  return '${dt.year}/${dt.month}/${dt.day}';
}

// 二级设置页：小米妙享背屏（1:1 预览、机型校准、位置微调与一步应用流程）
class RearScreenSettingsPage extends StatefulWidget {
  const RearScreenSettingsPage({
    super.key,
    required this.dataListenable,
  });

  final ValueListenable<SettingsViewData> dataListenable;

  @override
  State<RearScreenSettingsPage> createState() => _RearScreenSettingsPageState();
}

class _RearScreenSettingsPageState extends State<RearScreenSettingsPage>
    with WidgetsBindingObserver {
  bool _offsetExpanded = false;
  bool _busy = false;
  bool _loadingStatus = false;
  int _statusLoadSeq = 0;
  bool _justAppliedViaShizuku = false;
  RearScreenDeployStatus _status = RearScreenDeployStatus.fallbackManual;
  String? _selectedSlotId;
  RearScreenExportResult? _lastExport;
  ({bool ok, String message})? _restoreFeedback;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadDeployStatus());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // 从 Shizuku 或小米妙享背屏设置返回后自动静默刷新就绪态与槽位列表
      unawaited(_loadDeployStatus(silent: true));
    }
  }

  String _clockNow() {
    final now = DateTime.now();
    return '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }

  String _compactDateNow() {
    final now = DateTime.now();
    return '${now.month}月${now.day}日';
  }

  Future<RearScreenDeployStatus> _fetchStatus(SettingsViewData data) {
    final loader = data.onLoadRearScreenStatus ??
        NativeBridge.instance.getRearScreenDeployStatus;
    return loader();
  }

  Future<void> _loadDeployStatus({bool silent = false, bool force = false}) async {
    if (_loadingStatus && !force) return;
    final seq = ++_statusLoadSeq;
    if (!silent && mounted) {
      setState(() => _loadingStatus = true);
    } else {
      _loadingStatus = true;
    }
    try {
      final status = await _fetchStatus(widget.dataListenable.value);
      if (!mounted || seq != _statusLoadSeq) return;
      setState(() {
        _loadingStatus = false;
        _status = status;
        _selectedSlotId = _resolveSlotId(status, _selectedSlotId);
      });
    } catch (_) {
      if (!mounted || seq != _statusLoadSeq) return;
      setState(() => _loadingStatus = false);
    }
  }

  String? _resolveSlotId(RearScreenDeployStatus status, String? currentId) {
    if (status.slots.isEmpty) return null;
    if (currentId != null &&
        status.slots.any((slot) => slot.slotId == currentId)) {
      return currentId;
    }
    if (status.defaultSlotId != null &&
        status.slots.any((slot) => slot.slotId == status.defaultSlotId)) {
      return status.defaultSlotId;
    }
    return status.slots.first.slotId;
  }

  RearScreenSlotInfo? get _selectedSlot {
    final id = _selectedSlotId;
    if (id != null) {
      for (final slot in _status.slots) {
        if (slot.slotId == id) return slot;
      }
    }
    return _status.slots.isEmpty ? null : _status.slots.first;
  }

  Future<void> _triggerExport(
    SettingsViewData data, {
    required bool preferShizuku,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _restoreFeedback = null;
    });
    final res = await data.onExportRearScreen(
      data.snapshot.calibration,
      preferShizuku: preferShizuku,
      slotId: preferShizuku ? _selectedSlot?.slotId : null,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _lastExport = res;
      _justAppliedViaShizuku = preferShizuku && res.success;
    });
    HapticDirector.instance.play(
      res.success ? PetHapticPattern.careClean : PetHapticPattern.decisionDeny,
    );
    SoundDirector.instance.play(
      res.success ? PetSoundCue.careClean : PetSoundCue.decisionDeny,
    );
    if (preferShizuku && res.success) {
      unawaited(_loadDeployStatus(silent: true));
    }
  }

  Future<void> _requestShizukuPermission(SettingsViewData data) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _restoreFeedback = null;
    });
    try {
      final requester = data.onRequestShizukuPermission ??
          NativeBridge.instance.requestShizukuPermission;
      final nextStatus = await requester();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = nextStatus;
        _selectedSlotId = _resolveSlotId(nextStatus, _selectedSlotId);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
    }
  }

  Future<void> _openShizukuApp(SettingsViewData data) async {
    final opener =
        data.onOpenShizukuApp ?? NativeBridge.instance.openShizukuApp;
    final ok = await opener();
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('未检测到 Shizuku 应用，请先安装或使用手动导出安装包'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _openRearScreenSettings(
    SettingsViewData data, {
    bool preferAiWallpaperList = false,
  }) async {
    final opener = data.onOpenRearScreenSettings ??
        ({bool preferAiWallpaperList = false}) =>
            NativeBridge.instance.openRearScreenSettings(
              preferAiWallpaperList: preferAiWallpaperList,
            );
    final ok = await opener(preferAiWallpaperList: preferAiWallpaperList);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('请在小米 17 Pro 真机使用直达妙享背屏设置'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  /// 还原指定背屏槽位并强制刷新槽位列表（供主卡片与底部抽屉复用）
  Future<({
    bool ok,
    String message,
    List<RearScreenSlotInfo> slots,
    String? selectedSlotId,
  })> _restoreSlotById(SettingsViewData data, String slotId) async {
    if (_busy) {
      return (
        ok: false,
        message: '操作进行中，请稍候',
        slots: _status.slots,
        selectedSlotId: _selectedSlotId,
      );
    }
    if (mounted) {
      setState(() {
        _busy = true;
        _lastExport = null;
        _restoreFeedback = null;
      });
    } else {
      _busy = true;
    }
    try {
      final restorer = data.onRestoreRearScreenSlot ??
          NativeBridge.instance.restoreRearScreenSlot;
      final res = await restorer(slotId);
      HapticDirector.instance.play(
        res.ok ? PetHapticPattern.careClean : PetHapticPattern.decisionDeny,
      );
      if (mounted) {
        setState(() {
          _lastExport = null;
          _justAppliedViaShizuku = false;
          _restoreFeedback = (ok: res.ok, message: res.message);
        });
      }
      if (res.ok) {
        await _loadDeployStatus(silent: true, force: true);
      }
      return (
        ok: res.ok,
        message: res.message,
        slots: _status.slots,
        selectedSlotId: _selectedSlotId,
      );
    } catch (_) {
      HapticDirector.instance.play(PetHapticPattern.decisionDeny);
      const fallbackMsg = '还原原壁纸失败，请重试。';
      if (mounted) {
        setState(() {
          _justAppliedViaShizuku = false;
          _restoreFeedback = (ok: false, message: fallbackMsg);
        });
      }
      return (
        ok: false,
        message: fallbackMsg,
        slots: _status.slots,
        selectedSlotId: _selectedSlotId,
      );
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      } else {
        _busy = false;
      }
    }
  }

  Future<void> _restoreBackup(SettingsViewData data) async {
    final slot = _selectedSlot;
    if (_busy || slot == null || !slot.canRestore) return;
    await _restoreSlotById(data, slot.slotId);
  }

  Future<void> _copyTargetPath() async {
    await Clipboard.setData(ClipboardData(text: _status.targetDirPath));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已复制目标目录路径'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  ({String text, String? countText, Color dotColor}) _statusLine() {
    switch (_status.shizukuState) {
      case 'ready':
        if (_status.slots.isEmpty) {
          return (
            text: 'Shizuku 已就绪 · 需先生成系统壁纸',
            countText: null,
            dotColor: DirectionATokens.warmAmber,
          );
        }
        return (
          text: 'Shizuku 已就绪',
          countText: '共 ${_status.slots.length} 个',
          dotColor: DirectionATokens.warmAmber,
        );
      case 'unauthorized':
        return (
          text: 'Shizuku 运行中 · 待授权',
          countText: null,
          dotColor: DirectionATokens.warmAmber,
        );
      case 'not_running':
        return (
          text: 'Shizuku 已安装 · 未启动',
          countText: null,
          dotColor: DirectionATokens.mutedStone,
        );
      default:
        return (
          text: '手动导出模式',
          countText: null,
          dotColor: DirectionATokens.mutedStone,
        );
    }
  }

  String _slotSummaryLabel(RearScreenSlotInfo slot) {
    if (slot.needsRepair) return '需修复 · #${slot.shortLabel}';
    if (slot.hasPocketPet) return '已写入 · #${slot.shortLabel}';
    return '未写入 · #${slot.shortLabel}';
  }

  Future<void> _openSlotPickerSheet(SettingsViewData data) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Align(
        alignment: Alignment.bottomCenter,
        child: _SlotPickerSheet(
          initialSlots: _status.slots,
          initialSelectedSlotId: _selectedSlotId,
          onSelectSlot: (slotId) {
            if (mounted) {
              setState(() {
                _selectedSlotId = slotId;
                _justAppliedViaShizuku = false;
                _restoreFeedback = null;
              });
            }
            Navigator.of(sheetContext).pop();
          },
          onRestoreSlot: (slotId) => _restoreSlotById(data, slotId),
        ),
      ),
    );
  }

  Widget _buildPrimaryActionButton(SettingsViewData data) {
    final slot = _selectedSlot;
    late final String label;
    late final VoidCallback? onPressed;
    final bool useWarmAmber = _justAppliedViaShizuku;
    bool bindManualExportKey = false;

    if (_justAppliedViaShizuku) {
      label = '前往妙享背屏点应用';
      onPressed = _busy
          ? null
          : () => _openRearScreenSettings(data, preferAiWallpaperList: false);
    } else {
      switch (_status.shizukuState) {
        case 'ready':
          if (slot != null) {
            label = _busy
                ? '写入中…'
                : (slot.needsRepair ? '修复并写入背屏' : '一键写入背屏');
            onPressed = _busy
                ? null
                : () => _triggerExport(data, preferShizuku: true);
          } else {
            label = '前往生成 AI 壁纸';
            onPressed = _busy
                ? null
                : () => _openRearScreenSettings(
                      data,
                      preferAiWallpaperList: true,
                    );
          }
          break;
        case 'unauthorized':
          label = _busy ? '授权中…' : '授权 Shizuku';
          onPressed = _busy ? null : () => _requestShizukuPermission(data);
          break;
        case 'not_running':
          label = '打开 Shizuku 启动';
          onPressed = _busy ? null : () => _openShizukuApp(data);
          break;
        default:
          label = _busy ? '打包中…' : '导出背屏安装包';
          onPressed =
              _busy ? null : () => _triggerExport(data, preferShizuku: false);
          bindManualExportKey = true;
          break;
      }
    }

    final button = FilledButton(
      key: const ValueKey('rear_primary_action_button'),
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: useWarmAmber
            ? DirectionATokens.warmAmber
            : DirectionATokens.graphiteInk,
        foregroundColor: Colors.white,
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        minimumSize: const Size(double.infinity, 44),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
        ),
      ),
    );

    if (bindManualExportKey) {
      return KeyedSubtree(
        key: const ValueKey('rear_export_bundle_button'),
        child: button,
      );
    }
    return button;
  }

  Widget _buildSecondaryActionRow(SettingsViewData data) {
    final slot = _selectedSlot;
    final isShizukuMode = _status.shizukuState != 'not_installed';
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 2,
      children: [
        if (isShizukuMode)
          TextButton(
            key: const ValueKey('rear_export_bundle_button'),
            onPressed:
                _busy ? null : () => _triggerExport(data, preferShizuku: false),
            style: TextButton.styleFrom(
              foregroundColor: DirectionATokens.charcoalSub,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('手动导出', style: TextStyle(fontSize: 12)),
          ),
        TextButton(
          key: const ValueKey('rear_open_settings_button'),
          onPressed: _busy ? null : () => _openRearScreenSettings(data),
          style: TextButton.styleFrom(
            foregroundColor: DirectionATokens.charcoalSub,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            minimumSize: const Size(0, 34),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('系统背屏设置', style: TextStyle(fontSize: 12)),
        ),
        if (isShizukuMode && slot != null && slot.canRestore)
          TextButton(
            key: const ValueKey('rear_restore_backup_button'),
            onPressed: _busy ? null : () => _restoreBackup(data),
            style: TextButton.styleFrom(
              foregroundColor: DirectionATokens.mutedStone,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('还原原壁纸', style: TextStyle(fontSize: 12)),
          ),
        if (!isShizukuMode)
          TextButton(
            key: const ValueKey('rear_recheck_shizuku_button'),
            onPressed: _busy ? null : () => _loadDeployStatus(),
            style: TextButton.styleFrom(
              foregroundColor: DirectionATokens.mutedStone,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('重新检测 Shizuku', style: TextStyle(fontSize: 12)),
          ),
      ],
    );
  }

  Widget _buildFeedbackBanner(SettingsViewData data) {
    if (_restoreFeedback != null) {
      final feedback = _restoreFeedback!;
      return Container(
        key: const ValueKey('rear_feedback_box'),
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: feedback.ok
              ? DirectionATokens.warmAmberSoft
              : DirectionATokens.dangerSoft,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          feedback.message,
          style: TextStyle(
            fontSize: 12,
            color: feedback.ok
                ? DirectionATokens.graphiteInk
                : DirectionATokens.dangerCrimson,
            height: 1.45,
          ),
        ),
      );
    }

    final export = _lastExport;
    if (export == null) return const SizedBox.shrink();

    final isShizukuSuccess =
        export.success && export.channel.startsWith('shizuku');
    final isManualSuccess = export.success && !isShizukuSuccess;

    return Container(
      key: const ValueKey('rear_feedback_box'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: export.success
            ? DirectionATokens.warmAmberSoft
            : DirectionATokens.dangerSoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            export.message,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: export.success
                  ? DirectionATokens.graphiteInk
                  : DirectionATokens.dangerCrimson,
              height: 1.45,
            ),
          ),
          if (isShizukuSuccess) ...[
            const SizedBox(height: 4),
            const Text(
              '在系统页点选对应 AI 壁纸并点应用；若当前已启用该壁纸提示应用失败，先切其他壁纸再切回即可。',
              style: TextStyle(
                fontSize: 11.5,
                color: DirectionATokens.charcoalSub,
                height: 1.45,
              ),
            ),
          ],
          if (isManualSuccess) ...[
            const SizedBox(height: 6),
            const Text(
              '1. 在系统「妙享背屏 -> AI 动态壁纸」生成 1 张壁纸\n'
              '2. 将 Download/PocketPet/rearscreen/rearscreen.zip 重命名为 rearscreen 覆盖至槽位目录\n'
              '3. 返回妙享背屏选中应用（若原壁纸使用中提示失败，先切其他壁纸再切回）',
              style: TextStyle(
                fontSize: 11.5,
                color: DirectionATokens.charcoalSub,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton(
                  key: const ValueKey('rear_copy_target_path_button'),
                  onPressed: _copyTargetPath,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: DirectionATokens.graphiteInk,
                    side: const BorderSide(color: DirectionATokens.subtleLine),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('复制目标路径', style: TextStyle(fontSize: 11.5)),
                ),
                OutlinedButton(
                  onPressed: () => _openRearScreenSettings(data),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: DirectionATokens.charcoalSub,
                    side: const BorderSide(color: DirectionATokens.subtleLine),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('前往妙享背屏', style: TextStyle(fontSize: 11.5)),
                ),
              ],
            ),
          ],
        ],
      ),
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
        final statusLine = _statusLine();
        final activeSlot = _selectedSlot;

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
                dateText: _compactDateNow(),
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
                        const Expanded(
                          child: Text(
                            '背屏样式',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: DirectionATokens.graphiteInk,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          '切换后实时同步',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _RearStyleModeGrid(
                      selected: cal.styleMode,
                      onSelect: (mode) {
                        HapticDirector.instance.play(PetHapticPattern.petTap);
                        data.onUpdateCalibration(cal.copyWith(styleMode: mode));
                      },
                    ),
                    const SettingsDivider(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: SettingsPresetChip(
                            label: '17 Pro',
                            selected: cal.preset == 'mi17pro',
                            onTap: () {
                              if (_justAppliedViaShizuku) {
                                setState(() => _justAppliedViaShizuku = false);
                              }
                              data.onUpdateCalibration(
                                RearScreenCalibration.mi17Pro.copyWith(
                                  aodEnabled: cal.aodEnabled,
                                  showTaskDetails: cal.showTaskDetails,
                                  styleMode: cal.styleMode,
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SettingsPresetChip(
                            label: '17 Pro Max',
                            selected: cal.preset == 'mi17promax',
                            onTap: () {
                              if (_justAppliedViaShizuku) {
                                setState(() => _justAppliedViaShizuku = false);
                              }
                              data.onUpdateCalibration(
                                RearScreenCalibration.mi17ProMax.copyWith(
                                  aodEnabled: cal.aodEnabled,
                                  showTaskDetails: cal.showTaskDetails,
                                  styleMode: cal.styleMode,
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SettingsSwitchRow(
                      title: '解锁后显示任务和字幕',
                      subtitle: '关闭时仅显示待办数量，审批回主屏处理',
                      value: cal.showTaskDetails,
                      onChanged: (enabled) => data.onUpdateCalibration(
                        cal.copyWith(showTaskDetails: enabled),
                      ),
                    ),
                    SettingsSwitchRow(
                      title: '息屏显示（AOD）',
                      subtitle: '纯黑极简线稿，亮灭屏自动防烧屏位移',
                      value: cal.aodEnabled,
                      onChanged: (enabled) {
                        if (_justAppliedViaShizuku) {
                          setState(() => _justAppliedViaShizuku = false);
                        }
                        data.onUpdateCalibration(
                          cal.copyWith(aodEnabled: enabled),
                        );
                      },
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
                        onChanged: (v) {
                          if (_justAppliedViaShizuku) {
                            setState(() => _justAppliedViaShizuku = false);
                          }
                          data.onUpdateCalibration(cal.copyWith(offsetX: v));
                        },
                      ),
                      _OffsetSlider(
                        label: '上下微调',
                        value: cal.offsetY,
                        onChanged: (v) {
                          if (_justAppliedViaShizuku) {
                            setState(() => _justAppliedViaShizuku = false);
                          }
                          data.onUpdateCalibration(cal.copyWith(offsetY: v));
                        },
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 18),
              const SettingsGroupHeader('应用到背屏'),
              const SizedBox(height: 8),
              SettingsCard(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: statusLine.dotColor,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            statusLine.text,
                            key: const ValueKey('rear_status_line_text'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: DirectionATokens.graphiteInk,
                            ),
                          ),
                        ),
                        if (statusLine.countText != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            statusLine.countText!,
                            key: const ValueKey('rear_slot_count_badge'),
                            maxLines: 1,
                            style: const TextStyle(
                              fontSize: 12,
                              color: DirectionATokens.mutedStone,
                            ),
                          ),
                        ],
                        IconButton(
                          key: const ValueKey('rear_status_refresh_button'),
                          onPressed:
                              _loadingStatus ? null : () => _loadDeployStatus(),
                          tooltip: '刷新状态',
                          icon: Icon(
                            Icons.refresh_rounded,
                            size: 17,
                            color: _loadingStatus
                                ? DirectionATokens.subtleLine
                                : DirectionATokens.mutedStone,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 28,
                            height: 28,
                          ),
                        ),
                      ],
                    ),
                    if (_status.slots.length > 1 && activeSlot != null) ...[
                      const SettingsDivider(height: 16),
                      InkWell(
                        key: const ValueKey('rear_slot_selector'),
                        borderRadius: BorderRadius.circular(12),
                        onTap:
                            _busy ? null : () => _openSlotPickerSheet(data),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              const Text(
                                '写入位置',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: DirectionATokens.graphiteInk,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  _slotSummaryLabel(activeSlot),
                                  textAlign: TextAlign.end,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: activeSlot.needsRepair
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: activeSlot.needsRepair
                                        ? DirectionATokens.dangerCrimson
                                        : (activeSlot.hasPocketPet
                                            ? DirectionATokens.charcoalSub
                                            : DirectionATokens.mutedStone),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              const Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                                color: DirectionATokens.mutedStone,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    _buildPrimaryActionButton(data),
                    const SizedBox(height: 4),
                    _buildSecondaryActionRow(data),
                    if (_lastExport != null || _restoreFeedback != null) ...[
                      const SizedBox(height: 10),
                      _buildFeedbackBanner(data),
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

/// 背屏壁纸槽位选择与旧槽位原地还原底部抽屉
class _SlotPickerSheet extends StatefulWidget {
  const _SlotPickerSheet({
    required this.initialSlots,
    required this.initialSelectedSlotId,
    required this.onSelectSlot,
    required this.onRestoreSlot,
  });

  final List<RearScreenSlotInfo> initialSlots;
  final String? initialSelectedSlotId;
  final ValueChanged<String> onSelectSlot;
  final Future<({
    bool ok,
    String message,
    List<RearScreenSlotInfo> slots,
    String? selectedSlotId,
  })> Function(String slotId) onRestoreSlot;

  @override
  State<_SlotPickerSheet> createState() => _SlotPickerSheetState();
}

class _SlotPickerSheetState extends State<_SlotPickerSheet> {
  late List<RearScreenSlotInfo> _slots;
  String? _selectedSlotId;
  String? _restoringSlotId;
  ({bool ok, String message})? _feedback;
  late bool _otherExpanded;

  @override
  void initState() {
    super.initState();
    _slots = widget.initialSlots;
    _selectedSlotId = _resolveSelected(_slots, widget.initialSelectedSlotId);
    final patchedCount = _slots.where((s) => s.hasPocketPet).length;
    final otherSlots = _slots.where((s) => !s.hasPocketPet);
    _otherExpanded = patchedCount == 0 ||
        otherSlots.length <= 3 ||
        otherSlots.any((s) => s.slotId == _selectedSlotId);
  }

  String? _resolveSelected(
    List<RearScreenSlotInfo> slots,
    String? preferredId,
  ) {
    if (slots.isEmpty) return null;
    if (preferredId != null && slots.any((s) => s.slotId == preferredId)) {
      return preferredId;
    }
    for (final slot in slots) {
      if (slot.hasPocketPet) return slot.slotId;
    }
    return slots.first.slotId;
  }

  Future<void> _handleRestore(String slotId) async {
    if (_restoringSlotId != null) return;
    setState(() {
      _restoringSlotId = slotId;
      _feedback = null;
    });
    try {
      final res = await widget.onRestoreSlot(slotId);
      if (!mounted) return;
      final nextSlots = res.slots.isNotEmpty ? res.slots : _slots;
      final nextSelected = _resolveSelected(
        nextSlots,
        res.selectedSlotId ?? _selectedSlotId,
      );
      final hasAnyPatched = nextSlots.any((s) => s.hasPocketPet);
      setState(() {
        _slots = nextSlots;
        _selectedSlotId = nextSelected;
        _feedback = (ok: res.ok, message: res.message);
        if (!hasAnyPatched) {
          _otherExpanded = true;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _feedback = (ok: false, message: '还原原壁纸失败，请重试。');
      });
    } finally {
      if (mounted) {
        setState(() => _restoringSlotId = null);
      }
    }
  }

  Widget _buildSlotGroupCard(List<RearScreenSlotInfo> slots) {
    return SettingsCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Column(
        children: [
          for (var i = 0; i < slots.length; i++) ...[
            if (i > 0) const SettingsDivider(height: 1),
            _SlotPickerRow(
              slot: slots[i],
              selected: _selectedSlotId == slots[i].slotId,
              isRestoring: _restoringSlotId == slots[i].slotId,
              isAnyRestoring: _restoringSlotId != null,
              onTap: () => widget.onSelectSlot(slots[i].slotId),
              onRestore: () => _handleRestore(slots[i].slotId),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final patchedSlots =
        _slots.where((s) => s.hasPocketPet).toList(growable: false);
    final otherSlots =
        _slots.where((s) => !s.hasPocketPet).toList(growable: false);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.75;

    return Container(
      key: const ValueKey('rear_slot_picker_sheet'),
      constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
      decoration: const BoxDecoration(
        color: DirectionATokens.canvasPorcelain,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: DirectionATokens.subtleLine,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '选择写入位置',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: DirectionATokens.graphiteInk,
                            letterSpacing: -0.2,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          '将覆盖所选系统 AI 壁纸，首次写入前自动备份原壁纸',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: DirectionATokens.mutedStone,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('rear_slot_picker_close_button'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: DirectionATokens.mutedStone,
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_feedback != null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: _feedback!.ok
                              ? DirectionATokens.warmAmberSoft
                              : DirectionATokens.dangerSoft,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          _feedback!.message,
                          style: TextStyle(
                            fontSize: 12,
                            color: _feedback!.ok
                                ? DirectionATokens.graphiteInk
                                : DirectionATokens.dangerCrimson,
                            height: 1.4,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (patchedSlots.isNotEmpty) ...[
                      SettingsGroupHeader(
                        '已写入 Pocket Pet（${patchedSlots.length}）',
                      ),
                      const SizedBox(height: 8),
                      _buildSlotGroupCard(patchedSlots),
                    ],
                    if (otherSlots.isNotEmpty) ...[
                      if (patchedSlots.isNotEmpty) const SizedBox(height: 14),
                      InkWell(
                        key: const ValueKey('rear_other_slots_toggle'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: () =>
                            setState(() => _otherExpanded = !_otherExpanded),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: SettingsGroupHeader(
                                  '其他系统 AI 壁纸（${otherSlots.length}）',
                                ),
                              ),
                              Icon(
                                _otherExpanded
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: 18,
                                color: DirectionATokens.mutedStone,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_otherExpanded) ...[
                        const SizedBox(height: 6),
                        _buildSlotGroupCard(otherSlots),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SlotPickerRow extends StatelessWidget {
  const _SlotPickerRow({
    required this.slot,
    required this.selected,
    required this.isRestoring,
    required this.isAnyRestoring,
    required this.onTap,
    required this.onRestore,
  });

  final RearScreenSlotInfo slot;
  final bool selected;
  final bool isRestoring;
  final bool isAnyRestoring;
  final VoidCallback onTap;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final timeText = formatRearSlotTimestamp(slot.lastModifiedMs);
    final details = <String>[
      if (timeText.isNotEmpty) timeText,
      if (slot.canRestore) '可还原',
    ];
    final subtitle = details.isNotEmpty
        ? details.join(' · ')
        : (slot.hasPocketPet ? '已写入' : '系统 AI 壁纸');

    return InkWell(
      key: ValueKey('rear_slot_item_${slot.slotId}'),
      borderRadius: BorderRadius.circular(12),
      onTap: isAnyRestoring ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
        child: Row(
          children: [
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected
                    ? DirectionATokens.graphiteInk
                    : Colors.transparent,
                border: selected
                    ? null
                    : Border.all(
                        color: DirectionATokens.subtleLine,
                        width: 1.5,
                      ),
              ),
              child: selected
                  ? const Icon(
                      Icons.check_rounded,
                      size: 13,
                      color: Colors.white,
                    )
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '#${slot.shortLabel}',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: DirectionATokens.graphiteInk,
                        ),
                      ),
                      if (slot.needsRepair)
                        const _SlotBadge(
                          label: '需修复',
                          bgColor: DirectionATokens.dangerSoft,
                          textColor: DirectionATokens.dangerCrimson,
                        )
                      else if (selected)
                        const _SlotBadge(
                          label: '当前目标',
                          bgColor: DirectionATokens.warmAmberSoft,
                          textColor: DirectionATokens.warmAmber,
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: DirectionATokens.mutedStone,
                    ),
                  ),
                ],
              ),
            ),
            if (slot.canRestore) ...[
              const SizedBox(width: 8),
              TextButton(
                key: ValueKey('rear_slot_restore_${slot.slotId}'),
                onPressed: isAnyRestoring ? null : onRestore,
                style: TextButton.styleFrom(
                  foregroundColor: DirectionATokens.charcoalSub,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  isRestoring ? '还原中…' : '还原',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SlotBadge extends StatelessWidget {
  const _SlotBadge({
    required this.label,
    required this.bgColor,
    required this.textColor,
  });

  final String label;
  final Color bgColor;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: textColor,
        ),
      ),
    );
  }
}

class _RearStyleModeGrid extends StatelessWidget {
  const _RearStyleModeGrid({
    required this.selected,
    required this.onSelect,
  });

  final RearScreenStyleMode selected;
  final ValueChanged<RearScreenStyleMode> onSelect;

  @override
  Widget build(BuildContext context) {
    const modes = RearScreenStyleMode.values;
    return Column(
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _StyleModeTile(
                  mode: modes[0],
                  selected: selected == modes[0],
                  onTap: () => onSelect(modes[0]),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _StyleModeTile(
                  mode: modes[1],
                  selected: selected == modes[1],
                  onTap: () => onSelect(modes[1]),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _StyleModeTile(
                  mode: modes[2],
                  selected: selected == modes[2],
                  onTap: () => onSelect(modes[2]),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _StyleModeTile(
                  mode: modes[3],
                  selected: selected == modes[3],
                  onTap: () => onSelect(modes[3]),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StyleModeTile extends StatelessWidget {
  const _StyleModeTile({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  final RearScreenStyleMode mode;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? DirectionATokens.graphiteInk
          : DirectionATokens.warmMist.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: ValueKey('rear_style_mode_${mode.wireValue}'),
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? DirectionATokens.graphiteInk
                  : DirectionATokens.subtleLine,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      mode.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: selected
                            ? Colors.white
                            : DirectionATokens.graphiteInk,
                      ),
                    ),
                  ),
                  if (selected)
                    Container(
                      width: 6,
                      height: 6,
                      margin: const EdgeInsets.only(left: 6),
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: DirectionATokens.warmAmber,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                mode.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: selected
                      ? Colors.white.withValues(alpha: 0.72)
                      : DirectionATokens.mutedStone,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RearScreenMiniPreview extends StatelessWidget {
  const _RearScreenMiniPreview({
    required this.calibration,
    required this.snapshot,
    required this.clockText,
    required this.dateText,
    required this.isActive,
    this.petFxTrigger,
    this.onPetTap,
  });

  final RearScreenCalibration calibration;
  final PocketPetSnapshot snapshot;
  final String clockText;
  final String dateText;
  final bool isActive;
  final PetFxTrigger? petFxTrigger;
  final VoidCallback? onPetTap;

  ({String text, Color dotColor}) _companionStatus() {
    if (snapshot.pendingDecisions.isNotEmpty) {
      final high = snapshot.pendingDecisions.any(
        (d) =>
            d.riskLevel == DecisionRiskLevel.high ||
            d.riskLevel == DecisionRiskLevel.critical,
      );
      return (
        text: '有 ${snapshot.pendingDecisions.length} 项待确认',
        dotColor:
            high ? DirectionATokens.dangerCrimson : DirectionATokens.warmAmber,
      );
    }
    if (snapshot.stats.isSick) {
      return (
        text: '有点虚弱 · 需照料',
        dotColor: DirectionATokens.dangerCrimson,
      );
    }
    if (snapshot.agentBridge.connected && snapshot.agentBridge.activeCount > 0) {
      return (
        text: snapshot.agentBridge.currentTaskSummary ?? '安静伴工中',
        dotColor: DirectionATokens.warmAmber,
      );
    }
    if (snapshot.activity.type != PetActivityType.idle) {
      return (
        text: snapshot.activity.label ?? '日程进行中',
        dotColor: DirectionATokens.warmAmber,
      );
    }
    return (
      text: '静静陪着你',
      dotColor: const Color(0xFF6B6660),
    );
  }

  Widget _buildPet(double size) {
    return PetStageView(
      expression: snapshot.expression,
      stage: snapshot.pet.stage,
      evolutionPath: snapshot.pet.evolutionPath,
      ascensionTier: snapshot.pet.ascensionTier,
      accessories: snapshot.pet.accessories,
      fxTrigger: petFxTrigger,
      isDarkCanvas: true,
      isActive: isActive,
      size: size,
      onTap: () => onPetTap?.call(),
    );
  }

  Widget _buildSafeZoneContent(double h, double availableRightW) {
    switch (calibration.styleMode) {
      case RearScreenStyleMode.zen:
        final petSize = math.min(h * 0.78, availableRightW * 0.58);
        return Stack(
          children: [
            Center(
              child: Transform.translate(
                offset: Offset(-availableRightW * 0.04, 0),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: petSize * 1.15,
                      height: petSize * 1.15,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            DirectionATokens.warmAmber.withValues(alpha: 0.16),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                    _buildPet(petSize),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 6,
              right: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    clockText,
                    style: TextStyle(
                      color: const Color(0xFFF5F3EF),
                      fontSize: (h * 0.13).clamp(15.0, 26.0),
                      fontWeight: FontWeight.w300,
                      letterSpacing: -0.8,
                      height: 1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 4,
                        height: 4,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: DirectionATokens.warmAmber,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        dateText,
                        style: const TextStyle(
                          color: Color(0xFF7E7871),
                          fontSize: 9.5,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );

      case RearScreenStyleMode.companion:
        final petSize = math.min(h * 0.64, availableRightW * 0.43);
        final status = _companionStatus();
        final stats = snapshot.stats;
        final statValues = [
          (value: stats.hunger, warn: stats.hunger <= 45),
          (value: stats.hygiene, warn: stats.hygiene <= 45),
          (value: stats.mood, warn: stats.mood <= 35),
          (value: stats.health, warn: stats.isSick || stats.health <= 45),
        ];
        return Row(
          children: [
            _buildPet(petSize),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            clockText,
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              color: const Color(0xFFF5F3EF),
                              fontSize: (h * 0.17).clamp(18.0, 38.0),
                              fontWeight: FontWeight.w300,
                              letterSpacing: -1.1,
                              height: 1,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        dateText,
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(
                          color: Color(0xFF8B857E),
                          fontSize: 9.5,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x12FFFFFF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0x18FFFFFF)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: status.dotColor,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            status.text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFFDCD6CE),
                              fontSize: 9.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x0DFFFFFF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0x14FFFFFF)),
                    ),
                    child: Row(
                      children: [
                        for (var i = 0; i < statValues.length; i++) ...[
                          if (i > 0) const SizedBox(width: 4),
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: LinearProgressIndicator(
                                value: (statValues[i].value / 100).clamp(0.0, 1.0),
                                minHeight: 3,
                                backgroundColor: const Color(0x1FFFFFFF),
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  statValues[i].warn
                                      ? DirectionATokens.warmAmber
                                      : const Color(0x99DCD6CE),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );

      case RearScreenStyleMode.flip:
        final petSize = math.min(h * 0.62, availableRightW * 0.41);
        final parts = clockText.split(':');
        final hh = parts.isNotEmpty ? parts.first.padLeft(2, '0') : '00';
        final mm = parts.length > 1 ? parts[1].padLeft(2, '0') : '00';
        return Row(
          children: [
            _buildPet(petSize),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _MiniFlipCard(digits: hh),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 4),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _FlipColonDot(),
                              SizedBox(height: 5),
                              _FlipColonDot(),
                            ],
                          ),
                        ),
                        _MiniFlipCard(digits: mm),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$dateText · ${snapshot.pet.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF8B857E),
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );

      case RearScreenStyleMode.editorial:
        final petSize = math.min(h * 0.72, availableRightW * 0.54);
        return Row(
          children: [
            _buildPet(petSize),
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
                        height: 0.96,
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '$dateText · ${snapshot.pet.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF8B857E),
                      fontSize: 10.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
    }
  }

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
                    // 右侧安全区实时宠物与时钟（按 styleMode 实时切换构图）
                    Positioned(
                      left: safeLeft,
                      top: calibration.offsetY * 0.6,
                      right: 12,
                      bottom: 8,
                      child: KeyedSubtree(
                        key: ValueKey(
                          'rear_preview_mode_${calibration.styleMode.wireValue}',
                        ),
                        child: _buildSafeZoneContent(h, availableRightW),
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

class _MiniFlipCard extends StatelessWidget {
  const _MiniFlipCard({required this.digits});

  final String digits;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 50,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1E1D1C), Color(0xFF131211)],
        ),
        border: Border.all(color: const Color(0x22FFFFFF)),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Text(
            digits,
            style: const TextStyle(
              color: Color(0xFFF5F3EF),
              fontSize: 27,
              fontWeight: FontWeight.w500,
              letterSpacing: -0.8,
              height: 1,
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            child: Container(height: 1.2, color: Colors.black),
          ),
        ],
      ),
    );
  }
}

class _FlipColonDot extends StatelessWidget {
  const _FlipColonDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 3,
      height: 3,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Color(0x7AF5F3EF),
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
