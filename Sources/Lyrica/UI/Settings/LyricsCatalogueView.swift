import SwiftUI

// MARK: - Curated Demo Track for Safe Isolated Previews

/// Deterministic timed lyrics & atmospheric palette used when previewing any of the three
/// signature visual experiences without disturbing live music or active screensaver state.
public enum CatalogueDemoTrack {
    public static let trackKey = "lyrica-catalogue-demo-midnight-signal"
    public static let title = "Midnight Signal"
    public static let artist = "Lyrica Studio"
    public static let duration: TimeInterval = 22.8

    public static let palette = ArtworkPalette(
        deepBase: Color(red: 0.04, green: 0.05, blue: 0.10),
        primary: Color(red: 0.14, green: 0.25, blue: 0.44),
        secondary: Color(red: 0.27, green: 0.15, blue: 0.39),
        accent: Color(red: 0.36, green: 0.72, blue: 0.98)
    )

    public static let document: LyricsDocument = {
        let rawLines: [(start: TimeInterval, end: TimeInterval, text: String)] = [
            (1.6, 5.0, "Golden reflections drift across midnight glass"),
            (5.1, 8.5, "Every quiet syllable finds its own pulse"),
            (8.6, 12.1, "Stars draw constellations out of passing sound"),
            (12.2, 15.6, "Soft echoes linger in the evening air"),
            (15.7, 19.1, "Wait for the chorus where the lights align"),
            (19.2, 22.6, "Music turns every phrase into living light")
        ]

        let lyricLines: [LyricLine] = rawLines.enumerated().map { lineIdx, spec in
            let tokens = spec.text.split(separator: " ").map(String.init)
            let span = max(0.8, (spec.end - spec.start) - 0.25)
            let step = span / Double(max(1, tokens.count))

            let words: [LyricWord] = tokens.enumerated().map { wordIdx, token in
                let wStart = spec.start + (Double(wordIdx) * step)
                let wEnd = min(spec.end, wStart + max(0.18, step * 0.92))
                return LyricWord(
                    id: lineIdx * 100 + wordIdx,
                    text: token,
                    startTime: wStart,
                    endTime: wEnd
                )
            }

            return LyricLine(
                id: lineIdx,
                startTime: spec.start,
                endTime: spec.end,
                text: spec.text,
                words: words,
                isInstrumental: false
            )
        }

        return LyricsDocument(
            trackIdentityKey: trackKey,
            title: title,
            artist: artist,
            lines: lyricLines,
            plainLines: lyricLines.map(\.text),
            syncKind: .wordSynced,
            source: "Lyrica Catalogue Preview"
        )
    }()
}

// MARK: - Main Lyrics Catalogue View

/// Curated creative gallery showcasing Lyrica's three signature lyric visualization experiences.
public struct LyricsCatalogueView: View {
    @ObservedObject public var settings: SettingsManager
    @ObservedObject public var musicService: MusicDetectionService
    @ObservedObject public var lyricsService: LyricsRetrievalService
    @ObservedObject public var artworkService: AlbumArtworkService
    public let playbackCoordinator: LyricsPlaybackCoordinator?

    @State private var previewMode: LyricsVisualExperience?
    @State private var hoveredMode: LyricsVisualExperience?

    private let columns = [
        GridItem(.adaptive(minimum: 262, maximum: 340), spacing: 20, alignment: .top)
    ]

    public init(
        settings: SettingsManager,
        musicService: MusicDetectionService,
        lyricsService: LyricsRetrievalService,
        artworkService: AlbumArtworkService,
        playbackCoordinator: LyricsPlaybackCoordinator? = nil
    ) {
        self.settings = settings
        self.musicService = musicService
        self.lyricsService = lyricsService
        self.artworkService = artworkService
        self.playbackCoordinator = playbackCoordinator
    }

