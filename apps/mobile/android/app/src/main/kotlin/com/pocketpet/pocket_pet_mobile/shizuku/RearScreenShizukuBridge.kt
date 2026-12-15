package com.pocketpet.pocket_pet_mobile.shizuku

import com.pocketpet.pocket_pet_mobile.RearDeployment
import com.pocketpet.pocket_pet_mobile.RearBundle
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.IBinder
import android.os.Looper
import com.pocketpet.pocket_pet_mobile.RearScreenPackageExporter
import com.pocketpet.pocket_pet_mobile.RearScreenZipBuilder
import org.json.JSONArray
import org.json.JSONObject
import rikka.shizuku.Shizuku
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/**
 * Shizuku 生命周期与短连接文件服务桥接：
 * - 统一封装状态探测（not_installed / not_running / unauthorized / ready）、授权申请与清理；
 * - 绑定短生命周期 UserService 读写小米主题管理器背屏槽位，避免常驻特权进程。
 */
object RearScreenShizukuBridge {

    const val STATE_NOT_INSTALLED = "not_installed"
    const val STATE_NOT_RUNNING = "not_running"
    const val STATE_UNAUTHORIZED = "unauthorized"
    const val STATE_READY = "ready"

    private const val SHIZUKU_PACKAGE = "moe.shizuku.privileged.api"
    private const val SHIZUKU_PERMISSION_REQUEST_CODE = 4201
    private const val SERVICE_CONNECT_TIMEOUT_SEC = 6L
    private const val SERVICE_PROCESS_SUFFIX = "rearscreen_shizuku"

    private val serviceLock = Any()
    private val permissionLock = Any()
    private val asyncExecutor = Executors.newSingleThreadExecutor()

    @Volatile
    private var activePermissionListener: Shizuku.OnRequestPermissionResultListener? = null

    fun checkShizukuState(context: Context): String {
        val installed = RearScreenPackageExporter.isShizukuInstalled(context)
        val binderAlive = try {
            Shizuku.pingBinder()
        } catch (_: Throwable) {
            false
        }
        if (!installed && !binderAlive) {
            return STATE_NOT_INSTALLED
        }
        if (!binderAlive) {
            return STATE_NOT_RUNNING
        }
        val granted = try {
            !Shizuku.isPreV11() &&
                Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
        } catch (_: Throwable) {
            false
        }
        return if (granted) STATE_READY else STATE_UNAUTHORIZED
    }

    fun getStatus(context: Context): Map<String, Any?> {
        val status = inspect(context)
        val slots = if (status["shizukuState"] == STATE_READY && status["scanFailed"] != true)
            status["slots"] as? List<*> else null
        return status + mapOf(
            "deployment" to RearDeployment.status(context, slots),
            "templateVersion" to RearBundle.VERSION
        )
    }

