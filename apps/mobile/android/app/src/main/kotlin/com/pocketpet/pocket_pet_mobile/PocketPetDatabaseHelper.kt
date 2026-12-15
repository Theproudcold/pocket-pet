package com.pocketpet.pocket_pet_mobile

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONArray
import org.json.JSONObject

/**
 * 与 Flutter sqflite 共享同一物理 SQLite 文件（pocket_pet.db，WAL 模式）的原生助手。
 * 使小米 17 Pro 妙享背屏 ContentProvider 无需唤醒 Flutter Engine 即可毫秒级直读快照与入队动作。
 */
class PocketPetDatabaseHelper(context: Context) :
    SQLiteOpenHelper(context, DB_NAME, null, DB_VERSION) {

    @Volatile
    private var tablesEnsured: Boolean = false

    override fun onConfigure(db: SQLiteDatabase) {
        super.onConfigure(db)
        db.enableWriteAheadLogging()
    }

    override fun onCreate(db: SQLiteDatabase) {
        ensureTables(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        tablesEnsured = false
        ensureTables(db)
    }

    private fun ensureTables(db: SQLiteDatabase) {
        if (tablesEnsured) return
        synchronized(this) {
            if (tablesEnsured) return
            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS rearscreen_snapshot (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    snapshot_json TEXT NOT NULL,
                    updated_at INTEGER NOT NULL
                )
                """.trimIndent()
            )
            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS pending_rearscreen_actions (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    action_type TEXT NOT NULL,
                    payload_json TEXT NOT NULL,
                    created_at INTEGER NOT NULL,
                    consumed INTEGER NOT NULL DEFAULT 0
                )
                """.trimIndent()
            )
            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS decision_history (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    decision_json TEXT NOT NULL,
                    outcome TEXT NOT NULL,
                    selected_option_label TEXT,
                    resolved_at INTEGER NOT NULL
                )
                """.trimIndent()
            )
            // 本机键值偏好（通知设置等），保持 DB_VERSION = 1 的幂等建表
            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS app_preferences (
                    pref_key TEXT PRIMARY KEY,
                    pref_value TEXT NOT NULL,
                    updated_at INTEGER NOT NULL
                )
                """.trimIndent()
            )
            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS rear_display_snapshot (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    revision INTEGER NOT NULL,
                    public_json TEXT NOT NULL,
                    private_json TEXT,
                    updated_at INTEGER NOT NULL
                )
                """.trimIndent()
            )
            db.execSQL(
                """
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
                """.trimIndent()
            )
            db.execSQL("CREATE INDEX IF NOT EXISTS rear_decision ON rear_action_receipts(decision_id, expires_at)")
            tablesEnsured = true
        }
    }

    fun readLatestSnapshot(): Pair<String, Long>? {
        val db = readableDatabase
        ensureTables(db)
        db.rawQuery(
            "SELECT snapshot_json, updated_at FROM rearscreen_snapshot WHERE id = 1 LIMIT 1",
            null
        ).use { cursor ->
            if (cursor.moveToFirst()) {
                return Pair(cursor.getString(0), cursor.getLong(1))
            }
        }
        return null
    }

    internal fun readDisplay(unlocked: Boolean, delivery: Long): RearDisplay? {
        val db = readableDatabase
        ensureTables(db)
        // 锁屏时连私有列都不读入游标。
        val details = if (unlocked) "private_json" else "NULL"
        db.rawQuery("SELECT public_json,$details,revision,updated_at FROM rear_display_snapshot WHERE id=1", null).use {
            if (!it.moveToFirst()) return null
            return rearDisplay(it.getString(0), it.getString(1), it.getLong(2), it.getLong(3), unlocked, delivery)
        }
    }

    fun upsertSnapshot(snapshotJson: String, updatedAt: Long, publicJson: String?, privateJson: String?) {
        val db = writableDatabase
        ensureTables(db)
        val values = ContentValues().apply {
            put("id", 1)
            put("snapshot_json", snapshotJson)
            put("updated_at", updatedAt)
        }
        db.beginTransaction()
        try {
            db.replaceOrThrow("rearscreen_snapshot", null, values)
            db.execSQL("""INSERT OR REPLACE INTO rear_display_snapshot
                (id,revision,public_json,private_json,updated_at)
                VALUES (1,COALESCE((SELECT revision FROM rear_display_snapshot WHERE id=1),0)+1,?,?,?)""",
                arrayOf<Any?>(publicJson ?: """{"rearVersion":0}""", if (publicJson == null) null else privateJson, updatedAt))
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    internal data class Enqueued(val rowId: Long, val action: RearAction? = null)

    // consumed 0 可由 Flutter 结算，1 已完成，2 隔离，3 旧版待回传，4 等待 Mac。语音只发一次。
    internal fun enqueueRearAction(type: String, raw: String, source: String, now: Long): Enqueued {
        require(raw.length in 1..4096)
        val id = JSONObject(raw).getString("actionId")
        require((source == "band") == id.startsWith("band:"))
        val db = writableDatabase
        ensureTables(db)
        db.beginTransaction()
        try {
            db.rawQuery("SELECT queue_id, action_type FROM rear_action_receipts WHERE action_id=?", arrayOf(id)).use {
                if (it.moveToFirst()) {
                    require(it.getString(1) == type)
                    db.setTransactionSuccessful()
                    return Enqueued(it.getLong(0))
                }
            }
            val snapshot = if (type == "resolve_decision" || type == "trigger_voice") {
                JSONObject(readLatestSnapshot()?.first ?: "{}")
            } else JSONObject()
            if (source == "rearscreen" && type == "resolve_decision") {
                require(snapshot.optJSONObject("calibration")?.optBoolean("showTaskDetails") == true)
            }
            val action = normalizeRearAction(type, raw, snapshot, now, source)
            val target = action.target
            if (target != null) {
                db.rawQuery(
                    """SELECT queue_id FROM rear_action_receipts WHERE decision_id=? AND expires_at=?
                        AND status NOT IN ('deferred','review') LIMIT 1""",
                    arrayOf(target.getString("decisionId"), target.getLong("expiresAt").toString())
                ).use { require(!it.moveToFirst()) }
            }
            val row = db.insertOrThrow("pending_rearscreen_actions", null, ContentValues().apply {
                put("action_type", type)
                put("payload_json", action.payload.toString())
                put("created_at", now)
                put("consumed", when (type) {
                    "resolve_decision" -> 4
                    "trigger_voice" -> 1
                    else -> 0
                })
            })
            db.insertOrThrow("rear_action_receipts", null, ContentValues().apply {
                put("action_id", action.id)
                put("action_type", type)
                put("queue_id", row)
                put("status", if (target != null || type == "trigger_voice") "sending" else "queued")
                put("updated_at", now)
                if (target != null) {
                    put("decision_id", target.getString("decisionId"))
                    put("expires_at", target.getLong("expiresAt"))
                    put("decision_json", target.toString())
                }
            })
            db.setTransactionSuccessful()
            return Enqueued(row, action)
        } finally {
            db.endTransaction()
        }
    }

    internal fun pendingDecisions(): List<RearAction> {
        val db = readableDatabase
        ensureTables(db)
        return db.rawQuery(
            """SELECT r.action_id, q.payload_json, r.decision_json FROM rear_action_receipts r
               JOIN pending_rearscreen_actions q ON q.id=r.queue_id
               WHERE q.consumed=4 AND r.status IN ('sending','offline') ORDER BY q.id""", null
        ).use { cursor ->
            buildList {
                while (cursor.moveToNext()) {
                    add(RearAction(cursor.getString(0), "resolve_decision",
                        JSONObject(cursor.getString(1)), JSONObject(cursor.getString(2))))
                }
            }
        }
    }

    // 回执与可消费标志一起提交，断电后不能读到未确认的请求体。
    internal fun recordReceipt(action: RearAction, receipt: RearReceipt, now: Long) {
        val db = writableDatabase
        ensureTables(db)
        db.beginTransaction()
        try {
            val changed = db.update("rear_action_receipts", ContentValues().apply {
                put("status", receipt.status)
                put("updated_at", now)
            }, "action_id=? AND status IN ('sending','offline')", arrayOf(action.id))
            if (changed == 1 && action.target != null && receipt.status != "offline") {
                val updated = db.update("pending_rearscreen_actions", ContentValues().apply {
                    val result = receipt.resolution
                    if (result != null) {
                        put("payload_json", JSONObject(action.payload.toString()).put("resolution", result).toString())
                    }
                    put("consumed", if (result != null || receipt.status in setOf("expired", "withdrawn")) 0 else 1)
                }, "consumed=4 AND id=(SELECT queue_id FROM rear_action_receipts WHERE action_id=?)", arrayOf(action.id))
                check(updated == 1)
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun readRearReceipts(details: Boolean): String {
        val db = readableDatabase
        ensureTables(db)
        val results = JSONArray()
        db.rawQuery(
            """SELECT action_id, action_type, decision_id, status, detail, updated_at, expires_at
               FROM rear_action_receipts WHERE action_id NOT LIKE 'band:%'
               AND (? = '1' OR decision_id IS NULL)
               ORDER BY updated_at DESC, queue_id DESC LIMIT 32""", arrayOf(if (details) "1" else "0")
        ).use { cursor ->
            while (cursor.moveToNext()) {
                results.put(JSONObject().put("id", cursor.getString(0)).put("type", cursor.getString(1))
                    .put("decisionId", cursor.getString(2)).put("status", cursor.getString(3))
                    .put("detail", cursor.getString(4)).put("updatedAt", cursor.getLong(5))
                    .put("expiresAt", cursor.getLong(6)))
            }
        }
        return results.toString()
    }

    /** 零 Flutter Engine 唤醒直读小米手环精简快照 JSON（≤ 1.2 KB） */
    fun readBandSnapshotLite(): Pair<String, Long>? {
        val db = readableDatabase
        ensureTables(db)
        db.rawQuery(
            "SELECT pref_value, updated_at FROM app_preferences WHERE pref_key = ? LIMIT 1",
            arrayOf(KEY_BAND_SNAPSHOT_LITE)
        ).use { cursor ->
            if (cursor.moveToFirst()) {
                return Pair(cursor.getString(0), cursor.getLong(1))
            }
        }
        return null
    }

    companion object {
        const val DB_NAME = "pocket_pet.db"
        const val DB_VERSION = 1
        const val KEY_BAND_SNAPSHOT_LITE = "band_snapshot_lite_json"
    }
}
