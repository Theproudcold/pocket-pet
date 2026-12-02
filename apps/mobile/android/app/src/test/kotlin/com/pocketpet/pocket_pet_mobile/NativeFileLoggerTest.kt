package com.pocketpet.pocket_pet_mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class NativeFileLoggerTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun sanitizesCredentialsAndPathsConsistently() {
        val fakeBearer = "Bearer " + "native_secret_987654"
        val fakePp = "pp_" + "unit_test_native_1234"
        val fakeSk = "sk-" + "unit_test_native_abcd"
        val raw = "$fakeBearer | $fakePp | $fakeSk | ?token=query_secret&x=1 | /Users/alice/logs"

        val cleaned = RotatingNativeLogStore.sanitizeText(raw)
        assertFalse(cleaned.contains("native_secret_987654"))
        assertFalse(cleaned.contains("unit_test_native_1234"))
        assertFalse(cleaned.contains("unit_test_native_abcd"))
        assertFalse(cleaned.contains("query_secret"))
        assertFalse(cleaned.contains("alice"))
        assertTrue(cleaned.contains("/Users/<USER>"))

        val fields = RotatingNativeLogStore.sanitizeFields(
            mapOf("apiKey" to "raw_api_key", "status" to 500)
        )
        assertEquals("***REDACTED***", fields?.getString("apiKey"))
        assertEquals(500, fields?.getInt("status"))
    }

    @Test
    fun rotatesArchivesReadsInReverseOrderAndClearsAllFiles() {
        val dir = tempFolder.newFolder("native-logs")
        var tick = 1_700_000_000_000L
        val store = RotatingNativeLogStore(
            logDir = dir,
            maxBytes = 2048L,
            maxFiles = 2,
            nowProvider = {
                tick += 100L
                tick
            }
        )

        for (i in 1..40) {
            store.append(
                level = if (i % 5 == 0) "error" else "info",
                category = "rearscreen",
                message = "Native 事件 #$i " + "A".repeat(120),
                fields = mapOf("seq" to i)
            )
        }
        store.flush()

        assertTrue(File(dir, "native-android.jsonl").exists())
        assertTrue(File(dir, "native-android.1.jsonl").exists())

        val entries = store.readRecentEntries(limit = 50)
        assertTrue(entries.size > 20)
        assertTrue((entries.first()["message"] as String).contains("Native 事件 #40"))

        store.clear()
        assertFalse(File(dir, "native-android.jsonl").exists())
        assertFalse(File(dir, "native-android.1.jsonl").exists())
    }
}
