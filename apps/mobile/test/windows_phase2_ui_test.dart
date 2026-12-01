import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_pet_mobile/engine/pet_engine.dart';
import 'package:pocket_pet_mobile/services/desktop_pet_controller.dart';
import 'package:pocket_pet_mobile/services/native_bridge.dart';
import 'package:pocket_pet_mobile/services/notification_models.dart';
import 'package:pocket_pet_mobile/theme/direction_a_theme.dart';
import 'package:pocket_pet_mobile/widgets/desktop_pet_overlay.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('M12-2 Windows 迷你桌宠卡片与原生桥接契约', () {
    testWidgets(
      'Windows 平台下 DesktopPetOverlayView 渲染方向 A 瓷白圆角底板防黑底，macOS 保持透明',
      (tester) async {
        final snapshot = createInitialSnapshot(1700000000000);

        Future<void> pumpForPlatform(TargetPlatform platform) async {
          debugDefaultTargetPlatformOverride = platform;
          await tester.pumpWidget(
            MaterialApp(
              theme: buildDirectionATheme(),
              home: SizedBox(
                width: 296,
                height: 332,
                child: DesktopPetOverlayView(
                  snapshot: snapshot,
                  preferences: const DesktopPetPreferences(),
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
                ),
              ),
            ),
          );
          await tester.pump();
        }

        try {
          await pumpForPlatform(TargetPlatform.windows);
          final winSurfaceFinder = find.byKey(
            const ValueKey('windows_mini_pet_surface'),
          );
          expect(winSurfaceFinder, findsOneWidget);
          final decorated = tester.widget<DecoratedBox>(winSurfaceFinder);
          final decoration = decorated.decoration as BoxDecoration;
          expect(decoration.gradient, DirectionATokens.livingRoomGradient);
          expect(decoration.borderRadius, BorderRadius.circular(20));

          await pumpForPlatform(TargetPlatform.macOS);
          expect(
            find.byKey(const ValueKey('windows_mini_pet_surface')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('desktop_pet_overlay')),
            findsOneWidget,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    test('NativeBridge 完整转发 Windows 二期窗口切换、托盘通知、右键菜单与反向事件', () async {
      const channel = MethodChannel('com.pocketpet/native_bridge');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final recordedCalls = <MethodCall>[];

      messenger.setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        switch (call.method) {
          case 'getNotificationPermissionStatus':
            return 'granted';
          case 'showLocalNotification':
          case 'setDesktopWindowMode':
          case 'showDesktopPetContextMenu':
            return true;
          default:
            return null;
        }
      });

      final tappedRoutes = <String>[];
      final desktopCommands = <String>[];
      NativeBridge.instance.setNotificationTapHandler(tappedRoutes.add);
      NativeBridge.instance.setDesktopCommandHandler(desktopCommands.add);

      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        NativeBridge.instance.setNotificationTapHandler(null);
        NativeBridge.instance.setDesktopCommandHandler(null);
      });

      final perm =
          await NativeBridge.instance.getNotificationPermissionStatus();
      expect(perm, NotificationPermissionStatus.granted);

      final shown = await NativeBridge.instance.showLocalNotification({
        'id': 'decision_win_1',
        'title': 'Claude Code · 待拍板',
        'body': '允许执行 npm test 吗？',
        'route': 'pocketpet://inbox',
        'isHighRisk': false,
      });
      expect(shown, isTrue);

      final switched = await NativeBridge.instance.setDesktopWindowMode(
        DesktopWindowMode.pet,
        petScale: 1.22,
        petAlwaysOnTop: true,
      );
      expect(switched, isTrue);

      final menuShown = await NativeBridge.instance.showDesktopPetContextMenu({
        'summary': '釉丸 · LV.2',
        'foodCount': 3,
      });
      expect(menuShown, isTrue);

      expect(
        recordedCalls.map((c) => c.method).toList(),
        [
          'getNotificationPermissionStatus',
          'showLocalNotification',
          'setDesktopWindowMode',
          'showDesktopPetContextMenu',
        ],
      );
      expect(recordedCalls[2].arguments, {
        'mode': 'pet',
        'scale': 1.22,
        'petAlwaysOnTop': true,
      });

      const codec = StandardMethodCodec();
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(
          const MethodCall('onNotificationTapped', {
            'route': 'pocketpet://inbox',
          }),
        ),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(
          const MethodCall('onDesktopCommand', {
            'command': 'window_mode_pet',
          }),
        ),
        (_) {},
      );

      expect(tappedRoutes, ['pocketpet://inbox']);
      expect(desktopCommands, ['window_mode_pet']);
    });
  });
}
