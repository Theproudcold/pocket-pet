import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_logger.dart';
import '../../services/diagnostic_bundle_service.dart';
import '../../theme/direction_a_theme.dart';
import 'settings_widgets.dart';

enum _LogFilterScope {
  standard('全部'),
  warnAndError('告警与错误'),
  includeDebug('含调试');

  const _LogFilterScope(this.label);
  final String label;
}

/// 二级/三级设置页：全链路脱敏运行日志查看与排查导出
class DiagnosticsLogViewerPage extends StatefulWidget {
  const DiagnosticsLogViewerPage({
    super.key,
    required this.dataListenable,
  });

  final ValueListenable<SettingsViewData> dataListenable;

  @override
  State<DiagnosticsLogViewerPage> createState() =>
      _DiagnosticsLogViewerPageState();
}

class _DiagnosticsLogViewerPageState extends State<DiagnosticsLogViewerPage> {
  final TextEditingController _searchController = TextEditingController();
  final DiagnosticBundleService _fallbackService = DiagnosticBundleService();

  _LogFilterScope _scope = _LogFilterScope.standard;
  List<AppLogEntry> _entries = const [];
  bool _loading = true;
  bool _busyAction = false;
  int? _expandedIndex;
  String? _statusMessage;
  DiagnosticExportResult? _lastExport;

  @override
  void initState() {
    super.initState();
    AppLogger.instance.revision.addListener(_onLogRevision);
    _reloadEntries();
  }

  @override
  void dispose() {
    AppLogger.instance.revision.removeListener(_onLogRevision);
    _searchController.dispose();
    super.dispose();
  }

  void _onLogRevision() {
    if (!mounted) return;
    _reloadEntries();
  }

  Future<void> _reloadEntries() async {
    final loader = widget.dataListenable.value.onLoadDiagnosticLogs;
    List<AppLogEntry> loaded;
    if (loader != null) {
      loaded = await loader();
    } else {
      loaded = await AppLogger.instance.listEntries(
        limit: 250,
        includePersisted: true,
      );
    }
    if (!mounted) return;
    setState(() {
      _entries = loaded;
      _loading = false;
    });
  }

  DiagnosticBundleContext _fallbackContext(SettingsViewData data) =>
      DiagnosticBundleContext(
        capabilities: data.capabilities,
        snapshot: data.snapshot,
        rivAssetManifest: data.rivAssetManifest,
        bridgeConnectionState: data.macBridgeConnectionState,
        bridgeConfig: data.macBridgeConfig,
        bridgeError: data.macBridgeError,
      );

  Future<void> _exportBundle(SettingsViewData data) async {
    if (_busyAction) return;
    setState(() {
      _busyAction = true;
      _statusMessage = null;
    });
    try {
      final res = data.onExportDiagnosticBundle != null
          ? await data.onExportDiagnosticBundle!(includeRemoteBridge: true)
          : await _fallbackService.exportBundleToDevice(
              _fallbackContext(data),
              includeRemoteBridge: true,
              preferShareSheet: true,
            );
      if (!mounted) return;
      setState(() {
        _lastExport = res;
        _statusMessage = res.message;
      });
    } finally {
      if (mounted) {
        setState(() => _busyAction = false);
      }
    }
  }

  Future<void> _copySummary(SettingsViewData data) async {
    if (_busyAction) return;
    setState(() {
      _busyAction = true;
      _statusMessage = null;
    });
    try {
      if (data.onCopyDiagnosticSummary != null) {
        await data.onCopyDiagnosticSummary!(includeRemoteBridge: true);
      } else {
        await _fallbackService.copySummaryToClipboard(
          _fallbackContext(data),
          includeRemoteBridge: true,
        );
      }
      if (!mounted) return;
      setState(() {
        _statusMessage = '已复制脱敏问题排查摘要到剪贴板';
      });
    } finally {
      if (mounted) {
        setState(() => _busyAction = false);
      }
    }
  }

  Future<void> _clearLogs(SettingsViewData data) async {
    if (_busyAction) return;
    setState(() => _busyAction = true);
    try {
      if (data.onClearDiagnosticLogs != null) {
        await data.onClearDiagnosticLogs!();
      } else {
        await AppLogger.instance.clear();
      }
      await _reloadEntries();
      if (!mounted) return;
      setState(() {
        _expandedIndex = null;
        _statusMessage = '已清空运行日志';
      });
    } finally {
      if (mounted) {
        setState(() => _busyAction = false);
      }
    }
  }

  List<AppLogEntry> _filteredEntries() {
    final query = _searchController.text.trim().toLowerCase();
    return _entries.where((entry) {
      if (_scope == _LogFilterScope.warnAndError &&
          entry.level != AppLogLevel.warn &&
          entry.level != AppLogLevel.error) {
        return false;
      }
      if (_scope == _LogFilterScope.standard &&
          entry.level == AppLogLevel.debug) {
        return false;
      }
      if (query.isNotEmpty) {
        final hay =
            '${entry.source} ${entry.category} ${entry.message} ${entry.fields != null ? jsonEncode(entry.fields) : ''}'
                .toLowerCase();
        if (!hay.contains(query)) return false;
      }
      return true;
    }).take(150).toList(growable: false);
  }

  Color _levelColor(AppLogLevel level) => switch (level) {
        AppLogLevel.error => DirectionATokens.dangerCrimson,
        AppLogLevel.warn => DirectionATokens.warmAmber,
        AppLogLevel.info => DirectionATokens.charcoalSub,
        AppLogLevel.debug => DirectionATokens.mutedStone,
      };

