import SwiftUI

/// Progressive "Celestial Canvas" visual experience.
/// The lyrics themselves ARE the stars: each sung word illuminates at its planned astronomical vertex
/// and connects with fine lines into an evolving constellation, with zero pre-drawn empty skeleton
/// and zero separate subtitle panels.
public struct ConstellationLyricsView: View {
    @ObservedObject public var constellationEngine: ConstellationEngine
    public let playbackCoordinator: LyricsPlaybackCoordinator?
    public let explicitMotionTime: TimeInterval?
    public let playbackState: PlaybackState
    public let palette: ArtworkPalette
    public let animationIntensity: Double
    public let wordLevelEnabled: Bool
    public let onSeekToTime: (TimeInterval) -> Void

    public init(
        constellationEngine: ConstellationEngine,
        playbackCoordinator: LyricsPlaybackCoordinator? = nil,
        explicitMotionTime: TimeInterval? = nil,
        explicitWordIndex: Int? = nil,
        playbackState: PlaybackState,
        palette: ArtworkPalette,
        animationIntensity: Double,
        wordLevelEnabled: Bool = true,
        onSeekToTime: @escaping (TimeInterval) -> Void
    ) {
        _ = explicitWordIndex
        self.constellationEngine = constellationEngine
        self.playbackCoordinator = playbackCoordinator
        self.explicitMotionTime = explicitMotionTime
        self.playbackState = playbackState
        self.palette = palette
        self.animationIntensity = animationIntensity
        self.wordLevelEnabled = wordLevelEnabled
        self.onSeekToTime = onSeekToTime
    }

    public var body: some View {
        let stars = constellationEngine.stars
        let edges = constellationEngine.edges
        let currentChapter = constellationEngine.currentChapter
        let outgoingChapter = constellationEngine.outgoingChapter
        let outgoingFadeStart = constellationEngine.outgoingFadeStartedMotionTime
        let skyID = constellationEngine.trackKey.isEmpty ? "empty-constellation-sky" : constellationEngine.trackKey

        GeometryReader { geo in
            ZStack {
                if let playbackCoordinator {
                    ConstellationAtmosphereBackdrop(
                        palette: palette,
                        playbackCoordinator: playbackCoordinator,
                        playbackState: playbackState,
                        animationIntensity: animationIntensity
                    )
                } else {
                    ConstellationStaticNebula(palette: palette)
                }

                if let playbackCoordinator {
                    ConstellationFormationBeatHost(
                        stars: stars,
                        edges: edges,
                        outgoingChapter: outgoingChapter,
                        outgoingFadeStartMotionTime: outgoingFadeStart,
                        palette: palette,
                        playbackCoordinator: playbackCoordinator,
                        explicitMotionTime: explicitMotionTime,
                        playbackState: playbackState,
                        animationIntensity: animationIntensity,
                        canvasSize: geo.size,
                        onSeekToTime: onSeekToTime
                    )
                } else {
                    ConstellationFormationCanvas(
                        stars: stars,
                        edges: edges,
                        outgoingChapter: outgoingChapter,
                        outgoingFadeStartMotionTime: outgoingFadeStart,
                        palette: palette,
                        beatEvent: .zero,
                        playbackCoordinator: nil,
                        explicitMotionTime: explicitMotionTime,
                        playbackState: playbackState,
                        animationIntensity: animationIntensity,
                        canvasSize: geo.size,
                        onSeekToTime: onSeekToTime
                    )
                }

                // Subtle celestial chart index shown only once formation words begin emerging
                if let chapter = currentChapter, !stars.isEmpty {
                    VStack {
                        HStack(spacing: 6) {
                            Spacer()
                            Text("\(chapter.iauCode) · \(chapter.constellationName.uppercased())")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .tracking(1.3)
                                .foregroundStyle(.white.opacity(0.44))
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.45), value: chapter.formationID)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .id(skyID)
            .mask(
                RadialGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: 0.84),
                        .init(color: .clear, location: 1.0)
                    ],
                    center: .center,
                    startRadius: 24,
                    endRadius: max(geo.size.width, geo.size.height) * 0.68
                )
            )
        }
    }
}

private struct ConstellationAtmosphereBackdrop: View {
    let palette: ArtworkPalette
    @ObservedObject var playbackCoordinator: LyricsPlaybackCoordinator
    let playbackState: PlaybackState
    let animationIntensity: Double

