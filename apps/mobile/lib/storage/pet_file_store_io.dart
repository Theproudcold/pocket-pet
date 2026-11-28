import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Windows / Linux 桌面端基于 `dart:io` 的零依赖原子 JSON 持久化存储
/// （替代无官方实现的 sqflite，采用 `.tmp` 写入后原子替换防止掉电损坏存档）
class PetFileStore {
  PetFileStore({String? overridePath}) : _overridePath = overridePath;

  final String? _overridePath;

  bool get isSupported => resolveFilePath() != null;

  String? resolveFilePath() {
    final explicit = _overridePath?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;

    final env = Platform.environment;
    if (Platform.isWindows) {
      final localAppData = env['LOCALAPPDATA']?.trim();
      if (localAppData != null && localAppData.isNotEmpty) {
        return p.join(localAppData, 'PocketPet', 'pocket_pet_state.json');
      }
      final userProfile = env['USERPROFILE']?.trim();
      if (userProfile != null && userProfile.isNotEmpty) {
        return p.join(userProfile, '.pocket-pet', 'pocket_pet_state.json');
      }
      return null;
    }

    if (Platform.isLinux) {
      final xdgData = env['XDG_DATA_HOME']?.trim();
      if (xdgData != null && xdgData.isNotEmpty) {
        return p.join(xdgData, 'pocket-pet', 'pocket_pet_state.json');
      }
      final home = env['HOME']?.trim();
      if (home != null && home.isNotEmpty) {
        return p.join(
          home,
          '.local',
          'share',
          'pocket-pet',
          'pocket_pet_state.json',
        );
      }
      return null;
    }

    return null;
  }

  Future<Map<String, dynamic>?> readJsonMap() async {
    final targetPath = resolveFilePath();
    if (targetPath == null) return null;
    final file = File(targetPath);
    try {
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
      return null;
    } catch (_) {
      // 文件损坏或不可读时不阻断启动，上层回落默认状态
      return null;
    }
  }

  Future<void> writeJsonMap(Map<String, dynamic> data) async {
    final targetPath = resolveFilePath();
    if (targetPath == null) return;
    final targetFile = File(targetPath);
    final tmpFile = File('$targetPath.tmp');
    try {
      await targetFile.parent.create(recursive: true);
      final encoded = jsonEncode(data);
      await tmpFile.writeAsString(encoded, flush: true);
      await tmpFile.rename(targetPath);
    } catch (_) {
      // 清理残留临时文件，避免影响后续写入
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {
        // 忽略清理失败
      }
    }
  }
}

/// 跨平台读取本机桌面连接器配置 `~/.pocket-pet/bridge-config.json`（Windows 使用 USERPROFILE）
Future<Map<String, dynamic>?> readLocalBridgeConfigFromHome({
  String? overridePath,
}) async {
  String? configPath = overridePath?.trim();
  if (configPath == null || configPath.isEmpty) {
    final env = Platform.environment;
    final home = Platform.isWindows
        ? (env['USERPROFILE']?.trim().isNotEmpty == true
            ? env['USERPROFILE']!.trim()
            : env['HOME']?.trim())
        : env['HOME']?.trim();
    if (home == null || home.isEmpty) return null;
    configPath = p.join(home, '.pocket-pet', 'bridge-config.json');
  }

  final file = File(configPath);
  try {
    if (!await file.exists()) return null;
    final raw = await file.readAsString();
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final root = decoded.map((k, v) => MapEntry(k.toString(), v));
    final token = (root['bearerToken'] as String?)?.trim() ?? '';
    if (token.isEmpty) return null;
    final port = (root['port'] as num?)?.toInt() ?? 18765;
    return {
      'baseUrl': 'http://127.0.0.1:$port',
      'bearerToken': token,
      'bridgeId': (root['bridgeId'] as String?) ?? '',
      'port': port,
    };
  } catch (_) {
    return null;
  }
}
