package com.pocketpet.pocket_pet_mobile

import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import android.os.SystemClock
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.UriMatcher
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Binder
import android.os.Process
import android.content.pm.PackageManager

/**
 * Pocket Pet 自有 ContentProvider（零外部中间件，替代第三方 UriRoute）。
 * 暴露状态、部署诊断、动作和触觉端点供小米 17 Pro 妙享背屏 MAML WebView 直接调用：
 * - content://com.pocketpet.provider/state   -> 零 Flutter Engine 冷启秒读快照 JSON
 * - content://com.pocketpet.provider/deployment -> 仅真实背屏可确认页面和快照
 * - content://com.pocketpet.provider/action  -> 动作入队并在决策拍板时原生轻 HTTP 直回 Mac
 * - content://com.pocketpet.provider/haptic  -> 直接驱动小米 X 轴线性马达分级波形
 */
class PocketPetContentProvider : ContentProvider() {

    private lateinit var dbHelper: PocketPetDatabaseHelper

    override fun onCreate(): Boolean {
        val ctx = context ?: return false
        NativeFileLogger.init(ctx.applicationContext)
        dbHelper = PocketPetDatabaseHelper(ctx.applicationContext)
        // Provider 与应用同寿命，锁屏变化即使没有新存档也需要重新选择公开投影。
        ctx.applicationContext.registerReceiver(object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                context.contentResolver.notifyChange(STATE_URI, null)
            }
        }, IntentFilter().apply {
            addAction(Intent.ACTION_USER_PRESENT)
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
        })
        return true
    }

    private fun unlocked(ctx: Context): Boolean = try {
        val keyguard = ctx.getSystemService(KeyguardManager::class.java)
        allowRearDetails(ctx.getSystemService(PowerManager::class.java)?.isInteractive,
            keyguard?.isKeyguardLocked, keyguard?.isDeviceLocked)
    } catch (_: SecurityException) {
        false
    }

    private fun checkAccess(ctx: Context, stateOnly: Boolean): RearAccess {
        val uid = Binder.getCallingUid()
        if (uid == Process.myUid()) return rearAccess(true, null, false, false)
        val caller = callingPackage
        val pm = ctx.packageManager
        val belongs = caller != null && pm.getPackagesForUid(uid)?.contains(caller) == true
        val signed = belongs && pm.checkSignatures(caller!!, "android") == PackageManager.SIGNATURE_MATCH
        val access = rearAccess(false, caller, belongs, signed)
        if (access != RearAccess.WRITE && !(stateOnly && access == RearAccess.PREVIEW)) {
            throw SecurityException("未授权的背屏访问")
        }
        return access
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?
    ): Cursor? {
        val ctx = context ?: return null
        val route = uriMatcher.match(uri)
        val access = checkAccess(ctx, route == CODE_STATE || route == CODE_DEPLOYMENT)
        val install = uri.getQueryParameter("install")
        val version = uri.getQueryParameter("version")
        val realHost = access == RearAccess.WRITE && Binder.getCallingUid() != Process.myUid()
        return when (route) {
            CODE_DEPLOYMENT -> {
                var ok = false
                val delivery = uri.getQueryParameter("delivery")?.toLongOrNull()
                if (realHost && delivery != null) RearDeployment.observe(ctx) {
                    ok = it.report(install, version, uri.getQueryParameter("page"), delivery, System.currentTimeMillis())
                }
                MatrixCursor(arrayOf("ok")).apply { addRow(arrayOf(if (ok) 1 else 0)) }
            }
            CODE_STATE -> {
                val cursor = MatrixCursor(arrayOf("snapshot_json", "updated_at", "receipts_json"))
                // 壁纸预览使用前端内置的初始宠物，完全不读真实快照和操作记录。
                if (access == RearAccess.PREVIEW) {
                    RearDeployment.observe(ctx) { it.read(install, version, true, 0, System.currentTimeMillis()) }
                    cursor.addRow(arrayOf<Any>("""{"preview":true}""", 0L, "[]"))
                } else {
                    val delivery = SystemClock.elapsedRealtimeNanos() / 1000
                    val latest = dbHelper.readDisplay(unlocked(ctx), delivery)
                    cursor.addRow(arrayOf<Any>(latest?.json ?: "{}", latest?.updatedAt ?: 0L,
                        dbHelper.readRearReceipts(latest?.details == true)))
                    if (realHost) RearDeployment.observe(ctx) {
                        it.read(install, version, false, if (latest == null) 0L else delivery, System.currentTimeMillis())
                    }
                    cursor.setNotificationUri(ctx.contentResolver, STATE_URI)
                }
                cursor
            }
            CODE_ACTION -> {
                val row = handleRearAction(ctx, uri.getQueryParameter("type"), uri.getQueryParameter("payload"))
                MatrixCursor(arrayOf("ok")).apply { addRow(arrayOf(if (row > 0) 1 else 0)) }
            }
            CODE_HAPTIC -> {
                val pattern = uri.getQueryParameter("pattern").orEmpty()
                val played = pattern.length in 1..48 && LinearHapticPlayer.hasPreset(pattern) &&
                    LinearHapticPlayer.playPreset(ctx, pattern)
                MatrixCursor(arrayOf("ok")).apply { addRow(arrayOf(if (played) 1 else 0)) }
            }
            else -> null
        }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? {
        val ctx = context ?: return null
        checkAccess(ctx, false)
        if (uriMatcher.match(uri) != CODE_ACTION || values == null) return null
        val row = handleRearAction(ctx, values.getAsString("type"), values.getAsString("payload"))
        return if (row > 0) Uri.withAppendedPath(ACTION_URI, row.toString()) else null
    }

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?
    ): Int = 0

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun getType(uri: Uri): String? = when (uriMatcher.match(uri)) {
        CODE_DEPLOYMENT -> "vnd.android.cursor.item/vnd.pocketpet.deployment"
        CODE_STATE -> "vnd.android.cursor.item/vnd.pocketpet.state"
        CODE_ACTION -> "vnd.android.cursor.item/vnd.pocketpet.action"
        CODE_HAPTIC -> "vnd.android.cursor.item/vnd.pocketpet.haptic"
        else -> null
    }

    private fun handleRearAction(context: Context, type: String?, payload: String?): Long {
        if (type == null || payload == null) return -1L
        if ((type == "resolve_decision" || type == "trigger_voice") && !unlocked(context)) return -1L
        return try {
            HardwareActionDispatcher.dispatchAction(context, dbHelper, type, payload, "rearscreen")
        } catch (error: Exception) {
            NativeFileLogger.warn("rearscreen", "背屏动作校验或入队失败", mapOf("error" to error.javaClass.simpleName))
            -1L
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

        private const val CODE_DEPLOYMENT = 4
        private const val CODE_STATE = 1
        private const val CODE_ACTION = 2
        private const val CODE_HAPTIC = 3

        private val uriMatcher = UriMatcher(UriMatcher.NO_MATCH).apply {
            addURI(AUTHORITY, "deployment", CODE_DEPLOYMENT)
            addURI(AUTHORITY, "state", CODE_STATE)
            addURI(AUTHORITY, "action", CODE_ACTION)
            addURI(AUTHORITY, "haptic", CODE_HAPTIC)
        }
    }
}
