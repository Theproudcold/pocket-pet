import 'dart:convert';

import 'app_logger.dart';
import 'mac_bridge_transport_stub.dart'
    if (dart.library.io) 'mac_bridge_transport_io.dart';

/// 应用版本与 GitHub Releases 更新源常量（单一真相源）
class AppReleaseInfo {
  AppReleaseInfo._();

  /// 当前应用语义化版本（可通过 `--dart-define=POCKET_PET_VERSION=x.y.z` 在发版构建时注入）
  static const String currentVersion = String.fromEnvironment(
    'POCKET_PET_VERSION',
    defaultValue: '0.4.0',
  );

  static const String githubOwner = 'Theproudcold';
  static const String githubRepo = 'pocket-pet';
  static const String repositoryUrl = 'https://github.com/$githubOwner/$githubRepo';
  static const String releasesPageUrl = '$repositoryUrl/releases';
  static const String latestReleaseApiUrl =
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest';
}

/// 轻量语义化版本号（支持 `v0.1.0`、`0.2.0-beta.1`、`0.1.0+1`）
class SemanticVersion implements Comparable<SemanticVersion> {
  const SemanticVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.preRelease = '',
  });

  final int major;
  final int minor;
  final int patch;
  final String preRelease;

  static final RegExp _pattern = RegExp(
    r'^[vV]?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$',
  );

  static SemanticVersion? tryParse(String raw) {
    final match = _pattern.firstMatch(raw.trim());
    if (match == null) return null;
    final major = int.tryParse(match.group(1) ?? '');
    final minor = int.tryParse(match.group(2) ?? '');
    final patch = int.tryParse(match.group(3) ?? '');
    if (major == null || minor == null || patch == null) return null;
    return SemanticVersion(
      major: major,
      minor: minor,
      patch: patch,
      preRelease: match.group(4) ?? '',
    );
  }

  String get normalized =>
      preRelease.isEmpty ? '$major.$minor.$patch' : '$major.$minor.$patch-$preRelease';

  @override
  int compareTo(SemanticVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    // 正式版高于同号预发布版
    if (preRelease.isEmpty && other.preRelease.isNotEmpty) return 1;
    if (preRelease.isNotEmpty && other.preRelease.isEmpty) return -1;
    return preRelease.compareTo(other.preRelease);
  }
}

/// GitHub Release 附件条目
class ReleaseAssetInfo {
  const ReleaseAssetInfo({
    required this.name,
    required this.downloadUrl,
    this.sizeBytes = 0,
  });

  final String name;
  final String downloadUrl;
  final int sizeBytes;

  factory ReleaseAssetInfo.fromJson(Map<String, dynamic> json) => ReleaseAssetInfo(
        name: (json['name'] as String?)?.trim() ?? '',
        downloadUrl: (json['browser_download_url'] as String?)?.trim() ?? '',
        sizeBytes: (json['size'] as num?)?.toInt() ?? 0,
      );
}

enum AppUpdateStatus {
  upToDate,
  updateAvailable,
  noReleasePublished,
  rateLimited,
  error,
}

/// 检查更新结果
class AppUpdateCheckResult {
  const AppUpdateCheckResult({
    required this.status,
    required this.currentVersion,
    required this.releaseUrl,
    required this.message,
    this.latestVersion,
    this.releaseTitle,
    this.releaseNotes,
    this.publishedAt,
    this.preferredAsset,
    this.checkedAtMs = 0,
  });

  final AppUpdateStatus status;
  final String currentVersion;
  final String? latestVersion;
  final String? releaseTitle;
  final String? releaseNotes;
  final String releaseUrl;
  final String? publishedAt;
  final ReleaseAssetInfo? preferredAsset;
  final String message;
  final int checkedAtMs;

  bool get hasUpdate => status == AppUpdateStatus.updateAvailable;

  /// 优先返回匹配当前平台的受信任 GitHub 附件链接，否则回退到 Release 页面
  String get primaryActionUrl {
    final assetUrl = preferredAsset?.downloadUrl;
    if (assetUrl != null && AppUpdateService.isTrustedGithubUrl(assetUrl)) {
      return assetUrl;
    }
    return AppUpdateService.isTrustedGithubUrl(releaseUrl)
        ? releaseUrl
        : AppReleaseInfo.releasesPageUrl;
  }
}

