// Copyright (C) 2026 Christian Kierdorf
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import Foundation
import Testing
@testable import CrateCore

@Suite struct LoudnessMeterTests {
    /// A sine at `dBFS` (peak), `seconds` long, stereo unless `channels`.
    private func sine(dBFS: Double, seconds: Double, sampleRate: Double, frequency: Double = 1000, channels: Int = 2) -> [[Float]] {
        let amplitude = pow(10, dBFS / 20)
        let frames = Int(seconds * sampleRate)
        let one = (0..<frames).map { Float(amplitude * sin(2 * .pi * frequency * Double($0) / sampleRate)) }
        return Array(repeating: one, count: channels)
    }

    @Test(arguments: [48_000.0, 44_100.0, 96_000.0])
    func aMinus23dBFSSineReadsMinus23LUFS(sampleRate: Double) {
        var meter = LoudnessMeter(sampleRate: sampleRate, channelCount: 2)
        meter.add(sine(dBFS: -23, seconds: 5, sampleRate: sampleRate))
        let result = meter.result!
        #expect(abs(result.loudness! - -23) < 0.1)
        #expect(abs(result.peak - pow(10, -23.0 / 20)) < 0.001)
        #expect(abs(result.gain! - 7) < 0.1)
    }

    @Test func samplesArriveInAnyChunking() {
        let signal = sine(dBFS: -20, seconds: 3, sampleRate: 48_000)
        var whole = LoudnessMeter(sampleRate: 48_000, channelCount: 2)
        whole.add(signal)
        var pieces = LoudnessMeter(sampleRate: 48_000, channelCount: 2)
        var offset = 0
        while offset < signal[0].count {
            let end = min(signal[0].count, offset + 1234)
            pieces.add(signal.map { Array($0[offset..<end]) })
            offset = end
        }
        #expect(abs(whole.result!.loudness! - pieces.result!.loudness!) < 0.01)
        #expect(abs(whole.result!.loudness! - -20) < 0.1)
    }

    /// Stereo goes through the filter two channels at a time; the
    /// same two beside a silent third take the loop for any count.
    @Test func stereoMeasuresTheSameInEitherLoop() {
        let left = sine(dBFS: -18, seconds: 2.3, sampleRate: 44_100, frequency: 440, channels: 1)[0]
        let right = sine(dBFS: -25, seconds: 2.3, sampleRate: 44_100, frequency: 3000, channels: 1)[0]
        var two = LoudnessMeter(sampleRate: 44_100, channelCount: 2)
        var three = LoudnessMeter(sampleRate: 44_100, channelCount: 3)
        var offset = 0
        while offset < left.count {
            let end = min(left.count, offset + 1000)
            two.add([Array(left[offset..<end]), Array(right[offset..<end])])
            three.add([Array(left[offset..<end]), Array(right[offset..<end]), [Float](repeating: 0, count: end - offset)])
            offset = end
        }
        #expect(two.result!.loudness == three.result!.loudness)
        #expect(two.result!.peak == three.result!.peak)
    }

    @Test func silenceIsGatedOut() {
        var meter = LoudnessMeter(sampleRate: 48_000, channelCount: 2)
        meter.add(Array(repeating: Array(repeating: Float(0), count: 48_000 * 5), count: 2))
        #expect(meter.result == nil)
        meter.add(sine(dBFS: -23, seconds: 4, sampleRate: 48_000))
        // The blocks straddling the start of the tone are quieter and
        // still above the relative gate, so a few tenths are expected.
        #expect(abs(meter.result!.loudness! - -23) < 0.3)
    }

    @Test func quietPassagesFallUnderTheRelativeGate() {
        var meter = LoudnessMeter(sampleRate: 48_000, channelCount: 2)
        meter.add(sine(dBFS: -23, seconds: 10, sampleRate: 48_000))
        meter.add(sine(dBFS: -60, seconds: 10, sampleRate: 48_000))
        // The -60 dBFS half is more than 10 LU below the mean: ignored.
        #expect(abs(meter.result!.loudness! - -23) < 0.3)
    }

