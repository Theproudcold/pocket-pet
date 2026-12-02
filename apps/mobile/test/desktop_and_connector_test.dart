import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/main.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/screens/decision_inbox_sheet.dart';
import 'package:pocket_pet_mobile/screens/settings/ai_model_settings_page.dart';
import 'package:pocket_pet_mobile/screens/settings/mac_bridge_settings_page.dart';
import 'package:pocket_pet_mobile/screens/settings/settings_widgets.dart';
import 'package:pocket_pet_mobile/services/ai_model_client.dart';
import 'package:pocket_pet_mobile/services/desktop_pet_controller.dart';
import 'package:pocket_pet_mobile/services/desktop_pet_overlay_bridge.dart';
import 'package:pocket_pet_mobile/services/mac_bridge_client.dart';
import 'package:pocket_pet_mobile/services/native_bridge.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';
import 'package:pocket_pet_mobile/services/pet_autonomy_engine.dart';
import 'package:pocket_pet_mobile/theme/direction_a_theme.dart';
import 'package:pocket_pet_mobile/widgets/desktop_pet_overlay.dart';
import 'package:pocket_pet_mobile/widgets/desktop_pet_window_app.dart';
import 'package:pocket_pet_mobile/widgets/pet_ceramic_painter.dart';
import 'package:pocket_pet_mobile/widgets/pet_drag_motion.dart';
import 'package:pocket_pet_mobile/widgets/pet_roam_motion.dart';
import 'package:pocket_pet_mobile/widgets/pet_stage_view.dart';
import 'package:pocket_pet_mobile/widgets/pet_teleport_portal.dart';

class _DesktopFakeWsSession implements BridgeWebSocketSession {
  final StreamController<String> _incoming =
      StreamController<String>.broadcast();
  final Completer<void> _done = Completer<void>();
  final List<String> sent = [];

  void push(Map<String, dynamic> event) => _incoming.add(jsonEncode(event));

  @override
  Stream<String> get messages => _incoming.stream;

  @override
  Future<void> get done => _done.future;

  @override
  void send(String data) => sent.add(data);

  @override
  Future<void> close() async {
    if (!_done.isCompleted) _done.complete();
    await _incoming.close();
  }
}

class _DesktopConnectorTransport implements MacBridgeTransport {
  final List<({String method, String path, String? body})> calls = [];
  final _DesktopFakeWsSession socket = _DesktopFakeWsSession();
  bool windsurfApplied = false;
  bool serviceInstalled = false;

  @override
  Future<BridgeWebSocketSession> connectWebSocket({
    required Uri uri,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 6),
  }) async =>
      socket;

  @override
  Future<BridgeHttpResponse> request({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    String? body,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    calls.add((method: method, path: uri.path, body: body));
    if (uri.path == '/v1/integrations') {
      return BridgeHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'integrations': _buildIntegrations(),
        }),
      );
    }
    if (method == 'POST' && uri.path == '/v1/integrations/apply') {
      windsurfApplied = true;
      return BridgeHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'ok': true,
          'integrations': _buildIntegrations(),
        }),
      );
    }
    if (method == 'POST' && uri.path == '/v1/service/install') {
      serviceInstalled = true;
      return BridgeHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'ok': true,
          'message': '已启用开机常驻守护',
          'status': {
            'platform': 'darwin',
            'manager': 'launchd',
            'label': 'com.pocketpet.mac-bridge',
            'configPath': '/Users/demo/Library/LaunchAgents/com.pocketpet.mac-bridge.plist',
            'installed': true,
            'running': true,
          },
        }),
      );
    }
    if (method == 'POST' && uri.path == '/v1/service/uninstall') {
      serviceInstalled = false;
      return BridgeHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'ok': true,
          'message': '已移除开机自启守护',
          'status': {
            'platform': 'darwin',
            'manager': 'launchd',
            'label': 'com.pocketpet.mac-bridge',
            'configPath': '/Users/demo/Library/LaunchAgents/com.pocketpet.mac-bridge.plist',
            'installed': false,
            'running': false,
          },
        }),
      );
    }
    if (method == 'PUT' && uri.path == '/v1/pet/snapshot') {
      return BridgeHttpResponse(
        statusCode: 200,
        body: jsonEncode({'ok': true, 'accepted': true}),
      );
    }
    if (method == 'GET' && uri.path == '/v1/pet/snapshot') {
      final snap = createInitialSnapshot(1700009999000);
      return BridgeHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'ok': true,
          'record': {
            'snapshot': snap.toJson(),
            'updatedAt': 1700009999000,
            'source': 'mobile_app',
            'revision': 3,
          },
        }),
      );
    }
    if (uri.path == '/v1/diagnostics') {
      return BridgeHttpResponse(
        statusCode: 200,
        body: jsonEncode({
          'bridgeId': 'mac-m10',
          'platform': 'darwin',
          'uptimeSec': 420,
          'connectedClients': 2,
          'activeAgentCount': 1,
          'pendingDecisionCount': 1,
          'recentResolutionCount': 3,
          'recorderBackend': 'ffmpeg_avfoundation',
          'canCaptureMacMic': true,
          'sttProvider': 'cloud',
          'silentSubtitleOnly': true,
          'llmConfigured': false,
          'cloudSttConfigured': false,
          'mlxWhisperAvailable': false,
          'hasPetSnapshot': true,
          'petSnapshotRevision': 3,
          'agentIntegrations': {
            'claudeConfigured': true,
            'codexConfigured': true,
            'cursorConfigured': false,
            'windsurfConfigured': true,
            'opencodeConfigured': true,
            'antigravityConfigured': true,
            'deepseekHarnessConfigured': true,
            't3SyncActive': true,
          },
          'serviceStatus': {
            'platform': 'darwin',
            'manager': 'launchd',
            'label': 'com.pocketpet.mac-bridge',
            'configPath': '/Users/demo/Library/LaunchAgents/com.pocketpet.mac-bridge.plist',
            'installed': serviceInstalled,
            'running': serviceInstalled,
          },
        }),
      );
    }
    return const BridgeHttpResponse(statusCode: 200, body: '{"ok":true}');
  }

  List<Map<String, dynamic>> _buildIntegrations() => [
        {
          'id': 'claude',
          'name': 'Claude Code',
          'description': 'PreToolUse Hook + MCP',
          'configPath': '~/.claude/settings.json',
          'configured': true,
          'autoConfigurable': true,
          'format': 'json',
          'snippetPreview': '{}',
        },
        {
          'id': 'windsurf',
          'name': 'Windsurf',
          'description': 'Windsurf MCP 配置',
          'configPath': '~/.codeium/windsurf/mcp_config.json',
          'configured': windsurfApplied,
          'autoConfigurable': true,
          'format': 'json',
          'snippetPreview': '{}',
        },
      ];
}

