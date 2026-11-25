package com.pocketpet.pocket_pet_mobile.band

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File

/**
 * 小米手环 9 / 9 Pro / 10 侧载资源与 AstroBox 指引导出器。
 * 复用 MediaStore.Downloads 免存储权限落盘模式，将文件统一输出到 Download/PocketPet/band/。
 */
object BandPackageExporter {

    const val MI_FITNESS_PACKAGE = "com.mi.health"
    const val RELATIVE_EXPORT_DIR = "Download/PocketPet/band"

    fun openMiFitnessApp(context: Context): Boolean {
        val launchIntent = context.packageManager.getLaunchIntentForPackage(MI_FITNESS_PACKAGE)
            ?: return false
        return try {
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(launchIntent)
            true
        } catch (_: Exception) {
            false
        }
    }

    fun exportSideloadBundle(
        context: Context,
        manifestJson: String,
        rpkBytes: ByteArray? = null
    ): Map<String, Any> {
        return try {
            val hasRpk = rpkBytes != null && rpkBytes.isNotEmpty()
            if (hasRpk) {
                writeSingleFile(
                    context = context,
                    fileName = "pocket-pet-band.rpk",
                    mimeType = "application/octet-stream",
                    bytes = rpkBytes!!
                )
            }
            writeSingleFile(
                context = context,
                fileName = "manifest.json",
                mimeType = "application/json",
                bytes = manifestJson.toByteArray(Charsets.UTF_8)
            )
            writeSingleFile(
                context = context,
                fileName = "BAND_INSTALL_STEPS.txt",
                mimeType = "text/plain",
                bytes = buildInstallStepsText(hasRpk).toByteArray(Charsets.UTF_8)
            )

            val outputPath = if (hasRpk) {
                "$RELATIVE_EXPORT_DIR/pocket-pet-band.rpk"
            } else {
                "$RELATIVE_EXPORT_DIR/BAND_INSTALL_STEPS.txt"
            }
            val message = if (hasRpk) {
                val sizeKb = String.format("%.1f", rpkBytes!!.size / 1024.0)
                "已导出同源签名快应用 pocket-pet-band.rpk（$sizeKb KB）及安装指引至 $RELATIVE_EXPORT_DIR/，可使用 AstroBox 或小米运动健康 Debug 通道侧载到小米手环 9 / 9 Pro / 10。"
            } else {
                "已导出小米手环 manifest.json 与 AstroBox 侧载指引至 $RELATIVE_EXPORT_DIR/；本地运行 pnpm band:sync-signing 并完成 Vela 签名打包后即可一键导出 .rpk。"
            }
            mapOf(
                "success" to true,
                "hasRpk" to hasRpk,
                "outputPath" to outputPath,
                "message" to message
            )
        } catch (_: Exception) {
            mapOf(
                "success" to false,
                "hasRpk" to false,
                "outputPath" to RELATIVE_EXPORT_DIR,
                "message" to "导出小米手环侧载包失败，请检查存储空间后重试。"
            )
        }
    }

    private fun buildInstallStepsText(hasRpk: Boolean): String = """
        Pocket Pet 小米手环 9 / 9 Pro / 10（Vela OS）侧载与同源签名指南
        ================================================================

        统一包名：com.pocketpet.pocket_pet_mobile
        当前导出状态：${if (hasRpk) "已包含 pocket-pet-band.rpk" else "仅包含 manifest.json 与指引（请先在开发机生成同源签名 .rpk）"}

        方式一 · AstroBox 侧载（推荐）
        1. 在开发机运行：pnpm band:sync-signing（将当前 Android keystore 同步导出至 apps/band/sign/）。
        2. 使用 Xiaomi Vela 工具链打包同源签名 pocket-pet-band.rpk（总体积控制 <= 500 KB）。
        3. 在手机或电脑端打开 AstroBox，连接已配对的小米手环 9 / 9 Pro / 10，选择 pocket-pet-band.rpk 完成安装。

        方式二 · 小米运动健康 Debug 通道（开发者调试）
        1. 打开「小米运动健康」-> 我的 -> 关于 -> 连续点击版本号开启 Debug 菜单。
        2. 进入「第三方应用」输入包名 com.pocketpet.pocket_pet_mobile 推送安装。
        3. 返回 Pocket Pet 主屏 App「设置 -> 小米手环」，点击「授权并连接手环」完成 Interconnect 握手。

        注意事项：
        - Android 手机端与手环端 .rpk 必须保持完全相同的包名与签名证书，否则 Interconnect 会拒绝通信。
        - 极高危任务（critical）禁止从手环直接批准，仅支持提醒并回主屏审阅 Diff。
    """.trimIndent()

    private fun writeSingleFile(
        context: Context,
        fileName: String,
        mimeType: String,
        bytes: ByteArray
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val relativePath = "${Environment.DIRECTORY_DOWNLOADS}/PocketPet/band/"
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
                ?: error("无法创建手环导出文件: $fileName")
            resolver.openOutputStream(uri)?.use { stream ->
                stream.write(bytes)
                stream.flush()
            }
        } else {
            val targetDir = File(
                context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS),
                "PocketPet/band"
            )
            if (!targetDir.exists()) targetDir.mkdirs()
            File(targetDir, fileName).writeBytes(bytes)
        }
    }
}
