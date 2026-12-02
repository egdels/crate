// Copyright (C) 2026 Christian Kierdorf
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import Foundation
import Testing
@testable import CrateCore

@Suite struct RepeatsTests {
    /// Cells of a made-up track: each letter of `form` is a passage, the
    /// same letter the same passage. A cell is twelve random strengths.
    private func cells(_ form: [(Character, Int)], seed: UInt64 = 7) -> (cells: [Float], count: Int) {
        var generator = SeededGenerator(seed: seed)
        var passages: [Character: [[Float]]] = [:]
        var all: [Float] = []
        var count = 0
        for (name, length) in form {
            if passages[name] == nil {
                passages[name] = (0..<length).map { _ in
                    let row = (0..<12).map { _ in Float.random(in: 0...1, using: &generator) }
                    let norm = row.reduce(0) { $0 + $1 * $1 }.squareRoot()
                    return row.map { $0 / norm }
                }
            }
            for row in passages[name]!.prefix(length) { all.append(contentsOf: row) }
            count += length
        }
        return (all, count)
    }

    @Test func aPassageThatComesAgainIsFoundWithItsShift() throws {
        // A 12 s, B 15 s, A again: cells 0-48 and 108-156.
        let (data, count) = cells([("A", 48), ("B", 60), ("A", 48), ("C", 50)])
        let stripes = try Repeats.stripes(data, count: count)
        #expect(stripes.count == 1)
        let stripe = try #require(stripes.first)
        #expect(stripe.lag == 108)
        #expect(stripe.start <= 1)
        #expect(abs(stripe.length - 48) <= 2)
    }

    @Test func threePlacesOfOnePassageMakeOneFamily() throws {
        let (data, count) = cells([("A", 48), ("B", 60), ("A", 48), ("C", 50), ("A", 48)])
        let families = Repeats.families(try Repeats.stripes(data, count: count), count: count)
        #expect(families.count == 1)
        let places = try #require(families.first).places
        #expect(places.count == 3)
        for (place, start) in zip(places, [0.0, 27.0, 51.5]) {
            #expect(abs(place.lowerBound - start) <= 0.5)
            #expect(abs(place.upperBound - place.lowerBound - 12) <= 0.75)
        }
    }

    @Test func twoPassagesMakeTwoFamiliesTheOneWithMorePlacesFirst() throws {
        let (data, count) = cells([("A", 48), ("B", 60), ("A", 48), ("B", 60), ("C", 40), ("A", 48)])
        let families = Repeats.families(try Repeats.stripes(data, count: count), count: count)
        // A B comes again as a whole too: the long passage is a family of its own.
        #expect(families.count >= 2)
        #expect(families[0].places.count == 3)
        #expect(families.allSatisfy { $0.places.count >= 2 })
    }

