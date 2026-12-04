package com.pocketpet.pocket_pet_mobile

import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * 原生加密凭据存储键值介质抽象（便于 JVM 单元测试注入内存替代 SharedPreferences）。
 */
internal interface VaultBackingStore {
    fun get(key: String): String?
    fun put(key: String, value: String)
    fun remove(key: String)
}

/**
 * 对称加解密引擎抽象（Android 真机走 Keystore AES-256-GCM，JVM 单测可注入标准 JDK SecretKey）。
 */
internal interface VaultCryptoEngine {
    fun encrypt(plaintext: ByteArray): Pair<ByteArray, ByteArray>?
    fun decrypt(iv: ByteArray, ciphertext: ByteArray): ByteArray?
}

/**
 * 基于 AES/GCM/NoPadding（128-bit 认证标签 + 系统随机 IV）的加解密实现。
 *
 * 兼容 AndroidKeyStore（禁止在 ENCRYPT_MODE 手动传 GCMParameterSpec，须由 Cipher 生成随机 IV）
 * 与标准 JDK SunJCE。任何加解密或认证标签校验异常均返回 null，绝不外泄明文或堆栈。
 */
internal class AesGcmSecretKeyCrypto(
    private val secretKeyProvider: () -> SecretKey?
) : VaultCryptoEngine {

    override fun encrypt(plaintext: ByteArray): Pair<ByteArray, ByteArray>? {
        return try {
            val secretKey = secretKeyProvider() ?: return null
            val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, secretKey)
            val iv = cipher.iv
            if (iv == null || iv.isEmpty()) return null
            val ciphertext = cipher.doFinal(plaintext)
            if (ciphertext == null || ciphertext.isEmpty()) return null
            Pair(iv, ciphertext)
        } catch (_: Exception) {
            null
        }
    }

    override fun decrypt(iv: ByteArray, ciphertext: ByteArray): ByteArray? {
        if (iv.size !in 8..32 || ciphertext.size < 16) return null
        return try {
            val secretKey = secretKeyProvider() ?: return null
            val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
            val spec = GCMParameterSpec(GCM_TAG_BITS, iv)
            cipher.init(Cipher.DECRYPT_MODE, secretKey, spec)
            cipher.doFinal(ciphertext)
        } catch (_: Exception) {
            null
        }
    }

    private companion object {
        const val AES_GCM_TRANSFORMATION = "AES/GCM/NoPadding"
        const val GCM_TAG_BITS = 128
    }
}

/**
 * 凭据密文信封读写与旧明文迁移客户端（v1:<hex(iv)>:<hex(ciphertext+tag)>）。
 *
 * 严格使用纯 Kotlin 十六进制编码，不依赖 android.util.Base64 或 API 26 java.util.Base64，
 * 保证无 Robolectric 的纯 JVM 单元测试可直接运行真实加密往返验证。
 */
internal class VaultClient(
    private val store: VaultBackingStore,
    private val crypto: VaultCryptoEngine
) {

    fun read(key: String): String? {
        if (!SecureVaultStore.isSafeSecretKey(key)) return null
        val raw = store.get(key) ?: return null
        val parts = raw.split(':')
        if (parts.size != 3 || parts[0] != ENVELOPE_VERSION) return null
        val iv = SecureVaultStore.hexToBytes(parts[1]) ?: return null
        val ciphertext = SecureVaultStore.hexToBytes(parts[2]) ?: return null
        val plainBytes = crypto.decrypt(iv, ciphertext) ?: return null
        return String(plainBytes, Charsets.UTF_8)
    }

    fun write(key: String, value: String): Boolean {
        if (!SecureVaultStore.isSafeSecretKey(key)) return false
        if (value.isEmpty()) {
            store.remove(key)
            return true
        }
        val plainBytes = value.toByteArray(Charsets.UTF_8)
        val encrypted = crypto.encrypt(plainBytes) ?: return false
        val (iv, ciphertext) = encrypted
        val envelope =
            "$ENVELOPE_VERSION:${SecureVaultStore.bytesToHex(iv)}:${SecureVaultStore.bytesToHex(ciphertext)}"
        store.put(key, envelope)
        return true
    }

    fun delete(key: String): Boolean {
        if (!SecureVaultStore.isSafeSecretKey(key)) return false
        store.remove(key)
        return true
    }

    /**
     * 优先从加密仓读取；若尚无密文且存在历史明文，则自动加密迁移并触发清理回调。
     */
    fun migrateLegacyPlaintextIfNeeded(
        key: String,
        readLegacy: () -> String?,
        clearLegacy: () -> Unit
    ): String? {
        if (!SecureVaultStore.isSafeSecretKey(key)) return null
        val existing = read(key)
        if (!existing.isNullOrEmpty()) return existing
        val legacy = readLegacy()
        if (legacy.isNullOrEmpty()) return existing
        if (write(key, legacy)) {
            clearLegacy()
        }
        return legacy
    }

    private companion object {
        const val ENVELOPE_VERSION = "v1"
    }
}

