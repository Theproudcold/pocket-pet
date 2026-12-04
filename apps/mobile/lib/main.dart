import 'dart:async';

import 'package:flutter/material.dart';

import 'screens/living_room/living_room_screen.dart';
import 'services/app_logger.dart';
import 'theme/direction_a_theme.dart';
import 'widgets/desktop_pet_window_app.dart';

export 'screens/living_room/living_room_screen.dart' show LivingRoomScreen;

void main() {
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      AppLogger.instance.installGlobalErrorHandlers(entryName: 'main');
      runApp(const PocketPetApp());
    },
    (error, stack) {
      AppLogger.instance.error(
        'crash',
        '未捕获异步异常 (main)',
        error: error,
        stackTrace: stack,
      );
    },
  );
}

/// macOS 独立无边框透明自由桌宠窗口专属入口（与控制台工作台主窗口完全并存）
@pragma('vm:entry-point')
void desktopPetOverlayMain() {
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      AppLogger.instance.installGlobalErrorHandlers(
        entryName: 'desktop_pet_overlay',
      );
      runApp(const DesktopPetWindowApp());
    },
    (error, stack) {
      AppLogger.instance.error(
        'crash',
        '未捕获异步异常 (desktop_pet_overlay)',
        error: error,
        stackTrace: stack,
      );
    },
  );
}

/// Pocket Pet 跨端主屏 App（Android / iOS / macOS / Windows，方向 A · 温润极简）
class PocketPetApp extends StatelessWidget {
  const PocketPetApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Pocket Pet',
      debugShowCheckedModeBanner: false,
      theme: buildDirectionATheme(),
      home: const LivingRoomScreen(),
    );
  }
}
