package com.pocketpet.pocket_pet_mobile

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import com.pocketpet.pocket_pet_mobile.shizuku.RearScreenShizukuBridge
import java.io.File
import java.util.Locale

/**
 * 小米 17 Pro 妙享背屏免 Root 双通道部署导出器：
 * 1. Shizuku 直写通道：原位无损合并系统 AI 壁纸槽位（或自动修复旧版坏包），不改变文件属主并保持 0666 权限；
 * 2. 默认兜底通道：通过 MediaStore.Downloads 免存储权限导出 HyperOS 兼容标准包 rearscreen.zip（含完整 WidgetConfig、assets/ai/ai.png、etc/ 与标准 strings/）；
 * 3. 直达系统设置：支持一键跳转妙享背屏设置页或 AI 动态壁纸列表。
 */
object RearScreenPackageExporter {

    private const val SHIZUKU_PACKAGE = "moe.shizuku.privileged.api"
    private const val RELATIVE_EXPORT_DIR = "Download/PocketPet/rearscreen"
    const val TARGET_MAML_RELATIVE_PATH =
        "Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml"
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

    /** 一键跳转小米妙享背屏设置页或 AI 壁纸列表 */
    fun openRearScreenSettings(
        context: Context,
        preferAiWallpaperList: Boolean = false
    ): Boolean {
        val actions = if (preferAiWallpaperList) {
            listOf(ACTION_MIUI_AI_REAR_LIST, ACTION_MIUI_REAR_SETTING)
        } else {
            listOf(ACTION_MIUI_REAR_SETTING, ACTION_MIUI_AI_REAR_LIST)
        }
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
        rivAssetBytes: ByteArray? = null,
        slotId: String? = null
    ): Map<String, Any> {
        if (preferShizuku) {
            val res = RearScreenShizukuBridge.patchSlot(
                context = context,
                slotId = slotId,
                manifestXml = manifestXml,
                indexHtml = indexHtml,
                rivAssetBytes = rivAssetBytes
            )
            val ok = (res["ok"] as? Boolean) ?: false
            if (ok) {
                val usedSlotId = (res["slotId"] as? String).orEmpty()
                val repaired = (res["repaired"] as? Boolean) ?: false
                val sizeBytes = (res["sizeBytes"] as? Int) ?: 0
                val sizeKb = String.format(Locale.US, "%.1f", sizeBytes / 1024.0)
                val targetPath = "$TARGET_MAML_RELATIVE_PATH/$usedSlotId/rearscreen"
                val message = if (repaired) {
                    "已自动修复损坏槽位并写入背屏（$sizeKb KB），点击下方按钮前往妙享背屏选中应用即可。"
                } else {
                    "已写入背屏槽位（$sizeKb KB），点击下方按钮前往妙享背屏选中应用即可。"
                }
                return mapOf(
                    "success" to true,
                    "channel" to "shizuku_direct",
                    "outputPath" to targetPath,
                    "slotId" to usedSlotId,
                    "repaired" to repaired,
                    "message" to message
                )
            }
            val errorCode = (res["errorCode"] as? String) ?: "failed"
            val errorMessage = (res["message"] as? String)
                ?: "Shizuku 写入失败，请尝试手动导出安装包。"
            return mapOf(
                "success" to false,
                "channel" to "shizuku_$errorCode",
                "outputPath" to "",
                "errorCode" to errorCode,
                "message" to errorMessage
            )
        }

        val zipBytes = try {
            RearScreenZipBuilder.buildStandaloneZip(
                manifestXml = manifestXml,
                indexHtml = indexHtml,
                rivAssetBytes = rivAssetBytes
            )
        } catch (e: Exception) {
            return mapOf(
                "success" to false,
                "channel" to "pack_error",
                "outputPath" to RELATIVE_EXPORT_DIR,
                "errorCode" to "pack_failed",
                "message" to (e.message ?: "打包背屏安装包失败。")
            )
        }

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
                "errorCode" to "io_error",
                "message" to "导出到公共下载目录失败，请检查存储空间后重试。"
            )
        }

        val sizeKb = String.format(Locale.US, "%.1f", zipBytes.size / 1024.0)
        val zipOutputPath = "$RELATIVE_EXPORT_DIR/rearscreen.zip"
        return mapOf(
            "success" to true,
            "channel" to "download",
            "outputPath" to zipOutputPath,
            "message" to "已导出兼容安装包 rearscreen.zip（$sizeKb KB）至 $RELATIVE_EXPORT_DIR/；按指引覆盖重命名为 rearscreen 即可。"
        )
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
                1. 在手机「设置 -> 妙享背屏 -> AI 动态壁纸」生成 1 张系统 AI 壁纸。
                2. 将本目录下的 rearscreen.zip 复制并重命名为无后缀文件 rearscreen，直接覆盖至：
                   $TARGET_MAML_RELATIVE_PATH/<槽位ID>/rearscreen
                3. 前往妙享背屏选中该壁纸点「应用」即可生效（若原壁纸正在使用中提示应用失败，先切其他壁纸再切回即可）。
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
