import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_demo_factory.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/main.dart';
import 'package:pocket_pet_mobile/protocol/models.dart';
import 'package:pocket_pet_mobile/services/desktop_pet_controller.dart';
import 'package:pocket_pet_mobile/services/desktop_pet_overlay_bridge.dart';
import 'package:pocket_pet_mobile/services/feedback_choreographer.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';
import 'package:pocket_pet_mobile/services/sound_models.dart';
import 'package:pocket_pet_mobile/widgets/desktop_pet_window_app.dart';
import 'package:pocket_pet_mobile/widgets/pet_ceramic_painter.dart';
import 'package:pocket_pet_mobile/widgets/pet_stage_view.dart';

void main() {
  group('控制台与独立透明自由桌宠双窗口并存验收', () {
    test('DesktopPetPreferences 与 Overlay 状态/事件跨引擎 JSON 编解码往返无损', () {
      // 1. petWindowVisible 默认开启并支持持久化往返
      const defaultPrefs = DesktopPetPreferences();
      expect(defaultPrefs.petWindowVisible, isTrue);

      final hiddenPrefs = defaultPrefs.copyWith(
        petWindowVisible: false,
        petScale: DesktopPetScalePreset.large.scale,
        roamingStyle: DesktopRoamingStyle.dockStroll,
        petAlwaysOnTop: false,
      );
      final restoredPrefs = DesktopPetPreferences.fromJson(
        hiddenPrefs.toJson(),
      );
      expect(restoredPrefs, hiddenPrefs);
      expect(restoredPrefs.petWindowVisible, isFalse);

      // 2. DesktopPetOverlayStatePayload 完整状态载荷往返
      final snap = createInitialSnapshot(1700000000000);
      final payload = DesktopPetOverlayStatePayload(
        snapshot: snap,
        preferences: hiddenPrefs,
        alwaysOnTop: false,
        workbenchVisible: true,
        randomActionsEnabled: false,
        hapticsEnabled: false,
        soundPreferences: const SoundPreferences(enabled: false, volume: 0.4),
        notificationPreferences: const NotificationPreferences(enabled: false),
        whisperMessage: '控制台与桌宠同步中',
        whisperTone: WhisperTone.celebrate,
        whisperRevision: 7,
        fxTrigger: const PetFxTrigger(
          kind: PetFxKind.feed,
          id: 42,
          caption: '饱食 +30',
          reaction: PetReactionKind.dance,
          faceOverride: PetFaceOverride.wow,
          faceDurationMs: 1200,
          showFxOverlay: true,
        ),
      );

      final decodedPayload = DesktopPetOverlayStatePayload.tryFromJson(
        payload.toJson(),
      );
      expect(decodedPayload, isNotNull);
      expect(decodedPayload!.snapshot.pet.name, snap.pet.name);
      expect(decodedPayload.preferences, hiddenPrefs);
      expect(decodedPayload.alwaysOnTop, isFalse);
      expect(decodedPayload.workbenchVisible, isTrue);
      expect(decodedPayload.randomActionsEnabled, isFalse);
      expect(decodedPayload.hapticsEnabled, isFalse);
      expect(decodedPayload.soundPreferences.enabled, isFalse);
      expect(decodedPayload.notificationPreferences.enabled, isFalse);
      expect(decodedPayload.whisperMessage, '控制台与桌宠同步中');
      expect(decodedPayload.whisperTone, WhisperTone.celebrate);
      expect(decodedPayload.whisperRevision, 7);
      expect(decodedPayload.fxTrigger?.id, 42);
      expect(decodedPayload.fxTrigger?.kind, PetFxKind.feed);
      expect(decodedPayload.fxTrigger?.reaction, PetReactionKind.dance);
      expect(decodedPayload.fxTrigger?.faceOverride, PetFaceOverride.wow);

      // 3. DesktopPetOverlayEvent 全事件类型编解码往返
      final resolution = DecisionResolution(
        decisionId: 'dec-coexist-1',
        outcome: 'approved',
        resolvedFrom: 'mac',
        resolvedAt: 1700000000123,
      );
      final events = <DesktopPetOverlayEvent>[
        const DesktopPetOverlayReadyEvent(),
        const DesktopPetOverlayTapSettledEvent(6),
        const DesktopPetOverlayComboMilestoneEvent(100),
        const DesktopPetOverlayComboEndEvent(12),
        const DesktopPetOverlayCareActionEvent(FeedAction()),
        const DesktopPetOverlayCareActionEvent(
          StartActivityAction(
            activityType: PetActivityType.working,
            label: '打工',
            durationHours: 2,
          ),
        ),
        DesktopPetOverlayResolveDecisionEvent(
          decisionId: 'dec-coexist-1',
          resolution: resolution,
        ),
        const DesktopPetOverlayOpenWorkbenchEvent(),
        const DesktopPetOverlayOpenInboxEvent(),
        const DesktopPetOverlayOpenVoiceEvent(),
        const DesktopPetOverlayToggleRoamingEvent(),
        const DesktopPetOverlayRequestContextMenuEvent(),
        const DesktopPetOverlayHidePetEvent(),
      ];

      for (final event in events) {
        final decoded = DesktopPetOverlayEvent.tryFromJson(event.toJson());
        expect(decoded, isNotNull);
        expect(decoded!.toJson(), event.toJson());
      }

      // 非法事件或未知动作安全降级为 null，不抛出未捕获异常
      expect(
        DesktopPetOverlayEvent.tryFromJson(const {'event': 'unknown_evt'}),
        isNull,
      );
      expect(
        DesktopPetOverlayEvent.tryFromJson(const {
          'event': 'care_action',
          'action': {'type': 'not_a_real_action'},
        }),
        isNull,
      );
    });

    testWidgets(
      'macOS 双窗口宿主冷启动即并存展示控制台与独立桌宠，支持独立开关、独立置顶与双向同步',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (tester) async {
        const channel = MethodChannel('com.pocketpet/native_bridge');
        final visibleCalls = <Map<String, dynamic>>[];
        final pushedPayloads = <Map<String, dynamic>>[];
        final alwaysOnTopCalls = <Map<String, dynamic>>[];
        final teleportTriggers = <Map<String, dynamic>>[];
        var showWorkbenchCount = 0;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              switch (call.method) {
                case 'getDeviceCapabilities':
                  return <String, dynamic>{
                    'platform': 'macos',
                    'hasShizukuInstalled': false,
                    'hasMiFitnessInstalled': false,
                    'bandInterconnectSdkAvailable': false,
                    'bandConnectionStatus': 'unsupported',
                    'providerAuthority': 'local://test',
                    'iosLiveActivitySupported': false,
                    'macBridgeConfigured': false,
                    'desktopMultiWindowSupported': true,
                  };
                case 'setDesktopPetVisible':
                  final raw = call.arguments as Map<dynamic, dynamic>;
                  visibleCalls.add(
                    raw.map((k, v) => MapEntry(k.toString(), v)),
                  );
                  return true;
                case 'pushDesktopPetOverlayState':
                  final raw = call.arguments as Map<dynamic, dynamic>;
                  pushedPayloads.add(
                    raw.map((k, v) => MapEntry(k.toString(), v)),
                  );
                  return true;
                case 'setDesktopAlwaysOnTop':
                  final raw = call.arguments as Map<dynamic, dynamic>;
                  alwaysOnTopCalls.add(
                    raw.map((k, v) => MapEntry(k.toString(), v)),
                  );
                  return true;
                case 'triggerDesktopPetTeleport':
                  final raw = call.arguments as Map<dynamic, dynamic>;
                  teleportTriggers.add(
                    raw.map((k, v) => MapEntry(k.toString(), v)),
                  );
                  return true;
                case 'showDesktopWorkbench':
                  showWorkbenchCount++;
                  return true;
                case 'syncDesktopPetNativeConfig':
                case 'playLinearHaptic':
                case 'playSoundCue':
                case 'preloadSoundCues':
                  return true;
                default:
                  return null;
              }
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        tester.view.physicalSize = const Size(1120, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(const PocketPetApp());
        await tester.pump(const Duration(milliseconds: 180));
        await tester.pump(const Duration(milliseconds: 180));

        // 1. 双窗口宿主启动后：控制台常驻可见，同时原生独立桌宠自动放出并收到首包同步状态
        expect(
          find.byKey(const ValueKey('desktop_navigation_rail')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('desktop_companion_sidebar')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('desktop_pet_overlay')), findsNothing);
        expect(visibleCalls, isNotEmpty);
        expect(visibleCalls.last['visible'], isTrue);
        expect(pushedPayloads, isNotEmpty);

        // 2. 点击左侧导航轨「放出/收起桌宠」仅切换独立桌宠浮窗显隐，控制台绝不被销毁替换
        visibleCalls.clear();
        await tester.tap(find.byKey(const ValueKey('desktop_toggle_mini_mode')));
        await tester.pump(const Duration(milliseconds: 120));
        expect(visibleCalls, hasLength(1));
        expect(visibleCalls.last['visible'], isFalse);
        expect(
          find.byKey(const ValueKey('desktop_navigation_rail')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('desktop_toggle_mini_mode')));
        await tester.pump(const Duration(milliseconds: 120));
        expect(visibleCalls, hasLength(2));
        expect(visibleCalls.last['visible'], isTrue);
        expect(
          find.byKey(const ValueKey('desktop_navigation_rail')),
          findsOneWidget,
        );

        // 3. 控制台导航轨置顶按钮仅控制 target='workbench'
        alwaysOnTopCalls.clear();
        await tester.tap(
          find.byKey(const ValueKey('desktop_toggle_always_on_top')),
        );
        await tester.pump(const Duration(milliseconds: 80));
        expect(alwaysOnTopCalls, hasLength(1));
        expect(alwaysOnTopCalls.last['target'], 'workbench');
        expect(alwaysOnTopCalls.last['alwaysOnTop'], isTrue);

        // 4. 独立桌宠副引擎回传喂食、打开信箱与切换漫步事件时，实时同步控制台且绝不收起桌宠
        visibleCalls.clear();
        pushedPayloads.clear();
        Future<void> sendOverlayEvent(Map<String, dynamic> event) async {
          final encoded = const StandardMethodCodec().encodeMethodCall(
            MethodCall('onDesktopPetOverlayEvent', event),
          );
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(channel.name, encoded, (_) {});
          await tester.pump(const Duration(milliseconds: 80));
        }

        await sendOverlayEvent(
          const DesktopPetOverlayCareActionEvent(FeedAction()).toJson(),
        );
        expect(pushedPayloads, isNotEmpty);
        expect(visibleCalls, isEmpty);

        await sendOverlayEvent(const DesktopPetOverlayOpenInboxEvent().toJson());
        expect(showWorkbenchCount, 1);
        expect(visibleCalls, isEmpty);
        expect(
          find.byKey(const ValueKey('desktop_navigation_rail')),
          findsOneWidget,
        );

        // 5. 切至设置页验证并存文案、独立「桌宠始终置顶」、实时缩放与归位右下角（均保持设置页打开）
        await tester.tap(find.byKey(const ValueKey('desktop_nav_settings')));
        await tester.pumpAndSettle();
        expect(find.text('桌面自由桌宠（与控制台并存）'), findsOneWidget);
        expect(find.text('桌宠始终置顶'), findsOneWidget);
        expect(find.text('关闭控制台时保留桌面宠物'), findsOneWidget);

        // 切换设置页「桌宠始终置顶」必须定向作用于 target='pet'
        alwaysOnTopCalls.clear();
        final petPinSwitch = find.byKey(
          const ValueKey('switch_desktop_always_on_top'),
        );
        await tester.ensureVisible(petPinSwitch);
        await tester.tap(petPinSwitch);
        await tester.pump(const Duration(milliseconds: 100));
        expect(alwaysOnTopCalls, hasLength(1));
        expect(alwaysOnTopCalls.last['target'], 'pet');

        // 切换体型为「大只」：保持设置页停驻并向独立桌宠推送新缩放值
        pushedPayloads.clear();
        final largeScaleChip = find.byKey(
          const ValueKey('desktop_pet_scale_large'),
        );
        await tester.ensureVisible(largeScaleChip);
        await tester.tap(largeScaleChip);
        await tester.pump(const Duration(milliseconds: 120));
        expect(pushedPayloads, isNotEmpty);
        final lastPrefs =
            pushedPayloads.last['preferences'] as Map<dynamic, dynamic>;
        expect((lastPrefs['petScale'] as num).toDouble(), closeTo(1.22, 0.001));
        expect(find.text('桌面自由桌宠（与控制台并存）'), findsOneWidget);

        // 点击「归位右下角」：触发独立桌宠传送门而不关闭/离开设置页
        final summonBtn = find.byKey(const ValueKey('desktop_pet_summon_home'));
        await tester.ensureVisible(summonBtn);
        await tester.tap(summonBtn);
        await tester.pump(const Duration(milliseconds: 80));
        expect(teleportTriggers, hasLength(1));
        expect(teleportTriggers.last['anchor'], 'bottom_right');
        expect(find.text('桌面自由桌宠（与控制台并存）'), findsOneWidget);

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'DesktopPetWindowApp 独立副引擎支持首帧就绪握手、扩缩窗时序、两幕传送门及高危安全红线转发',
      (tester) async {
        const channel = MethodChannel('com.pocketpet/desktop_pet_overlay');
        var readySent = false;
        final emittedEvents = <Map<String, dynamic>>[];
        final scaleCalls = <double>[];
        final teleportCalls = <Map<String, dynamic>>[];

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              switch (call.method) {
                case 'ready':
                  readySent = true;
                  return true;
                case 'emitEvent':
                  final raw = call.arguments as Map<dynamic, dynamic>;
                  emittedEvents.add(
                    raw.map((k, v) => MapEntry(k.toString(), v)),
                  );
                  return true;
                case 'setWindowScale':
                  final raw = call.arguments as Map<dynamic, dynamic>;
                  scaleCalls.add((raw['scale'] as num).toDouble());
                  return true;
                case 'getScreenMetrics':
                  return <String, dynamic>{
                    'windowX': 1100.0,
                    'windowY': 40.0,
                    'windowW': 296.0,
                    'windowH': 332.0,
                    'screenX': 0.0,
                    'screenY': 0.0,
                    'screenW': 1440.0,
                    'screenH': 900.0,
                    'screens': const <Map<String, dynamic>>[],
                  };
                case 'teleportWindow':
                  final raw = call.arguments as Map<dynamic, dynamic>;
                  teleportCalls.add(
                    raw.map((k, v) => MapEntry(k.toString(), v)),
                  );
                  return true;
                case 'setHitRegions':
                case 'endDrag':
                  return null;
                case 'beginDrag':
                  return true;
                default:
                  return null;
              }
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        Future<void> pushFromNative(
          String method,
          Map<String, dynamic> args,
        ) async {
          final encoded = const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, args),
          );
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(channel.name, encoded, (_) {});
        }

        tester.view.physicalSize = const Size(336, 376);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final bridge = DesktopPetOverlayBridge(channel: channel);
        await tester.pumpWidget(DesktopPetWindowApp(bridge: bridge));
        await tester.pump();

        // 1. 副引擎挂载即向原生发送 ready 握手，收到 syncState 前渲染空透明画布
        expect(readySent, isTrue);
        expect(find.byKey(const ValueKey('desktop_pet_overlay')), findsNothing);

        final now = 1700000000000;
        final highRiskSnap = createInitialSnapshot(now).copyWith(
          pendingDecisions: [createDemoDecision('high_diff', now)],
        );
        await pushFromNative(
          'syncState',
          DesktopPetOverlayStatePayload(
            snapshot: highRiskSnap,
            preferences: const DesktopPetPreferences(),
            alwaysOnTop: true,
          ).toJson(),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop_pet_overlay')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('desktop_pet_decision_bubble')),
          findsOneWidget,
        );

        // 2. 高危审批安全红线：单击绝不转发 resolve_decision，长按 1s 才转发 approved
        final holdBtn = find.byKey(
          const ValueKey('desktop_pet_decision_high_hold'),
        );
        await tester.tap(holdBtn);
        await tester.pump(const Duration(milliseconds: 220));
        expect(
          emittedEvents.where((e) => e['event'] == 'resolve_decision'),
          isEmpty,
        );

        final holdGesture = await tester.startGesture(
          tester.getCenter(holdBtn),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1120));
        await holdGesture.up();
        await tester.pump();
        final resolved = emittedEvents
            .where((e) => e['event'] == 'resolve_decision')
            .toList();
        expect(resolved, hasLength(1));
        expect(
          (resolved.first['resolution'] as Map<dynamic, dynamic>)['outcome'],
          'approved',
        );

        // 3. 极高危审批：只能点击跳去工作台审阅 Diff（发 open_inbox），绝不直批
        emittedEvents.clear();
        final criticalSnap = createInitialSnapshot(now).copyWith(
          pendingDecisions: [createDemoDecision('critical', now)],
        );
        await pushFromNative(
          'syncState',
          DesktopPetOverlayStatePayload(
            snapshot: criticalSnap,
            preferences: const DesktopPetPreferences(),
            alwaysOnTop: true,
          ).toJson(),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('desktop_pet_decision_critical_review')),
        );
        await tester.pump();
        expect(
          emittedEvents.where((e) => e['event'] == 'resolve_decision'),
          isEmpty,
        );
        expect(
          emittedEvents.where((e) => e['event'] == 'open_inbox'),
          hasLength(1),
        );

        // 4. 悬停后点击「工作台」按钮转发 open_workbench 事件（唤出控制台而不销毁桌宠）
        emittedEvents.clear();
        final calmSnap = createInitialSnapshot(now);
        await pushFromNative(
          'syncState',
          DesktopPetOverlayStatePayload(
            snapshot: calmSnap,
            preferences: const DesktopPetPreferences(),
            alwaysOnTop: true,
          ).toJson(),
        );
        await pushFromNative('onHoverChanged', {'hovering': true});
        await tester.pump(const Duration(milliseconds: 220));
        await tester.tap(
          find.byKey(const ValueKey('desktop_expand_workbench_button')),
        );
        await tester.pump();
        expect(
          emittedEvents.where((e) => e['event'] == 'open_workbench'),
          hasLength(1),
        );
        await pushFromNative('onHoverChanged', {'hovering': false});
        await tester.pump(const Duration(milliseconds: 350));

        // 5. 体型缩放窗口编排：放大立刻扩窗，缩小待动画结束后静默收窗
        scaleCalls.clear();
        await pushFromNative(
          'syncState',
          DesktopPetOverlayStatePayload(
            snapshot: calmSnap,
            preferences: DesktopPetPreferences(
              petScale: DesktopPetScalePreset.large.scale,
            ),
            alwaysOnTop: true,
          ).toJson(),
        );
        await tester.pump();
        expect(scaleCalls, [1.22]);
        await tester.pump(const Duration(milliseconds: 480));
        await tester.pump();

        await pushFromNative(
          'syncState',
          DesktopPetOverlayStatePayload(
            snapshot: calmSnap,
            preferences: DesktopPetPreferences(
              petScale: DesktopPetScalePreset.small.scale,
            ),
            alwaysOnTop: true,
          ).toJson(),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 180));
        expect(scaleCalls, [1.22]);
        await tester.pump(const Duration(milliseconds: 320));
        await tester.pump();
        expect(scaleCalls, [1.22, 0.82]);

        // 6. 两幕传送门瞬移：先开门钻入 -> 幕间调用 teleportWindow -> 出口门跃出并轻语抵达
        await pushFromNative('onTriggerTeleport', {
          'anchor': 'top_left',
          'arriveOnly': false,
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          find.byKey(const ValueKey('pet_teleport_portal_front')),
          findsOneWidget,
        );
        expect(teleportCalls, isEmpty);

        await tester.pump(const Duration(milliseconds: 780));
        await tester.pump(const Duration(milliseconds: 60));
        expect(teleportCalls, hasLength(1));
        expect(teleportCalls.first['anchor'], 'top_left');
        expect(teleportCalls.first['animated'], isFalse);

        await tester.pump(const Duration(milliseconds: 950));
        await tester.pump(const Duration(milliseconds: 160));
        expect(
          find.byKey(const ValueKey('pet_teleport_portal_front')),
          findsNothing,
        );
        expect(find.textContaining('穿过传送门来到左上角'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '独立桌宠可见期间误收 AppLifecycleState.hidden 不得冻结帧调度，隐藏时允许休眠且恢复可见后自愈',
      (tester) async {
        const channel = MethodChannel(
          'com.pocketpet/test_desktop_pet_lifecycle_guard',
        );
        final comboEnds = <int>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              switch (call.method) {
                case 'ready':
                case 'setWindowScale':
                case 'moveWindow':
                case 'teleportWindow':
                case 'beginDrag':
                  return true;
                case 'emitEvent':
                  final raw = call.arguments as Map<dynamic, dynamic>;
                  if (raw['event'] == 'combo_end') {
                    comboEnds.add((raw['finalCount'] as num).toInt());
                  }
                  return true;
                case 'getScreenMetrics':
                  return <String, dynamic>{
                    'windowX': 1100.0,
                    'windowY': 40.0,
                    'windowW': 296.0,
                    'windowH': 332.0,
                    'screenX': 0.0,
                    'screenY': 0.0,
                    'screenW': 1440.0,
                    'screenH': 900.0,
                    'screens': const <Map<String, dynamic>>[],
                  };
                default:
                  return null;
              }
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
          tester.binding.resetInternalState();
        });

        Future<void> pushFromNative(
          String method,
          Map<String, dynamic> args,
        ) async {
          final encoded = const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, args),
          );
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(channel.name, encoded, (_) {});
        }

        Future<void> pushLifecycleFromEngine(String stateName) async {
          final encoded = const StringCodec().encodeMessage(stateName);
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(
                SystemChannels.lifecycle.name,
                encoded,
                (_) {},
              );
        }

        tester.view.physicalSize = const Size(336, 376);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final bridge = DesktopPetOverlayBridge(channel: channel);
        await tester.pumpWidget(DesktopPetWindowApp(bridge: bridge));
        await tester.pump();

        final snap = createInitialSnapshot(1700000000000);
        await pushFromNative(
          'syncState',
          DesktopPetOverlayStatePayload(
            snapshot: snap,
            preferences: const DesktopPetPreferences(roamingEnabled: false),
            alwaysOnTop: true,
          ).toJson(),
        );
        await tester.pump();

        // 1. 连续拍拍 5 次，激活 ×5 连击徽章（与用户截图卡死现场一致）
        final petSurface = find.byKey(const ValueKey('desktop_pet_drag_surface'));
        expect(petSurface, findsOneWidget);
        for (var i = 0; i < 5; i++) {
          await tester.tap(petSurface);
          await tester.pump(const Duration(milliseconds: 90));
        }
        expect(find.text('×5'), findsOneWidget);
        expect(SchedulerBinding.instance.framesEnabled, isTrue);

        // 2. 模拟 macOS 副引擎 _visible == NO 时切窗口误发 AppLifecycleState.hidden
        await pushLifecycleFromEngine('AppLifecycleState.hidden');
        await tester.pump();

        // 可见桌宠必须立即自愈帧调度，绝不能被锁死在 framesEnabled == false
        expect(SchedulerBinding.instance.framesEnabled, isTrue);

        // 连击倒计时必须正常走完并淡出，不能永久僵死在 ×5
        await tester.pump(const Duration(milliseconds: 1650));
        await tester.pump(const Duration(milliseconds: 420));
        expect(find.text('×5'), findsNothing);
        expect(comboEnds, contains(5));

        // 3. 真正隐藏桌宠窗口时：允许进入 hidden 休眠，且正在进行的连击被立刻清理
        for (var i = 0; i < 3; i++) {
          await tester.tap(petSurface);
          await tester.pump(const Duration(milliseconds: 90));
        }
        expect(find.text('×3'), findsOneWidget);

        await pushFromNative('onVisibilityChanged', {'visible': false});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(find.text('×3'), findsNothing);
        expect(comboEnds, containsAll(<int>[5, 3]));

        await pushLifecycleFromEngine('AppLifecycleState.hidden');
        await tester.pump();
        expect(SchedulerBinding.instance.framesEnabled, isFalse);

        // 4. 桌宠重新显示后即使引擎未补发 resumed，宿主收到 onVisibilityChanged(true) 也必须恢复帧调度
        await pushFromNative('onVisibilityChanged', {'visible': true});
        await tester.pump();
        expect(SchedulerBinding.instance.framesEnabled, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
