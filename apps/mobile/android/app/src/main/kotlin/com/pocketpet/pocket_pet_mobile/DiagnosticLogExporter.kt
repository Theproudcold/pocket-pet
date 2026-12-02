package com.pocketpet.pocket_pet_mobile

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File

/**
 * Android 排查诊断包免存储权限导出器：
 * 统一写入公共下载目录 `Download/PocketPet/logs/<fileName>`。
 */
object DiagnosticLogExporter {

    private const val RELATIVE_EXPORT_DIR = "Download/PocketPet/logs"

    fun exportBundle(
        context: Context,
        rawFileName: String,
        content: String
    ): Map<String, Any> {
        val safeName = sanitizeFileName(rawFileName)
        val bytes = content.toByteArray(Charsets.UTF_8)
        return try {
            val outPath = writeToDownloads(context, safeName, bytes)
            NativeFileLogger.info(
                "diagnostics",
                "已导出全链路脱敏排查包",
                mapOf("fileName" to safeName, "bytes" to bytes.size)
            )
            mapOf(
                "ok" to true,
                "channel" to "android_downloads",
                "filePath" to outPath,
                "canRevealInExplorer" to false,
                "message" to "已导出脱敏排查包至 $outPath（${String.format("%.1f", bytes.size / 1024.0)} KB）"
            )
        } catch (e: Exception) {
            NativeFileLogger.error("diagnostics", "导出脱敏排查包失败", throwable = e)
            mapOf(
                "ok" to false,
                "channel" to "android_downloads_error",
                "message" to "导出排查包失败：${e.message ?: "请检查存储空间后重试"}"
            )
        }
    }

    private fun sanitizeFileName(raw: String): String {
        val trimmed = raw.trim().substringAfterLast('/').substringAfterLast('\\')
        val clean = trimmed.replace(Regex("[^A-Za-z0-9._-]"), "_")
        if (clean.isEmpty()) return "pocket-pet-diagnostics.json"
        return if (clean.endsWith(".json", ignoreCase = true)) clean else "$clean.json"
    }

    private fun writeToDownloads(
        context: Context,
        fileName: String,
        bytes: ByteArray
    ): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val relativePath = "${Environment.DIRECTORY_DOWNLOADS}/PocketPet/logs/"
            resolver.delete(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                "${MediaStore.MediaColumns.DISPLAY_NAME}=? AND ${MediaStore.MediaColumns.RELATIVE_PATH}=?",
                arrayOf(fileName, relativePath)
            )
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, "application/json")
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: error("无法创建下载文件: $fileName")
            resolver.openOutputStream(uri)?.use { stream ->
                stream.write(bytes)
                stream.flush()
            }
            return "$RELATIVE_EXPORT_DIR/$fileName"
        }

        val targetDir = File(
            context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS),
            "PocketPet/logs"
        )
        if (!targetDir.exists()) targetDir.mkdirs()
        val file = File(targetDir, fileName)
        file.writeBytes(bytes)
        return file.absolutePath
    }
}
