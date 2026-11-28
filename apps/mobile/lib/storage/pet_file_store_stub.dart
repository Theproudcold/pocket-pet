/// Web 等无文件系统环境的持久化占位实现
class PetFileStore {
  const PetFileStore({String? overridePath});

  bool get isSupported => false;

  Future<Map<String, dynamic>?> readJsonMap() async => null;

  Future<void> writeJsonMap(Map<String, dynamic> data) async {}
}

/// Web 环境不读取本地 `~/.pocket-pet/bridge-config.json`
Future<Map<String, dynamic>?> readLocalBridgeConfigFromHome({
  String? overridePath,
}) async =>
    null;
