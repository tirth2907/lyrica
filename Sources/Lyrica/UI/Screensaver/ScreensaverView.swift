import SwiftUI

/// High-performance stationary native macOS screensaver composition.
/// Decouples background artwork, 1s clock, 0.2s island ticker, LED perimeter pulses,
/// and exact-timestamp conversational lyrics so zero idle frame-rate churn occurs.
public struct ScreensaverView: View {
    @ObservedObject public var musicService: MusicDetectionService
    @ObservedObject public var lyricsService: LyricsRetrievalService
    @ObservedObject public var artworkService: AlbumArtworkService
    @ObservedObject public var settings: SettingsManager
    @ObservedObject public var playbackCoordinator: LyricsPlaybackCoordinator

    public let topSafeInset: CGFloat
    public let onControlInteractionChanged: (Bool) -> Void
    public let onDismissRequested: () -> Void

    public init(
        musicService: MusicDetectionService,
        lyricsService: LyricsRetrievalService,
        artworkService: AlbumArtworkService,
        settings: SettingsManager,
        playbackCoordinator: LyricsPlaybackCoordinator,
        topSafeInset: CGFloat = 0,
        onControlInteractionChanged: @escaping (Bool) -> Void,
        onDismissRequested: @escaping () -> Void
    ) {
        self.musicService = musicService
        self.lyricsService = lyricsService
        self.artworkService = artworkService
        self.settings = settings
        self.playbackCoordinator = playbackCoordinator
        self.topSafeInset = topSafeInset
        self.onControlInteractionChanged = onControlInteractionChanged
        self.onDismissRequested = onDismissRequested
    }

