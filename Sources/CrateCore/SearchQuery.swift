// Copyright (C) 2026 Christian Kierdorf
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What the search field means: every whitespace-separated word has to
/// occur somewhere in a track's title, artist, album artist, album,
/// composer or genre, ignoring case and diacritics ("senorita" finds
/// "Señorita"). An album matches when its title, artist or genre does,
/// or when any of its tracks does, so searching for a song title still
/// shows the album it is on.
///
/// "artist:Name" is the artist view: the rest of the text is one phrase
/// that has to occur in the artist or album artist, nothing else is
/// searched. The album header's artist name fills the field that way.
public struct SearchQuery: Equatable, Sendable {
    public static let artistPrefix = "artist:"

    public let words: [String]
    /// The phrase after "artist:", nil for an ordinary search.
    public let artist: String?

    public init(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.lowercased().hasPrefix(Self.artistPrefix) {
            let phrase = trimmed.dropFirst(Self.artistPrefix.count).trimmingCharacters(in: .whitespaces)
            artist = phrase.isEmpty ? nil : phrase
            words = []
        } else {
            artist = nil
            words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        }
    }

    /// The text that shows the albums of one artist.
    public static func text(forArtist artist: String) -> String { artistPrefix + artist }

    public var isEmpty: Bool { words.isEmpty && artist == nil }

    public func matches(_ track: Track) -> Bool {
        if let artist {
            let phrase = Self.fold(artist)
            return Self.artistFields(of: track).contains { Self.holdsPhrase(Self.fold($0), phrase) }
        }
        if isEmpty { return true }
        let fields = Self.fields(of: track)
        return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } }
    }

    public func matches(_ album: Album) -> Bool {
        if let artist {
            return Self.holdsPhrase(Self.fold(album.artist), Self.fold(artist)) || album.tracks.contains(where: matches)
        }
        if isEmpty { return true }
        let fields = Self.fields(of: album)
        if words.allSatisfy({ word in fields.contains { $0.localizedStandardContains(word) } }) {
            return true
        }
        return album.tracks.contains(where: matches)
    }

    /// Case and accents folded, as `localizedStandardContains` compares.
    static func fold(_ text: String, locale: Locale = .current) -> String {
        // No .widthInsensitive: localizedStandardContains does not ignore width.
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
    }

    /// Whether the folded `text` holds the folded `phrase` as whole
    /// words: the artist view of "Yes" is not that of "Eyes Adrift"
    /// too, nor "Air" that of "Fairport Convention". Where the phrase
    /// itself begins or ends with a sign, that end is free.
    static func holdsPhrase(_ text: String, _ phrase: String) -> Bool {
        guard let first = phrase.first, let last = phrase.last else { return false }
        func inWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }
        var from = text.startIndex
        while let found = text.range(of: phrase, range: from..<text.endIndex) {
            let freeBefore = !inWord(first) || found.lowerBound == text.startIndex
                || !inWord(text[text.index(before: found.lowerBound)])
            let freeAfter = !inWord(last) || found.upperBound == text.endIndex || !inWord(text[found.upperBound])
            if freeBefore && freeAfter { return true }
            from = text.index(after: found.lowerBound)
        }
        return false
    }

    static func artistFields(of track: Track) -> [String] {
        [track.artist, track.albumArtist].compactMap { $0 }
    }

    /// The fields a search looks at; `SearchIndex` folds the same ones.
    static func fields(of track: Track) -> [String] {
        [track.title, track.artist, track.albumArtist, track.album, track.composer, track.genre].compactMap { $0 }
    }

    static func fields(of album: Album) -> [String] {
        [album.title, album.artist, album.genre].compactMap { $0 }
    }
}