/**
 * Android 原生安全凭据仓（零第三方库，基于 AndroidKeyStore AES-256-GCM 与私有 SharedPreferences）。
 */
object SecureVaultStore {

    private const val PREFS_VAULT = "pocket_pet_secure_vault"
    private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
    private const val KEY_ALIAS = "pocket_pet_vault_aes256_v1"
    private val HEX_DIGITS = "0123456789abcdef".toCharArray()
    private val lock = Any()

    /** 校验凭据键名仅含 ASCII 小写字母、数字、下划线、点与连字符，且禁止路径回溯序列 `..` */
    internal fun isSafeSecretKey(key: String): Boolean {
        if (key.isEmpty() || key.length > 64 || key.contains("..")) return false
        return key.all { ch ->
            ch in 'a'..'z' || ch in '0'..'9' || ch == '_' || ch == '.' || ch == '-'
        }
    }

    internal fun bytesToHex(bytes: ByteArray): String {
        val out = CharArray(bytes.size * 2)
        for (i in bytes.indices) {
            val v = bytes[i].toInt() and 0xFF
            out[i * 2] = HEX_DIGITS[v ushr 4]
            out[i * 2 + 1] = HEX_DIGITS[v and 0x0F]
        }
        return String(out)
    }

    internal fun hexToBytes(hex: String): ByteArray? {
        if (hex.isEmpty() || hex.length % 2 != 0) return null
        val len = hex.length / 2
        val out = ByteArray(len)
        for (i in 0 until len) {
            val hi = Character.digit(hex[i * 2], 16)
            val lo = Character.digit(hex[i * 2 + 1], 16)
            if (hi < 0 || lo < 0) return null
            out[i] = ((hi shl 4) or lo).toByte()
        }
        return out
    }

    private class SharedPreferencesBackingStore(context: Context) : VaultBackingStore {
        private val prefs = context.applicationContext.getSharedPreferences(
            PREFS_VAULT,
            Context.MODE_PRIVATE
        )

        override fun get(key: String): String? = prefs.getString(key, null)

        override fun put(key: String, value: String) {
            prefs.edit().putString(key, value).commit()
        }

        override fun remove(key: String) {
            prefs.edit().remove(key).commit()
        }
    }

    private fun getOrCreateSecretKey(): SecretKey? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return null
        return try {
            val keyStore = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
            val existing = keyStore.getKey(KEY_ALIAS, null) as? SecretKey
            if (existing != null) return existing

            val keyGenerator = KeyGenerator.getInstance(
                KeyProperties.KEY_ALGORITHM_AES,
                KEYSTORE_PROVIDER
            )
            val spec = KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setRandomizedEncryptionRequired(true)
                .build()
            keyGenerator.init(spec)
            keyGenerator.generateKey()
        } catch (e: Exception) {
            NativeFileLogger.warn(
                "security",
                "获取或创建 AndroidKeyStore 主密钥失败",
                mapOf("error" to (e.javaClass.simpleName))
            )
            null
        }
    }

    private fun clientFor(context: Context): VaultClient {
        val store = SharedPreferencesBackingStore(context)
        val crypto = AesGcmSecretKeyCrypto { getOrCreateSecretKey() }
        return VaultClient(store, crypto)
    }

    /** 读取已加密存储的敏感凭据（未命中、键非法或损坏时返回 null） */
    fun read(context: Context, key: String): String? {
        synchronized(lock) {
            return clientFor(context).read(key)
        }
    }

    /** 加密写入敏感凭据（空串等价删除；失败返回 false，绝不回退明文写入） */
    fun write(context: Context, key: String, value: String): Boolean {
        synchronized(lock) {
            return clientFor(context).write(key, value)
        }
    }

    /** 删除指定键的加密凭据（项不存在也返回 true） */
    fun delete(context: Context, key: String): Boolean {
        synchronized(lock) {
            return clientFor(context).delete(key)
        }
    }

    /**
     * 为息屏直回/手环原生动作读取桥接 Bearer Token，并在命中旧明文 SharedPreferences 时自动加密迁出与擦除。
     */
    fun readOrMigrateLegacyBridgeToken(context: Context): String? {
        val appContext = context.applicationContext
        val legacyPrefs = appContext.getSharedPreferences(
            PocketPetContentProvider.PREFS_BRIDGE,
            Context.MODE_PRIVATE
        )
        synchronized(lock) {
            return clientFor(appContext).migrateLegacyPlaintextIfNeeded(
                key = PocketPetContentProvider.KEY_BEARER_TOKEN,
                readLegacy = {
                    legacyPrefs.getString(PocketPetContentProvider.KEY_BEARER_TOKEN, null)
                },
                clearLegacy = {
                    legacyPrefs.edit()
                        .remove(PocketPetContentProvider.KEY_BEARER_TOKEN)
                        .commit()
                }
            )
        }
    }
}
