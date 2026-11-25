package com.pocketpet.pocket_pet_mobile

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/**
 * 小米 17 Pro 妙享背屏免 Root 双通道部署导出器（已按 HyperOS 4 真机规范升级）：
 * 1. 默认兜底通道：通过 MediaStore.Downloads 免存储权限导出真机标准无后缀 ZIP（rearscreen，内含 manifest.xml、web/index.html、etc/、strings/ 与 var_config.xml）；
 * 2. Shizuku 自动通道：检测 Shizuku 安装状态并给出免 Root 无线调试直写反馈；
 * 3. 直达系统设置：支持通过 HyperOS 公开 Intent 一键打开妙享背屏设置页。
 */
object RearScreenPackageExporter {

    private const val SHIZUKU_PACKAGE = "moe.shizuku.privileged.api"
    private const val RELATIVE_EXPORT_DIR = "Download/PocketPet/rearscreen"
    private const val ACTION_MIUI_REAR_SETTING = "miui.intent.action.rearscreen_setting"
    private const val ACTION_MIUI_AI_REAR_LIST = "miui.intent.action.AI_REAR_WALLPAPER_LIST"

    fun isPackageInstalled(context: Context, packageName: String): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.getPackageInfo(
                    packageName,
                    PackageManager.PackageInfoFlags.of(0)
                )
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(packageName, 0)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    fun isShizukuInstalled(context: Context): Boolean =
        isPackageInstalled(context, SHIZUKU_PACKAGE)

    /** 一键跳转小米妙享背屏设置页（优先主入口，回退 AI 壁纸列表） */
    fun openRearScreenSettings(context: Context): Boolean {
        val actions = listOf(ACTION_MIUI_REAR_SETTING, ACTION_MIUI_AI_REAR_LIST)
        for (action in actions) {
            try {
                val intent = Intent(action).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(intent)
                return true
            } catch (_: Exception) {
                // 尝试下一个系统入口
            }
        }
        return false
    }

    fun export(
        context: Context,
        preferShizuku: Boolean,
        manifestXml: String,
        indexHtml: String,
        calibrationJson: String,
        rivAssetBytes: ByteArray? = null
    ): Map<String, Any> {
        val zipBytes = buildRearScreenZipBytes(manifestXml, indexHtml, rivAssetBytes)
        val exportOk = writeBundleToDownloads(
            context = context,
            rearscreenZipBytes = zipBytes,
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

        val sizeKb = String.format("%.1f", zipBytes.size / 1024.0)
        val zipOutputPath = "$RELATIVE_EXPORT_DIR/rearscreen.zip"
        if (preferShizuku) {
            val installed = isShizukuInstalled(context)
            return if (installed) {
                mapOf(
                    "success" to true,
                    "channel" to "shizuku_staged",
                    "outputPath" to zipOutputPath,
                    "message" to "已检测到 Shizuku，背屏包 rearscreen.zip（$sizeKb KB）已导出；覆盖重命名为 .ai_wallpaper/maml/<id>/rearscreen 后点下方按钮直达妙享背屏应用。"
                )
            } else {
                mapOf(
                    "success" to true,
                    "channel" to "download_fallback",
                    "outputPath" to zipOutputPath,
                    "message" to "未检测到 Shizuku，已导出标准背屏包 rearscreen.zip（$sizeKb KB）至 $RELATIVE_EXPORT_DIR/；按同目录 DEPLOY_STEPS.txt 覆盖 AI 壁纸槽位即可上屏。"
                )
            }
        }

        return mapOf(
            "success" to true,
            "channel" to "download",
            "outputPath" to zipOutputPath,
            "message" to "标准背屏包 rearscreen.zip（$sizeKb KB，内含 manifest.xml 与 web/index.html）及上屏指引已导出至 $RELATIVE_EXPORT_DIR/。"
        )
    }

    /** 按真机实测通过的 ZIP 规范构建无后缀 rearscreen 压缩包（含可选 web/pet.riv，web/ 文件数始终 <= 2） */
    private fun buildRearScreenZipBytes(
        manifestXml: String,
        indexHtml: String,
        rivAssetBytes: ByteArray? = null
    ): ByteArray {
        val out = ByteArrayOutputStream()
        ZipOutputStream(out).use { zos ->
            // 保留 etc/ 目录项，满足 HyperOS ThemeZipUtils extractFolderFromZip 校验
            zos.putNextEntry(ZipEntry("etc/"))
            zos.closeEntry()

            putTextEntry(zos, "manifest.xml", manifestXml)
            putTextEntry(zos, "web/index.html", indexHtml)
            if (rivAssetBytes != null && rivAssetBytes.isNotEmpty()) {
                val entry = ZipEntry("web/pet.riv")
                zos.putNextEntry(entry)
                zos.write(rivAssetBytes)
                zos.closeEntry()
            }
            putTextEntry(
                zos,
                "strings/strings.xml",
                """<?xml version="1.0" encoding="utf-8"?><resources><string name="app_name">Pocket Pet</string></resources>"""
            )
            putTextEntry(
                zos,
                "strings/strings_zh_CN.xml",
                """<?xml version="1.0" encoding="utf-8"?><resources><string name="app_name">Pocket Pet</string></resources>"""
            )
            putTextEntry(
                zos,
                "var_config.xml",
                """<?xml version="1.0" encoding="utf-8"?><Config></Config>"""
            )
        }
        return out.toByteArray()
    }

    private fun putTextEntry(zos: ZipOutputStream, name: String, text: String) {
        val entry = ZipEntry(name)
        zos.putNextEntry(entry)
        zos.write(text.toByteArray(Charsets.UTF_8))
        zos.closeEntry()
    }

    private fun writeBundleToDownloads(
        context: Context,
        rearscreenZipBytes: ByteArray,
        calibrationJson: String
    ): Boolean {
        return try {
            writeSingleBinaryFile(
                context,
                "rearscreen.zip",
                "application/zip",
                rearscreenZipBytes
            )
            writeSingleBinaryFile(
                context,
                "calibration.json",
                "application/json",
                calibrationJson.toByteArray(Charsets.UTF_8)
            )
            val stepsText = """
                Pocket Pet 小米 17 Pro 妙享背屏免 Root 上屏步骤：
                1. 在手机「设置 -> 妙享背屏 -> AI 动态壁纸」生成任意一张系统 AI 壁纸。
                2. 将本目录下的 rearscreen.zip 复制并重命名为无后缀文件 rearscreen，覆盖至：
                   Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml/<槽位ID>/rearscreen
                3. 返回 Pocket Pet 点击「直达小米妙享背屏设置页」，重新选中该壁纸即可生效。
            """.trimIndent()
            writeSingleBinaryFile(
                context,
                "DEPLOY_STEPS.txt",
                "text/plain",
                stepsText.toByteArray(Charsets.UTF_8)
            )
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun writeSingleBinaryFile(
        context: Context,
        fileName: String,
        mimeType: String,
        bytes: ByteArray
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val relativePath = "${Environment.DIRECTORY_DOWNLOADS}/PocketPet/rearscreen/"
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
                stream.write(bytes)
                stream.flush()
            }
        } else {
            val targetDir = File(
                context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS),
                "PocketPet/rearscreen"
            )
            if (!targetDir.exists()) targetDir.mkdirs()
            File(targetDir, fileName).writeBytes(bytes)
        }
    }
}
