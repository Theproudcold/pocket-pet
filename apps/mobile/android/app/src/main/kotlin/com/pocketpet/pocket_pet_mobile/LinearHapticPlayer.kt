package com.pocketpet.pocket_pet_mobile

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

/**
 * Android 线性马达多拍触觉波形播放器。
 * 同时供主屏 Flutter HapticDirector 与小米背屏 ContentProvider 触控反馈调用。
 */
object LinearHapticPlayer {

    private val presetTimelines: Map<String, LongArray> = mapOf(
        "pet_tap" to longArrayOf(0, 12),
        "pet_combo" to longArrayOf(0, 10, 55, 14),
        "care_feed" to longArrayOf(0, 14, 80, 22),
        "care_clean" to longArrayOf(0, 10, 45, 12),
        "coin_drop" to longArrayOf(0, 8, 42, 8, 42, 12),
        "hold_25" to longArrayOf(0, 8),
        "hold_50" to longArrayOf(0, 14),
        "hold_75" to longArrayOf(0, 20),
        "hold_confirm" to longArrayOf(0, 28, 70, 20),
        "decision_deny" to longArrayOf(0, 18, 95, 10),
        "sick_shiver" to longArrayOf(0, 10, 75, 10),
        "level_up" to longArrayOf(0, 10, 50, 14, 50, 20, 65, 28)
    )

    fun playPreset(context: Context, key: String): Boolean {
        val normalized = key.lowercase()
        val timings = presetTimelines[normalized] ?: longArrayOf(0, 12)
        return playTimings(context, timings)
    }

    fun playTimelineMs(context: Context, timelineMs: List<Int>): Boolean {
        if (timelineMs.isEmpty()) return false
        // VibrationEffect.createWaveform 约定首位为初始延时（0ms），其后交替为振/停时长
        val timings = LongArray(timelineMs.size + 1)
        timings[0] = 0L
        for (i in timelineMs.indices) {
            timings[i + 1] = timelineMs[i].coerceAtLeast(1).toLong()
        }
        return playTimings(context, timings)
    }

    private fun playTimings(context: Context, timings: LongArray): Boolean {
        val vibrator = resolveVibrator(context) ?: return false
        if (!vibrator.hasVibrator()) return false

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val amplitudes = IntArray(timings.size) { index ->
                if (index == 0 || index % 2 == 0) {
                    0
                } else {
                    // 按单拍毫秒长度线性映射温和振幅（避免生硬刺手）
                    val ms = timings[index].toInt()
                    (70 + ms * 6).coerceIn(70, 235)
                }
            }
            val effect = if (vibrator.hasAmplitudeControl()) {
                VibrationEffect.createWaveform(timings, amplitudes, -1)
            } else {
                VibrationEffect.createWaveform(timings, -1)
            }
            vibrator.vibrate(effect)
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(timings, -1)
        }
        return true
    }

    private fun resolveVibrator(context: Context): Vibrator? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            manager?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }
}
