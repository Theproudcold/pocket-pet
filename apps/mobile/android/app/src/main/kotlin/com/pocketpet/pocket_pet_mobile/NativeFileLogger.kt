package com.pocketpet.pocket_pet_mobile

import android.content.Context
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Android 原生端脱敏滚动 JSONL 日志存储器（纯 JVM 可测，不依赖 Android Context）。
 * 任意磁盘 I/O 异常均静默吸收，绝不反哺递归日志或崩溃宿主进程。
 */
class RotatingNativeLogStore(
    val logDir: File,
    val fileName: String = "native-android.jsonl",
    private val maxBytes: Long = 512L * 1024L,
    private val maxFiles: Int = 2,
    private val nowProvider: () -> Long = { System.currentTimeMillis() }
) {
    private val executor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "PocketPetNativeLogger").apply { isDaemon = true }
    }
    private val fileLock = Any()
    private val primaryFile: File get() = File(logDir, fileName)

    fun append(
        level: String,
        category: String,
        message: String,
        fields: Map<String, Any?>? = null,
        throwable: Throwable? = null
    ) {
        val ts = nowProvider()
        val safeCategory = sanitizeText(category.trim().ifEmpty { "native" }, 48)
        val safeMessage = sanitizeText(message, 1000)
        val safeFields = sanitizeFields(fields, throwable)

        val json = JSONObject().apply {
            put("ts", ts)
            put("level", normalizeLevel(level))
            put("source", "android_native")
            put("category", safeCategory)
            put("message", safeMessage)
            if (safeFields != null && safeFields.length() > 0) {
                put("fields", safeFields)
            }
        }
        val line = "${json}\n"

        runCatching {
            executor.execute {
                writeLineSync(line)
            }
        }
    }

    /** 同步写入并轮转（由单线程执行器串行调用） */
    private fun writeLineSync(line: String) {
        synchronized(fileLock) {
            runCatching {
                if (!logDir.exists()) {
                    logDir.mkdirs()
                }
                rotateIfNeededLocked()
                FileOutputStream(primaryFile, true).use { fos ->
                    fos.write(line.toByteArray(Charsets.UTF_8))
                    fos.flush()
                }
            }
        }
    }

    private fun rotateIfNeededLocked() {
        val file = primaryFile
        if (!file.exists() || file.length() < maxBytes) return
        for (i in maxFiles downTo 1) {
            val src = if (i == 1) file else archiveFile(i - 1)
            val dst = archiveFile(i)
            if (src.exists()) {
                if (dst.exists()) {
                    dst.delete()
                }
                src.renameTo(dst)
            }
        }
    }

    private fun archiveFile(index: Int): File {
        val dot = fileName.lastIndexOf('.')
        val archiveName = if (dot > 0) {
            "${fileName.substring(0, dot)}.$index${fileName.substring(dot)}"
        } else {
            "$fileName.$index"
        }
        return File(logDir, archiveName)
    }

    /** 等待当前队列中的待写日志全部落盘（供查询与单测验证） */
    fun flush(timeoutMs: Long = 2000L) {
        runCatching {
            val future = executor.submit {}
            future.get(timeoutMs, TimeUnit.MILLISECONDS)
        }
    }

    /** 逆序读取最新脱敏日志列表（跨当前文件与轮转归档，返回 Flutter MethodChannel 可直接序列化 Map） */
    fun readRecentEntries(limit: Int = 200): List<Map<String, Any>> {
        flush()
        val safeLimit = limit.coerceIn(1, 1000)
        val files = mutableListOf(primaryFile)
        for (i in 1..maxFiles) {
            files.add(archiveFile(i))
        }

        val out = mutableListOf<Map<String, Any>>()
        synchronized(fileLock) {
            for (file in files) {
                if (out.size >= safeLimit) break
                if (!file.exists()) continue
                val lines = runCatching { file.readLines(Charsets.UTF_8) }.getOrNull() ?: continue
                for (idx in lines.indices.reversed()) {
                    val raw = lines[idx].trim()
                    if (raw.isEmpty()) continue
                    val parsed = parseLineToMap(raw) ?: continue
                    out.add(parsed)
                    if (out.size >= safeLimit) break
                }
            }
        }
        return out
    }

    fun clear() {
        flush()
        synchronized(fileLock) {
            runCatching {
                if (primaryFile.exists()) primaryFile.delete()
                for (i in 1..maxFiles) {
                    val arch = archiveFile(i)
                    if (arch.exists()) arch.delete()
                }
            }
        }
    }

    private fun parseLineToMap(raw: String): Map<String, Any>? {
        return runCatching {
            val obj = JSONObject(raw)
            val ts = obj.optLong("ts", 0L)
            val level = obj.optString("level", "info")
            val source = obj.optString("source", "android_native")
            val category = obj.optString("category", "native")
            val message = obj.optString("message", "")
            if (ts <= 0L || message.isEmpty()) return null
            val map = hashMapOf<String, Any>(
                "ts" to ts,
                "level" to level,
                "source" to source,
                "category" to category,
                "message" to message
            )
            val fieldsObj = obj.optJSONObject("fields")
            if (fieldsObj != null) {
                map["fields"] = jsonObjectToMap(fieldsObj)
            }
            map
        }.getOrNull()
    }

    private fun jsonObjectToMap(obj: JSONObject): Map<String, Any> {
        val result = hashMapOf<String, Any>()
        val keys = obj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            val v = obj.opt(k) ?: continue
            result[k] = when (v) {
                is JSONObject -> jsonObjectToMap(v)
                is JSONArray -> jsonArrayToList(v)
                JSONObject.NULL -> continue
                else -> v
            }
        }
        return result
    }

    private fun jsonArrayToList(arr: JSONArray): List<Any> {
        val list = mutableListOf<Any>()
        for (i in 0 until arr.length()) {
            val item = arr.opt(i) ?: continue
            when (item) {
                is JSONObject -> list.add(jsonObjectToMap(item))
                is JSONArray -> list.add(jsonArrayToList(item))
                JSONObject.NULL -> continue
                else -> list.add(item)
            }
        }
        return list
    }

    companion object {
        private val BEARER_RE = Regex("\\bBearer\\s+[A-Za-z0-9._~+/=-]+", RegexOption.IGNORE_CASE)
        private val PP_TOKEN_RE = Regex("\\bpp_[A-Za-z0-9_-]{6,}\\b")
        private val SK_KEY_RE = Regex("\\bsk-[A-Za-z0-9_-]{8,}\\b")
        private val AIZA_KEY_RE = Regex("\\bAIza[0-9A-Za-z_-]{20,}\\b")
        private val GHP_KEY_RE = Regex("\\bghp_[A-Za-z0-9_-]{20,}\\b")
        private val GSK_KEY_RE = Regex("\\bgsk_[A-Za-z0-9_-]{20,}\\b")
        private val SLACK_KEY_RE = Regex("\\bxox[baprs]-[A-Za-z0-9-]+\\b")
        private val QUERY_SECRET_RE = Regex(
            "([?&](?:token|api_key|apikey|key|secret|password|auth)=)[^&\\s]+",
            RegexOption.IGNORE_CASE
        )
        private val JSON_SECRET_RE = Regex(
            """("(?:bearerToken|apiKey|cloudApiKey|token|password|secret|authorization|x-api-key)"\s*:\s*")([^"]*)(")""",
            RegexOption.IGNORE_CASE
        )
        private val MAC_USER_RE = Regex("""/Users/[^/\s"'`]+""")
        private val LINUX_USER_RE = Regex("""/home/[^/\s"'`]+""")
        private val WIN_USER_RE = Regex("""([A-Za-z]:\\Users\\)[^\\\s"'`]+""")
        private val SENSITIVE_KEY_RE = Regex(
            "(token|secret|apikey|api_key|authorization|password|passwd|credential|cookie|privatekey|private_key)",
            RegexOption.IGNORE_CASE
        )

        fun normalizeLevel(raw: String): String = when (raw.trim().lowercase()) {
            "debug" -> "debug"
            "warn", "warning" -> "warn"
            "error" -> "error"
            else -> "info"
        }

        fun sanitizeText(input: String, maxLength: Int = 1000): String {
            var out = input
                .replace(BEARER_RE, "Bearer ***REDACTED***")
                .replace(PP_TOKEN_RE, "pp_***REDACTED***")
                .replace(SK_KEY_RE, "sk-***REDACTED***")
                .replace(AIZA_KEY_RE, "***REDACTED***")
                .replace(GHP_KEY_RE, "***REDACTED***")
                .replace(GSK_KEY_RE, "***REDACTED***")
                .replace(SLACK_KEY_RE, "***REDACTED***")
                .replace(QUERY_SECRET_RE) { "${it.groupValues[1]}***REDACTED***" }
                .replace(JSON_SECRET_RE) { "${it.groupValues[1]}***REDACTED***${it.groupValues[3]}" }
                .replace(MAC_USER_RE, "/Users/<USER>")
                .replace(LINUX_USER_RE, "/home/<USER>")
                .replace(WIN_USER_RE) { "${it.groupValues[1]}<USER>" }
            if (maxLength > 0 && out.length > maxLength) {
                out = "${out.substring(0, maxLength)}…(truncated)"
            }
            return out
        }

        fun sanitizeFields(
            fields: Map<String, Any?>?,
            throwable: Throwable? = null
        ): JSONObject? {
            if (fields.isNullOrEmpty() && throwable == null) return null
            val obj = JSONObject()
            if (fields != null) {
                for ((k, v) in fields) {
                    if (v == null) continue
                    if (SENSITIVE_KEY_RE.containsMatchIn(k)) {
                        obj.put(k, "***REDACTED***")
                    } else if (v is Number || v is Boolean) {
                        obj.put(k, v)
                    } else {
                        val limit = if (k.equals("stack", ignoreCase = true)) 4000 else 1000
                        obj.put(k, sanitizeText(v.toString(), limit))
                    }
                }
            }
            if (throwable != null) {
                obj.put("errorType", sanitizeText(throwable.javaClass.simpleName, 80))
                obj.put("error", sanitizeText(throwable.message ?: throwable.toString(), 1000))
            }
            return if (obj.length() > 0) obj else null
        }
    }
}