    public var body: some View {
        ZStack {
            catalogueBackdrop
                .ignoresSafeArea()

            VStack(spacing: 0) {
                catalogueHeader
                    .padding(.horizontal, 26)
                    .padding(.top, 22)
                    .padding(.bottom, 18)

                ScrollView(.vertical, showsIndicators: true) {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(LyricsVisualExperience.allCases) { mode in
                            CatalogueModeCard(
                                mode: mode,
                                isSelected: settings.visualExperience == mode,
                                isHovered: hoveredMode == mode,
                                isPreviewSuspended: previewMode != nil,
                                onHoverChanged: { hovering in
                                    hoveredMode = hovering ? mode : (hoveredMode == mode ? nil : hoveredMode)
                                },
                                onPreview: {
                                    withAnimation(.easeOut(duration: 0.22)) {
                                        previewMode = mode
                                    }
                                },
                                onSelect: {
                                    settings.visualExperience = mode
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 26)
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                }
            }
            .opacity(previewMode == nil ? 1.0 : 0.14)
            .allowsHitTesting(previewMode == nil)

            if let mode = previewMode {
                CatalogueModePreviewModal(
                    mode: mode,
                    settings: settings,
                    musicService: musicService,
                    lyricsService: lyricsService,
                    artworkService: artworkService,
                    playbackCoordinator: playbackCoordinator,
                    onSelectMode: {
                        settings.visualExperience = mode
                    },
                    onClose: {
                        withAnimation(.easeOut(duration: 0.2)) {
                            previewMode = nil
                        }
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
                .zIndex(20)
            }
        }
        .onExitCommand {
            if previewMode != nil {
                withAnimation(.easeOut(duration: 0.2)) {
                    previewMode = nil
                }
            }
        }
    }

    private var catalogueBackdrop: some View {
        ZStack {
            Color(red: 0.042, green: 0.048, blue: 0.078)

            RadialGradient(
                stops: [
                    .init(color: modeAmbientAccent.opacity(0.24), location: 0.0),
                    .init(color: Color(red: 0.12, green: 0.15, blue: 0.28).opacity(0.16), location: 0.48),
                    .init(color: .clear, location: 1.0)
                ],
                center: .topLeading,
                startRadius: 20,
                endRadius: 680
            )

            RadialGradient(
                stops: [
                    .init(color: Color(red: 0.25, green: 0.14, blue: 0.36).opacity(0.22), location: 0.0),
                    .init(color: .clear, location: 1.0)
                ],
                center: .bottomTrailing,
                startRadius: 30,
                endRadius: 560
            )
        }
    }

    private var modeAmbientAccent: Color {
        if let track = musicService.currentTrack,
           artworkService.currentArtwork.trackIdentityKey == track.identityKey {
            return artworkService.currentArtwork.palette.accent
        }
        return CatalogueDemoTrack.palette.accent
    }

    private var catalogueHeader: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Lyrics Catalogue")
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.96))

                Text("Three signature ways to experience your music in motion.")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.66))
            }

            Spacer(minLength: 12)

            HStack(spacing: 9) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.38, green: 0.85, blue: 0.72))

                VStack(alignment: .leading, spacing: 1) {
                    Text("ACTIVE EXPERIENCE")
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.50))

                    Text("\(settings.visualExperience.catalogueNumber). \(settings.visualExperience.displayName)")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.94))
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
            )
        }
    }
}

// MARK: - Gallery Mode Card

