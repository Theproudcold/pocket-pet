package com.pocketpet.pocket_pet_mobile

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.SoundPool
import android.util.Log

/**
 * Android 极薄窑瓷微声播放器（基于原生 SoundPool，零第三方音频插件）。
 *
 * 直接从 Flutter 打包后的 `flutter_assets/assets/sounds/sfx_<key>.wav` 懒加载并缓存，
 * 支持最多 6 路柔和叠音；当 `respectSilentMode == true` 时严格遵循系统静音/震动模式。
 */
class CeramicSoundPlayer(private val appContext: Context) {

    private val lock = Any()
    private var soundPool: SoundPool? = null
    private val sampleIds = HashMap<String, Int>()
    private val loadedIds = HashSet<Int>()
    private val pendingPlay = HashMap<Int, Float>()
    private var released = false

    private fun ensurePool(): SoundPool? {
        if (released) return null
        soundPool?.let { return it }

        // 使用 USAGE_GAME + CONTENT_TYPE_SONIFICATION 走媒体流（STREAM_MUSIC）：
        // 1. 不抢占音频焦点，不打断用户正在播放的音乐/播客；
        // 2. 避免 HyperOS 震动/勿扰模式下强制静音 STREAM_SYSTEM 导致关闭「跟随系统静音」或设置页试听时无声；
        // 3. 系统静音/震动联动由 play() 中的 respectSilentMode 显式控制。
        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_GAME)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        val pool = SoundPool.Builder()
            .setMaxStreams(MAX_STREAMS)
            .setAudioAttributes(attrs)
            .build()

        pool.setOnLoadCompleteListener { sp, sampleId, status ->
            val pendingVol: Float?
            synchronized(lock) {
                if (released || status != 0) {
                    pendingPlay.remove(sampleId)
                    return@setOnLoadCompleteListener
                }
                loadedIds.add(sampleId)
                pendingVol = pendingPlay.remove(sampleId)
            }
            if (pendingVol != null) {
                sp.play(sampleId, pendingVol, pendingVol, 1, 0, 1.0f)
            }
        }

        soundPool = pool
        return pool
    }

    /** 检查当前系统响铃模式是否允许发声（静音 / 仅震动时静默跳过） */
    private fun isSilencedBySystem(): Boolean {
        val audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return false
        return audioManager.ringerMode != AudioManager.RINGER_MODE_NORMAL
    }

    /** 校验语义键仅含安全字符，防止非法路径拼接 */
    private fun sanitizeKey(rawKey: String): String? {
        if (rawKey.isEmpty() || rawKey.length > 48) return null
        for (ch in rawKey) {
            if (!ch.isLetterOrDigit() && ch != '_') return null
        }
        return rawKey
    }

    fun preload(cueKeys: List<String>) {
        synchronized(lock) {
            val pool = ensurePool() ?: return
            for (rawKey in cueKeys) {
                val key = sanitizeKey(rawKey) ?: continue
                if (sampleIds.containsKey(key)) continue
                loadAssetLocked(pool, key)
            }
        }
    }

    fun play(cueKey: String, volume: Float, respectSilentMode: Boolean): Boolean {
        if (respectSilentMode && isSilencedBySystem()) {
            return false
        }
        val key = sanitizeKey(cueKey) ?: return false
        val gain = volume.coerceIn(0.0f, 1.0f)
        if (gain <= 0.001f) return false

        val pool: SoundPool
        val readySampleId: Int?
        synchronized(lock) {
            pool = ensurePool() ?: return false
            val existing = sampleIds[key]
            if (existing != null) {
                if (loadedIds.contains(existing)) {
                    readySampleId = existing
                } else {
                    pendingPlay[existing] = gain
                    readySampleId = null
                }
            } else {
                val loadedId = loadAssetLocked(pool, key) ?: return false
                pendingPlay[loadedId] = gain
                readySampleId = null
            }
        }

        if (readySampleId != null) {
            pool.play(readySampleId, gain, gain, 1, 0, 1.0f)
        }
        return true
    }

    private fun loadAssetLocked(pool: SoundPool, key: String): Int? {
        val assetPath = "flutter_assets/assets/sounds/sfx_$key.wav"
        return try {
            appContext.assets.openFd(assetPath).use { afd ->
                val id = pool.load(afd, 1)
                if (id > 0) {
                    sampleIds[key] = id
                    id
                } else {
                    null
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to load sound asset: $assetPath", e)
            NativeFileLogger.warn("sound", "加载音效资产失败", mapOf("asset" to assetPath), e)
            null
        }
    }

    fun release() {
        synchronized(lock) {
            released = true
            pendingPlay.clear()
            loadedIds.clear()
            sampleIds.clear()
            soundPool?.release()
            soundPool = null
        }
    }

    companion object {
        private const val TAG = "CeramicSoundPlayer"
        private const val MAX_STREAMS = 6
    }
}
