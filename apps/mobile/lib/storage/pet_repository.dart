import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../engine/band_projection.dart';
import '../engine/pet_engine.dart';
import '../engine/rear_projection.dart';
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

part 'rear_action_batch.dart';

/// 只有内容损坏允许用户用备份覆盖，临时读写故障应原地重试。
enum PetStoreFailure implements Exception { invalid, read, write }

/// 每个调用者接收自己的错误，队尾只记录完成顺序。
class _SerialQueue {
  Future<void> _tail = Future.value();
  Future<T> run<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}

// 持久化层返回结果（已自动合并离线背屏/手环动作并完成时间戳结算）
class HydratedPetState {
  const HydratedPetState({
    required this.snapshot,
    required this.history,
    required this.mergedRearActionCount,
    this.resolvedRearDecisions = const [],
    this.hasBandResolvedDecision = false,
    this.rearFeedback,
  });

  final PocketPetSnapshot snapshot;
  final List<DecisionHistoryEntry> history;
  final int mergedRearActionCount;
  final List<DecisionResolution> resolvedRearDecisions;
  final bool hasBandResolvedDecision;
  final String? rearFeedback;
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
  PetStoreFailure? _loadFailure;
  Future<void>? _loadingFileStore;
  final _fileWriteQueue = _SerialQueue();
  final _stateQueue = _SerialQueue();
  final _deliveryQueue = _SerialQueue();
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
  Future<void> _ensureFileStoreLoaded({bool retry = false}) async {
    if (!_shouldUseFileStore || _fileStoreLoaded) return;
    // 文件暂时消失或权限恢复时，也不能让自动保存把内存默认值覆盖到原位置。
    if (!retry && _loadFailure != null) throw _loadFailure!;
    final inFlight = _loadingFileStore;
    if (inFlight != null) {
      await inFlight;
      return;
    }
    final future = _loadFileStoreInternal();
    _loadingFileStore = future;
    try {
      await future;
      _loadFailure = null;
    } on PetStoreFailure catch (error) {
      _loadFailure = error;
      rethrow;
    } finally {
      if (identical(_loadingFileStore, future)) {
        _loadingFileStore = null;
      }
    }
  }

  Future<void> _loadFileStoreInternal() async {
    Map<String, dynamic>? data;
    try {
      data = await _fileStore.readJsonMap();
    } on FormatException {
      throw PetStoreFailure.invalid;
    } on Exception {
      throw PetStoreFailure.read;
    }
    if (data != null) {
      try {
        _decodeFileStore(data);
      } catch (_) {
        // 不把可能含密钥的 JSON 或解析异常原文写入日志。
        throw PetStoreFailure.invalid;
      }
    }
    _fileStoreLoaded = true;
  }