private struct CatalogueModeCard: View {
    let mode: LyricsVisualExperience
    let isSelected: Bool
    let isHovered: Bool
    let isPreviewSuspended: Bool
    let onHoverChanged: (Bool) -> Void
    let onPreview: () -> Void
    let onSelect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            // Miniature live visual demonstration
            ZStack(alignment: .top) {
                CatalogueMiniaturePreview(
                    mode: mode,
                    isHovered: isHovered,
                    isPaused: isPreviewSuspended
                )
                .frame(height: 178)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(isHovered ? 0.24 : 0.13), lineWidth: 0.85)
                )

                HStack(spacing: 6) {
                    Text(mode.catalogueNumber)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.50)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))

                    Spacer()

                    if isSelected {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                            Text("Active")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.22, green: 0.64, blue: 0.96),
                                        Color(red: 0.34, green: 0.46, blue: 0.94)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                        )
                    }
                }
                .padding(10)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .onTapGesture(perform: onPreview)

            // Numbered Title & Meaningful Description
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(mode.catalogueNumber).")
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color(red: 0.56, green: 0.80, blue: 1.0).opacity(0.86))

                    Text(mode.displayName)
                        .font(.system(size: 17.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.96))
                        .lineLimit(1)
                }

                Text(mode.subtitle)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineSpacing(3.0)
                    .lineLimit(4)
                    .frame(height: 68, alignment: .topLeading)
            }

            // Action Buttons
            HStack(spacing: 10) {
                Button(action: onPreview) {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Preview")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(.white.opacity(0.93))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.15), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)

                Button(action: onSelect) {
                    HStack(spacing: 5) {
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                        }
                        Text(isSelected ? "Selected" : "Use Mode")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(isSelected ? Color.white.opacity(0.96) : Color(red: 0.05, green: 0.07, blue: 0.12))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(
                                isSelected
                                    ? AnyShapeStyle(Color(red: 0.26, green: 0.62, blue: 0.96).opacity(0.34))
                                    : AnyShapeStyle(Color.white.opacity(0.94))
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                isSelected ? Color(red: 0.42, green: 0.76, blue: 1.0).opacity(0.75) : Color.clear,
                                lineWidth: 1.0
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(isSelected)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.white.opacity(isSelected ? 0.085 : (isHovered ? 0.07 : 0.045)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? Color(red: 0.38, green: 0.74, blue: 1.0).opacity(0.76)
                        : Color.white.opacity(isHovered ? 0.22 : 0.11),
                    lineWidth: isSelected ? 1.45 : 0.85
                )
        )
        .shadow(
            color: isSelected ? Color(red: 0.25, green: 0.58, blue: 0.96).opacity(0.24) : Color.black.opacity(0.28),
            radius: isHovered || isSelected ? 16 : 8,
            y: 5
        )
        .scaleEffect(isHovered ? 1.01 : 1.0)
        .animation(.easeOut(duration: 0.18), value: isHovered)
        .animation(.easeOut(duration: 0.2), value: isSelected)
        .onHover(perform: onHoverChanged)
    }
}

// MARK: - Miniature Card Animations (Distinctive Visual Language Per Mode)

private struct CatalogueMiniaturePreview: View {
    let mode: LyricsVisualExperience
    let isHovered: Bool
    let isPaused: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: isHovered ? 0.85 : 1.45)) { context in
            let step = isPaused ? 0 : Int((context.date.timeIntervalSinceReferenceDate / (isHovered ? 0.85 : 1.45)).rounded(.down))

            ZStack {
                miniatureBackdrop

                switch mode {
                case .conversation:
                    miniDialogues(step: step)
                case .constellation:
                    miniCelestial(step: step)
                case .kinetic:
                    miniKinetic(step: step)
                }
            }
            .animation(.easeOut(duration: 0.24), value: step)
        }
        .drawingGroup(opaque: true)
    }

    private var miniatureBackdrop: some View {
        let colors: (Color, Color, Color) = {
            switch mode {
            case .conversation:
                return (Color(red: 0.06, green: 0.08, blue: 0.15), Color(red: 0.10, green: 0.07, blue: 0.17), Color(red: 0.30, green: 0.58, blue: 0.98))
            case .constellation:
                return (Color(red: 0.02, green: 0.03, blue: 0.08), Color(red: 0.06, green: 0.08, blue: 0.18), Color(red: 0.42, green: 0.74, blue: 1.0))
            case .kinetic:
                return (Color(red: 0.08, green: 0.05, blue: 0.10), Color(red: 0.14, green: 0.08, blue: 0.16), Color(red: 0.94, green: 0.56, blue: 0.48))
            }
        }()

        return ZStack {
            LinearGradient(
                colors: [colors.0, colors.1],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [colors.2.opacity(0.32), .clear],
                center: .center,
                startRadius: 10,
                endRadius: 165
            )
        }
    }

    private func miniDialogues(step: Int) -> some View {
        let activeIdx = abs(step) % 3

        return VStack(spacing: 8) {
            Spacer(minLength: 28)
            HStack {
                Text("Reflections drift")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
                    .opacity(activeIdx == 0 ? 0.98 : 0.44)
                Spacer()
            }
            HStack {
                Spacer()
                Text("across midnight glass")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color(red: 0.30, green: 0.64, blue: 0.98).opacity(0.32)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7))
                    .opacity(activeIdx == 1 ? 1.0 : 0.48)
            }
            HStack {
                Text("Every note finds its pulse")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
                    .opacity(activeIdx == 2 ? 0.98 : 0.44)
                Spacer()
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }

    private func miniCelestial(step: Int) -> some View {
        // Progressive Cassiopeia W-formation sculpted strictly from revealed word-stars (zero pre-drawn empty dots)
        let points: [(CGFloat, CGFloat, String)] = [
            (0.17, 0.36, "Stars"),
            (0.35, 0.65, "form"),
            (0.52, 0.44, "living"),
            (0.69, 0.68, "sky"),
            (0.84, 0.34, "lines")
        ]
        // Cycle cleanly from 1 -> 2 -> 3 -> 4 -> 5 connected words forming the constellation
        let visibleCount = (abs(step) % points.count) + 1
        let activeIdx = visibleCount - 1

        return GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            Canvas { context, _ in
                let tinyStars: [(CGFloat, CGFloat)] = [(0.10, 0.22), (0.48, 0.20), (0.76, 0.24), (0.24, 0.82), (0.88, 0.78)]
                for star in tinyStars {
                    let rect = CGRect(x: star.0 * w, y: star.1 * h, width: 1.5, height: 1.5)
                    context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.28)))
                }

                if visibleCount > 1 {
                    var path = Path()
                    for i in 0..<(visibleCount - 1) {
                        let a = CGPoint(x: points[i].0 * w, y: points[i].1 * h + 6)
                        let b = CGPoint(x: points[i + 1].0 * w, y: points[i + 1].1 * h + 6)
                        path.move(to: a)
                        path.addLine(to: b)
                    }
                    context.stroke(path, with: .color(Color(red: 0.56, green: 0.82, blue: 1.0).opacity(0.46)), lineWidth: 0.95)
                }

                for idx in 0..<visibleCount {
                    let pt = points[idx]
                    let center = CGPoint(x: pt.0 * w, y: pt.1 * h + 6)
                    let isActive = (idx == activeIdx)
                    let r: CGFloat = isActive ? 15 : 10
                    let halo = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                    context.fill(
                        Path(ellipseIn: halo),
                        with: .color(Color(red: 0.45, green: 0.82, blue: 1.0).opacity(isActive ? 0.24 : 0.12))
                    )
                }
            }

            ForEach(Array(points.enumerated()), id: \.offset) { idx, pt in
                let isVisible = idx < visibleCount
                let isCurrent = (idx == activeIdx)
                Text(pt.2)
                    .font(.system(size: 11.5, weight: .semibold, design: .serif))
                    .foregroundStyle(.white)
                    .opacity(isVisible ? (isCurrent ? 1.0 : 0.74) : 0.0)
                    .scaleEffect(isVisible ? (isCurrent ? 1.08 : 0.96) : 0.45)
                    .position(x: pt.0 * w, y: pt.1 * h + 6)
            }
        }
    }

    private func miniKinetic(step: Int) -> some View {
        let phase = abs(step) % 4

        return GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // Constant foregroundStyle + GPU-only view opacity/offset/scale/rotation (zero glyph redraw)
                Text("PULSE")
                    .font(.system(size: 38, weight: .black, design: .default).width(.compressed))
                    .tracking(-1.0)
                    .foregroundStyle(.white)
                    .opacity(phase == 1 ? 0.16 : 0.08)
                    .rotationEffect(.degrees(phase == 2 ? -6 : -3))
                    .scaleEffect(phase == 3 ? 1.12 : 1.0)
                    .position(x: w * 0.64, y: h * 0.44)

                Text("falling")
                    .font(.system(size: 9.5, weight: .light, design: .monospaced))
                    .tracking(2.0)
                    .foregroundStyle(Color(red: 0.96, green: 0.78, blue: 0.68))
                    .opacity(phase == 3 ? 0.18 : 0.86)
                    .rotationEffect(.degrees(phase == 0 ? -8 : 6))
                    .offset(x: phase == 2 ? -w * 0.04 : 0, y: CGFloat(phase) * h * 0.19)
                    .position(x: w * 0.28, y: h * 0.24)

                Text("ACROSS NIGHT")
                    .font(.system(size: 8.5, weight: .medium, design: .default).width(.expanded))
                    .tracking(3.2)
                    .foregroundStyle(.white)
                    .opacity(0.68)
                    .offset(x: phase == 0 ? w * 0.06 : (phase == 1 ? 0 : -w * 0.06))
                    .position(x: w * 0.60, y: h * 0.28)

                Text("Midnight")
                    .font(.system(size: 30, weight: .black, design: .serif))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.white, Color(red: 0.98, green: 0.74, blue: 0.66)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .scaleEffect(phase == 1 ? 1.08 : (phase == 2 ? 0.92 : (phase == 3 ? 0.96 : 1.0)))
                    .rotationEffect(.degrees(phase == 3 ? 2.5 : -1.5))
                    .position(x: w * 0.48, y: h * 0.56)

                Text("turns to light")
                    .font(.system(size: 13.5, weight: .regular, design: .serif).italic())
                    .foregroundStyle(.white)
                    .opacity(phase == 0 ? 0.48 : 0.92)
                    .offset(x: phase == 1 ? 8 : -4)
                    .position(x: w * 0.64, y: h * 0.79)
            }
        }
        .clipped()
    }
}