void main() {
  group('M10 桌面版与全平台桌面连接器协议与界面验收', () {
    test('MacBridgeClient 支持 AI 工具接入管理、开机自启控制、跨端宠物快照同步与扩展诊断解析', () async {
      final transport = _DesktopConnectorTransport();
      final events = <MacBridgeEvent>[];
      final client = MacBridgeClient(
        transport: transport,
        onEvent: events.add,
      );
      addTearDown(client.dispose);

      const cfg = MacBridgeConfig(
        baseUrl: 'http://127.0.0.1:18765',
        bearerToken: 'pp_m10_token',
      );
      await client.connect(cfg);
      expect(client.consoleUrl, 'http://127.0.0.1:18765/console');

      // 1. 拉取并一键应用 AI 工具接入
      final beforeInts = await client.fetchIntegrations();
      expect(beforeInts, hasLength(2));
      expect(beforeInts![1].configured, isFalse);

      final afterInts = await client.applyIntegration('windsurf');
      expect(afterInts, hasLength(2));
      expect(afterInts![1].configured, isTrue);

      // 2. 安装与卸载开机常驻服务
      final installed = await client.installDesktopService();
      expect(installed.ok, isTrue);
      expect(installed.status?.installed, isTrue);
      expect(installed.status?.running, isTrue);

      final diag = await client.fetchDiagnostics();
      expect(diag, isNotNull);
      expect(diag!.platform, 'darwin');
      expect(diag.windsurfConfigured, isTrue);
      expect(diag.opencodeConfigured, isTrue);
      expect(diag.antigravityConfigured, isTrue);
      expect(diag.deepseekHarnessConfigured, isTrue);
      expect(diag.t3SyncActive, isTrue);
      expect(diag.configuredAgentsSummary, contains('Antigravity'));
      expect(diag.configuredAgentsSummary, contains('DeepSeek Harness'));
      expect(diag.configuredAgentsSummary, contains('T3 Code'));
      expect(diag.petSnapshotRevision, 3);
      expect(diag.serviceStatus?.installed, isTrue);

      final removed = await client.uninstallDesktopService();
      expect(removed.ok, isTrue);
      expect(removed.status?.installed, isFalse);

      // 3. 宠物快照 WS 推送、HTTP 同步与 WS 下行接收（含 deviceId 透传）
      final snap = createInitialSnapshot(1700008888000);
      final wsPushed = await client.syncPetSnapshot(
        snap,
        source: 'macos',
        deviceId: 'macos-dev-01',
      );
      expect(wsPushed, isTrue);
      expect(transport.socket.sent.last, contains('pet.sync_snapshot'));
      expect(transport.socket.sent.last, contains('macos-dev-01'));

      final httpPushed = await client.syncPetSnapshot(
        snap,
        source: 'macos',
        deviceId: 'macos-dev-01',
        preferHttp: true,
      );
      expect(httpPushed, isTrue);
      expect(
        transport.calls.any((c) => c.method == 'PUT' && c.path == '/v1/pet/snapshot'),
        isTrue,
      );

      final fetched = await client.fetchRemotePetSnapshot();
      expect(fetched, isNotNull);
      expect(fetched!.revision, 3);
      expect(fetched.source, 'mobile_app');

      transport.socket.push({
        'type': 'pet.snapshot',
        'record': {
          'snapshot': snap.toJson(),
          'updatedAt': 1700008888000,
          'source': 'windows',
          'deviceId': 'windows-dev-02',
          'revision': 4,
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final snapEvents = events.whereType<MacBridgePetSnapshotEvent>().toList();
      expect(snapEvents, hasLength(1));
      expect(snapEvents.first.record.deviceId, 'windows-dev-02');
      expect(snapEvents.first.record.source, 'windows');
    });

    testWidgets(
      'macOS 宽屏工作台启用左侧导航轨与伴工侧栏、支持透明无边框自由桌宠切换且设置页按平台裁剪',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (tester) async {
        tester.view.physicalSize = const Size(1040, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(const PocketPetApp());
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.byKey(const ValueKey('desktop_navigation_rail')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('desktop_companion_sidebar')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('tab_living_room')), findsNothing);

        // 切到设置页：桌面端应展示自由桌宠全套开关与缩放档位，隐藏手机端背屏/手环入口
        await tester.tap(find.byKey(const ValueKey('desktop_nav_settings')));
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          find.byKey(const ValueKey('switch_desktop_mini_mode')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('switch_desktop_always_on_top')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('switch_desktop_pet_roaming')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('switch_desktop_pet_follow_cursor')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('switch_desktop_close_to_pet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('desktop_pet_scale_large')),
          findsOneWidget,
        );
        expect(find.text('桌面连接器'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('settings_rear_screen_entry')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('settings_xiaomi_band_entry')),
          findsNothing,
        );

        // 切回客厅并切入透明无边框自由桌宠模式，验证切为纯透明桌宠视图
        await tester.tap(find.byKey(const ValueKey('desktop_nav_living_room')));
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tap(
          find.byKey(const ValueKey('desktop_toggle_mini_mode')),
        );
        await tester.pump(const Duration(milliseconds: 120));

        expect(
          find.byKey(const ValueKey('desktop_pet_overlay')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('desktop_navigation_rail')),
          findsNothing,
        );
        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
        expect(scaffold.backgroundColor, Colors.transparent);

        // 鼠标悬停到桌宠主体后浮现底部快捷胶囊，点击「工作台」恢复宽屏工作台
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(
          tester.getCenter(
            find.byKey(const ValueKey('desktop_pet_drag_surface')),
          ),
        );
        await tester.pump(const Duration(milliseconds: 180));

        await tester.tap(
          find.byKey(const ValueKey('desktop_expand_workbench_button')),
        );
        await tester.pump(const Duration(milliseconds: 120));
        expect(
          find.byKey(const ValueKey('desktop_navigation_rail')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    group('真正 QQ 宠物 · 自由桌宠漫步引擎与无边框浮窗验收', () {
      test('DesktopPetPreferences 编解码往返与缩放档位钳位正确', () {
        const prefs = DesktopPetPreferences(
          roamingEnabled: false,
          roamingStyle: DesktopRoamingStyle.dockStroll,
          followCursor: false,
          petScale: 1.22,
          petAlwaysOnTop: false,
          closeWorkbenchToPet: false,
          showIdleWhispers: false,
        );
        final restored = DesktopPetPreferences.fromJson(prefs.toJson());
        expect(restored, prefs);
        expect(restored.scalePreset, DesktopPetScalePreset.large);
        expect(
          DesktopPetPreferences.fromJson(const {'petScale': 0.5}).scalePreset,
          DesktopPetScalePreset.small,
        );
        expect(
          DesktopPetPreferences.fromJson(const {'petScale': 9.9}).scalePreset,
          DesktopPetScalePreset.large,
        );
      });

      test('DesktopPetRoamPlanner 全屏巡游、贴底漫步、步进与四角锚点始终落在安全区', () {
        const screen = DesktopScreenRect(
          x: -1920,
          y: 0,
          width: 1920,
          height: 1040,
        );
        const winSize = Size(296, 332);
        final range = DesktopPetRoamPlanner.playableOriginRange(
          windowSize: winSize,
          screenVisibleFrame: screen,
        );
        final rng = math.Random(42);

        // 1. 副屏负坐标下全屏自由巡游航点均处于有效范围
        var cur = const Offset(-600, 120);
        for (var i = 0; i < 20; i++) {
          final next = DesktopPetRoamPlanner.pickNextWaypoint(
            currentOrigin: cur,
            windowSize: winSize,
            screenVisibleFrame: screen,
            style: DesktopRoamingStyle.freeScreen,
            random: rng,
          );
          expect(next.dx, inInclusiveRange(range.minX, range.maxX));
          expect(next.dy, inInclusiveRange(range.minY, range.maxY));
          cur = next;
        }

        // 2. 贴底漫步保持 Y 坐标紧贴 Dock 底部基线
        final dockNext = DesktopPetRoamPlanner.pickNextWaypoint(
          currentOrigin: const Offset(-400, 500),
          windowSize: winSize,
          screenVisibleFrame: screen,
          style: DesktopRoamingStyle.dockStroll,
          random: rng,
        );
        expect(dockNext.dx, inInclusiveRange(range.minX, range.maxX));
        expect(dockNext.dy, closeTo(range.minY + 14.0, 0.5));

        // 3. 步进向目标移动不越界且准确抵达
        final step1 = DesktopPetRoamPlanner.stepToward(
          currentOrigin: const Offset(0, 0),
          targetOrigin: const Offset(100, 0),
          speedPxPerSec: 68.0,
          dtSec: 0.05,
        );
        expect(step1.arrived, isFalse);
        expect(step1.facingRight, isTrue);
        expect(step1.nextOrigin.dx, closeTo(3.4, 0.05));

        final arrived = DesktopPetRoamPlanner.stepToward(
          currentOrigin: const Offset(98, 0),
          targetOrigin: const Offset(100, 0),
          speedPxPerSec: 68.0,
          dtSec: 0.05,
        );
        expect(arrived.arrived, isTrue);
        expect(arrived.nextOrigin, const Offset(100, 0));

        // 4. 五个屏幕锚点相对位置关系正确
        final tl = DesktopPetRoamPlanner.computeAnchorOrigin(
          anchor: 'top_left',
          windowSize: winSize,
          screenVisibleFrame: screen,
        );
        final br = DesktopPetRoamPlanner.computeAnchorOrigin(
          anchor: 'bottom_right',
          windowSize: winSize,
          screenVisibleFrame: screen,
        );
        final center = DesktopPetRoamPlanner.computeAnchorOrigin(
          anchor: 'center',
          windowSize: winSize,
          screenVisibleFrame: screen,
        );
        expect(tl.dx, lessThan(center.dx));
        expect(center.dx, lessThan(br.dx));
        expect(tl.dy, greaterThan(br.dy));

        // 5. 情境自主小插曲优先响应饥饿/虚弱/脏污且不修改原始快照（显式传入时段保证跨时区确定性）
        final baseSnap = createInitialSnapshot(1700000000000);
        final hungrySnap = baseSnap.copyWith(
          stats: baseSnap.stats.copyWith(hunger: 20),
        );
        final beat = DesktopPetRoamPlanner.pickIdleAutonomyBeat(
          hungrySnap,
          0,
          hourOfDay: 14,
        );
        expect(beat.whisper, contains('咕咕'));
        // 深夜时段同样能稳定生成有效小插曲并在多轮采样中覆盖饥饿提示，不受宿主时区影响
        final lateNightWhispers = [
          for (var s = 0; s < 30; s++)
            DesktopPetRoamPlanner.pickIdleAutonomyBeat(
              hungrySnap,
              s,
              hourOfDay: 4,
            ).whisper,
        ];
        expect(
          lateNightWhispers.any((w) => w.contains('咕咕')),
          isTrue,
        );
        expect(hungrySnap.stats.hunger, 20);
      });

      testWidgets('DesktopPetOverlayView 严守高危长按 1s 与极高危禁直批红线，并支持拖拽与右键菜单', (
        tester,
      ) async {
        DecisionResolution? resolved;
        var openedInbox = false;
        var dragStarted = false;
        var contextMenuOpened = false;
        List<Rect> reportedHits = const [];

        PendingDecision makeDecision(DecisionRiskLevel risk) => PendingDecision(
              decisionId: 'dec_${risk.wireValue}',
              source: 'Claude Code',
              kind: DecisionKind.approval,
              riskLevel: risk,
              title: '${risk.wireValue} 决策测试',
              summary: '验证桌面浮宠安全红线',
              createdAt: 1700000000000,
              expiresAt: 1700003600000,
            );

        Future<void> pumpWithDecision(PendingDecision? decision) async {
          final base = createInitialSnapshot(1700000000000);
          final snap = base.copyWith(
            pendingDecisions: decision == null ? const [] : [decision],
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: buildDirectionATheme(),
              home: SizedBox(
                width: 296,
                height: 332,
                child: DesktopPetOverlayView(
                  snapshot: snap,
                  preferences: const DesktopPetPreferences(),
                  alwaysOnTop: true,
                  nativeHovering: true,
                  isDragging: false,
                  dragTiltRadians: 0,
                  isWalking: false,
                  walkPhase: 0,
                  externalLookOffset: Offset.zero,
                  onTapSettled: (_) {},
                  onComboMilestone: (_) {},
                  onComboEnd: (_) {},
                  onCareAction: (_) {},
                  onResolveDecision: (_, res) => resolved = res,
                  onOpenInbox: () => openedInbox = true,
                  onOpenVoice: () {},
                  onToggleRoaming: () {},
                  onExpandWorkbench: () {},
                  onRequestContextMenu: () => contextMenuOpened = true,
                  onDragStart: () => dragStarted = true,
                  onDragEnd: () {},
                  onHitRegionsChanged: (rects) => reportedHits = rects,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 260));
        }

        // 1. 高危决策：单击不能直接批准，必须长按满 1000ms 才确认
        await pumpWithDecision(makeDecision(DecisionRiskLevel.high));
        expect(find.byKey(const ValueKey('desktop_pet_decision_approve')), findsNothing);
        final highBtn = find.byKey(const ValueKey('desktop_pet_decision_high_hold'));
        expect(highBtn, findsOneWidget);

        await tester.tap(highBtn);
        await tester.pump(const Duration(milliseconds: 200));
        expect(resolved, isNull);

        final holdGesture = await tester.startGesture(tester.getCenter(highBtn));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(resolved, isNull);
        await tester.pump(const Duration(milliseconds: 550));
        await holdGesture.up();
        await tester.pump();
        expect(resolved?.outcome, 'approved');
        expect(resolved?.resolvedFrom, 'mac');
        expect(reportedHits, isNotEmpty);

        // 2. 极高危决策：严禁任何直批按钮，只能跳转工作台审阅 Diff
        resolved = null;
        await pumpWithDecision(makeDecision(DecisionRiskLevel.critical));
        expect(find.byKey(const ValueKey('desktop_pet_decision_approve')), findsNothing);
        expect(find.byKey(const ValueKey('desktop_pet_decision_high_hold')), findsNothing);
        await tester.tap(
          find.byKey(const ValueKey('desktop_pet_decision_critical_review')),
        );
        await tester.pump();
        expect(openedInbox, isTrue);

        // 3. 拖拽宠物触发原生拖拽回调，右键点击触发原生 QQ 宠物菜单
        await pumpWithDecision(null);
        await tester.drag(
          find.byKey(const ValueKey('desktop_pet_drag_surface')),
          const Offset(42, -18),
        );
        await tester.pump();
        expect(dragStarted, isTrue);

        await tester.tap(
          find.byKey(const ValueKey('desktop_pet_drag_surface')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pump();
        expect(contextMenuOpened, isTrue);
        expect(tester.takeException(), isNull);
      });

      test('PetAutonomyEngine 全端随机动作引擎：阶段/状态加权、防连撞且零状态污染', () {
        final base = createInitialSnapshot(1700000000000);
        final rng = math.Random(2026);

        // 1. 雏蛋阶段仅挑选蛋形态适配动作
        final eggSnap = base.copyWith(
          pet: base.pet.copyWith(stage: PetStage.egg),
        );
        final eggIds = <String>{};
        final recent = <String>[];
        for (var i = 0; i < 10; i++) {
          final act = PetAutonomyEngine.pickNext(
            snapshot: eggSnap,
            random: rng,
            recentIds: recent,
          );
          expect(act.id.startsWith('egg_'), isTrue);
          if (recent.isNotEmpty) {
            expect(act.id, isNot(recent.last));
          }
          eggIds.add(act.id);
          recent.add(act.id);
          if (recent.length > 3) recent.removeAt(0);
        }
        expect(eggIds.length, greaterThanOrEqualTo(3));

        // 2. 生病态仅挑选轻柔关怀动作，不触发欢脱舞步
        final sickSnap = base.copyWith(
          stats: base.stats.copyWith(isSick: true, health: 25),
        );
        for (var i = 0; i < 8; i++) {
          final act = PetAutonomyEngine.pickNext(
            snapshot: sickSnap,
            random: rng,
          );
          expect(act.id.startsWith('sick_'), isTrue);
        }
        expect(sickSnap.stats.health, 25);

        // 3. 完整表演目录覆盖所有新增随机动作并支持防重复随机点播
        for (final key in const [
          'yawn',
          'doze',
          'sneeze',
          'hum',
          'flutter',
          'look_around',
          'wander',
          'ponder',
          'nuzzle',
          'twirl',
        ]) {
          expect(PetAutonomyEngine.findById(key), isNotNull);
        }
        final firstTrick = PetAutonomyEngine.pickRandomTrick(random: rng);
        final secondTrick = PetAutonomyEngine.pickRandomTrick(
          random: rng,
          recentIds: [firstTrick.id],
        );
        expect(secondTrick.id, isNot(firstTrick.id));
      });

      testWidgets('PetStageView 完整演绎新增随机动作（打盹/哼歌/喷嚏/悬空/东张西望/踱步/沉思/撒娇/转圈）无异常', (
        tester,
      ) async {
        var seq = 0;
        for (final action in const [
          PetReactionKind.yawn,
          PetReactionKind.doze,
          PetReactionKind.sneeze,
          PetReactionKind.hum,
          PetReactionKind.flutter,
          PetReactionKind.lookAround,
          PetReactionKind.wander,
          PetReactionKind.ponder,
          PetReactionKind.nuzzle,
          PetReactionKind.twirl,
        ]) {
          seq++;
          await tester.pumpWidget(
            MaterialApp(
              theme: buildDirectionATheme(),
              home: Scaffold(
                body: Center(
                  child: PetStageView(
                    expression: PetMoodExpression.idle,
                    stage: PetStage.adult,
                    size: 200,
                    fxTrigger: PetFxTrigger(
                      kind: PetFxKind.tap,
                      id: seq,
                      reaction: action,
                      caption: '测试_${action.name}',
                      showFxOverlay: false,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 220));
          await tester.pump(const Duration(milliseconds: 900));
          expect(tester.takeException(), isNull);
        }
      });

      testWidgets(
        'Android 移动端客厅自动触发自主随机动作，且设置页提供「自主随机动作」开关',
        variant: TargetPlatformVariant.only(TargetPlatform.android),
        (tester) async {
          tester.view.physicalSize = const Size(412, 915);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(const PocketPetApp());
          await tester.pump(const Duration(milliseconds: 200));

          // 停留在移动端客厅超过随机动作最大冷却期（14s），验证自动飘出随机动作轻浮标且零异常
          await tester.pump(const Duration(seconds: 15));
          await tester.pump(const Duration(milliseconds: 180));
          expect(tester.takeException(), isNull);

          // 切换到设置 Tab，验证移动端也能开关「自主随机动作」
          await tester.tap(find.byKey(const ValueKey('tab_settings')));
          await tester.pump(const Duration(milliseconds: 120));
          final toggle = find.byKey(const ValueKey('switch_pet_random_actions'));
          expect(toggle, findsOneWidget);
          await tester.tap(toggle);
          await tester.pump(const Duration(milliseconds: 120));
          expect(tester.takeException(), isNull);
        },
      );
    });

    testWidgets('DecisionInboxSheet 在桌面端拍板时 resolvedFrom 正确标记为 mac', (
      tester,
    ) async {
      DecisionResolution? captured;
      final decision = PendingDecision(
        decisionId: 'dec-mac-resolve',
        source: 'Codex',
        kind: DecisionKind.approval,
        riskLevel: DecisionRiskLevel.low,
        title: '桌面直接批准测试',
        summary: '校验桌面端来源标识',
        createdAt: 1700000000000,
        expiresAt: 1700003600000,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildDirectionATheme(),
          home: Scaffold(
            body: DecisionInboxSheet(
              embedded: true,
              resolvedFromSource: 'mac',
              pendingDecisions: [decision],
              history: const [],
              onResolve: (_, res) => captured = res,
              onInjectDemo: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('确认执行'));
      await tester.pump();
      expect(captured?.resolvedFrom, 'mac');
      expect(captured?.outcome, 'approved');
    });

    testWidgets('MacBridgeSettingsPage 支持桌面一键探测、Web 控制台、AI 工具一键接入与开机自启控制', (
      tester,
    ) async {
      var consoleOpened = false;
      var appliedTarget = '';
      var serviceInstalled = false;
      final snap = createInitialSnapshot(1700000000000);
      final notifier = ValueNotifier<SettingsViewData>(
        SettingsViewData(
          snapshot: snap,
          iosLiveActivityEnabled: false,
          hapticsEnabled: true,
          capabilities: const NativeDeviceCapabilities(
            platform: 'macos',
            hasShizukuInstalled: false,
            providerAuthority: 'local',
            iosLiveActivitySupported: false,
            macBridgeConfigured: true,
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
          isDesktopMode: true,
          macBridgeConfig: const MacBridgeConfig(
            baseUrl: 'http://127.0.0.1:18765',
            bearerToken: 'pp_ui_test',
          ),
          macBridgeConnectionState: MacBridgeConnectionState.connected,
          onOpenBridgeConsole: () async {
            consoleOpened = true;
            return true;
          },
          onSyncPetSnapshotNow: () async => (ok: true, message: '快照已同步'),
          onFetchBridgeIntegrations: () async => const [
            BridgeIntegrationItem(
              id: 'opencode',
              name: 'OpenCode',
              description: '接入 opencode.json',
              configPath: '~/.config/opencode/opencode.json',
              configured: false,
              autoConfigurable: true,
              format: 'json',
              snippetPreview: '{}',
            ),
          ],
          onApplyBridgeIntegration: (target) async {
            appliedTarget = target;
            return const [
              BridgeIntegrationItem(
                id: 'opencode',
                name: 'OpenCode',
                description: '接入 opencode.json',
                configPath: '~/.config/opencode/opencode.json',
                configured: true,
                autoConfigurable: true,
                format: 'json',
                snippetPreview: '{}',
              ),
            ];
          },
          onInstallDesktopService: () async {
            serviceInstalled = true;
            return (
              ok: true,
              message: '已启用开机自启',
              status: const BridgeServiceStatus(
                platform: 'darwin',
                manager: 'launchd',
                label: 'com.pocketpet.mac-bridge',
                configPath: '~/Library/LaunchAgents/com.pocketpet.mac-bridge.plist',
                installed: true,
                running: true,
              ),
            );
          },
          onUninstallDesktopService: () async => (
            ok: true,
            message: '已移除',
            status: null,
          ),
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
      await tester.pump();

      expect(find.text('桌面连接器'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('mac_bridge_open_console_button')));
      await tester.pump();
      expect(consoleOpened, isTrue);

      await tester.tap(find.byKey(const ValueKey('mac_bridge_load_integrations_button')));
      await tester.pumpAndSettle();
      expect(find.text('OpenCode'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('mac_bridge_apply_opencode')));
      await tester.pumpAndSettle();
      expect(appliedTarget, 'opencode');
      expect(find.text('已接入'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('mac_bridge_service_install_btn')),
        120,
      );
      await tester.tap(find.byKey(const ValueKey('mac_bridge_service_install_btn')));
      await tester.pumpAndSettle();
      expect(serviceInstalled, isTrue);
      expect(tester.takeException(), isNull);
    });

    group('桌宠传送门瞬移特效与时序编排验收', () {
      test('TeleportPortalTimeline 方向解算、三档画布几何安全区与两幕穿门运动学准确', () {
        // 1. 起点与目标点方向解算：目标在左开左门，目标在右开右门，无坐标时按锚点兜底
        expect(
          TeleportPortalTimeline.resolveDepartSide(
            anchor: 'top_left',
            currentOrigin: const Offset(1100, 100),
            targetOrigin: const Offset(40, 620),
          ),
          -1.0,
        );
        expect(
          TeleportPortalTimeline.resolveDepartSide(
            anchor: 'top_right',
            currentOrigin: const Offset(80, 120),
            targetOrigin: const Offset(1120, 620),
          ),
          1.0,
        );
        expect(
          TeleportPortalTimeline.resolveDepartSide(anchor: 'bottom_left'),
          -1.0,
        );
        expect(
          TeleportPortalTimeline.resolveDepartSide(anchor: 'bottom_right'),
          1.0,
        );

        // 2. 三档体型下传送门均严守透明窗口画布边界（零边缘裁切）
        for (final preset in DesktopPetScalePreset.values) {
          final geom = TeleportPortalTimeline.computeGeometry(
            canvasSize: preset.windowSize,
            petSize: preset.petStageSize,
          );
          final halfW = preset.windowSize.width * 0.5;
          expect(geom.offsetX + geom.radiusX, lessThan(halfW - 10.0));
          expect(geom.radiusY, lessThan(preset.windowSize.height * 0.4));
        }

        // 3. 出发第一幕：开门蓄力 -> 跃入门洞并激活门缝裁剪 -> 彻底进入隐身并闭合
        final geom = TeleportPortalTimeline.computeGeometry(
          canvasSize: DesktopPetScalePreset.medium.windowSize,
          petSize: DesktopPetScalePreset.medium.petStageSize,
        );
        final opening = TeleportPortalTimeline.evaluate(
          state: const DesktopPetTeleportState(
            phase: DesktopPetTeleportPhase.departing,
            progress: 0.22,
            portalSide: 1.0,
            targetAnchor: 'top_right',
          ),
          petSize: DesktopPetScalePreset.medium.petStageSize,
          portalOffsetX: geom.offsetX,
          portalRadiusX: geom.radiusX,
        );
        expect(opening.portalVisible, isTrue);
        expect(opening.portalOpenY, greaterThan(0.7));
        expect(opening.petOpacity, 1.0);
        expect(opening.clipActive, isFalse);
        expect(opening.lookOverride?.dx, greaterThan(0));

        final entering = TeleportPortalTimeline.evaluate(
          state: const DesktopPetTeleportState(
            phase: DesktopPetTeleportPhase.departing,
            progress: 0.55,
            portalSide: 1.0,
            targetAnchor: 'top_right',
          ),
          petSize: DesktopPetScalePreset.medium.petStageSize,
          portalOffsetX: geom.offsetX,
          portalRadiusX: geom.radiusX,
        );
        expect(entering.portalVisible, isTrue);
        expect(entering.clipActive, isTrue);
        expect(entering.petOffset.dx, greaterThan(20.0));
        expect(entering.rippleProgress, greaterThan(0.0));

        final vanished = TeleportPortalTimeline.evaluate(
          state: const DesktopPetTeleportState(
            phase: DesktopPetTeleportPhase.departing,
            progress: 0.90,
            portalSide: 1.0,
            targetAnchor: 'top_right',
          ),
          petSize: DesktopPetScalePreset.medium.petStageSize,
          portalOffsetX: geom.offsetX,
          portalRadiusX: geom.radiusX,
        );
        expect(vanished.petOpacity, 0.0);
        expect(vanished.portalOpenX, lessThan(0.5));

        final departDone = TeleportPortalTimeline.evaluate(
          state: const DesktopPetTeleportState(
            phase: DesktopPetTeleportPhase.departing,
            progress: 1.0,
            portalSide: 1.0,
            targetAnchor: 'top_right',
          ),
          petSize: DesktopPetScalePreset.medium.petStageSize,
          portalOffsetX: geom.offsetX,
          portalRadiusX: geom.radiusX,
        );
        expect(departDone.portalVisible, isFalse);
        expect(departDone.petOpacity, 0.0);

        // 4. 抵达第二幕：门后隐身 -> 从左侧出口门向右跃出 -> 稳落中心并闭合传送门
        final emerging = TeleportPortalTimeline.evaluate(
          state: const DesktopPetTeleportState(
            phase: DesktopPetTeleportPhase.arriving,
            progress: 0.42,
            portalSide: -1.0,
            targetAnchor: 'top_right',
          ),
          petSize: DesktopPetScalePreset.medium.petStageSize,
          portalOffsetX: geom.offsetX,
          portalRadiusX: geom.radiusX,
        );
        expect(emerging.portalVisible, isTrue);
        expect(emerging.clipActive, isTrue);
        expect(emerging.petOffset.dx, lessThan(0));
        expect(emerging.petOpacity, greaterThan(0.5));

        final arrived = TeleportPortalTimeline.evaluate(
          state: const DesktopPetTeleportState(
            phase: DesktopPetTeleportPhase.arriving,
            progress: 1.0,
            portalSide: -1.0,
            targetAnchor: 'top_right',
          ),
          petSize: DesktopPetScalePreset.medium.petStageSize,
          portalOffsetX: geom.offsetX,
          portalRadiusX: geom.radiusX,
        );
        expect(arrived.portalVisible, isFalse);
        expect(arrived.clipActive, isFalse);
        expect(arrived.petOffset, Offset.zero);
        expect(arrived.petOpacity, 1.0);
      });

      testWidgets('DesktopPetOverlayView 传送门穿门期间渲染三明治图层并屏蔽悬停栏与拖拽', (
        tester,
      ) async {
        var dragStarted = false;
        final snap = createInitialSnapshot(1700000000000);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildDirectionATheme(),
            home: SizedBox(
              width: 296,
              height: 332,
              child: DesktopPetOverlayView(
                snapshot: snap,
                preferences: const DesktopPetPreferences(),
                alwaysOnTop: true,
                nativeHovering: true,
                isDragging: false,
                dragTiltRadians: 0,
                isWalking: false,
                walkPhase: 0,
                externalLookOffset: Offset.zero,
                teleportState: const DesktopPetTeleportState(
                  phase: DesktopPetTeleportPhase.departing,
                  progress: 0.54,
                  portalSide: -1.0,
                  targetAnchor: 'top_left',
                ),
                whisperMessage: '瞬移期间应隐去气泡',
                onTapSettled: (_) {},
                onComboMilestone: (_) {},
                onComboEnd: (_) {},
                onCareAction: (_) {},
                onResolveDecision: (_, _) {},
                onOpenInbox: () {},
                onOpenVoice: () {},
                onToggleRoaming: () {},
                onExpandWorkbench: () {},
                onRequestContextMenu: () {},
                onDragStart: () => dragStarted = true,
                onDragEnd: () {},
                onHitRegionsChanged: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('pet_teleport_portal_stage')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('pet_teleport_portal_back')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('pet_teleport_portal_clip')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('pet_teleport_portal_front')),
          findsOneWidget,
        );
        // 瞬移穿门期间气泡自动收起，避免空窗漂浮气泡
        expect(
          find.byKey(const ValueKey('desktop_pet_speech_bubble')),
          findsNothing,
        );
        // 瞬移穿门期间拖拽手势被屏蔽
        await tester.drag(
          find.byKey(const ValueKey('desktop_pet_drag_surface')),
          const Offset(36, 0),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(dragStarted, isFalse);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        'macOS 桌宠收到 pet_teleport 指令后先在宠物面前开传送门进入，再无痕迁窗并从出口门跃出',
        variant: TargetPlatformVariant.only(TargetPlatform.macOS),
        (tester) async {
          const channel = MethodChannel('com.pocketpet/native_bridge');
          final teleportCalls = <Map<String, dynamic>>[];

          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, (call) async {
                if (call.method == 'getDesktopScreenMetrics') {
                  return <String, dynamic>{
                    'windowX': 1120.0,
                    'windowY': 40.0,
                    'windowW': 296.0,
                    'windowH': 332.0,
                    'screenX': 0.0,
                    'screenY': 0.0,
                    'screenW': 1440.0,
                    'screenH': 900.0,
                    'screens': const <Map<String, dynamic>>[],
                  };
                }
                if (call.method == 'teleportDesktopPet') {
                  final raw = call.arguments as Map<dynamic, dynamic>;
                  teleportCalls.add(
                    raw.map((k, v) => MapEntry(k.toString(), v)),
                  );
                  return true;
                }
                if (call.method == 'setDesktopWindowMode' ||
                    call.method == 'setDesktopAlwaysOnTop' ||
                    call.method == 'setDesktopPetScale' ||
                    call.method == 'playLinearHaptic' ||
                    call.method == 'playSoundCue') {
                  return true;
                }
                return null;
              });
          addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(channel, null);
          });

          tester.view.physicalSize = const Size(1040, 720);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(const PocketPetApp());
          await tester.pump(const Duration(milliseconds: 120));

          // 先切入透明自由桌宠模式
          await tester.tap(
            find.byKey(const ValueKey('desktop_toggle_mini_mode')),
          );
          await tester.pump(const Duration(milliseconds: 120));
          expect(
            find.byKey(const ValueKey('desktop_pet_overlay')),
            findsOneWidget,
          );

          // 模拟 macOS 原生右键菜单派发「瞬移到左上角」指令
          final encoded = const StandardMethodCodec().encodeMethodCall(
            const MethodCall('onDesktopCommand', {
              'command': 'pet_teleport:top_left',
            }),
          );
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(channel.name, encoded, (_) {});
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          // 第一幕进行中：宠物面前已开启传送门，顶部待拍板卡片临时隐去，且尚未移动原生窗口
          expect(
            find.byKey(const ValueKey('pet_teleport_portal_back')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('pet_teleport_portal_front')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('desktop_pet_decision_bubble')),
            findsNothing,
          );
          expect(teleportCalls, isEmpty);

          // 推进出发动画完成并跨越幕间窗口迁位
          await tester.pump(const Duration(milliseconds: 780));
          await tester.pump(const Duration(milliseconds: 60));
          expect(teleportCalls, hasLength(1));
          expect(teleportCalls.first['anchor'], 'top_left');
          expect(teleportCalls.first['animated'], isFalse);

          // 第二幕进行中：新位置出口传送门展开
          await tester.pump(const Duration(milliseconds: 280));
          expect(
            find.byKey(const ValueKey('pet_teleport_portal_front')),
            findsOneWidget,
          );

          // 推进抵达演出彻底结束：传送门闭合消失，未处理的高危待拍板气泡自动恢复显示
          await tester.pump(const Duration(milliseconds: 700));
          await tester.pump(const Duration(milliseconds: 260));
          expect(
            find.byKey(const ValueKey('pet_teleport_portal_front')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('desktop_pet_decision_bubble')),
            findsOneWidget,
          );

          // 处理完待拍板后再瞬移，落地后展示传送门抵达轻语
          await tester.tap(
            find.byKey(const ValueKey('desktop_pet_decision_deny')),
          );
          await tester.pump(const Duration(milliseconds: 260));

          final encodedArrive = const StandardMethodCodec().encodeMethodCall(
            const MethodCall('onDesktopCommand', {
              'command': 'pet_teleport_arrive:bottom_right',
            }),
          );
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(channel.name, encodedArrive, (_) {});
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(
            find.byKey(const ValueKey('pet_teleport_portal_front')),
            findsOneWidget,
          );
          await tester.pump(const Duration(milliseconds: 700));
          await tester.pump(const Duration(milliseconds: 260));
          expect(
            find.byKey(const ValueKey('pet_teleport_portal_front')),
            findsNothing,
          );
          expect(find.textContaining('穿过传送门来到右下角'), findsOneWidget);

          // 中途切回完整工作台时，正在开启的传送门必须干净取消且不触发后台瞬移
          final encoded2 = const StandardMethodCodec().encodeMethodCall(
            const MethodCall('onDesktopCommand', {
              'command': 'pet_teleport:center',
            }),
          );
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(channel.name, encoded2, (_) {});
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 180));
          expect(
            find.byKey(const ValueKey('pet_teleport_portal_front')),
            findsOneWidget,
          );

          final backToStandard = const StandardMethodCodec().encodeMethodCall(
            const MethodCall('onDesktopCommand', {
              'command': 'window_mode_standard',
            }),
          );
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(channel.name, backToStandard, (_) {});
          await tester.pump(const Duration(milliseconds: 1200));
          expect(teleportCalls, hasLength(1));
          expect(tester.takeException(), isNull);
        },
      );
    });

    group('宠物大小平滑过渡动画与窗口缩放时序验收', () {
      test('DesktopPetScaleTransition 起止连续、柔和回弹且扩缩窗前后脚底锚点 0px 跳变', () {
        final smallBottom = DesktopPetScaleTransition
            .nominalBottomSpaceForPreset(DesktopPetScalePreset.small);
        final mediumBottom = DesktopPetScaleTransition
            .nominalBottomSpaceForPreset(DesktopPetScalePreset.medium);
        final largeBottom = DesktopPetScaleTransition
            .nominalBottomSpaceForPreset(DesktopPetScalePreset.large);

        // 1. 三档标称窗口内的底部距离保持合理且稳定
        expect(smallBottom, closeTo(76.64, 0.2));
        expect(mediumBottom, closeTo(79.28, 0.2));
        expect(largeBottom, closeTo(81.48, 0.2));

        // 2. 放大过渡（small -> large）：起点零跳变、中段轻过冲与果冻微拉伸、终点精确落定
        final startFrame = DesktopPetScaleTransition.evaluate(
          fromSize: DesktopPetScalePreset.small.petStageSize,
          toSize: DesktopPetScalePreset.large.petStageSize,
          fromBottomSpace: smallBottom,
          toBottomSpace: largeBottom,
          progress: 0.0,
        );
        expect(startFrame.isAnimating, isTrue);
        expect(startFrame.visualSize, DesktopPetScalePreset.small.petStageSize);
        expect(startFrame.bottomSpace, smallBottom);
        expect(startFrame.stretchX, 1.0);
        expect(startFrame.stretchY, 1.0);
        expect(startFrame.haloOpacity, 0.0);

        // 模拟放大第 0 帧：窗口已扩为 large 尺寸，但宠物视觉底边距底边仍精确等于 smallBottom
        final expandedStartRect = DesktopPetScaleTransition.resolvePetRect(
          canvasSize: DesktopPetScalePreset.large.windowSize,
          petSize: startFrame.visualSize,
          bottomSpace: startFrame.bottomSpace,
        );
        expect(
          DesktopPetScalePreset.large.windowSize.height -
              expandedStartRect.bottom,
          closeTo(smallBottom, 0.01),
        );
        expect(
          expandedStartRect.center.dx,
          closeTo(DesktopPetScalePreset.large.windowSize.width * 0.5, 0.01),
        );

        final earlyFrame = DesktopPetScaleTransition.evaluate(
          fromSize: DesktopPetScalePreset.small.petStageSize,
          toSize: DesktopPetScalePreset.large.petStageSize,
          fromBottomSpace: smallBottom,
          toBottomSpace: largeBottom,
          progress: 0.2,
        );
        expect(
          earlyFrame.visualSize,
          greaterThan(DesktopPetScalePreset.small.petStageSize),
        );
        expect(earlyFrame.stretchY, greaterThan(1.0));
        expect(earlyFrame.stretchX, lessThan(1.0));
        expect(earlyFrame.haloOpacity, greaterThan(0.0));
        expect(earlyFrame.haloOpacity, lessThanOrEqualTo(0.24));

        final overshootFrame = DesktopPetScaleTransition.evaluate(
          fromSize: DesktopPetScalePreset.small.petStageSize,
          toSize: DesktopPetScalePreset.large.petStageSize,
          fromBottomSpace: smallBottom,
          toBottomSpace: largeBottom,
          progress: 0.52,
        );
        expect(
          overshootFrame.visualSize,
          greaterThan(DesktopPetScalePreset.large.petStageSize),
        );

        final endFrame = DesktopPetScaleTransition.evaluate(
          fromSize: DesktopPetScalePreset.small.petStageSize,
          toSize: DesktopPetScalePreset.large.petStageSize,
          fromBottomSpace: smallBottom,
          toBottomSpace: largeBottom,
          progress: 1.0,
        );
        expect(endFrame.isAnimating, isFalse);
        expect(endFrame.visualSize, DesktopPetScalePreset.large.petStageSize);
        expect(endFrame.bottomSpace, largeBottom);
        expect(endFrame.stretchX, 1.0);
        expect(endFrame.stretchY, 1.0);
        expect(endFrame.haloOpacity, 0.0);

        // 3. 缩小过渡（large -> small）：中段柔和压扁收拢，终点仍精确落定于 smallBottom
        final shrinkMid = DesktopPetScaleTransition.evaluate(
          fromSize: DesktopPetScalePreset.large.petStageSize,
          toSize: DesktopPetScalePreset.small.petStageSize,
          fromBottomSpace: largeBottom,
          toBottomSpace: smallBottom,
          progress: 0.2,
        );
        expect(
          shrinkMid.visualSize,
          lessThan(DesktopPetScalePreset.large.petStageSize),
        );
        expect(shrinkMid.stretchX, greaterThan(1.0));
        expect(shrinkMid.stretchY, lessThan(1.0));

        // 模拟缩小结束瞬间：在大窗里已停在 smallBottom，收窗后坐标误差为 0px
        final shrinkDoneInLargeWin = DesktopPetScaleTransition.resolvePetRect(
          canvasSize: DesktopPetScalePreset.large.windowSize,
          petSize: DesktopPetScalePreset.small.petStageSize,
          bottomSpace: smallBottom,
        );
        final settledInSmallWin = DesktopPetScaleTransition.resolvePetRect(
          canvasSize: DesktopPetScalePreset.small.windowSize,
          petSize: DesktopPetScalePreset.small.petStageSize,
          bottomSpace: smallBottom,
        );
        expect(
          DesktopPetScalePreset.large.windowSize.height -
              shrinkDoneInLargeWin.bottom,
          closeTo(
            DesktopPetScalePreset.small.windowSize.height -
                settledInSmallWin.bottom,
            0.01,
          ),
        );
      });

      testWidgets(
        'DesktopPetOverlayView 切换体型播放底部锚定弹性过渡并支持中途打断无缝衔接',
        (tester) async {
          final snap = createInitialSnapshot(1700000000000);
          final completedPresets = <DesktopPetScalePreset>[];

          Future<void> pumpPreset(DesktopPetScalePreset preset) async {
            await tester.pumpWidget(
              MaterialApp(
                theme: buildDirectionATheme(),
                home: SizedBox(
                  width: 336,
                  height: 376,
                  child: DesktopPetOverlayView(
                    snapshot: snap,
                    preferences: DesktopPetPreferences(petScale: preset.scale),
                    alwaysOnTop: true,
                    nativeHovering: false,
                    isDragging: false,
                    dragTiltRadians: 0,
                    isWalking: false,
                    walkPhase: 0,
                    externalLookOffset: Offset.zero,
                    onTapSettled: (_) {},
                    onComboMilestone: (_) {},
                    onComboEnd: (_) {},
                    onCareAction: (_) {},
                    onResolveDecision: (_, _) {},
                    onOpenInbox: () {},
                    onOpenVoice: () {},
                    onToggleRoaming: () {},
                    onExpandWorkbench: () {},
                    onRequestContextMenu: () {},
                    onDragStart: () {},
                    onDragEnd: () {},
                    onHitRegionsChanged: (_) {},
                    onScaleTransitionComplete: completedPresets.add,
                  ),
                ),
              ),
            );
          }

          double readScaleY() {
            final t = tester.widget<Transform>(
              find.byKey(const ValueKey('desktop_pet_scale_transform')),
            );
            return t.transform.storage[5];
          }

          // 1. 初始标准体型处于静止态（scale == 1.0，无光环）
          await pumpPreset(DesktopPetScalePreset.medium);
          await tester.pump();
          expect(readScaleY(), closeTo(1.0, 0.001));
          expect(
            find.byKey(const ValueKey('desktop_pet_scale_halo')),
            findsNothing,
          );

          // 2. 切换至大只：第 0 帧从旧尺寸比例平滑起步（绝不瞬间跳成 1.0）
          await pumpPreset(DesktopPetScalePreset.large);
          expect(
            readScaleY(),
            closeTo(
              DesktopPetScalePreset.medium.petStageSize /
                  DesktopPetScalePreset.large.petStageSize,
              0.01,
            ),
          );

          // 中段呈现弹性拉伸与暖琥珀呼吸光环
          await tester.pump(const Duration(milliseconds: 140));
          expect(
            find.byKey(const ValueKey('desktop_pet_scale_halo')),
            findsOneWidget,
          );
          final midScale = readScaleY();
          expect(midScale, greaterThan(0.85));

          // 中途反转切换至小巧：从当前尺寸平滑反缩，不跳帧、不报错
          await pumpPreset(DesktopPetScalePreset.small);
          await tester.pump(const Duration(milliseconds: 160));
          expect(
            find.byKey(const ValueKey('desktop_pet_scale_halo')),
            findsOneWidget,
          );
          expect(completedPresets, isEmpty);

          // 推进至动画完全落定：缩放归 1.0，光环消散并回传最终落定档位
          await tester.pump(const Duration(milliseconds: 320));
          await tester.pump();
          expect(readScaleY(), closeTo(1.0, 0.001));
          expect(
            find.byKey(const ValueKey('desktop_pet_scale_halo')),
            findsNothing,
          );
          expect(completedPresets, [DesktopPetScalePreset.small]);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'macOS 桌宠切换大小时遵守「放大立即扩窗、缩小待动画落定后再静默缩窗」时序',
        variant: TargetPlatformVariant.only(TargetPlatform.macOS),
        (tester) async {
          const channel = MethodChannel('com.pocketpet/native_bridge');
          final scaleCalls = <double>[];

          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, (call) async {
                if (call.method == 'setDesktopPetScale') {
                  final raw = call.arguments as Map<dynamic, dynamic>;
                  scaleCalls.add((raw['scale'] as num).toDouble());
                  return true;
                }
                if (call.method == 'setDesktopWindowMode' ||
                    call.method == 'setDesktopAlwaysOnTop' ||
                    call.method == 'playLinearHaptic' ||
                    call.method == 'playSoundCue') {
                  return true;
                }
                return null;
              });
          addTearDown(() {
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                .setMockMethodCallHandler(channel, null);
          });

          tester.view.physicalSize = const Size(1040, 720);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(const PocketPetApp());
          await tester.pump(const Duration(milliseconds: 120));

          // 切入透明无边框桌宠模式（初始默认标准 1.0）
          await tester.tap(
            find.byKey(const ValueKey('desktop_toggle_mini_mode')),
          );
          await tester.pump(const Duration(milliseconds: 120));
          scaleCalls.clear();

          Future<void> dispatchScaleCommand(String rawScale) async {
            final encoded = const StandardMethodCodec().encodeMethodCall(
              MethodCall('onDesktopCommand', {'command': 'pet_scale:$rawScale'}),
            );
            await TestDefaultBinaryMessengerBinding
                .instance
                .defaultBinaryMessenger
                .handlePlatformMessage(channel.name, encoded, (_) {});
          }

          // 1. 标准 -> 大只（放大）：必须立刻扩窗，避免动画被小窗口裁切
          await dispatchScaleCommand('1.22');
          await tester.pump();
          expect(scaleCalls, [1.22]);

          await tester.pump(const Duration(milliseconds: 150));
          expect(
            find.byKey(const ValueKey('desktop_pet_scale_halo')),
            findsOneWidget,
          );
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pump();

          // 2. 大只 -> 小巧（缩小）：动画期间暂不缩窗，待过渡动画落定后静默收窗
          await dispatchScaleCommand('0.82');
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(scaleCalls, [1.22]);
          expect(
            find.byKey(const ValueKey('desktop_pet_scale_halo')),
            findsOneWidget,
          );

          await tester.pump(const Duration(milliseconds: 280));
          await tester.pump();
          expect(scaleCalls, [1.22, 0.82]);

          // 3. 再次放大至标准后立即缩小再中途反切回标准：挂起的缩窗应被取消，绝不误发缩窗
          await dispatchScaleCommand('1.0');
          await tester.pump();
          expect(scaleCalls, [1.22, 0.82, 1.0]);
          await tester.pump(const Duration(milliseconds: 460));

          await dispatchScaleCommand('0.82');
          await tester.pump(const Duration(milliseconds: 120));
          await dispatchScaleCommand('1.0');
          await tester.pump(const Duration(milliseconds: 700));
          expect(scaleCalls, [1.22, 0.82, 1.0]);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('PetStageView 成长阶段变化时对 stageScale 平滑过渡无异常', (tester) async {
        Future<void> pumpStage(PetStage stage) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildDirectionATheme(),
              home: Scaffold(
                body: Center(
                  child: PetStageView(
                    expression: PetMoodExpression.idle,
                    stage: stage,
                    size: 200,
                  ),
                ),
              ),
            ),
          );
        }

        await pumpStage(PetStage.egg);
        await tester.pump();
        await pumpStage(PetStage.adult);
        await tester.pump(const Duration(milliseconds: 140));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      });
    });

    group('桌宠与客厅拖拽物理动效与落地回弹验收', () {
      test('PetDragMotionController 覆盖拎起拉伸、二维钟摆、剧烈甩动眩晕与 Q 弹落地完整生命周期', () {
        final ctrl = PetDragMotionController();
        expect(ctrl.isActive, isFalse);
        expect(ctrl.frame.rotation, 0.0);

        // 1. 拎起瞬间：向上弹性抬升、纵向拉长、脚底起升涟漪、悬空柔影缩小淡化
        ctrl.beginDrag();
        PetDragMotionFrame frame = ctrl.frame;
        for (var i = 0; i < 8; i++) {
          frame = ctrl.step(0.016);
        }
        expect(frame.isActive, isTrue);
        expect(frame.isDragging, isTrue);
        expect(frame.offsetY, lessThan(-4.0));
        expect(frame.scaleY, greaterThan(1.03));
        expect(frame.scaleX, lessThan(0.98));
        expect(frame.pickupRipple, greaterThan(0.0));
        expect(frame.shadowScale, lessThan(0.95));
        expect(frame.shadowOpacity, lessThan(0.9));
        expect(frame.expressionTier, PetDragExpressionTier.lifted);
        expect(frame.faceOverride, PetFaceOverride.wow);

        // 2. 向右高速拖行：顶部锚定钟摆顺时针摆动、水平反向滞后、风痕浮现并切换迎风表情
        for (var i = 0; i < 12; i++) {
          ctrl.updateTelemetry(velocity: const Offset(24.0, -4.0));
          frame = ctrl.step(0.016);
        }
        expect(frame.rotation, greaterThan(0.14));
        expect(frame.offsetX, lessThan(-2.0));
        expect(frame.windIntensity, greaterThan(0.4));
        expect(frame.expressionTier, PetDragExpressionTier.breezy);
        expect(frame.faceOverride, PetFaceOverride.shy);
        expect(frame.lookOverride?.dx ?? 0, greaterThan(1.5));

        // 3. 向上快提比向下快压更显纵向拉长
        final upCtrl = PetDragMotionController()..beginDrag();
        final downCtrl = PetDragMotionController()..beginDrag();
        PetDragMotionFrame upFrame = upCtrl.frame;
        PetDragMotionFrame downFrame = downCtrl.frame;
        for (var i = 0; i < 12; i++) {
          upCtrl.updateTelemetry(velocity: const Offset(0.0, -24.0));
          downCtrl.updateTelemetry(velocity: const Offset(0.0, 24.0));
          upFrame = upCtrl.step(0.016);
          downFrame = downCtrl.step(0.016);
        }
        expect(upFrame.scaleY, greaterThan(downFrame.scaleY + 0.04));

        // 4. 剧烈左右折返甩动触发眩晕双旋涡眼
        final shakeCtrl = PetDragMotionController()..beginDrag();
        PetDragMotionFrame shakeFrame = shakeCtrl.frame;
        for (var i = 0; i < 10; i++) {
          final vx = i.isEven ? 28.0 : -28.0;
          shakeCtrl.updateTelemetry(velocity: Offset(vx, 0.0));
          shakeFrame = shakeCtrl.step(0.016);
          shakeFrame = shakeCtrl.step(0.016);
        }
        expect(shakeFrame.shakeIntensity, greaterThanOrEqualTo(0.85));
        expect(shakeFrame.expressionTier, PetDragExpressionTier.dizzy);
        expect(shakeFrame.faceOverride, PetFaceOverride.dizzy);

        // 5. 温和拖拽后松手落地：产生 Q 弹压扁回弹、落地涟漪与笑眼，并最终彻底收敛停止
        final dropCtrl = PetDragMotionController()..beginDrag();
        for (var i = 0; i < 12; i++) {
          dropCtrl.updateTelemetry(velocity: const Offset(8.0, 0.0));
          dropCtrl.step(0.016);
        }
        dropCtrl.endDrag();
        var sawSquash = false;
        var sawLandingRipple = false;
        var sawLandedFace = false;
        PetDragMotionFrame settleFrame = dropCtrl.frame;
        for (var i = 0; i < 90; i++) {
          settleFrame = dropCtrl.step(0.016);
          if (settleFrame.scaleX > 1.02 && settleFrame.scaleY < 0.98) {
            sawSquash = true;
          }
          if (settleFrame.landingRipple > 0.05) {
            sawLandingRipple = true;
          }
          if (settleFrame.expressionTier == PetDragExpressionTier.landed) {
            sawLandedFace = true;
          }
          if (!settleFrame.isActive) break;
        }
        expect(sawSquash, isTrue);
        expect(sawLandingRipple, isTrue);
        expect(sawLandedFace, isTrue);
        expect(settleFrame.isActive, isFalse);
        expect(settleFrame.rotation, 0.0);
        expect(settleFrame.scaleX, 1.0);
        expect(settleFrame.scaleY, 1.0);

        // 6. 兼容仅传旧版单轴 tiltRadians 而不传 velocity 的调用方
        final legacyCtrl = PetDragMotionController()..beginDrag();
        PetDragMotionFrame legacyFrame = legacyCtrl.frame;
        for (var i = 0; i < 12; i++) {
          legacyCtrl.updateTelemetry(tiltRadians: -0.22);
          legacyFrame = legacyCtrl.step(0.016);
        }
        expect(legacyFrame.rotation, lessThan(-0.12));
      });

      testWidgets('PetStageView 桌面拖拽驱动钟摆动效、脱离柔影、落地收尾与不可见暂停 Ticker', (
        tester,
      ) async {
        Future<void> pumpStage({
          required bool isDragging,
          Offset dragVelocity = Offset.zero,
          double dragTilt = 0.0,
          bool isActive = true,
        }) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildDirectionATheme(),
              home: Scaffold(
                body: Center(
                  child: PetStageView(
                    expression: PetMoodExpression.idle,
                    stage: PetStage.adult,
                    size: 180,
                    transparentCanvas: true,
                    disablePanGestures: true,
                    isDragging: isDragging,
                    dragVelocity: dragVelocity,
                    dragTiltRadians: dragTilt,
                    isActive: isActive,
                  ),
                ),
              ),
            ),
          );
        }

        // 1. 常态静止不挂载拖拽特效层与脱离柔影
        await pumpStage(isDragging: false);
        await tester.pump();
        expect(find.byKey(const ValueKey('pet_drag_motion_fx')), findsNothing);
        expect(
          find.byKey(const ValueKey('pet_drag_detached_shadow')),
          findsNothing,
        );

        // 2. 进入拖拽并持续向右上方高速移动：挂载特效层、脱离柔影与钟摆旋转
        await pumpStage(
          isDragging: true,
          dragVelocity: const Offset(24.0, -8.0),
          dragTilt: 0.24,
        );
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(
          find.byKey(const ValueKey('pet_drag_motion_fx')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('pet_drag_detached_shadow')),
          findsOneWidget,
        );
        final pendulum = tester.widget<Transform>(
          find.byKey(const ValueKey('pet_drag_pendulum_rotate')),
        );
        // Z 轴顺时针旋转角 > 0 时矩阵 [0,1] 元素 sin(angle) > 0
        expect(pendulum.transform.storage[1], greaterThan(0.05));

        // 3. 松手后继续播完落地 Q 弹与缓冲环，随后彻底卸下特效层恢复静止
        await pumpStage(isDragging: false);
        await tester.pump(const Duration(milliseconds: 90));
        expect(
          find.byKey(const ValueKey('pet_drag_motion_fx')),
          findsOneWidget,
        );
        for (var i = 0; i < 70; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(find.byKey(const ValueKey('pet_drag_motion_fx')), findsNothing);
        expect(
          find.byKey(const ValueKey('pet_drag_detached_shadow')),
          findsNothing,
        );

        // 4. 拖拽中切到后台（isActive=false）立刻暂停全部 Ticker，杜绝空转
        await pumpStage(
          isDragging: true,
          dragVelocity: const Offset(16.0, 0.0),
          isActive: false,
        );
        await tester.pump();
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
      });

      testWidgets('PetStageView 客厅原地拖动轻抚呈现暖琥珀丝带轨迹与弹性跟随，松手平滑复位', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildDirectionATheme(),
            home: const Scaffold(
              body: Center(
                child: PetStageView(
                  expression: PetMoodExpression.idle,
                  stage: PetStage.adult,
                  size: 220,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final center = tester.getCenter(find.byType(PetStageView));
        final gesture = await tester.startGesture(center);
        await tester.pump(const Duration(milliseconds: 16));
        await gesture.moveBy(const Offset(20, 0));
        await tester.pump(const Duration(milliseconds: 16));
        await gesture.moveBy(const Offset(24, -4));
        await tester.pump(const Duration(milliseconds: 16));
        await gesture.moveBy(const Offset(16, -2));
        await tester.pump(const Duration(milliseconds: 16));

        expect(
          find.byKey(const ValueKey('pet_local_pan_trail')),
          findsOneWidget,
        );
        final transform = tester.widget<Transform>(
          find.byKey(const ValueKey('pet_drag_motion_transform')),
        );
        expect(transform.transform.storage[12], greaterThan(2.0));

        await gesture.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('pet_local_pan_trail')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('DesktopPetWindowApp 接收原生二维 onDragState 遥测驱动拖拽动效与落定提示', (
        tester,
      ) async {
        const channel = MethodChannel('com.pocketpet/desktop_pet_overlay');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'beginDrag') return true;
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        final bridge = DesktopPetOverlayBridge(channel: channel);
        final initial = DesktopPetOverlayStatePayload(
          snapshot: createInitialSnapshot(1700000000000),
          preferences: const DesktopPetPreferences(),
          alwaysOnTop: true,
        );

        await tester.pumpWidget(
          DesktopPetWindowApp(
            bridge: bridge,
            initialState: initial,
          ),
        );
        await tester.pump();

        Future<void> pushDragState({
          required bool dragging,
          required double tilt,
          required double vx,
          required double vy,
        }) async {
          final encoded = const StandardMethodCodec().encodeMethodCall(
            MethodCall('onDragState', {
              'dragging': dragging,
              'tilt': tilt,
              'vx': vx,
              'vy': vy,
            }),
          );
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(channel.name, encoded, (_) {});
        }

        await pushDragState(dragging: true, tilt: 0.24, vx: 22.0, vy: -9.0);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(
          find.byKey(const ValueKey('pet_drag_motion_fx')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('pet_drag_detached_shadow')),
          findsOneWidget,
        );

        await pushDragState(dragging: false, tilt: 0.0, vx: 0.0, vy: 0.0);
        await tester.pump(const Duration(milliseconds: 80));
        expect(find.textContaining('安家在这里啦'), findsOneWidget);

        for (var i = 0; i < 75; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(find.byKey(const ValueKey('pet_drag_motion_fx')), findsNothing);
        expect(tester.takeException(), isNull);
      });
    });

    group('桌面端 UI 修复与 AI 大模型直连配置验收', () {
      testWidgets(
        '紧凑矮窗（1000×509）下左侧导航栏底栏零裁切溢出、设置页无灰色遮罩且开关统一暖琥珀色，AI 连接入口首屏直达',
        variant: TargetPlatformVariant.only(TargetPlatform.macOS),
        (tester) async {
          // 精确复现用户截图视口尺寸（2000×1075 @2x 扣去标题栏约 1000×509）
          tester.view.physicalSize = const Size(1000, 509);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(const PocketPetApp());
          await tester.pump(const Duration(milliseconds: 120));

          // 1. 左侧导航轨最底部「Web 控制中心」按钮完整落在 509px 视口内，零裁切零溢出
          final consoleBtn = find.byKey(const ValueKey('desktop_open_console'));
          expect(consoleBtn, findsOneWidget);
          final consoleRect = tester.getRect(consoleBtn);
          expect(consoleRect.bottom, lessThanOrEqualTo(509.0));
          expect(tester.takeException(), isNull);

          // 2. 切至设置页：首屏无需滚动即见「AI 连接与协同」（桌面连接器 + AI 大模型）
          await tester.tap(find.byKey(const ValueKey('desktop_nav_settings')));
          await tester.pump(const Duration(milliseconds: 120));

          expect(find.text('AI 连接与协同'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('settings_mac_bridge_entry')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('settings_ai_model_entry')),
            findsOneWidget,
          );
          final aiEntryRect = tester.getRect(
            find.byKey(const ValueKey('settings_ai_model_entry')),
          );
          expect(aiEntryRect.bottom, lessThanOrEqualTo(509.0));

          // 3. 嵌套设置 Navigator 的根路由不带 CupertinoPageRoute 默认深灰 barrierColor
          final modalBarriers = tester.widgetList<ModalBarrier>(
            find.byType(ModalBarrier),
          );
          for (final barrier in modalBarriers) {
            expect(barrier.color, isNot(const Color(0x18000000)));
          }

          // 4. 设置页所有开关统一使用方向 A 唯一暖琥珀强调色，杜绝黑白/琥珀混杂
          final switches = tester.widgetList<SettingsSwitchRow>(
            find.byType(SettingsSwitchRow),
          );
          expect(switches, isNotEmpty);
          for (final row in switches) {
            expect(row.activeColor, DirectionATokens.warmAmber);
          }

          // 5. 点开「AI 大模型」二级页流畅无异常，且支持返回设置
          await tester.tap(find.byKey(const ValueKey('settings_ai_model_entry')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          expect(find.byKey(const ValueKey('ai_base_url_input')), findsOneWidget);
          expect(find.byKey(const ValueKey('ai_model_name_input')), findsOneWidget);
          expect(find.byKey(const ValueKey('ai_api_key_input')), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.tap(find.byKey(const ValueKey('settings_subpage_back')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          expect(tester.takeException(), isNull);
        },
      );

      test('AiModelClient 支持连通自检、json_schema 回退与高危审批红线守卫，且本机 Ollama 免密钥可用', () async {
        // 1. 本地 Ollama 回环地址免 API Key 即就绪，远程接口必须有 Key
        const ollamaCfg = AiModelConfig(
          baseUrl: 'http://127.0.0.1:11434/v1',
          model: 'qwen2.5:7b',
          apiKey: '',
          enabled: true,
        );
        expect(ollamaCfg.isLoopback, isTrue);
        expect(ollamaCfg.isReady, isTrue);

        const remoteNoKey = AiModelConfig(
          baseUrl: 'https://api.deepseek.com/v1',
          model: 'deepseek-chat',
          apiKey: '',
          enabled: true,
        );
        expect(remoteNoKey.isLoopback, isFalse);
        expect(remoteNoKey.isReady, isFalse);

        // 2. 模拟 OpenAI 兼容端点：测试连通 + 首次 json_schema 400 回退普通 JSON + 高危拦截
        var routeCalls = 0;
        final transport = _AiMockTransport(
          onRequest: (method, uri, headers, body) async {
            final map = jsonDecode(body ?? '{}') as Map<String, dynamic>;
            if (uri.host == 'unauthorized.example') {
              return const BridgeHttpResponse(statusCode: 401, body: '{}');
            }
            if ((map['max_tokens'] as int?) == 16) {
              return BridgeHttpResponse(
                statusCode: 200,
                body: jsonEncode({
                  'choices': [
                    {
                      'message': {'content': '已连通'},
                    },
                  ],
                }),
              );
            }
            routeCalls++;
            if (map.containsKey('response_format')) {
              return const BridgeHttpResponse(
                statusCode: 400,
                body: '{"error":"unsupported"}',
              );
            }
            return BridgeHttpResponse(
              statusCode: 200,
              body: jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content':
                          '```json\n{"intent":"decision","action":"approve","decisionId":"dec-high-ai","optionId":null,"note":"执行吧","replyText":"好"}\n```',
                    },
                  },
                ],
              }),
            );
          },
        );
        final client = AiModelClient(transport: transport);

        final okRes = await client.testConnection(ollamaCfg);
        expect(okRes.ok, isTrue);
        expect(okRes.replyPreview, '已连通');

        final badRes = await client.testConnection(
          const AiModelConfig(
            baseUrl: 'https://unauthorized.example/v1',
            model: 'gpt-4o-mini',
            apiKey: 'sk-invalid-test',
            enabled: true,
          ),
        );
        expect(badRes.ok, isFalse);
        expect(badRes.message, contains('401'));

        final routed = await client.routeUtterance(
          config: ollamaCfg,
          utterance: '同意执行',
          petName: '釉丸',
          pendingDecisions: [
            const PendingDecision(
              decisionId: 'dec-high-ai',
              source: 'Claude Code',
              kind: DecisionKind.approval,
              riskLevel: DecisionRiskLevel.high,
              title: '删除测试目录',
              summary: '高危确认守卫校验',
              createdAt: 1700000000000,
              expiresAt: 1700003600000,
            ),
          ],
        );
        expect(routeCalls, 2);
        expect(routed, isNotNull);
        expect(routed!.intent, 'decision');
        expect(routed.action, 'note');
        expect(routed.blockedByRiskPolicy, isTrue);
      });

      testWidgets('AiModelSettingsPage 支持快捷服务商预设、测试连通、保存启用与清除密钥', (
        tester,
      ) async {
        AiModelConfig? savedCfg;
        var clearedFlag = false;
        AiModelConfig? testedCfg;
        final snap = createInitialSnapshot(1700000000000);
        final notifier = ValueNotifier<SettingsViewData>(
          SettingsViewData(
            snapshot: snap,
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
              success: false,
              channel: 'unsupported',
              outputPath: '',
              message: '',
            ),
            isDesktopMode: true,
            aiModelConfig: const AiModelConfig(),
            onTestAiModelConfig: (cfg) async {
              testedCfg = cfg;
              return const AiModelTestResult(
                ok: true,
                message: '已连通 deepseek-chat（120ms）',
                latencyMs: 120,
                replyPreview: '已连通',
              );
            },
            onSaveAiModelConfig: (cfg, {bool clearApiKey = false}) async {
              savedCfg = cfg;
              clearedFlag = clearApiKey;
              return (ok: true, message: clearApiKey ? '已清除密钥' : '已保存并启用');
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
        await tester.pump();

        // 选择 DeepSeek 预设并填入密钥
        await tester.tap(find.byKey(const ValueKey('ai_preset_deepseek')));
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('ai_api_key_input')),
          'sk-demo-deepseek-key',
        );
        await tester.pump();

        await tester.ensureVisible(
          find.byKey(const ValueKey('ai_model_test_button')),
        );
        await tester.tap(find.byKey(const ValueKey('ai_model_test_button')));
        await tester.pumpAndSettle();
        expect(testedCfg?.baseUrl, 'https://api.deepseek.com/v1');
        expect(testedCfg?.model, 'deepseek-chat');
        expect(find.textContaining('已连通 deepseek-chat'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('ai_model_save_button')));
        await tester.pumpAndSettle();
        expect(savedCfg?.enabled, isTrue);
        expect(savedCfg?.baseUrl, 'https://api.deepseek.com/v1');
        expect(savedCfg?.apiKey, 'sk-demo-deepseek-key');
        expect(clearedFlag, isFalse);
        expect(tester.takeException(), isNull);
      });
    });

    group('宠物随机漫步物理步态、曲线轨迹与客厅踱步验收', () {
      test('DesktopPetRoamPlanner 曲线规划安全钳位与多步态情境选择', () {
        const screen = DesktopScreenRect(
          x: -1920,
          y: 0,
          width: 1920,
          height: 1040,
        );
        const winSize = Size(296, 332);
        final range = DesktopPetRoamPlanner.playableOriginRange(
          windowSize: winSize,
          screenVisibleFrame: screen,
        );
        final rng = math.Random(108);

        // 1. 全屏巡游曲线控制点偏离直线中点且严格落在安全区内
        const start = Offset(-1200, 300);
        const target = Offset(-860, 480);
        final curve = DesktopPetRoamPlanner.planRoamCurve(
          startOrigin: start,
          targetOrigin: target,
          windowSize: winSize,
          screenVisibleFrame: screen,
          style: DesktopRoamingStyle.freeScreen,
          random: rng,
        );
        final linearMid = Offset(
          (start.dx + target.dx) * 0.5,
          (start.dy + target.dy) * 0.5,
        );
        expect((curve.controlOrigin - linearMid).distance, greaterThan(12.0));
        expect(curve.controlOrigin.dx, inInclusiveRange(range.minX, range.maxX));
        expect(curve.controlOrigin.dy, inInclusiveRange(range.minY, range.maxY));

        // 2. 贴底漫步曲线控制点紧守 Dock 基线，绝不飘高离地
        final dockStart = Offset(-1200, range.minY + 14.0);
        final dockTarget = Offset(-840, range.minY + 14.0);
        final dockCurve = DesktopPetRoamPlanner.planRoamCurve(
          startOrigin: dockStart,
          targetOrigin: dockTarget,
          windowSize: winSize,
          screenVisibleFrame: screen,
          style: DesktopRoamingStyle.dockStroll,
          random: rng,
        );
        expect(
          (dockCurve.controlOrigin.dy - dockStart.dy).abs(),
          lessThanOrEqualTo(6.5),
        );

        // 3. 步态按成长阶段、时段与状态自动适配
        final baseSnap = createInitialSnapshot(1700000000000);
        final eggSnap = baseSnap.copyWith(
          pet: baseSnap.pet.copyWith(stage: PetStage.egg),
        );
        expect(
          PetRoamSessionController.selectGait(
            snapshot: eggSnap,
            isDockStroll: false,
            random: rng,
            hourOfDay: 14,
          ),
          PetRoamGait.eggRoll,
        );

        final adultSnap = baseSnap.copyWith(
          pet: baseSnap.pet.copyWith(stage: PetStage.adult),
          stats: baseSnap.stats.copyWith(hunger: 88, mood: 92),
          expression: PetMoodExpression.happy,
        );
        expect(
          PetRoamSessionController.selectGait(
            snapshot: adultSnap,
            isDockStroll: false,
            random: rng,
            hourOfDay: 1,
          ),
          PetRoamGait.stroll,
        );
        final hungrySnap = adultSnap.copyWith(
          stats: adultSnap.stats.copyWith(hunger: 25),
        );
        expect(
          PetRoamSessionController.selectGait(
            snapshot: hungrySnap,
            isDockStroll: false,
            random: rng,
            hourOfDay: 15,
          ),
          PetRoamGait.stroll,
        );
        // 连续挑选时避开上一次步态，保持动作多样性
        final variedGait = PetRoamSessionController.selectGait(
          snapshot: adultSnap,
          isDockStroll: false,
          random: rng,
          previousGait: PetRoamGait.hop,
          hourOfDay: 15,
        );
        expect(variedGait, isNot(PetRoamGait.hop));

        // 4. 深夜停驻间隔显著长于白天开心态
        final nightDelay = DesktopPetRoamPlanner.selectNextRoamDelaySec(
          snapshot: adultSnap,
          random: math.Random(1),
          hourOfDay: 2,
        );
        final happyDelay = DesktopPetRoamPlanner.selectNextRoamDelaySec(
          snapshot: adultSnap,
          random: math.Random(1),
          hourOfDay: 14,
        );
        expect(nightDelay, greaterThanOrEqualTo(13));
        expect(happyDelay, lessThanOrEqualTo(14));
      });

      test('PetRoamSessionController 覆盖前摇蓄力、曲线步态脉冲推进、中段停顿、自然落地与悬停优雅刹停', () {
        final session = PetRoamSessionController();
        expect(session.isActive, isFalse);

        // 1. 启动一段带微弧与中段停顿的团雀小蹦漫步
        const start = Offset(100, 120);
        const control = Offset(260, 210);
        const target = Offset(420, 140);
        session.start(
          startOrigin: start,
          controlOrigin: control,
          targetOrigin: target,
          gait: PetRoamGait.hop,
          enableMidPause: true,
          midPauseProgress: 0.48,
        );

        // 1a. 起步前摇：窗口尚未移动，宠物下蹲蓄力并提前望向目标方向
        final antiFrame = session.step(0.12);
        expect(antiFrame.phase, PetRoamMotionPhase.anticipating);
        expect(antiFrame.windowOrigin, start);
        expect(antiFrame.scaleX, greaterThan(1.02));
        expect(antiFrame.scaleY, lessThan(0.98));
        expect(antiFrame.lookOverride?.dx ?? 0, greaterThan(2.0));

        // 1b. 完整推进直到自动归位，校验五幕关键特征全部出现
        var sawMoving = false;
        var sawMidPause = false;
        var sawBraking = false;
        var sawCurvedDeviation = false;
        var sawHopPeak = false;
        var sawDetachedShadowFade = false;
        var sawStepImpact = false;
        var maxAirSpeed = 0.0;
        var minGroundSpeed = double.infinity;

        PetRoamMotionFrame frame = antiFrame;
        for (var i = 0; i < 600; i++) {
          frame = session.step(0.016);
          if (frame.phase == PetRoamMotionPhase.moving) {
            sawMoving = true;
            if (frame.offsetY < -7.0) {
              sawHopPeak = true;
              if (frame.speedNorm > maxAirSpeed) maxAirSpeed = frame.speedNorm;
            }
            if (frame.hopHeightNorm < 0.05 && frame.speedNorm > 0) {
              if (frame.speedNorm < minGroundSpeed) {
                minGroundSpeed = frame.speedNorm;
              }
            }
            if (frame.shadowScale < 0.90 && frame.shadowOpacity < 0.85) {
              sawDetachedShadowFade = true;
            }
            if (frame.stepImpact > 0.1) {
              sawStepImpact = true;
            }
            final pos = frame.windowOrigin;
            if (pos != null && pos.dy > 155.0) {
              sawCurvedDeviation = true;
            }
          } else if (frame.phase == PetRoamMotionPhase.midPause) {
            sawMidPause = true;
          } else if (frame.phase == PetRoamMotionPhase.braking) {
            sawBraking = true;
          }
          if (!frame.isActive) break;
        }

        expect(sawMoving, isTrue);
        expect(sawCurvedDeviation, isTrue);
        expect(sawHopPeak, isTrue);
        expect(sawDetachedShadowFade, isTrue);
        expect(sawStepImpact, isTrue);
        expect(sawMidPause, isTrue);
        expect(sawBraking, isTrue);
        // 腾空冲刺速度显著高于落地缓冲相，体现真实蹦跳节奏而非机械匀速滑行
        expect(maxAirSpeed, greaterThan(minGroundSpeed * 1.4));
        expect(frame.isActive, isFalse);
        expect(session.arrivedNaturally, isTrue);

        // 2. 鼠标悬停中途温和打断：平滑进入 braking、停止推进窗口、立刻释放视线并 380ms 内收尾
        final brakeSession = PetRoamSessionController();
        brakeSession.start(
          startOrigin: const Offset(100, 100),
          targetOrigin: const Offset(480, 100),
          gait: PetRoamGait.waddle,
        );
        for (var i = 0; i < 40; i++) {
          brakeSession.step(0.016);
        }
        expect(brakeSession.frame.phase, PetRoamMotionPhase.moving);
        final posBeforeBrake = brakeSession.frame.windowOrigin;

        brakeSession.interruptAndBrake();
        expect(brakeSession.frame.phase, PetRoamMotionPhase.braking);
        expect(brakeSession.isMovingWindow, isFalse);
        expect(brakeSession.frame.lookOverride, isNull);

        PetRoamMotionFrame brakeFrame = brakeSession.frame;
        for (var i = 0; i < 40; i++) {
          brakeFrame = brakeSession.step(0.016);
          if (!brakeFrame.isActive) break;
        }
        expect(brakeFrame.isActive, isFalse);
        expect(brakeSession.arrivedNaturally, isFalse);
        expect(posBeforeBrake, isNotNull);
      });

      test('PetWanderReactionEvaluator 客厅五段原地踱步覆盖蓄力、去程三蹦、侧边停驻与回程收势', () {
        // 1. 起步蓄力微蹲
        final crouch = PetWanderReactionEvaluator.evaluate(0.05, dirSign: 1.0);
        expect(crouch.sx, greaterThan(1.03));
        expect(crouch.sy, lessThan(0.97));
        expect(crouch.dy, greaterThan(0.0));

        // 2. 去程包含跃起、脱离柔影缩淡与落地冲击
        var sawHop = false;
        var sawImpact = false;
        for (var i = 12; i < 44; i++) {
          final f = PetWanderReactionEvaluator.evaluate(i / 100.0, dirSign: 1.0);
          if (f.dy < -6.0 && f.shadowScale < 0.90) sawHop = true;
          if (f.stepImpact > 0.1) sawImpact = true;
        }
        expect(sawHop, isTrue);
        expect(sawImpact, isTrue);

        // 3. 侧边停驻半拍好奇张望（稳稳停在侧边 ~30px，不会立即折返）
        final pause = PetWanderReactionEvaluator.evaluate(0.53, dirSign: 1.0);
        expect(pause.isPausing, isTrue);
        expect(pause.dx, greaterThan(26.0));
        expect(pause.rotate.abs(), greaterThan(0.02));

        // 4. 终点完全归零恢复静止
        final end = PetWanderReactionEvaluator.evaluate(1.0, dirSign: 1.0);
        expect(end.dx, 0.0);
        expect(end.dy, 0.0);
        expect(end.sx, 1.0);
        expect(end.sy, 1.0);
      });

      testWidgets('PetStageView 漫步合成层挂载底部支点摇摆、脱离柔影与地面微反馈，且后台暂停 Ticker', (
        tester,
      ) async {
        final roamNotifier = ValueNotifier<PetRoamMotionFrame>(
          PetRoamMotionFrame.rest,
        );
        addTearDown(roamNotifier.dispose);

        Future<void> pumpStage({
          bool isDragging = false,
          bool isActive = true,
          PetFxTrigger? fxTrigger,
        }) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildDirectionATheme(),
              home: Scaffold(
                body: Center(
                  child: PetStageView(
                    expression: PetMoodExpression.idle,
                    stage: PetStage.adult,
                    size: 180,
                    transparentCanvas: true,
                    disablePanGestures: true,
                    isDragging: isDragging,
                    isActive: isActive,
                    roamMotionListenable: roamNotifier,
                    fxTrigger: fxTrigger,
                  ),
                ),
              ),
            ),
          );
        }

        // 1. 静止常态零漫步特效与脱离柔影
        await pumpStage();
        await tester.pump();
        expect(find.byKey(const ValueKey('pet_roam_motion_fx')), findsNothing);
        expect(
          find.byKey(const ValueKey('pet_roam_detached_shadow')),
          findsNothing,
        );

        // 2. 注入活跃漫步帧：挂载脱离柔影、地面微反馈与底部支点旋转
        final session = PetRoamSessionController()
          ..start(
            startOrigin: const Offset(0, 0),
            targetOrigin: const Offset(300, 0),
            gait: PetRoamGait.hop,
          );
        for (var i = 0; i < 24; i++) {
          session.step(0.016);
        }
        roamNotifier.value = session.frame;
        await tester.pump();
        expect(find.byKey(const ValueKey('pet_roam_motion_fx')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('pet_roam_detached_shadow')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('pet_roam_pivot_rotate')),
          findsOneWidget,
        );

        // 3. 切回静止帧：漫步特效与脱离柔影干净退场
        roamNotifier.value = PetRoamMotionFrame.rest;
        await tester.pump();
        expect(find.byKey(const ValueKey('pet_roam_motion_fx')), findsNothing);
        expect(
          find.byKey(const ValueKey('pet_roam_detached_shadow')),
          findsNothing,
        );

        // 4. 客厅触发原地五段式踱步（PetReactionKind.wander）：挂载脱离柔影并平滑收尾
        await pumpStage(
          fxTrigger: const PetFxTrigger(
            kind: PetFxKind.tap,
            id: 901,
            reaction: PetReactionKind.wander,
            caption: '溜达一圈~',
            showFxOverlay: false,
          ),
        );
        await tester.pump(const Duration(milliseconds: 520));
        expect(
          find.byKey(const ValueKey('pet_roam_detached_shadow')),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 2200));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('pet_roam_detached_shadow')),
          findsNothing,
        );

        // 5. 切至后台 isActive=false 零空转
        await pumpStage(isActive: false);
        await tester.pump();
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
      });

      testWidgets('DesktopPetWindowApp 独立副窗自动沿曲线漫步移动窗口，并在悬停时优雅刹停收势', (
        tester,
      ) async {
        const channel = MethodChannel('com.pocketpet/desktop_pet_overlay');
        final movedPoints = <Offset>[];

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              switch (call.method) {
                case 'getScreenMetrics':
                  return <String, dynamic>{
                    'windowX': 600.0,
                    'windowY': 200.0,
                    'windowW': 296.0,
                    'windowH': 332.0,
                    'screenX': 0.0,
                    'screenY': 0.0,
                    'screenW': 1440.0,
                    'screenH': 900.0,
                    'screens': const <Map<String, dynamic>>[],
                  };
                case 'moveWindow':
                  final raw = call.arguments as Map<dynamic, dynamic>;
                  movedPoints.add(
                    Offset(
                      (raw['x'] as num).toDouble(),
                      (raw['y'] as num).toDouble(),
                    ),
                  );
                  return true;
                case 'ready':
                case 'setHitRegions':
                  return true;
                default:
                  return null;
              }
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        final bridge = DesktopPetOverlayBridge(channel: channel);
        final snap = createInitialSnapshot(1700000000000);
        final initial = DesktopPetOverlayStatePayload(
          snapshot: snap,
          preferences: const DesktopPetPreferences(roamingEnabled: true),
          alwaysOnTop: true,
          randomActionsEnabled: false, // 关闭原地插曲确保 100% 触发跨屏曲线漫步
        );

        await tester.pumpWidget(
          DesktopPetWindowApp(
            bridge: bridge,
            initialState: initial,
          ),
        );
        await tester.pump();

        // 等待初始漫步倒计时（8s）触发 _startStroll 并推进前摇 + 若干行进帧
        await tester.pump(const Duration(seconds: 8));
        await tester.pump();
        for (var i = 0; i < 45; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }

        expect(movedPoints, isNotEmpty);
        expect(find.byKey(const ValueKey('pet_roam_motion_fx')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('pet_roam_detached_shadow')),
          findsOneWidget,
        );

        // 鼠标悬停靠近：立刻进入优雅刹停，停止继续发 moveWindow，约 380ms 后漫步特效干净退场
        final countBeforeHover = movedPoints.length;
        final hoverMsg = const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onHoverChanged', {'hovering': true}),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(channel.name, hoverMsg, (_) {});
        await tester.pump(const Duration(milliseconds: 60));
        expect(movedPoints.length, countBeforeHover);
        expect(find.byKey(const ValueKey('pet_roam_motion_fx')), findsOneWidget);

        for (var i = 0; i < 32; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(find.byKey(const ValueKey('pet_roam_motion_fx')), findsNothing);
        expect(movedPoints.length, countBeforeHover);
        expect(tester.takeException(), isNull);
      });
    });
  });
}

class _AiMockTransport implements MacBridgeTransport {
  _AiMockTransport({required this.onRequest});

  final Future<BridgeHttpResponse> Function(
    String method,
    Uri uri,
    Map<String, String>? headers,
    String? body,
  ) onRequest;

  @override
  Future<BridgeWebSocketSession> connectWebSocket({
    required Uri uri,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 6),
  }) =>
      throw UnimplementedError();

  @override
  Future<BridgeHttpResponse> request({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    String? body,
    Duration timeout = const Duration(seconds: 6),
  }) =>
      onRequest(method, uri, headers, body);
}
