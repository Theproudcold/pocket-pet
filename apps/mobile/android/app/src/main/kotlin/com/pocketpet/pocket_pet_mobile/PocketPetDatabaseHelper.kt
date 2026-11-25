package com.pocketpet.pocket_pet_mobile

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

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

    fun upsertSnapshot(snapshotJson: String, updatedAt: Long) {
        val db = writableDatabase
        ensureTables(db)
        val values = ContentValues().apply {
            put("id", 1)
            put("snapshot_json", snapshotJson)
            put("updated_at", updatedAt)
        }
        db.insertWithOnConflict(
            "rearscreen_snapshot",
            null,
            values,
            SQLiteDatabase.CONFLICT_REPLACE
        )
    }

    fun enqueueRearAction(actionType: String, payloadJson: String, createdAt: Long): Long {
        val db = writableDatabase
        ensureTables(db)
        val values = ContentValues().apply {
            put("action_type", actionType)
            put("payload_json", payloadJson)
            put("created_at", createdAt)
            put("consumed", 0)
        }
        return db.insert("pending_rearscreen_actions", null, values)
    }

    fun drainPendingActions(): List<Map<String, Any>> {
        val db = writableDatabase
        ensureTables(db)
        val records = mutableListOf<Map<String, Any>>()
        db.beginTransaction()
        try {
            db.rawQuery(
                "SELECT id, action_type, payload_json, created_at FROM pending_rearscreen_actions WHERE consumed = 0 ORDER BY id ASC",
                null
            ).use { cursor ->
                while (cursor.moveToNext()) {
                    records.add(
                        mapOf(
                            "id" to cursor.getLong(0),
                            "actionType" to cursor.getString(1),
                            "payloadJson" to cursor.getString(2),
                            "createdAt" to cursor.getLong(3)
                        )
                    )
                }
            }
            if (records.isNotEmpty()) {
                db.execSQL("UPDATE pending_rearscreen_actions SET consumed = 1 WHERE consumed = 0")
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        return records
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