  Color _levelBg(AppLogLevel level) => switch (level) {
        AppLogLevel.error => DirectionATokens.dangerSoft,
        AppLogLevel.warn => DirectionATokens.warmAmberSoft,
        AppLogLevel.info => DirectionATokens.warmMist,
        AppLogLevel.debug => DirectionATokens.warmMist.withValues(alpha: 0.6),
      };

  String _formatClock(int tsMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(tsMs);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SettingsViewData>(
      valueListenable: widget.dataListenable,
      builder: (context, data, _) {
        final visible = _filteredEntries();

        return SettingsSubpageScaffold(
          title: '运行日志',
          trailing: TextButton(
            key: const ValueKey('log_viewer_clear_btn'),
            onPressed: _busyAction ? null : () => _clearLogs(data),
            style: TextButton.styleFrom(
              foregroundColor: DirectionATokens.mutedStone,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('清空', style: TextStyle(fontSize: 13)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: const ValueKey('log_viewer_search_field'),
                      controller: _searchController,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(
                        fontSize: 13,
                        color: DirectionATokens.graphiteInk,
                      ),
                      decoration: InputDecoration(
                        hintText: '搜索分类或错误信息…',
                        hintStyle: const TextStyle(
                          fontSize: 12.5,
                          color: DirectionATokens.mutedStone,
                        ),
                        isDense: true,
                        prefixIcon: const Icon(
                          Icons.search_rounded,
                          size: 18,
                          color: DirectionATokens.mutedStone,
                        ),
                        filled: true,
                        fillColor:
                            DirectionATokens.warmMist.withValues(alpha: 0.55),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final scope in _LogFilterScope.values)
                          ChoiceChip(
                            key: ValueKey('log_filter_scope_${scope.name}'),
                            label: Text(
                              scope.label,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: _scope == scope
                                    ? Colors.white
                                    : DirectionATokens.charcoalSub,
                              ),
                            ),
                            selected: _scope == scope,
                            showCheckmark: false,
                            selectedColor: DirectionATokens.graphiteInk,
                            backgroundColor: DirectionATokens.warmMist,
                            side: BorderSide.none,
                            shape: const StadiumBorder(),
                            onSelected: (_) => setState(() {
                              _scope = scope;
                              _expandedIndex = null;
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            key: const ValueKey('log_viewer_export_btn'),
                            onPressed:
                                _busyAction ? null : () => _exportBundle(data),
                            style: FilledButton.styleFrom(
                              backgroundColor: DirectionATokens.graphiteInk,
                              foregroundColor: Colors.white,
                              shape: const StadiumBorder(),
                              minimumSize: const Size(0, 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                            child: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '导出排查包',
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            key: const ValueKey('log_viewer_copy_summary_btn'),
                            onPressed:
                                _busyAction ? null : () => _copySummary(data),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: DirectionATokens.charcoalSub,
                              side: const BorderSide(
                                color: DirectionATokens.subtleLine,
                              ),
                              shape: const StadiumBorder(),
                              minimumSize: const Size(0, 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                            child: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '复制摘要',
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_statusMessage != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: DirectionATokens.warmAmberSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _statusMessage!,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: DirectionATokens.graphiteInk,
                                height: 1.4,
                              ),
                            ),
                            if (_lastExport?.canRevealInExplorer == true &&
                                _lastExport?.filePath != null &&
                                data.onRevealDiagnosticFile != null) ...[
                              const SizedBox(height: 6),
                              TextButton(
                                onPressed: () => data.onRevealDiagnosticFile!(
                                  _lastExport!.filePath!,
                                ),
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  foregroundColor: DirectionATokens.warmAmber,
                                ),
                                child: const Text(
                                  '打开所在目录',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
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
              const SizedBox(height: 14),
              SettingsGroupHeader('已自动脱敏 · 共 ${visible.length} 条'),
              const SizedBox(height: 8),
              if (_loading)
                const SettingsCard(
                  padding: EdgeInsets.all(24),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              else if (visible.isEmpty)
                const SettingsCard(
                  padding: EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      '当前筛选条件下暂无日志记录',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: DirectionATokens.mutedStone,
                      ),
                    ),
                  ),
                )
              else
                SettingsCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => const SettingsDivider(height: 4),
                    itemBuilder: (context, index) {
                      final entry = visible[index];
                      final expanded = _expandedIndex == index;
                      return InkWell(
                        onTap: () {
                          setState(() {
                            _expandedIndex = expanded ? null : index;
                          });
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _levelBg(entry.level),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      entry.level.badge,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: _levelColor(entry.level),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      '${entry.source}/${entry.category}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: DirectionATokens.charcoalSub,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _formatClock(entry.ts),
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 10.5,
                                      color: DirectionATokens.mutedStone,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                entry.message,
                                maxLines: expanded ? 20 : 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: DirectionATokens.graphiteInk,
                                  height: 1.4,
                                ),
                              ),
                              if (expanded) ...[
                                if (entry.fields != null &&
                                    entry.fields!.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: DirectionATokens.warmMist
                                          .withValues(alpha: 0.6),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      const JsonEncoder.withIndent('  ')
                                          .convert(entry.fields),
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 10.5,
                                        color: DirectionATokens.charcoalSub,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 6),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton.icon(
                                    onPressed: () async {
                                      await Clipboard.setData(
                                        ClipboardData(text: entry.formatLine()),
                                      );
                                      if (!mounted) return;
                                      setState(() {
                                        _statusMessage = '已复制该条脱敏日志';
                                      });
                                    },
                                    icon: const Icon(Icons.copy_rounded, size: 13),
                                    label: const Text(
                                      '复制本条',
                                      style: TextStyle(fontSize: 11.5),
                                    ),
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      minimumSize: Size.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      foregroundColor:
                                          DirectionATokens.warmAmber,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
