package com.pocketpet.pocket_pet_mobile

import java.io.File
import org.json.JSONArray
import org.json.JSONObject

/**
 * 仅 Debug 的独立模板打包实验。输入应用私有实验目录，不连接 Shizuku 或系统预览。
 * 先在新目录验包，再替换归属和清单均匹配的旧目录。未知文件阻止升级与移除。
 */
internal class RearTemplateLab(private val sandbox: File) {
    private val name = "pocketpet-rear"
    private val target = File(sandbox, name)
    private val preview = "preview/preview_rearscreen_0.png"
    private val files = listOf("rearscreen", "description.xml", "resource.mrm", preview)

    private fun checkOwned(dir: File) {
        check(dir.canonicalFile == File(sandbox.canonicalFile, dir.name))
        val expected = (files + "preview" + "checksums").toSet()
        val actual = dir.walkTopDown().onEnter {
            check(it.absoluteFile == it.canonicalFile)
            true
        }.drop(1).map { it.relativeTo(dir).invariantSeparatorsPath }.toSet()
        check(actual == expected)
        for (path in expected) {
            val file = File(dir, path)
            check(file.canonicalFile == file.absoluteFile)
        }
        val hashes = JSONObject(File(dir, "checksums").readText())
        for (path in files) check(hashes.getString(path) == rearDigest(File(dir, path).readBytes()))
        val metadata = JSONObject(File(dir, "resource.mrm").readText())
        check(metadata.getString("localId") == name)
        val bytes = File(dir, "rearscreen").readBytes()
        check(RearScreenZipBuilder.verifyPackagedZip(bytes).ok && RearScreenZipBuilder.hasPocketPetPayload(bytes))
    }

    fun stage(bundle: RearBundle, previewPng: ByteArray): File {
        require(previewPng.take(8) == listOf<Byte>(-119, 80, 78, 71, 13, 10, 26, 10))
        if (target.exists()) checkOwned(target)
        val next = File(sandbox, name + ".next")
        val old = File(sandbox, name + ".previous")
        check(!old.exists() && next.mkdir())
        try {
            check(File(next, "preview").mkdir())
            File(next, preview).writeBytes(previewPng)
            val zip = RearScreenZipBuilder.buildStandaloneZip(bundle.manifest, bundle.html)
            File(next, "rearscreen").writeBytes(zip)
            File(next, "description.xml").writeText(
                "<MIUI-Theme><title>釉丸</title><author>Pocket Pet</author><version>" +
                    RearBundle.VERSION + "</version></MIUI-Theme>"
            )
            val images = JSONObject().put("fallback", JSONArray().put(File(target, preview).absolutePath))
            val metadata = JSONObject().put("localId", name).put("version", RearBundle.VERSION.toString())
                .put("titles", JSONObject().put("fallback", "釉丸"))
                .put("contentPath", File(target, "rearscreen").absolutePath)
                .put("metaPath", File(target, "resource.mrm").absolutePath)
                .put("extraMeta", JSONObject().put("resourceType", "rearscreen"))
                .put("builtInPreviews", images).put("builtInThumbnails", images)
                .put("subResourceType", "signature").put("resSubType", "ai")
            File(next, "resource.mrm").writeText(metadata.toString())
            val hashes = JSONObject()
            for (path in files) hashes.put(path, rearDigest(File(next, path).readBytes()))
            File(next, "checksums").writeText(hashes.toString())
            checkOwned(next)
            if (target.exists()) check(target.renameTo(old))
            if (!next.renameTo(target)) {
                if (old.exists()) check(old.renameTo(target))
                error("模板替换失败")
            }
            if (old.exists()) check(old.deleteRecursively())
            return target
        } finally {
            if (next.exists()) next.deleteRecursively()
        }
    }

    fun remove() {
        if (!target.exists()) return
        checkOwned(target)
        check(target.deleteRecursively())
    }
}
