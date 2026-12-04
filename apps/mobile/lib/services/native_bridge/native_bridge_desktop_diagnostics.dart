part of '../native_bridge.dart';

/// 负责桌面连接器本机自启/探测、独立与单窗桌面自由桌宠控制、外链与全端诊断日志通道
mixin _NativeBridgeDesktopDiagnosticsMixin on _NativeBridgeBase {
  /// 桌面端读取本机 `~/.pocket-pet/bridge-config.json`，支持零手抄一键直连本机连接器
  Future<LocalBridgeDiscovery?> readLocalBridgeConfig() async {
    if (!_supportsNative) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'readLocalBridgeConfig',
      );
      final parsed = _parseLocalBridgeDiscovery(raw);
      if (parsed != null) return parsed;
    } on MissingPluginException {
      // Windows / Linux 等未提供原生通道实现时回落到 Dart 侧直接读取用户目录配置文件
    } on PlatformException {
      return null;
    }
    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux) {
      final fromFile = await readLocalBridgeConfigFromHome();
      return _parseLocalBridgeDiscovery(fromFile);
    }
    return null;
  }

  /// 桌面端零终端命令开箱：自动检测连接器是否在线，未运行时静默拉起并等待就绪
  Future<LocalBridgeLaunchResult> ensureLocalBridgeRunning() async {
    if (!_supportsNative) {
      return const LocalBridgeLaunchResult(
        ok: false,
        started: false,
        running: false,
        message: '当前平台不支持原生后台拉起连接器',
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'ensureLocalBridgeRunning',
      );
      if (raw == null) {
        return const LocalBridgeLaunchResult(
          ok: false,
          started: false,
          running: false,
          message: '未能获取本机连接器启动状态',
        );
      }
      final rawCfg = raw['config'];
      final discovery = rawCfg is Map
          ? _parseLocalBridgeDiscovery(
              rawCfg.map((k, v) => MapEntry(k.toString(), v)),
            )
          : null;
      return LocalBridgeLaunchResult(
        ok: (raw['ok'] as bool?) ?? false,
        started: (raw['started'] as bool?) ?? false,
        running: (raw['running'] as bool?) ?? false,
        message: (raw['message'] as String?) ?? '',
        config: discovery,
      );
    } on MissingPluginException {
      if (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux) {
        final desktopRes = await ensureLocalBridgeRunningDesktop();
        final rawCfg = desktopRes['config'];
        final discovery = rawCfg is Map
            ? _parseLocalBridgeDiscovery(
                rawCfg.map((k, v) => MapEntry(k.toString(), v)),
              )
            : null;
        return LocalBridgeLaunchResult(
          ok: (desktopRes['ok'] as bool?) ?? false,
          started: (desktopRes['started'] as bool?) ?? false,
          running: (desktopRes['running'] as bool?) ?? false,
          message: (desktopRes['message'] as String?) ?? '',
          config: discovery,
        );
      }
      // 旧宿主未注册 ensureLocalBridgeRunning 时回退读取本地配置
      final fallback = await readLocalBridgeConfig();
      if (fallback != null) {
        return LocalBridgeLaunchResult(
          ok: true,
          started: false,
          running: true,
          message: '已读取本机连接器配置',
          config: fallback,
        );
      }
      return const LocalBridgeLaunchResult(
        ok: false,
        started: false,
        running: false,
        message: '当前宿主暂不支持自动拉起连接器，请在终端运行 `pnpm quickstart`',
      );
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '拉起本机桌面连接器异常',
        fields: {'code': e.code, 'message': e.message},
      );
      return LocalBridgeLaunchResult(
        ok: false,
        started: false,
        running: false,
        message: e.message ?? '拉起本机桌面连接器失败',
      );
    }
  }

  LocalBridgeDiscovery? _parseLocalBridgeDiscovery(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final token = (raw['bearerToken'] as String?)?.trim() ?? '';
    final port = (raw['port'] as num?)?.toInt() ?? 18765;
    if (token.isEmpty) return null;
    final baseUrl =
        (raw['baseUrl'] as String?)?.trim() ?? 'http://127.0.0.1:$port';
    return LocalBridgeDiscovery(
      baseUrl: baseUrl,
      bearerToken: token,
      bridgeId: raw['bridgeId'] as String?,
      port: port,
    );
  }

  /// 独立显隐桌面透明自由桌宠窗口（与控制台工作台并存，不互斥隐藏工作台）
  Future<bool> setDesktopPetVisible({
    required bool visible,
    double? petScale,
    bool? petAlwaysOnTop,
  }) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('setDesktopPetVisible', {
        'visible': visible,
        'scale': ?petScale,
        'petAlwaysOnTop': ?petAlwaysOnTop,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 唤出并置前控制台工作台窗口（不隐藏当前独立自由桌宠窗口）
  Future<bool> showDesktopWorkbench() async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('showDesktopWorkbench');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 隐藏控制台工作台窗口至菜单栏（不影响独立自由桌宠窗口显示）
  Future<bool> hideDesktopWorkbench() async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('hideDesktopWorkbench');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 推送主工作台最新权威快照、偏好与轻量反馈给独立桌宠窗口引擎
  Future<bool> pushDesktopPetOverlayState(
    DesktopPetOverlayStatePayload payload,
  ) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'pushDesktopPetOverlayState',
        payload.toJson(),
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 通知独立桌宠窗口演绎窑光裂隙传送门瞬移至指定屏幕锚点（不隐藏控制台）
  Future<bool> triggerDesktopPetTeleport(
    String anchor, {
    bool arriveOnly = false,
  }) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'triggerDesktopPetTeleport',
        {'anchor': anchor, 'arriveOnly': arriveOnly},
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 切换桌面端窗口形态（标准工作台 980×680 / 无边框透明自由桌宠）
  Future<bool> setDesktopWindowMode(
    DesktopWindowMode mode, {
    double? petScale,
    bool? petAlwaysOnTop,
  }) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('setDesktopWindowMode', {
        'mode': mode.wireValue,
        'scale': ?petScale,
        'petAlwaysOnTop': ?petAlwaysOnTop,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 设置桌面端窗口是否始终置顶浮于其他窗口之上（支持独立指定 workbench / pet）
  Future<bool> setDesktopAlwaysOnTop(
    bool alwaysOnTop, {
    String target = 'workbench',
  }) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('setDesktopAlwaysOnTop', {
        'alwaysOnTop': alwaysOnTop,
        'target': target,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 同步桌面端自由桌宠体型缩放（保持釉丸脚底锚点不跳变）
  Future<bool> setDesktopPetScale(double scale) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('setDesktopPetScale', {
        'scale': scale,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 同步桌宠透明窗口内的有效可交互热区（其余透明像素自动穿透点击至下方应用）
  Future<void> setDesktopPetHitRegions(List<Rect> rects) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('setDesktopPetHitRegions', {
        'rects': rects
            .map(
              (r) => {
                'x': r.left,
                'y': r.top,
                'w': r.width,
                'h': r.height,
              },
            )
            .toList(growable: false),
      });
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  /// 同步桌宠行为偏好至原生侧（光标追随、关闭工作台保留桌宠、置顶态与菜单栏勾选状态）
  Future<void> syncDesktopPetNativeConfig({
    bool? followCursor,
    bool? closeWorkbenchToPet,
    bool? roamingEnabled,
    bool? petAlwaysOnTop,
  }) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('syncDesktopPetNativeConfig', {
        'followCursor': ?followCursor,
        'closeWorkbenchToPet': ?closeWorkbenchToPet,
        'roamingEnabled': ?roamingEnabled,
        'petAlwaysOnTop': ?petAlwaysOnTop,
      });
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  /// 启动原生 60fps 全局坐标拖拽（零抖动、支持跨多显示器任意落位）
  Future<bool> beginDesktopPetDrag() async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('beginDesktopPetDrag');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 结束原生拖拽并落盘最新屏幕坐标
  Future<void> endDesktopPetDrag() async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('endDesktopPetDrag');
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  /// 平滑移动桌面窗口原点（供自由漫步引擎驱动，不抢占用户当前焦点应用）
  Future<bool> moveDesktopWindow(
    double x,
    double y, {
    bool clampToScreen = true,
  }) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('moveDesktopWindow', {
        'x': x,
        'y': y,
        'clampToScreen': clampToScreen,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 读取当前桌宠窗口与全部显示器的可见区域边界
  Future<DesktopScreenMetrics?> getDesktopScreenMetrics() async {
    if (!_supportsNative) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getDesktopScreenMetrics',
      );
      if (raw == null) return null;
      return DesktopScreenMetrics.fromMap(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 将桌宠快速移动至当前显示器指定锚点（top_left / top_right / bottom_left / bottom_right / center）
  /// 默认关闭原生窗口滑移动画（由 Flutter 侧传送门特效承接完整视觉过渡）
  Future<bool> teleportDesktopPet(
    String anchor, {
    bool animated = false,
  }) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('teleportDesktopPet', {
        'anchor': anchor,
        'animated': animated,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 弹出原生 macOS QQ 宠物右键菜单（突破小窗口裁切边界，支持子菜单与勾选状态）
  Future<bool> showDesktopPetContextMenu(Map<String, dynamic> payload) async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'showDesktopPetContextMenu',
        payload,
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 使用系统默认浏览器安全打开连接器控制中心等本地 HTTP 链接
  Future<bool> openExternalUrl(String url) async {
    if (!_supportsNative || url.trim().isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('openExternalUrl', {
        'url': url.trim(),
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '打开外部链接失败',
        fields: {'code': e.code, 'message': e.message},
      );
      return false;
    }
  }

  /// 获取原生宿主建议的应用日志目录（供 Flutter AppLogger 初始化滚动落盘使用）
  Future<String?> getAppLogDirectory() async {
    if (!_supportsNative) return null;
    try {
      final dir = await _channel.invokeMethod<String>('getAppLogDirectory');
      final trimmed = dir?.trim();
      return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '读取原生日志目录失败',
        fields: {'code': e.code, 'message': e.message},
      );
      return null;
    }
  }

  /// 读取原生侧最近持久化运行日志（Android ContentProvider/手环、macOS 守护拉起等）
  Future<List<Map<String, dynamic>>> readNativeLogs({int limit = 200}) async {
    if (!_supportsNative) return const [];
    try {
      final raw = await _channel.invokeListMethod<dynamic>('readNativeLogs', {
        'limit': limit,
      });
      if (raw == null) return const [];
      return raw
          .whereType<Map>()
          .map((item) => item.map((k, v) => MapEntry(k.toString(), v)))
          .toList(growable: false);
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '读取原生日志失败',
        fields: {'code': e.code, 'message': e.message},
      );
      return const [];
    }
  }

  /// 清空原生宿主持久化运行日志
  Future<bool> clearNativeLogs() async {
    if (!_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('clearNativeLogs');
      return ok ?? true;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '清理原生日志失败',
        fields: {'code': e.code, 'message': e.message},
      );
      return false;
    }
  }

  /// 导出全链路脱敏排查包到移动端目录或系统分享面板（Android Download / iOS ShareSheet）
  Future<DiagnosticExportResult?> exportDiagnosticBundle({
    required String fileName,
    required String content,
    bool shareSheet = false,
  }) async {
    if (!_supportsNative) return null;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'exportDiagnosticBundle',
        {
          'fileName': fileName,
          'content': content,
          'shareSheet': shareSheet,
        },
      );
      if (res == null) return null;
      return DiagnosticExportResult(
        ok: (res['ok'] as bool?) ?? false,
        channel: (res['channel'] as String?) ?? 'native',
        filePath: res['filePath'] as String?,
        message: (res['message'] as String?) ?? '',
        canRevealInExplorer: (res['canRevealInExplorer'] as bool?) ?? false,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '原生导出诊断包失败',
        fields: {'code': e.code, 'message': e.message},
      );
      return DiagnosticExportResult(
        ok: false,
        channel: 'native_error',
        message: e.message ?? '导出诊断包失败',
      );
    }
  }

  /// 在 macOS Finder / Windows 资源管理器中选中并高亮目标文件
  Future<bool> revealFileInExplorer(String filePath) async {
    if (!_supportsNative || filePath.trim().isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('revealFileInExplorer', {
        'path': filePath.trim(),
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'native',
        '打开文件所在目录失败',
        fields: {'code': e.code, 'message': e.message},
      );
      return false;
    }
  }

  /// 从原生安全凭据仓（iOS/macOS Keychain、Android Keystore、Windows DPAPI）读取敏感凭据
  Future<String?> readSecureSecret(String key) async {
    final normalized = key.trim();
    if (!_supportsNative || normalized.isEmpty) return null;
    try {
      final value = await _channel.invokeMethod<String>('readSecureSecret', {
        'key': normalized,
      });
      if (value == null || value.isEmpty) return null;
      return value;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'security',
        '读取原生安全凭据失败',
        fields: {'key': normalized, 'code': e.code, 'message': e.message},
      );
      return null;
    }
  }

  /// 将敏感凭据写入原生安全凭据仓（空串等价删除；失败返回 false 供上层优雅降级）
  Future<bool> writeSecureSecret(String key, String value) async {
    final normalized = key.trim();
    if (!_supportsNative || normalized.isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('writeSecureSecret', {
        'key': normalized,
        'value': value,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'security',
        '写入原生安全凭据失败',
        fields: {'key': normalized, 'code': e.code, 'message': e.message},
      );
      return false;
    }
  }

  /// 从原生安全凭据仓删除指定键凭据
  Future<bool> deleteSecureSecret(String key) async {
    final normalized = key.trim();
    if (!_supportsNative || normalized.isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('deleteSecureSecret', {
        'key': normalized,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        'security',
        '删除原生安全凭据失败',
        fields: {'key': normalized, 'code': e.code, 'message': e.message},
      );
      return false;
    }
  }
}
