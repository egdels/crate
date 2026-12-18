// Copyright (C) 2026 Christian Kierdorf
// SPDX-License-Identifier: GPL-3.0-or-later

import CrateCore
import Foundation
import Testing
@testable import Crate

/// A player that plays nothing and can be told to fail.
@MainActor final class FakePlayer: AudioPlayer {
    var isPlaying = false
    var currentTime: TimeInterval = 0
    var duration: TimeInterval = 0
    var volume: Float = 1
    var onFinished: (@MainActor () -> Void)?
    /// The share is not mounted: no file opens.
    var failing = false
    /// No output device: nothing starts.
    var mute = false
    var loaded: URL?
    struct Gone: Error {}

    func load(_ url: URL, gain: Double) throws {
        loaded = nil
        isPlaying = false
        if failing { throw Gone() }
        loaded = url
        currentTime = 0
        duration = 7200
    }
    func play() { isPlaying = loaded != nil && !mute }
    func pause() { isPlaying = false }
    func stop() {
        loaded = nil
        isPlaying = false
    }
    func seek(to time: TimeInterval) { currentTime = time }
}

/// The model over a folder of its own, with the stores the app uses.
@MainActor struct Bench {
    let directory: URL
    let player = FakePlayer()

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("crate-model-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func file(_ name: String) -> URL { directory.appendingPathComponent(name) }
    var bookmarks: JSONBookmarksStore { JSONBookmarksStore(fileURL: file("bookmarks.json")) }
    var playback: JSONPlaybackStateStore { JSONPlaybackStateStore(directory: directory) }

    func model() -> PlayerModel {
        PlayerModel(
            library: Library(
                store: JSONLibraryStore(fileURL: file("library.json")), metadataReader: AVFoundationMetadataReader()),
            player: player, artwork: ArtworkCache(directory: file("Artwork"), reader: AVFoundationArtworkReader()),
            favorites: JSONFavoritesStore(fileURL: file("favorites.json")), playback: playback,
            history: JSONHistoryStore(fileURL: file("history.json")),
            loudness: JSONLoudnessStore(fileURL: file("loudness.json")),
            practice: JSONPracticeStore(fileURL: file("practice.json")), bookmarks: bookmarks)
    }

    /// An audiobook's file on a share that may be gone.
    func book(_ name: String = "book") -> Track {
        Track(
            url: URL(fileURLWithPath: "/Volumes/gone/\(name).m4b"), fileSize: 1, modified: Date(timeIntervalSince1970: 0),
            title: name, artist: "A", albumArtist: nil, album: "Book", trackNumber: nil, discNumber: nil, year: nil,
            duration: 7200)
    }
}

@Suite(.serialized) @MainActor struct PlayerModelTests {
    /// The share is not mounted and the book is double-clicked: the
    /// failed load ended in a save at position 0, which removes a mark.
    @Test func aFileThatDoesNotOpenKeepsItsBookmark() async throws {
        let bench = try Bench()
        var marks = Bookmarks()
        marks.set(bench.book(), at: 3600)
        try bench.bookmarks.save(marks)
        let model = bench.model()
        await model.start()
        bench.player.failing = true
        model.play(tracks: [bench.book()])
        #expect(model.lastError != nil)
        #expect(!model.isPlaying)
        #expect(try bench.bookmarks.load()?.entries[bench.book().id]?.position == 3600)
        // And Play on the bar that shows the failed file.
        model.togglePlayPause()
        #expect(try bench.bookmarks.load()?.entries[bench.book().id]?.position == 3600)
    }

    @Test func playingNothingLeavesWhatPlays() async throws {
        let bench = try Bench()
        let model = bench.model()
        await model.start()
        model.play(tracks: [bench.book("a"), bench.book("b")])
        #expect(model.isPlaying)
        model.play(tracks: [])
        #expect(model.isPlaying)
        #expect(model.current?.title == "a")
        #expect(try bench.playback.load()?.trackIDs.count == 2)
    }

    /// Quit while the library still loads: nothing was restored yet, and
    /// the empty queue is not what to write down.
    @Test func aSaveBeforeTheRestoreKeepsTheSavedQueue() throws {
        let bench = try Bench()
        try bench.playback.save(PlaybackState(
            trackIDs: [bench.book().id], asAlbum: false, currentIndex: 0, position: 100, isShuffled: false,
            repeatMode: .off))
        let model = bench.model()
        model.savePlayback()
        model.setShuffle(true)
        #expect(try bench.playback.load()?.position == 100)
    }

    /// A launch without the share: the saved queue's file does not open.
    /// It is still there at the next launch, with the share back.
    @Test func aRestoreThatCannotLoadKeepsTheSavedQueue() async throws {
        let bench = try Bench()
        let book = bench.book()
        let folder = URL(fileURLWithPath: "/Volumes/gone")
        try JSONLibraryStore(fileURL: bench.file("library.json")).save(LibrarySnapshot(folders: [folder], tracks: [book]))
        try bench.playback.save(PlaybackState(
            trackIDs: [book.id], asAlbum: false, currentIndex: 0, position: 100, isShuffled: false, repeatMode: .off))
        bench.player.failing = true
        let model = bench.model()
        await model.start()
        #expect(model.current == nil)
        model.setRepeat(.all)
        model.savePlayback()
        #expect(try bench.playback.load()?.position == 100)
        // Something else played: now that is what the next launch finds.
        bench.player.failing = false
        model.play(tracks: [bench.book("other")])
        #expect(try bench.playback.load()?.trackIDs == [bench.book("other").id])
    }

    /// Without an output device the engine does not start.
    @Test func theVolumeIsKeptFromOneLaunchToTheNext() throws {
        let suite = "crate-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let bench = try Bench()
        let first = bench.model()
        first.rememberVolume(in: defaults)
        #expect(first.volume == 1)  // nothing kept yet: full, as before
        first.volume = 0.25

        let second = bench.model()
        #expect(second.volume == 1)  // a model nobody told keeps to itself
        second.rememberVolume(in: defaults)
        #expect(second.volume == 0.25)

        defaults.set(Float(7), forKey: "volume")
        let third = bench.model()
        third.rememberVolume(in: defaults)
        #expect(third.volume == 1)  // a value out of range is brought into it
    }

    @Test func aPlayerThatDoesNotStartIsNotShownPlaying() async throws {
        let bench = try Bench()
        let model = bench.model()
        await model.start()
        bench.player.mute = true
        model.play(tracks: [bench.book()])
        #expect(!model.isPlaying)
        #expect(model.lastError != nil)
    }

    /// A file that stops short of its end (the share dropped) was not
    /// heard to the end: its mark stays.
    @Test func onlyAFileHeardToItsEndLosesItsBookmark() async throws {
        let bench = try Bench()
        let model = bench.model()
        await model.start()
        // Three, so that two ends right after their loads are not taken
        // for a queue of files without audio.
        model.play(tracks: [bench.book("one"), bench.book("two"), bench.book("three")])
        model.seek(to: 3000)
        bench.player.onFinished?()
        #expect(model.current?.title == "two")
        #expect(try bench.bookmarks.load()?.entries[bench.book("one").id]?.position == 3000)
        model.seek(to: 7195)
        bench.player.onFinished?()
        #expect(try bench.bookmarks.load()?.entries[bench.book("two").id] == nil)
    }
}
