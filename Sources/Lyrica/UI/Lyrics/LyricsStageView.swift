import SwiftUI

/// Coordinates right-side live conversational lyrics presentation across synced, unsynced, and unavailable states.
public struct LyricsStageView: View {
    public let track: TrackMetadata
    public let lyrics: LyricsDocument?
    public let isLoading: Bool
    public let isPositionReliable: Bool
    public let playbackState: PlaybackState
    public let visualExperience: LyricsVisualExperience
    public let animationIntensity: Double
    public let palette: ArtworkPalette
    public let wordLevelSyncEnabled: Bool
    public let playbackCoordinator: LyricsPlaybackCoordinator
    public let onSeekToTime: (TimeInterval) -> Void

    public init(
        track: TrackMetadata,
        lyrics: LyricsDocument?,
        isLoading: Bool,
        isPositionReliable: Bool = true,
        playbackState: PlaybackState = .stopped,
        visualExperience: LyricsVisualExperience = .conversation,
        animationIntensity: Double = 0.75,
        palette: ArtworkPalette = .fallback,
        wordLevelSyncEnabled: Bool,
        playbackCoordinator: LyricsPlaybackCoordinator,
        onSeekToTime: @escaping (TimeInterval) -> Void
    ) {
        self.track = track
        self.lyrics = lyrics
        self.isLoading = isLoading
        self.isPositionReliable = isPositionReliable
        self.playbackState = playbackState
        self.visualExperience = visualExperience
        self.animationIntensity = animationIntensity
        self.palette = palette
        self.wordLevelSyncEnabled = wordLevelSyncEnabled
        self.playbackCoordinator = playbackCoordinator
        self.onSeekToTime = onSeekToTime
    }

    public var body: some View {
        let matchedLyrics = (lyrics?.trackIdentityKey == track.identityKey) ? lyrics : nil
        let hasLiveHistory = !playbackCoordinator.conversationEngine.messages.isEmpty
            || !playbackCoordinator.constellationEngine.stars.isEmpty
            || !playbackCoordinator.kineticEngine.tokens.isEmpty

        Group {
            if isLoading && matchedLyrics == nil {
                Color.clear
            } else if let matchedLyrics, !matchedLyrics.lines.isEmpty && (isPositionReliable || hasLiveHistory) {
                switch visualExperience {
                case .conversation:
                    ConversationalLyricsView(
                        conversationEngine: playbackCoordinator.conversationEngine,
                        playbackCoordinator: playbackCoordinator,
                        isPlaying: playbackState == .playing,
                        palette: palette,
                        wordLevelEnabled: wordLevelSyncEnabled,
                        onSeekToLine: onSeekToTime
                    )
                case .constellation:
                    ConstellationLyricsView(
                        constellationEngine: playbackCoordinator.constellationEngine,
                        playbackCoordinator: playbackCoordinator,
                        playbackState: playbackState,
                        palette: palette,
                        animationIntensity: animationIntensity,
                        wordLevelEnabled: wordLevelSyncEnabled,
                        onSeekToTime: onSeekToTime
                    )
                case .kinetic:
                    KineticLyricsView(
                        kineticEngine: playbackCoordinator.kineticEngine,
                        playbackCoordinator: playbackCoordinator,
                        playbackState: playbackState,
                        palette: palette,
                        animationIntensity: animationIntensity,
                        onSeekToTime: onSeekToTime
                    )
                }
            } else if let matchedLyrics, !matchedLyrics.lines.isEmpty && !isPositionReliable {
                UntimedNoticeView(
                    title: "Synced lyrics ready",
                    subtitle: "Waiting for live playback position"
                )
            } else if let matchedLyrics, !matchedLyrics.plainLines.isEmpty {
                StaticPlainLyricsView(lines: matchedLyrics.plainLines, palette: palette)
            } else {
                QuietLyricsStateView(isInstrumental: matchedLyrics?.syncKind == .instrumental)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct StaticPlainLyricsView: View {
    let lines: [String]
    let palette: ArtworkPalette

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                Text("Untimed lyrics")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.48))
                    .padding(.top, 20)
                    .padding(.bottom, 8)

                ForEach(lines.indices, id: \.self) { idx in
                    let isTrailing = (idx % 2 == 1)
                    HStack {
                        if isTrailing { Spacer(minLength: 48) }
                        Text(lines[idx])
                            .font(.system(size: 18, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.84))
                            .multilineTextAlignment(isTrailing ? .trailing : .leading)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .background(
                                LyricBubbleShape(isTrailing: isTrailing, radius: 18)
                                    .fill(isTrailing ? palette.accent.opacity(0.14) : Color.white.opacity(0.08))
                            )
                            .overlay(
                                LyricBubbleShape(isTrailing: isTrailing, radius: 18)
                                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.65)
                            )
                        if !isTrailing { Spacer(minLength: 48) }
                    }
                }

                Color.clear.frame(height: 80)
            }
            .padding(.horizontal, 12)
        }
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black, location: 0.08),
                    .init(color: .black, location: 0.92),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}

private struct UntimedNoticeView: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
            Text(subtitle)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.38))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

private struct QuietLyricsStateView: View {
    let isInstrumental: Bool

    var body: some View {
        VStack(spacing: 10) {
            Text(isInstrumental ? "Instrumental" : "Lyrics unavailable")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(isInstrumental ? 0.42 : 0.36))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Capsule().fill(Color.white.opacity(0.06)))
    }
}