    @Test func monoCountsOnce() {
        var meter = LoudnessMeter(sampleRate: 48_000, channelCount: 1)
        meter.add(sine(dBFS: -23, seconds: 4, sampleRate: 48_000, channels: 1))
        #expect(abs(meter.result!.loudness! - -26.01) < 0.1)
    }

    /// A surround file's channels count by its own layout, not by
    /// their place: the system hands out 5.1 AAC as C L R Ls Rs LFE.
    @Test func surroundChannelsCountByTheFilesLayout() throws {
        func weights(_ tag: AudioChannelLayoutTag) throws -> [Double]? {
            let layout = try #require(AVAudioChannelLayout(layoutTag: tag))
            return LoudnessMeter.weights(for: AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: layout))
        }
        #expect(try weights(kAudioChannelLayoutTag_MPEG_5_1_D) == [1, 1, 1, 1.41, 1.41, 0])
        #expect(try weights(kAudioChannelLayoutTag_MPEG_5_1_A) == [1, 1, 1, 0, 1.41, 1.41])
        #expect(try weights(kAudioChannelLayoutTag_Stereo) == nil)
        // The bass channel alone is silence, wherever it stands.
        var meter = LoudnessMeter(sampleRate: 48_000, channelCount: 6, weights: [1, 1, 1, 1.41, 1.41, 0])
        let tone = sine(dBFS: -23, seconds: 2, sampleRate: 48_000, channels: 1)[0]
        let silence = [Float](repeating: 0, count: tone.count)
        meter.add([silence, silence, silence, silence, silence, tone])
        #expect(meter.finalResult.loudness == nil)
    }

    /// Samples that are no numbers count as silence: one infinite
    /// sample made the peak infinite, and no save went through after.
    @Test func samplesThatAreNoNumbersAreSilence() throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appendingPathComponent("odd.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let frames = 48_000 * 2
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for c in 0..<2 {
            let samples = buffer.floatChannelData![c]
            for i in 0..<frames { samples[i] = Float(0.1 * sin(2 * Double.pi * 440 * Double(i) / 48_000)) }
            samples[1000] = .infinity
            samples[2000] = .nan
            samples[3000] = -.infinity
        }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        let measured = try #require(try LoudnessMeter.measure(url))
        #expect(measured.peak.isFinite && measured.peak < 0.11)
        #expect(measured.loudness.map { $0.isFinite && $0 < -15 && $0 > -30 } == true)
        _ = try JSONEncoder().encode(measured)
    }

    @Test func albumGainIsGatedOverAllTracks() {
        var loud = LoudnessMeter(sampleRate: 48_000, channelCount: 2)
        loud.add(sine(dBFS: -20, seconds: 6, sampleRate: 48_000))
        var quiet = LoudnessMeter(sampleRate: 48_000, channelCount: 2)
        quiet.add(sine(dBFS: -26, seconds: 6, sampleRate: 48_000))
        var together = LoudnessMeter(sampleRate: 48_000, channelCount: 2)
        together.add(sine(dBFS: -20, seconds: 6, sampleRate: 48_000))
        together.add(sine(dBFS: -26, seconds: 6, sampleRate: 48_000))
        let album = TrackLoudness.albumGain([loud.result!, quiet.result!])!
        #expect(abs(album - together.result!.gain!) < 0.05)
        // Gain is the inverse of loudness: between the two tracks' gains.
        #expect(album > loud.result!.gain! && album < quiet.result!.gain!)
    }

    @Test func histogramRoundTripsThroughJSON() throws {
        var meter = LoudnessMeter(sampleRate: 48_000, channelCount: 2)
        meter.add(sine(dBFS: -23, seconds: 2, sampleRate: 48_000))
        let result = meter.result!
        let data = try JSONEncoder().encode(result)
        let decoded = try JSONDecoder().decode(TrackLoudness.self, from: data)
        // The power is rounded on the way out: equal to hundredths of a dB.
        #expect(decoded.histogram.bins.keys == result.histogram.bins.keys)
        #expect(decoded.histogram.blockCount == result.histogram.blockCount)
        #expect(abs(decoded.loudness! - result.loudness!) < 0.01)
        #expect(decoded.peak == result.peak)
    }
}
