import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../engine/pet_engine.dart';
import '../protocol/models.dart';
import '../screens/decision_inbox_sheet.dart';
import '../services/mac_bridge_client.dart';
import '../services/native_bridge.dart';
import '../services/notification_models.dart';

// 持久化层返回结果（已自动合并离线背屏动作并完成时间戳结算）
class HydratedPetState {
  const HydratedPetState({
    required this.snapshot,
    required this.history,
    required this.mergedRearActionCount,
    this.resolvedRearDecisions = const [],
  });

  final PocketPetSnapshot snapshot;
  final List<DecisionHistoryEntry> history;
  final int mergedRearActionCount;
  final List<DecisionResolution> resolvedRearDecisions;
}

// 统一本地持久化仓储
// Android / iOS 直连共享 SQLite 文件 pocket_pet.db（WAL 模式，与 Android Kotlin ContentProvider 同库零复制），
// Web 预览与单元测试自动降级为内存后端。
class PetRepository {
  PetRepository({this.useMemoryOnly = false});

  static const String dbFileName = 'pocket_pet.db';
  static const String notificationPreferencesKey = 'notification_preferences';
  static const String macBridgeConfigKey = 'mac_bridge_config';
  final bool useMemoryOnly;

  Database? _db;
  PocketPetSnapshot? _memorySnapshot;
  final List<DecisionHistoryEntry> _memoryHistory = [];
  NotificationPreferences? _memoryNotificationPrefs;
  MacBridgeConfig? _memoryMacBridgeConfig;
  bool _appPreferencesEnsured = false;

  bool get _shouldUseSqflite =>
      !useMemoryOnly &&
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<Database?> _openDb() async {
    if (!_shouldUseSqflite) return null;
    if (_db != null) return _db;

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
              resolved_at INTEGER NOT NULL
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
    _appPreferencesEnsured = true;
  }

  /// 读取本机通知偏好；内存模式或字段损坏时回落到方向 A 默认值
  Future<NotificationPreferences> loadNotificationPreferences() async {
    final db = await _openDb();
    if (db == null) {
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
    _memoryNotificationPrefs = prefs;
    final db = await _openDb();
    if (db == null) return;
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

  /// 读取本机保存的 Mac 协同桥接配对与语音引擎配置
  Future<MacBridgeConfig?> loadMacBridgeConfig() async {
    final db = await _openDb();
    if (db == null) return _memoryMacBridgeConfig;
    final rows = await db.query(
      'app_preferences',
      columns: ['pref_value'],
      where: 'pref_key = ?',
      whereArgs: [macBridgeConfigKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final raw = rows.first['pref_value'] as String?;
    if (raw == null || raw.isEmpty) return null;
    try {
      return MacBridgeConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// 保存或清除 Mac 协同桥接配对配置
  Future<void> saveMacBridgeConfig(MacBridgeConfig? config) async {
    _memoryMacBridgeConfig = config;
    final db = await _openDb();
    if (db == null) return;
    if (config == null) {
      await db.delete(
        'app_preferences',
        where: 'pref_key = ?',
        whereArgs: [macBridgeConfigKey],
      );
      return;
    }
    await db.insert(
      'app_preferences',
      {
        'pref_key': macBridgeConfigKey,
        'pref_value': jsonEncode(config.toJson()),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 读取最新快照、合并小米背屏离线动作队列并按 nowMs 执行纯函数结算
  Future<HydratedPetState> hydrate(
    int nowMs, {
    required PocketPetSnapshot Function(int nowMs) fallbackBuilder,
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
        );
      }).toList();
    } else {
      loaded = _memorySnapshot;
      history = List<DecisionHistoryEntry>.from(_memoryHistory);
    }

    var snapshot = loaded ?? fallbackBuilder(nowMs);

    // 拉取并合并背屏在 App 后台/息屏期间提交的动作
    final queuedRearActions =
        await NativeBridge.instance.drainPendingRearActions();
    var mergedCount = 0;
    final resolvedRearDecisions = <DecisionResolution>[];
    for (final item in queuedRearActions) {
      final action = item.tryParseAction();
      if (action != null) {
        if (action is ResolveDecisionAction) {
          final res = action.resolution;
          PendingDecision? target;
          for (final d in snapshot.pendingDecisions) {
            if (d.decisionId == res.decisionId) {
              target = d;
              break;
            }
          }
          // 安全红线双保险：极高危决策严禁接受来自背屏的 approved 回执
          if (target != null &&
              target.riskLevel == DecisionRiskLevel.critical &&
              res.resolvedFrom == 'rearscreen' &&
              res.outcome == 'approved') {
            continue;
          }
          resolvedRearDecisions.add(res);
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
      history: history,
      mergedRearActionCount: mergedCount,
      resolvedRearDecisions: resolvedRearDecisions,
    );
  }

  /// 持久化权威快照并即时广播通知小米背屏 ContentProvider 与 iOS App Group
  Future<void> saveSnapshot(PocketPetSnapshot snapshot) async {
    _memorySnapshot = snapshot;
    final db = await _openDb();
    if (db != null) {
      await db.insert(
        'rearscreen_snapshot',
        {
          'id': 1,
          'snapshot_json': jsonEncode(snapshot.toJson()),
          'updated_at': snapshot.events.lastTickAt,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await NativeBridge.instance.notifySnapshotChanged(snapshot);
  }

  /// 追加一条已拍板决策历史
  Future<void> appendDecisionHistory(DecisionHistoryEntry entry) async {
    _memoryHistory.insert(0, entry);
    final db = await _openDb();
    if (db != null) {
      await db.insert('decision_history', {
        'decision_json': jsonEncode(entry.decision.toJson()),
        'outcome': entry.outcome,
        'selected_option_label': entry.selectedOptionLabel,
        'resolved_at': entry.resolvedAt,
      });
    }
  }

  /// 读取内置 MAML 模板并注入当前机型校准参数
  Future<String> renderRearScreenManifest(
    RearScreenCalibration calibration,
  ) async {
    final template = await rootBundle.loadString(
      'assets/rearscreen/manifest.template.xml',
    );
    return template
        .replaceAll('{{CANVAS_WIDTH}}', '${calibration.canvasWidth}')
        .replaceAll('{{CANVAS_HEIGHT}}', '${calibration.canvasHeight}')
        .replaceAll('{{CUTOUT_WIDTH}}', '${calibration.cutoutWidth}')
        .replaceAll('{{CORNER_RADIUS}}', '${calibration.cornerRadius}')
        .replaceAll('{{OFFSET_X}}', '${calibration.offsetX}')
        .replaceAll('{{OFFSET_Y}}', '${calibration.offsetY}');
  }

  /// 生成并导出小米 17 Pro 妙享背屏静态包（Download 默认通道或 Shizuku 自动直写）
  Future<RearScreenExportResult> exportRearScreenPackage(
    RearScreenCalibration calibration, {
    bool preferShizuku = false,
  }) async {
    final manifestXml = await renderRearScreenManifest(calibration);
    final indexHtml = await rootBundle.loadString(
      'assets/rearscreen/index.html',
    );
    return NativeBridge.instance.exportRearScreenBundle(
      calibration: calibration,
      preferShizuku: preferShizuku,
      manifestXml: manifestXml,
      indexHtml: indexHtml,
    );
  }
}
