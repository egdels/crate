// Copyright (C) 2026 Christian Kierdorf
// SPDX-License-Identifier: GPL-3.0-or-later

package de.schliweb.crate.playback

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class GainProcessorTest {
    private fun configured(): GainProcessor = GainProcessor().apply {
        configure(AudioProcessor.AudioFormat(44_100, 2, C.ENCODING_PCM_16BIT))
        flush()
    }

    private fun samples(vararg values: Int): ByteBuffer {
        val buffer = ByteBuffer.allocateDirect(values.size * 2).order(ByteOrder.nativeOrder())
        for (v in values) buffer.putShort(v.toShort())
        buffer.flip()
        return buffer
    }

    /** What comes out for the input, the limiter's 5 ms of delay (221
     *  frames of two channels here) taken off the front. */
    private fun GainProcessor.process(input: ByteBuffer): List<Int> {
        val all = mutableListOf<Int>()
        fun drain() { val out = output; while (out.remaining() >= 2) all += out.short.toInt() }
        queueInput(input); drain()
        queueEndOfStream(); drain()
        flush()
        assertTrue(all.take(DELAY).all { it == 0 })
        return all.drop(DELAY)
    }

    /** 0.6.0 threw "The source buffer is this buffer" here and stopped
     *  playback of every untagged file: the pipeline queues the shared
     *  empty buffer, and replaceOutputBuffer(0) returns that same object. */
    @Test
    fun emptyInputIsIgnoredAtUnityGain() {
        val processor = configured()
        processor.factor = 1f
        processor.queueInput(AudioProcessor.EMPTY_BUFFER)
        assertFalse(processor.output.hasRemaining())
        processor.queueInput(ByteBuffer.allocateDirect(0).order(ByteOrder.nativeOrder()))
        assertFalse(processor.output.hasRemaining())
    }

    @Test
    fun unityGainPassesSamplesThrough() {
        val processor = configured()
        processor.factor = 1f
        assertEquals(listOf(1000, -1000, 32767, -32768), processor.process(samples(1000, -1000, 32767, -32768)))
    }

    @Test
    fun gainScalesAndWhatPassesFullScaleIsHeldAtIt() {
        val processor = configured()
        processor.factor = 0.5f
        assertEquals(listOf(500, -500, 16383, -16384), processor.process(samples(1000, -1000, 32767, -32768)))
        processor.factor = 2f
        // The frame with 20000 needs the gain 32768/40000; the frame
        // before it is already turned down, a little less.
        val out = processor.process(samples(1000, 1000, 20000, -20000))
        assertEquals(listOf(32767, -32768), out.drop(2))
        assertTrue(out[0] in 1639..1999 && out[0] == out[1])
    }

    @Test
    fun theOutputIsAsLongAsTheInput() {
        val processor = configured()
        processor.factor = 1.3f
        val input = IntArray(2 * 5000) { if (it / 2 == 4000) 30000 else 12000 }
        val out = processor.process(samples(*input))
        assertEquals(input.size, out.size)
        assertTrue(out.all { it in -32768..32767 })
        // before the peak comes into sight the sample is the scaled one
        assertEquals((12000 * 1.3f).toInt(), out[2 * 300])
        // just before it the sound is turned down, and the peak is held
        assertTrue(out[2 * 3990] < (12000 * 1.3f).toInt())
        assertEquals(32767, out[2 * 4000])
    }

    @Test
    fun aSeekDropsWhatTheLimiterHeld() {
        val processor = configured()
        processor.factor = 1f
        processor.queueInput(samples(*IntArray(2 * 1000) { 5000 }))
        processor.output
        processor.flush()
        assertEquals(listOf(7, 7), processor.process(samples(7, 7)))
    }

    @Test
    fun otherFormatsPassUntouched() {
        val processor = GainProcessor()
        val float = processor.configure(AudioProcessor.AudioFormat(48_000, 2, C.ENCODING_PCM_FLOAT))
        assertEquals(AudioProcessor.AudioFormat.NOT_SET, float)
        assertFalse(processor.isActive)
        assertTrue(configured().isActive)
    }

    private companion object {
        const val DELAY = 221 * 2
    }
}
