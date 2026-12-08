import Foundation

/// Immutable synchronization state computed for any playback timestamp.
public struct LyricsSyncState: Equatable, Sendable {
    public let activeLineIndex: Int?
    public let activeWordIndex: Int?
    public let lineProgress: Double
    public let wordProgress: Double
    public let isInIntro: Bool
    public let isInstrumentalGap: Bool
    public let introProgress: Double

    public static let empty = LyricsSyncState(
        activeLineIndex: nil,
        activeWordIndex: nil,
        lineProgress: 0,
        wordProgress: 0,
        isInIntro: false,
        isInstrumentalGap: false,
        introProgress: 0
    )
}

/// Pure, seek-resilient binary-search synchronization engine for line & word-level lyrics.
public enum LyricsSynchronizationEngine {
    /// Computes the exact active line, active word, and progress ratios for `time`.
    /// Because computation depends solely on `(document, time, wordLevelSyncEnabled)`,
    /// forward and backward seeking snaps immediately without animation glitch or state drift.
    public static func evaluate(
        document: LyricsDocument?,
        at time: TimeInterval,
        wordLevelSyncEnabled: Bool
    ) -> LyricsSyncState {
        guard let document, !document.lines.isEmpty else {
            return .empty
        }

        let lines = document.lines
        let firstStart = lines[0].startTime

        // Handle song intro before the first timed lyric
        if time < firstStart {
            let showIntro = firstStart >= 3.0
            let introProgress = firstStart > 0 ? min(1.0, max(0.0, time / firstStart)) : 0.0
            return LyricsSyncState(
                activeLineIndex: nil,
                activeWordIndex: nil,
                lineProgress: 0,
                wordProgress: 0,
                isInIntro: showIntro,
                isInstrumentalGap: showIntro,
                introProgress: introProgress
            )
        }

        // Binary search for the last line whose startTime <= time
        var low = 0
        var high = lines.count - 1
        var activeIdx = 0

        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].startTime <= time {
                activeIdx = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        let line = lines[activeIdx]
        let lineDuration = max(0.2, line.endTime - line.startTime)
        let lineProgress = min(1.0, max(0.0, (time - line.startTime) / lineDuration))

        if line.isInstrumental {
            return LyricsSyncState(
                activeLineIndex: activeIdx,
                activeWordIndex: nil,
                lineProgress: lineProgress,
                wordProgress: 0,
                isInIntro: false,
                isInstrumentalGap: true,
                introProgress: 1.0
            )
        }

        // True word-level timing evaluation if available and enabled
        if wordLevelSyncEnabled && !line.words.isEmpty {
            let words = line.words
            var wLow = 0
            var wHigh = words.count - 1
            var activeWord = 0

            while wLow <= wHigh {
                let mid = (wLow + wHigh) / 2
                if words[mid].startTime <= time {
                    activeWord = mid
                    wLow = mid + 1
                } else {
                    wHigh = mid - 1
                }
            }

            let word = words[activeWord]
            let wordDuration = max(0.08, word.endTime - word.startTime)
            let wordProgress = min(1.0, max(0.0, (time - word.startTime) / wordDuration))

            return LyricsSyncState(
                activeLineIndex: activeIdx,
                activeWordIndex: activeWord,
                lineProgress: lineProgress,
                wordProgress: wordProgress,
                isInIntro: false,
                isInstrumentalGap: false,
                introProgress: 1.0
            )
        }

        // Graceful line-level fallback when true word-level timestamps are unavailable
        return LyricsSyncState(
            activeLineIndex: activeIdx,
            activeWordIndex: nil,
            lineProgress: lineProgress,
            wordProgress: lineProgress,
            isInIntro: false,
            isInstrumentalGap: false,
            introProgress: 1.0
        )
    }
}
