package com.pocketpet.pocket_pet_mobile

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.MessageDigest

internal fun rearDigest(bytes: ByteArray): String =
    MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

internal class SlotFailure(val code: String, message: String) : IOException(message)

/** 每次操作只绑定一个槽位。备份不在系统目录中创建，原位写入保持系统文件的属主。 */
internal class RearSlotTransaction(
    private val target: File,
    backupDir: File,
    private val write: (File, ByteArray) -> Unit
) {
    private val original = File(backupDir, target.parentFile!!.name + ".orig.zip")
    private val checksum = File(backupDir, original.name + ".sha256")

    private fun isOriginal(bytes: ByteArray) =
        RearScreenZipBuilder.isHealthyBaseZip(bytes) && !RearScreenZipBuilder.hasPocketPetPayload(bytes)

    private fun verifiedBackup(): ByteArray {
        val bytes = original.readBytes()
        check(isOriginal(bytes))
        val hash = rearDigest(bytes)
        // 旧版本只有 ZIP。先校验结构并二次读回，首次实际操作时再补录摘要。
        if (checksum.exists()) check(checksum.readText() == hash)
        else check(rearDigest(original.readBytes()) == hash)
        return bytes
    }

    fun canRestore(): Boolean = runCatching { verifiedBackup() }.isSuccess

    private fun saveOnce(file: File, bytes: ByteArray) {
        val dir = file.parentFile!!
        check(dir.isDirectory || dir.mkdirs())
        val temp = File.createTempFile("rear-", ".tmp", dir)
        try {
            FileOutputStream(temp).use { it.write(bytes); it.fd.sync() }
            check(temp.readBytes().contentEquals(bytes) && !file.exists() && temp.renameTo(file))
        } finally {
            temp.delete()
        }
    }

    private fun protect(current: ByteArray, restoring: Boolean): ByteArray {
        try {
            if (!original.exists()) {
                if (restoring || checksum.exists() || !isOriginal(current)) {
                    throw SlotFailure("backup_missing", "没有可验证的原壁纸，请选择另一张系统壁纸。未写入。")
                }
                saveOnce(original, current)
            }
            val bytes = verifiedBackup()
            if (isOriginal(current) && !bytes.contentEquals(current)) {
                throw SlotFailure("slot_changed", "原壁纸与备份不一致，请刷新并选择其他槽位。未写入。")
            }
            if (!checksum.exists()) saveOnce(checksum, rearDigest(bytes).toByteArray())
            check(verifiedBackup().contentEquals(bytes))
            return bytes
        } catch (e: SlotFailure) {
            throw e
        } catch (e: Exception) {
            throw SlotFailure("backup_failed", "原壁纸备份或摘要校验失败，已停止写入。请检查存储空间和备份。")
        }
    }

    fun install(manifest: String, html: String, riv: ByteArray?): ZipPatchResult {
        val current = target.readBytes()
        val base = protect(current, false)
        val result = RearScreenZipBuilder.patchOrRepairZip(base, manifest, html, riv)
        check(RearScreenZipBuilder.verifyPackagedZip(result.zipBytes).ok)
        replace(current, result.zipBytes, base, false)
        return result.copy(repaired = !RearScreenZipBuilder.isHealthyBaseZip(current))
    }

    fun restore(): Int {
        val current = target.readBytes()
        val bytes = protect(current, true)
        replace(current, bytes, bytes, true)
        return bytes.size
    }

    private fun replace(before: ByteArray, bytes: ByteArray, backup: ByteArray, restoring: Boolean) {
        if (!target.readBytes().contentEquals(before)) {
            throw SlotFailure("slot_changed", "槽位已变化，请刷新后重试。未写入。")
        }
        fun writeAndCheck(data: ByteArray, original: Boolean) {
            val expected = rearDigest(data)
            write(target, data)
            val actual = target.readBytes()
            check(rearDigest(actual) == expected)
            check(if (original) isOriginal(actual) else RearScreenZipBuilder.verifyPackagedZip(actual).ok)
        }
        try {
            writeAndCheck(bytes, restoring)
        } catch (e: Exception) {
            try {
                writeAndCheck(backup, true)
            } catch (rollback: Exception) {
                throw SlotFailure("rollback_failed", "写入或回读失败，自动还原也未通过校验。备份已保留，请重试还原原壁纸。")
            }
            if (!restoring) throw SlotFailure("rolled_back", "写入或回读失败，已还原原壁纸并核对摘要。")
        }
    }
}
