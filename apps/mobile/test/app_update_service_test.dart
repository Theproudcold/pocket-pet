import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/screens/settings/about_update_page.dart';
import 'package:pocket_pet_mobile/screens/settings/settings_widgets.dart';
import 'package:pocket_pet_mobile/services/app_update_service.dart';
import 'package:pocket_pet_mobile/services/mac_bridge_client.dart';
import 'package:pocket_pet_mobile/services/native_bridge.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';

class _FakeUpdateTransport implements MacBridgeTransport {
  _FakeUpdateTransport(this._handler);

  final Future<BridgeHttpResponse> Function(Uri uri, Map<String, String>? headers)
      _handler;

  @override
  Future<BridgeHttpResponse> request({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    String? body,
    Duration timeout = const Duration(seconds: 6),
  }) {
    return _handler(uri, headers);
  }

  @override
  Future<BridgeWebSocketSession> connectWebSocket({
    required Uri uri,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 6),
  }) {
    throw UnimplementedError();
  }
}

void main() {
  group('AppUpdateService', () {
    test('SemanticVersion 正确解析与比较版本号', () {
      final v010 = SemanticVersion.tryParse('v0.1.0')!;
      final v020 = SemanticVersion.tryParse('0.2.0')!;
      final v020Beta = SemanticVersion.tryParse('v0.2.0-beta.1')!;
      final v010Build = SemanticVersion.tryParse('0.1.0+5')!;

      expect(v020.compareTo(v010), greaterThan(0));
      expect(v020.compareTo(v020Beta), greaterThan(0));
      expect(v010.compareTo(v010Build), 0);
      expect(SemanticVersion.tryParse('invalid'), isNull);
    });

    test('仅放行官方 GitHub 仓库与 Releases 附件域名，拒绝钓鱼链接', () {
      expect(
        AppUpdateService.isTrustedGithubUrl(
          'https://github.com/Theproudcold/pocket-pet/releases/tag/v0.2.0',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isTrustedGithubUrl(
          'https://github.com/Theproudcold/pocket-pet/releases/download/v0.2.0/pocket-pet-android-v0.2.0.apk',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isTrustedGithubUrl(
          'https://github.com/someone-else/pocket-pet/releases/tag/v0.2.0',
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isTrustedGithubUrl(
          'http://github.com/Theproudcold/pocket-pet/releases',
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isTrustedGithubUrl('https://evil.example/app.apk'),
        isFalse,
      );
    });

    test('发现新版本时按平台挑选对应安装包（Android 选 APK，macOS 选 DMG）', () async {
      final payload = jsonEncode({
        'tag_name': 'v0.2.0',
        'name': 'Pocket Pet v0.2.0',
        'body': '新增云端同步与性能优化',
        'html_url':
            'https://github.com/Theproudcold/pocket-pet/releases/tag/v0.2.0',
        'published_at': '2026-12-01T10:00:00Z',
        'assets': [
          {
            'name': 'pocket-pet-android-v0.2.0.apk',
            'browser_download_url':
                'https://github.com/Theproudcold/pocket-pet/releases/download/v0.2.0/pocket-pet-android-v0.2.0.apk',
            'size': 25165824,
          },
          {
            'name': 'pocket-pet-macos-arm64-v0.2.0.dmg',
            'browser_download_url':
                'https://github.com/Theproudcold/pocket-pet/releases/download/v0.2.0/pocket-pet-macos-arm64-v0.2.0.dmg',
            'size': 31457280,
          },
        ],
      });

      final service = AppUpdateService(
        currentVersion: '0.1.0',
        transport: _FakeUpdateTransport(
          (_, _) async => BridgeHttpResponse(statusCode: 200, body: payload),
        ),
      );

      final androidRes = await service.checkForUpdate(platform: 'android');
      expect(androidRes.status, AppUpdateStatus.updateAvailable);
      expect(androidRes.hasUpdate, isTrue);
      expect(androidRes.latestVersion, '0.2.0');
      expect(androidRes.preferredAsset?.name, 'pocket-pet-android-v0.2.0.apk');
      expect(androidRes.primaryActionUrl, endsWith('.apk'));

      final macRes = await service.checkForUpdate(platform: 'macos');
      expect(macRes.hasUpdate, isTrue);
      expect(
        macRes.preferredAsset?.name,
        'pocket-pet-macos-arm64-v0.2.0.dmg',
      );
      expect(macRes.primaryActionUrl, endsWith('.dmg'));
    });

    test('同版本返回已是最新，404 与 403 优雅回落官方 Releases 页面', () async {
      final sameService = AppUpdateService(
        currentVersion: '0.1.0',
        transport: _FakeUpdateTransport(
          (_, _) async => BridgeHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'tag_name': 'v0.1.0',
              'html_url':
                  'https://github.com/Theproudcold/pocket-pet/releases/tag/v0.1.0',
              'assets': const [],
            }),
          ),
        ),
      );
      final sameRes = await sameService.checkForUpdate(platform: 'macos');
      expect(sameRes.status, AppUpdateStatus.upToDate);
      expect(sameRes.hasUpdate, isFalse);

      final notFoundService = AppUpdateService(
        currentVersion: '0.1.0',
        transport: _FakeUpdateTransport(
          (_, _) async => const BridgeHttpResponse(statusCode: 404, body: '{}'),
        ),
      );
      final nfRes = await notFoundService.checkForUpdate(platform: 'android');
      expect(nfRes.status, AppUpdateStatus.noReleasePublished);
      expect(nfRes.primaryActionUrl, AppReleaseInfo.releasesPageUrl);

      final rateLimitService = AppUpdateService(
        currentVersion: '0.1.0',
        transport: _FakeUpdateTransport(
          (_, _) async => const BridgeHttpResponse(statusCode: 403, body: '{}'),
        ),
      );
      final rlRes = await rateLimitService.checkForUpdate(platform: 'android');
      expect(rlRes.status, AppUpdateStatus.rateLimited);
      expect(rlRes.primaryActionUrl, AppReleaseInfo.releasesPageUrl);
    });
  });

  group('AboutUpdatePage', () {
    testWidgets('点击检查更新展示新版本说明并可跳转 GitHub 下载链接', (tester) async {
      final openedUrls = <String>[];
      final notifier = ValueNotifier<SettingsViewData>(
        SettingsViewData(
          snapshot: createInitialSnapshot(1700000000000),
          iosLiveActivityEnabled: false,
          hapticsEnabled: true,
          capabilities: NativeDeviceCapabilities.fallbackWeb,
          notificationPreferences: const NotificationPreferences(),
          notificationPermission: NotificationPermissionStatus.granted,
          scheduledNotifications: const [],
          onUpdateNotificationPreferences: (_) {},
          onUpdateCalibration: (_) {},
          onToggleIosLiveActivity: (_) {},
          onToggleHaptics: (_) {},
          onToggleMacBridge: () {},
          onExportRearScreen: (_, {required preferShizuku, slotId}) async =>
              const RearScreenExportResult(
                success: true,
                channel: 'download',
                outputPath: '/tmp',
                message: 'ok',
              ),
          onCheckAppUpdate: () async => const AppUpdateCheckResult(
            status: AppUpdateStatus.updateAvailable,
            currentVersion: '0.1.0',
            latestVersion: '0.2.0',
            releaseTitle: 'Pocket Pet v0.2.0',
            releaseNotes: '优化了背屏渲染与连接器体验',
            releaseUrl:
                'https://github.com/Theproudcold/pocket-pet/releases/tag/v0.2.0',
            preferredAsset: ReleaseAssetInfo(
              name: 'pocket-pet-macos-arm64-v0.2.0.dmg',
              downloadUrl:
                  'https://github.com/Theproudcold/pocket-pet/releases/download/v0.2.0/pocket-pet-macos-arm64-v0.2.0.dmg',
              sizeBytes: 15 * 1024 * 1024,
            ),
            message: '发现新版本 v0.2.0，可前往 GitHub 下载更新',
          ),
          onOpenExternalUrl: (url) async {
            openedUrls.add(url);
            return true;
          },
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AboutUpdatePage(dataListenable: notifier)),
        ),
      );

      expect(find.text('当前版本 v${AppReleaseInfo.currentVersion}'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('about_check_update_button')));
      await tester.pumpAndSettle();

      expect(find.text('发现新版本 v0.2.0，可前往 GitHub 下载更新'), findsOneWidget);
      expect(find.text('优化了背屏渲染与连接器体验'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('about_download_update_button')),
      );
      await tester.pumpAndSettle();

      expect(
        openedUrls,
        contains(
          'https://github.com/Theproudcold/pocket-pet/releases/download/v0.2.0/pocket-pet-macos-arm64-v0.2.0.dmg',
        ),
      );

      notifier.dispose();
    });
  });
}