/**
 * Android 原生侧进程级脱敏滚动日志入口（零 Flutter Engine 唤醒可用）。
 * 在 ContentProvider.onCreate 与 MainActivity.configureFlutterEngine 时初始化至 `<filesDir>/logs/`。
 */
object NativeFileLogger {
    private const val TAG = "PocketPetNative"

    @Volatile
    private var store: RotatingNativeLogStore? = null

    fun logDirectory(context: Context): File = File(context.applicationContext.filesDir, "logs")

    @Synchronized
    fun init(context: Context): RotatingNativeLogStore {
        val existing = store
        if (existing != null) return existing
        val dir = logDirectory(context)
        runCatching { if (!dir.exists()) dir.mkdirs() }
        val created = RotatingNativeLogStore(dir)
        store = created
        return created
    }

    fun info(category: String, message: String, fields: Map<String, Any?>? = null) {
        val safeMsg = RotatingNativeLogStore.sanitizeText(message)
        runCatching { Log.i(TAG, "[$category] $safeMsg") }
        store?.append("info", category, safeMsg, fields)
    }

    fun warn(
        category: String,
        message: String,
        fields: Map<String, Any?>? = null,
        throwable: Throwable? = null
    ) {
        val safeMsg = RotatingNativeLogStore.sanitizeText(message)
        runCatching {
            if (throwable != null) Log.w(TAG, "[$category] $safeMsg", throwable)
            else Log.w(TAG, "[$category] $safeMsg")
        }
        store?.append("warn", category, safeMsg, fields, throwable)
    }

    fun error(
        category: String,
        message: String,
        fields: Map<String, Any?>? = null,
        throwable: Throwable? = null
    ) {
        val safeMsg = RotatingNativeLogStore.sanitizeText(message)
        runCatching {
            if (throwable != null) Log.e(TAG, "[$category] $safeMsg", throwable)
            else Log.e(TAG, "[$category] $safeMsg")
        }
        store?.append("error", category, safeMsg, fields, throwable)
    }

    fun readRecentEntries(limit: Int = 200): List<Map<String, Any>> {
        return store?.readRecentEntries(limit) ?: emptyList()
    }

    fun clear() {
        store?.clear()
    }
}
