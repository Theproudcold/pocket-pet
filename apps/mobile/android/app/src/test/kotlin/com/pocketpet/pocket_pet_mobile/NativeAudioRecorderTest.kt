package com.pocketpet.pocket_pet_mobile

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder

class NativeAudioRecorderTest {

    @Test
    fun encodePcm16ToWavProducesValid16kMonoHeaderAndPayload() {
        val pcm = byteArrayOf(0x01, 0x00, 0xFF.toByte(), 0x7F, 0x00, 0x80.toByte())
        val wav = NativeAudioRecorder.encodePcm16ToWav(pcm, sampleRate = 16000)

        assertEquals(44 + pcm.size, wav.size)
        assertEquals("RIFF", String(wav, 0, 4, Charsets.US_ASCII))
        assertEquals("WAVE", String(wav, 8, 4, Charsets.US_ASCII))
        assertEquals("fmt ", String(wav, 12, 4, Charsets.US_ASCII))
        assertEquals("data", String(wav, 36, 4, Charsets.US_ASCII))

        val buf = ByteBuffer.wrap(wav).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(36 + pcm.size, buf.getInt(4))
        assertEquals(16, buf.getInt(16)) // fmt chunk size
        assertEquals(1.toShort(), buf.getShort(20)) // AudioFormat = PCM
        assertEquals(1.toShort(), buf.getShort(22)) // NumChannels = 1
        assertEquals(16000, buf.getInt(24)) // SampleRate = 16000
        assertEquals(32000, buf.getInt(28)) // ByteRate = 16000 * 1 * 2
        assertEquals(2.toShort(), buf.getShort(32)) // BlockAlign = 2
        assertEquals(16.toShort(), buf.getShort(34)) // BitsPerSample = 16
        assertEquals(pcm.size, buf.getInt(40)) // data chunk size

        assertArrayEquals(pcm, wav.copyOfRange(44, wav.size))
    }

    @Test
    fun encodePcm16ToWavHandlesEmptyPayload() {
        val wav = NativeAudioRecorder.encodePcm16ToWav(ByteArray(0), sampleRate = 16000)
        assertEquals(44, wav.size)
        val buf = ByteBuffer.wrap(wav).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(36, buf.getInt(4))
        assertEquals(0, buf.getInt(40))
    }
}
