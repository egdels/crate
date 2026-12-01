// Copyright (C) 2026 Christian Kierdorf
// SPDX-License-Identifier: GPL-3.0-or-later

package de.schliweb.crate.playback

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import de.schliweb.crate.core.PeakLimiter
import java.nio.ByteBuffer

/**
 * The loudness stage: multiplies the decoded 16-bit samples by the
 * current track's gain before they reach the audio track, separate from
 * the system volume. `player.volume` would only attenuate; Sound Check
 * also turns quiet tracks up. A measured gain may lift a file's peak
 * over full scale by `ReplayGain.LIMITER_REACH`; the [PeakLimiter] takes
 * that back around the loudest samples and passes everything else as it
 * is, 5 ms late. Every sample goes through it, at any gain: a path
 * around it would be 5 ms ahead, and a change of gain between two files
 * would skip or repeat that much. Other sample formats pass through
 * untouched (the processor reports itself inactive for them), so an odd
 * file still plays, only unlevelled.
 */
@UnstableApi
class GainProcessor : BaseAudioProcessor() {
    /** Linear factor; 1 leaves the audio as is. Set from the player thread,
     *  read on the audio thread. */
    @Volatile
    var factor: Float = 1f

    private var limiter: PeakLimiter? = null
    private var limiterRate = 0
    private var scratch = FloatArray(0)

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat =
        if (inputAudioFormat.encoding == C.ENCODING_PCM_16BIT) inputAudioFormat else AudioProcessor.AudioFormat.NOT_SET

    /** A new stream, or a seek: nothing of the old sound may come out. */
    override fun onFlush() {
        val format = inputAudioFormat
        val current = limiter
        if (format.encoding != C.ENCODING_PCM_16BIT) {
            limiter = null
        } else if (current == null || current.channels != format.channelCount || limiterRate != format.sampleRate) {
            limiter = PeakLimiter(format.sampleRate, format.channelCount, FULL_SCALE)
            limiterRate = format.sampleRate
        } else {
            current.reset()
        }
    }

    override fun onReset() {
        limiter = null
        scratch = FloatArray(0)
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        // The pipeline also queues an empty buffer, the shared EMPTY_BUFFER,
        // and replaceOutputBuffer(0) hands that same object back: copying
        // it into itself threw and stopped playback of every untagged
        // file in 0.6.0. Nothing to do, nothing to output.
        val limiter = limiter
        val channels = limiter?.channels ?: 1
        val samples = inputBuffer.remaining() / 2
        val frames = samples / channels
        if (frames == 0) {
            // Less than a frame cannot be played; drop it rather than loop forever.
            inputBuffer.position(inputBuffer.limit())
            return
        }
        val count = frames * channels
        if (scratch.size < count) scratch = FloatArray(count)
        val f = factor
        for (i in 0 until count) scratch[i] = inputBuffer.short * f
        inputBuffer.position(inputBuffer.limit())
        limiter?.process(scratch, 0, frames)
        write(count)
    }

    /** The limiter still holds the stream's last 5 ms. */
    override fun onQueueEndOfStream() {
        val limiter = limiter ?: return
        val count = limiter.delay * limiter.channels
        if (scratch.size < count) scratch = FloatArray(count)
        scratch.fill(0f, 0, count)
        limiter.process(scratch, 0, limiter.delay)
        write(count)
    }

    private fun write(count: Int) {
        val out = replaceOutputBuffer(count * 2)
        for (i in 0 until count) out.putShort(scratch[i].toInt().coerceIn(-32768, 32767).toShort())
        out.flip()
    }

    private companion object {
        /** The most negative sample: a file that reaches it at unity
         *  gain is not to be touched. The one step a positive sample
         *  could pass 32767 by is cut off in [write]. */
        const val FULL_SCALE = 32_768f
    }
}