  void _decodeFileStore(Map<String, dynamic> data) {
    // 允许首次保存偏好时尚未创建宠物的旧档。
    const knownKeys = {
      'snapshot',
      'history',
      voiceTimelineKey,
      notificationPreferencesKey,
      soundPreferencesKey,
      desktopPetPreferencesKey,
      randomActionsEnabledKey,
      macBridgeConfigKey,
      aiModelConfigKey,
      sttConfigKey,
      clientDeviceIdKey,
      debugLogEnabledKey,
    };
    if (data['schemaVersion'] != 1 ||
        !data.keys.any(knownKeys.contains) ||
        (data.containsKey('history') && data['history'] is! List) ||
        (data.containsKey(voiceTimelineKey) &&
            data[voiceTimelineKey] is! List)) {
      throw const FormatException('桌面存档结构无效');
    }
    // 先完整解析再发布缓存，任意结构错误都保留原文件。
    Map<String, dynamic>? readMap(String key) =>
        data.containsKey(key) ? data[key] as Map<String, dynamic> : null;
    final raw = readMap('snapshot');
    if (raw != null && raw['schemaVersion'] != 1) {
      throw const FormatException('快照版本不支持');
    }
    final snapshot = raw == null ? null : PocketPetSnapshot.fromJson(raw);
    final band = data[bandSnapshotLiteKey] as String?;
    final history = (data['history'] as List? ?? const []).take(50).map((item) {
      final entry = item as Map<String, dynamic>;
      return DecisionHistoryEntry(
        decision: PendingDecision.fromJson(
          entry['decision'] as Map<String, dynamic>,
        ),
        outcome: entry['outcome'] as String,
        resolvedAt: (entry['resolvedAt'] as num).toInt(),
        selectedOptionLabel: entry['selectedOptionLabel'] as String?,
        resolvedFrom: entry['resolvedFrom'] as String?,
        voiceNote: entry['voiceNote'] as String?,
      );
    }).toList();
    final timeline = (data[voiceTimelineKey] as List? ?? const [])
        .take(kMaxVoiceTimelineEntries)
        .map(
          (item) => VoiceTimelineEntry.fromJson(item as Map<String, dynamic>),
        )
        .toList();

    T? pref<T>(String key, T Function(Map<String, dynamic>) parse) {
      final map = readMap(key);
      return map == null ? null : parse(map);
    }

    final notification = pref(
      notificationPreferencesKey,
      NotificationPreferences.fromJson,
    );
    final sound = pref(soundPreferencesKey, SoundPreferences.fromJson);
    final desktop = pref(
      desktopPetPreferencesKey,
      DesktopPetPreferences.fromJson,
    );
    final random = data[randomActionsEnabledKey] as bool?;
    final bridge = pref(macBridgeConfigKey, MacBridgeConfig.fromJson);
    final ai = pref(aiModelConfigKey, AiModelConfig.fromJson);
    final stt = pref(sttConfigKey, SttConfig.fromJson);
    final deviceId = data[clientDeviceIdKey] as String?;
    final debug = data[debugLogEnabledKey] as bool?;

    _memorySnapshot = snapshot;
    _lastSavedSnapshotJson = snapshot == null
        ? null
        : jsonEncode(snapshot.toJson());
    _memoryBandSnapshotLiteJson = band;
    _memoryHistory
      ..clear()
      ..addAll(history);
    _memoryVoiceTimeline = timeline;
    _memoryNotificationPrefs = notification;
    _memorySoundPrefs = sound;
    _memoryDesktopPetPrefs = desktop;
    _memoryRandomActionsEnabled = random;
    _memoryMacBridgeConfig = bridge;
    _memoryAiModelConfig = ai;
    _memorySttConfig = stt;
    _memoryClientDeviceId = deviceId?.trim().isNotEmpty == true
        ? deviceId!.trim()
        : null;
    _memoryDebugLogEnabled = debug;
    _bridgeTokenNeedsScrub = bridge?.bearerToken.trim().isNotEmpty == true;
    _bridgeTokenSecured =
        readMap(macBridgeConfigKey)?['tokenStoredSecurely'] == true &&
        !_bridgeTokenNeedsScrub;
    _aiApiKeyNeedsScrub = ai?.trimmedApiKey.isNotEmpty == true;
    _aiApiKeySecured =
        readMap(aiModelConfigKey)?['apiKeyStoredSecurely'] == true &&
        !_aiApiKeyNeedsScrub;
    _sttApiKeyNeedsScrub = stt?.trimmedApiKey.isNotEmpty == true;
    _sttApiKeySecured =
        readMap(sttConfigKey)?['apiKeyStoredSecurely'] == true &&
        !_sttApiKeyNeedsScrub;
  }