// MARK: - Interactive Full Mode Preview Overlay

private struct CatalogueModePreviewModal: View {
    let mode: LyricsVisualExperience
    @ObservedObject var settings: SettingsManager
    @ObservedObject var musicService: MusicDetectionService
    @ObservedObject var lyricsService: LyricsRetrievalService
    @ObservedObject var artworkService: AlbumArtworkService
    let playbackCoordinator: LyricsPlaybackCoordinator?
    let onSelectMode: () -> Void
    let onClose: () -> Void

    @State private var accumulatedTime: TimeInterval = 2.0
    @State private var resumeUptime: TimeInterval? = ProcessInfo.processInfo.systemUptime
    @State private var isPlaying: Bool = true
    @State private var useLiveTrack: Bool = false

    @StateObject private var previewConversationEngine = LiveChatConversationEngine()
    @StateObject private var previewConstellationEngine = ConstellationEngine()
    @StateObject private var previewKineticEngine = KineticEngine()

    private var canMirrorLiveTrack: Bool {
        guard playbackCoordinator != nil,
              let track = musicService.currentTrack,
              let docs = lyricsService.currentLyrics,
              docs.trackIdentityKey == track.identityKey,
              !docs.lines.isEmpty,
              musicService.isPositionReliable else {
            return false
        }
        return true
    }

