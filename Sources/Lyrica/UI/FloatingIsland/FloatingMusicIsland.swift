import SwiftUI

/// Stationary compact vertical Liquid Glass floating music island on the left side of the screen.
/// Isolates its live progress ticker inside `IslandProgressTicker` so artwork, metadata, and
/// controls do not re-render on playback clock ticks.
public struct FloatingMusicIsland: View {
    public let track: TrackMetadata
    public let artwork: LoadedArtwork
    public let playbackState: PlaybackState
    public let musicService: MusicDetectionService
    public let isPositionReliable: Bool

    public let onPrevious: () -> Void
    public let onTogglePlayPause: () -> Void
    public let onNext: () -> Void
    public let onSeek: (TimeInterval) -> Void
    public let onInteractionChanged: (Bool) -> Void

    public init(
        track: TrackMetadata,
        artwork: LoadedArtwork,
        playbackState: PlaybackState,
        musicService: MusicDetectionService,
        isPositionReliable: Bool = true,
        onPrevious: @escaping () -> Void,
        onTogglePlayPause: @escaping () -> Void,
        onNext: @escaping () -> Void,
        onSeek: @escaping (TimeInterval) -> Void,
        onInteractionChanged: @escaping (Bool) -> Void
    ) {
        self.track = track
        self.artwork = artwork
        self.playbackState = playbackState
        self.musicService = musicService
        self.isPositionReliable = isPositionReliable
        self.onPrevious = onPrevious
        self.onTogglePlayPause = onTogglePlayPause
        self.onNext = onNext
        self.onSeek = onSeek
        self.onInteractionChanged = onInteractionChanged
    }

