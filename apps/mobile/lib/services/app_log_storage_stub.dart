/// Web 等无本地文件系统环境的日志存储占位实现
class AppLogFileSink {
  AppLogFileSink({
    required String directoryPath,
    String fileName = 'app.jsonl',
    int maxBytes = 1024 * 1024,
    int maxFiles = 3,
  });

  String get filePath => '';

  void appendLine(String line) {}

  Future<void> flush() async {}

  Future<List<String>> readRecentLines({int limit = 250}) async => const [];

  Future<void> clear() async {}
}

/// Web 环境不直接探测宿主机本地桌面连接器日志文件
Future<Map<String, String>> readLocalDesktopBridgeLogs({
  String? homeOverride,
}) async =>
    const {};

/// Web 环境不支持直接写本地文件导出目录
Future<String?> writeDesktopDiagnosticBundleFile({
  required String fileName,
  required String content,
  String? overrideDirectory,
}) async =>
    null;

/// Web 环境不自动推导本机日志目录
String? resolveDefaultDesktopLogDir({String? homeOverride}) => null;