    private var isMirroringLive: Bool {
        useLiveTrack && canMirrorLiveTrack
    }

    private var activeDocument: LyricsDocument {
        if isMirroringLive, let docs = lyricsService.currentLyrics {
            return docs
        }
        return CatalogueDemoTrack.document
    }

    private var activePalette: ArtworkPalette {
        if isMirroringLive,
           let track = musicService.currentTrack,
           artworkService.currentArtwork.trackIdentityKey == track.identityKey {
            return artworkService.currentArtwork.palette
        }
        return CatalogueDemoTrack.palette
    }

    private var activeTrackMeta: (title: String, artist: String) {
        if isMirroringLive, let track = musicService.currentTrack {
            return (track.title, track.artist.isEmpty ? track.platform.displayName : track.artist)
        }
        return (CatalogueDemoTrack.title, CatalogueDemoTrack.artist)
    }

    private var isSelectedAsScreensaver: Bool {
        settings.visualExperience == mode
    }

    var body: some View {
        ZStack {
            previewBackdrop
                .ignoresSafeArea()

            VStack(spacing: 0) {
                previewTopBar
                    .padding(.horizontal, 22)
                    .padding(.top, 16)
                    .padding(.bottom, 10)

                Divider()
                    .overlay(Color.white.opacity(0.08))

                TimelineView(.animation(minimumInterval: mode == .kinetic ? (1.0 / 30.0) : 0.06, paused: !(isPlaying || isMirroringLive))) { _ in
                    let nowUptime = ProcessInfo.processInfo.systemUptime
                    let livePos = isMirroringLive
                        ? (playbackCoordinator?.currentEvaluationPosition() ?? 0)
                        : computedDemoTime(atUptime: nowUptime)
                    let motionClock = isMirroringLive
                        ? (playbackCoordinator?.currentKineticMotionTime(atWallUptime: nowUptime) ?? livePos)
                        : livePos
                    let doc = activeDocument
                    let syncState = LyricsSynchronizationEngine.evaluate(
                        document: doc,
                        at: livePos,
                        wordLevelSyncEnabled: settings.wordLevelSyncEnabled
                    )
                    let tickBucket = Int((livePos * 15.0).rounded())

                    ZStack {
                        previewStage(
                            document: doc,
                            syncState: syncState,
                            motionTime: motionClock
                        )
                        .padding(.horizontal, 28)
                        .padding(.vertical, 16)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onAppear {
                        syncStatefulPreviewEngines(
                            document: doc,
                            syncState: syncState,
                            position: livePos,
                            motionTime: motionClock
                        )
                    }
                    .onChange(of: tickBucket) { _, _ in
                        if !isMirroringLive {
                            syncStatefulPreviewEngines(
                                document: doc,
                                syncState: syncState,
                                position: livePos,
                                motionTime: motionClock
                            )
                        }
                    }
                    .onChange(of: mode) { _, _ in
                        syncStatefulPreviewEngines(
                            document: doc,
                            syncState: syncState,
                            position: livePos,
                            motionTime: motionClock
                        )
                    }

                    Divider()
                        .overlay(Color.white.opacity(0.08))

                    previewControlBar(currentTime: livePos)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 13)
                }
            }
        }
    }

