import SwiftUI

/// Live DM-style conversational lyrics experience.
/// - Alternates between two visually distinct participants (`Person A` left, `Person B` right) without app clutter.
/// - Progressively types words inside the active bubble strictly in lockstep with playback (never revealing future words).
/// - Displays an animated `•••` typing indicator during brief pre-message lead windows (silent during long instrumentals & pause).
public struct ConversationalLyricsView: View {
    @ObservedObject public var conversationEngine: LiveChatConversationEngine
    public let playbackCoordinator: LyricsPlaybackCoordinator?
    public let activeWordOverride: Int?
    public let explicitPosition: TimeInterval?
    public let isPlaying: Bool
    public let palette: ArtworkPalette
    public let wordLevelEnabled: Bool
    public let onSeekToLine: (TimeInterval) -> Void

    public init(
        conversationEngine: LiveChatConversationEngine,
        playbackCoordinator: LyricsPlaybackCoordinator? = nil,
        activeWordOverride: Int? = nil,
        explicitPosition: TimeInterval? = nil,
        isPlaying: Bool = true,
        palette: ArtworkPalette,
        wordLevelEnabled: Bool,
        onSeekToLine: @escaping (TimeInterval) -> Void
    ) {
        self.conversationEngine = conversationEngine
        self.playbackCoordinator = playbackCoordinator
        self.activeWordOverride = activeWordOverride
        self.explicitPosition = explicitPosition
        self.isPlaying = isPlaying
        self.palette = palette
        self.wordLevelEnabled = wordLevelEnabled
        self.onSeekToLine = onSeekToLine
    }

    public var body: some View {
        let messages = conversationEngine.messages
        let activeID = conversationEngine.activeMessageID
        let typingSender = conversationEngine.typingIndicatorSender
        let scrollKey = "\(messages.last?.id.uuidString ?? "none")-\(typingSender.map { $0.isTrailing ? "B" : "A" } ?? "none")"

        GeometryReader { geo in
            let bottomBreathingSpace = max(96, min(195, geo.size.height * 0.28))
            let topBreathingSpace = max(16, geo.size.height * 0.05)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 12) {
                        Color.clear
                            .frame(height: topBreathingSpace)

                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                            let isActive = (message.id == activeID)
                            let distanceFromBottom = max(0, (messages.count - 1) - index)

                            LiveMessageBubbleRow(
                                message: message,
                                isActive: isActive,
                                distanceFromBottom: distanceFromBottom,
                                palette: palette,
                                wordLevelEnabled: wordLevelEnabled,
                                playbackCoordinator: playbackCoordinator,
                                activeWordOverride: activeWordOverride,
                                explicitPosition: explicitPosition,
                                isPlaying: isPlaying,
                                onTap: {
                                    onSeekToLine(message.line.startTime)
                                }
                            )
                            .id(message.id)
                        }

                        if let typingSender {
                            TypingIndicatorBubbleRow(
                                sender: typingSender,
                                palette: palette,
                                isAnimating: playbackCoordinator?.isPlayingNow ?? isPlaying
                            )
                            .id("chat-typing-indicator")
                            .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: typingSender.isTrailing ? .bottomTrailing : .bottomLeading)))
                        }

                        Color.clear
                            .frame(height: bottomBreathingSpace)
                            .id("chat-bottom-anchor")
                    }
                    .frame(minHeight: geo.size.height, alignment: .bottom)
                    .padding(.horizontal, 12)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.10),
                            .init(color: .black, location: 0.92),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .onChange(of: scrollKey) { _, _ in
                    guard !messages.isEmpty || typingSender != nil else { return }
                    scrollToBottomAnchor(proxy: proxy, animated: true)
                }
                .onAppear {
                    scrollToBottomAnchor(proxy: proxy, animated: false)
                }
            }
        }
        .animation(.easeOut(duration: 0.16), value: typingSender != nil)
    }

    private func scrollToBottomAnchor(proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.16)) {
                proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
            }
        } else {
            proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
        }
    }
}

private struct LiveMessageBubbleRow: View {
    let message: ChatLyricMessage
    let isActive: Bool
    let distanceFromBottom: Int
    let palette: ArtworkPalette
    let wordLevelEnabled: Bool
    let playbackCoordinator: LyricsPlaybackCoordinator?
    let activeWordOverride: Int?
    let explicitPosition: TimeInterval?
    let isPlaying: Bool
    let onTap: () -> Void

