import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../engine/rear_layout.dart';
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
  bool _justWrittenViaShizuku = false;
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
        if (_lastExport?.slotId != _selectedSlotId ||
            status.deployment?.needsUpdate == true || status.deployment?.ready == true) {
          _justWrittenViaShizuku = false;
        }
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
    final installed = status.deployment?.slotId;
    if (installed != null && status.slots.any((s) => s.slotId == installed)) {
      return installed;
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
    final slot = preferShizuku ? _selectedSlot : null;
    if (preferShizuku) {
      if (slot == null) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('覆盖所选壁纸？'),
          content: Text('槽位 #${slot.slotId}\n${slot.hasBackup ? "保留最初备份，可还原原壁纸。" : "先备份并校验原壁纸，备份失败将停止写入。"}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('确认覆盖')),
          ],
        ),
      );
      if (!mounted || confirmed != true || _selectedSlotId != slot.slotId || _busy) return;
    }
    setState(() {
      _busy = true;
      _restoreFeedback = null;
    });
    RearScreenExportResult res;
    try {
      res = await data.onExportRearScreen(
        data.snapshot.calibration,
        preferShizuku: preferShizuku,
        slotId: slot?.slotId,
      );
    } catch (error) {
      res = RearScreenExportResult(
        success: false, channel: 'error', outputPath: '',
        message: '背屏打包失败，$error',
      );
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _lastExport = res;
      _justWrittenViaShizuku = preferShizuku && res.success && res.slotId == slot?.slotId;
    });
    HapticDirector.instance.play(
      res.success ? PetHapticPattern.careClean : PetHapticPattern.decisionDeny,
    );
    SoundDirector.instance.play(
      res.success ? PetSoundCue.careClean : PetSoundCue.decisionDeny,
    );
    await _loadDeployStatus(silent: true, force: true);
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
          _justWrittenViaShizuku = false;
          _restoreFeedback = (ok: res.ok, message: res.message);
        });
      }
      await _loadDeployStatus(silent: true, force: true);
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
          _justWrittenViaShizuku = false;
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
        if (_status.scanFailed) {
          return (text: '槽位读取失败，请刷新', countText: null, dotColor: DirectionATokens.warmAmber);
        }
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
                _lastExport = null;
                _justWrittenViaShizuku = false;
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

  /// 仅跟随对应槽位的有效安装，不用一次写入结果替代真实背屏确认。
  RearInstallProgress? get _selectedProgress {
    final progress = _status.deployment;
    if (progress == null || !progress.written || progress.needsUpdate) {
      return null;
    }
    return progress.slotId == _selectedSlot?.slotId ? progress : null;
  }

  Widget _buildPrimaryActionButton(SettingsViewData data) {
    final slot = _selectedSlot;
    late final String label;
    late final VoidCallback? onPressed;
    final progress = _selectedProgress;
    final useWarmAmber = _justWrittenViaShizuku || progress != null;
    bool bindManualExportKey = false;

    if (progress != null && progress.read) {
      label = '刷新同步状态';
      onPressed = _busy || _loadingStatus ? null : () => _loadDeployStatus();
    } else if (useWarmAmber) {
      label = '前往妙享背屏点应用';
      onPressed = _busy
          ? null
          : () => _openRearScreenSettings(data, preferAiWallpaperList: false);
    } else {
      switch (_status.shizukuState) {
        case 'ready':
          if (_status.scanFailed) {
            label = '重新读取槽位';
            onPressed = _loadingStatus ? null : () => _loadDeployStatus();
          } else if (slot != null && !slot.hasBackup && (slot.hasPocketPet || !slot.healthy)) {
            final multiple = _status.slots.length > 1;
            label = multiple ? '选择其他槽位' : '前往生成 AI 壁纸';
            onPressed = _busy ? null : () => multiple
                ? _openSlotPickerSheet(data)
                : _openRearScreenSettings(data, preferAiWallpaperList: true);
          } else if (slot != null) {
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
        if (_selectedProgress != null)
          TextButton(
            onPressed: _busy ? null : () => _triggerExport(data, preferShizuku: true),
            child: const Text('重新写入'),
          ),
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
              '2. 复制所选槽位的原 rearscreen 到其他目录，确认备份可打开\n'
              '3. 将 Download/PocketPet/rearscreen/rearscreen.zip 重命名为 rearscreen 覆盖至同一槽位\n'
              '4. 在系统预览中点应用，唤醒背屏后刷新。还原时将备份复制回同一槽位再应用',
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
        final dx = cal.offsetX.clamp(-15, 16).toInt();
        final dy = cal.offsetY.clamp(-16, 16).toInt();
        final offsetSummary = (dx == 0 && dy == 0)
            ? '默认居中'
            : '${dx >= 0 ? '+' : ''}$dx, ${dy >= 0 ? '+' : ''}$dy px';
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
                showControls: _offsetExpanded,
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
                        data.onUpdateCalibration(
                          cal.copyWith(
                            styleMode: mode,
                            manualWorkStartedAt:
                                data.snapshot.agentBridge.workStartedAt ?? 0,
                          ),
                        );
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
                              data.onUpdateCalibration(
                                RearScreenCalibration.mi17Pro.copyWith(
                                  aodEnabled: cal.aodEnabled,
                                  showTaskDetails: cal.showTaskDetails,
                                  styleMode: cal.styleMode,
                                  autoCompanion: cal.autoCompanion,
                                  ambientMotion: cal.ambientMotion,
                                  manualWorkStartedAt: cal.manualWorkStartedAt,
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
                              data.onUpdateCalibration(
                                RearScreenCalibration.mi17ProMax.copyWith(
                                  aodEnabled: cal.aodEnabled,
                                  showTaskDetails: cal.showTaskDetails,
                                  styleMode: cal.styleMode,
                                  autoCompanion: cal.autoCompanion,
                                  ambientMotion: cal.ambientMotion,
                                  manualWorkStartedAt: cal.manualWorkStartedAt,
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SettingsSwitchRow(
                      title: '伴工时自动切换看板',
                      subtitle: '结束后恢复原样式，本轮手选优先',
                      value: cal.autoCompanion,
                      onChanged: (v) => data.onUpdateCalibration(
                        cal.copyWith(autoCompanion: v, manualWorkStartedAt: 0),
                      ),
                    ),
                    SettingsSwitchRow(
                      title: '待机小动作',
                      subtitle: '亮屏时抬头，空闲时偶尔伸懒腰',
                      value: cal.ambientMotion,
                      onChanged: (v) => data.onUpdateCalibration(
                        cal.copyWith(ambientMotion: v),
                      ),
                    ),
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
                        value: dx,
                        minimum: -15,
                        onChanged: (v) {
                          data.onUpdateCalibration(cal.copyWith(offsetX: v));
                        },
                      ),
                      _OffsetSlider(
                        label: '上下微调',
                        value: dy,
                        onChanged: (v) {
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
                    if (_status.deployment == null && _status.templateVersion > 0)
                      Text(
                        '内置模板 v${_status.templateVersion} · ${activeSlot?.hasPocketPet == true ? "未确认版本，请重新写入" : "尚无安装记录"}',
                        style: const TextStyle(fontSize: 12, color: DirectionATokens.mutedStone),
                      ),
                    if (_status.deployment case final progress?) ...[
                      const SettingsDivider(height: 16),
                      Text(
                        progress.needsUpdate ? '待更新 · 上次${progress.lastStep}' : progress.lastStep,
                        key: const ValueKey('rear_deployment_step'),
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '模板 v${progress.version} · 内置 v${progress.currentVersion} · '
                        '${progress.slotId.isEmpty ? "手动导出" : "#${progress.slotId}"}\n'
                        '最近同步 · ${progress.syncAt > 0 ? formatRearSlotTimestamp(progress.syncAt) : "暂无"}\n'
                        '${progress.nextStep}',
                        style: const TextStyle(fontSize: 12, height: 1.55, color: DirectionATokens.charcoalSub),
                      ),
                    ],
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
                    if (activeSlot != null)
                      Text(
                        '#${activeSlot.shortLabel} · ${activeSlot.hasBackup ? "原壁纸可还原" : activeSlot.hasPocketPet || !activeSlot.healthy ? "缺少有效备份，请换一个槽位" : "首次覆盖前备份原壁纸"}',
                        style: const TextStyle(fontSize: 12, color: DirectionATokens.mutedStone),
                      ),
                    _buildPrimaryActionButton(data),
                    const SizedBox(height: 4),
                    _buildSecondaryActionRow(data),
                    if (_restoreFeedback != null ||
                        (_lastExport != null && (!_lastExport!.success ||
                          (_status.deployment?.ready != true && _status.deployment?.needsUpdate != true)))) ...[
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
    required this.showControls,
    required this.clockText,
    required this.dateText,
    required this.isActive,
    this.petFxTrigger,
    this.onPetTap,
  });

  final RearScreenCalibration calibration;
  final PocketPetSnapshot snapshot;
  final bool showControls;
  final String clockText;
  final String dateText;
  final bool isActive;
  final PetFxTrigger? petFxTrigger;
  final VoidCallback? onPetTap;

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

  String _hint() {
    final count = snapshot.pendingDecisions.length;
    if (count > 0) return '有 $count 项待确认';
    if (calibration.showTaskDetails && snapshot.voice.status != 'idle') {
      return '语音中';
    }
    final stats = snapshot.stats;
    if (stats.isSick) return '有点虚弱 · 需要照料';
    if (stats.hunger <= 45) return '肚子饿了';
    if (stats.health <= 45) return '需要照料';
    if (stats.hygiene <= 45) return '该清洁了';
    if (stats.mood <= 35) return '想被摸摸';
    final agent = snapshot.agentBridge;
    if (agent.connected && agent.activeCount > 0) {
      if (calibration.showTaskDetails) {
        return agent.currentTaskSummary ?? '安静伴工中';
      }
      return '安静伴工中';
    }
    if (snapshot.activity.type != PetActivityType.idle) {
      if (calibration.showTaskDetails) {
        return snapshot.activity.label ?? '日程进行中';
      }
      return '日程进行中';
    }
    return '';
  }

  String _progress() {
    final agent = snapshot.agentBridge;
    if (!agent.connected || agent.activeCount <= 0) return dateText;
    final count = '${agent.activeCount} 项进行中';
    final start = agent.workStartedAt;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (start == null || start <= 0 || start > now) return count;
    final minutes = (now - start) ~/ 60000;
    return minutes > 0 ? '$count · $minutes 分钟' : '$count · 刚开始';
  }

  Widget _clock(RearScreenStyleMode style, String hint) {
    final zen = style == RearScreenStyleMode.zen;
    final board = style == RearScreenStyleMode.companion;
    final flip = style == RearScreenStyleMode.flip;
    final high =
        calibration.showTaskDetails &&
        snapshot.pendingDecisions.any(
          (d) =>
              d.riskLevel == DecisionRiskLevel.high ||
              d.riskLevel == DecisionRiskLevel.critical,
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: board
          ? CrossAxisAlignment.start
          : flip
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.end,
      children: [
        if (flip)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _MiniFlipCard(clockText.split(':').first),
              const SizedBox(
                width: 28,
                child: Text(
                  ':',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 46, color: Colors.white70),
                ),
              ),
              _MiniFlipCard(clockText.split(':').last),
            ],
          )
        else
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              clockText,
              style: TextStyle(
                fontSize: zen
                    ? 46
                    : board
                    ? 64
                    : 86,
                height: 0.96,
                letterSpacing: -2,
                fontWeight: FontWeight.w300,
                color: DirectionATokens.canvasPorcelain,
              ),
            ),
          ),
        if (!zen) ...[
          SizedBox(height: board ? 4 : 10),
          Text(
            board ? _progress() : dateText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: board ? 16 : 19,
              color: const Color(0xFF8B857E),
            ),
          ),
        ],
        if (hint.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            hint,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: zen
                  ? 15
                  : board
                  ? 16
                  : 20,
              color: high
                  ? DirectionATokens.dangerCrimson
                  : DirectionATokens.warmAmber,
            ),
          ),
        ],
      ],
    );
  }

  /// 先按背屏原始逻辑尺寸排版，再整体缩放。校准时标出照料热区，不派发操作。
  @override
  Widget build(BuildContext context) {
    final cal = calibration;
    final style = rearDisplayStyle(snapshot);
    final layout = rearLayout(cal, style);
    final w = cal.canvasWidth.toDouble();
    final h = cal.canvasHeight.toDouble();
    final zen = style == RearScreenStyleMode.zen;
    final events = [
      if (snapshot.events.poopCount > 0) '待清理',
      if (snapshot.events.coinDrop > 0) '有金币',
    ].join(' · ');
    final showEvents =
        !showControls &&
        events.isNotEmpty &&
        snapshot.pendingDecisions.isEmpty &&
        (!cal.showTaskDetails || snapshot.voice.status == 'idle');
    final size = layout.petSize.toDouble();
    return AspectRatio(
      aspectRatio: w / h,
      child: FittedBox(
        child: SizedBox(
          width: w,
          height: h,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(cal.cornerRadius.toDouble()),
            child: ColoredBox(
              color: Colors.black,
              child: MediaQuery.withNoTextScaling(
                child: Stack(
                  key: ValueKey('rear_preview_mode_${style.wireValue}'),
                  children: [
                    for (final y in [0.12, 0.56])
                      Positioned(
                        left: cal.cutoutWidth * 0.17,
                        top: h * y,
                        child: _MiniLens(size: h * 0.32),
                      ),
                    Positioned(
                      left: layout.left + layout.petLeft,
                      top: layout.top + (layout.height - size) / 2,
                      width: size,
                      height: size,
                      child: _buildPet(size),
                    ),
                    Positioned(
                      right: w - layout.left - layout.width + layout.clockRight,
                      top: layout.top + layout.clockInset + (zen ? 6.0 : 0.0),
                      bottom: zen ? null : h - layout.top - layout.height,
                      width: layout.clockWidth.toDouble(),
                      child: _clock(
                        style,
                        showEvents || showControls ? '' : _hint(),
                      ),
                    ),
                    if (showEvents)
                      Positioned(
                        left: layout.left + 12.0,
                        top: layout.top + 10.0,
                        child: _previewButton(events),
                      ),
                    if (showControls)
                      for (final (i, label) in [
                        '喂食',
                        '清洁',
                        snapshot.stats.isSick ? '用药' : '打工',
                        '语音',
                      ].indexed)
                        Positioned(
                          left: layout.careLeft + i * (layout.careWidth + 10),
                          top: layout.careTop.toDouble(),
                          width: layout.careWidth,
                          child: IgnorePointer(child: _previewButton(label)),
                        ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _previewButton(String text) => Container(
    constraints: const BoxConstraints(minWidth: 120),
    height: 76,
    padding: const EdgeInsets.symmetric(horizontal: 20),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(38),
      border: Border.all(color: Colors.white24),
      color: const Color(0xFF181716),
    ),
    child: Text(
      text,
      style: const TextStyle(fontSize: 16, color: Colors.white),
    ),
  );
}

class _MiniFlipCard extends StatelessWidget {
  const _MiniFlipCard(this.digits);
  final String digits;

  @override
  Widget build(BuildContext context) => Container(
    width: 132,
    height: 146,
    decoration: BoxDecoration(
      color: const Color(0xFF151413),
      borderRadius: BorderRadius.circular(22),
    ),
    child: Stack(
      alignment: Alignment.center,
      children: [
        FittedBox(
          child: Text(
            digits,
            style: const TextStyle(
              fontSize: 86,
              color: Colors.white,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Container(height: 2, color: Colors.black),
      ],
    ),
  );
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
    this.minimum = -16,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final int minimum;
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
          min: minimum.toDouble(),
          max: 16,
          divisions: 16 - minimum,
          activeColor: DirectionATokens.graphiteInk,
          inactiveColor: DirectionATokens.warmMist,
          onChanged: (v) => onChanged(v.round()),
        ),
      ],
    );
  }
}
