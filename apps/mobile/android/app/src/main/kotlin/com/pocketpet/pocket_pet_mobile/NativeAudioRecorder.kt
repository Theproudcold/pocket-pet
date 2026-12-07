package com.pocketpet.pocket_pet_mobile

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.concurrent.thread
import kotlin.math.max

/**
 * 极薄 Android 16kHz 单声道 16-bit PCM 录音器（零第三方语音依赖）。
 * 采集标准 WAV 字节交由 Flutter 层 Sherpa-ONNX 离线推理或自定义 OpenAI 兼容 STT 转写。
 */
class NativeAudioRecorder {

    data class StopResult(
        val ok: Boolean,
        val cancelled: Boolean = false,
        val wavBytes: ByteArray? = null,
        val durationMs: Int = 0,
        val sampleRate: Int = SAMPLE_RATE,
        val errorCode: String? = null,
        val message: String? = null
    )

    private val lock = Any()
    private var audioRecord: AudioRecord? = null
    private var workerThread: Thread? = null
    private var pcmBuffer: ByteArrayOutputStream? = null

    @Volatile
    private var recording = false

    @Volatile
    private var maxPcmBytes = SAMPLE_RATE * BYTES_PER_SAMPLE * DEFAULT_MAX_DURATION_SEC

    @SuppressLint("MissingPermission")
    fun start(maxDurationSec: Int = DEFAULT_MAX_DURATION_SEC): Pair<Boolean, String?> {
        val safeSec = maxDurationSec.coerceIn(1, MAX_ALLOWED_DURATION_SEC)
        synchronized(lock) {
            if (recording) {
                return Pair(false, "正在录音中，请先完成或取消当前收音。")
            }
            val minBuf = AudioRecord.getMinBufferSize(
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            )
            if (minBuf == AudioRecord.ERROR || minBuf == AudioRecord.ERROR_BAD_VALUE) {
                return Pair(false, "当前设备不支持 16kHz 单声道麦克风采音。")
            }
            val bufferSize = max(minBuf * 2, SAMPLE_RATE / 5 * BYTES_PER_SAMPLE)
            val recorder = AudioRecord(
                MediaRecorder.AudioSource.MIC,
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufferSize
            )
            if (recorder.state != AudioRecord.STATE_INITIALIZED) {
                runCatching { recorder.release() }
                return Pair(false, "初始化麦克风失败，请检查系统录音权限或占用状态。")
            }

            val stream = ByteArrayOutputStream(bufferSize * 4)
            maxPcmBytes = SAMPLE_RATE * BYTES_PER_SAMPLE * safeSec
            pcmBuffer = stream
            audioRecord = recorder
            recording = true

            try {
                recorder.startRecording()
            } catch (_: Exception) {
                recording = false
                audioRecord = null
                pcmBuffer = null
                runCatching { recorder.release() }
                return Pair(false, "启动麦克风采音失败，请检查系统权限。")
            }

            workerThread = thread(start = true, name = "PocketPetAudioRec") {
                val chunk = ByteArray(bufferSize)
                while (recording) {
                    val read = try {
                        recorder.read(chunk, 0, chunk.size)
                    } catch (_: Exception) {
                        -1
                    }
                    if (read <= 0) {
                        if (read < 0) break
                        continue
                    }
                    synchronized(lock) {
                        val activeStream = pcmBuffer ?: return@synchronized
                        val remaining = maxPcmBytes - activeStream.size()
                        if (remaining <= 0) {
                            recording = false
                        } else {
                            val toWrite = minOf(read, remaining)
                            activeStream.write(chunk, 0, toWrite)
                            if (activeStream.size() >= maxPcmBytes) {
                                recording = false
                            }
                        }
                    }
                }
            }
            return Pair(true, null)
        }
    }

    fun stop(cancel: Boolean = false): StopResult {
        val threadToJoin: Thread?
        val recorderToRelease: AudioRecord?
        val capturedPcm: ByteArray

        synchronized(lock) {
            recording = false
            threadToJoin = workerThread
            workerThread = null
            recorderToRelease = audioRecord
            audioRecord = null

            runCatching { recorderToRelease?.stop() }
            capturedPcm = if (cancel) ByteArray(0) else (pcmBuffer?.toByteArray() ?: ByteArray(0))
            pcmBuffer = null
        }

        runCatching { threadToJoin?.join(800) }
        runCatching { recorderToRelease?.release() }

        if (cancel) {
            return StopResult(ok = true, cancelled = true)
        }
        if (capturedPcm.isEmpty()) {
            return StopResult(
                ok = false,
                errorCode = "empty",
                message = "未采集到有效音频，请检查麦克风权限后重试。"
            )
        }

        val wavBytes = encodePcm16ToWav(capturedPcm, SAMPLE_RATE)
        val durationMs = ((capturedPcm.size.toLong() * 1000L) / (SAMPLE_RATE * BYTES_PER_SAMPLE)).toInt()
        return StopResult(
            ok = true,
            cancelled = false,
            wavBytes = wavBytes,
            durationMs = durationMs,
            sampleRate = SAMPLE_RATE
        )
    }

    fun release() {
        stop(cancel = true)
    }

    companion object {
        const val SAMPLE_RATE = 16000
        const val CHANNELS = 1
        const val BITS_PER_SAMPLE = 16
        const val BYTES_PER_SAMPLE = 2
        const val DEFAULT_MAX_DURATION_SEC = 15
        const val MAX_ALLOWED_DURATION_SEC = 30

        /** 为 16-bit 单声道 PCM 裸数据封装标准 44 字节 RIFF/WAVE 头 */
        fun encodePcm16ToWav(pcm: ByteArray, sampleRate: Int = SAMPLE_RATE): ByteArray {
            val dataSize = pcm.size
            val byteRate = sampleRate * CHANNELS * BYTES_PER_SAMPLE
            val blockAlign = CHANNELS * BYTES_PER_SAMPLE
            val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
                put('R'.code.toByte())
                put('I'.code.toByte())
                put('F'.code.toByte())
                put('F'.code.toByte())
                putInt(36 + dataSize)
                put('W'.code.toByte())
                put('A'.code.toByte())
                put('V'.code.toByte())
                put('E'.code.toByte())
                put('f'.code.toByte())
                put('m'.code.toByte())
                put('t'.code.toByte())
                put(' '.code.toByte())
                putInt(16) // PCM fmt chunk size
                putShort(1.toShort()) // AudioFormat = PCM
                putShort(CHANNELS.toShort())
                putInt(sampleRate)
                putInt(byteRate)
                putShort(blockAlign.toShort())
                putShort(BITS_PER_SAMPLE.toShort())
                put('d'.code.toByte())
                put('a'.code.toByte())
                put('t'.code.toByte())
                put('a'.code.toByte())
                putInt(dataSize)
            }.array()

            val out = ByteArray(44 + dataSize)
            System.arraycopy(header, 0, out, 0, 44)
            if (dataSize > 0) {
                System.arraycopy(pcm, 0, out, 44, dataSize)
            }
            return out
        }
    }
}