    @State private var hasArrived = false

    private var isTrailing: Bool {
        message.sender.isTrailing
    }

    private var settledOpacity: Double {
        if isActive { return 1.0 }
        return max(0.24, 0.72 - Double(distanceFromBottom) * 0.11)
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if isTrailing {
                Spacer(minLength: 48)
            }

            bubbleContent
                .opacity(hasArrived ? settledOpacity : 0.78)
                .offset(y: hasArrived ? 0 : 4)
                .contentShape(LyricBubbleShape(isTrailing: isTrailing))
                .onTapGesture {
                    onTap()
                }
                .onAppear {
                    if isActive {
                        SyncDiagnosticsTracker.shared.recordUICommit(forLineID: message.line.id)
                    }
                    withAnimation(.easeOut(duration: 0.14)) {
                        hasArrived = true
                    }
                }
                .animation(.easeOut(duration: 0.22), value: settledOpacity)

            if !isTrailing {
                Spacer(minLength: 48)
            }
        }
    }

    @ViewBuilder
    private var bubbleContent: some View {
        let shape = LyricBubbleShape(isTrailing: isTrailing, radius: 20)
        let baseTint: Color = isTrailing
            ? palette.accent.opacity(isActive ? 0.18 : 0.09)
            : palette.primary.opacity(isActive ? 0.14 : 0.07)

        let surfaceOpacity: Double = isActive ? (isTrailing ? 0.12 : 0.10) : (isTrailing ? 0.06 : 0.05)
        let borderOpacity: Double = isActive ? 0.28 : 0.11

        Group {
            if isActive {
                if wordLevelEnabled && message.line.hasWordTimings {
                    if let activeWordOverride {
                        ActiveWordLiveTypingText(
                            words: message.line.words,
                            alignment: isTrailing ? .trailing : .leading,
                            revealedCount: min(message.line.words.count, activeWordOverride + 1)
                        )
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                    } else if let playbackCoordinator {
                        ActiveWordHighlightObserver(
                            line: message.line,
                            alignment: isTrailing ? .trailing : .leading,
                            playbackCoordinator: playbackCoordinator
                        )
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                    } else {
                        LineLevelLiveTypingView(
                            line: message.line,
                            alignment: isTrailing ? .trailing : .leading,
                            playbackCoordinator: nil,
                            explicitPosition: explicitPosition,
                            isPlaying: isPlaying
                        )
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                    }
                } else {
                    LineLevelLiveTypingView(
                        line: message.line,
                        alignment: isTrailing ? .trailing : .leading,
                        playbackCoordinator: playbackCoordinator,
                        explicitPosition: explicitPosition,
                        isPlaying: isPlaying
                    )
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                }
            } else {
                // Completed message in conversation history
                Text(message.line.text)
                    .font(.system(size: 19.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.86))
                    .multilineTextAlignment(isTrailing ? .trailing : .leading)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
            }
        }
        .background(
            ZStack {
                shape.fill(palette.deepBase.opacity(isActive ? 0.20 : 0.12))
                shape.fill(baseTint)
                shape.fill(Color.white.opacity(surfaceOpacity))
            }
        )
        .overlay(
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(borderOpacity),
                        Color.white.opacity(borderOpacity * 0.30)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: isActive ? 0.9 : 0.6
            )
        )
        .shadow(
            color: Color.black.opacity(isActive ? 0.12 : 0.0),
            radius: isActive ? 6 : 0,
            x: 0,
            y: isActive ? 3 : 0
        )
    }
}

/// Observes `activeWordIndex` exclusively for the single active bubble when word-level timings exist.
/// Never renders unsung upcoming words before their timestamp arrives.
private struct ActiveWordHighlightObserver: View {
    let line: LyricLine
    let alignment: HorizontalAlignment
    @ObservedObject var playbackCoordinator: LyricsPlaybackCoordinator

    var body: some View {
        let count = playbackCoordinator.activeWordIndex.map { min(line.words.count, $0 + 1) } ?? 0
        ActiveWordLiveTypingText(
            words: line.words,
            alignment: alignment,
            revealedCount: count
        )
    }
}

private struct ActiveWordLiveTypingText: View {
    let words: [LyricWord]
    let alignment: HorizontalAlignment
    let revealedCount: Int

