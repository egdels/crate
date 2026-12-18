// Copyright (C) 2026 Christian Kierdorf
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import CrateCore

@Suite struct LibraryScannerTests {
    @Test func findsAudioFilesRecursivelyAndSkipsTheRest() throws {
        let dir = try TemporaryDirectory()
        let a = try dir.file("a.mp3")
        let b = try dir.file("sub/deeper/b.FLAC")
        try dir.file("notes.txt")
        try dir.file(".hidden.mp3")
        try dir.file("Thing.app/Contents/inside.mp3")
        // Folders the system takes for packages by their names.
        let c = try dir.file("Dream.Theater/c.mp3")
        let d = try dir.file("Garage.band/d.mp3")
        try FileManager.default.createDirectory(at: dir.url.appendingPathComponent("folder.mp3"), withIntermediateDirectories: true)

        let files = try LibraryScanner().scan(dir.url)
        #expect(files.map(\.url) == [a, b, c, d].sorted { $0.path < $1.path })
        #expect(files.allSatisfy { $0.fileSize == 1 })
    }

    @Test func customExtensionsAreLowercased() throws {
        let dir = try TemporaryDirectory()
        let file = try dir.file("x.OGG")
        let files = try LibraryScanner(extensions: ["Ogg"]).scan(dir.url)
        #expect(files.map(\.url) == [file])
    }

    @Test func oggIsListedOnlyWhereTheSystemReadsIt() throws {
        let dir = try TemporaryDirectory()
        let files = try [dir.file("a.ogg"), dir.file("b.opus"), dir.file("c.OGA")]
        // Asked of both kinds of scanner, so that one of the two answers
        // is not the empty one whatever this system reads.
        for reads in [true, false] {
            let found = try LibraryScanner(extensions: LibraryScanner.extensions(oggToo: reads)).scan(dir.url)
            #expect(found.map(\.url) == (reads ? files.sorted { $0.path < $1.path } : []))
        }
        #expect(LibraryScanner().extensions == LibraryScanner.extensions(oggToo: LibraryScanner.systemReadsOgg))
    }

    @Test func missingFolderThrows() {
        let missing = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)")
        #expect(throws: (any Error).self) { try LibraryScanner().scan(missing) }
    }
}