    @ViewBuilder
    private func previewStage(
        document: LyricsDocument,
        syncState: LyricsSyncState,
        motionTime: TimeInterval
    ) -> some View {
        switch mode {
        case .conversation:
            if isMirroringLive, let coordinator = playbackCoordinator {
                ConversationalLyricsView(
                    conversationEngine: coordinator.conversationEngine,
                    playbackCoordinator: coordinator,
                    isPlaying: musicService.playbackState == .playing,
                    palette: activePalette,
                    wordLevelEnabled: settings.wordLevelSyncEnabled,
                    onSeekToLine: { _ in }
                )
                .frame(maxWidth: 560)
            } else {
                ConversationalLyricsView(
                    conversationEngine: previewConversationEngine,
                    playbackCoordinator: nil,
                    activeWordOverride: syncState.activeWordIndex,
                    explicitPosition: motionTime,
                    isPlaying: isPlaying,
                    palette: activePalette,
                    wordLevelEnabled: settings.wordLevelSyncEnabled,
                    onSeekToLine: seekDemo(to:)
                )
                .frame(maxWidth: 560)
            }

        case .constellation:
            if isMirroringLive, let coordinator = playbackCoordinator {
                ConstellationLyricsView(
                    constellationEngine: coordinator.constellationEngine,
                    playbackCoordinator: coordinator,
                    playbackState: musicService.playbackState,
                    palette: activePalette,
                    animationIntensity: settings.animationIntensity,
                    wordLevelEnabled: settings.wordLevelSyncEnabled,
                    onSeekToTime: { _ in }
                )
                .frame(maxWidth: 740)
            } else {
                ConstellationLyricsView(
                    constellationEngine: previewConstellationEngine,
                    playbackCoordinator: nil,
                    explicitMotionTime: motionTime,
                    explicitWordIndex: syncState.activeWordIndex,
                    playbackState: isPlaying ? .playing : .paused,
                    palette: activePalette,
                    animationIntensity: settings.animationIntensity,
                    wordLevelEnabled: settings.wordLevelSyncEnabled,
                    onSeekToTime: seekDemo(to:)
                )
                .frame(maxWidth: 740)
            }

        case .kinetic:
            if isMirroringLive, let coordinator = playbackCoordinator {
                KineticLyricsView(
                    kineticEngine: coordinator.kineticEngine,
                    playbackCoordinator: coordinator,
                    playbackState: musicService.playbackState,
                    palette: activePalette,
                    animationIntensity: settings.animationIntensity,
                    onSeekToTime: { _ in }
                )
                .frame(maxWidth: 780)
            } else {
                KineticLyricsView(
                    kineticEngine: previewKineticEngine,
                    playbackCoordinator: nil,
                    explicitMotionTime: motionTime,
                    playbackState: isPlaying ? .playing : .paused,
                    palette: activePalette,
                    animationIntensity: settings.animationIntensity,
                    onSeekToTime: seekDemo(to:)
                )
                .frame(maxWidth: 780)
            }
        }
    }

