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

/// Web 环境不支持后台拉起本机桌面连接器
Future<Map<String, dynamic>> ensureLocalBridgeRunningDesktop({
  String? bridgeConfigOverridePath,
}) async =>
    const {
      'ok': false,
      'started': false,
      'running': false,
      'message': '当前 Web 环境暂不支持拉起桌面连接器',
    };
