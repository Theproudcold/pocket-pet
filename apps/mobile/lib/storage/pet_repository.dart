import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../engine/band_projection.dart';
import '../engine/pet_engine.dart';
import '../protocol/decision_history.dart';
import '../protocol/models.dart';
import '../services/ai_model_client.dart';
import '../services/app_logger.dart';
import '../services/desktop_pet_controller.dart';
import '../services/mac_bridge_client.dart';
import '../services/native_bridge.dart';
import '../services/notification_models.dart';
import '../services/secure_secret_store.dart';
import '../services/sound_models.dart';
import '../services/stt/stt_config.dart';
import '../services/voice_timeline.dart';
import '../widgets/pet_rive_contract.dart';
import 'pet_backup_codec.dart';
import 'pet_file_store_stub.dart'
    if (dart.library.io) 'pet_file_store_io.dart';

// 持久化层返回结果（已自动合并离线背屏/手环动作并完成时间戳结算）
class HydratedPetState {
  const HydratedPetState({
    required this.snapshot,
    required this.history,
    required this.mergedRearActionCount,
    this.resolvedRearDecisions = const [],
    this.hasBandResolvedDecision = false,
  });

  final PocketPetSnapshot snapshot;
  final List<DecisionHistoryEntry> history;
  final int mergedRearActionCount;
  final List<DecisionResolution> resolvedRearDecisions;
  final bool hasBandResolvedDecision;
}

// 统一本地持久化仓储
// Android / iOS / macOS 直连共享 SQLite 文件 pocket_pet.db（WAL 模式，与 Android Kotlin ContentProvider 同库零复制），
// Windows / Linux 采用零原生依赖的原子 JSON 文件存储，Web 预览与单元测试自动降级为内存后端。
class PetRepository {
  PetRepository({
    this.useMemoryOnly = false,
    String? fileStorePath,
    SecureSecretStore? secretStore,
  })  : _explicitFileStorePath = fileStorePath,
        _fileStore = PetFileStore(overridePath: fileStorePath),
        _secretStore = secretStore ??
            (useMemoryOnly
                ? const NoopSecureSecretStore()
                : NativeSecureSecretStore());

  static const String dbFileName = 'pocket_pet.db';
  static const String notificationPreferencesKey = 'notification_preferences';
  static const String soundPreferencesKey = 'sound_preferences';
  static const String macBridgeConfigKey = 'mac_bridge_config';
  static const String voiceTimelineKey = 'voice_timeline';
  static const String bandSnapshotLiteKey = 'band_snapshot_lite_json';
  static const String desktopPetPreferencesKey = 'desktop_pet_preferences';
  static const String randomActionsEnabledKey = 'pet_random_actions_enabled';
  static const String aiModelConfigKey = 'ai_model_config';
  static const String sttConfigKey = 'stt_config';
  static const String clientDeviceIdKey = 'client_device_id';
  static const String debugLogEnabledKey = 'debug_log_enabled';
  final bool useMemoryOnly;
  final String? _explicitFileStorePath;
  final PetFileStore _fileStore;
  final SecureSecretStore _secretStore;
  bool _bridgeTokenSecured = false;
  bool _bridgeTokenNeedsScrub = false;
  bool _aiApiKeySecured = false;
  bool _aiApiKeyNeedsScrub = false;
  bool _sttApiKeySecured = false;
  bool _sttApiKeyNeedsScrub = false;

  Database? _db;
  Future<Database?>? _openingDb;
  bool _fileStoreLoaded = false;
  Future<void>? _loadingFileStore;
  Future<void> _fileWriteQueue = Future<void>.value();
  PocketPetSnapshot? _memorySnapshot;
  String? _lastSavedSnapshotJson;
  String? _memoryBandSnapshotLiteJson;
  final List<DecisionHistoryEntry> _memoryHistory = [];
  List<VoiceTimelineEntry> _memoryVoiceTimeline = const [];
  NotificationPreferences? _memoryNotificationPrefs;
  SoundPreferences? _memorySoundPrefs;
  DesktopPetPreferences? _memoryDesktopPetPrefs;
  bool? _memoryRandomActionsEnabled;
  MacBridgeConfig? _memoryMacBridgeConfig;
  AiModelConfig? _memoryAiModelConfig;
  SttConfig? _memorySttConfig;
  String? _memoryClientDeviceId;
  bool? _memoryDebugLogEnabled;
  bool _appPreferencesEnsured = false;