    var body: some View {
        let safeCount = min(words.count, max(0, revealedCount))
        let visibleWords = Array(words.prefix(safeCount))

        WordFlowLayout(horizontalSpacing: 6, verticalSpacing: 4, alignment: alignment) {
            if visibleWords.isEmpty {
                Text(" ")
                    .font(.system(size: 19.5, weight: .semibold, design: .rounded))
                    .opacity(0)
            } else {
                ForEach(visibleWords) { word in
                    let isNewest = (word.id == visibleWords.last?.id)
                    Text(word.text)
                        .font(.system(size: 19.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(isNewest ? 1.0 : 0.94))
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
        }
        .animation(.easeOut(duration: 0.11), value: safeCount)
    }
}

/// Progressive DM-style word reveal when only line-level timestamps are available.
/// Strictly anchored to `position - line.startTime` and frozen immediately whenever paused.
private struct LineLevelLiveTypingView: View {
    let line: LyricLine
    let alignment: HorizontalAlignment
    let playbackCoordinator: LyricsPlaybackCoordinator?
    let explicitPosition: TimeInterval?
    let isPlaying: Bool

    var body: some View {
        let tokens = line.text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let coordinatorPlaying = playbackCoordinator?.isPlayingNow ?? isPlaying
        let currentPos = explicitPosition ?? playbackCoordinator?.currentEvaluationPosition() ?? line.startTime
        let initialCount = LiveChatConversationEngine.revealedWordCount(for: line, at: currentPos, wordLevelEnabled: false)
        let shouldTick = coordinatorPlaying && initialCount < tokens.count

        TimelineView(.animation(minimumInterval: 0.08, paused: !shouldTick)) { _ in
            let pos = explicitPosition ?? playbackCoordinator?.currentEvaluationPosition() ?? line.startTime
            let count = LiveChatConversationEngine.revealedWordCount(for: line, at: pos, wordLevelEnabled: false)
            let visibleTokens = Array(tokens.prefix(max(1, min(tokens.count, count))))

            WordFlowLayout(horizontalSpacing: 6, verticalSpacing: 4, alignment: alignment) {
                ForEach(Array(visibleTokens.enumerated()), id: \.offset) { idx, token in
                    let isNewest = (idx == visibleTokens.count - 1 && count < tokens.count)
                    Text(token)
                        .font(.system(size: 19.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(isNewest ? 1.0 : 0.94))
                }
            }
            .animation(.easeOut(duration: 0.11), value: visibleTokens.count)
        }
    }
}

/// Subtle three-dot typing indicator bubble aligned to the upcoming sender (`Person A` or `Person B`).
/// Pauses immediately when playback stops and reveals zero upcoming lyric characters.
private struct TypingIndicatorBubbleRow: View {
    let sender: ChatSender
    let palette: ArtworkPalette
    let isAnimating: Bool

    var body: some View {
        let isTrailing = sender.isTrailing
        let shape = LyricBubbleShape(isTrailing: isTrailing, radius: 18)

        HStack {
            if isTrailing { Spacer(minLength: 48) }

            if isAnimating {
                TimelineView(.periodic(from: .now, by: 0.28)) { context in
                    let step = abs(Int((context.date.timeIntervalSinceReferenceDate / 0.28).rounded(.down))) % 3
                    dotsBubble(step: step, shape: shape, isTrailing: isTrailing)
                }
            } else {
                dotsBubble(step: 0, shape: shape, isTrailing: isTrailing)
            }

            if !isTrailing { Spacer(minLength: 48) }
        }
    }

    private func dotsBubble(step: Int, shape: LyricBubbleShape, isTrailing: Bool) -> some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { idx in
                let lit = (idx == step)
                Circle()
                    .fill(Color.white)
                    .frame(width: 6.5, height: 6.5)
                    .opacity(lit ? 0.92 : 0.34)
                    .scaleEffect(lit ? 1.16 : 0.90)
                    .offset(y: lit ? -1.5 : 0)
            }
        }
        .animation(.easeInOut(duration: 0.20), value: step)
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .background(
            ZStack {
                shape.fill(palette.deepBase.opacity(0.18))
                shape.fill((isTrailing ? palette.accent : palette.primary).opacity(0.12))
                shape.fill(Color.white.opacity(0.06))
            }
        )
        .overlay(
            shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7)
        )
    }
}