    public var body: some View {
        LiquidGlassCard(
            cornerRadius: 26,
            tint: artwork.palette.primary,
            interactive: true
        ) {
            VStack(alignment: .center, spacing: 14) {
                artworkThumbnail(size: 176)

                VStack(spacing: 4) {
                    PlatformIndicator(platform: track.platform)
                        .padding(.bottom, 2)

                    Text(track.title)
                        .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)

                    if !track.artist.isEmpty {
                        Text(track.artist)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity)

                IslandProgressTicker(
                    musicService: musicService,
                    trackKey: track.identityKey,
                    duration: track.duration,
                    isPlaying: playbackState == .playing,
                    isPositionReliable: isPositionReliable,
                    onSeek: onSeek,
                    onInteractionChanged: onInteractionChanged
                )

                HStack(spacing: 16) {
                    IslandControlButton(action: onPrevious, size: 36) {
                        LucideIcon(Lucide.SkipBack(), size: 16, lineWidth: 2.0, filled: true)
                            .foregroundStyle(.white.opacity(0.92))
                    }

                    IslandControlButton(action: onTogglePlayPause, size: 44, prominent: true) {
                        Group {
                            if playbackState == .playing {
                                LucideIcon(Lucide.Pause(), size: 18, lineWidth: 2.0, filled: true)
                            } else {
                                LucideIcon(Lucide.Play(), size: 18, lineWidth: 2.0, filled: true)
                                    .offset(x: 1)
                            }
                        }
                        .foregroundStyle(.white)
                    }

                    IslandControlButton(action: onNext, size: 36) {
                        LucideIcon(Lucide.SkipForward(), size: 16, lineWidth: 2.0, filled: true)
                            .foregroundStyle(.white.opacity(0.92))
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(18)
        }
        .frame(width: 248)
        .onHover { hovering in
            onInteractionChanged(hovering)
        }
    }

    @ViewBuilder
    private func artworkThumbnail(size: CGFloat) -> some View {
        Group {
            if let nsImage = artwork.thumbnailImage ?? artwork.image {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .id(artwork.visualKey)
                    .transition(.opacity.animation(.easeInOut(duration: 0.35)))
            } else {
                ZStack {
                    LinearGradient(
                        colors: [artwork.palette.primary.opacity(0.72), artwork.palette.secondary.opacity(0.72)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    LucideIcon(Lucide.Disc(), size: 34, lineWidth: 1.6)
                        .foregroundStyle(.white.opacity(0.72))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.26), radius: 12, x: 0, y: 6)
        .opacity(playbackState == .playing ? 1.0 : 0.88)
    }

    public static func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

/// Isolated ticker updating ONLY the progress bar (via GPU scaleX) and MM:SS timestamps.
private struct IslandProgressTicker: View {
    @ObservedObject var musicService: MusicDetectionService
    let trackKey: String
    let duration: TimeInterval
    let isPlaying: Bool
    let isPositionReliable: Bool
    let onSeek: (TimeInterval) -> Void
    let onInteractionChanged: (Bool) -> Void

    @State private var isScrubbing = false
    @State private var scrubFraction: Double = 0
    @State private var isHoveringProgress = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: isPlaying ? 0.2 : 1.0)) { timeline in
            let currentPos = musicService.currentPosition(at: timeline.date)
            let effectiveDuration = max(1, duration)
            let displayedPos = isPositionReliable ? (isScrubbing ? scrubFraction * effectiveDuration : min(effectiveDuration, max(0, currentPos))) : 0
            let progress: Double = {
                guard isPositionReliable, duration > 0 else { return 0 }
                if isScrubbing { return min(1, max(0, scrubFraction)) }
                return min(1, max(0, currentPos / effectiveDuration))
            }()

            VStack(spacing: 6) {
                GeometryReader { geo in
                    let width = max(1, geo.size.width)
                    let barHeight: CGFloat = (isHoveringProgress || isScrubbing) ? 5.5 : 4.0

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.18))
                            .frame(height: barHeight)

                        Capsule()
                            .fill(Color.white.opacity(0.92))
                            .frame(width: width, height: barHeight)
                            .scaleEffect(x: max(0.001, progress), y: 1.0, anchor: .leading)
                            .opacity(progress > 0 ? 1.0 : 0.0)
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        isHoveringProgress = hovering
                    }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard isPositionReliable, duration > 0 else { return }
                                isScrubbing = true
                                scrubFraction = min(1, max(0, value.location.x / width))
                                onInteractionChanged(true)
                            }
                            .onEnded { value in
                                guard isPositionReliable, duration > 0 else {
                                    isScrubbing = false
                                    return
                                }
                                let finalFraction = min(1, max(0, value.location.x / width))
                                isScrubbing = false
                                onSeek(finalFraction * effectiveDuration)
                                onInteractionChanged(false)
                            }
                    )
                }
                .frame(height: 12)

                HStack {
                    Text(isPositionReliable ? FloatingMusicIsland.formatTime(displayedPos) : "--:--")
                    Spacer()
                    Text(duration > 0 ? FloatingMusicIsland.formatTime(duration) : "--:--")
                }
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.68))
            }
        }
        .onChange(of: trackKey) { _, _ in
            if isScrubbing {
                isScrubbing = false
                onInteractionChanged(false)
            }
        }
    }
}

private struct PlatformIndicator: View {
    let platform: MusicPlatform

    private var accentDot: Color {
        switch platform {
        case .spotify: return Color(red: 0.23, green: 0.84, blue: 0.46)
        case .appleMusic: return Color(red: 0.98, green: 0.34, blue: 0.45)
        case .youtubeMusic: return Color(red: 1.0, green: 0.32, blue: 0.28)
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(accentDot)
                .frame(width: 5.5, height: 5.5)
            Text(platform.displayName)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.68))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(Color.white.opacity(0.09)))
    }
}

private struct IslandControlButton<Icon: View>: View {
    let action: () -> Void
    let size: CGFloat
    var prominent: Bool = false
    @ViewBuilder let icon: () -> Icon

    @State private var isHovering = false
    @State private var isPressed = false

    var body: some View {
        Button {
            action()
        } label: {
            ZStack {
                Circle()
                    .fill(
                        Color.white.opacity(
                            prominent
                            ? (isHovering ? 0.26 : 0.17)
                            : (isHovering ? 0.15 : 0.06)
                        )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                Color.white.opacity(prominent ? 0.26 : (isHovering ? 0.18 : 0.04)),
                                lineWidth: 0.75
                            )
                    )
                icon()
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in isPressed = true }
                .onEnded { _ in isPressed = false }
        )
        .opacity(isPressed ? 0.75 : 1.0)
    }
}
