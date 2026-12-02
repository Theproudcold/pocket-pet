package com.pocketpet.pocket_pet_mobile.shizuku

import android.content.Context
import android.system.Os
import com.pocketpet.pocket_pet_mobile.RearScreenZipBuilder
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import kotlin.system.exitProcess

/**
 * 运行在 Shizuku 特权进程（shell UID 2000 / root UID 0）内的背屏槽位文件服务：
 * - 扫描小米主题管理器 .ai_wallpaper/maml/<slotId>/rearscreen；
 * - 备份原始槽位到 Pocket Pet 外部专属目录（绝不在系统槽位目录残留临时文件）；
 * - 原位覆写并保持 0666 权限，避免修改文件属主与 SELinux 上下文。
 */
class RearScreenShizukuService : IRearScreenFileService.Stub {

    @Suppress("unused")
    constructor() : super()

    @Suppress("unused", "UNUSED_PARAMETER")
    constructor(context: Context) : super()

    override fun destroy() {
        exitProcess(0)
    }

    override fun inspectSlotsJson(backupDirPath: String?): String {
        val mamlDir = resolveMamlBaseDir()
        val slotsArray = JSONArray()
        if (mamlDir != null) {
            val backupDir = backupDirPath?.takeIf { it.isNotEmpty() }?.let { File(it) }
            val slotDirs = listValidSlotTargets(mamlDir)
            for ((slotId, rearFile) in slotDirs) {
                val bytes = runCatching { rearFile.readBytes() }.getOrNull()
                val hasPocketPet = bytes != null && RearScreenZipBuilder.hasPocketPetPayload(bytes)
                val healthy = bytes != null && RearScreenZipBuilder.isHealthyBaseZip(bytes)
                val hasBackup = backupDir != null &&
                    File(backupDir, "$slotId.orig.zip").let { it.isFile && it.length() > 0L }
                val item = JSONObject()
                    .put("slotId", slotId)
                    .put("hasPocketPet", hasPocketPet)
                    .put("healthy", healthy)
                    .put("hasBackup", hasBackup)
                    .put("sizeBytes", bytes?.size ?: 0)
                    .put("lastModifiedMs", rearFile.lastModified())
                slotsArray.put(item)
            }
        }
        return JSONObject()
            .put("ok", true)
            .put("slots", slotsArray)
            .toString()
    }

    override fun patchSlotJson(
        slotId: String?,
        stagingDirPath: String?,
        backupDirPath: String?
    ): String {
        val requestedId = slotId?.trim().orEmpty()
        if (requestedId.isNotEmpty() && !RearScreenZipBuilder.isValidSlotId(requestedId)) {
            return errorJson("invalid_slot_id", "无效的壁纸槽位标识。")
        }

        val mamlDir = resolveMamlBaseDir()
            ?: return errorJson(
                "no_slots",
                "未找到系统 AI 壁纸目录，请先在「设置 -> 妙享背屏 -> AI 动态壁纸」生成 1 张 AI 壁纸。"
            )

        val candidates = listValidSlotTargets(mamlDir)
        if (candidates.isEmpty()) {
            return errorJson(
                "no_slots",
                "尚未生成 AI 壁纸槽位，请先在「妙享背屏 -> AI 动态壁纸」任意生成 1 张壁纸。"
            )
        }

        val chosenPair = if (requestedId.isNotEmpty()) {
            candidates.firstOrNull { it.first == requestedId }
                ?: return errorJson("slot_not_found", "未找到指定背屏槽位（$requestedId），请刷新后再试。")
        } else {
            // 优先选择已部署过 Pocket Pet 的最新槽位，否则取最新修改的槽位
            candidates.firstOrNull { (_, file) ->
                val bytes = runCatching { file.readBytes() }.getOrNull()
                bytes != null && RearScreenZipBuilder.hasPocketPetPayload(bytes)
            } ?: candidates.first()
        }

        val chosenSlotId = chosenPair.first
        val targetFile = chosenPair.second

        val stagingDir = stagingDirPath?.takeIf { it.isNotEmpty() }?.let { File(it) }
            ?: return errorJson("staging_missing", "背屏打包暂存目录无效。")
        val manifestFile = File(stagingDir, "manifest.xml")
        val indexFile = File(stagingDir, "index.html")
        if (!manifestFile.isFile || !indexFile.isFile) {
            return errorJson("staging_missing", "背屏打包暂存文件缺失，请重试。")
        }

        val manifestXml = manifestFile.readText(Charsets.UTF_8)
        val indexHtml = indexFile.readText(Charsets.UTF_8)
        val rivFile = File(stagingDir, "pet.riv")
        val rivBytes = if (rivFile.isFile && rivFile.length() > 0L) rivFile.readBytes() else null

        val backupDir = backupDirPath?.takeIf { it.isNotEmpty() }?.let { dirPath ->
            File(dirPath).also { if (!it.exists()) it.mkdirs() }
        }
        val backupFile = backupDir?.let { File(it, "$chosenSlotId.orig.zip") }

        val currentBytes = runCatching { targetFile.readBytes() }.getOrNull()
        if (backupFile != null &&
            !backupFile.exists() &&
            currentBytes != null &&
            RearScreenZipBuilder.isHealthyBaseZip(currentBytes) &&
            !RearScreenZipBuilder.hasPocketPetPayload(currentBytes)
        ) {
            runCatching {
                backupFile.writeBytes(currentBytes)
            }
        }

        val healthyBackupBytes = backupFile
            ?.takeIf { it.isFile && it.length() > 0L }
            ?.let { runCatching { it.readBytes() }.getOrNull() }
            ?.takeIf { RearScreenZipBuilder.isHealthyBaseZip(it) }

        val healthyCurrentBytes = currentBytes
            ?.takeIf { RearScreenZipBuilder.isHealthyBaseZip(it) }

        val baseBytes = healthyBackupBytes ?: healthyCurrentBytes
        val patchResult = try {
            RearScreenZipBuilder.patchOrRepairZip(
                existingZipBytes = baseBytes,
                manifestXml = manifestXml,
                indexHtml = indexHtml,
                rivAssetBytes = rivBytes
            )
        } catch (e: Exception) {
            return errorJson("pack_failed", e.message ?: "背屏包校验失败。")
        }

        val verify = RearScreenZipBuilder.verifyPackagedZip(patchResult.zipBytes)
        if (!verify.ok) {
            return errorJson("verify_failed", "背屏包校验未通过：${verify.reason}")
        }

        return try {
            writeInPlaceWithSyncAndChmod(targetFile, patchResult.zipBytes)
            JSONObject()
                .put("ok", true)
                .put("slotId", chosenSlotId)
                .put("repaired", patchResult.repaired)
                .put("patchedFromOriginal", patchResult.patchedFromOriginal)
                .put("sizeBytes", patchResult.zipBytes.size)
                .toString()
        } catch (e: Exception) {
            errorJson("write_failed", "写入背屏槽位失败：${e.message ?: "权限受限"}")
        }
    }