    @State private var beatGlowStart: TimeInterval?
    @State private var beatGlowStrength: Double = 0
    @State private var settleTask: Task<Void, Never>?

    var body: some View {
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let hasActivePulse = beatGlowStart.map { (nowUptime - $0) < 0.95 } ?? false

        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !hasActivePulse && playbackState != .playing)) { _ in
            let currentUptime = ProcessInfo.processInfo.systemUptime
            let pulseAmp: Double = {
                guard let start = beatGlowStart else { return 0 }
                let dt = currentUptime - start
                guard dt >= 0, dt < 0.95 else { return 0 }
                return exp(-dt * 4.0) * sin(min(1.0, dt / 0.25) * .pi * 0.5) * beatGlowStrength
            }()

            ZStack {
                RadialGradient(
                    colors: [
                        palette.deepBase.opacity(0.56),
                        palette.deepBase.opacity(0.28),
                        Color.clear
                    ],
                    center: .center,
                    startRadius: 20,
                    endRadius: 360
                )

                RadialGradient(
                    colors: [
                        palette.primary.opacity(0.12 + pulseAmp * 0.12),
                        palette.accent.opacity(0.06 + pulseAmp * 0.08),
                        Color.clear
                    ],
                    center: .center,
                    startRadius: 10,
                    endRadius: 300
                )
                .blendMode(.plusLighter)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: playbackCoordinator.beatEvent.generation) { _, newGen in
            guard newGen > 0, playbackState == .playing, animationIntensity > 0.02 else { return }
            beatGlowStart = ProcessInfo.processInfo.systemUptime
            beatGlowStrength = min(1.0, playbackCoordinator.beatEvent.intensity * animationIntensity)
            settleTask?.cancel()
            settleTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 980_000_000)
                guard !Task.isCancelled else { return }
                beatGlowStart = nil
            }
        }
        .onDisappear {
            settleTask?.cancel()
            settleTask = nil
        }
    }
}

private struct ConstellationStaticNebula: View {
    let palette: ArtworkPalette

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [
                    palette.deepBase.opacity(0.56),
                    palette.deepBase.opacity(0.28),
                    Color.clear
                ],
                center: .center,
                startRadius: 20,
                endRadius: 360
            )
            RadialGradient(
                colors: [
                    palette.primary.opacity(0.13),
                    palette.accent.opacity(0.07),
                    Color.clear
                ],
                center: .center,
                startRadius: 10,
                endRadius: 300
            )
            .blendMode(.plusLighter)
        }
        .allowsHitTesting(false)
    }
}

private struct ConstellationFormationBeatHost: View {
    let stars: [ConstellationStar]
    let edges: [ConstellationEdge]
    let outgoingChapter: ConstellationChapter?
    let outgoingFadeStartMotionTime: TimeInterval
    let palette: ArtworkPalette
    @ObservedObject var playbackCoordinator: LyricsPlaybackCoordinator
    let explicitMotionTime: TimeInterval?
    let playbackState: PlaybackState
    let animationIntensity: Double
    let canvasSize: CGSize
    let onSeekToTime: (TimeInterval) -> Void

    var body: some View {
        ConstellationFormationCanvas(
            stars: stars,
            edges: edges,
            outgoingChapter: outgoingChapter,
            outgoingFadeStartMotionTime: outgoingFadeStartMotionTime,
            palette: palette,
            beatEvent: playbackCoordinator.beatEvent,
            playbackCoordinator: playbackCoordinator,
            explicitMotionTime: explicitMotionTime,
            playbackState: playbackState,
            animationIntensity: animationIntensity,
            canvasSize: canvasSize,
            onSeekToTime: onSeekToTime
        )
    }
}

private struct ConstellationFormationCanvas: View {
    let stars: [ConstellationStar]
    let edges: [ConstellationEdge]
    let outgoingChapter: ConstellationChapter?
    let outgoingFadeStartMotionTime: TimeInterval
    let palette: ArtworkPalette
    let beatEvent: BeatPulseEvent
    let playbackCoordinator: LyricsPlaybackCoordinator?
    let explicitMotionTime: TimeInterval?
    let playbackState: PlaybackState
    let animationIntensity: Double
    let canvasSize: CGSize
    let onSeekToTime: (TimeInterval) -> Void

