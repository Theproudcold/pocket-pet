import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/screens/settings/ai_model_settings_page.dart';
import 'package:pocket_pet_mobile/screens/settings/mac_bridge_settings_page.dart';
import 'package:pocket_pet_mobile/screens/settings/settings_widgets.dart';
import 'package:pocket_pet_mobile/services/ai_model_client.dart';
import 'package:pocket_pet_mobile/services/mac_bridge_client.dart';
import 'package:pocket_pet_mobile/services/native_bridge.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';
import 'package:pocket_pet_mobile/theme/direction_a_theme.dart';
import 'package:pocket_pet_mobile/widgets/quick_setup_sheet.dart';

class _MockTransport implements MacBridgeTransport {
  _MockTransport(this.onRequest);

  final Future<BridgeHttpResponse> Function(
    String method,
    Uri uri,
    Map<String, String>? headers,
    String? body,
  ) onRequest;

  @override
  Future<BridgeHttpResponse> request({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    String? body,
    Duration timeout = const Duration(seconds: 6),
  }) =>
      onRequest(method, uri, headers, body);

  @override
  Future<BridgeWebSocketSession> connectWebSocket({
    required Uri uri,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 6),
  }) {
    throw UnimplementedError();
  }
}

SettingsViewData _baseViewData({
  bool isDesktop = true,
  MacBridgeConfig? bridgeConfig,
  MacBridgeConnectionState connectionState =
      MacBridgeConnectionState.disconnected,
  Future<({bool ok, String message})> Function()? onAutoDiscoverLocalBridge,
  Future<void> Function(MacBridgeConfig config)? onSaveMacBridgeConfig,
  Future<List<BridgeIntegrationItem>?> Function()? onFetchBridgeIntegrations,
  Future<List<BridgeIntegrationItem>?> Function(String target)?
      onApplyBridgeIntegration,
  Future<BridgePairingDetails?> Function()? onFetchPairingDetails,
  Future<BridgeQuickstartResult> Function({bool installService})?
      onRunBridgeQuickstart,
  AiModelConfig aiModelConfig = const AiModelConfig(),
  Future<({bool ok, String message})> Function(
    AiModelConfig config, {
    bool clearApiKey,
  })? onSaveAiModelConfig,
  Future<List<DiscoveredAiProvider>> Function()? onDiscoverAiProviders,
}) {
  return SettingsViewData(
    snapshot: createInitialSnapshot(1700000000000),
    iosLiveActivityEnabled: false,
    hapticsEnabled: true,
    capabilities: NativeDeviceCapabilities(
      platform: isDesktop ? 'macos' : 'android',
      hasShizukuInstalled: false,
      providerAuthority: isDesktop ? 'local' : 'content://com.pocketpet.provider',
      iosLiveActivitySupported: false,
      macBridgeConfigured: bridgeConfig != null,
    ),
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
      success: false,
      channel: 'unsupported',
      outputPath: '',
      message: '',
    ),
    isDesktopMode: isDesktop,
    macBridgeConfig: bridgeConfig,
    macBridgeConnectionState: connectionState,
    onAutoDiscoverLocalBridge: onAutoDiscoverLocalBridge,
    onSaveMacBridgeConfig: onSaveMacBridgeConfig,
    onFetchBridgeIntegrations: onFetchBridgeIntegrations,
    onApplyBridgeIntegration: onApplyBridgeIntegration,
    onFetchPairingDetails: onFetchPairingDetails,
    onRunBridgeQuickstart: onRunBridgeQuickstart,
    aiModelConfig: aiModelConfig,
    onSaveAiModelConfig: onSaveAiModelConfig,
    onDiscoverAiProviders: onDiscoverAiProviders,
  );
}