    @Test func aTrackThatGoesRoundIsCutIntoItsRounds() throws {
        // An intro, then the same 12 s four times over.
        let (data, count) = cells([("I", 20), ("A", 48), ("A", 48), ("A", 48), ("A", 48), ("O", 30)])
        let families = Repeats.families(try Repeats.stripes(data, count: count), count: count)
        let places = try #require(families.first).places
        #expect(places.count == 4)
        for (index, place) in places.enumerated() {
            #expect(abs(place.lowerBound - (5 + 12 * Double(index))) <= 1)
            #expect(abs(place.upperBound - place.lowerBound - 12) <= 1)
        }
        // one after the other, none on another by more than a second
        for (a, b) in zip(places, places.dropFirst()) { #expect(a.upperBound <= b.lowerBound + 1) }
    }

    @Test func aTrackWithoutRepeatsHasNoFamilies() throws {
        let (data, count) = cells([("A", 60), ("B", 60), ("C", 60), ("D", 60)])
        #expect(try Repeats.stripes(data, count: count).isEmpty)
    }

    @Test func whatIsShorterThanEightSecondsDoesNotCount() throws {
        // A is 5 s here.
        let (data, count) = cells([("A", 20), ("B", 60), ("A", 20), ("C", 60)])
        #expect(try Repeats.stripes(data, count: count).isEmpty)
    }

    @Test func aTrackOnOneChordHasNoRepeats() throws {
        // Every cell the same: nothing stands out from anything.
        let row = [Float](repeating: 1 / Float(12).squareRoot(), count: 12)
        let data = (0..<240).flatMap { _ in row }
        #expect(try Repeats.stripes(data, count: 240).isEmpty)
    }

    @Test func silenceIsNoRepeatOfItself() throws {
        // A passage, 20 s of digital silence, the passage again, more silence.
        var (data, count) = cells([("A", 48), ("B", 80), ("A", 48), ("C", 80)])
        for cell in 48..<128 { for k in 0..<12 { data[cell * 12 + k] = 0 } }
        for cell in 176..<256 { for k in 0..<12 { data[cell * 12 + k] = 0 } }
        let families = Repeats.families(try Repeats.stripes(data, count: count), count: count)
        #expect(families.count == 1)
        let places = try #require(families.first).places
        #expect(places.count == 2)
        #expect(abs(places[0].lowerBound - 0) <= 0.5 && abs(places[1].lowerBound - 32) <= 0.5)
    }

    @Test func twoPausesWithTheirHissAreNoRepeat() throws {
        // Chords that never come again, and two pauses of twelve
        // seconds with nothing in them but the last bit's noise.
        var state: UInt64 = 11
        func random() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        let rate = Repeats.rate
        var samples: [Float] = []
        func chords(_ seconds: Double) {
            let end = samples.count + Int(seconds * rate)
            while samples.count < end {
                let tones = (0..<3).map { _ in 110 * pow(2, Double(Int(random() * 24)) / 12) }
                for i in 0..<min(Int(rate * (0.4 + random() * 0.8)), end - samples.count) {
                    let time = Double(i) / rate
                    samples.append(Float(tones.reduce(0) { $0 + sin(2 * .pi * $1 * time) } / 5))
                }
            }
        }
        func hiss(_ seconds: Double) {
            for _ in 0..<Int(seconds * rate) { samples.append(Float(Int(random() * 3) - 1) / 32_768) }
        }
        chords(40); hiss(12); chords(70); hiss(12); chords(30)
        let (cells, count) = Repeats.chroma(samples)
        // The pause's cells are left at zero...
        let pause = Int(46 / Repeats.cell)
        #expect((0..<12).allSatisfy { cells[pause * 12 + $0] == 0 })
        // ...and the two pauses are not each other's repeat.
        #expect(Repeats.families(try Repeats.stripes(cells, count: count), count: count).isEmpty)
    }

    @Test func aShortRiffGoingRoundGivesPlacesOfEightSecondsAndMore() throws {
        // 2.5 s played sixteen times: rounds of 10 s, not of 2.5.
        let (data, count) = cells([("I", 30)] + Array(repeating: ("A", 10), count: 16) + [("O", 30)])
        let families = Repeats.families(try Repeats.stripes(data, count: count), count: count)
        #expect(!families.isEmpty)
        for family in families {
            for place in family.places {
                #expect(place.upperBound - place.lowerBound >= Double(Repeats.least) * Repeats.cell)
            }
        }
        // whole riffs: every place is a multiple of 2.5 s long
        let first = try #require(families.first)
        let length = first.places[0].upperBound - first.places[0].lowerBound
        #expect(abs(length / 2.5 - (length / 2.5).rounded()) < 0.01)
    }

    /// A real file: chords of three tones, two seconds each, in the form
    /// A B A C. Read through the decoder and the pitch classes.
    @Test func aChordSequencePlayedAgainIsFoundInAFile() throws {
        let directory = try TemporaryDirectory()
        let rate = 22_050.0
        func chord(_ root: Double) -> [Double] { [root, root * 1.26, root * 1.5] }
        let a = [220.0, 293.66, 246.94, 329.63, 196.0, 261.63]         // 12 s
        let b = [174.61, 207.65, 277.18, 233.08, 311.13, 185.0, 155.56]
        let c = [369.99, 164.81, 415.3, 138.59, 349.23]
        let sequence = a + b + a + c
        let frames = Int(Double(sequence.count) * 2 * rate)
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        let samples = buffer.floatChannelData![0]
        for frame in 0..<frames {
            let time = Double(frame) / rate
            var value = 0.0
            for tone in chord(sequence[min(Int(time / 2), sequence.count - 1)]) { value += sin(2 * .pi * tone * time) }
            samples[frame] = Float(value / 4)
        }
        let url = directory.url.appendingPathComponent("form.wav")
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)

        // The same music on the right channel only, the left silent:
        // one channel of a file is not the file.
        let stereo = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let both = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: AVAudioFrameCount(frames))!
        both.frameLength = AVAudioFrameCount(frames)
        for frame in 0..<frames {
            both.floatChannelData![0][frame] = 0
            both.floatChannelData![1][frame] = samples[frame]
        }
        let right = directory.url.appendingPathComponent("right.wav")
        try AVAudioFile(forWriting: right, settings: stereo.settings).write(from: both)
        #expect(try Repeats.read(right) == Repeats.read(url))

        let families = try Repeats.read(url)
        let places = try #require(families.first).places
        #expect(places.count == 2)
        // A plays from 0 and again from 26 s, for 12 s.
        #expect(abs(places[0].lowerBound - 0) <= 1.5)
        #expect(abs(places[1].lowerBound - 26) <= 1.5)
        #expect(abs(places[1].lowerBound - places[0].lowerBound - 26) <= 0.5)
        #expect(places[0].upperBound - places[0].lowerBound >= 9)
    }

    @Test func aTrackTooShortToRepeatIsLeftAlone() throws {
        let directory = try TemporaryDirectory()
        #expect(try Repeats.read(try directory.wav("short.wav", seconds: 5)).isEmpty)
    }
}