  /// 串行原子落盘 Windows / Linux 完整状态文件，防止高频写操作产生 `.tmp` 竞争
  Future<void> _flushFileStore({
    PocketPetSnapshot? snapshot,
    String? bandJson,
    List<DecisionHistoryEntry>? history,
    List<VoiceTimelineEntry>? timeline,
    bool restoring = false,
  }) async {
    if (!_shouldUseFileStore) return;
    if (!_fileStoreLoaded && !restoring) throw PetStoreFailure.read;
    await _fileWriteQueue.run(() async {
      final current = snapshot ?? _memorySnapshot;
      final band = bandJson ?? _memoryBandSnapshotLiteJson;
      final payload = <String, dynamic>{
        'schemaVersion': 1,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        if (current != null) 'snapshot': current.toJson(),
        bandSnapshotLiteKey: ?band,
        'history': (history ?? _memoryHistory)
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
        voiceTimelineKey: (timeline ?? _memoryVoiceTimeline)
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
      try {
        await _fileStore.writeJsonMap(payload);
      } on Exception {
        throw PetStoreFailure.write;
      }
      // 下一次偏好写入必须从刚落盘的快照组装完整文件。
      if (snapshot != null) _memorySnapshot = snapshot;
      if (bandJson != null) _memoryBandSnapshotLiteJson = bandJson;
      if (history != null) {
        _memoryHistory
          ..clear()
          ..addAll(history);
      }
      if (timeline != null) _memoryVoiceTimeline = timeline;
      _fileStoreLoaded = true;
      _loadFailure = null;
    });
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
      final db = await openDatabase(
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
      await _ensureAppPreferencesTable(db);
      _db = db;
      return db;
    } on MissingPluginException {
      return null;
    } on StateError {
      // 无头 widget test VM 环境未初始化 sqflite databaseFactory，自动降级为内存存储
      return null;
    } catch (err, st) {
      AppLogger.instance.error(
        'storage',
        '打开本地 SQLite 数据库失败',
        error: err,
        stackTrace: st,
      );
      _db = null;
      rethrow;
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
    await db.execute('''
      CREATE TABLE IF NOT EXISTS rear_display_snapshot (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        revision INTEGER NOT NULL,
        public_json TEXT NOT NULL,
        private_json TEXT,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS rear_action_receipts (
        action_id TEXT PRIMARY KEY,
        queue_id INTEGER NOT NULL UNIQUE,
        action_type TEXT NOT NULL,
        decision_id TEXT,
        expires_at INTEGER,
        decision_json TEXT,
        status TEXT NOT NULL,
        detail TEXT,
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
    await db.execute('CREATE INDEX IF NOT EXISTS history_by_time ON decision_history(resolved_at)');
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

  /// 恢复只允许显式替换格式损坏的文件，读权限异常时继续保护原件。
  Future<void> replaceAllFromBackup(PetBackupPayload backup) =>
      _stateQueue.run(() async {
        try {
          await _ensureFileStoreLoaded(retry: true);
        } on PetStoreFailure catch (error) {
          if (error != PetStoreFailure.invalid) rethrow;
        }
        final db = await _openDb();
        final saved = _SnapshotWrite(backup.snapshot);
        if (db != null) {
          await db.transaction((txn) async {
            await saved.write(txn);
            await txn.delete('decision_history');
            for (final entry in backup.history.reversed) {
              await _insertHistory(txn, entry);
            }
            await txn.insert('app_preferences', {
              'pref_key': voiceTimelineKey,
              'pref_value': jsonEncode(
                backup.voiceTimeline.map((e) => e.toJson()).toList(),
              ),
              'updated_at': DateTime.now().millisecondsSinceEpoch,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          });
        } else {
          await _flushFileStore(
            snapshot: saved.snapshot,
            bandJson: saved.band,
            history: backup.history,
            timeline: backup.voiceTimeline,
            restoring: true,
          );
          _memoryHistory
            ..clear()
            ..addAll(backup.history);
          _memoryVoiceTimeline = List.of(backup.voiceTimeline);
        }
        await _publish(saved, db);
      });

  /// SQLite 同一事务读档、合并、落盘、确认本批。失败时缓存和通知均不前进。
  Future<HydratedPetState> hydrate(
    int nowMs, {
    required PocketPetSnapshot Function(int nowMs) fallbackBuilder,
    List<PendingRearActionRecord>? queuedRearActionsOverride,
  }) => _stateQueue.run(() async {
    await _ensureFileStoreLoaded(retry: true);
    final db = await _openDb();
    late _SnapshotWrite saved;
    final invalid = <int>[];
    Future<HydratedPetState> restore(Transaction? txn) async {
      final loaded = txn == null ? _memorySnapshot : await _readSnapshot(txn);
      final history = txn == null
          ? List.of(_memoryHistory)
          : await _readHistory(txn);
      final fromQueue = txn != null && queuedRearActionsOverride == null;
      final rows = fromQueue
          ? await txn.rawQuery('''
        SELECT q.*, r.status, r.decision_json, r.decision_id, r.expires_at
        FROM pending_rearscreen_actions q
        LEFT JOIN rear_action_receipts r ON r.queue_id=q.id
        WHERE q.consumed=0 ORDER BY q.id
      ''')
          : const <Map<String, Object?>>[];
      final actions = queuedRearActionsOverride ?? rows.map(_queuedAction).toList();
      // 不能用界面的 50 条历史判断是否发过奖励。迟到回执按 Mac 原始时间定位，
      // 再核对 ID 与有效期，避免另一设备先完成的同一待办被重复结算。
      final archived = <(String, int)>{};
      if (fromQueue) {
        for (final row in actions) {
          if (row.actionType != 'resolve_decision') continue;
          final action = row.tryParseAction();
          if (action is! ResolveDecisionAction) continue;
          final candidates = await txn.query('decision_history',
            columns: ['decision_json'], where: 'resolved_at = ?',
            whereArgs: [action.resolution.resolvedAt]);
          for (final candidate in candidates) {
            final d = jsonDecode(candidate['decision_json'] as String) as Map<String, dynamic>;
            archived.add((d['decisionId'] as String, d['expiresAt'] as int));
          }
        }
      }
      final batch = _mergeActions(
        loaded ?? fallbackBuilder(nowMs),
        history,
        actions,
        nowMs,
        archived: archived,
        receipts: {for (final row in rows) row['id'] as int: row},
      );
      saved = _SnapshotWrite(batch.state.snapshot);
      if (txn != null) {
        for (final entry in batch.added) {
          await _insertHistory(txn, entry);
        }
        await saved.write(txn);
        if (queuedRearActionsOverride == null) {
          for (final row in batch.status.entries) {
            final id = row.key;
            final reason = batch.errors[id];
            if (reason != null) {
              invalid.add(id);
              await txn.insert(
                'rear_action_receipts',
                {
                  'action_id': 'invalid:$id',
                  'action_type': 'invalid',
                  'queue_id': id,
                  'status': 'review',
                  'detail': reason,
                  'updated_at': nowMs,
                },
                conflictAlgorithm: ConflictAlgorithm.ignore,
              );
            }
            if (reason != null || batch.feedback.containsKey(id)) {
              await txn.update(
                'rear_action_receipts',
                {
                  'status': reason == null ? 'applied' : 'review',
                  'detail': reason ?? batch.feedback[id],
                  'updated_at': nowMs,
                },
                where: 'queue_id=?',
                whereArgs: [id],
              );
            }
            await txn.update(
              'pending_rearscreen_actions',
              {'consumed': row.value},
              where: 'id = ? AND consumed = 0',
              whereArgs: [id],
            );
          }
          // 保存近期去重键。未决回执、隔离原因及其原始记录保留供审阅。
          await txn.execute(
            '''
            DELETE FROM rear_action_receipts WHERE updated_at < ?
              AND status NOT IN ('sending','offline','review','queued')
              AND NOT EXISTS (SELECT 1 FROM pending_rearscreen_actions q
                WHERE q.id=queue_id AND q.consumed<>1)
          ''',
            [nowMs - const Duration(days: 7).inMilliseconds],
          );
          // 兼容旧版已消费记录。隔离行和待回传行不会被当作普通历史清除。
          await txn.execute('''
            DELETE FROM pending_rearscreen_actions WHERE id IN (
              SELECT id FROM pending_rearscreen_actions WHERE consumed = 1
                AND id NOT IN (SELECT queue_id FROM rear_action_receipts WHERE status = 'review')
              ORDER BY id LIMIT 100)
          ''');
        }
      } else if (saved.json != _lastSavedSnapshotJson ||
          batch.added.isNotEmpty) {
        await _flushFileStore(
          snapshot: saved.snapshot,
          bandJson: saved.band,
          history: batch.state.history,
        );
        _memoryHistory
          ..clear()
          ..addAll(batch.state.history);
      }
      return batch.state;
    }

    final result = db == null
        ? await restore(null)
        : await db.transaction(restore);
    if (invalid.isNotEmpty) {
      AppLogger.instance.warn(
        'storage',
        '已隔离无法解析的硬件动作',
        fields: {'rowIds': invalid.take(20).toList(), 'count': invalid.length},
      );
    }
    if (saved.json != _lastSavedSnapshotJson ||
        result.mergedRearActionCount > 0) {
      await _publish(saved, db);
    }
    return result;
  });

  Future<PocketPetSnapshot?> _readSnapshot(DatabaseExecutor db) async {
    final rows = await db.query(
      'rearscreen_snapshot',
      where: 'id = 1',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return PocketPetSnapshot.fromJson(
      jsonDecode(rows.single['snapshot_json'] as String)
          as Map<String, dynamic>,
    );
  }

  Future<List<DecisionHistoryEntry>> _readHistory(DatabaseExecutor db) async {
    final rows = await db.query(
      'decision_history',
      orderBy: 'resolved_at DESC, id DESC',
      limit: 50,
    );
    return rows.map(_decodeHistory).toList();
  }

  DecisionHistoryEntry _decodeHistory(Map<String, Object?> row) =>
      DecisionHistoryEntry(
        decision: PendingDecision.fromJson(
          jsonDecode(row['decision_json'] as String) as Map<String, dynamic>,
        ),
        outcome: row['outcome'] as String,
        resolvedAt: row['resolved_at'] as int,
        selectedOptionLabel: row['selected_option_label'] as String?,
        resolvedFrom: row['resolved_from'] as String?,
        voiceNote: row['voice_note'] as String?,
      );

  Future<List<PendingRearActionRecord>> _readActions(
    DatabaseExecutor db,
    int status,
  ) async {
    final rows = await db.query(
      'pending_rearscreen_actions',
      where: 'consumed = ?',
      whereArgs: [status],
      orderBy: 'id ASC',
    );
    return rows
        .map(
          (row) => PendingRearActionRecord(
            id: row['id'] as int,
            actionType: row['action_type'] as String,
            payloadJson: row['payload_json'] as String,
            createdAt: row['created_at'] as int,
          ),
        )
        .toList();
  }

  Future<void> _insertHistory(
    DatabaseExecutor db,
    DecisionHistoryEntry entry,
  ) async {
    final encoded = jsonEncode(entry.decision.toJson());
    if ((await db.query(
      'decision_history',
      columns: ['id'],
      where: 'decision_json = ?',
      whereArgs: [encoded],
      limit: 1,
    )).isNotEmpty) {
      return;
    }
    await db.insert('decision_history', {
      'decision_json': encoded,
      'outcome': entry.outcome,
      'selected_option_label': entry.selectedOptionLabel,
      'resolved_at': entry.resolvedAt,
      'resolved_from': entry.resolvedFrom,
      'voice_note': entry.voiceNote,
    });
  }

  /// 快照与手环投影共同提交成功后，才允许去重和通知宿主。
  Future<void> saveSnapshot(
    PocketPetSnapshot snapshot, {
    List<DecisionHistoryEntry> confirmed = const [],
  }) =>
      _stateQueue.run(() async {
        await _ensureFileStoreLoaded();
        final saved = _SnapshotWrite(snapshot);
        if (saved.json == _lastSavedSnapshotJson && confirmed.isEmpty) return;
        final db = await _openDb();
        if (db == null) {
          final history = [...confirmed, ..._memoryHistory];
          await _flushFileStore(snapshot: snapshot, bandJson: saved.band, history: history);
          _memoryHistory.insertAll(0, confirmed);
        } else {
          await db.transaction((txn) async {
            for (final entry in confirmed) {
              await _insertHistory(txn, entry);
            }
            await saved.write(txn);
          });
        }
        await _publish(saved, db);
      });

  Future<void> _publish(_SnapshotWrite saved, Database? db) async {
    _memorySnapshot = saved.snapshot;
    _lastSavedSnapshotJson = saved.json;
    _memoryBandSnapshotLiteJson = saved.band;
    await NativeBridge.instance.notifySnapshotChanged(
      saved.snapshot,
      preEncodedJson: saved.json,
      alreadyPersistedInDb: db != null,
    );
  }

  /// 兼容旧版已结算的待回传行。新版等待原生确认的行使用独立标记 4。
  Future<List<DecisionHistoryEntry>> deliverRearDecisions(
    Future<RearDelivery> Function(DecisionResolution) send,
  ) => _deliveryQueue.run(() async {
    final db = await _openDb();
    final changes = <DecisionHistoryEntry>[];
    if (db == null) return changes;
    for (final row in await _readActions(db, _awaitingBridge)) {
      final action = row.tryParseAction();
      if (action is! ResolveDecisionAction) continue;
      final res = action.resolution;
      final status = await send(res);
      if (status == RearDelivery.retry) continue;
      final entry = await db.transaction((txn) async {
        final n = await txn.update(
          'pending_rearscreen_actions',
          {'consumed': _done},
          where: 'id = ? AND consumed = ?',
          whereArgs: [row.id, _awaitingBridge],
        );
        if (n != 1 || res.outcome == 'deferred') return null;
        final candidates = await txn.query(
          'decision_history',
          where: 'resolved_at = ? AND outcome = ?',
          whereArgs: [res.resolvedAt, 'pending'],
        );
        for (final item in candidates) {
          if (_decodeHistory(item).decision.decisionId != res.decisionId) {
            continue;
          }
          final outcome = status == RearDelivery.confirmed
              ? res.outcome
              : 'invalid';
          await txn.update(
            'decision_history',
            {'outcome': outcome},
            where: 'id = ?',
            whereArgs: [item['id']],
          );
          return _decodeHistory({...item, 'outcome': outcome});
        }
        return null;
      });
      if (entry != null) changes.add(entry);
    }
    return changes;
  });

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
      await _insertHistory(db, entry);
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