    private var previewBackdrop: some View {
        ZStack {
            activePalette.deepBase

            RadialGradient(
                stops: [
                    .init(color: activePalette.primary.opacity(0.45), location: 0.0),
                    .init(color: .clear, location: 1.0)
                ],
                center: .topLeading,
                startRadius: 20,
                endRadius: 680
            )

            RadialGradient(
                stops: [
                    .init(color: activePalette.secondary.opacity(0.40), location: 0.0),
                    .init(color: .clear, location: 1.0)
                ],
                center: .bottomTrailing,
                startRadius: 20,
                endRadius: 640
            )
        }
    }

    private var previewTopBar: some View {
        HStack(spacing: 14) {
            Button(action: onClose) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11.5, weight: .bold))
                    Text("Back to Catalogue")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color.white.opacity(0.09)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
            }
            .buttonStyle(.plain)

            Spacer()

            VStack(spacing: 2) {
                HStack(spacing: 8) {
                    Text("\(mode.catalogueNumber). \(mode.displayName)")
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.97))

                    Text(mode.categoryLabel)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.74))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }

                let meta = activeTrackMeta
                Text("\(meta.title) — \(meta.artist) \(isMirroringLive ? "• Mirroring Live Song" : "• Safe Isolated Demo")")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.56))
            }

            Spacer()

            Button(action: onSelectMode) {
                HStack(spacing: 6) {
                    Image(systemName: isSelectedAsScreensaver ? "checkmark.circle.fill" : "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                    Text(isSelectedAsScreensaver ? "Active Mode" : "Use This Mode")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(isSelectedAsScreensaver ? Color.white : Color(red: 0.05, green: 0.07, blue: 0.12))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule().fill(
                        isSelectedAsScreensaver
                            ? AnyShapeStyle(Color(red: 0.24, green: 0.68, blue: 0.56).opacity(0.42))
                            : AnyShapeStyle(Color.white.opacity(0.95))
                    )
                )
                .overlay(
                    Capsule().strokeBorder(
                        isSelectedAsScreensaver ? Color(red: 0.42, green: 0.90, blue: 0.76).opacity(0.7) : Color.clear,
                        lineWidth: 1.0
                    )
                )
            }
            .buttonStyle(.plain)
            .disabled(isSelectedAsScreensaver)
        }
    }

    private func previewControlBar(currentTime: TimeInterval) -> some View {
        HStack(spacing: 14) {
            if !isMirroringLive {
                Button {
                    toggleDemoPlayPause()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.11)))
                }
                .buttonStyle(.plain)

                Button {
                    seekDemo(to: 1.6)
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Restart preview track")

                Text(formatTime(currentTime))
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.70))
                    .frame(width: 38, alignment: .trailing)

                Slider(
                    value: Binding(
                        get: { min(CatalogueDemoTrack.duration, max(0, currentTime)) },
                        set: { seekDemo(to: $0) }
                    ),
                    in: 0...CatalogueDemoTrack.duration
                )
                .tint(activePalette.accent)

                Text(formatTime(CatalogueDemoTrack.duration))
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.50))
                    .frame(width: 38, alignment: .leading)
            } else {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color(red: 0.34, green: 0.88, blue: 0.66))
                        .frame(width: 7, height: 7)
                    Text("Read-only mirror of live playback at \(formatTime(currentTime)) — music & screensaver preferences remain untouched.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.76))
                }
                Spacer()
            }

            if canMirrorLiveTrack {
                Button {
                    useLiveTrack.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isMirroringLive ? "music.note" : "waveform")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(isMirroringLive ? "Switch to Demo" : "Mirror Live Song")
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(isMirroringLive ? 0.16 : 0.08)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func computedDemoTime(atUptime uptime: TimeInterval) -> TimeInterval {
        let raw: TimeInterval
        if isPlaying, let start = resumeUptime {
            raw = accumulatedTime + max(0, uptime - start)
        } else {
            raw = accumulatedTime
        }
        return raw.truncatingRemainder(dividingBy: CatalogueDemoTrack.duration)
    }

    private func toggleDemoPlayPause() {
        let now = ProcessInfo.processInfo.systemUptime
        if isPlaying {
            accumulatedTime = computedDemoTime(atUptime: now)
            resumeUptime = nil
            isPlaying = false
        } else {
            resumeUptime = now
            isPlaying = true
        }
    }

    private func seekDemo(to target: TimeInterval) {
        let clamped = min(max(0, target), CatalogueDemoTrack.duration - 0.1)
        let now = ProcessInfo.processInfo.systemUptime
        accumulatedTime = clamped
        resumeUptime = isPlaying ? now : nil

        let sync = LyricsSynchronizationEngine.evaluate(
            document: CatalogueDemoTrack.document,
            at: clamped,
            wordLevelSyncEnabled: settings.wordLevelSyncEnabled
        )
        syncStatefulPreviewEngines(
            document: CatalogueDemoTrack.document,
            syncState: sync,
            position: clamped,
            motionTime: clamped
        )
    }

    private func syncStatefulPreviewEngines(
        document: LyricsDocument,
        syncState: LyricsSyncState,
        position: TimeInterval,
        motionTime: TimeInterval
    ) {
        switch mode {
        case .conversation:
            previewConversationEngine.sync(
                trackKey: document.trackIdentityKey,
                document: document,
                syncState: syncState,
                position: position,
                isPlaying: isPlaying
            )
        case .constellation:
            previewConstellationEngine.sync(
                trackKey: document.trackIdentityKey,
                document: document,
                syncState: syncState,
                position: position,
                wordLevelEnabled: settings.wordLevelSyncEnabled,
                atUptime: ProcessInfo.processInfo.systemUptime,
                motionTime: motionTime
            )
        case .kinetic:
            previewKineticEngine.sync(
                trackKey: document.trackIdentityKey,
                document: document,
                syncState: syncState,
                position: position,
                wordLevelEnabled: settings.wordLevelSyncEnabled,
                atMotionTime: motionTime
            )
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }
}