    public var body: some View {
        GeometryReader { geo in
            let sideMargin = max(24, min(48, geo.size.width * 0.03))
            let maxAvailableRightWidth = max(320, geo.size.width - sideMargin * 2 - (settings.floatingIslandVisible ? 276 : 0))
            let chatColumnWidth: CGFloat = {
                switch settings.visualExperience {
                case .kinetic:
                    return min(maxAvailableRightWidth, min(740, max(380, geo.size.width * 0.54)))
                case .constellation:
                    return min(maxAvailableRightWidth, min(700, max(360, geo.size.width * 0.50)))
                case .conversation:
                    return min(maxAvailableRightWidth, min(540, max(320, geo.size.width * 0.40)))
                }
            }()
            let topClockPadding = max(20, topSafeInset + 10)
            let clockHeight: CGFloat = 136
            let bodySpacing: CGFloat = 8
            let bottomPadding: CGFloat = 28
            let headerTotalHeight = topClockPadding + clockHeight + bodySpacing
            let availableBodyHeight = max(220, geo.size.height - headerTotalHeight - bottomPadding)

            ZStack(alignment: .top) {
                // 1. Static cached edge-to-edge album artwork texture
                DynamicBackgroundEngine(
                    artwork: artworkService.currentArtwork,
                    blurIntensity: settings.backgroundBlurIntensity,
                    brightness: settings.backgroundBrightness
                )

                // 2. Zero-blur hardware gradient LED border driven only by lyric pulse transitions
                LEDPerimeterWrapper(
                    palette: artworkService.currentArtwork.palette,
                    playbackState: musicService.playbackState,
                    playbackCoordinator: playbackCoordinator,
                    animationIntensity: settings.animationIntensity
                )

                // 3. Constrained main layout (Clock + Left Island + Right Conversational Lyrics)
                VStack(spacing: 0) {
                    ClockBeatWrapper(
                        playbackState: musicService.playbackState,
                        palette: artworkService.currentArtwork.palette,
                        playbackCoordinator: playbackCoordinator,
                        animationIntensity: settings.animationIntensity
                    )
                    .padding(.top, topClockPadding)
                    .padding(.horizontal, sideMargin)

                    Spacer().frame(height: bodySpacing)

                    if let track = musicService.currentTrack {
                        HStack(alignment: .center, spacing: 0) {
                            if settings.floatingIslandVisible {
                                VStack(spacing: 0) {
                                    Spacer()
                                        .frame(height: availableBodyHeight * 0.14)

                                    FloatingMusicIsland(
                                        track: track,
                                        artwork: artworkService.currentArtwork,
                                        playbackState: musicService.playbackState,
                                        musicService: musicService,
                                        isPositionReliable: musicService.isPositionReliable,
                                        onPrevious: {
                                            Task { await musicService.previousTrack() }
                                        },
                                        onTogglePlayPause: {
                                            Task { await musicService.togglePlayPause() }
                                        },
                                        onNext: {
                                            Task { await musicService.nextTrack() }
                                        },
                                        onSeek: { target in
                                            Task { await musicService.seek(to: target) }
                                        },
                                        onInteractionChanged: onControlInteractionChanged
                                    )

                                    Spacer(minLength: 0)
                                }
                                .frame(height: availableBodyHeight)
                            }

                            Spacer(minLength: 28)

                            LyricsStageView(
                                track: track,
                                lyrics: lyricsService.currentLyrics,
                                isLoading: lyricsService.isLoading,
                                isPositionReliable: musicService.isPositionReliable,
                                playbackState: musicService.playbackState,
                                visualExperience: settings.visualExperience,
                                animationIntensity: settings.animationIntensity,
                                palette: artworkService.currentArtwork.palette,
                                wordLevelSyncEnabled: settings.wordLevelSyncEnabled,
                                playbackCoordinator: playbackCoordinator,
                                onSeekToTime: { target in
                                    Task { await musicService.seek(to: target) }
                                }
                            )
                            .frame(width: chatColumnWidth, height: availableBodyHeight)
                            .clipped()
                        }
                        .padding(.horizontal, sideMargin)
                        .frame(height: availableBodyHeight)
                    } else {
                        LucideIcon(Lucide.Disc(), size: 34, lineWidth: 1.4)
                            .foregroundStyle(.white.opacity(0.28))
                            .frame(maxWidth: .infinity, minHeight: availableBodyHeight, maxHeight: availableBodyHeight)
                    }

                    Color.clear
                        .frame(height: bottomPadding)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .onAppear {
            playbackCoordinator.evaluateAndScheduleNext()
        }
    }
}

/// Scopes `beatEvent` observation for the clock typography so beat waves never invalidate the lyrics or island.
private struct ClockBeatWrapper: View {
    let playbackState: PlaybackState
    let palette: ArtworkPalette
    @ObservedObject var playbackCoordinator: LyricsPlaybackCoordinator
    let animationIntensity: Double

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { clockTimeline in
            TopStatusBar(
                currentDate: clockTimeline.date,
                playbackState: playbackState,
                palette: palette,
                beatEvent: playbackCoordinator.beatEvent,
                animationIntensity: animationIntensity
            )
        }
    }
}

/// Scopes `beatEvent` observation so LED border pulses never invalidate the lyrics or island.
private struct LEDPerimeterWrapper: View {
    let palette: ArtworkPalette
    let playbackState: PlaybackState
    @ObservedObject var playbackCoordinator: LyricsPlaybackCoordinator
    let animationIntensity: Double

    var body: some View {
        AmbientLEDBorder(
            palette: palette,
            playbackState: playbackState,
            beatEvent: playbackCoordinator.beatEvent,
            animationIntensity: animationIntensity
        )
    }
}

/// Secondary display backdrop when multiple monitors are connected.
public struct SecondaryScreensaverView: View {
    @ObservedObject public var artworkService: AlbumArtworkService
    @ObservedObject public var settings: SettingsManager
    public let playbackState: PlaybackState

    public init(
        artworkService: AlbumArtworkService,
        settings: SettingsManager,
        playbackState: PlaybackState = .stopped
    ) {
        self.artworkService = artworkService
        self.settings = settings
        self.playbackState = playbackState
    }

    public var body: some View {
        ZStack {
            DynamicBackgroundEngine(
                artwork: artworkService.currentArtwork,
                blurIntensity: min(1.0, settings.backgroundBlurIntensity + 0.12),
                brightness: settings.backgroundBrightness * 0.85
            )
            AmbientLEDBorder(
                palette: artworkService.currentArtwork.palette,
                playbackState: playbackState,
                beatEvent: .zero,
                animationIntensity: settings.animationIntensity
            )
        }
        .ignoresSafeArea()
    }
}
