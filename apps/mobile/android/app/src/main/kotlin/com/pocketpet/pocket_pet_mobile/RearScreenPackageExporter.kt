package com.pocketpet.pocket_pet_mobile

import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File

/**
 * 小米 17 Pro 妙享背屏免 Root 双通道部署导出器：
 * 1. 默认兜底通道：通过 MediaStore.Downloads 免存储权限导出至 Download/PocketPet/rearscreen/；
 * 2. Shizuku 自动通道：检测 Shizuku 安装状态并给出免 Root 无线调试直写状态反馈。
 */
object RearScreenPackageExporter {

    private const val SHIZUKU_PACKAGE = "moe.shizuku.privileged.api"
    private const val RELATIVE_EXPORT_DIR = "Download/PocketPet/rearscreen"

    fun isShizukuInstalled(context: Context): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.getPackageInfo(
                    SHIZUKU_PACKAGE,
                    PackageManager.PackageInfoFlags.of(0)
                )
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(SHIZUKU_PACKAGE, 0)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    fun export(
        context: Context,
        preferShizuku: Boolean,
        manifestXml: String,
        indexHtml: String,
        calibrationJson: String
    ): Map<String, Any> {
        val exportOk = writeBundleToDownloads(
            context = context,
            manifestXml = manifestXml,
            indexHtml = indexHtml,
            calibrationJson = calibrationJson
        )
        if (!exportOk) {
            return mapOf(
                "success" to false,
                "channel" to "download",
                "outputPath" to RELATIVE_EXPORT_DIR,
                "message" to "导出到公共下载目录失败，请检查存储空间后重试。"
            )
        }

        if (preferShizuku) {
            val installed = isShizukuInstalled(context)
            return if (installed) {
                mapOf(
                    "success" to true,
                    "channel" to "shizuku_staged",
                    "outputPath" to RELATIVE_EXPORT_DIR,
                    "message" to "已检测到 Shizuku，背屏包已生成至 $RELATIVE_EXPORT_DIR；请在真机授信 Shizuku 无线调试后覆盖至 AI 壁纸 maml/<id>/rearscreen 目录。"
                )
            } else {
                mapOf(
                    "success" to true,
                    "channel" to "download_fallback",
                    "outputPath" to RELATIVE_EXPORT_DIR,
                    "message" to "未检测到 Shizuku，已自动回退导出至 $RELATIVE_EXPORT_DIR（含 manifest.xml 与单文件 index.html）。"
                )
            }
        }

        return mapOf(
            "success" to true,
            "channel" to "download",
            "outputPath" to RELATIVE_EXPORT_DIR,
            "message" to "背屏 MAML 包已导出至 $RELATIVE_EXPORT_DIR（含 manifest.xml、index.html 与校准参数），可按引导覆盖至系统 AI 壁纸目录。"
        )
    }

    private fun writeBundleToDownloads(
        context: Context,
        manifestXml: String,
        indexHtml: String,
        calibrationJson: String
    ): Boolean {
        return try {
            writeSingleFile(context, "manifest.xml", "application/xml", manifestXml)
            writeSingleFile(context, "index.html", "text/html", indexHtml)
            writeSingleFile(context, "calibration.json", "application/json", calibrationJson)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun writeSingleFile(
        context: Context,
        fileName: String,
        mimeType: String,
        content: String
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val relativePath = "${Environment.DIRECTORY_DOWNLOADS}/PocketPet/rearscreen/"
            // 清理同名旧文件，避免系统自动追加 (1) 后缀
            resolver.delete(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                "${MediaStore.MediaColumns.DISPLAY_NAME}=? AND ${MediaStore.MediaColumns.RELATIVE_PATH}=?",
                arrayOf(fileName, relativePath)
            )
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: error("无法创建下载文件: $fileName")
            resolver.openOutputStream(uri)?.use { stream ->
                stream.write(content.toByteArray(Charsets.UTF_8))
                stream.flush()
            }
        } else {
            val targetDir = File(
                context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS),
                "PocketPet/rearscreen"
            )
            if (!targetDir.exists()) targetDir.mkdirs()
            File(targetDir, fileName).writeText(content, Charsets.UTF_8)
        }
    }
}
