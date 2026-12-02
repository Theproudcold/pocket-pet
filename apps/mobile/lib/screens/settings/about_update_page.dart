import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_update_service.dart';
import '../../theme/direction_a_theme.dart';
import 'settings_widgets.dart';

// 二级设置页：关于与检查更新（内置 GitHub Releases 检查更新与直链跳转）
class AboutUpdatePage extends StatefulWidget {
  const AboutUpdatePage({
    super.key,
    required this.dataListenable,
  });

  final ValueListenable<SettingsViewData> dataListenable;

  @override
  State<AboutUpdatePage> createState() => _AboutUpdatePageState();
}

class _AboutUpdatePageState extends State<AboutUpdatePage> {
  bool _checking = false;
  AppUpdateCheckResult? _localResult;
  String? _linkFeedback;

  Future<void> _runCheck(SettingsViewData data) async {
    if (_checking) return;
    final checker = data.onCheckAppUpdate;
    if (checker == null) return;
    setState(() {
      _checking = true;
      _linkFeedback = null;
    });
    final res = await checker();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _localResult = res;
    });
  }

  Future<void> _openUrl(
    SettingsViewData data,
    String url, {
    required String label,
  }) async {
    final opener = data.onOpenExternalUrl;
    var opened = false;
    if (opener != null) {
      opened = await opener(url);
    }
    if (!mounted) return;
    if (!opened) {
      await Clipboard.setData(ClipboardData(text: url));
      if (!mounted) return;
      setState(() {
        _linkFeedback = '已复制$label链接到剪贴板：$url';
      });
    } else {
      setState(() {
        _linkFeedback = '已在浏览器打开$label';
      });
    }
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '';
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SettingsViewData>(
      valueListenable: widget.dataListenable,
      builder: (context, data, _) {
        final result = _localResult ?? data.latestUpdateResult;
        final hasUpdate = result?.hasUpdate == true;
        final currentVer =
            result?.currentVersion ?? AppReleaseInfo.currentVersion;

        return SettingsSubpageScaffold(
          title: '关于与更新',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsCard(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: DirectionATokens.warmMist,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(
                            Icons.pets_rounded,
                            color: DirectionATokens.warmAmber,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Pocket Pet · 釉丸',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: DirectionATokens.graphiteInk,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '当前版本 v$currentVer',
                                key: const ValueKey('about_current_version'),
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: DirectionATokens.mutedStone,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: hasUpdate
                                ? DirectionATokens.warmAmberSoft
                                : DirectionATokens.warmMist,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            hasUpdate
                                ? '可更新 v${result!.latestVersion}'
                                : 'GitHub Releases',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: hasUpdate
                                  ? DirectionATokens.warmAmber
                                  : DirectionATokens.charcoalSub,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      '开源双协议：源代码采用 Apache-2.0，原创角色「釉丸 / Youwan」及视听资产采用 CC BY-NC-SA 4.0。',
                      style: TextStyle(
                        fontSize: 12,
                        color: DirectionATokens.mutedStone,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              const SettingsGroupHeader('版本更新'),
              const SizedBox(height: 8),
              SettingsCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      result == null
                          ? '通过 GitHub Releases 官方发布页检查最新安装包与变更说明，不会后台静默下载未知来源文件。'
                          : result.message,
                      key: const ValueKey('about_update_status_message'),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                            hasUpdate ? FontWeight.w600 : FontWeight.w400,
                        color: hasUpdate
                            ? DirectionATokens.graphiteInk
                            : DirectionATokens.charcoalSub,
                        height: 1.45,
                      ),
                    ),
                    if (result != null &&
                        result.releaseNotes != null &&
                        result.releaseNotes!.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: DirectionATokens.warmMist.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              result.releaseTitle ?? '更新说明',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: DirectionATokens.graphiteInk,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              result.releaseNotes!,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: DirectionATokens.charcoalSub,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    if (hasUpdate) ...[
                      FilledButton.icon(
                        key: const ValueKey('about_download_update_button'),
                        onPressed: () => _openUrl(
                          data,
                          result.primaryActionUrl,
                          label: '更新下载',
                        ),
                        icon: const Icon(Icons.download_rounded, size: 17),
                        label: Text(
                          result!.preferredAsset != null
                              ? '前往 GitHub 下载（${result.preferredAsset!.name}${_formatBytes(result.preferredAsset!.sizeBytes).isEmpty ? '' : ' · ${_formatBytes(result.preferredAsset!.sizeBytes)}'}）'
                              : '前往 GitHub 下载 v${result.latestVersion}',
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: DirectionATokens.warmAmber,
                          foregroundColor: Colors.white,
                          shape: const StadiumBorder(),
                          minimumSize: const Size(0, 44),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: hasUpdate
                              ? OutlinedButton(
                                  key: const ValueKey(
                                    'about_check_update_button',
                                  ),
                                  onPressed: _checking
                                      ? null
                                      : () => _runCheck(data),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor:
                                        DirectionATokens.graphiteInk,
                                    side: const BorderSide(
                                      color: DirectionATokens.subtleLine,
                                    ),
                                    shape: const StadiumBorder(),
                                    minimumSize: const Size(0, 42),
                                  ),
                                  child: Text(_checking ? '正在检查…' : '重新检查'),
                                )
                              : FilledButton(
                                  key: const ValueKey(
                                    'about_check_update_button',
                                  ),
                                  onPressed: _checking
                                      ? null
                                      : () => _runCheck(data),
                                  style: FilledButton.styleFrom(
                                    backgroundColor:
                                        DirectionATokens.graphiteInk,
                                    foregroundColor: Colors.white,
                                    shape: const StadiumBorder(),
                                    minimumSize: const Size(0, 44),
                                  ),
                                  child: Text(_checking ? '正在检查…' : '检查更新'),
                                ),
                        ),
                      ],
                    ),
                    if (_linkFeedback != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: DirectionATokens.warmAmberSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _linkFeedback!,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: DirectionATokens.graphiteInk,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 18),
              const SettingsGroupHeader('GitHub 开源入口'),
              const SizedBox(height: 8),
              SettingsCard(
                child: Column(
                  children: [
                    SettingsNavRow(
                      key: const ValueKey('about_open_github_releases'),
                      title: 'GitHub Releases 发布页',
                      subtitle: AppReleaseInfo.releasesPageUrl,
                      onTap: () => _openUrl(
                        data,
                        result?.releaseUrl ?? AppReleaseInfo.releasesPageUrl,
                        label: 'GitHub Releases',
                      ),
                    ),
                    const SettingsDivider(),
                    SettingsNavRow(
                      key: const ValueKey('about_open_github_repo'),
                      title: 'GitHub 仓库主页',
                      subtitle: AppReleaseInfo.repositoryUrl,
                      onTap: () => _openUrl(
                        data,
                        AppReleaseInfo.repositoryUrl,
                        label: 'GitHub 仓库',
                      ),
                    ),
                  ],
                ),
              ),
              if (data.onExportDiagnosticBundle != null ||
                  data.onCopyDiagnosticSummary != null) ...[
                const SizedBox(height: 18),
                const SettingsGroupHeader('问题排查'),
                const SizedBox(height: 8),
                SettingsCard(
                  child: Column(
                    children: [
                      if (data.onExportDiagnosticBundle != null)
                        SettingsNavRow(
                          key: const ValueKey('about_export_diagnostics'),
                          title: '导出排查日志包',
                          subtitle: '自动剥离密钥，便于反馈给开发者定位问题',
                          onTap: () async {
                            final res = await data.onExportDiagnosticBundle!(
                              includeRemoteBridge: true,
                            );
                            if (!mounted) return;
                            setState(() {
                              _linkFeedback = res.message;
                            });
                          },
                        ),
                      if (data.onExportDiagnosticBundle != null &&
                          data.onCopyDiagnosticSummary != null)
                        const SettingsDivider(),
                      if (data.onCopyDiagnosticSummary != null)
                        SettingsNavRow(
                          key: const ValueKey('about_copy_diagnostics_summary'),
                          title: '复制排查摘要',
                          subtitle: '复制环境信息与近期脱敏错误记录',
                          onTap: () async {
                            await data.onCopyDiagnosticSummary!(
                              includeRemoteBridge: true,
                            );
                            if (!mounted) return;
                            setState(() {
                              _linkFeedback = '已复制脱敏问题排查摘要到剪贴板';
                            });
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