    private fun inspect(context: Context): Map<String, Any?> {
        val appContext = context.applicationContext
        val state = checkShizukuState(appContext)
        val version = if (state == STATE_READY || state == STATE_UNAUTHORIZED) {
            try {
                Shizuku.getVersion()
            } catch (_: Throwable) {
                0
            }
        } else {
            0
        }

        if (state != STATE_READY) {
            val msg = when (state) {
                STATE_NOT_INSTALLED -> "未检测到 Shizuku，可通过手动导出安装包部署到背屏。"
                STATE_NOT_RUNNING -> "Shizuku 已安装但服务未启动，请先在 Shizuku 中开启无线调试服务。"
                STATE_UNAUTHORIZED -> "Shizuku 服务运行中，授权 Pocket Pet 后即可一键写入背屏。"
                else -> "当前状态不可用"
            }
            return mapOf(
                "shizukuState" to state,
                "shizukuVersion" to version,
                "slots" to emptyList<Map<String, Any?>>(),
                "defaultSlotId" to null,
                "targetDirPath" to RearScreenPackageExporter.TARGET_MAML_RELATIVE_PATH,
                "message" to msg
            )
        }

        val backupDir = resolveBackupDir(appContext)
        val rawJson = try {
            withUserService(appContext) { service ->
                service.inspectSlotsJson(backupDir?.absolutePath ?: "")
            }
        } catch (e: Throwable) {
            return mapOf(
                "shizukuState" to STATE_READY,
                "shizukuVersion" to version,
                "slots" to emptyList<Map<String, Any?>>(),
                "defaultSlotId" to null,
                "targetDirPath" to RearScreenPackageExporter.TARGET_MAML_RELATIVE_PATH,
                "scanFailed" to true,
                "message" to "连接 Shizuku 文件服务失败：${e.message ?: "请确认 Shizuku 服务正常"}"
            )
        }

        val parsedSlots = parseSlotsFromJson(rawJson)
        val defaultSlotId = pickDefaultSlotId(parsedSlots)
        val statusMsg = if (parsedSlots.isEmpty()) {
            "Shizuku 已就绪，尚未检测到系统 AI 壁纸槽位。"
        } else {
            "Shizuku 已就绪，检测到 ${parsedSlots.size} 个 AI 壁纸槽位。"
        }
        return mapOf(
            "shizukuState" to STATE_READY,
            "shizukuVersion" to version,
            "slots" to parsedSlots,
            "defaultSlotId" to defaultSlotId,
            "targetDirPath" to RearScreenPackageExporter.TARGET_MAML_RELATIVE_PATH,
            "message" to statusMsg
        )
    }

    fun requestPermission(
        context: Context,
        onResult: (Map<String, Any?>) -> Unit
    ) {
        val appContext = context.applicationContext
        val currentState = checkShizukuState(appContext)
        if (currentState != STATE_UNAUTHORIZED) {
            asyncExecutor.execute { onResult(getStatus(appContext)) }
            return
        }

        synchronized(permissionLock) {
            if (activePermissionListener != null) {
                // 防止并发重复弹窗，直接回传最新状态
                asyncExecutor.execute { onResult(getStatus(appContext)) }
                return
            }

            lateinit var listener: Shizuku.OnRequestPermissionResultListener
            listener = Shizuku.OnRequestPermissionResultListener { requestCode, _ ->
                if (requestCode != SHIZUKU_PERMISSION_REQUEST_CODE) return@OnRequestPermissionResultListener
                synchronized(permissionLock) {
                    if (activePermissionListener === listener) {
                        activePermissionListener = null
                    }
                    try {
                        Shizuku.removeRequestPermissionResultListener(listener)
                    } catch (_: Throwable) {
                        // 忽略移除异常
                    }
                }
                asyncExecutor.execute {
                    onResult(getStatus(appContext))
                }
            }
            activePermissionListener = listener
            try {
                Shizuku.addRequestPermissionResultListener(listener)
                Shizuku.requestPermission(SHIZUKU_PERMISSION_REQUEST_CODE)
            } catch (_: Throwable) {
                activePermissionListener = null
                try {
                    Shizuku.removeRequestPermissionResultListener(listener)
                } catch (_: Throwable) {
                    // 忽略
                }
                asyncExecutor.execute {
                    onResult(getStatus(appContext))
                }
            }
        }
    }

    fun cleanup() {
        synchronized(permissionLock) {
            val listener = activePermissionListener ?: return
            activePermissionListener = null
            try {
                Shizuku.removeRequestPermissionResultListener(listener)
            } catch (_: Throwable) {
                // 忽略
            }
        }
    }

