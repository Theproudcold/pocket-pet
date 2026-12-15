package com.pocketpet.pocket_pet_mobile

import javax.xml.parsers.DocumentBuilderFactory
import org.xml.sax.InputSource
import org.xml.sax.helpers.DefaultHandler
import java.io.StringReader
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.zip.CRC32
import java.util.zip.Deflater
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

data class ZipVerificationResult(
    val ok: Boolean,
    val reason: String
)

data class ZipPatchResult(
    val zipBytes: ByteArray,
    val patchedFromOriginal: Boolean,
    val repaired: Boolean
)

/**
 * 小米 17 Pro 妙享背屏 MAML 包纯 JVM 构建、校验与无损合并核心：
 * - 无任何 android.* 依赖，可直接跑 JVM JUnit 回归测试；
 * - 统一生成符合 HyperOS ThemeManager 校验规范的 WidgetConfig / strings / assets 结构；
 * - 对健康系统槽位做无损原位合并，对旧版损坏槽位自动重建自愈。
 */
object RearScreenZipBuilder {

    const val MAX_WEB_FILE_COUNT = 5
    private const val FIXED_ENTRY_TIME_MS = 1795475400000L // 2026-11-24 23:10:00 UTC+8

    private val SLOT_ID_REGEX = Regex("^[A-Za-z0-9._-]+$")
    private val ASSET_ATTR_REGEX =
        Regex("""\b(?:uri|videoUri|value|valueDark)\s*=\s*"(assets/[^"]+)"""")

    /**
     * HyperOS 妙享背屏标准 WidgetConfig（必须保留小米官方 BackgroudMode 拼写）。
     * 不声明 fontFamily，避免引用系统专有的 assets/fontconf 图像资产。
     */
    val DEFAULT_VAR_CONFIG_XML: String = """
        <?xml version="1.0" encoding="UTF-8"?>
        <WidgetConfig version="1" des="说明-可变的变量修改">
          <BackgroudMode name="bgmode" displayTitle="背景" value="2" uriName="imageUri" uri="assets/ai/ai.png" videoName="videoUri" videoUri="" resType="0">
            <Language displayTitle="Background" locale="en_US"/>
            <Language displayTitle="背景" locale="zh_CN"/>
            <Language displayTitle="背景" locale="zh_HK"/>
            <Language displayTitle="背景" locale="zh_TW"/>
          </BackgroudMode>
          <AnimatVar name="aniVar" x="0" y="0" scaleX="0" scaleY="0" displayScale="1"/>
          <OnOff name="isDisplayDefaultBg" displayTitle="显示默认背景" default="1"/>
          <OnOff name="isDeep" displayTitle="是否深色背景" default="1"/>
        </WidgetConfig>
    """.trimIndent()

    private fun buildStringsXml(language: String): String =
        "<?xml version=\"1.0\"?>\n<resources>\n  <string name=\"language\">$language</string>\n  <string name=\"RTL\">0</string>\n</resources>\n"

    val DEFAULT_STRINGS_FILES: Map<String, String> = linkedMapOf(
        "strings/strings.xml" to buildStringsXml("en_US"),
        "strings/strings_en_US.xml" to buildStringsXml("en_US"),
        "strings/strings_zh_CN.xml" to buildStringsXml("zh_CN"),
        "strings/strings_zh_HK.xml" to buildStringsXml("zh_HK"),
        "strings/strings_zh_TW.xml" to buildStringsXml("zh_TW")
    )

    private val PNG_SIGNATURE = byteArrayOf(
        0x89.toByte(), 0x50, 0x4E, 0x47,
        0x0D, 0x0A, 0x1A, 0x0A
    )

    fun isValidSlotId(slotId: String): Boolean {
        if (slotId.isEmpty() || slotId == "." || slotId == "..") {
            return false
        }
        return SLOT_ID_REGEX.matches(slotId)
    }

    fun isSafeEntryName(name: String): Boolean {
        if (name.isEmpty() || name.startsWith("/") || name.contains("\\")) {
            return false
        }
        val segments = name.split('/')
        return segments.none { it == ".." || it == "." }
    }

    /** 程序化生成 100% 原创纯黑 RGB PNG（用于填充默认 BackgroudMode 引用底图） */
    fun buildMinimalBlackPngBytes(width: Int = 128, height: Int = 80): ByteArray {
        require(width > 0 && height > 0) { "PNG 宽高必须为正整数" }
        val ihdr = ByteArrayOutputStream(13).apply {
            writeIntBE(width)
            writeIntBE(height)
            write(8) // bit depth
            write(2) // color type: RGB
            write(0) // compression
            write(0) // filter
            write(0) // interlace
        }.toByteArray()

        val rowBytes = 1 + width * 3
        val rawPixels = ByteArray(rowBytes * height) // 全 0 即 filter=0 + 纯黑 RGB(0,0,0)
        val compressed = deflateZlib(rawPixels)

        return ByteArrayOutputStream(PNG_SIGNATURE.size + 64 + compressed.size).apply {
            write(PNG_SIGNATURE)
            writePngChunk("IHDR", ihdr)
            writePngChunk("IDAT", compressed)
            writePngChunk("IEND", ByteArray(0))
        }.toByteArray()
    }

    fun extractReferencedAssets(varConfigXml: String): Set<String> {
        if (varConfigXml.isEmpty()) return emptySet()
        val assets = linkedSetOf<String>()
        for (match in ASSET_ATTR_REGEX.findAll(varConfigXml)) {
            val path = match.groupValues[1].trim()
            if (path.isNotEmpty() && isSafeEntryName(path)) {
                assets.add(path)
            }
        }
        return assets
    }

    /** 使用字符流解析，拒绝 DTD 和外部实体，避免仅凭标签片段接受破损原件。 */
    private fun hasRoot(xml: String, root: String): Boolean {
        if (xml.contains("<!DOCTYPE", ignoreCase = true)) return false
        return runCatching {
            val reader = DocumentBuilderFactory.newInstance().newDocumentBuilder()
            reader.setErrorHandler(DefaultHandler())
            reader.setEntityResolver { _, _ -> throw IllegalArgumentException("不允许外部资源") }
            reader.parse(InputSource(StringReader(xml.removePrefix("\uFEFF")))).documentElement.tagName == root
        }.getOrDefault(false)
    }

    fun isHealthyBaseZip(zipBytes: ByteArray): Boolean {
        val entries = readZipEntries(zipBytes) ?: return false
        if (entries.isEmpty()) return false
        if (!hasEtcEntry(entries)) return false
        val manifest = entries["manifest.xml"] ?: return false
        if (!hasRoot(manifest.toString(Charsets.UTF_8), "Widget")) return false

        val varConfigBytes = entries["var_config.xml"] ?: return false
        val varConfigText = varConfigBytes.toString(Charsets.UTF_8)
        if (!hasRoot(varConfigText, "WidgetConfig")) return false

        val referencedAssets = extractReferencedAssets(varConfigText)
        for (assetPath in referencedAssets) {
            val bytes = entries[assetPath] ?: return false
            if (bytes.isEmpty()) return false
        }
        return true
    }

    /** 判断槽位 ZIP 是否包含 Pocket Pet 特征（兼容离线包、开发热重载 manifest 与旧版 v0.3.0 坏包，排除第三方 WebView 壁纸） */
    fun hasPocketPetPayload(zipBytes: ByteArray): Boolean {
        val entries = readZipEntries(zipBytes) ?: return false
        val manifestText = entries["manifest.xml"]?.toString(Charsets.UTF_8).orEmpty()
        if (manifestText.contains("com.pocketpet.provider") ||
            manifestText.contains("__POCKET_PET_PUSH_SNAPSHOT__")
        ) {
            return true
        }
        val indexBytes = entries["web/index.html"] ?: return false
        if (indexBytes.isEmpty()) return false
        val indexText = indexBytes.toString(Charsets.UTF_8)
        return indexText.contains("__POCKET_PET_PUSH_SNAPSHOT__") ||
            indexText.contains("com.pocketpet.provider") ||
            indexText.contains("Pocket Pet")
    }

    fun verifyPackagedZip(zipBytes: ByteArray): ZipVerificationResult {
        val entries = readZipEntries(zipBytes)
            ?: return ZipVerificationResult(false, "压缩包无法解析或存在非法路径条目")
        if (entries.isEmpty()) {
            return ZipVerificationResult(false, "压缩包内容为空")
        }

        val manifestBytes = entries["manifest.xml"]
            ?: return ZipVerificationResult(false, "缺少 manifest.xml")
        val manifestText = manifestBytes.toString(Charsets.UTF_8)
        if (!hasRoot(manifestText, "Widget")) {
            return ZipVerificationResult(false, "manifest.xml 缺少 <Widget> 根节点")
        }

        val indexBytes = entries["web/index.html"]
            ?: return ZipVerificationResult(false, "缺少 web/index.html")
        if (indexBytes.isEmpty()) {
            return ZipVerificationResult(false, "web/index.html 内容为空")
        }

        val webFileCount = entries.keys.count { it.startsWith("web/") && !it.endsWith("/") }
        if (webFileCount > MAX_WEB_FILE_COUNT) {
            return ZipVerificationResult(
                false,
                "web/ 目录下文件数超出 HyperOS 上限（$webFileCount > $MAX_WEB_FILE_COUNT）"
            )
        }

        if (!hasEtcEntry(entries)) {
            return ZipVerificationResult(false, "缺少 etc/ 目录条目")
        }

        val varConfigBytes = entries["var_config.xml"]
            ?: return ZipVerificationResult(false, "缺少 var_config.xml")
        val varConfigText = varConfigBytes.toString(Charsets.UTF_8)
        if (!hasRoot(varConfigText, "WidgetConfig")) {
            return ZipVerificationResult(false, "var_config.xml 缺少 <WidgetConfig> 定义")
        }

        val missingAssets = extractReferencedAssets(varConfigText).filter { asset ->
            val data = entries[asset]
            data == null || data.isEmpty()
        }
        if (missingAssets.isNotEmpty()) {
            return ZipVerificationResult(
                false,
                "var_config.xml 引用的资源缺失: ${missingAssets.joinToString(", ")}"
            )
        }

        if (!entries.containsKey("strings/strings.xml") ||
            !entries.containsKey("strings/strings_zh_CN.xml")
        ) {
            return ZipVerificationResult(false, "缺少标准 strings/strings.xml 或 strings_zh_CN.xml")
        }

        return ZipVerificationResult(true, "ok")
    }

    fun buildStandaloneZip(
        manifestXml: String,
        indexHtml: String,
        rivAssetBytes: ByteArray? = null
    ): ByteArray {
        val out = ByteArrayOutputStream()
        ZipOutputStream(out).use { zos ->
            putDirectoryEntry(zos, "etc/")
            putBytesEntry(zos, "manifest.xml", manifestXml.toByteArray(Charsets.UTF_8))
            putBytesEntry(zos, "web/index.html", indexHtml.toByteArray(Charsets.UTF_8))
            if (rivAssetBytes != null && rivAssetBytes.isNotEmpty()) {
                putBytesEntry(zos, "web/pet.riv", rivAssetBytes)
            }
            putBytesEntry(zos, "var_config.xml", DEFAULT_VAR_CONFIG_XML.toByteArray(Charsets.UTF_8))
            putBytesEntry(zos, "assets/ai/ai.png", buildMinimalBlackPngBytes())
            for ((path, content) in DEFAULT_STRINGS_FILES) {
                putBytesEntry(zos, path, content.toByteArray(Charsets.UTF_8))
            }
        }
        val bytes = out.toByteArray()
        val verification = verifyPackagedZip(bytes)
        check(verification.ok) { "背屏标准包校验失败: ${verification.reason}" }
        return bytes
    }

    /**
     * 无损合并健康原槽位或自动自愈损坏槽位：
     * - 健康基底：保留原包 etc/、var_config.xml、assets/、strings/ 等全部安全条目，仅注入/更新 manifest.xml、web/index.html 与可选 web/pet.riv；
     * - 损坏或旧版坏包基底：重建完整 HyperOS 兼容标准包并标记 repaired = true。
     */
    fun patchOrRepairZip(
        existingZipBytes: ByteArray?,
        manifestXml: String,
        indexHtml: String,
        rivAssetBytes: ByteArray? = null
    ): ZipPatchResult {
        if (existingZipBytes != null && isHealthyBaseZip(existingZipBytes)) {
            val baseEntries = readOrderedZipEntries(existingZipBytes)
            if (baseEntries != null) {
                val out = ByteArrayOutputStream()
                val writtenNames = hashSetOf<String>()
                ZipOutputStream(out).use { zos ->
                    for ((name, data) in baseEntries) {
                        if (name == "manifest.xml" || name == "web/index.html" || name == "web/pet.riv") {
                            continue
                        }
                        if (!isSafeEntryName(name) || !writtenNames.add(name)) {
                            continue
                        }
                        if (name.endsWith("/")) {
                            putDirectoryEntry(zos, name)
                        } else {
                            putBytesEntry(zos, name, data)
                        }
                    }

                    // 确保必备基础本地化文件存在（不覆盖原包已有 strings/*）
                    for ((path, content) in DEFAULT_STRINGS_FILES) {
                        if ((path == "strings/strings.xml" || path == "strings/strings_zh_CN.xml") &&
                            writtenNames.add(path)
                        ) {
                            putBytesEntry(zos, path, content.toByteArray(Charsets.UTF_8))
                        }
                    }

                    putBytesEntry(zos, "manifest.xml", manifestXml.toByteArray(Charsets.UTF_8))
                    putBytesEntry(zos, "web/index.html", indexHtml.toByteArray(Charsets.UTF_8))
                    if (rivAssetBytes != null && rivAssetBytes.isNotEmpty()) {
                        putBytesEntry(zos, "web/pet.riv", rivAssetBytes)
                    }
                }
                val bytes = out.toByteArray()
                val verification = verifyPackagedZip(bytes)
                check(verification.ok) { "背屏合并包校验失败: ${verification.reason}" }
                return ZipPatchResult(
                    zipBytes = bytes,
                    patchedFromOriginal = true,
                    repaired = false
                )
            }
        }

        val standalone = buildStandaloneZip(manifestXml, indexHtml, rivAssetBytes)
        return ZipPatchResult(
            zipBytes = standalone,
            patchedFromOriginal = false,
            repaired = true
        )
    }

    private fun hasEtcEntry(entries: Map<String, ByteArray>): Boolean =
        entries.containsKey("etc/") || entries.keys.any { it.startsWith("etc/") }

    private fun readZipEntries(zipBytes: ByteArray): Map<String, ByteArray>? {
        val ordered = readOrderedZipEntries(zipBytes) ?: return null
        val map = linkedMapOf<String, ByteArray>()
        for ((name, bytes) in ordered) {
            map[name] = bytes
        }
        return map
    }

    private fun readOrderedZipEntries(zipBytes: ByteArray): List<Pair<String, ByteArray>>? {
        // ZipInputStream 只解析本地记录，截掉中央目录仍可能读出全部文件。
        if (zipBytes.size < 22) return null
        fun u16(at: Int) = (zipBytes[at].toInt() and 255) or ((zipBytes[at + 1].toInt() and 255) shl 8)
        fun u32(at: Int) = u16(at).toLong() or (u16(at + 2).toLong() shl 16)
        val end = (zipBytes.size - 22 downTo maxOf(0, zipBytes.size - 65557)).firstOrNull {
            u32(it) == 0x06054b50L && it + 22 + u16(it + 20) == zipBytes.size
        } ?: return null
        if (u32(end + 4) != 0L || u16(end + 8) != u16(end + 10) ||
            u32(end + 12) + u32(end + 16) != end.toLong()) return null
        var cursor = u32(end + 16).toInt()
        val directory = mutableSetOf<String>()
        repeat(u16(end + 10)) {
            if (cursor + 46 > end || u32(cursor) != 0x02014b50L) return null
            val length = u16(cursor + 28)
            if (cursor + 46 + length > end) return null
            val name = String(zipBytes, cursor + 46, length, Charsets.UTF_8)
            if (!isSafeEntryName(name) || !directory.add(name)) return null
            cursor += 46 + length + u16(cursor + 30) + u16(cursor + 32)
        }
        if (cursor != end) return null
        return try {
            val items = mutableListOf<Pair<String, ByteArray>>()
            ZipInputStream(ByteArrayInputStream(zipBytes)).use { zis ->
                while (true) {
                    val entry = zis.nextEntry ?: break
                    val name = entry.name
                    if (!directory.remove(name)) {
                        return null
                    }
                    val bytes = if (entry.isDirectory || name.endsWith("/")) {
                        ByteArray(0)
                    } else {
                        zis.readBytes()
                    }
                    items.add(name to bytes)
                    zis.closeEntry()
                }
            }
            if (directory.isEmpty()) items else null
        } catch (_: Exception) {
            null
        }
    }

    private fun putDirectoryEntry(zos: ZipOutputStream, name: String) {
        val dirName = if (name.endsWith("/")) name else "$name/"
        val entry = ZipEntry(dirName).apply {
            time = FIXED_ENTRY_TIME_MS
        }
        zos.putNextEntry(entry)
        zos.closeEntry()
    }

    private fun putBytesEntry(zos: ZipOutputStream, name: String, bytes: ByteArray) {
        val entry = ZipEntry(name).apply {
            time = FIXED_ENTRY_TIME_MS
        }
        zos.putNextEntry(entry)
        zos.write(bytes)
        zos.closeEntry()
    }

    private fun deflateZlib(raw: ByteArray): ByteArray {
        val deflater = Deflater(Deflater.BEST_COMPRESSION)
        return try {
            deflater.setInput(raw)
            deflater.finish()
            val out = ByteArrayOutputStream(raw.size.coerceAtLeast(64))
            val buffer = ByteArray(1024)
            while (!deflater.finished()) {
                val count = deflater.deflate(buffer)
                if (count > 0) {
                    out.write(buffer, 0, count)
                }
            }
            out.toByteArray()
        } finally {
            deflater.end()
        }
    }

    private fun ByteArrayOutputStream.writeIntBE(value: Int) {
        write((value ushr 24) and 0xFF)
        write((value ushr 16) and 0xFF)
        write((value ushr 8) and 0xFF)
        write(value and 0xFF)
    }

    private fun ByteArrayOutputStream.writePngChunk(type: String, data: ByteArray) {
        val typeBytes = type.toByteArray(Charsets.US_ASCII)
        require(typeBytes.size == 4)
        writeIntBE(data.size)
        write(typeBytes)
        if (data.isNotEmpty()) {
            write(data)
        }
        val crc = CRC32().apply {
            update(typeBytes)
            if (data.isNotEmpty()) {
                update(data)
            }
        }
        writeIntBE(crc.value.toInt())
    }
}
