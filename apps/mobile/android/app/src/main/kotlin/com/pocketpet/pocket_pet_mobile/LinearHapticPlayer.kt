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

    private data class HapticWaveform(
        val timings: LongArray,
        val amplitudes: IntArray,
    )

    private val presetWaveforms: Map<String, HapticWaveform> = mapOf(
        // 基础轻触：清脆有感，不再发虚
        "pet_tap" to HapticWaveform(
            longArrayOf(0, 16),
            intArrayOf(0, 175),
        ),
        // 连击分档触感：T2 → T5 随连击数逐级增强振幅与节拍
        "combo_tick_t2" to HapticWaveform(
            longArrayOf(0, 20),
            intArrayOf(0, 205),
        ),
        "combo_tick_t3" to HapticWaveform(
            longArrayOf(0, 24),
            intArrayOf(0, 230),
        ),
        "combo_tick_t4" to HapticWaveform(
            longArrayOf(0, 16, 26, 24),
            intArrayOf(0, 210, 0, 245),
        ),
        "combo_tick_t5" to HapticWaveform(
            longArrayOf(0, 18, 22, 28),
            intArrayOf(0, 230, 0, 255),
        ),
        // 里程碑与照料反馈：峰值振幅拉足，层次清晰
        "pet_combo" to HapticWaveform(
            longArrayOf(0, 18, 46, 26),
            intArrayOf(0, 210, 0, 245),
        ),
        "care_feed" to HapticWaveform(
            longArrayOf(0, 16, 75, 24),
            intArrayOf(0, 170, 0, 215),
        ),
        "care_clean" to HapticWaveform(
            longArrayOf(0, 14, 42, 18),
            intArrayOf(0, 165, 0, 195),
        ),
        "coin_drop" to HapticWaveform(
            longArrayOf(0, 14, 38, 18, 38, 26),
            intArrayOf(0, 195, 0, 225, 0, 250),
        ),
        "hold_25" to HapticWaveform(
            longArrayOf(0, 12),
            intArrayOf(0, 150),
        ),
        "hold_tick_light" to HapticWaveform(
            longArrayOf(0, 12),
            intArrayOf(0, 150),
        ),
        "hold_50" to HapticWaveform(
            longArrayOf(0, 18),
            intArrayOf(0, 190),
        ),
        "hold_tick_medium" to HapticWaveform(
            longArrayOf(0, 18),
            intArrayOf(0, 190),
        ),
        "hold_75" to HapticWaveform(
            longArrayOf(0, 24),
            intArrayOf(0, 225),
        ),
        "hold_tick_strong" to HapticWaveform(
            longArrayOf(0, 24),
            intArrayOf(0, 225),
        ),
        "hold_confirm" to HapticWaveform(
            longArrayOf(0, 30, 65, 24),
            intArrayOf(0, 245, 0, 220),
        ),
        "decision_deny" to HapticWaveform(
            longArrayOf(0, 20, 90, 14),
            intArrayOf(0, 200, 0, 160),
        ),
        "sick_shiver" to HapticWaveform(
            longArrayOf(0, 12, 75, 12),
            intArrayOf(0, 140, 0, 140),
        ),
        "level_up" to HapticWaveform(
            longArrayOf(0, 16, 44, 22, 44, 28, 56, 36),
            intArrayOf(0, 190, 0, 215, 0, 240, 0, 255),
        ),
    )

    /** 同时兼容 Dart 驼峰名（comboTickT2）与背屏下划线名（combo_tick_t2） */
    private fun normalizePatternKey(key: String): String {
        val sb = StringBuilder(key.length + 4)
        for (i in key.indices) {
            val ch = key[i]
            if (ch.isUpperCase() && i > 0 && key[i - 1] != '_') {
                sb.append('_')
            }
            sb.append(ch.lowercaseChar())
        }
        return sb.toString()
    }

    fun hasPreset(key: String): Boolean = presetWaveforms.containsKey(normalizePatternKey(key))

    fun playPreset(context: Context, key: String): Boolean {
        val waveform = presetWaveforms[normalizePatternKey(key)]
            ?: presetWaveforms.getValue("pet_tap")
        return playWaveform(context, waveform.timings, waveform.amplitudes)
    }

    fun playTimelineMs(context: Context, timelineMs: List<Int>): Boolean {
        if (timelineMs.isEmpty()) return false
        // VibrationEffect.createWaveform 约定首位为初始延时（0ms），其后交替为振/停时长
        val timings = LongArray(timelineMs.size + 1)
        timings[0] = 0L
        for (i in timelineMs.indices) {
            timings[i + 1] = timelineMs[i].coerceAtLeast(1).toLong()
        }
        val amplitudes = IntArray(timings.size) { index ->
            if (index == 0 || index % 2 == 0) {
                0
            } else {
                val ms = timings[index].toInt()
                (115 + ms * 7).coerceIn(135, 255)
            }
        }
        return playWaveform(context, timings, amplitudes)
    }

    private fun playWaveform(
        context: Context,
        timings: LongArray,
        amplitudes: IntArray,
    ): Boolean {
        val vibrator = resolveVibrator(context) ?: return false
        if (!vibrator.hasVibrator()) return false

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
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
