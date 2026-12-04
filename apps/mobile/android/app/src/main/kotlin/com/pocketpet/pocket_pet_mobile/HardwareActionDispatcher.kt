package com.pocketpet.pocket_pet_mobile

import android.content.Context
import android.content.Intent
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * 硬件延伸入口共享动作分发器（供小米 17 Pro 妙享背屏 ContentProvider 与小米手环 Interconnect 桥接共用）。
 *
 * 职责边界：
 * - 零 Flutter Engine 唤醒：所有普通养宠动作入队至 SQLite 并广播唤醒存活中的主屏；
 * - 决策拍板（resolve_decision）与遥控收音（trigger_voice）直接经原生轻 HTTP 客户端异步回传 mac-bridge。
 */
object HardwareActionDispatcher {

    private val ioExecutor = Executors.newSingleThreadExecutor()

    fun dispatchAction(
        context: Context,
        dbHelper: PocketPetDatabaseHelper,
        actionType: String,
        payloadJson: String
    ): Long {
        // 背屏或手环单击语音入口：不写入养宠动作表，直接由原生轻 HTTP 异步触发 Mac 端收音
        if (actionType == "trigger_voice") {
            forwardBridgePostAsync(context, "/v1/voice/capture-mac", payloadJson)
            return 0L
        }

        val now = System.currentTimeMillis()
        val rowId = dbHelper.enqueueRearAction(actionType, payloadJson, now)
        context.contentResolver.notifyChange(PocketPetContentProvider.STATE_URI, null)

        // 若主屏 App 进程处于活跃/后台保活状态，立即通过包内广播通知 Flutter 实时合并动作并刷新权威快照
        val syncIntent = Intent(PocketPetContentProvider.ACTION_REAR_ACTION_ENQUEUED).apply {
            setPackage(context.packageName)
            putExtra(PocketPetContentProvider.EXTRA_ACTION_TYPE, actionType)
        }
        context.sendBroadcast(syncIntent)

        // 决策拍板动作无需等待拉起 Flutter UI，直接由原生轻 HTTP 客户端异步回传 Mac 桥接服务
        if (actionType == "resolve_decision") {
            forwardBridgePostAsync(context, "/v1/decisions/resolve", payloadJson)
        }
        return rowId
    }

    private fun forwardBridgePostAsync(
        context: Context,
        endpointPath: String,
        payloadJson: String
    ) {
        val appContext = context.applicationContext
        ioExecutor.execute {
            val prefs = appContext.getSharedPreferences(
                PocketPetContentProvider.PREFS_BRIDGE,
                Context.MODE_PRIVATE
            )
            val baseUrl = prefs.getString(PocketPetContentProvider.KEY_BASE_URL, null)
                ?.trimEnd('/') ?: run {
                NativeFileLogger.warn(
                    "rearscreen",
                    "息屏直回跳过：未配置桥接地址",
                    mapOf("endpoint" to endpointPath)
                )
                return@execute
            }
            val token = SecureVaultStore.readOrMigrateLegacyBridgeToken(appContext)
                ?: return@execute
            if (baseUrl.isEmpty() || token.isEmpty()) return@execute

            var conn: HttpURLConnection? = null
            try {
                val url = URL("$baseUrl$endpointPath")
                conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 4000
                    readTimeout = if (endpointPath.contains("capture-mac")) 15000 else 4000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json; charset=utf-8")
                    setRequestProperty("Authorization", "Bearer $token")
                }
                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                    writer.write(payloadJson.ifBlank { "{}" })
                    writer.flush()
                }
                val code = conn.responseCode
                if (code !in 200..299 && code != 409) {
                    NativeFileLogger.warn(
                        "rearscreen",
                        "原生直回 Mac 桥接返回非 2xx 状态码",
                        mapOf("endpoint" to endpointPath, "statusCode" to code)
                    )
                }
            } catch (e: Exception) {
                // 网络抖动时不崩溃，动作已安全入队，待主屏 App 同步重放；同时记录排查错误
                NativeFileLogger.error(
                    "rearscreen",
                    "原生直回 Mac 桥接网络失败",
                    fields = mapOf("endpoint" to endpointPath),
                    throwable = e
                )
            } finally {
                conn?.disconnect()
            }
        }
    }
}