void main() {
  group('开箱即用简化配置流程端到端单测与组件验收', () {
    test('AiModelClient.discoverLocalProviders 自动发现本机 Ollama 模型并过滤 embedding',
        () async {
      final transport = _MockTransport((method, uri, headers, body) async {
        if (uri.port == 11434 && uri.path == '/api/tags') {
          return BridgeHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'models': [
                {'name': 'bge-m3:latest'},
                {'name': 'llama3.2:3b'},
                {'name': 'qwen2.5:7b'},
              ],
            }),
          );
        }
        throw Exception('Connection refused');
      });
      final client = AiModelClient(transport: transport);
      final providers = await client.discoverLocalProviders();
      expect(providers, hasLength(1));
      expect(providers.first.id, 'ollama');
      expect(providers.first.models, ['llama3.2:3b', 'qwen2.5:7b']);
      expect(providers.first.recommendedModel, 'qwen2.5:7b');
      expect(providers.first.requiresApiKey, isFalse);
    });

    test('MacBridgeClient 正确解析 fetchPairingDetails(含 qrMatrix) 与 runQuickstart',
        () async {
      final transport = _MockTransport((method, uri, headers, body) async {
        if (method == 'GET' && uri.path == '/v1/pairing') {
          return BridgeHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'pairingUri':
                  'pocketpet://pair?bridgeId=mac-1&url=http%3A%2F%2F192.168.1.9%3A18765&token=pp_test',
              'payload': {
                'bridgeId': 'mac-1',
                'lanUrl': 'http://192.168.1.9:18765',
                'tailscaleUrl': 'http://100.64.0.9:18765',
              },
              'qrMatrix': {
                'size': 3,
                'rows': ['101', '010', '101'],
              },
            }),
          );
        }
        if (method == 'POST' && uri.path == '/v1/quickstart') {
          final req = jsonDecode(body ?? '{}') as Map<String, dynamic>;
          expect(req['applyDetectedIntegrations'], isTrue);
          expect(req['installService'], isTrue);
          return BridgeHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'ok': true,
              'aiAutoConfigured': true,
              'steps': ['已安全接入本机 1 个 AI 工具（codex）', '已启用开机静默自启（launchd）'],
              'integrations': [
                {
                  'id': 'codex',
                  'name': 'Codex CLI',
                  'description': '接入 config.toml',
                  'configPath': '~/.codex/config.toml',
                  'configured': true,
                  'installed': true,
                  'autoConfigurable': true,
                  'format': 'toml',
                  'snippetPreview': '[mcp_servers.pocket-pet-bridge]',
                },
              ],
              'aiConfig': {
                'baseUrl': 'http://127.0.0.1:11434/v1',
                'model': 'qwen3:8b',
                'apiKeyConfigured': false,
                'llmReady': true,
              },
            }),
          );
        }
        return const BridgeHttpResponse(statusCode: 404, body: '{}');
      });

      final client = MacBridgeClient(transport: transport);
      // 通过 probe 预热 activeBaseUrl，或直接写入 config
      await client.probe(
        const MacBridgeConfig(
          baseUrl: 'http://127.0.0.1:18765',
          bearerToken: 'pp_test',
        ),
      );
      // 模拟已配置状态（connect 在无 WS 时会保留 _config）
      await client.connect(
        const MacBridgeConfig(
          baseUrl: 'http://127.0.0.1:18765',
          bearerToken: 'pp_test',
        ),
      );

      final pairing = await client.fetchPairingDetails();
      expect(pairing, isNotNull);
      expect(pairing!.lanUrl, 'http://192.168.1.9:18765');
      expect(pairing.qrMatrix?.isValid, isTrue);
      expect(pairing.qrMatrix?.size, 3);

      final qs = await client.runQuickstart(installService: true);
      expect(qs.ok, isTrue);
      expect(qs.aiAutoConfigured, isTrue);
      expect(qs.integrations.single.installed, isTrue);
      expect(qs.aiConfig?.model, 'qwen3:8b');
      await client.dispose();
    });

    testWidgets('QuickSetupSheet 桌面端一键全部就绪串联启动连接器、接入已装工具并支持展开内嵌二维码', (
      tester,
    ) async {
      var autoDiscoverCalled = false;
      var quickstartInstallService = false;
      final notifier = ValueNotifier<SettingsViewData>(
        _baseViewData(
          isDesktop: true,
          connectionState: MacBridgeConnectionState.disconnected,
          onAutoDiscoverLocalBridge: () async {
            autoDiscoverCalled = true;
            return (ok: true, message: '已自动启动并连接本机桌面连接器');
          },
          onRunBridgeQuickstart: ({bool installService = false}) async {
            quickstartInstallService = installService;
            return const BridgeQuickstartResult(
              ok: true,
              message: '已安全接入本机 1 个 AI 工具（claude）',
              steps: ['已安全接入本机 1 个 AI 工具（claude）'],
              integrations: [
                BridgeIntegrationItem(
                  id: 'claude',
                  name: 'Claude Code',
                  description: 'Hooks + MCP',
                  configPath: '~/.claude/settings.json',
                  configured: true,
                  installed: true,
                  autoConfigurable: true,
                  format: 'json',
                  snippetPreview: '{}',
                ),
              ],
              pairing: BridgePairingDetails(
                bridgeId: 'mac-qs',
                lanUrl: 'http://192.168.1.8:18765',
                pairingUri:
                    'pocketpet://pair?url=http%3A%2F%2F192.168.1.8%3A18765&token=pp_qs',
                qrMatrix: PairingQrMatrix(
                  size: 5,
                  rows: ['11111', '10001', '10101', '10001', '11111'],
                ),
              ),
            );
          },
          onDiscoverAiProviders: () async => const [
            DiscoveredAiProvider(
              id: 'ollama',
              label: '本地 Ollama',
              baseUrl: 'http://127.0.0.1:11434/v1',
              models: ['qwen2.5:7b'],
              recommendedModel: 'qwen2.5:7b',
              requiresApiKey: false,
              source: 'local_service',
              hint: '检测到本机 Ollama',
            ),
          ],
        ),
      );
      addTearDown(notifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: QuickSetupSheet(dataListenable: notifier),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 识别到本机 Ollama 免 Key 模型
      expect(find.byKey(const ValueKey('quick_setup_enable_local_ai')),
          findsOneWidget);

      // 勾选同时启用开机自启，点击「一键全部就绪」
      await tester.tap(
        find.byKey(const ValueKey('quick_setup_install_service_switch')),
      );
      await tester.pump();

      await tester.ensureVisible(
        find.byKey(const ValueKey('quick_setup_run_all_button')),
      );
      await tester.tap(find.byKey(const ValueKey('quick_setup_run_all_button')));
      await tester.pumpAndSettle();

      expect(autoDiscoverCalled, isTrue);
      expect(quickstartInstallService, isTrue);
      expect(find.byKey(const ValueKey('quick_setup_feedback_box')),
          findsOneWidget);
      expect(find.textContaining('claude'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MacBridgeSettingsPage 桌面端展示内嵌扫码二维码、已装工具智能分组与 detected 一键接入', (
      tester,
    ) async {
      String? lastAppliedTarget;
      final notifier = ValueNotifier<SettingsViewData>(
        _baseViewData(
          isDesktop: true,
          bridgeConfig: const MacBridgeConfig(
            baseUrl: 'http://127.0.0.1:18765',
            bearerToken: 'pp_desktop_ui',
          ),
          connectionState: MacBridgeConnectionState.connected,
          onFetchPairingDetails: () async => const BridgePairingDetails(
            bridgeId: 'mac-qr',
            lanUrl: 'http://192.168.1.50:18765',
            pairingUri:
                'pocketpet://pair?url=http%3A%2F%2F192.168.1.50%3A18765&token=pp_desktop_ui',
            qrMatrix: PairingQrMatrix(
              size: 5,
              rows: ['11111', '10001', '10101', '10001', '11111'],
            ),
          ),
          onFetchBridgeIntegrations: () async => const [
            BridgeIntegrationItem(
              id: 'claude',
              name: 'Claude Code',
              description: 'Hooks + MCP',
              configPath: '~/.claude/settings.json',
              configured: false,
              installed: true,
              autoConfigurable: true,
              format: 'json',
              snippetPreview: '{}',
            ),
            BridgeIntegrationItem(
              id: 'windsurf',
              name: 'Windsurf',
              description: 'Windsurf MCP',
              configPath: '~/.codeium/windsurf/mcp_config.json',
              configured: false,
              installed: false,
              autoConfigurable: true,
              format: 'json',
              snippetPreview: '{}',
            ),
          ],
          onApplyBridgeIntegration: (target) async {
            lastAppliedTarget = target;
            return const [
              BridgeIntegrationItem(
                id: 'claude',
                name: 'Claude Code',
                description: 'Hooks + MCP',
                configPath: '~/.claude/settings.json',
                configured: true,
                installed: true,
                autoConfigurable: true,
                format: 'json',
                snippetPreview: '{}',
              ),
              BridgeIntegrationItem(
                id: 'windsurf',
                name: 'Windsurf',
                description: 'Windsurf MCP',
                configPath: '~/.codeium/windsurf/mcp_config.json',
                configured: false,
                installed: false,
                autoConfigurable: true,
                format: 'json',
                snippetPreview: '{}',
              ),
            ];
          },
        ),
      );
      addTearDown(notifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: MacBridgeSettingsPage(dataListenable: notifier),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 展开内嵌手机扫码配对二维码卡片
      await tester.tap(find.byKey(const ValueKey('mac_bridge_toggle_qr_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('desktop_pairing_qr_card')), findsOneWidget);
      expect(find.byKey(const ValueKey('desktop_pairing_qr_canvas')), findsOneWidget);

      // 2. 已安装工具默认可见，未安装工具默认折叠，点击「接入已装」调用 target='detected'
      expect(find.text('Claude Code'), findsOneWidget);
      expect(find.text('Windsurf'), findsNothing);
      expect(
        find.byKey(const ValueKey('mac_bridge_toggle_other_integrations')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('mac_bridge_apply_detected_integrations')),
      );
      await tester.tap(
        find.byKey(const ValueKey('mac_bridge_apply_detected_integrations')),
      );
      await tester.pumpAndSettle();
      expect(lastAppliedTarget, 'detected');

      // 3. 展开「查看其他 1 个兼容工具」后可见 Windsurf
      await tester.ensureVisible(
        find.byKey(const ValueKey('mac_bridge_toggle_other_integrations')),
      );
      await tester.tap(
        find.byKey(const ValueKey('mac_bridge_toggle_other_integrations')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Windsurf'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MacBridgeSettingsPage 手机端自动识别剪贴板配对码并一键直连', (tester) async {
      MacBridgeConfig? savedConfig;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{
            'text':
                'pocketpet://pair?bridgeId=mac-99&url=http%3A%2F%2F192.168.1.22%3A18765&token=pp_clip_ok',
          };
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final notifier = ValueNotifier<SettingsViewData>(
        _baseViewData(
          isDesktop: false,
          connectionState: MacBridgeConnectionState.disconnected,
          onSaveMacBridgeConfig: (cfg) async {
            savedConfig = cfg;
          },
        ),
      );
      addTearDown(notifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: MacBridgeSettingsPage(dataListenable: notifier),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final quickBtn =
          find.byKey(const ValueKey('mac_bridge_clipboard_quick_pair_button'));
      expect(quickBtn, findsOneWidget);
      await tester.tap(quickBtn);
      await tester.pumpAndSettle();

      expect(savedConfig?.baseUrl, 'http://192.168.1.22:18765');
      expect(savedConfig?.bearerToken, 'pp_clip_ok');
      expect(tester.takeException(), isNull);
    });

    testWidgets('AiModelSettingsPage 自动探测本机 Ollama 模型并支持一键免 Key 启用', (
      tester,
    ) async {
      AiModelConfig? savedCfg;
      final notifier = ValueNotifier<SettingsViewData>(
        _baseViewData(
          isDesktop: true,
          onDiscoverAiProviders: () async => const [
            DiscoveredAiProvider(
              id: 'ollama',
              label: '本地 Ollama',
              baseUrl: 'http://127.0.0.1:11434/v1',
              models: ['qwen2.5:7b'],
              recommendedModel: 'qwen2.5:7b',
              requiresApiKey: false,
              source: 'local_service',
              hint: '检测到本机 Ollama（1 个模型），免 API Key 一键直连',
            ),
          ],
          onSaveAiModelConfig: (cfg, {bool clearApiKey = false}) async {
            savedCfg = cfg;
            return (ok: true, message: '已启用本地 Ollama (${cfg.model})');
          },
        ),
      );
      addTearDown(notifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: AiModelSettingsPage(dataListenable: notifier),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final chip =
          find.byKey(const ValueKey('ai_discovered_ollama_qwen2.5:7b'));
      expect(chip, findsOneWidget);
      await tester.tap(chip);
      await tester.pumpAndSettle();

      expect(savedCfg?.baseUrl, 'http://127.0.0.1:11434/v1');
      expect(savedCfg?.model, 'qwen2.5:7b');
      expect(savedCfg?.apiKey, isEmpty);
      expect(savedCfg?.enabled, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
