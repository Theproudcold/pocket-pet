part of '../native_bridge.dart';

/// 负责原生能力探测、小米背屏/iOS 灵动岛状态同步与小米手环 Interconnect 通道
mixin _NativeBridgeWearablesRearScreenMixin on _NativeBridgeBase {
  /// 探测当前宿主的原生硬件与协同支持能力
  Future<NativeDeviceCapabilities> getDeviceCapabilities() async {
    if (!_supportsNative) return NativeDeviceCapabilities.fallbackWeb;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'getDeviceCapabilities',
      );
      if (result == null) return NativeDeviceCapabilities.fallbackWeb;
      return NativeDeviceCapabilities(
        platform: (result['platform'] as String?) ?? 'unknown',
        hasShizukuInstalled: (result['hasShizukuInstalled'] as bool?) ?? false,
        providerAuthority: (result['providerAuthority'] as String?) ??
            'content://com.pocketpet.provider/state',
        iosLiveActivitySupported:
            (result['iosLiveActivitySupported'] as bool?) ?? false,
        macBridgeConfigured: (result['macBridgeConfigured'] as bool?) ?? false,
        hasMiFitnessInstalled:
            (result['hasMiFitnessInstalled'] as bool?) ?? false,
        bandInterconnectSdkAvailable:
            (result['bandInterconnectSdkAvailable'] as bool?) ?? false,
        bandConnectionStatus:
            (result['bandConnectionStatus'] as String?) ?? 'sdk_unavailable',
        bandNodeName: result['bandNodeName'] as String?,
        desktopMultiWindowSupported:
            (result['desktopMultiWindowSupported'] as bool?) ?? false,
      );
    } on MissingPluginException {
      return NativeDeviceCapabilities.fallbackWeb;
    } on PlatformException {
      return NativeDeviceCapabilities.fallbackWeb;
    }
  }

  /// 通知 Android ContentProvider 刷新背屏，或通知 iOS App Group / WidgetKit 同步快照
  Future<void> notifySnapshotChanged(
    PocketPetSnapshot snapshot, {
    String? preEncodedJson,
    bool alreadyPersistedInDb = false,
  }) async {
    if (!_supportsNative) return;
    try {
      // Android 侧若 Dart sqflite 已落盘同库，则仅需通知 ContentProvider，避免冗余跨桥拷贝与重复写盘
      final skipPayloadForAndroid =
          alreadyPersistedInDb && defaultTargetPlatform == TargetPlatform.android;
      final args = <String, dynamic>{
        'updatedAt': snapshot.events.lastTickAt,
        'alreadyPersistedInDb': alreadyPersistedInDb,
      };
      if (!skipPayloadForAndroid) {
        args['snapshotJson'] = preEncodedJson ?? jsonEncode(snapshot.toJson());
      }
      await _channel.invokeMethod<void>('notifySnapshotChanged', args);
    } on MissingPluginException {
      // 单元测试与非宿主平台安全忽略
    } on PlatformException {
      // 保持主流程稳定，不因硬件桥异常阻塞养宠状态流转
    }
  }

  /// 拉取并标记消费小米背屏离线期间通过 ContentProvider 写入的动作队列
  Future<List<PendingRearActionRecord>> drainPendingRearActions() async {
    if (!_supportsNative) return const [];
    try {
      final raw = await _channel.invokeListMethod<dynamic>(
        'drainPendingRearActions',
      );
      if (raw == null) return const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (e) => PendingRearActionRecord(
              id: (e['id'] as num).toInt(),
              actionType: e['actionType'] as String,
              payloadJson: e['payloadJson'] as String,
              createdAt: (e['createdAt'] as num).toInt(),
            ),
          )
          .toList(growable: false);
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  /// 探测小米背屏 Shizuku 通道就绪态与系统 AI 壁纸槽位
  Future<RearScreenDeployStatus> getRearScreenDeployStatus() async {
    if (!_supportsNative || defaultTargetPlatform != TargetPlatform.android) {
      return RearScreenDeployStatus.fallbackManual;
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getRearScreenDeployStatus',
      );
      if (raw == null) return RearScreenDeployStatus.fallbackManual;
      return RearScreenDeployStatus.fromMap(raw);
    } on MissingPluginException {
      return RearScreenDeployStatus.fallbackManual;
    } on PlatformException {
      return RearScreenDeployStatus.fallbackManual;
    }
  }

  /// 发起 Shizuku 权限授权并返回刷新后的背屏部署状态
  Future<RearScreenDeployStatus> requestShizukuPermission() async {
    if (!_supportsNative || defaultTargetPlatform != TargetPlatform.android) {
      return RearScreenDeployStatus.fallbackManual;
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'requestShizukuPermission',
      );
      if (raw == null) return RearScreenDeployStatus.fallbackManual;
      return RearScreenDeployStatus.fromMap(raw);
    } on MissingPluginException {
      return RearScreenDeployStatus.fallbackManual;
    } on PlatformException {
      return RearScreenDeployStatus.fallbackManual;
    }
  }

  /// 打开 Shizuku 应用引导用户启动无线调试服务
  Future<bool> openShizukuApp() async {
    if (!_supportsNative || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final opened = await _channel.invokeMethod<bool>('openShizukuApp');
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 还原指定背屏槽位的原始系统壁纸备份
  Future<({bool ok, String message, String? errorCode})> restoreRearScreenSlot(
    String slotId,
  ) async {
    if (!_supportsNative || defaultTargetPlatform != TargetPlatform.android) {
      return (
        ok: false,
        message: '请在 Android 真机还原背屏壁纸。',
        errorCode: 'unsupported',
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'restoreRearScreenSlot',
        {'slotId': slotId},
      );
      if (raw == null) {
        return (
          ok: false,
          message: '原生还原未返回结果。',
          errorCode: 'empty',
        );
      }
      final ok = (raw['ok'] as bool?) ?? false;
      final errorCode = raw['errorCode'] as String?;
      final message = (raw['message'] as String?) ??
          (ok ? '已还原原系统壁纸，请前往妙享背屏点选应用。' : '还原原壁纸失败。');
      return (ok: ok, message: message, errorCode: errorCode);
    } on MissingPluginException {
      return (
        ok: false,
        message: '当前平台未挂载背屏还原通道。',
        errorCode: 'unsupported',
      );
    } on PlatformException catch (e) {
      return (
        ok: false,
        message: e.message ?? '还原原壁纸失败。',
        errorCode: e.code,
      );
    }
  }

  /// 导出小米 17 Pro 妙享背屏 MAML 包（Download 默认通道 / Shizuku 免 Root 直写）
  Future<RearScreenExportResult> exportRearScreenBundle({
    required RearScreenCalibration calibration,
    required bool preferShizuku,
    required String manifestXml,
    required String indexHtml,
    Uint8List? rivAssetBytes,
    String? slotId,
  }) async {
    if (!_supportsNative) {
      return RearScreenExportResult(
        success: true,
        channel: preferShizuku ? 'shizuku_preview' : 'download_preview',
        outputPath: 'Download/PocketPet/rearscreen/rearscreen.zip',
        message:
            '当前为 Web 预览环境：已按 ${calibration.canvasWidth}×${calibration.canvasHeight} 校验生成 manifest.xml（${manifestXml.length} B）与内联 index.html（${(indexHtml.length / 1024).toStringAsFixed(1)} KB）${rivAssetBytes != null ? ' 及 pet.riv（${(rivAssetBytes.length / 1024).toStringAsFixed(1)} KB）' : ''}，请在 Android 真机执行实际落盘。',
      );
    }

    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'exportRearScreenBundle',
        {
          'calibrationJson': jsonEncode(calibration.toJson()),
          'preferShizuku': preferShizuku,
          'manifestXml': manifestXml,
          'indexHtml': indexHtml,
          if (rivAssetBytes != null && rivAssetBytes.isNotEmpty)
            'rivAssetBytes': rivAssetBytes,
          if (slotId != null && slotId.isNotEmpty) 'slotId': slotId,
        },
      );
      if (result == null) {
        return const RearScreenExportResult(
          success: false,
          channel: 'unknown',
          outputPath: '',
          message: '原生导出未返回结果',
        );
      }
      return RearScreenExportResult(
        success: (result['success'] as bool?) ?? false,
        channel: (result['channel'] as String?) ?? 'download',
        outputPath: (result['outputPath'] as String?) ?? '',
        message: (result['message'] as String?) ?? '',
        slotId: result['slotId'] as String?,
        repaired: (result['repaired'] as bool?) ?? false,
        errorCode: result['errorCode'] as String?,
      );
    } on MissingPluginException {
      return const RearScreenExportResult(
        success: false,
        channel: 'unsupported',
        outputPath: '',
        message: '当前平台未挂载背屏导出原生通道',
      );
    } on PlatformException catch (e) {
      return RearScreenExportResult(
        success: false,
        channel: 'error',
        outputPath: '',
        message: e.message ?? '背屏导出失败',
      );
    }
  }

  /// 一键跳转小米 17 Pro 妙享背屏设置页或 AI 壁纸列表（仅 Android 真机可用）
  Future<bool> openRearScreenSettings({
    bool preferAiWallpaperList = false,
  }) async {
    if (!_supportsNative) return false;
    try {
      final opened = await _channel.invokeMethod<bool>(
        'openRearScreenSettings',
        {'preferAiWallpaperList': preferAiWallpaperList},
      );
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 同步 iOS Live Activities / 灵动岛与桌面小组件状态
  Future<void> syncIosLiveActivity({
    required bool enabled,
    required PocketPetSnapshot snapshot,
  }) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('syncIosLiveActivity', {
        'enabled': enabled,
        'snapshotJson': jsonEncode(snapshot.toJson()),
      });
    } on MissingPluginException {
      // Android 与桌面环境安全忽略
    } on PlatformException {
      // 忽略系统受限异常
    }
  }

  /// 保存 Mac 协同桥接地址与 Bearer Token，供 Android 原生 ContentProvider 息屏直回决策使用
  Future<void> saveBridgeCredentials({
    required String baseUrl,
    required String bearerToken,
  }) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('saveBridgeCredentials', {
        'baseUrl': baseUrl,
        'bearerToken': bearerToken,
      });
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  /// 查询并刷新 Android 小米手环 Interconnect 状态（无 AAR 或非 Android 时优雅降级）
  Future<BandBridgeStatus> getBandBridgeStatus() async {
    if (!_supportsNative) return BandBridgeStatus.sdkUnavailable;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getBandBridgeStatus',
      );
      if (raw == null) return BandBridgeStatus.sdkUnavailable;
      return BandBridgeStatus.fromMap(raw);
    } on MissingPluginException {
      return BandBridgeStatus.sdkUnavailable;
    } on PlatformException {
      return BandBridgeStatus.sdkUnavailable;
    }
  }

  /// 发起小米手环 Interconnect 互联权限申请（Permission.DEVICE_MANAGER）
  Future<BandBridgeStatus> requestBandAuth() async {
    if (!_supportsNative) return BandBridgeStatus.sdkUnavailable;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'requestBandAuth',
      );
      if (raw == null) return BandBridgeStatus.sdkUnavailable;
      return BandBridgeStatus.fromMap(raw);
    } on MissingPluginException {
      return BandBridgeStatus.sdkUnavailable;
    } on PlatformException catch (e) {
      return BandBridgeStatus(
        status: 'disconnected',
        sdkAvailable: false,
        connected: false,
        lastError: e.message ?? '申请手环互联授权失败',
      );
    }
  }

  /// 立即将最新预序列化的精简快照推送到已连接小米手环
  Future<BandBridgeStatus> syncBandSnapshotNow() async {
    if (!_supportsNative) return BandBridgeStatus.sdkUnavailable;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'syncBandSnapshotNow',
      );
      if (raw == null) return BandBridgeStatus.sdkUnavailable;
      return BandBridgeStatus.fromMap(raw);
    } on MissingPluginException {
      return BandBridgeStatus.sdkUnavailable;
    } on PlatformException catch (e) {
      return BandBridgeStatus(
        status: 'disconnected',
        sdkAvailable: false,
        connected: false,
        lastError: e.message ?? '同步精简快照失败',
      );
    }
  }

  /// 导出小米手环侧载包（manifest.json + AstroBox 安装指引 + 可选同源签名 .rpk）至 Download/PocketPet/band/
  Future<BandSideloadExportResult> exportBandSideloadBundle({
    required String manifestJson,
    Uint8List? rpkBytes,
  }) async {
    if (!_supportsNative) {
      return const BandSideloadExportResult(
        success: true,
        hasRpk: false,
        outputPath: 'Download/PocketPet/band/BAND_INSTALL_STEPS.txt',
        message: '当前为 Web 预览环境：已校验小米手环 9 manifest.json，请在 Android 真机执行导出并用 AstroBox 侧载。',
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'exportBandSideloadBundle',
        {
          'manifestJson': manifestJson,
          if (rpkBytes != null && rpkBytes.isNotEmpty) 'rpkBytes': rpkBytes,
        },
      );
      if (raw == null) {
        return const BandSideloadExportResult(
          success: false,
          hasRpk: false,
          outputPath: '',
          message: '原生导出未返回结果',
        );
      }
      return BandSideloadExportResult(
        success: (raw['success'] as bool?) ?? false,
        hasRpk: (raw['hasRpk'] as bool?) ?? false,
        outputPath: (raw['outputPath'] as String?) ?? '',
        message: (raw['message'] as String?) ?? '',
      );
    } on MissingPluginException {
      return const BandSideloadExportResult(
        success: false,
        hasRpk: false,
        outputPath: '',
        message: '当前平台未挂载小米手环侧载导出通道',
      );
    } on PlatformException catch (e) {
      return BandSideloadExportResult(
        success: false,
        hasRpk: false,
        outputPath: '',
        message: e.message ?? '导出手环侧载指引失败',
      );
    }
  }

  /// 一键拉起「小米运动健康」App（仅 Android 真机且已安装时有效）
  Future<bool> openMiFitnessApp() async {
    if (!_supportsNative) return false;
    try {
      final opened = await _channel.invokeMethod<bool>('openMiFitnessApp');
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
