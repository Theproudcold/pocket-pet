package com.pocketpet.pocket_pet_mobile.shizuku

import android.content.Context
import android.system.Os
import com.pocketpet.pocket_pet_mobile.RearScreenZipBuilder
import com.pocketpet.pocket_pet_mobile.RearSlotTransaction
import com.pocketpet.pocket_pet_mobile.SlotFailure
import com.pocketpet.pocket_pet_mobile.rearDigest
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
                    RearSlotTransaction(rearFile, backupDir, ::writeInPlaceWithSyncAndChmod).canRestore()
                val item = JSONObject()
                    .put("slotId", slotId)
                    .put("hasPocketPet", hasPocketPet)
                    .put("healthy", healthy)
                    .put("digest", bytes?.let(::rearDigest))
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

    @Synchronized
    override fun patchSlotJson(
        slotId: String?,
        stagingDirPath: String?,
        backupDirPath: String?
    ): String {
        val requestedId = slotId?.trim().orEmpty()
        if (!RearScreenZipBuilder.isValidSlotId(requestedId)) {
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

        val targetFile = candidates.firstOrNull { it.first == requestedId }?.second
            ?: return errorJson("slot_not_found", "目标槽位已不存在，请重新选择。")
        val stagingDir = stagingDirPath?.takeIf { it.isNotEmpty() }?.let { File(it) }
            ?: return errorJson("staging_missing", "背屏打包暂存目录无效。")
        val manifestFile = File(stagingDir, "manifest.xml")
        val indexFile = File(stagingDir, "index.html")
        if (!manifestFile.isFile || !indexFile.isFile) {
            return errorJson("staging_missing", "背屏打包暂存文件缺失，请重试。")
        }

        return transact(requestedId, targetFile, backupDirPath) { transaction ->
            val result = transaction.install(
                manifestFile.readText(), indexFile.readText(),
                File(stagingDir, "pet.riv").takeIf { it.isFile }?.readBytes()
            )
            JSONObject().put("digest", rearDigest(result.zipBytes))
                .put("repaired", result.repaired).put("patchedFromOriginal", result.patchedFromOriginal)
                .put("sizeBytes", result.zipBytes.size)
        }
    }

    @Synchronized
    override fun restoreSlotJson(slotId: String?, backupDirPath: String?): String {
        val id = slotId.orEmpty()
        if (!RearScreenZipBuilder.isValidSlotId(id)) return errorJson("invalid_slot_id", "请指定槽位。")
        val root = resolveMamlBaseDir() ?: return errorJson("no_slots", "未找到系统壁纸目录。")
        val target = listValidSlotTargets(root).firstOrNull { it.first == id }?.second
            ?: return errorJson("slot_not_found", "目标槽位已不存在，请刷新。")
        return transact(id, target, backupDirPath) { JSONObject().put("sizeBytes", it.restore()) }
    }

    private fun transact(id: String, target: File, dir: String?, action: (RearSlotTransaction) -> JSONObject): String {
        if (dir.isNullOrBlank()) return errorJson("backup_missing", "备份目录不可用，已停止写入。")
        return try {
            val transaction = RearSlotTransaction(target, File(dir), ::writeInPlaceWithSyncAndChmod)
            action(transaction).put("ok", true).put("slotId", id).toString()
        } catch (e: SlotFailure) {
            errorJson(e.code, e.message.orEmpty())
        } catch (e: Exception) {
            errorJson("pack_failed", "读取或打包校验失败，请刷新槽位并检查资源包。")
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
                if (rearFile.isFile && rearFile.canonicalFile == File(mamlDir.canonicalFile, subDir.name + "/rearscreen")) {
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
