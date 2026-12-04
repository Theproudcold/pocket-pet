package com.pocketpet.pocket_pet_mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

class SecureVaultStoreTest {

    private class InMemoryBackingStore : VaultBackingStore {
        val map = mutableMapOf<String, String>()

        override fun get(key: String): String? = map[key]

        override fun put(key: String, value: String) {
            map[key] = value
        }

        override fun remove(key: String) {
            map.remove(key)
        }
    }

    private fun generateAes256Key(): SecretKey {
        val generator = KeyGenerator.getInstance("AES")
        generator.init(256)
        return generator.generateKey()
    }

    private fun createTestClient(): Pair<VaultClient, InMemoryBackingStore> {
        val key = generateAes256Key()
        val store = InMemoryBackingStore()
        val crypto = AesGcmSecretKeyCrypto { key }
        return Pair(VaultClient(store, crypto), store)
    }

    @Test
    fun encryptsAndDecryptsUtf8SecretsIncludingCjkAndSymbols() {
        val (client, store) = createTestClient()
        val bridgeToken = "pp_tok_9a8b7c+/=中文调试"
        val apiKey = "sk-proj-test-!@#\$%^&*()_+-=瓷白密钥"

        assertTrue(client.write("bridge_bearer_token", bridgeToken))
        assertTrue(client.write("ai_model_api_key", apiKey))

        val storedToken = store.get("bridge_bearer_token")
        val storedKey = store.get("ai_model_api_key")
        assertNotNull(storedToken)
        assertNotNull(storedKey)
        assertTrue(storedToken!!.startsWith("v1:"))
        assertFalse(storedToken.contains(bridgeToken))
        assertFalse(storedKey!!.contains(apiKey))

        assertEquals(bridgeToken, client.read("bridge_bearer_token"))
        assertEquals(apiKey, client.read("ai_model_api_key"))
    }

    @Test
    fun producesDistinctRandomIvAndCiphertextForIdenticalPlaintext() {
        val (client, store) = createTestClient()
        val secret = "same-secret-payload"

        assertTrue(client.write("bridge_bearer_token", secret))
        val firstEnvelope = store.get("bridge_bearer_token")!!

        assertTrue(client.write("bridge_bearer_token", secret))
        val secondEnvelope = store.get("bridge_bearer_token")!!

        assertNotEquals(firstEnvelope, secondEnvelope)
        assertEquals(secret, client.read("bridge_bearer_token"))
    }

    @Test
    fun returnsNullWhenCiphertextOrIvIsTampered() {
        val (client, store) = createTestClient()
        assertTrue(client.write("ai_model_api_key", "sk-sensitive-123456"))

        val envelope = store.get("ai_model_api_key")!!
        val parts = envelope.split(':')
        assertEquals(3, parts.size)

        val tamperedCt = parts[2].toCharArray().also { chars ->
            chars[0] = if (chars[0] == '0') '1' else '0'
        }.concatToString()
        store.put("ai_model_api_key", "${parts[0]}:${parts[1]}:$tamperedCt")
        assertNull(client.read("ai_model_api_key"))

        val tamperedIv = parts[1].toCharArray().also { chars ->
            chars[0] = if (chars[0] == 'a') 'b' else 'a'
        }.concatToString()
        store.put("ai_model_api_key", "${parts[0]}:$tamperedIv:${parts[2]}")
        assertNull(client.read("ai_model_api_key"))
    }

    @Test
    fun rejectsInvalidOrPathTraversalKeys() {
        val (client, _) = createTestClient()
        val badKeys = listOf("", "../escape", "UPPER_KEY", "has space", "a".repeat(65))

        for (bad in badKeys) {
            assertFalse(client.write(bad, "secret"))
            assertNull(client.read(bad))
            assertFalse(client.delete(bad))
        }
    }

    @Test
    fun emptyValueDeletesExistingSecret() {
        val (client, store) = createTestClient()
        assertTrue(client.write("bridge_bearer_token", "pp_tok_temp"))
        assertEquals("pp_tok_temp", client.read("bridge_bearer_token"))

        assertTrue(client.write("bridge_bearer_token", ""))
        assertNull(store.get("bridge_bearer_token"))
        assertNull(client.read("bridge_bearer_token"))
    }

    @Test
    fun migratesLegacyPlaintextAndClearsLegacyStore() {
        val (client, store) = createTestClient()
        var legacyToken: String? = "pp_legacy_plain_token"
        var clearedCount = 0

        val migrated = client.migrateLegacyPlaintextIfNeeded(
            key = "bridge_bearer_token",
            readLegacy = { legacyToken },
            clearLegacy = {
                legacyToken = null
                clearedCount++
            }
        )

        assertEquals("pp_legacy_plain_token", migrated)
        assertEquals(1, clearedCount)
        assertNull(legacyToken)
        assertNotNull(store.get("bridge_bearer_token"))
        assertEquals("pp_legacy_plain_token", client.read("bridge_bearer_token"))

        val secondRead = client.migrateLegacyPlaintextIfNeeded(
            key = "bridge_bearer_token",
            readLegacy = { error("应优先命中加密仓，不应再次回读已清理的明文库") },
            clearLegacy = { clearedCount++ }
        )
        assertEquals("pp_legacy_plain_token", secondRead)
        assertEquals(1, clearedCount)
    }
}
