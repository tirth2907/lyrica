import Foundation

/// A single timed word inside a lyric line (Enhanced LRC or syllable/word data).
public struct LyricWord: Identifiable, Equatable, Codable, Sendable {
    public let id: Int
    public let text: String
    public let startTime: TimeInterval
    public let endTime: TimeInterval

    public init(id: Int, text: String, startTime: TimeInterval, endTime: TimeInterval) {
        self.id = id
        self.text = text
        self.startTime = startTime
        self.endTime = max(startTime, endTime)
    }
}

/// A single lyric line with optional word-level timings.
public struct LyricLine: Identifiable, Equatable, Codable, Sendable {
    public let id: Int
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let text: String
    public let words: [LyricWord]
    public let isInstrumental: Bool

    public init(
        id: Int,
        startTime: TimeInterval,
        endTime: TimeInterval,
        text: String,
        words: [LyricWord] = [],
        isInstrumental: Bool = false
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = max(startTime, endTime)
        self.text = text
        self.words = words
        self.isInstrumental = isInstrumental
    }

    public var hasWordTimings: Bool {
        !words.isEmpty
    }
}

/// Synchronization fidelity of a retrieved lyrics document.
public enum LyricsSyncKind: String, Codable, Sendable {
    case wordSynced
    case lineSynced
    case unsynced
    case instrumental
    case unavailable
}

/// Complete parsed lyrics payload for a track.
public struct LyricsDocument: Equatable, Codable, Sendable {
    public let trackIdentityKey: String
    public let title: String
    public let artist: String
    public let lines: [LyricLine]
    public let plainLines: [String]
    public let syncKind: LyricsSyncKind
    public let source: String
    public let retrievedAt: Date
    public let matchedTitle: String?
    public let matchedArtist: String?
    public let matchedAlbum: String?
    public let matchedDuration: TimeInterval?
    public let timestampPrecisionNote: String?

    public init(
        trackIdentityKey: String,
        title: String,
        artist: String,
        lines: [LyricLine],
        plainLines: [String] = [],
        syncKind: LyricsSyncKind,
        source: String,
        retrievedAt: Date = Date(),
        matchedTitle: String? = nil,
        matchedArtist: String? = nil,
        matchedAlbum: String? = nil,
        matchedDuration: TimeInterval? = nil,
        timestampPrecisionNote: String? = nil
    ) {
        self.trackIdentityKey = trackIdentityKey
        self.title = title
        self.artist = artist
        self.lines = lines
        self.plainLines = plainLines
        self.syncKind = syncKind
        self.source = source
        self.retrievedAt = retrievedAt
        self.matchedTitle = matchedTitle
        self.matchedArtist = matchedArtist
        self.matchedAlbum = matchedAlbum
        self.matchedDuration = matchedDuration
        self.timestampPrecisionNote = timestampPrecisionNote
    }

    public var hasWordLevelData: Bool {
        syncKind == .wordSynced || lines.contains(where: \.hasWordTimings)
    }
}

/// All 6 required lyrics animation styles.
public enum LyricsAnimationStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case smoothFade = "Smooth Fade"
    case wordHighlight = "Word Highlight"
    case typewriter = "Typewriter"
    case verticalScroll = "Vertical Scroll"
    case floatingLyrics = "Floating Lyrics"
    case minimalFocus = "Minimal Focus"

    public var id: String { rawValue }

    public var subtitle: String {
        switch self {
        case .smoothFade:
            return "Crossfade between lines with gentle presence"
        case .wordHighlight:
            return "Highlights each word in sync with the vocal"
        case .typewriter:
            return "Reveals lyrics progressively across each phrase"
        case .verticalScroll:
            return "Fluid vertical stream focused on the active line"
        case .floatingLyrics:
            return "Atmospheric depth drift as phrases rise and dissolve"
        case .minimalFocus:
            return "Editorial active line framed by subtle context"
        }
    }
}
