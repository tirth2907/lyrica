import Foundation

public enum ChatSender: Equatable, Sendable {
    case personA
    case personB

    public var opposite: ChatSender {
        self == .personA ? .personB : .personA
    }

    public var isTrailing: Bool {
        self == .personB
    }
}

public struct ChatLyricMessage: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let line: LyricLine
    public let sender: ChatSender

    public init(id: UUID = UUID(), line: LyricLine, sender: ChatSender) {
        self.id = id
        self.line = line
        self.sender = sender
    }
}

/// Stateful, timestamp-driven live conversation engine.
/// Generates messages strictly one-by-one as each lyric timestamp arrives,
/// alternates between Person A (left) and Person B (right), hides all future lines,
/// and handles mid-song lyric arrival, pause/resume, and forward/backward seeking
/// without replaying skipped lyrics.
@MainActor
public final class LiveChatConversationEngine: ObservableObject {
    @Published public private(set) var messages: [ChatLyricMessage] = []
    @Published public private(set) var activeMessageID: UUID?
    @Published public private(set) var typingIndicatorSender: ChatSender?

    private var activeTrackKey: String = ""
    private var lastProcessedLineIndex: Int?
    private var lastSyncPosition: TimeInterval = 0
    private let maxRetainedMessages = 18

    /// Pre-arrival lead window (seconds) before an upcoming vocal line during which the typing indicator appears.
    public static let typingLeadWindowSeconds: TimeInterval = 1.15

    public init() {}

    public func reset(for trackKey: String = "") {
        activeTrackKey = trackKey
        messages = []
        activeMessageID = nil
        typingIndicatorSender = nil
        lastProcessedLineIndex = nil
        lastSyncPosition = 0
    }

    /// Computes how many words of `line` should be visible inside the active live-typed DM bubble at `position`.
    /// - When true word-level timings exist and are enabled, only words whose `startTime <= position` are visible.
    /// - When only line-level timing exists, performs a restrained progressive reveal within the line duration
    ///   strictly derived from `position` (never ahead of playback, freezes immediately on pause).
    public static func revealedWordCount(
        for line: LyricLine,
        at position: TimeInterval,
        wordLevelEnabled: Bool
    ) -> Int {
        guard position + 0.005 >= line.startTime else { return 0 }

        if wordLevelEnabled && !line.words.isEmpty {
            var count = 0
            for word in line.words {
                if word.startTime <= position + 0.005 {
                    count += 1
                } else {
                    break
                }
            }
            return min(line.words.count, count)
        }

        let tokens = line.text.split(whereSeparator: { $0.isWhitespace })
        guard !tokens.isEmpty else { return 0 }
        let lineSpan = max(0.50, line.endTime - line.startTime)
        let typingDuration = min(max(0.55, Double(tokens.count) * 0.24), max(0.55, lineSpan * 0.78))
        let elapsed = max(0, position - line.startTime)
        if elapsed >= typingDuration {
            return tokens.count
        }
        let ratio = min(1.0, elapsed / typingDuration)
        return max(1, min(tokens.count, Int(floor(ratio * Double(tokens.count))) + 1))
    }