    override fun restoreSlotJson(slotId: String?, backupDirPath: String?): String {
        val targetId = slotId?.trim().orEmpty()
        if (!RearScreenZipBuilder.isValidSlotId(targetId)) {
            return errorJson("invalid_slot_id", "无效的壁纸槽位标识。")
        }
        val backupDir = backupDirPath?.takeIf { it.isNotEmpty() }?.let { File(it) }
            ?: return errorJson("backup_missing", "未找到备份目录。")
        val backupFile = File(backupDir, "$targetId.orig.zip")
        if (!backupFile.isFile || backupFile.length() <= 0L) {
            return errorJson("backup_missing", "该槽位暂无原始系统备份，无法还原。")
        }
        val backupBytes = runCatching { backupFile.readBytes() }.getOrNull()
            ?: return errorJson("backup_read_failed", "读取原始备份失败。")
        if (!RearScreenZipBuilder.isHealthyBaseZip(backupBytes)) {
            return errorJson("backup_corrupted", "备份文件已损坏，请直接在系统妙享背屏重新生成壁纸。")
        }

        val mamlDir = resolveMamlBaseDir()
            ?: return errorJson("no_slots", "未找到系统 AI 壁纸目录。")
        val slotDir = File(mamlDir, targetId)
        val targetFile = File(slotDir, "rearscreen")
        if (!slotDir.isDirectory) {
            return errorJson("slot_not_found", "系统槽位目录已不存在（$targetId）。")
        }

        return try {
            writeInPlaceWithSyncAndChmod(targetFile, backupBytes)
            JSONObject()
                .put("ok", true)
                .put("slotId", targetId)
                .put("sizeBytes", backupBytes.size)
                .toString()
        } catch (e: Exception) {
            errorJson("write_failed", "还原原壁纸失败：${e.message ?: "权限受限"}")
        }
    }

    private fun resolveMamlBaseDir(): File? {
        for (path in MAML_BASE_PATHS) {
            val dir = File(path)
            if (dir.exists() && dir.isDirectory) {
                return dir
            }
        }
        return null
    }

    private fun listValidSlotTargets(mamlDir: File): List<Pair<String, File>> {
        val children = mamlDir.listFiles() ?: return emptyList()
        return children
            .asSequence()
            .filter { it.isDirectory && RearScreenZipBuilder.isValidSlotId(it.name) }
            .mapNotNull { subDir ->
                val rearFile = File(subDir, "rearscreen")
                if (rearFile.exists() && rearFile.isFile) {
                    Triple(subDir.name, rearFile, rearFile.lastModified())
                } else {
                    null
                }
            }
            .sortedByDescending { it.third }
            .map { it.first to it.second }
            .toList()
    }

    private fun writeInPlaceWithSyncAndChmod(targetFile: File, bytes: ByteArray) {
        try {
            writeFileBytesAndSync(targetFile, bytes)
        } catch (firstErr: IOException) {
            // 若原文件为只读权限，尝试先放开权限后原位重试，保持原有属主与 inode
            runCatching { Os.chmod(targetFile.absolutePath, MODE_0666) }
            try {
                writeFileBytesAndSync(targetFile, bytes)
            } catch (_: IOException) {
                throw firstErr
            }
        }
        runCatching { Os.chmod(targetFile.absolutePath, MODE_0666) }
        if (targetFile.length() != bytes.size.toLong()) {
            throw IOException("写入长度校验不一致（期望 ${bytes.size} B，实际 ${targetFile.length()} B）")
        }
    }

    private fun writeFileBytesAndSync(targetFile: File, bytes: ByteArray) {
        FileOutputStream(targetFile, false).use { fos ->
            fos.write(bytes)
            fos.flush()
            fos.fd.sync()
        }
    }

    private fun errorJson(code: String, message: String): String =
        JSONObject()
            .put("ok", false)
            .put("errorCode", code)
            .put("message", message)
            .toString()

    companion object {
        private const val MODE_0666 = 438 // octal 0666
        private val MAML_BASE_PATHS = listOf(
            "/storage/emulated/0/Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml",
            "/sdcard/Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml"
        )
    }
}