    @State private var lastBeatUptime: TimeInterval = 0
    @State private var lastBeatStrength: Double = 0

    private struct DistantStar {
        let nx: Double
        let ny: Double
        let radius: CGFloat
        let baseAlpha: Double
        let phase: Double
        let speed: Double
    }

    private static let distantStars: [DistantStar] = (0..<26).map { i in
        let d = Double(i + 1)
        let nx = ((d * 0.61803398875).truncatingRemainder(dividingBy: 1.0)) * 0.90 + 0.05
        let ny = ((d * 0.38196601125 + sin(d) * 0.19).truncatingRemainder(dividingBy: 1.0) + 1.0)
            .truncatingRemainder(dividingBy: 1.0) * 0.88 + 0.06
        let radius: CGFloat = 0.60 + CGFloat((i % 3)) * 0.22
        let alpha = 0.07 + Double(i % 5) * 0.024
        let phase = d * 1.37
        let speed = 0.50 + Double(i % 3) * 0.25
        return DistantStar(nx: nx, ny: ny, radius: radius, baseAlpha: alpha, phase: phase, speed: speed)
    }

    var body: some View {
        let isPlaying = (playbackState == .playing)
        let interval = isPlaying ? (1.0 / 32.0) : (1.0 / 12.0)
        let wallCheck = ProcessInfo.processInfo.systemUptime
        let motionCheck = resolveMotionTime(atWallUptime: wallCheck)
        let hasNewStarOrEdge = stars.contains { (motionCheck - $0.revealMotionTime) < 0.65 }
            || edges.contains { (motionCheck - $0.createdMotionTime) < 0.50 }
        let hasOutgoingDissolve = outgoingChapter != nil && (motionCheck - outgoingFadeStartMotionTime) < 0.95
        let hasBeat = (wallCheck - lastBeatUptime) < 0.95
        let shouldAnimate = isPlaying || hasNewStarOrEdge || hasOutgoingDissolve || hasBeat

        TimelineView(.animation(minimumInterval: interval, paused: !shouldAnimate)) { _ in
            let wallNow = ProcessInfo.processInfo.systemUptime
            let motionNow = resolveMotionTime(atWallUptime: wallNow)
            let beatWave: Double = {
                guard isPlaying else { return 0 }
                let dt = wallNow - lastBeatUptime
                guard dt >= 0, dt < 0.95 else { return 0 }
                return exp(-dt * 4.4) * lastBeatStrength
            }()

            Canvas { gfx, size in
                let w = size.width
                let h = size.height
                guard w > 20, h > 20 else { return }

                // 1. Subtle deep-space micro-star dust for atmosphere (zero pre-drawn constellation dots)
                for bg in Self.distantStars {
                    let twinkle = isPlaying ? (0.80 + 0.20 * sin(motionNow * bg.speed + bg.phase)) : 0.86
                    let pt = CGPoint(x: bg.nx * w, y: bg.ny * h)
                    let rect = CGRect(x: pt.x - bg.radius, y: pt.y - bg.radius, width: bg.radius * 2, height: bg.radius * 2)
                    gfx.opacity = bg.baseAlpha * twinkle
                    gfx.fill(Path(ellipseIn: rect), with: .color(.white))
                }

                // 2. Gracefully dissolving completed constellation formation (only when a new formation replaces it)
                if let outgoing = outgoingChapter {
                    let dissolveElapsed = max(0, motionNow - outgoingFadeStartMotionTime)
                    let dissolveT = min(1.0, dissolveElapsed / 0.88)
                    if dissolveT < 0.99 {
                        let fade = pow(1.0 - dissolveT, 1.5)
                        let drift = CGPoint(x: -CGFloat(dissolveT) * 5.0, y: CGFloat(dissolveT) * 8.0)
                        drawFormation(
                            stars: outgoing.stars,
                            edges: outgoing.edges,
                            in: &gfx,
                            size: size,
                            alphaScale: fade * 0.56,
                            driftOffset: drift,
                            motionNow: motionNow,
                            beatWave: 0,
                            isPlaying: isPlaying,
                            isOutgoing: true
                        )
                    }
                }

                // 3. Progressive active constellation formed directly from the revealed lyric words
                if !stars.isEmpty {
                    drawFormation(
                        stars: stars,
                        edges: edges,
                        in: &gfx,
                        size: size,
                        alphaScale: 1.0,
                        driftOffset: .zero,
                        motionNow: motionNow,
                        beatWave: beatWave,
                        isPlaying: isPlaying,
                        isOutgoing: false
                    )
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { tapPoint in
                guard canvasSize.width > 10, canvasSize.height > 10 else { return }
                let normX = tapPoint.x / canvasSize.width
                let normY = tapPoint.y / canvasSize.height
                if let hit = stars.min(by: { hypot($0.nx - normX, $0.ny - normY) < hypot($1.nx - normX, $1.ny - normY) }),
                   hypot(hit.nx - normX, hit.ny - normY) < 0.16 {
                    onSeekToTime(hit.revealSongTime)
                }
            }
        }
        .onChange(of: beatEvent.generation) { _, newGen in
            guard newGen > 0, playbackState == .playing, animationIntensity > 0.02 else { return }
            lastBeatUptime = ProcessInfo.processInfo.systemUptime
            lastBeatStrength = min(1.0, beatEvent.intensity * animationIntensity)
        }
    }

    private func resolveMotionTime(atWallUptime wallNow: TimeInterval) -> TimeInterval {
        if let explicitMotionTime {
            return explicitMotionTime
        }
        if let playbackCoordinator {
            return playbackCoordinator.currentKineticMotionTime(atWallUptime: wallNow)
        }
        return wallNow
    }

    private func drawFormation(
        stars: [ConstellationStar],
        edges: [ConstellationEdge],
        in gfx: inout GraphicsContext,
        size: CGSize,
        alphaScale: Double,
        driftOffset: CGPoint,
        motionNow: TimeInterval,
        beatWave: Double,
        isPlaying: Bool,
        isOutgoing: Bool
    ) {
        let w = size.width
        let h = size.height
        let unitScale = min(max(0.76, min(w, h) / 480.0), 1.32)

        // Draw delicate astronomical filaments smoothly between revealed word-stars
        for edge in edges {
            let growthElapsed = max(0, motionNow - edge.createdMotionTime)
            let growthT = isOutgoing ? 1.0 : min(1.0, growthElapsed / 0.36)
            let easedGrowth = 1.0 - pow(1.0 - growthT, 2.2)
            guard easedGrowth > 0.01 else { continue }

            let p0 = CGPoint(
                x: min(max(44, edge.fromPoint.x * w), max(44, w - 44)) + driftOffset.x,
                y: min(max(26, edge.fromPoint.y * h), max(26, h - 26)) + driftOffset.y
            )
            let p1 = CGPoint(
                x: min(max(44, edge.toPoint.x * w), max(44, w - 44)) + driftOffset.x,
                y: min(max(26, edge.toPoint.y * h), max(26, h - 26)) + driftOffset.y
            )

            let endPt = CGPoint(
                x: p0.x + (p1.x - p0.x) * CGFloat(easedGrowth),
                y: p0.y + (p1.y - p0.y) * CGFloat(easedGrowth)
            )
            var path = Path()
            path.move(to: p0)
            path.addLine(to: endPt)

            let baseAlpha = edge.isCanonicalSkeletonLink ? 0.44 : 0.30
            gfx.opacity = (baseAlpha + beatWave * 0.12) * alphaScale
            gfx.stroke(
                path,
                with: .color(edge.isCanonicalSkeletonLink ? palette.accent.opacity(0.92) : .white.opacity(0.84)),
                style: StrokeStyle(lineWidth: edge.isCanonicalSkeletonLink ? 1.05 : 0.80, lineCap: .round)
            )
        }

        // Draw each word as a luminous typographic star at its fixed constellation position
        for star in stars {
            let x = min(max(52, star.nx * w), max(52, w - 52)) + driftOffset.x
            let y = min(max(28, star.ny * h), max(28, h - 28)) + driftOffset.y
            let pt = CGPoint(x: x, y: y)

            let birthElapsed = max(0, motionNow - star.revealMotionTime)
            let birthT = min(1.0, birthElapsed / 0.26)
            let easedBirth = 1.0 - pow(1.0 - birthT, 2.3)

            let twinkle = isPlaying ? (0.92 + 0.08 * sin(motionNow * 1.45 + star.twinklePhase)) : 0.96
            let prominenceAlpha: Double = isOutgoing ? 0.72 : (star.isCurrentCue ? 1.0 : 0.82)
            let visibility = prominenceAlpha * (0.34 + 0.66 * easedBirth) * twinkle * alphaScale

            // 1. Subtle deep-space cushion behind glyphs so connecting filaments visibly meet the word's halo
            let fontSize = max(13.5, min(25.0, CGFloat(17.5 * star.visualProminence) * unitScale))
            let textColor: Color = star.isCurrentCue && !isOutgoing ? .white : Color(white: 0.94)
            let styledText = Text(star.text)
                .font(.system(size: fontSize, weight: star.isCurrentCue ? .semibold : .medium, design: .serif))
                .tracking(0.32)
                .foregroundStyle(textColor)

            let resolved = gfx.resolve(styledText)
            let measured = resolved.measure(in: CGSize(width: w * 0.34, height: h * 0.18))

            let cushionR = max(24.0, measured.width * 0.66)
            let cushionGrad = Gradient(stops: [
                .init(color: palette.deepBase.opacity(0.72), location: 0.0),
                .init(color: palette.deepBase.opacity(0.32), location: 0.56),
                .init(color: Color.clear, location: 1.0)
            ])
            let cushionRect = CGRect(x: pt.x - cushionR, y: pt.y - cushionR * 0.62, width: cushionR * 2, height: cushionR * 1.24)
            gfx.opacity = visibility
            gfx.fill(
                Path(ellipseIn: cushionRect),
                with: .radialGradient(cushionGrad, center: pt, startRadius: 2, endRadius: cushionR)
            )

            // 2. Subtle stellar halo & initial birth pinpoint flare so every word feels star-born
            let haloR = CGFloat((star.isCurrentCue ? 22.0 : 14.0) * star.starMagnitude * (1.0 + beatWave * 0.24))
            let haloGrad = Gradient(stops: [
                .init(color: Color.white.opacity(star.isCurrentCue ? 0.34 : 0.20), location: 0.0),
                .init(color: palette.accent.opacity(star.isCurrentCue ? 0.28 : 0.14), location: 0.45),
                .init(color: Color.clear, location: 1.0)
            ])
            gfx.opacity = visibility * 0.85
            gfx.fill(
                Path(ellipseIn: CGRect(x: pt.x - haloR, y: pt.y - haloR, width: haloR * 2, height: haloR * 2)),
                with: .radialGradient(haloGrad, center: pt, startRadius: 0, endRadius: haloR)
            )

            if !isOutgoing && birthElapsed < 0.38 {
                let sparkAlpha = 1.0 - min(1.0, birthElapsed / 0.38)
                let spikeLen = haloR * 0.65 * CGFloat(sparkAlpha)
                var spikes = Path()
                spikes.move(to: CGPoint(x: pt.x - spikeLen, y: pt.y))
                spikes.addLine(to: CGPoint(x: pt.x + spikeLen, y: pt.y))
                spikes.move(to: CGPoint(x: pt.x, y: pt.y - spikeLen))
                spikes.addLine(to: CGPoint(x: pt.x, y: pt.y + spikeLen))
                gfx.opacity = visibility * sparkAlpha * 0.72
                gfx.stroke(spikes, with: .color(.white), lineWidth: 0.75)
            }

            // 3. Crisp luminous typographic star scaled cleanly into place
            let beatLift = (!isOutgoing && star.isCurrentCue) ? (beatWave * 0.06) : 0
            let morphScale = CGFloat((0.46 + 0.54 * easedBirth) + beatLift)
            gfx.drawLayer { layer in
                layer.opacity = visibility
                layer.translateBy(x: pt.x, y: pt.y)
                layer.scaleBy(x: morphScale, y: morphScale)
                layer.addFilter(.shadow(color: Color.black.opacity(0.65), radius: 3.5, x: 0, y: 1.2))
                if star.isCurrentCue && !isOutgoing {
                    layer.addFilter(.shadow(color: palette.accent.opacity(0.45), radius: 7, x: 0, y: 0))
                }
                layer.draw(resolved, at: .zero, anchor: .center)
            }
        }
    }
}