/// 内置 GitHub Releases 检查更新服务（零三方插件依赖，复用 dart:io 传输层）
class AppUpdateService {
  AppUpdateService({
    MacBridgeTransport? transport,
    String? currentVersion,
    Uri? latestReleaseApiUri,
  })  : _transport = transport ?? createDefaultMacBridgeTransport(),
        _currentVersion = currentVersion ?? AppReleaseInfo.currentVersion,
        _latestReleaseApiUri =
            latestReleaseApiUri ?? Uri.parse(AppReleaseInfo.latestReleaseApiUrl);

  final MacBridgeTransport _transport;
  final String _currentVersion;
  final Uri _latestReleaseApiUri;

  String get currentVersion => _currentVersion;

  /// 校验链接仅指向官方 GitHub 仓库或 GitHub Releases 附件域，防重定向钓鱼
  static bool isTrustedGithubUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
    final host = uri.host.toLowerCase();
    if (host == 'github.com') {
      final prefix =
          '/${AppReleaseInfo.githubOwner}/${AppReleaseInfo.githubRepo}'.toLowerCase();
      final path = uri.path.toLowerCase();
      return path == prefix || path.startsWith('$prefix/');
    }
    return host == 'objects.githubusercontent.com' ||
        host == 'release-assets.githubusercontent.com';
  }

  /// 按当前运行平台从 Release 附件中挑选最匹配的直链安装包
  static ReleaseAssetInfo? pickPreferredAsset(
    List<ReleaseAssetInfo> assets,
    String platform,
  ) {
    final valid = assets
        .where((a) => a.name.isNotEmpty && isTrustedGithubUrl(a.downloadUrl))
        .toList(growable: false);
    if (valid.isEmpty) return null;

    final normalizedPlatform = platform.trim().toLowerCase();
    if (normalizedPlatform == 'android') {
      for (final asset in valid) {
        if (asset.name.toLowerCase().endsWith('.apk')) return asset;
      }
    } else if (normalizedPlatform == 'macos') {
      for (final asset in valid) {
        if (asset.name.toLowerCase().endsWith('.dmg')) return asset;
      }
      for (final asset in valid) {
        final lower = asset.name.toLowerCase();
        if (lower.contains('macos') && lower.endsWith('.zip')) return asset;
      }
    } else if (normalizedPlatform == 'windows') {
      for (final asset in valid) {
        final lower = asset.name.toLowerCase();
        if (lower.endsWith('.exe') ||
            lower.endsWith('.msi') ||
            (lower.contains('windows') && lower.endsWith('.zip'))) {
          return asset;
        }
      }
    } else if (normalizedPlatform == 'linux') {
      for (final asset in valid) {
        final lower = asset.name.toLowerCase();
        if (lower.endsWith('.appimage') ||
            lower.endsWith('.deb') ||
            (lower.contains('linux') && lower.endsWith('.tar.gz'))) {
          return asset;
        }
      }
    }
    return null;
  }

  /// 查询 GitHub Releases 最新版本并与当前版本做 SemVer 对比
  Future<AppUpdateCheckResult> checkForUpdate({
    required String platform,
    int? nowMs,
  }) async {
    final checkedAt = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    try {
      final res = await _transport.request(
        method: 'GET',
        uri: _latestReleaseApiUri,
        headers: {
          'Accept': 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
          'User-Agent': 'PocketPet-App/$_currentVersion',
        },
        timeout: const Duration(seconds: 10),
      );

      if (res.statusCode == 404) {
        return AppUpdateCheckResult(
          status: AppUpdateStatus.noReleasePublished,
          currentVersion: _currentVersion,
          releaseUrl: AppReleaseInfo.releasesPageUrl,
          message: 'GitHub 仓库暂未发布正式版本，可前往 Releases 页面查看',
          checkedAtMs: checkedAt,
        );
      }

      if (res.statusCode == 403 || res.statusCode == 429) {
        return AppUpdateCheckResult(
          status: AppUpdateStatus.rateLimited,
          currentVersion: _currentVersion,
          releaseUrl: AppReleaseInfo.releasesPageUrl,
          message: 'GitHub API 访问频次受限，请稍后再试或直接前往 Releases 页面',
          checkedAtMs: checkedAt,
        );
      }

      if (res.statusCode < 200 || res.statusCode >= 300) {
        AppLogger.instance.warn(
          'update',
          '检查应用更新失败',
          fields: {'statusCode': res.statusCode},
        );
        return AppUpdateCheckResult(
          status: AppUpdateStatus.error,
          currentVersion: _currentVersion,
          releaseUrl: AppReleaseInfo.releasesPageUrl,
          message: '检查更新失败（HTTP ${res.statusCode}），可直接访问 GitHub Releases',
          checkedAtMs: checkedAt,
        );
      }

      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) {
        return AppUpdateCheckResult(
          status: AppUpdateStatus.error,
          currentVersion: _currentVersion,
          releaseUrl: AppReleaseInfo.releasesPageUrl,
          message: '更新响应格式异常，请前往 GitHub Releases 手动核对',
          checkedAtMs: checkedAt,
        );
      }

      final rawTag = (decoded['tag_name'] as String?)?.trim() ?? '';
      final latestSemVer = SemanticVersion.tryParse(rawTag);
      final currentSemVer = SemanticVersion.tryParse(_currentVersion);
      if (latestSemVer == null || currentSemVer == null) {
        return AppUpdateCheckResult(
          status: AppUpdateStatus.error,
          currentVersion: _currentVersion,
          releaseUrl: AppReleaseInfo.releasesPageUrl,
          message: '无法解析版本号（远端：$rawTag），请前往 GitHub Releases 查看',
          checkedAtMs: checkedAt,
        );
      }

      final rawHtmlUrl = (decoded['html_url'] as String?)?.trim() ?? '';
      final releaseUrl = isTrustedGithubUrl(rawHtmlUrl)
          ? rawHtmlUrl
          : AppReleaseInfo.releasesPageUrl;
      final releaseTitle = (decoded['name'] as String?)?.trim();
      final releaseBody = _trimReleaseNotes((decoded['body'] as String?) ?? '');
      final publishedAt = (decoded['published_at'] as String?)?.trim();

      final rawAssets = decoded['assets'];
      final assets = <ReleaseAssetInfo>[];
      if (rawAssets is List) {
        for (final item in rawAssets) {
          if (item is Map) {
            assets.add(
              ReleaseAssetInfo.fromJson(
                item.map((k, v) => MapEntry(k.toString(), v)),
              ),
            );
          }
        }
      }
      final preferredAsset = pickPreferredAsset(assets, platform);
      final hasNewer = latestSemVer.compareTo(currentSemVer) > 0;

      return AppUpdateCheckResult(
        status: hasNewer
            ? AppUpdateStatus.updateAvailable
            : AppUpdateStatus.upToDate,
        currentVersion: currentSemVer.normalized,
        latestVersion: latestSemVer.normalized,
        releaseTitle: (releaseTitle != null && releaseTitle.isNotEmpty)
            ? releaseTitle
            : 'v${latestSemVer.normalized}',
        releaseNotes: releaseBody,
        releaseUrl: releaseUrl,
        publishedAt: publishedAt,
        preferredAsset: preferredAsset,
        message: hasNewer
            ? '发现新版本 v${latestSemVer.normalized}，可前往 GitHub 下载更新'
            : '当前已是最新版本（v${currentSemVer.normalized}）',
        checkedAtMs: checkedAt,
      );
    } catch (err) {
      AppLogger.instance.warn('update', '检查应用更新请求异常', error: err);
      final raw = err.toString();
      final friendly = raw.contains('TimeoutException')
          ? '连接 GitHub 超时，请检查网络后重试'
          : '无法连接 GitHub Releases，请检查网络或代理设置';
      return AppUpdateCheckResult(
        status: AppUpdateStatus.error,
        currentVersion: _currentVersion,
        releaseUrl: AppReleaseInfo.releasesPageUrl,
        message: friendly,
        checkedAtMs: checkedAt,
      );
    }
  }

  static String _trimReleaseNotes(String raw) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) return '';
    if (cleaned.length <= 600) return cleaned;
    return '${cleaned.substring(0, 600)}…';
  }
}
