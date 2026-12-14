import 'dart:convert';
import 'dart:typed_data';

import '../../protocol/models.dart';

/// 设备原生硬件能力探测结果
class NativeDeviceCapabilities {
  const NativeDeviceCapabilities({
    required this.platform,
    required this.hasShizukuInstalled,
    required this.providerAuthority,
    required this.iosLiveActivitySupported,
    required this.macBridgeConfigured,
    this.hasMiFitnessInstalled = false,
    this.bandInterconnectSdkAvailable = false,
    this.bandConnectionStatus = 'sdk_unavailable',
    this.bandNodeName,
    this.desktopMultiWindowSupported = false,
  });

  final String platform;
  final bool hasShizukuInstalled;
  final String providerAuthority;
  final bool iosLiveActivitySupported;
  final bool macBridgeConfigured;
  final bool hasMiFitnessInstalled;
  final bool bandInterconnectSdkAvailable;
  final String bandConnectionStatus;
  final String? bandNodeName;

  /// 是否支持控制台与独立透明自由桌宠双窗口并存（macOS 原生双窗口宿主为 true）
  final bool desktopMultiWindowSupported;

  static const fallbackWeb = NativeDeviceCapabilities(
    platform: 'web_preview',
    hasShizukuInstalled: false,
    providerAuthority: 'content://com.pocketpet.provider/state',
    iosLiveActivitySupported: false,
    macBridgeConfigured: false,
    hasMiFitnessInstalled: false,
    bandInterconnectSdkAvailable: false,
    bandConnectionStatus: 'sdk_unavailable',
    desktopMultiWindowSupported: false,
  );
}

/// 小米手环 Interconnect 实时连接状态
class BandBridgeStatus {
  const BandBridgeStatus({
    required this.status,
    required this.sdkAvailable,
    required this.connected,
    this.nodeId,
    this.nodeName,
    this.lastSyncAt = 0,
    this.lastError,
    this.sent = false,
  });

  final String status;
  final bool sdkAvailable;
  final bool connected;
  final String? nodeId;
  final String? nodeName;
  final int lastSyncAt;
  final String? lastError;
  final bool sent;

  factory BandBridgeStatus.fromMap(Map<String, dynamic> map) {
    final status = (map['status'] as String?) ?? 'sdk_unavailable';
    return BandBridgeStatus(
      status: status,
      sdkAvailable: (map['sdkAvailable'] as bool?) ?? false,
      connected: (map['connected'] as bool?) ?? (status == 'connected'),
      nodeId: map['nodeId'] as String?,
      nodeName: map['nodeName'] as String?,
      lastSyncAt: (map['lastSyncAt'] as num?)?.toInt() ?? 0,
      lastError: map['lastError'] as String?,
      sent: (map['sent'] as bool?) ?? false,
    );
  }

  static const sdkUnavailable = BandBridgeStatus(
    status: 'sdk_unavailable',
    sdkAvailable: false,
    connected: false,
    lastError: '当前构建未内置小米穿戴互联 SDK（xms-wearable-lib AAR），已自动降级为 L0 腕上通知模式。',
  );
}

/// 小米手环 .rpk / AstroBox 侧载指引导出结果
class BandSideloadExportResult {
  const BandSideloadExportResult({
    required this.success,
    required this.hasRpk,
    required this.outputPath,
    required this.message,
  });

  final bool success;
  final bool hasRpk;
  final String outputPath;
  final String message;
}

/// 小米 17 Pro 妙享背屏单个 AI 壁纸槽位探测信息
class RearScreenSlotInfo {
  const RearScreenSlotInfo({
    required this.slotId,
    required this.hasPocketPet,
    required this.healthy,
    required this.hasBackup,
    this.sizeBytes = 0,
    this.lastModifiedMs = 0,
  });

  final String slotId;
  final bool hasPocketPet;
  final bool healthy;
  final bool hasBackup;
  final int sizeBytes;
  final int lastModifiedMs;

  bool get needsRepair => hasPocketPet && !healthy;

  /// 仅当槽位存在原壁纸备份且当前被 Pocket Pet 占用或包体异常时，才允许触发「还原原壁纸」
  bool get canRestore => hasBackup && (hasPocketPet || !healthy);

  String get shortLabel =>
      slotId.length > 8 ? slotId.substring(0, 8) : slotId;