    public func sync(
        trackKey: String,
        document: LyricsDocument?,
        syncState: LyricsSyncState,
        position: TimeInterval,
        isPlaying: Bool = true
    ) {
        // Track changed -> clear previous conversation immediately
        if trackKey != activeTrackKey {
            reset(for: trackKey)
        }

        // Keep chat empty until lyrics for this track are ready
        guard let document,
              document.trackIdentityKey == trackKey,
              !document.lines.isEmpty else {
            if !messages.isEmpty || typingIndicatorSender != nil {
                messages = []
                activeMessageID = nil
                typingIndicatorSender = nil
            }
            lastProcessedLineIndex = nil
            lastSyncPosition = position
            return
        }

        let lines = document.lines

        // Keep chat empty until the first lyric timestamp is reached
        guard let activeIdx = syncState.activeLineIndex, lines.indices.contains(activeIdx) else {
            if !messages.isEmpty {
                messages = []
                activeMessageID = nil
            }
            typingIndicatorSender = Self.computeTypingIndicator(
                lines: lines,
                activeIndex: nil,
                lastSender: nil,
                position: position,
                isPlaying: isPlaying
            )
            lastProcessedLineIndex = nil
            lastSyncPosition = position
            return
        }

        let currentLine = lines[activeIdx]
        let isBackwardJump = position < lastSyncPosition - 0.8 ||
            (lastProcessedLineIndex != nil && activeIdx < lastProcessedLineIndex!)

        // Handle backward seek even if target lands in an instrumental section
        if isBackwardJump {
            let trimmed = messages.filter { $0.line.startTime <= position && $0.line.id <= currentLine.id }
            if currentLine.isInstrumental {
                messages = trimmed
                activeMessageID = nil
                typingIndicatorSender = Self.computeTypingIndicator(
                    lines: lines,
                    activeIndex: activeIdx,
                    lastSender: messages.last?.sender,
                    position: position,
                    isPlaying: isPlaying
                )
                lastProcessedLineIndex = activeIdx
                lastSyncPosition = position
                return
            }
            if let existingIdx = trimmed.lastIndex(where: { $0.line.id == currentLine.id }) {
                messages = Array(trimmed.prefix(existingIdx + 1))
                activeMessageID = messages.last?.id
            } else {
                let fresh = ChatLyricMessage(line: currentLine, sender: .personA)
                messages = [fresh]
                activeMessageID = fresh.id
            }
            typingIndicatorSender = Self.computeTypingIndicator(
                lines: lines,
                activeIndex: activeIdx,
                lastSender: messages.last?.sender,
                position: position,
                isPlaying: isPlaying
            )
            lastProcessedLineIndex = activeIdx
            lastSyncPosition = position
            return
        }

        // During instrumental sections, do not generate new messages; keep existing history still
        if currentLine.isInstrumental {
            activeMessageID = nil
            typingIndicatorSender = Self.computeTypingIndicator(
                lines: lines,
                activeIndex: activeIdx,
                lastSender: messages.last?.sender,
                position: position,
                isPlaying: isPlaying
            )
            lastProcessedLineIndex = activeIdx
            lastSyncPosition = position
            return
        }

        // Same line already active -> preserve existing message & update typing indicator near line end
        if let lastMsg = messages.last,
           lastMsg.line.id == currentLine.id,
           lastMsg.line.text == currentLine.text,
           abs(lastMsg.line.startTime - currentLine.startTime) < 0.1 {
            activeMessageID = lastMsg.id
            typingIndicatorSender = Self.computeTypingIndicator(
                lines: lines,
                activeIndex: activeIdx,
                lastSender: lastMsg.sender,
                position: position,
                isPlaying: isPlaying
            )
            lastProcessedLineIndex = activeIdx
            lastSyncPosition = position
            return
        }

        // Check whether this is a genuine sequential transition (allowing instrumental gaps in between)
        let isSequentialFromPrevious: Bool
        if let prevIdx = lastProcessedLineIndex, activeIdx > prevIdx {
            let skippedAllInstrumental = lines[(prevIdx + 1)..<activeIdx].allSatisfy(\.isInstrumental)
            isSequentialFromPrevious = skippedAllInstrumental
        } else {
            isSequentialFromPrevious = false
        }

        if messages.isEmpty {
            // Song just reached first lyric, OR lyrics arrived mid-song:
            // show only the lyric currently due (never replay earlier lines).
            let firstMsg = ChatLyricMessage(line: currentLine, sender: .personA)
            messages = [firstMsg]
            activeMessageID = firstMsg.id
        } else if isSequentialFromPrevious {
            let nextSender = (messages.last?.sender ?? .personB).opposite
            let nextMsg = ChatLyricMessage(line: currentLine, sender: nextSender)
            messages.append(nextMsg)
            if messages.count > maxRetainedMessages {
                messages.removeFirst(messages.count - maxRetainedMessages)
            }
            activeMessageID = nextMsg.id
        } else {
            // Forward seek skipped unsung lines: jump cleanly without dumping skipped messages
            let jumpedMsg = ChatLyricMessage(line: currentLine, sender: .personA)
            messages = [jumpedMsg]
            activeMessageID = jumpedMsg.id
        }

        typingIndicatorSender = Self.computeTypingIndicator(
            lines: lines,
            activeIndex: activeIdx,
            lastSender: messages.last?.sender,
            position: position,
            isPlaying: isPlaying
        )
        lastProcessedLineIndex = activeIdx
        lastSyncPosition = position
    }

    private static func computeTypingIndicator(
        lines: [LyricLine],
        activeIndex: Int?,
        lastSender: ChatSender?,
        position: TimeInterval,
        isPlaying: Bool
    ) -> ChatSender? {
        guard isPlaying else { return nil }

        let searchStart = activeIndex.map { $0 + 1 } ?? 0
        guard searchStart < lines.count else { return nil }
        guard let nextVocal = lines[searchStart...].first(where: { !$0.isInstrumental }) else {
            return nil
        }

        let timeUntilNext = nextVocal.startTime - position
        guard timeUntilNext > 0.005 else { return nil }

        let nextSender = (lastSender ?? .personB).opposite

        // Intro or instrumental gap: stay calm until just before the upcoming vocal (`typingLeadWindowSeconds`)
        if activeIndex == nil || lines[activeIndex!].isInstrumental {
            return timeUntilNext <= typingLeadWindowSeconds ? nextSender : nil
        }

        let currentLine = lines[activeIndex!]
        let currentSpan = max(0.4, nextVocal.startTime - currentLine.startTime)
        let allowedLead = min(typingLeadWindowSeconds, max(0.32, currentSpan * 0.34))
        return timeUntilNext <= allowedLead ? nextSender : nil
    }
}