    fun openShizukuApp(context: Context): Boolean {
        return try {
            val launchIntent = context.packageManager.getLaunchIntentForPackage(SHIZUKU_PACKAGE)
                ?: return false
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(launchIntent)
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun patchSlot(
        context: Context,
        slotId: String?,
        manifestXml: String,
        indexHtml: String,
        rivAssetBytes: ByteArray?
    ): Map<String, Any?> {
        val appContext = context.applicationContext
        val state = checkShizukuState(appContext)
        if (state != STATE_READY) {
            val msg = when (state) {
                STATE_NOT_INSTALLED -> "未检测到 Shizuku，请安装并开启无线调试后重试，或点击「手动导出」。"
                STATE_NOT_RUNNING -> "Shizuku 服务未启动，请先打开 Shizuku 启动无线调试。"
                STATE_UNAUTHORIZED -> "尚未授权 Pocket Pet 使用 Shizuku，请先点击授权。"
                else -> "Shizuku 当前不可用。"
            }
            return mapOf(
                "ok" to false,
                "errorCode" to state,
                "message" to msg
            )
        }

        val baseExternalCache = appContext.externalCacheDir ?: appContext.getExternalFilesDir("rearscreen_staging_root")
            ?: return mapOf(
                "ok" to false,
                "errorCode" to "staging_unavailable",
                "message" to "无法创建外部缓存目录，请检查存储可用空间。"
            )
        val stagingDir = File(baseExternalCache, "rearscreen_staging").apply {
            if (exists()) deleteRecursively()
            mkdirs()
        }
        val backupDir = resolveBackupDir(appContext)

        return try {
            File(stagingDir, "manifest.xml").writeText(manifestXml, Charsets.UTF_8)
            File(stagingDir, "index.html").writeText(indexHtml, Charsets.UTF_8)
            if (rivAssetBytes != null && rivAssetBytes.isNotEmpty()) {
                File(stagingDir, "pet.riv").writeBytes(rivAssetBytes)
            }

            val rawJson = withUserService(appContext) { service ->
                service.patchSlotJson(
                    slotId?.trim().orEmpty(),
                    stagingDir.absolutePath,
                    backupDir?.absolutePath.orEmpty()
                )
            }
            parseActionJson(rawJson)
        } catch (e: Throwable) {
            mapOf(
                "ok" to false,
                "errorCode" to "service_error",
                "message" to "Shizuku 写入失败：${e.message ?: "服务连接超时"}"
            )
        } finally {
            runCatching { stagingDir.deleteRecursively() }
        }
    }

    fun restoreSlot(context: Context, slotId: String): Map<String, Any?> {
        val appContext = context.applicationContext
        val trimmed = slotId.trim()
        if (!RearScreenZipBuilder.isValidSlotId(trimmed)) {
            return mapOf(
                "ok" to false,
                "errorCode" to "invalid_slot_id",
                "message" to "无效的壁纸槽位标识。"
            )
        }
        val state = checkShizukuState(appContext)
        if (state != STATE_READY) {
            return mapOf(
                "ok" to false,
                "errorCode" to state,
                "message" to "请先启动并授权 Shizuku 后再还原原壁纸。"
            )
        }
        val backupDir = resolveBackupDir(appContext)
            ?: return mapOf(
                "ok" to false,
                "errorCode" to "backup_missing",
                "message" to "未找到备份目录。"
            )

        return try {
            val rawJson = withUserService(appContext) { service ->
                service.restoreSlotJson(trimmed, backupDir.absolutePath)
            }
            parseActionJson(rawJson).also {
                if (it["ok"] == true || it["errorCode"] == "rollback_failed") RearDeployment.clear(context, trimmed)
            }
        } catch (e: Throwable) {
            mapOf(
                "ok" to false,
                "errorCode" to "service_error",
                "message" to "还原失败：${e.message ?: "服务连接超时"}"
            )
        }
    }

    private fun resolveBackupDir(context: Context): File? {
        val base = context.getExternalFilesDir(null) ?: return null
        return File(base, "rearscreen_backups").apply {
            if (!exists()) mkdirs()
        }
    }

    private fun <T> withUserService(
        context: Context,
        block: (IRearScreenFileService) -> T
    ): T {
        check(Looper.myLooper() != Looper.getMainLooper()) {
            "Shizuku 同步服务调用不能在主线程执行"
        }
        synchronized(serviceLock) {
            val args = buildUserServiceArgs(context)
            val serviceRef = AtomicReference<IRearScreenFileService?>()
            val latch = CountDownLatch(1)

            val conn = object : ServiceConnection {
                override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
                    if (binder != null && binder.pingBinder()) {
                        serviceRef.set(IRearScreenFileService.Stub.asInterface(binder))
                    }
                    latch.countDown()
                }

                override fun onServiceDisconnected(name: ComponentName?) {
                    serviceRef.set(null)
                }
            }

            try {
                Shizuku.bindUserService(args, conn)
                val connected = latch.await(SERVICE_CONNECT_TIMEOUT_SEC, TimeUnit.SECONDS)
                val service = serviceRef.get()
                if (!connected || service == null) {
                    throw IllegalStateException("连接 Shizuku 文件服务超时，请确认 Shizuku 正在运行")
                }
                return block(service)
            } finally {
                try {
                    Shizuku.unbindUserService(args, conn, true)
                } catch (_: Throwable) {
                    // 忽略解绑异常
                }
            }
        }
    }

    private fun buildUserServiceArgs(context: Context): Shizuku.UserServiceArgs {
        val isDebuggable =
            (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        return Shizuku.UserServiceArgs(
            ComponentName(context.packageName, RearScreenShizukuService::class.java.name)
        )
            .daemon(false)
            .processNameSuffix(SERVICE_PROCESS_SUFFIX)
            .debuggable(isDebuggable)
            .version(2)
    }

    private fun parseSlotsFromJson(rawJson: String): List<Map<String, Any?>> {
        val root = runCatching { JSONObject(rawJson) }.getOrNull() ?: return emptyList()
        if (!root.optBoolean("ok", false)) return emptyList()
        val array: JSONArray = root.optJSONArray("slots") ?: return emptyList()
        val result = ArrayList<Map<String, Any?>>(array.length())
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            val slotId = obj.optString("slotId", "")
            if (!RearScreenZipBuilder.isValidSlotId(slotId)) continue
            result.add(
                mapOf(
                    "slotId" to slotId,
                    "hasPocketPet" to obj.optBoolean("hasPocketPet", false),
                    "healthy" to obj.optBoolean("healthy", false),
                    "digest" to obj.optString("digest", ""),
                    "hasBackup" to obj.optBoolean("hasBackup", false),
                    "sizeBytes" to obj.optInt("sizeBytes", 0),
                    "lastModifiedMs" to obj.optLong("lastModifiedMs", 0L)
                )
            )
        }
        return result
    }

    private fun pickDefaultSlotId(slots: List<Map<String, Any?>>): String? {
        if (slots.isEmpty()) return null
        val pocketPetSlot = slots.firstOrNull { (it["hasPocketPet"] as? Boolean) == true }
        return (pocketPetSlot ?: slots.first())["slotId"] as? String
    }

    private fun parseActionJson(rawJson: String): Map<String, Any?> {
        val obj = runCatching { JSONObject(rawJson) }.getOrNull()
            ?: return mapOf(
                "ok" to false,
                "errorCode" to "invalid_response",
                "message" to "Shizuku 返回结果解析失败。"
            )
        return mapOf(
            "ok" to obj.optBoolean("ok", false),
            "slotId" to obj.optString("slotId", "").takeIf { it.isNotEmpty() },
            "repaired" to obj.optBoolean("repaired", false),
            "digest" to obj.optString("digest", ""),
            "patchedFromOriginal" to obj.optBoolean("patchedFromOriginal", false),
            "sizeBytes" to obj.optInt("sizeBytes", 0),
            "errorCode" to obj.optString("errorCode", "").takeIf { it.isNotEmpty() },
            "message" to obj.optString("message", "").takeIf { it.isNotEmpty() }
        )
    }
}