  factory RearScreenSlotInfo.fromMap(Map<String, dynamic> map) {
    return RearScreenSlotInfo(
      slotId: (map['slotId'] as String?) ?? '',
      hasPocketPet: (map['hasPocketPet'] as bool?) ?? false,
      healthy: (map['healthy'] as bool?) ?? false,
      hasBackup: (map['hasBackup'] as bool?) ?? false,
      sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
      lastModifiedMs: (map['lastModifiedMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 背屏部署环境与 Shizuku 状态探测结果
class RearScreenDeployStatus {
  const RearScreenDeployStatus({
    required this.shizukuState,
    this.shizukuVersion = 0,
    this.slots = const [],
    this.defaultSlotId,
    this.targetDirPath =
        'Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml',
    this.message = '',
  });

  /// 'not_installed' | 'not_running' | 'unauthorized' | 'ready'
  final String shizukuState;
  final int shizukuVersion;
  final List<RearScreenSlotInfo> slots;
  final String? defaultSlotId;
  final String targetDirPath;
  final String message;

  static const fallbackManual = RearScreenDeployStatus(
    shizukuState: 'not_installed',
    shizukuVersion: 0,
    slots: [],
    targetDirPath:
        'Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml',
    message: '手动导出模式',
  );

  factory RearScreenDeployStatus.fromMap(Map<String, dynamic> map) {
    final rawSlots = map['slots'] as List<dynamic>? ?? const [];
    final parsedSlots = <RearScreenSlotInfo>[];
    for (final item in rawSlots) {
      if (item is Map) {
        final normalized = item.map((k, v) => MapEntry(k.toString(), v));
        final slot = RearScreenSlotInfo.fromMap(normalized);
        if (slot.slotId.isNotEmpty) {
          parsedSlots.add(slot);
        }
      }
    }
    return RearScreenDeployStatus(
      shizukuState: (map['shizukuState'] as String?) ?? 'not_installed',
      shizukuVersion: (map['shizukuVersion'] as num?)?.toInt() ?? 0,
      slots: parsedSlots,
      defaultSlotId: map['defaultSlotId'] as String?,
      targetDirPath: (map['targetDirPath'] as String?) ??
          'Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml',
      message: (map['message'] as String?) ?? '',
    );
  }
}

/// 背屏 MAML 资源包双通道导出结果
class RearScreenExportResult {
  const RearScreenExportResult({
    required this.success,
    required this.channel,
    required this.outputPath,
    required this.message,
    this.slotId,
    this.repaired = false,
    this.errorCode,
  });

  final bool success;
  final String channel;
  final String outputPath;
  final String message;
  final String? slotId;
  final bool repaired;
  final String? errorCode;
}

/// 小米 17 Pro 背屏离线期间写入 SQLite 的待合并动作记录
class PendingRearActionRecord {
  const PendingRearActionRecord({
    required this.id,
    required this.actionType,
    required this.payloadJson,
    required this.createdAt,
  });

  final int id;
  final String actionType;
  final String payloadJson;
  final int createdAt;

  PetAction? tryParseAction() {
    try {
      final map = jsonDecode(payloadJson) as Map<String, dynamic>;
      if (map['type'] != actionType) return null;
      return PetAction.fromJson(map);
    } catch (_) {
      return null;
    }
  }
}

/// 桌面窗口形态（标准宽屏工作台 vs 无边框透明自由桌宠）
enum DesktopWindowMode {
  standard('standard'),
  pet('pet'),
  mini('mini');

  const DesktopWindowMode(this.wireValue);
  final String wireValue;
}

/// 本机桌面连接器自动探测结果（来自 ~/.pocket-pet/bridge-config.json，仅桌面端使用）
class LocalBridgeDiscovery {
  const LocalBridgeDiscovery({
    required this.baseUrl,
    required this.bearerToken,
    this.bridgeId,
    this.port = 18765,
  });

  final String baseUrl;
  final String bearerToken;
  final String? bridgeId;
  final int port;
}

/// 桌面端一键自动拉起/托管本机连接器结果
class LocalBridgeLaunchResult {
  const LocalBridgeLaunchResult({
    required this.ok,
    required this.started,
    required this.running,
    required this.message,
    this.config,
  });

  final bool ok;
  final bool started;
  final bool running;
  final String message;
  final LocalBridgeDiscovery? config;
}

/// 离桌本机原生语音识别结果
class PhoneVoiceCaptureResult {
  const PhoneVoiceCaptureResult({
    required this.ok,
    this.transcript = '',
    this.errorCode,
    this.message = '',
  });

  final bool ok;
  final String transcript;
  final String? errorCode;
  final String message;
}

/// 16kHz Mono PCM/WAV 通用录音启动结果
class AudioRecordingStartResult {
  const AudioRecordingStartResult({
    required this.ok,
    this.errorCode,
    this.message = '',
  });

  final bool ok;
  final String? errorCode;
  final String message;
}

/// 16kHz Mono PCM/WAV 通用录音停止结果
class AudioRecordingStopResult {
  const AudioRecordingStopResult({
    required this.ok,
    this.cancelled = false,
    this.wavBytes,
    this.durationMs = 0,
    this.sampleRate = 16000,
    this.errorCode,
    this.message = '',
  });

  final bool ok;
  final bool cancelled;
  final Uint8List? wavBytes;
  final int durationMs;
  final int sampleRate;
  final String? errorCode;
  final String message;
}

/// 排查诊断导出结果（供全端统一导出路径与桌面目录定位使用）
class DiagnosticExportResult {
  const DiagnosticExportResult({
    required this.ok,
    required this.channel,
    required this.message,
    this.filePath,
    this.canRevealInExplorer = false,
  });

  final bool ok;
  final String channel;
  final String? filePath;
  final String message;
  final bool canRevealInExplorer;
}
