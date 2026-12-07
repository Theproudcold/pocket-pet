import 'native_bridge.dart';

/// 跨端原生安全凭据仓规范键名（与 iOS/macOS Keychain、Android Keystore、Windows DPAPI 对齐）
abstract final class SecureSecretKeys {
  static const String bridgeBearerToken = 'bridge_bearer_token';
  static const String aiModelApiKey = 'ai_model_api_key';
  static const String sttApiKey = 'stt_api_key';

  static final RegExp _safeKeyPattern = RegExp(r'^[a-z0-9_.-]{1,64}$');

  /// 校验凭据键名仅包含 ASCII 小写字母、数字、下划线、点与连字符，禁止 `..` 回溯
  static bool isSafeKey(String key) {
    if (key.isEmpty || key.contains('..')) return false;
    return _safeKeyPattern.hasMatch(key);
  }
}

/// 原生安全凭据存储抽象（生产走系统原生加密仓，单测可注入内存/空实现替身）
abstract interface class SecureSecretStore {
  Future<String?> read(String key);

  Future<bool> write(String key, String value);

  Future<bool> delete(String key);
}

/// 基于 MethodChannel（`com.pocketpet/native_bridge`）的全端原生安全凭据存储实现
class NativeSecureSecretStore implements SecureSecretStore {
  NativeSecureSecretStore([NativeBridge? bridge])
      : _bridge = bridge ?? NativeBridge.instance;

  final NativeBridge _bridge;

  @override
  Future<String?> read(String key) async {
    if (!SecureSecretKeys.isSafeKey(key)) return null;
    return _bridge.readSecureSecret(key);
  }

  @override
  Future<bool> write(String key, String value) async {
    if (!SecureSecretKeys.isSafeKey(key)) return false;
    return _bridge.writeSecureSecret(key, value);
  }

  @override
  Future<bool> delete(String key) async {
    if (!SecureSecretKeys.isSafeKey(key)) return false;
    return _bridge.deleteSecureSecret(key);
  }
}

/// 空操作凭据存储实现（供纯内存测试与不支持原生加密仓的环境平滑降级）
class NoopSecureSecretStore implements SecureSecretStore {
  const NoopSecureSecretStore();

  @override
  Future<String?> read(String key) async => null;

  @override
  Future<bool> write(String key, String value) async => false;

  @override
  Future<bool> delete(String key) async => false;
}

/// 纯内存凭据存储实现（供单元测试端到端验证脱敏落盘、重hydration 与自动迁移）
class MemorySecureSecretStore implements SecureSecretStore {
  final Map<String, String> _secrets = <String, String>{};

  /// 检查内存加密仓中是否存在指定键（仅用于测试断言）
  bool containsKey(String key) => _secrets.containsKey(key);

  /// 读取当前内存加密仓中的指定键值（仅用于测试断言）
  String? peek(String key) => _secrets[key];

  @override
  Future<String?> read(String key) async {
    if (!SecureSecretKeys.isSafeKey(key)) return null;
    return _secrets[key];
  }

  @override
  Future<bool> write(String key, String value) async {
    if (!SecureSecretKeys.isSafeKey(key)) return false;
    if (value.isEmpty) {
      _secrets.remove(key);
      return true;
    }
    _secrets[key] = value;
    return true;
  }

  @override
  Future<bool> delete(String key) async {
    if (!SecureSecretKeys.isSafeKey(key)) return false;
    _secrets.remove(key);
    return true;
  }
}