  bool get _shouldUseFileStore =>
      !useMemoryOnly &&
      !kIsWeb &&
      (_explicitFileStorePath != null ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  bool get _shouldUseSqflite =>
      !useMemoryOnly &&
      !kIsWeb &&
      _explicitFileStorePath == null &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  /// 懒加载 Windows / Linux 原子 JSON 状态文件，幂等合并至内存缓存
  Future<void> _ensureFileStoreLoaded() async {
    if (!_shouldUseFileStore || _fileStoreLoaded) return;
    final inFlight = _loadingFileStore;
    if (inFlight != null) {
      await inFlight;
      return;
    }
    final future = _loadFileStoreInternal();
    _loadingFileStore = future;
    try {
      await future;
    } finally {
      if (identical(_loadingFileStore, future)) {
        _loadingFileStore = null;
      }
    }
  }

  Future<void> _loadFileStoreInternal() async {
    final data = await _fileStore.readJsonMap();
    _fileStoreLoaded = true;
    if (data == null) return;

    final rawSnap = data['snapshot'];
    if (rawSnap is Map) {
      try {
        _memorySnapshot = PocketPetSnapshot.fromJson(
          rawSnap.map((k, v) => MapEntry(k.toString(), v)),
        );
        _lastSavedSnapshotJson = jsonEncode(_memorySnapshot!.toJson());
      } catch (err) {
        AppLogger.instance.warn('storage', '桌面存档快照解析失败', error: err);
      }
    }

    final rawBandLite = data[bandSnapshotLiteKey];
    if (rawBandLite is String && rawBandLite.isNotEmpty) {
      _memoryBandSnapshotLiteJson = rawBandLite;
    }

    final rawHistory = data['history'];
    if (rawHistory is List) {
      _memoryHistory.clear();
      for (final item in rawHistory.take(50)) {
        if (item is Map) {
          try {
            final map = item.map((k, v) => MapEntry(k.toString(), v));
            final dec = map['decision'];
            if (dec is Map) {
              _memoryHistory.add(
                DecisionHistoryEntry(
                  decision: PendingDecision.fromJson(
                    dec.map((k, v) => MapEntry(k.toString(), v)),
                  ),
                  outcome: (map['outcome'] as String?) ?? 'approved',
                  resolvedAt: (map['resolvedAt'] as num?)?.toInt() ?? 0,
                  selectedOptionLabel: map['selectedOptionLabel'] as String?,
                  resolvedFrom: map['resolvedFrom'] as String?,
                  voiceNote: map['voiceNote'] as String?,
                ),
              );
            }
          } catch (_) {}
        }
      }
    }

    final rawVoice = data[voiceTimelineKey];
    if (rawVoice is List) {
      final parsed = <VoiceTimelineEntry>[];
      for (final item in rawVoice.take(kMaxVoiceTimelineEntries)) {
        if (item is Map) {
          try {
            parsed.add(
              VoiceTimelineEntry.fromJson(
                item.map((k, v) => MapEntry(k.toString(), v)),
              ),
            );
          } catch (_) {}
        }
      }
      _memoryVoiceTimeline = parsed;
    }

    final rawNotif = data[notificationPreferencesKey];
    if (rawNotif is Map) {
      try {
        _memoryNotificationPrefs = NotificationPreferences.fromJson(
          rawNotif.map((k, v) => MapEntry(k.toString(), v)),
        );
      } catch (_) {}
    }

    final rawSound = data[soundPreferencesKey];
    if (rawSound is Map) {
      try {
        _memorySoundPrefs = SoundPreferences.fromJson(
          rawSound.map((k, v) => MapEntry(k.toString(), v)),
        );
      } catch (_) {}
    }

    final rawDesktop = data[desktopPetPreferencesKey];
    if (rawDesktop is Map) {
      try {
        _memoryDesktopPetPrefs = DesktopPetPreferences.fromJson(
          rawDesktop.map((k, v) => MapEntry(k.toString(), v)),
        );
      } catch (_) {}
    }

    final rawRandom = data[randomActionsEnabledKey];
    if (rawRandom is bool) {
      _memoryRandomActionsEnabled = rawRandom;
    }

    final rawBridge = data[macBridgeConfigKey];
    if (rawBridge is Map) {
      try {
        final bridgeMap = rawBridge.map((k, v) => MapEntry(k.toString(), v));
        final parsed = MacBridgeConfig.fromJson(bridgeMap);
        final hasInlineToken = parsed.bearerToken.trim().isNotEmpty;
        _bridgeTokenNeedsScrub = hasInlineToken;
        _bridgeTokenSecured =
            bridgeMap['tokenStoredSecurely'] == true && !hasInlineToken;
        _memoryMacBridgeConfig = parsed;
      } catch (_) {}
    }

    final rawAi = data[aiModelConfigKey];
    if (rawAi is Map) {
      try {
        final aiMap = rawAi.map((k, v) => MapEntry(k.toString(), v));
        final parsed = AiModelConfig.fromJson(aiMap);
        final hasInlineKey = parsed.trimmedApiKey.isNotEmpty;
        _aiApiKeyNeedsScrub = hasInlineKey;
        _aiApiKeySecured =
            aiMap['apiKeyStoredSecurely'] == true && !hasInlineKey;
        _memoryAiModelConfig = parsed;
      } catch (_) {}
    }

    final rawStt = data[sttConfigKey];
    if (rawStt is Map) {
      try {
        final sttMap = rawStt.map((k, v) => MapEntry(k.toString(), v));
        final parsed = SttConfig.fromJson(sttMap);
        final hasInlineKey = parsed.trimmedApiKey.isNotEmpty;
        _sttApiKeyNeedsScrub = hasInlineKey;
        _sttApiKeySecured =
            sttMap['apiKeyStoredSecurely'] == true && !hasInlineKey;
        _memorySttConfig = parsed;
      } catch (_) {}
    }

    final rawDeviceId = data[clientDeviceIdKey];
    if (rawDeviceId is String && rawDeviceId.trim().isNotEmpty) {
      _memoryClientDeviceId = rawDeviceId.trim();
    }

    final rawDebugLog = data[debugLogEnabledKey];
    if (rawDebugLog is bool) {
      _memoryDebugLogEnabled = rawDebugLog;
    }
  }

  /// 串行原子落盘 Windows / Linux 完整状态文件，防止高频写操作产生 `.tmp` 竞争
  Future<void> _flushFileStore() async {
    if (!_shouldUseFileStore) return;
    final payload = <String, dynamic>{
      'schemaVersion': 1,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
      if (_memorySnapshot != null) 'snapshot': _memorySnapshot!.toJson(),
      if (_memoryBandSnapshotLiteJson != null)
        bandSnapshotLiteKey: _memoryBandSnapshotLiteJson,
      'history': _memoryHistory
          .take(50)
          .map(
            (e) => {
              'decision': e.decision.toJson(),
              'outcome': e.outcome,
              'resolvedAt': e.resolvedAt,
              if (e.selectedOptionLabel != null)
                'selectedOptionLabel': e.selectedOptionLabel,
              if (e.resolvedFrom != null) 'resolvedFrom': e.resolvedFrom,
              if (e.voiceNote != null) 'voiceNote': e.voiceNote,
            },
          )
          .toList(growable: false),
      voiceTimelineKey: _memoryVoiceTimeline
          .take(kMaxVoiceTimelineEntries)
          .map((e) => e.toJson())
          .toList(growable: false),
      if (_memoryNotificationPrefs != null)
        notificationPreferencesKey: _memoryNotificationPrefs!.toJson(),
      if (_memorySoundPrefs != null)
        soundPreferencesKey: _memorySoundPrefs!.toJson(),
      if (_memoryDesktopPetPrefs != null)
        desktopPetPreferencesKey: _memoryDesktopPetPrefs!.toJson(),
      if (_memoryRandomActionsEnabled != null)
        randomActionsEnabledKey: _memoryRandomActionsEnabled,
      if (_memoryMacBridgeConfig != null)
        macBridgeConfigKey: _serializeMacBridgeConfigForDisk(
          _memoryMacBridgeConfig!,
          secured: _bridgeTokenSecured,
        ),
      if (_memoryAiModelConfig != null)
        aiModelConfigKey: _serializeAiModelConfigForDisk(
          _memoryAiModelConfig!,
          secured: _aiApiKeySecured,
        ),
      if (_memorySttConfig != null)
        sttConfigKey: _serializeSttConfigForDisk(
          _memorySttConfig!,
          secured: _sttApiKeySecured,
        ),
      if (_memoryClientDeviceId != null && _memoryClientDeviceId!.isNotEmpty)
        clientDeviceIdKey: _memoryClientDeviceId,
      if (_memoryDebugLogEnabled != null)
        debugLogEnabledKey: _memoryDebugLogEnabled,
    };
    _fileWriteQueue = _fileWriteQueue.then((_) => _fileStore.writeJsonMap(payload));
    await _fileWriteQueue;
  }

  Future<Database?> _openDb() async {
    if (!_shouldUseSqflite) return null;
    if (_db != null) return _db;
    final inFlight = _openingDb;
    if (inFlight != null) return inFlight;

    // 合并冷启动并发开库请求，防止多路同时执行 WAL 切换与建表产生锁竞争
    final future = _openDbInternal();
    _openingDb = future;
    try {
      return await future;
    } finally {
      if (identical(_openingDb, future)) {
        _openingDb = null;
      }
    }
  }

  Future<Database?> _openDbInternal() async {
    try {
      final dbDir = await getDatabasesPath();
      final dbPath = p.join(dbDir, dbFileName);
      _db = await openDatabase(
        dbPath,
        version: 1,
        onConfigure: (db) async {
          // WAL 模式保证 Flutter 写入与 Android ContentProvider 并发直读互不阻塞
          await db.rawQuery('PRAGMA journal_mode=WAL');
        },
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS rearscreen_snapshot (
              id INTEGER PRIMARY KEY CHECK (id = 1),
              snapshot_json TEXT NOT NULL,
              updated_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS pending_rearscreen_actions (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              action_type TEXT NOT NULL,
              payload_json TEXT NOT NULL,
              created_at INTEGER NOT NULL,
              consumed INTEGER NOT NULL DEFAULT 0
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS decision_history (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              decision_json TEXT NOT NULL,
              outcome TEXT NOT NULL,
              selected_option_label TEXT,
              resolved_at INTEGER NOT NULL,
              resolved_from TEXT,
              voice_note TEXT
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS app_preferences (
              pref_key TEXT PRIMARY KEY,
              pref_value TEXT NOT NULL,
              updated_at INTEGER NOT NULL
            )
          ''');
        },
      );
      // 保持 DB_VERSION = 1 的向后兼容：旧安装升级后以幂等建表补齐偏好表
      await _ensureAppPreferencesTable(_db!);
      return _db;
    } on MissingPluginException {
      return null;
    } on StateError {
      // 无头 widget test VM 环境未初始化 sqflite databaseFactory，自动降级为内存存储
      return null;
    } catch (err, st) {
      AppLogger.instance.error(
        'storage',
        '打开本地 SQLite 数据库失败，降级为内存状态',
        error: err,
        stackTrace: st,
      );
      return null;
    }
  }

  /// 为缺少原生路径回调的平台推导兜底应用日志目录（`<dbDir>/../logs`）
  Future<String?> resolveFallbackAppLogDirectory() async {
    if (!_shouldUseSqflite) return null;
    try {
      final dbDir = await getDatabasesPath();
      if (dbDir.trim().isEmpty) return null;
      return p.join(p.dirname(dbDir), 'logs');
    } on MissingPluginException {
      return null;
    } on StateError {
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _ensureAppPreferencesTable(Database db) async {
    if (_appPreferencesEnsured) return;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_preferences (
        pref_key TEXT PRIMARY KEY,
        pref_value TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    // 向后兼容老版本安装：幂等补齐决策历史来源设备与附注列
    for (final columnSql in const [
      'ALTER TABLE decision_history ADD COLUMN resolved_from TEXT',
      'ALTER TABLE decision_history ADD COLUMN voice_note TEXT',
    ]) {
      try {
        await db.execute(columnSql);
      } catch (_) {
        // 列已存在时忽略
      }
    }
    _appPreferencesEnsured = true;
  }

  /// 读取本机通知偏好；内存模式或字段损坏时回落到方向 A 默认值
  Future<NotificationPreferences> loadNotificationPreferences() async {
    final db = await _openDb();
    if (db == null) {
      await _ensureFileStoreLoaded();
      return _memoryNotificationPrefs ?? const NotificationPreferences();
    }
    final rows = await db.query(
      'app_preferences',
      columns: ['pref_value'],
      where: 'pref_key = ?',
      whereArgs: [notificationPreferencesKey],
      limit: 1,
    );
    if (rows.isEmpty) return const NotificationPreferences();
    final raw = rows.first['pref_value'] as String?;
    if (raw == null || raw.isEmpty) return const NotificationPreferences();
    try {
      return NotificationPreferences.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      // 历史脏数据不影响启动，使用默认偏好继续运行
      return const NotificationPreferences();
    }
  }

  /// 持久化本机通知偏好（键值表 upsert，保持与背屏快照一致的降级机制）
  Future<void> saveNotificationPreferences(
    NotificationPreferences prefs,
  ) async {
    await _ensureFileStoreLoaded();
    _memoryNotificationPrefs = prefs;
    final db = await _openDb();
    if (db == null) {
      await _flushFileStore();
      return;
    }
    await db.insert(
      'app_preferences',
      {
        'pref_key': notificationPreferencesKey,
        'pref_value': jsonEncode(prefs.toJson()),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 读取本机音效偏好；内存模式或字段损坏时回落到方向 A 默认值
  Future<SoundPreferences> loadSoundPreferences() async {
    final db = await _openDb();
    if (db == null) {
      await _ensureFileStoreLoaded();
      return _memorySoundPrefs ?? const SoundPreferences();
    }
    final rows = await db.query(
      'app_preferences',
      columns: ['pref_value'],
      where: 'pref_key = ?',
      whereArgs: [soundPreferencesKey],
      limit: 1,
    );
    if (rows.isEmpty) return const SoundPreferences();
    final raw = rows.first['pref_value'] as String?;
    if (raw == null || raw.isEmpty) return const SoundPreferences();
    try {
      return SoundPreferences.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return const SoundPreferences();
    }
  }

  /// 持久化本机音效偏好（键值表 upsert，不修改跨端快照契约）
  Future<void> saveSoundPreferences(SoundPreferences prefs) async {
    await _ensureFileStoreLoaded();
    _memorySoundPrefs = prefs;
    final db = await _openDb();
    if (db == null) {
      await _flushFileStore();
      return;
    }
    await db.insert(
      'app_preferences',
      {
        'pref_key': soundPreferencesKey,
        'pref_value': jsonEncode(prefs.toJson()),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 读取本机桌面端自由桌宠偏好（漫步开关、巡游方式、体型缩放、光标追随等）
  Future<DesktopPetPreferences> loadDesktopPetPreferences() async {
    final db = await _openDb();
    if (db == null) {
      await _ensureFileStoreLoaded();
      return _memoryDesktopPetPrefs ?? const DesktopPetPreferences();
    }
    final rows = await db.query(
      'app_preferences',
      columns: ['pref_value'],
      where: 'pref_key = ?',
      whereArgs: [desktopPetPreferencesKey],
      limit: 1,
    );
    if (rows.isEmpty) return const DesktopPetPreferences();
    final raw = rows.first['pref_value'] as String?;
    if (raw == null || raw.isEmpty) return const DesktopPetPreferences();
    try {
      return DesktopPetPreferences.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return const DesktopPetPreferences();
    }
  }

  /// 持久化本机桌面端自由桌宠偏好
  Future<void> saveDesktopPetPreferences(DesktopPetPreferences prefs) async {
    await _ensureFileStoreLoaded();
    _memoryDesktopPetPrefs = prefs;
    final db = await _openDb();
    if (db == null) {
      await _flushFileStore();
      return;
    }
    await db.insert(
      'app_preferences',
      {
        'pref_key': desktopPetPreferencesKey,
        'pref_value': jsonEncode(prefs.toJson()),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 读取本机宠物自主随机动作开关（全端共用，默认开启）
  Future<bool> loadRandomActionsEnabled() async {
    final db = await _openDb();
    if (db == null) {
      await _ensureFileStoreLoaded();
      return _memoryRandomActionsEnabled ?? true;
    }
    final rows = await db.query(
      'app_preferences',
      columns: ['pref_value'],
      where: 'pref_key = ?',
      whereArgs: [randomActionsEnabledKey],
      limit: 1,
    );
    if (rows.isEmpty) return true;
    return rows.first['pref_value'] != 'false';
  }

  /// 持久化本机宠物自主随机动作开关
  Future<void> saveRandomActionsEnabled(bool enabled) async {
    await _ensureFileStoreLoaded();
    _memoryRandomActionsEnabled = enabled;
    final db = await _openDb();
    if (db == null) {
      await _flushFileStore();
      return;
    }
    await db.insert(
      'app_preferences',
      {
        'pref_key': randomActionsEnabledKey,
        'pref_value': enabled ? 'true' : 'false',
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Map<String, dynamic> _serializeMacBridgeConfigForDisk(
    MacBridgeConfig config, {
    required bool secured,
  }) {
    final json = config.toJson();
    if (secured) {
      json['bearerToken'] = '';
      json['tokenStoredSecurely'] = true;
    }
    return json;
  }

  static Map<String, dynamic> _serializeAiModelConfigForDisk(
    AiModelConfig config, {
    required bool secured,
  }) {
    final json = config.toJson();
    if (secured) {
      json['apiKey'] = '';
      json['apiKeyStoredSecurely'] = true;
    }
    return json;
  }

  Future<void> _writeScrubbedAiModelConfig(
    Database? db,
    AiModelConfig config,
  ) async {
    if (db == null) {
      await _flushFileStore();
      return;
    }
    await db.insert(
      'app_preferences',
      {
        'pref_key': aiModelConfigKey,
        'pref_value': jsonEncode(
          _serializeAiModelConfigForDisk(config, secured: true),
        ),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _writeScrubbedMacBridgeConfig(
    Database? db,
    MacBridgeConfig config,
  ) async {
    if (db == null) {
      await _flushFileStore();
      return;
    }
    await db.insert(
      'app_preferences',
      {
        'pref_key': macBridgeConfigKey,
        'pref_value': jsonEncode(
          _serializeMacBridgeConfigForDisk(config, secured: true),
        ),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 读取本机保存的 OpenAI 兼容 AI 大模型连接配置（敏感密钥优先走原生加密仓回填并自动迁移历史明文）
  Future<AiModelConfig> loadAiModelConfig() async {
    final db = await _openDb();
    AiModelConfig? loaded;
    var diskMarkedSecured = false;
    var needsScrubOnDisk = false;
    if (db == null) {
      await _ensureFileStoreLoaded();
      loaded = _memoryAiModelConfig;
      diskMarkedSecured = _aiApiKeySecured;
      needsScrubOnDisk = _aiApiKeyNeedsScrub;
    } else {
      final rows = await db.query(
        'app_preferences',
        columns: ['pref_value'],
        where: 'pref_key = ?',
        whereArgs: [aiModelConfigKey],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        final raw = rows.first['pref_value'] as String?;
        if (raw != null && raw.isNotEmpty) {
          try {
            final map = jsonDecode(raw) as Map<String, dynamic>;
            loaded = AiModelConfig.fromJson(map);
            needsScrubOnDisk = loaded.trimmedApiKey.isNotEmpty;
            diskMarkedSecured =
                map['apiKeyStoredSecurely'] == true && !needsScrubOnDisk;
          } catch (_) {
            loaded = null;
          }
        }
      }
    }
    if (loaded == null) return const AiModelConfig();

    final inlineKey = loaded.trimmedApiKey;
    if (inlineKey.isNotEmpty) {
      if (db == null && diskMarkedSecured && !needsScrubOnDisk) {
        return loaded;
      }
      final migrated = await _secretStore.write(
        SecureSecretKeys.aiModelApiKey,
        inlineKey,
      );
      _aiApiKeySecured = migrated;
      _aiApiKeyNeedsScrub = !migrated;
      _memoryAiModelConfig = loaded;
      if (migrated) {
        await _writeScrubbedAiModelConfig(db, loaded);
      }
      return loaded;
    }

    final secret = await _secretStore.read(SecureSecretKeys.aiModelApiKey);
    if (secret != null && secret.trim().isNotEmpty) {
      _aiApiKeySecured = true;
      _aiApiKeyNeedsScrub = false;
      final hydrated = loaded.copyWith(apiKey: secret.trim());
      _memoryAiModelConfig = hydrated;
      return hydrated;
    }

    _aiApiKeySecured = diskMarkedSecured;
    _aiApiKeyNeedsScrub = false;
    _memoryAiModelConfig = loaded;
    return loaded;
  }

  /// 持久化本机 OpenAI 兼容 AI 大模型连接配置（apiKey 优先写入原生加密仓，磁盘仅保留脱敏配置）
  Future<void> saveAiModelConfig(AiModelConfig config) async {
    await _ensureFileStoreLoaded();
    final apiKey = config.trimmedApiKey;
    var secured = false;
    if (apiKey.isEmpty) {
      await _secretStore.delete(SecureSecretKeys.aiModelApiKey);
    } else {
      secured = await _secretStore.write(
        SecureSecretKeys.aiModelApiKey,
        apiKey,
      );
    }
    _aiApiKeySecured = secured;
    _aiApiKeyNeedsScrub = false;
    _memoryAiModelConfig = config;
    final db = await _openDb();
    if (db == null) {
      await _flushFileStore();
      return;
    }
    await db.insert(
      'app_preferences',
      {
        'pref_key': aiModelConfigKey,
        'pref_value': jsonEncode(
          _serializeAiModelConfigForDisk(config, secured: secured),
        ),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Map<String, dynamic> _serializeSttConfigForDisk(
    SttConfig config, {
    required bool secured,
  }) {
    final json = config.toJson();
    if (secured) {
      json['customApiKey'] = '';
      json['apiKeyStoredSecurely'] = true;
    }
    return json;
  }

  Future<void> _writeScrubbedSttConfig(
    Database? db,
    SttConfig config,
  ) async {
    if (db == null) {
      await _flushFileStore();
      return;
    }
    await db.insert(
      'app_preferences',
      {
        'pref_key': sttConfigKey,
        'pref_value': jsonEncode(
          _serializeSttConfigForDisk(config, secured: true),
        ),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 读取本机保存的语音识别（STT）配置（敏感密钥优先从原生加密仓回填并自动迁移历史明文）
  Future<SttConfig> loadSttConfig() async {
    final db = await _openDb();
    SttConfig? loaded;
    var diskMarkedSecured = false;
    var needsScrubOnDisk = false;
    if (db == null) {
      await _ensureFileStoreLoaded();
      loaded = _memorySttConfig;
      diskMarkedSecured = _sttApiKeySecured;
      needsScrubOnDisk = _sttApiKeyNeedsScrub;
    } else {
      final rows = await db.query(
        'app_preferences',
        columns: ['pref_value'],
        where: 'pref_key = ?',
        whereArgs: [sttConfigKey],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        final raw = rows.first['pref_value'] as String?;
        if (raw != null && raw.isNotEmpty) {
          try {
            final map = jsonDecode(raw) as Map<String, dynamic>;
            loaded = SttConfig.fromJson(map);
            needsScrubOnDisk = loaded.trimmedApiKey.isNotEmpty;
            diskMarkedSecured =
                map['apiKeyStoredSecurely'] == true && !needsScrubOnDisk;
          } catch (_) {
            loaded = null;
          }
        }
      }
    }
    if (loaded == null) return const SttConfig();

    final inlineKey = loaded.trimmedApiKey;
    if (inlineKey.isNotEmpty) {
      if (db == null && diskMarkedSecured && !needsScrubOnDisk) {
        return loaded;
      }
      final migrated = await _secretStore.write(
        SecureSecretKeys.sttApiKey,
        inlineKey,
      );
      _sttApiKeySecured = migrated;
      _sttApiKeyNeedsScrub = !migrated;
      _memorySttConfig = loaded;
      if (migrated) {
        await _writeScrubbedSttConfig(db, loaded);
      }
      return loaded;
    }

    final secret = await _secretStore.read(SecureSecretKeys.sttApiKey);
    if (secret != null && secret.trim().isNotEmpty) {
      _sttApiKeySecured = true;
      _sttApiKeyNeedsScrub = false;
      final hydrated = loaded.copyWith(customApiKey: secret.trim());
      _memorySttConfig = hydrated;
      return hydrated;
    }

    _sttApiKeySecured = diskMarkedSecured;
    _sttApiKeyNeedsScrub = false;
    _memorySttConfig = loaded;
    return loaded;
  }

  /// 持久化本机语音识别（STT）配置（customApiKey 优先写入原生加密仓，磁盘仅保留脱敏配置）
  Future<void> saveSttConfig(SttConfig config) async {
    await _ensureFileStoreLoaded();
    final apiKey = config.trimmedApiKey;
    var secured = false;
    if (apiKey.isEmpty) {
      await _secretStore.delete(SecureSecretKeys.sttApiKey);
    } else {
      secured = await _secretStore.write(
        SecureSecretKeys.sttApiKey,
        apiKey,
      );
    }
    _sttApiKeySecured = secured;
    _sttApiKeyNeedsScrub = false;
    _memorySttConfig = config;
    final db = await _openDb();
    if (db == null) {
      await _flushFileStore();
      return;
    }
    await db.insert(
      'app_preferences',
      {
        'pref_key': sttConfigKey,
        'pref_value': jsonEncode(
          _serializeSttConfigForDisk(config, secured: secured),
        ),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static String _generateDeviceId(String platformTag) {
    final cleanTag = platformTag.trim().isEmpty ? 'device' : platformTag.trim();
    final rng = math.Random.secure();
    final buf = StringBuffer();
    for (var i = 0; i < 12; i++) {
      buf.write(rng.nextInt(16).toRadixString(16));
    }
    return '$cleanTag-$buf';
  }

  /// 读取或生成本机持久化的唯一同步设备标识（仅存本机偏好，不随存档导出迁移）
  Future<String> loadOrCreateDeviceId(String platformTag) async {
    final db = await _openDb();
    if (db == null) {
      await _ensureFileStoreLoaded();
      final existing = _memoryClientDeviceId?.trim();
      if (existing != null && existing.isNotEmpty) return existing;
      final generated = _generateDeviceId(platformTag);
      _memoryClientDeviceId = generated;
      await _flushFileStore();
      return generated;
    }
    final rows = await db.query(
      'app_preferences',
      columns: ['pref_value'],
      where: 'pref_key = ?',
      whereArgs: [clientDeviceIdKey],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      final raw = (rows.first['pref_value'] as String?)?.trim();
      if (raw != null && raw.isNotEmpty) {
        _memoryClientDeviceId = raw;
        return raw;
      }
    }
    final generated = _generateDeviceId(platformTag);
    _memoryClientDeviceId = generated;
    await db.insert(
      'app_preferences',
      {
        'pref_key': clientDeviceIdKey,
        'pref_value': generated,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return generated;
  }

  /// 读取本机保存的 Mac 协同桥接配对与语音引擎配置（Bearer Token 优先从原生加密仓回填并自动迁移历史明文）
  Future<MacBridgeConfig?> loadMacBridgeConfig() async {
    final db = await _openDb();
    MacBridgeConfig? loaded;
    var diskMarkedSecured = false;
    var needsScrubOnDisk = false;
    if (db == null) {
      await _ensureFileStoreLoaded();
      loaded = _memoryMacBridgeConfig;
      diskMarkedSecured = _bridgeTokenSecured;
      needsScrubOnDisk = _bridgeTokenNeedsScrub;
    } else {
      final rows = await db.query(
        'app_preferences',
        columns: ['pref_value'],
        where: 'pref_key = ?',
        whereArgs: [macBridgeConfigKey],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        final raw = rows.first['pref_value'] as String?;
        if (raw != null && raw.isNotEmpty) {
          try {
            final map = jsonDecode(raw) as Map<String, dynamic>;
            loaded = MacBridgeConfig.fromJson(map);
            needsScrubOnDisk = loaded.bearerToken.trim().isNotEmpty;
            diskMarkedSecured =
                map['tokenStoredSecurely'] == true && !needsScrubOnDisk;
          } catch (_) {
            loaded = null;
          }
        }
      }
    }
    if (loaded == null) return null;

    final inlineToken = loaded.bearerToken.trim();
    if (inlineToken.isNotEmpty) {
      if (db == null && diskMarkedSecured && !needsScrubOnDisk) {
        return loaded;
      }
      final migrated = await _secretStore.write(
        SecureSecretKeys.bridgeBearerToken,
        inlineToken,
      );
      _bridgeTokenSecured = migrated;
      _bridgeTokenNeedsScrub = !migrated;
      _memoryMacBridgeConfig = loaded;
      if (migrated) {
        await _writeScrubbedMacBridgeConfig(db, loaded);
      }
      return loaded;
    }

    final secret = await _secretStore.read(SecureSecretKeys.bridgeBearerToken);
    if (secret != null && secret.trim().isNotEmpty) {
      _bridgeTokenSecured = true;
      _bridgeTokenNeedsScrub = false;
      final hydrated = loaded.copyWith(bearerToken: secret.trim());
      _memoryMacBridgeConfig = hydrated;
      return hydrated;
    }

    _bridgeTokenSecured = diskMarkedSecured;
    _bridgeTokenNeedsScrub = false;
    _memoryMacBridgeConfig = loaded;
    return loaded;
  }

  /// 保存或清除 Mac 协同桥接配对配置（Bearer Token 优先写入原生加密仓，磁盘仅保留脱敏配置）
  Future<void> saveMacBridgeConfig(MacBridgeConfig? config) async {
    await _ensureFileStoreLoaded();
    if (config == null) {
      await _secretStore.delete(SecureSecretKeys.bridgeBearerToken);
      _bridgeTokenSecured = false;
      _bridgeTokenNeedsScrub = false;
      _memoryMacBridgeConfig = null;
      final db = await _openDb();
      if (db == null) {
        await _flushFileStore();
        return;
      }
      await db.delete(
        'app_preferences',
        where: 'pref_key = ?',
        whereArgs: [macBridgeConfigKey],
      );
      return;
    }

    final token = config.bearerToken.trim();
    var secured = false;
    if (token.isEmpty) {
      await _secretStore.delete(SecureSecretKeys.bridgeBearerToken);
    } else {
      secured = await _secretStore.write(
        SecureSecretKeys.bridgeBearerToken,
        token,
      );
    }
    _bridgeTokenSecured = secured;
    _bridgeTokenNeedsScrub = false;
    _memoryMacBridgeConfig = config;
    final db = await _openDb();
    if (db == null) {
      await _flushFileStore();
      return;
    }
    await db.insert(
      'app_preferences',
      {
        'pref_key': macBridgeConfigKey,
        'pref_value': jsonEncode(
          _serializeMacBridgeConfigForDisk(config, secured: secured),
        ),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 读取本机持久化的是否启用 Debug 级别日志开关（默认关闭）
  Future<bool> loadDebugLogEnabled() async {
    final db = await _openDb();
    if (db == null) {
      await _ensureFileStoreLoaded();
      return _memoryDebugLogEnabled ?? false;
    }
    final rows = await db.query(
      'app_preferences',
      columns: ['pref_value'],
      where: 'pref_key = ?',
      whereArgs: [debugLogEnabledKey],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    return rows.first['pref_value'] == 'true';
  }

  /// 持久化是否启用 Debug 级别日志开关
  Future<void> saveDebugLogEnabled(bool enabled) async {
    await _ensureFileStoreLoaded();
    _memoryDebugLogEnabled = enabled;
    final db = await _openDb();
    if (db == null) {
      await _flushFileStore();
      return;
    }
    await db.insert(
      'app_preferences',
      {
        'pref_key': debugLogEnabledKey,
        'pref_value': enabled ? 'true' : 'false',
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 读取本机持久化的双路语音互动时间轴（最多 30 条）
  Future<List<VoiceTimelineEntry>> loadVoiceTimeline() async {
    final db = await _openDb();
    if (db == null) {
      await _ensureFileStoreLoaded();
      return List<VoiceTimelineEntry>.unmodifiable(_memoryVoiceTimeline);
    }
    final rows = await db.query(
      'app_preferences',
      columns: ['pref_value'],
      where: 'pref_key = ?',
      whereArgs: [voiceTimelineKey],
      limit: 1,
    );
    if (rows.isEmpty) return const [];
    final raw = rows.first['pref_value'] as String?;
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(VoiceTimelineEntry.fromJson)
          .take(kMaxVoiceTimelineEntries)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  /// 持久化双路语音互动时间轴
  Future<void> saveVoiceTimeline(List<VoiceTimelineEntry> entries) async {
    await _ensureFileStoreLoaded();
    final trimmed = entries.take(kMaxVoiceTimelineEntries).toList(growable: false);
    _memoryVoiceTimeline = trimmed;
    final db = await _openDb();
    if (db == null) {
      await _flushFileStore();
      return;
    }
    await db.insert(
      'app_preferences',
      {
        'pref_key': voiceTimelineKey,
        'pref_value': jsonEncode(trimmed.map((e) => e.toJson()).toList()),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 从已校验的存档备份全量恢复宠物快照、决策历史与语音时间轴
  Future<void> replaceAllFromBackup(PetBackupPayload backup) async {
    await _ensureFileStoreLoaded();
    final encodedSnapshotJson = jsonEncode(backup.snapshot.toJson());
    final bandLiteJson = jsonEncode(
      projectBandSnapshot(backup.snapshot, backup.snapshot.events.lastTickAt)
          .toJson(),
    );
    _memorySnapshot = backup.snapshot;
    // 同步刷新去重缓存与手环精简快照，防止后续保存同旧状态被误跳过
    _lastSavedSnapshotJson = encodedSnapshotJson;
    _memoryBandSnapshotLiteJson = bandLiteJson;
    _memoryHistory
      ..clear()
      ..addAll(backup.history);
    _memoryVoiceTimeline = List<VoiceTimelineEntry>.from(backup.voiceTimeline);

    final db = await _openDb();
    if (db != null) {
      await db.transaction((txn) async {
        await txn.insert(
          'rearscreen_snapshot',
          {
            'id': 1,
            'snapshot_json': encodedSnapshotJson,
            'updated_at': backup.snapshot.events.lastTickAt,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await txn.insert(
          'app_preferences',
          {
            'pref_key': bandSnapshotLiteKey,
            'pref_value': bandLiteJson,
            'updated_at': backup.snapshot.events.lastTickAt,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await txn.delete('decision_history');
        for (final entry in backup.history.reversed) {
          await txn.insert('decision_history', {
            'decision_json': jsonEncode(entry.decision.toJson()),
            'outcome': entry.outcome,
            'selected_option_label': entry.selectedOptionLabel,
            'resolved_at': entry.resolvedAt,
            'resolved_from': entry.resolvedFrom,
            'voice_note': entry.voiceNote,
          });
        }
        await txn.insert(
          'app_preferences',
          {
            'pref_key': voiceTimelineKey,
            'pref_value': jsonEncode(
              backup.voiceTimeline.map((e) => e.toJson()).toList(),
            ),
            'updated_at': DateTime.now().millisecondsSinceEpoch,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      });
    } else {
      await _flushFileStore();
    }
    await NativeBridge.instance.notifySnapshotChanged(
      backup.snapshot,
      preEncodedJson: encodedSnapshotJson,
      alreadyPersistedInDb: db != null,
    );
  }

  /// 读取最新快照、合并小米背屏/小米手环离线动作队列并按 nowMs 执行纯函数结算
  Future<HydratedPetState> hydrate(
    int nowMs, {
    required PocketPetSnapshot Function(int nowMs) fallbackBuilder,
    List<PendingRearActionRecord>? queuedRearActionsOverride,
  }) async {
    PocketPetSnapshot? loaded;
    List<DecisionHistoryEntry> history = const [];

    final db = await _openDb();
    if (db != null) {
      final snapRows = await db.query(
        'rearscreen_snapshot',
        where: 'id = 1',
        limit: 1,
      );
      if (snapRows.isNotEmpty) {
        final rawJson = snapRows.first['snapshot_json'] as String;
        loaded = PocketPetSnapshot.fromJson(
          jsonDecode(rawJson) as Map<String, dynamic>,
        );
      }

      final histRows = await db.query(
        'decision_history',
        orderBy: 'resolved_at DESC',
        limit: 50,
      );
      history = histRows.map((row) {
        final decMap =
            jsonDecode(row['decision_json'] as String) as Map<String, dynamic>;
        return DecisionHistoryEntry(
          decision: PendingDecision.fromJson(decMap),
          outcome: row['outcome'] as String,
          resolvedAt: (row['resolved_at'] as num).toInt(),
          selectedOptionLabel: row['selected_option_label'] as String?,
          resolvedFrom: row['resolved_from'] as String?,
          voiceNote: row['voice_note'] as String?,
        );
      }).toList();
    } else {
      await _ensureFileStoreLoaded();
      loaded = _memorySnapshot;
      history = List<DecisionHistoryEntry>.from(_memoryHistory);
    }

    var snapshot = loaded ?? fallbackBuilder(nowMs);

    // 拉取并合并背屏/手环在 App 后台/息屏期间提交的动作
    final queuedRearActions = queuedRearActionsOverride ??
        await NativeBridge.instance.drainPendingRearActions();
    final mergedHistory = List<DecisionHistoryEntry>.from(history);
    var mergedCount = 0;
    var hasBandResolved = false;
    final resolvedRearDecisions = <DecisionResolution>[];
    for (final item in queuedRearActions) {
      final action = item.tryParseAction();
      if (action != null) {
        if (action is ResolveDecisionAction) {
          final res = action.resolution;
          if (res.resolvedFrom == 'band') {
            hasBandResolved = true;
          }
          PendingDecision? target;
          for (final d in snapshot.pendingDecisions) {
            if (d.decisionId == res.decisionId) {
              target = d;
              break;
            }
          }
          // 安全红线双保险：极高危决策严禁接受来自背屏或小米手环的 approved 回执
          final isSecondaryHardware =
              res.resolvedFrom == 'rearscreen' || res.resolvedFrom == 'band';
          if (target != null &&
              target.riskLevel == DecisionRiskLevel.critical &&
              isSecondaryHardware &&
              res.outcome == 'approved') {
            continue;
          }
          resolvedRearDecisions.add(res);

          // 背屏或手环选择「稍后回主屏审阅（deferred）」：保留主屏待办，绝不从待办队列误删
          if (isSecondaryHardware && res.outcome == 'deferred') {
            mergedCount++;
            continue;
          }

          // 非 deferred 拍板同步补记到本地决策归档，确保离线/断网拍板在信箱归档可见
          if (target != null && res.outcome != 'deferred') {
            final alreadyArchived = mergedHistory.any(
              (entry) => entry.decision.decisionId == target!.decisionId,
            );
            if (!alreadyArchived) {
              String? optionLabel;
              if (res.selectedOptionId != null && target.options != null) {
                for (final opt in target.options!) {
                  if (opt.id == res.selectedOptionId) {
                    optionLabel = opt.label;
                    break;
                  }
                }
              }
              final archivedEntry = DecisionHistoryEntry(
                decision: target,
                outcome: res.outcome,
                resolvedAt: res.resolvedAt > 0 ? res.resolvedAt : item.createdAt,
                selectedOptionLabel: optionLabel,
                resolvedFrom: res.resolvedFrom,
                voiceNote: res.voiceNote,
              );
              await appendDecisionHistory(archivedEntry);
              mergedHistory.insert(0, archivedEntry);
            }
          }
        }
        snapshot = applyAction(snapshot, action, item.createdAt);
        mergedCount++;
      }
    }

    // 最终推进至当前时间戳结算
    snapshot = settleState(snapshot, nowMs);
    await saveSnapshot(snapshot);

    return HydratedPetState(
      snapshot: snapshot,
      history: mergedHistory,
      mergedRearActionCount: mergedCount,
      resolvedRearDecisions: resolvedRearDecisions,
      hasBandResolvedDecision: hasBandResolved,
    );
  }

  /// 持久化权威快照并即时广播通知小米背屏 ContentProvider 与 iOS App Group
  Future<void> saveSnapshot(PocketPetSnapshot snapshot) async {
    await _ensureFileStoreLoaded();
    _memorySnapshot = snapshot;
    final encodedJson = jsonEncode(snapshot.toJson());
    if (encodedJson == _lastSavedSnapshotJson) {
      return;
    }
    _lastSavedSnapshotJson = encodedJson;
    final bandLiteJson = jsonEncode(
      projectBandSnapshot(snapshot, snapshot.events.lastTickAt).toJson(),
    );
    _memoryBandSnapshotLiteJson = bandLiteJson;
    final db = await _openDb();
    var persistedInDb = false;
    if (db != null) {
      await db.insert(
        'rearscreen_snapshot',
        {
          'id': 1,
          'snapshot_json': encodedJson,
          'updated_at': snapshot.events.lastTickAt,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      // 同步落盘小米手环精简快照投影（≤ 1.2 KB），供 Android 原生 Interconnect 零引擎唤醒直读
      await db.insert(
        'app_preferences',
        {
          'pref_key': bandSnapshotLiteKey,
          'pref_value': bandLiteJson,
          'updated_at': snapshot.events.lastTickAt,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      persistedInDb = true;
    } else {
      await _flushFileStore();
    }
    await NativeBridge.instance.notifySnapshotChanged(
      snapshot,
      preEncodedJson: encodedJson,
      alreadyPersistedInDb: persistedInDb,
    );
  }

  /// 读取最新预序列化的小米手环精简快照 JSON（供调试或原生同步兜底）
  Future<String?> loadLatestBandSnapshotLiteJson() async {
    final db = await _openDb();
    if (db == null) {
      await _ensureFileStoreLoaded();
      return _memoryBandSnapshotLiteJson;
    }
    final rows = await db.query(
      'app_preferences',
      columns: ['pref_value'],
      where: 'pref_key = ?',
      whereArgs: [bandSnapshotLiteKey],
      limit: 1,
    );
    if (rows.isEmpty) return _memoryBandSnapshotLiteJson;
    return rows.first['pref_value'] as String?;
  }

  /// 追加一条已拍板决策历史
  Future<void> appendDecisionHistory(DecisionHistoryEntry entry) async {
    await _ensureFileStoreLoaded();
    _memoryHistory.insert(0, entry);
    final db = await _openDb();
    if (db != null) {
      await db.insert('decision_history', {
        'decision_json': jsonEncode(entry.decision.toJson()),
        'outcome': entry.outcome,
        'selected_option_label': entry.selectedOptionLabel,
        'resolved_at': entry.resolvedAt,
        'resolved_from': entry.resolvedFrom,
        'voice_note': entry.voiceNote,
      });
    } else {
      await _flushFileStore();
    }
  }

  /// 读取内置 MAML 模板并注入当前机型画布尺寸（孔位安全区与偏移由前端运行时读取快照 calibration）
  Future<String> renderRearScreenManifest(
    RearScreenCalibration calibration,
  ) async {
    final template = await rootBundle.loadString(
      'assets/rearscreen/manifest.template.xml',
    );
    return template
        .replaceAll('{{CANVAS_WIDTH}}', '${calibration.canvasWidth}')
        .replaceAll('{{CANVAS_HEIGHT}}', '${calibration.canvasHeight}');
  }

  /// 生成并导出小米 17 Pro 妙享背屏静态包（Download 默认通道或 Shizuku 自动直写；已导入终稿 pet.riv 时自动一并打包）
  Future<RearScreenExportResult> exportRearScreenPackage(
    RearScreenCalibration calibration, {
    bool preferShizuku = false,
    String? slotId,
  }) async {
    final manifestXml = await renderRearScreenManifest(calibration);
    final indexHtml = await rootBundle.loadString(
      'assets/rearscreen/index.html',
    );
    Uint8List? rivBytes;
    final rivManifest = await PetRivAssetManifest.loadFromBundle();
    if (rivManifest.hasRivAsset) {
      try {
        final data = await rootBundle.load(rivManifest.assetPath);
        rivBytes = data.buffer.asUint8List();
      } catch (_) {
        rivBytes = null;
      }
    }
    return NativeBridge.instance.exportRearScreenBundle(
      calibration: calibration,
      preferShizuku: preferShizuku,
      manifestXml: manifestXml,
      indexHtml: indexHtml,
      rivAssetBytes: rivBytes,
      slotId: slotId,
    );
  }

  /// 导出小米手环 9 / 9 Pro / 10 侧载指引与清单（若本地资产包含已构建 .rpk 则一并导出）
  Future<BandSideloadExportResult> exportBandSideloadPackage() async {
    final manifestJson = await rootBundle.loadString(
      'assets/band/manifest.json',
    );
    Uint8List? rpkBytes;
    try {
      final rpkData = await rootBundle.load('assets/band/pocket-pet-band.rpk');
      if (rpkData.lengthInBytes > 0) {
        rpkBytes = rpkData.buffer.asUint8List();
      }
    } catch (_) {
      // 未预置已签名 .rpk 时仅导出 manifest.json 与 AstroBox / Debug 侧载指引
      rpkBytes = null;
    }
    return NativeBridge.instance.exportBandSideloadBundle(
      manifestJson: manifestJson,
      rpkBytes: rpkBytes,
    );
  }
}
