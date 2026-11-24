package com.pocketpet.pocket_pet_mobile

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.UriMatcher
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * Pocket Pet 自有 ContentProvider（零外部中间件，替代第三方 UriRoute）。
 * 暴露三个端点供小米 17 Pro 妙享背屏 MAML WebView 直接调用：
 * - content://com.pocketpet.provider/state   -> 零 Flutter Engine 冷启秒读快照 JSON
 * - content://com.pocketpet.provider/action  -> 动作入队并在决策拍板时原生轻 HTTP 直回 Mac
 * - content://com.pocketpet.provider/haptic  -> 直接驱动小米 X 轴线性马达分级波形
 */
class PocketPetContentProvider : ContentProvider() {

    private lateinit var dbHelper: PocketPetDatabaseHelper
    private val ioExecutor = Executors.newSingleThreadExecutor()

    override fun onCreate(): Boolean {
        val ctx = context ?: return false
        dbHelper = PocketPetDatabaseHelper(ctx.applicationContext)
        return true
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?
    ): Cursor? {
        val ctx = context ?: return null
        return when (uriMatcher.match(uri)) {
            CODE_STATE -> {
                val cursor = MatrixCursor(arrayOf("snapshot_json", "updated_at"))
                val latest = dbHelper.readLatestSnapshot()
                if (latest != null) {
                    cursor.addRow(arrayOf(latest.first, latest.second))
                } else {
                    cursor.addRow(arrayOf("{}", 0L))
                }
                cursor.setNotificationUri(ctx.contentResolver, STATE_URI)
                cursor
            }

            CODE_ACTION -> {
                val actionType = uri.getQueryParameter("type") ?: "pet_tap"
                val payload = uri.getQueryParameter("payload") ?: """{"type":"$actionType"}"""
                handleRearAction(ctx, actionType, payload)
                MatrixCursor(arrayOf("ok")).apply { addRow(arrayOf(1)) }
            }

            CODE_HAPTIC -> {
                val pattern = uri.getQueryParameter("pattern") ?: "pet_tap"
                LinearHapticPlayer.playPreset(ctx, pattern)
                MatrixCursor(arrayOf("ok")).apply { addRow(arrayOf(1)) }
            }

            else -> null
        }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? {
        val ctx = context ?: return null
        if (uriMatcher.match(uri) == CODE_ACTION && values != null) {
            val actionType = values.getAsString("type") ?: "pet_tap"
            val payload = values.getAsString("payload") ?: """{"type":"$actionType"}"""
            val rowId = handleRearAction(ctx, actionType, payload)
            return Uri.withAppendedPath(ACTION_URI, rowId.toString())
        }
        return null
    }

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?
    ): Int = 0

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun getType(uri: Uri): String? = when (uriMatcher.match(uri)) {
        CODE_STATE -> "vnd.android.cursor.item/vnd.pocketpet.state"
        CODE_ACTION -> "vnd.android.cursor.item/vnd.pocketpet.action"
        CODE_HAPTIC -> "vnd.android.cursor.item/vnd.pocketpet.haptic"
        else -> null
    }

    private fun handleRearAction(context: Context, actionType: String, payloadJson: String): Long {
        val now = System.currentTimeMillis()
        val rowId = dbHelper.enqueueRearAction(actionType, payloadJson, now)
        context.contentResolver.notifyChange(STATE_URI, null)

        // 若主屏 App 进程处于活跃/后台保活状态，立即通过包内广播通知 Flutter 实时合并动作并刷新权威快照
        val syncIntent = Intent(ACTION_REAR_ACTION_ENQUEUED).apply {
            setPackage(context.packageName)
            putExtra(EXTRA_ACTION_TYPE, actionType)
        }
        context.sendBroadcast(syncIntent)

        // 决策拍板动作无需等待拉起 Flutter UI，直接由原生轻 HTTP 客户端异步回传 Mac 桥接服务
        if (actionType == "resolve_decision") {
            forwardDecisionCallbackAsync(context, payloadJson)
        }
        return rowId
    }

    private fun forwardDecisionCallbackAsync(context: Context, payloadJson: String) {
        val prefs = context.getSharedPreferences(PREFS_BRIDGE, Context.MODE_PRIVATE)
        val baseUrl = prefs.getString(KEY_BASE_URL, null)?.trimEnd('/') ?: return
        val token = prefs.getString(KEY_BEARER_TOKEN, null) ?: return
        if (baseUrl.isEmpty() || token.isEmpty()) return

        ioExecutor.execute {
            var conn: HttpURLConnection? = null
            try {
                val url = URL("$baseUrl/v1/decisions/resolve")
                conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 4000
                    readTimeout = 4000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json; charset=utf-8")
                    setRequestProperty("Authorization", "Bearer $token")
                }
                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                    writer.write(payloadJson)
                    writer.flush()
                }
                conn.responseCode
            } catch (_: Exception) {
                // 网络抖动时不崩溃，动作已安全入队，待主屏 App 同步重放
            } finally {
                conn?.disconnect()
            }
        }
    }

    companion object {
        const val AUTHORITY = "com.pocketpet.provider"
        val STATE_URI: Uri = Uri.parse("content://$AUTHORITY/state")
        val ACTION_URI: Uri = Uri.parse("content://$AUTHORITY/action")

        const val PREFS_BRIDGE = "pocket_pet_bridge_prefs"
        const val KEY_BASE_URL = "bridge_base_url"
        const val KEY_BEARER_TOKEN = "bridge_bearer_token"
        const val ACTION_REAR_ACTION_ENQUEUED = "com.pocketpet.ACTION_REAR_ACTION_ENQUEUED"
        const val EXTRA_ACTION_TYPE = "actionType"

        private const val CODE_STATE = 1
        private const val CODE_ACTION = 2
        private const val CODE_HAPTIC = 3

        private val uriMatcher = UriMatcher(UriMatcher.NO_MATCH).apply {
            addURI(AUTHORITY, "state", CODE_STATE)
            addURI(AUTHORITY, "action", CODE_ACTION)
            addURI(AUTHORITY, "haptic", CODE_HAPTIC)
        }
    }
}
