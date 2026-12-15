package com.pocketpet.pocket_pet_mobile

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.zip.CRC32
import java.util.zip.Inflater
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RearScreenZipBuilderTest {

    private val sampleManifest = """
        <?xml version="1.0" encoding="utf-8"?>
        <Widget version="2" frameRate="30" screenWidth="904" screenHeight="572">
          <WebView name="wv" uri="web/index.html" />
        </Widget>
    """.trimIndent()

    private val sampleHtml = "<!doctype html><html><body>Pocket Pet</body></html>"

    @Test
    fun rejectsZipWithTruncatedDirectoryBeforeBackup() {
        val bytes = RearScreenZipBuilder.buildStandaloneZip(sampleManifest, sampleHtml)
        val truncated = bytes.copyOf(bytes.size - 22)
        assertFalse(RearScreenZipBuilder.isHealthyBaseZip(truncated))
        assertFalse(RearScreenZipBuilder.verifyPackagedZip(truncated).ok)
    }

    @Test
    fun invalidXmlCannotPassByContainingWidgetTags() {
        assertTrue(runCatching {
            RearScreenZipBuilder.buildStandaloneZip("<Widget><WebView></Widget>", sampleHtml)
        }.isFailure)
    }

    private fun unzipToMap(bytes: ByteArray): Map<String, ByteArray> {
        val result = linkedMapOf<String, ByteArray>()
        ZipInputStream(ByteArrayInputStream(bytes)).use { zis ->
            while (true) {
                val entry = zis.nextEntry ?: break
                result[entry.name] = if (entry.isDirectory) ByteArray(0) else zis.readBytes()
                zis.closeEntry()
            }
        }
        return result
    }

    /** 构造旧版 v0.3.0 产物样本（会在小米主题应用阶段触发「加载成功但应用失败」） */
    private fun buildLegacyBrokenV030Zip(): ByteArray {
        val out = ByteArrayOutputStream()
        ZipOutputStream(out).use { zos ->
            zos.putNextEntry(ZipEntry("etc/"))
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("manifest.xml"))
            zos.write(sampleManifest.toByteArray(Charsets.UTF_8))
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("web/index.html"))
            zos.write(sampleHtml.toByteArray(Charsets.UTF_8))
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("strings/strings.xml"))
            zos.write("""<?xml version="1.0" encoding="utf-8"?><resources><string name="app_name">Pocket Pet</string></resources>""".toByteArray(Charsets.UTF_8))
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("strings/strings_zh_CN.xml"))
            zos.write("""<?xml version="1.0" encoding="utf-8"?><resources><string name="app_name">Pocket Pet</string></resources>""".toByteArray(Charsets.UTF_8))
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("var_config.xml"))
            zos.write("""<?xml version="1.0" encoding="utf-8"?><Config></Config>""".toByteArray(Charsets.UTF_8))
            zos.closeEntry()
        }
        return out.toByteArray()
    }

    private fun buildSimulatedOriginalSlotZip(
        customAiPng: ByteArray = byteArrayOf(1, 2, 3, 4, 5),
        customFontPng: ByteArray = byteArrayOf(9, 8, 7, 6)
    ): ByteArray {
        val origVarConfig = """
            <?xml version="1.0" encoding="UTF-8"?>
            <WidgetConfig version="1" des="说明-可变的变量修改">
              <BackgroudMode name="bgmode" displayTitle="背景" value="2" uriName="imageUri" uri="assets/ai/ai.png" videoName="videoUri" videoUri="" resType="0"/>
              <MultiImageSelect name="fontFamily" displayTitle="字体" default="1,0">
                <item value="assets/fontconf/misans-light.png" valueDark="assets/fontconf/misans-dark.png"/>
              </MultiImageSelect>
              <OnOff name="isDeep" displayTitle="是否深色背景" default="1"/>
            </WidgetConfig>
        """.trimIndent()
        val origManifest = """<Widget version="2" screenWidth="1080"></Widget>"""

        val out = ByteArrayOutputStream()
        ZipOutputStream(out).use { zos ->
            zos.putNextEntry(ZipEntry("etc/"))
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("manifest.xml"))
            zos.write(origManifest.toByteArray(Charsets.UTF_8))
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("var_config.xml"))
            zos.write(origVarConfig.toByteArray(Charsets.UTF_8))
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("assets/ai/ai.png"))
            zos.write(customAiPng)
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("assets/fontconf/misans-light.png"))
            zos.write(customFontPng)
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("assets/fontconf/misans-dark.png"))
            zos.write(customFontPng)
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("strings/strings.xml"))
            zos.write("<resources><string name=\"language\">en_US</string><string name=\"RTL\">0</string></resources>".toByteArray(Charsets.UTF_8))
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("strings/strings_zh_CN.xml"))
            zos.write("<resources><string name=\"language\">zh_CN</string><string name=\"RTL\">0</string></resources>".toByteArray(Charsets.UTF_8))
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("strings/strings_ja_JP.xml"))
            zos.write("<resources><string name=\"language\">ja_JP</string><string name=\"RTL\">0</string></resources>".toByteArray(Charsets.UTF_8))
            zos.closeEntry()
        }
        return out.toByteArray()
    }

    /** 解析 PNG Chunk 与 CRC32 并解压 IDAT，验证生成的黑图符合标准 PNG 规范 */
    private fun assertValidBlackPng(pngBytes: ByteArray, expectedW: Int, expectedH: Int) {
        val expectedSig = byteArrayOf(
            0x89.toByte(), 0x50, 0x4E, 0x47,
            0x0D, 0x0A, 0x1A, 0x0A
        )
        assertArrayEquals(expectedSig, pngBytes.copyOfRange(0, 8))

        val buf = ByteBuffer.wrap(pngBytes, 8, pngBytes.size - 8)
        val idatOut = ByteArrayOutputStream()
        var sawIhdr = false
        var sawIend = false

        while (buf.hasRemaining()) {
            val len = buf.int
            val typeBytes = ByteArray(4)
            buf.get(typeBytes)
            val type = typeBytes.toString(Charsets.US_ASCII)
            val data = ByteArray(len)
            if (len > 0) buf.get(data)
            val recordedCrc = buf.int

            val crc = CRC32().apply {
                update(typeBytes)
                if (len > 0) update(data)
            }
            assertEquals("CRC mismatch on chunk $type", crc.value.toInt(), recordedCrc)

            when (type) {
                "IHDR" -> {
                    sawIhdr = true
                    val ihdr = ByteBuffer.wrap(data)
                    assertEquals(expectedW, ihdr.int)
                    assertEquals(expectedH, ihdr.int)
                    assertEquals(8, ihdr.get().toInt())
                    assertEquals(2, ihdr.get().toInt())
                }
                "IDAT" -> idatOut.write(data)
                "IEND" -> {
                    sawIend = true
                    assertEquals(0, len)
                }
            }
        }

        assertTrue(sawIhdr)
        assertTrue(sawIend)

        val inflater = Inflater()
        val rawPixels = ByteArrayOutputStream()
        try {
            inflater.setInput(idatOut.toByteArray())
            val scratch = ByteArray(1024)
            while (!inflater.finished()) {
                val n = inflater.inflate(scratch)
                if (n > 0) rawPixels.write(scratch, 0, n) else break
            }
        } finally {
            inflater.end()
        }
        val pixels = rawPixels.toByteArray()
        assertEquals((1 + expectedW * 3) * expectedH, pixels.size)
        assertTrue(pixels.all { it == 0.toByte() })
    }

    @Test
    fun legacyBrokenV030ZipIsRejectedAsUnhealthyAndFailsVerification() {
        val broken = buildLegacyBrokenV030Zip()
        assertFalse(RearScreenZipBuilder.isHealthyBaseZip(broken))
        assertTrue(RearScreenZipBuilder.hasPocketPetPayload(broken))
        val verify = RearScreenZipBuilder.verifyPackagedZip(broken)
        assertFalse(verify.ok)
        assertTrue(verify.reason.contains("WidgetConfig"))
    }

    @Test
    fun buildStandaloneZipProducesValidPngWidgetConfigAndStrings() {
        val rivBytes = "RIVE\u0007\u0000stub".toByteArray(Charsets.UTF_8)
        val withoutRiv = RearScreenZipBuilder.buildStandaloneZip(sampleManifest, sampleHtml)
        val withRiv = RearScreenZipBuilder.buildStandaloneZip(sampleManifest, sampleHtml, rivBytes)

        assertTrue(RearScreenZipBuilder.verifyPackagedZip(withoutRiv).ok)
        assertTrue(RearScreenZipBuilder.verifyPackagedZip(withRiv).ok)
        assertTrue(RearScreenZipBuilder.isHealthyBaseZip(withoutRiv))
        assertTrue(RearScreenZipBuilder.hasPocketPetPayload(withoutRiv))

        val entriesNoRiv = unzipToMap(withoutRiv)
        assertTrue(entriesNoRiv.containsKey("etc/"))
        assertTrue(entriesNoRiv.containsKey("assets/ai/ai.png"))
        assertFalse(entriesNoRiv.containsKey("web/pet.riv"))
        assertEquals(1, entriesNoRiv.keys.count { it.startsWith("web/") && !it.endsWith("/") })

        val varConfig = entriesNoRiv["var_config.xml"]!!.toString(Charsets.UTF_8)
        assertTrue(varConfig.contains("<WidgetConfig"))
        assertTrue(varConfig.contains("BackgroudMode"))
        assertTrue(varConfig.contains("assets/ai/ai.png"))

        val stringsCn = entriesNoRiv["strings/strings_zh_CN.xml"]!!.toString(Charsets.UTF_8)
        assertTrue(stringsCn.contains("<string name=\"language\">zh_CN</string>"))
        assertTrue(stringsCn.contains("<string name=\"RTL\">0</string>"))
        assertFalse(stringsCn.contains("app_name"))

        assertValidBlackPng(entriesNoRiv["assets/ai/ai.png"]!!, 128, 80)

        val entriesWithRiv = unzipToMap(withRiv)
        assertArrayEquals(rivBytes, entriesWithRiv["web/pet.riv"])
        assertEquals(2, entriesWithRiv.keys.count { it.startsWith("web/") && !it.endsWith("/") })
    }

    @Test
    fun patchOrRepairZipPreservesHealthyOriginalSlotAssetsByteForByte() {
        val customAi = byteArrayOf(11, 22, 33, 44, 55, 66)
        val customFont = byteArrayOf(77, 88, 99)
        val orig = buildSimulatedOriginalSlotZip(customAiPng = customAi, customFontPng = customFont)
        assertTrue(RearScreenZipBuilder.isHealthyBaseZip(orig))
        assertFalse(RearScreenZipBuilder.hasPocketPetPayload(orig))

        val patched = RearScreenZipBuilder.patchOrRepairZip(
            existingZipBytes = orig,
            manifestXml = sampleManifest,
            indexHtml = sampleHtml
        )
        assertTrue(patched.patchedFromOriginal)
        assertFalse(patched.repaired)
        assertTrue(RearScreenZipBuilder.verifyPackagedZip(patched.zipBytes).ok)

        val entries = unzipToMap(patched.zipBytes)
        assertEquals(sampleManifest, entries["manifest.xml"]!!.toString(Charsets.UTF_8))
        assertEquals(sampleHtml, entries["web/index.html"]!!.toString(Charsets.UTF_8))
        assertArrayEquals(customAi, entries["assets/ai/ai.png"])
        assertArrayEquals(customFont, entries["assets/fontconf/misans-light.png"])
        assertTrue(entries.containsKey("strings/strings_ja_JP.xml"))
    }

    @Test
    fun patchOrRepairZipRepairsBrokenLegacySlotAndDropsStaleRiv() {
        val broken = buildLegacyBrokenV030Zip()
        val repaired = RearScreenZipBuilder.patchOrRepairZip(
            existingZipBytes = broken,
            manifestXml = sampleManifest,
            indexHtml = sampleHtml
        )
        assertFalse(repaired.patchedFromOriginal)
        assertTrue(repaired.repaired)
        assertTrue(RearScreenZipBuilder.verifyPackagedZip(repaired.zipBytes).ok)

        val rivBytes = byteArrayOf(0x52, 0x49, 0x56, 0x45, 1, 2, 3)
        val withRiv = RearScreenZipBuilder.patchOrRepairZip(
            existingZipBytes = repaired.zipBytes,
            manifestXml = sampleManifest,
            indexHtml = sampleHtml,
            rivAssetBytes = rivBytes
        )
        assertTrue(unzipToMap(withRiv.zipBytes).containsKey("web/pet.riv"))

        val withoutRiv = RearScreenZipBuilder.patchOrRepairZip(
            existingZipBytes = withRiv.zipBytes,
            manifestXml = sampleManifest,
            indexHtml = sampleHtml,
            rivAssetBytes = null
        )
        assertFalse(unzipToMap(withoutRiv.zipBytes).containsKey("web/pet.riv"))
        assertTrue(RearScreenZipBuilder.verifyPackagedZip(withoutRiv.zipBytes).ok)
    }

    @Test
    fun slotIdAndZipEntryTraversalProtection() {
        assertTrue(RearScreenZipBuilder.isValidSlotId("a31ca8e8a4a949c7a2ece42bde704eb9"))
        assertTrue(RearScreenZipBuilder.isValidSlotId("slot_1.test-ok"))
        assertFalse(RearScreenZipBuilder.isValidSlotId(""))
        assertFalse(RearScreenZipBuilder.isValidSlotId("."))
        assertFalse(RearScreenZipBuilder.isValidSlotId(".."))
        assertFalse(RearScreenZipBuilder.isValidSlotId("../etc"))
        assertFalse(RearScreenZipBuilder.isValidSlotId("a/b"))
        assertFalse(RearScreenZipBuilder.isValidSlotId("a\\b"))

        assertTrue(RearScreenZipBuilder.isSafeEntryName("etc/"))
        assertTrue(RearScreenZipBuilder.isSafeEntryName("assets/ai/ai.png"))
        assertFalse(RearScreenZipBuilder.isSafeEntryName(""))
        assertFalse(RearScreenZipBuilder.isSafeEntryName("/manifest.xml"))
        assertFalse(RearScreenZipBuilder.isSafeEntryName("../manifest.xml"))
        assertFalse(RearScreenZipBuilder.isSafeEntryName("web\\index.html"))

        val maliciousOut = ByteArrayOutputStream()
        ZipOutputStream(maliciousOut).use { zos ->
            zos.putNextEntry(ZipEntry("etc/"))
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("../../evil"))
            zos.write("x".toByteArray())
            zos.closeEntry()
        }
        val maliciousBytes = maliciousOut.toByteArray()
        assertFalse(RearScreenZipBuilder.isHealthyBaseZip(maliciousBytes))
        assertFalse(RearScreenZipBuilder.verifyPackagedZip(maliciousBytes).ok)
    }

    @Test
    fun hasPocketPetPayloadRejectsThirdPartyWebViewZipAndMatchesDevHotManifest() {
        val baseEntries = unzipToMap(buildSimulatedOriginalSlotZip())
        val thirdPartyOut = ByteArrayOutputStream()
        ZipOutputStream(thirdPartyOut).use { zos ->
            for ((name, bytes) in baseEntries) {
                if (name == "manifest.xml" || name == "web/index.html") continue
                zos.putNextEntry(ZipEntry(name))
                if (bytes.isNotEmpty()) zos.write(bytes)
                zos.closeEntry()
            }
            zos.putNextEntry(ZipEntry("manifest.xml"))
            zos.write(
                """<Widget version="2" frameRate="30"><WebView name="wv" uri="web/index.html"/></Widget>"""
                    .toByteArray(Charsets.UTF_8)
            )
            zos.closeEntry()
            zos.putNextEntry(ZipEntry("web/index.html"))
            zos.write(
                "<!doctype html><html><body>Third Party Clock</body></html>"
                    .toByteArray(Charsets.UTF_8)
            )
            zos.closeEntry()
        }
        assertFalse(RearScreenZipBuilder.hasPocketPetPayload(thirdPartyOut.toByteArray()))

        val devHotOut = ByteArrayOutputStream()
        ZipOutputStream(devHotOut).use { zos ->
            for ((name, bytes) in baseEntries) {
                if (name == "manifest.xml") continue
                zos.putNextEntry(ZipEntry(name))
                if (bytes.isNotEmpty()) zos.write(bytes)
                zos.closeEntry()
            }
            zos.putNextEntry(ZipEntry("manifest.xml"))
            zos.write(
                """<Widget version="2"><ContentProviderBinder uri="content://com.pocketpet.provider/state" /></Widget>"""
                    .toByteArray(Charsets.UTF_8)
            )
            zos.closeEntry()
        }
        assertTrue(RearScreenZipBuilder.hasPocketPetPayload(devHotOut.toByteArray()))
    }
}
