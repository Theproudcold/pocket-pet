part of '../native_bridge.dart';

/// 负责系统通知预约权限与触觉、窑瓷音效及本机语音识别通道
mixin _NativeBridgeNotificationsMediaMixin on _NativeBridgeBase {
  /// 查询系统通知权限（Web 预览与宿主未挂载原生通道时返回 unsupported）
  Future<NotificationPermissionStatus> getNotificationPermissionStatus() async {
    if (!_supportsNative) return NotificationPermissionStatus.unsupported;
    try {
      final raw = await _channel.invokeMethod<String>(
        'getNotificationPermissionStatus',
      );
      return NotificationPermissionStatus.fromWire(raw);
    } on MissingPluginException {
      return NotificationPermissionStatus.unsupported;
    } on PlatformException {
      return NotificationPermissionStatus.unsupported;
    }
  }

  /// 申请系统通知权限（Android 13+ 运行时权限 / iOS 授权弹窗；永久拒绝时跳转系统设置）
  Future<NotificationPermissionStatus> requestNotificationPermission() async {
    if (!_supportsNative) return NotificationPermissionStatus.unsupported;
    try {
      final raw = await _channel.invokeMethod<String>(
        'requestNotificationPermission',
      );
      return NotificationPermissionStatus.fromWire(raw);
    } on MissingPluginException {
      return NotificationPermissionStatus.unsupported;
    } on PlatformException {
      return NotificationPermissionStatus.unsupported;
    }
  }

  /// 打开当前应用的系统通知设置页
  Future<bool> openNotificationSettings() async {
    if (!_supportsNative) return false;
    try {
      final opened = await _channel.invokeMethod<bool>(
        'openNotificationSettings',
      );
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 立即展示一条本地通知；返回是否被原生成功受理
  Future<bool> showLocalNotification(Map<String, dynamic> payload) async {
    if (!_supportsNative) return false;
    try {
      final handled = await _channel.invokeMethod<bool>(
        'showLocalNotification',
        payload,
      );
      return handled ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 全量替换定时通知预约（原生侧按稳定数字 ID 差分取消旧闹钟）
  Future<void> syncScheduledNotifications(
    List<Map<String, dynamic>> items,
  ) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('syncScheduledNotifications', {
        'items': items,
      });
    } on MissingPluginException {
      // 单元测试与非宿主平台安全忽略
    } on PlatformException {
      // 保持主流程稳定，不因通知桥异常阻塞养宠状态流转
    }
  }

  /// 取消指定通知与对应定时闹钟
  Future<void> cancelLocalNotification({
    required String id,
    required int numericId,
  }) async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('cancelLocalNotification', {
        'id': id,
        'numericId': numericId,
      });
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  /// 取消全部本地通知与定时预约
  Future<void> cancelAllLocalNotifications() async {
    if (!_supportsNative) return;
    try {
      await _channel.invokeMethod<void>('cancelAllLocalNotifications');
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }

  /// 消费冷启动时暂存的通知 Deep Link（返回并清空）
  Future<String?> consumeInitialNotificationRoute() async {
    if (!_supportsNative) return null;
    try {
      return await _channel.invokeMethod<String>(
        'consumeInitialNotificationRoute',
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 调用 Android 线性马达波形或 iOS Taptic Engine 精细反馈；返回 true 表示原生已接管
  Future<bool> playLinearHaptic({
    required String patternKey,
    required List<int> timelineMs,
  }) async {
    if (!_supportsNative) return false;
    try {
      final handled = await _channel.invokeMethod<bool>('playLinearHaptic', {
        'patternKey': patternKey,
        'timelineMs': timelineMs,
      });
      return handled ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 调用 Android SoundPool / iOS AVAudioPlayer 播放方向 A 窑瓷微声；返回 true 表示原生已受理
  Future<bool> playSoundCue({
    required String cueKey,
    required double volume,
    required bool respectSilentMode,
  }) async {
    if (!_supportsNative) return false;
    try {
      final handled = await _channel.invokeMethod<bool>('playSoundCue', {
        'cueKey': cueKey,
        'volume': volume.clamp(0.0, 1.0),
        'respectSilentMode': respectSilentMode,
      });
      return handled ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 预热高频窑瓷音频至原生低延迟播放池（冷启动或开启音效时调用一次）
  Future<void> preloadSoundCues(List<String> cueKeys) async {
    if (!_supportsNative || cueKeys.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('preloadSoundCues', {
        'cueKeys': cueKeys,
      });
    } on MissingPluginException {
      // 单元测试与非宿主平台安全忽略
    } on PlatformException {
      // 保持主流程稳定，不因预热异常影响养宠交互
    }
  }

  /// 调用系统原生 TTS 轻声播报（仅在关闭「办公静音仅字幕」时由上层触发）
  Future<bool> speakText(String text) async {
    final cleaned = text.trim();
    if (cleaned.isEmpty || !_supportsNative) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('speakText', {
        'text': cleaned,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 调用 Android / iOS 本机原生语音识别（离桌独立语音通道，零第三方插件依赖）
  Future<PhoneVoiceCaptureResult> capturePhoneVoice({
    String? prompt,
    int maxDurationSec = 4,
  }) async {
    if (!_supportsNative) {
      return const PhoneVoiceCaptureResult(
        ok: false,
        errorCode: 'unsupported',
        message: '当前为 Web 预览环境，请在 Android / iOS 真机使用本机麦克风，或直接输入文字。',
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'capturePhoneVoice',
        {
          if (prompt != null && prompt.trim().isNotEmpty) 'prompt': prompt,
          'maxDurationSec': maxDurationSec,
        },
      );
      if (raw == null) {
        return const PhoneVoiceCaptureResult(
          ok: false,
          errorCode: 'empty',
          message: '未获取到本机语音识别结果。',
        );
      }
      return PhoneVoiceCaptureResult(
        ok: (raw['ok'] as bool?) ?? false,
        transcript: (raw['transcript'] as String?)?.trim() ?? '',
        errorCode: raw['errorCode'] as String?,
        message: (raw['message'] as String?) ?? '',
      );
    } on MissingPluginException {
      return const PhoneVoiceCaptureResult(
        ok: false,
        errorCode: 'unsupported',
        message: '当前运行环境未挂载本机语音识别通道。',
      );
    } on PlatformException catch (e) {
      return PhoneVoiceCaptureResult(
        ok: false,
        errorCode: e.code,
        message: e.message ?? '本机语音收音失败',
      );
    }
  }

  /// 获取 App 专属持久化数据目录（用于存放内置离线 STT 模型等大数据文件）
  Future<String?> getAppDataDirectory() async {
    if (!_supportsNative) return null;
    try {
      final path = await _channel.invokeMethod<String>('getAppDataDirectory');
      final trimmed = path?.trim();
      return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 启动原生 16kHz 单声道 PCM 录音（Android / iOS / macOS / Windows 通用）
  Future<AudioRecordingStartResult> startAudioRecording({
    int maxDurationSec = 15,
  }) async {
    if (!_supportsNative) {
      return const AudioRecordingStartResult(
        ok: false,
        errorCode: 'unsupported',
        message: '当前为 Web 预览环境，暂不支持直接调用麦克风，请直接输入文字。',
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'startAudioRecording',
        {'maxDurationSec': maxDurationSec.clamp(1, 30)},
      );
      if (raw == null) {
        return const AudioRecordingStartResult(
          ok: false,
          errorCode: 'audio_error',
          message: '启动麦克风未返回有效状态。',
        );
      }
      return AudioRecordingStartResult(
        ok: (raw['ok'] as bool?) ?? false,
        errorCode: raw['errorCode'] as String?,
        message: (raw['message'] as String?) ?? '',
      );
    } on MissingPluginException {
      return const AudioRecordingStartResult(
        ok: false,
        errorCode: 'unsupported',
        message: '当前运行环境未实现通用麦克风录音通道。',
      );
    } on PlatformException catch (e) {
      return AudioRecordingStartResult(
        ok: false,
        errorCode: e.code,
        message: e.message ?? '启动麦克风录音失败',
      );
    }
  }

  /// 停止原生录音并返回封装好 44 字节 WAV 头的 16kHz 单声道音频
  Future<AudioRecordingStopResult> stopAudioRecording({
    bool cancel = false,
  }) async {
    if (!_supportsNative) {
      return AudioRecordingStopResult(
        ok: cancel,
        cancelled: cancel,
        errorCode: cancel ? null : 'unsupported',
        message: cancel ? '' : '当前环境不支持麦克风录音。',
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'stopAudioRecording',
        {'cancel': cancel},
      );
      if (raw == null) {
        return AudioRecordingStopResult(
          ok: cancel,
          cancelled: cancel,
          errorCode: cancel ? null : 'empty',
          message: cancel ? '' : '未获取到录音数据。',
        );
      }
      final rawBytes = raw['wavBytes'];
      Uint8List? wavBytes;
      if (rawBytes is Uint8List) {
        wavBytes = rawBytes;
      } else if (rawBytes is List<int>) {
        wavBytes = Uint8List.fromList(rawBytes);
      }
      return AudioRecordingStopResult(
        ok: (raw['ok'] as bool?) ?? false,
        cancelled: (raw['cancelled'] as bool?) ?? false,
        wavBytes: wavBytes,
        durationMs: (raw['durationMs'] as num?)?.toInt() ?? 0,
        sampleRate: (raw['sampleRate'] as num?)?.toInt() ?? 16000,
        errorCode: raw['errorCode'] as String?,
        message: (raw['message'] as String?) ?? '',
      );
    } on MissingPluginException {
      return AudioRecordingStopResult(
        ok: cancel,
        cancelled: cancel,
        errorCode: cancel ? null : 'unsupported',
        message: cancel ? '' : '当前运行环境未实现通用麦克风录音通道。',
      );
    } on PlatformException catch (e) {
      return AudioRecordingStopResult(
        ok: false,
        errorCode: e.code,
        message: e.message ?? '停止麦克风录音失败',
      );
    }
  }
}
