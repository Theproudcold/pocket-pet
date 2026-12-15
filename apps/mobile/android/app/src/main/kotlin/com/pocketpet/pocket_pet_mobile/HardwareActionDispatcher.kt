package com.pocketpet.pocket_pet_mobile

import android.content.Context
import android.content.Intent
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/** 硬件动作先落盘，网络与进程内通知一律在事务外执行。 */
object HardwareActionDispatcher {
    private val ioExecutor = Executors.newSingleThreadExecutor()

    fun dispatchAction(
        context: Context, dbHelper: PocketPetDatabaseHelper, actionType: String, payloadJson: String,
        source: String
    ): Long {
        val app = context.applicationContext
        val now = System.currentTimeMillis()
        val queued = dbHelper.enqueueRearAction(actionType, payloadJson, source, now)
        val action = queued.action ?: return queued.rowId
        val remote = action.target != null || action.type == "trigger_voice"
        notify(app, if (remote) null else action.type)
        if (remote) ioExecutor.execute { deliver(app, dbHelper, action, false, now) }
        return queued.rowId
    }

    /** 回前台或重新连接时只对账决策。收音请求不进重试队列。 */
    fun reconcile(context: Context, db: PocketPetDatabaseHelper) {
        val app = context.applicationContext
        ioExecutor.execute {
            for (action in db.pendingDecisions()) {
                deliver(app, db, action, true, System.currentTimeMillis())
            }
        }
    }

    private fun notify(context: Context, action: String?) {
        context.contentResolver.notifyChange(PocketPetContentProvider.STATE_URI, null)
        if (action != null) {
            context.sendBroadcast(Intent(PocketPetContentProvider.ACTION_REAR_ACTION_ENQUEUED).apply {
                setPackage(context.packageName)
                putExtra(PocketPetContentProvider.EXTRA_ACTION_TYPE, action)
            })
        }
    }

    private fun deliver(context: Context, db: PocketPetDatabaseHelper, action: RearAction, retry: Boolean, queuedAt: Long) {
        val target = action.target
        val result = try {
            val prefs = context.getSharedPreferences(PocketPetContentProvider.PREFS_BRIDGE, Context.MODE_PRIVATE)
            val base = prefs.getString(PocketPetContentProvider.KEY_BASE_URL, null)?.trimEnd('/')
            val token = SecureVaultStore.readOrMigrateLegacyBridgeToken(context)
            if (base.isNullOrBlank() || token.isNullOrBlank()) {
                RearReceipt(if (target == null) "voice_failed" else "review")
            } else if (target == null) {
                if (System.currentTimeMillis() - queuedAt !in 0L..3999L) RearReceipt("voice_failed")
                else {
                    val (code, body) = request(base + "/v1/voice/capture-mac", token, action.payload, 15000)
                    RearReceipt(if (code in 200..299 && body.optBoolean("ok")) "voice_done" else "voice_failed")
                }
            } else {
                val resolution = action.payload.getJSONObject("resolution")
                resolveWithMac(target, resolution, action.id, retry, System::currentTimeMillis) { path, payload ->
                    request(base + path, token, payload)
                }
            }
        } catch (error: Exception) {
            NativeFileLogger.warn("rearscreen", "硬件动作未获得有效回执", mapOf("error" to error.javaClass.simpleName))
            RearReceipt(if (target == null) "voice_failed" else "offline")
        }
        val now = System.currentTimeMillis()
        val settled = if (result.status == "offline" && target != null && now >= target.getLong("expiresAt")) {
            RearReceipt("expired")
        } else result
        db.recordReceipt(action, settled, now)
        val changed = settled.resolution != null || settled.status in setOf("expired", "withdrawn")
        notify(context, if (changed) action.type else null)
    }

    private fun request(
        url: String, token: String, body: JSONObject?, timeout: Int = 4000
    ): Pair<Int, JSONObject> {
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.requestMethod = if (body == null) "GET" else "POST"
            connection.connectTimeout = 4000
            connection.readTimeout = timeout
            connection.setRequestProperty("Authorization", "Bearer $token")
            if (body != null) {
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                connection.outputStream.bufferedWriter(Charsets.UTF_8).use { it.write(body.toString()) }
            }
            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val text = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            return code to (runCatching { JSONObject(text) }.getOrNull() ?: JSONObject())
        } finally {
            connection.disconnect()
        }
    }
}
