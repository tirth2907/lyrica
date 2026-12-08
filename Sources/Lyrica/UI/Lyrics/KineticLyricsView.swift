import AppKit
import SwiftUI

/// Experimental, editorial "Kinetic Lyrics" experience.
/// Renders multi-voice mixed typography inside a single GPU-composited `Canvas` layer
/// synced strictly to `KineticEngine` and reactive to `LyricsPlaybackCoordinator.beatEvent`.
public struct KineticLyricsView: View {
    @ObservedObject public var kineticEngine: KineticEngine
    public let playbackCoordinator: LyricsPlaybackCoordinator?
    public let explicitMotionTime: TimeInterval?
    public let playbackState: PlaybackState
    public let palette: ArtworkPalette
    public let animationIntensity: Double
    public let onSeekToTime: (TimeInterval) -> Void

    public init(
        kineticEngine: KineticEngine,
        playbackCoordinator: LyricsPlaybackCoordinator? = nil,
        explicitMotionTime: TimeInterval? = nil,
        playbackState: PlaybackState,
        palette: ArtworkPalette,
        animationIntensity: Double,
        onSeekToTime: @escaping (TimeInterval) -> Void
    ) {
        self.kineticEngine = kineticEngine
        self.playbackCoordinator = playbackCoordinator
        self.explicitMotionTime = explicitMotionTime
        self.playbackState = playbackState
        self.palette = palette
        self.animationIntensity = animationIntensity
        self.onSeekToTime = onSeekToTime
    }

    public var body: some View {
        let tokens = kineticEngine.tokens
        let activeTokenID = kineticEngine.activeTokenID
        let activeLineID = kineticEngine.activeLineID

        Group {
            if let playbackCoordinator {
                KineticBeatHost(
                    tokens: tokens,
                    activeTokenID: activeTokenID,
                    activeLineID: activeLineID,
                    palette: palette,
                    playbackCoordinator: playbackCoordinator,
                    explicitMotionTime: explicitMotionTime,
                    playbackState: playbackState,
                    animationIntensity: animationIntensity,
                    onSeekToTime: onSeekToTime
                )
            } else {
                KineticTypographyCanvas(
                    tokens: tokens,
                    activeTokenID: activeTokenID,
                    activeLineID: activeLineID,
                    palette: palette,
                    beatEvent: .zero,
                    playbackCoordinator: nil,
                    explicitMotionTime: explicitMotionTime,
                    playbackState: playbackState,
                    animationIntensity: animationIntensity,
                    onSeekToTime: onSeekToTime
                )
            }
        }
    }
}

/// Scopes `beatEvent` observation strictly to Kinetic Lyrics so beat pulses never invalidate outer screensaver containers.
private struct KineticBeatHost: View {
    let tokens: [KineticGlyphToken]
    let activeTokenID: String?
    let activeLineID: Int?
    let palette: ArtworkPalette
    @ObservedObject var playbackCoordinator: LyricsPlaybackCoordinator
    let explicitMotionTime: TimeInterval?
    let playbackState: PlaybackState
    let animationIntensity: Double
    let onSeekToTime: (TimeInterval) -> Void

    var body: some View {
        KineticTypographyCanvas(
            tokens: tokens,
            activeTokenID: activeTokenID,
            activeLineID: activeLineID,
            palette: palette,
            beatEvent: playbackCoordinator.beatEvent,
            playbackCoordinator: playbackCoordinator,
            explicitMotionTime: explicitMotionTime,
            playbackState: playbackState,
            animationIntensity: animationIntensity,
            onSeekToTime: onSeekToTime
        )
    }
}

private struct KineticTypographyCanvas: View {
    let tokens: [KineticGlyphToken]
    let activeTokenID: String?
    let activeLineID: Int?
    let palette: ArtworkPalette
    let beatEvent: BeatPulseEvent
    let playbackCoordinator: LyricsPlaybackCoordinator?
    let explicitMotionTime: TimeInterval?
    let playbackState: PlaybackState
    let animationIntensity: Double
    let onSeekToTime: (TimeInterval) -> Void

    @State private var lastBeatUptime: TimeInterval = 0
    @State private var lastBeatStrength: Double = 0
    @State private var lastBeatDirection: Double = 1.0
    @State private var lastBeatSource: BeatPulseSource = .fallbackCadence

    var body: some View {
        let isPlaying = (playbackState == .playing)
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let motionTime = resolveMotionTime(atWallUptime: nowUptime)
        let hasSettlingTokens = tokens.contains { (motionTime - $0.revealMotionTime) < 0.85 }
        let hasActiveBeat = (nowUptime - lastBeatUptime) < 0.90
        let shouldAnimate = isPlaying || hasSettlingTokens || hasActiveBeat
        let interval: TimeInterval = isPlaying ? (1.0 / 36.0) : (1.0 / 12.0)

        GeometryReader { geo in
            let readableAccent = Self.liftedAccentColor(palette.accent)
            let readableSecondary = Self.liftedAccentColor(palette.secondary)
            let warmCream = Self.warmCreamColor(from: palette.accent)

            TimelineView(.animation(minimumInterval: interval, paused: !shouldAnimate)) { _ in
                let wallNow = ProcessInfo.processInfo.systemUptime
                let currentMotionTime = resolveMotionTime(atWallUptime: wallNow)
                let beatEnvelope = computeBeatEnvelope(atWallUptime: wallNow)

                Canvas { gfx, size in
                    let w = size.width
                    let h = size.height
                    guard w > 40, h > 40, !tokens.isEmpty else { return }

                    let scaleUnit = min(max(0.68, w / 620.0), 1.32)

                    // Render back-to-front by depth layer (background echo -> midground -> foreground hero)
                    let ordered = tokens.sorted {
                        if $0.depthLayer.rawValue != $1.depthLayer.rawValue {
                            return $0.depthLayer.rawValue < $1.depthLayer.rawValue
                        }
                        return $0.revealMotionTime < $1.revealMotionTime
                    }

                    for token in ordered {
                        let age = currentMotionTime - token.revealMotionTime - token.visualStaggerDelay
                        guard age >= 0 else { continue }
                        guard age <= token.lifetime + 0.35 else { continue }

                        let isActive = (token.id == activeTokenID)
                        let isActivePhrase = (token.lineID == activeLineID)

                        let pose = evaluateTokenPose(
                            token: token,
                            age: age,
                            isActive: isActive,
                            isActivePhrase: isActivePhrase,
                            beatEnvelope: beatEnvelope,
                            beatDirection: lastBeatDirection,
                            beatSource: lastBeatSource,
                            canvasSize: size
                        )

                        guard pose.opacity > 0.015 else { continue }

                        let styledText = Self.buildStyledText(
                            for: token,
                            scaleUnit: scaleUnit,
                            isActive: isActive,
                            isActivePhrase: isActivePhrase,
                            accent: readableAccent,
                            secondary: readableSecondary,
                            warmCream: warmCream
                        )

                        let resolved = gfx.resolve(styledText)
                        let measured = resolved.measure(in: CGSize(width: w * 0.84, height: h * 0.50))

                        gfx.drawLayer { layer in
                            layer.opacity = pose.opacity
                            layer.translateBy(x: pose.position.x, y: pose.position.y)
                            layer.rotate(by: Angle(degrees: pose.angleDegrees))
                            layer.scaleBy(x: pose.scaleX, y: pose.scaleY)

                            if let maskFraction = pose.maskProgress, maskFraction < 0.995 {
                                let clipW = max(2, measured.width * 1.15 * maskFraction)
                                let clipH = max(8, measured.height * 1.35)
                                let clipRect = CGRect(
                                    x: -measured.width * 0.56,
                                    y: -clipH * 0.5,
                                    width: clipW,
                                    height: clipH
                                )
                                layer.clip(to: Path(clipRect))
                            }

                            // Crisp legibility shadow without expensive Gaussian blur allocations
                            if token.depthLayer != .backgroundEcho {
                                layer.addFilter(.shadow(color: palette.deepBase.opacity(0.68), radius: isActive ? 6 : 3, x: 0, y: 1.5))
                            }

                            layer.draw(resolved, at: .zero, anchor: .center)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { tapPoint in
                    guard geo.size.width > 10, geo.size.height > 10 else { return }
                    let normX = tapPoint.x / geo.size.width
                    let normY = tapPoint.y / geo.size.height
                    if let nearest = tokens
                        .filter({ $0.depthLayer != .backgroundEcho })
                        .min(by: { hypot($0.nx - normX, $0.ny - normY) < hypot($1.nx - normX, $1.ny - normY) }),
                       hypot(nearest.nx - normX, nearest.ny - normY) < 0.16 {
                        onSeekToTime(nearest.revealSongTime)
                    }
                }
            }
        }
        .onChange(of: beatEvent.generation) { _, newGen in
            guard newGen > 0, playbackState == .playing, animationIntensity > 0.02 else { return }
            lastBeatUptime = ProcessInfo.processInfo.systemUptime
            lastBeatStrength = min(1.0, beatEvent.intensity * animationIntensity)
            lastBeatDirection = beatEvent.direction
            lastBeatSource = beatEvent.source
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

    private func computeBeatEnvelope(atWallUptime wallNow: TimeInterval) -> Double {
        guard playbackState == .playing else { return 0 }
        let dt = wallNow - lastBeatUptime
        guard dt >= 0, dt < 0.85 else { return 0 }
        return exp(-dt * 5.4) * lastBeatStrength
    }

    // MARK: - Continuous Physical & Editorial Motion Evaluation

    private struct TokenPose {
        let position: CGPoint
        let scaleX: CGFloat
        let scaleY: CGFloat
        let angleDegrees: Double
        let opacity: Double
        let maskProgress: CGFloat?
    }

    private func evaluateTokenPose(
        token: KineticGlyphToken,
        age: TimeInterval,
        isActive: Bool,
        isActivePhrase: Bool,
        beatEnvelope: Double,
        beatDirection: Double,
        beatSource: BeatPulseSource,
        canvasSize: CGSize
    ) -> TokenPose {
        let lifeNorm = min(1.0, max(0.0, age / max(1.0, token.lifetime)))
        let intensity = max(0.25, animationIntensity)
        let w = canvasSize.width
        let h = canvasSize.height

        // 1. Entrance phase (fast responsive onset so lyrics never feel late)
        let entDur: TimeInterval = token.isHeroWord ? 0.34 : 0.40
        let entT = min(1.0, age / entDur)
        let easeOut = 1.0 - pow(1.0 - entT, 3.0)

        // 2. Exit / dissolution envelope (lingers cleanly for active phrase, then gently clears)
        let fadeOutStart: Double = isActivePhrase ? 0.78 : 0.56
        let exitAlpha: Double
        if lifeNorm < fadeOutStart {
            exitAlpha = 1.0
        } else {
            let fadeFrac = min(1.0, (lifeNorm - fadeOutStart) / max(0.12, 1.0 - fadeOutStart))
            exitAlpha = max(0.0, 1.0 - fadeFrac * fadeFrac)
        }

        // Layer readability opacity hierarchy
        let baseAlpha: Double = {
            switch token.depthLayer {
            case .backgroundEcho:
                return isActivePhrase ? 0.28 : 0.14
            case .midgroundEditorial:
                return isActive ? 0.96 : (isActivePhrase ? 0.84 : 0.42)
            case .foregroundHero:
                return isActive ? 1.0 : (isActivePhrase ? 0.94 : 0.48)
            }
        }()

        let entranceAlpha = min(1.0, 0.22 + easeOut * 0.78)
        var finalAlpha = baseAlpha * entranceAlpha * exitAlpha

        // 3. Trajectory coordinates
        let entFactor = (1.0 - easeOut)
        let driftFactor = pow(lifeNorm, 1.15) * intensity

        var normX = token.nx + token.entranceOffsetX * entFactor + token.driftX * driftFactor
        var normY = token.ny + token.entranceOffsetY * entFactor + token.driftY * driftFactor
        var scaleX: CGFloat = 1.0
        var scaleY: CGFloat = 1.0
        var angle = token.startAngleDegrees + (token.endAngleDegrees - token.startAngleDegrees) * lifeNorm
        var maskProgress: CGFloat?

        switch token.motionStyle {
        case .gravityFall:
            let sway = sin(age * 1.3 + token.seedPhase) * 0.014 * intensity
            normX += sway
            if lifeNorm > 0.75 {
                let dropAccel = pow((lifeNorm - 0.75) / 0.25, 2.0) * 0.28 * intensity
                normY += dropAccel
            }

        case .horizonDrift:
            let arcWave = sin(lifeNorm * .pi + token.seedPhase) * 0.032 * intensity
            normY += arcWave

        case .risingDissolve:
            let floatScale = 1.0 + CGFloat(lifeNorm * 0.14 * intensity)
            scaleX = floatScale
            scaleY = floatScale

        case .pinpointBloom:
            let bloom = CGFloat(0.24 + 0.76 * (1.0 - pow(1.0 - min(1.0, age / 0.36), 3.4)))
            let overshoot = age < 0.50 ? CGFloat(sin(min(1.0, age / 0.50) * .pi) * 0.09 * intensity) : 0
            let shrinkTail = lifeNorm > 0.72 ? CGFloat((lifeNorm - 0.72) * 0.45) : 0
            let s = max(0.2, bloom + overshoot - shrinkTail)
            scaleX = s
            scaleY = s

        case .elasticCompress:
            if age < 0.42 {
                let wave = sin((age / 0.42) * .pi) * 0.24 * intensity
                scaleX = CGFloat(1.0 + wave)
                scaleY = CGFloat(1.0 - wave * 0.48)
            }

        case .slitClipReveal:
            maskProgress = CGFloat(min(1.0, max(0.05, easeOut * 1.05)))

        case .diagonalSweep:
            let shrink = CGFloat(1.0 - lifeNorm * 0.14 * intensity)
            scaleX = shrink
            scaleY = shrink

        case .verticalSidebar:
            // Pin comfortably to left or right editorial margin so horizontal lines never clash
            normX = token.nx < 0.5 ? 0.09 : 0.91
            normY = min(0.78, max(0.22, token.ny + token.driftY * driftFactor))
        }

        // 4. Restrained Music Reactivity (uses real coordinator beat events only)
        if beatEnvelope > 0.005 {
            let reactivityWeight: Double = {
                if isActive { return 1.0 }
                if token.isHeroWord && isActivePhrase { return 0.72 }
                if isActivePhrase { return 0.35 }
                return 0.10
            }()

            let beatScale = CGFloat(beatEnvelope * reactivityWeight * (beatSource == .fallbackCadence ? 0.03 : 0.085))
            scaleX += beatScale
            scaleY += beatScale * 0.78

            if beatSource != .fallbackCadence {
                normX += beatDirection * beatEnvelope * reactivityWeight * 0.006
                angle += beatDirection * beatEnvelope * reactivityWeight * 1.4
                finalAlpha = min(1.0, finalAlpha + beatEnvelope * reactivityWeight * 0.12)
            }
        }

        // Keep center slightly guarded from wild off-screen cropping during settle
        let px = min(max(w * 0.08, CGFloat(normX) * w), w * 0.92)
        let py = CGFloat(normY) * h

        return TokenPose(
            position: CGPoint(x: px, y: py),
            scaleX: scaleX,
            scaleY: scaleY,
            angleDegrees: angle,
            opacity: finalAlpha,
            maskProgress: maskProgress
        )
    }

    // MARK: - Pre-Resolved Multi-Voice Typography Builder

    private static func buildStyledText(
        for token: KineticGlyphToken,
        scaleUnit: CGFloat,
        isActive: Bool,
        isActivePhrase: Bool,
        accent: Color,
        secondary: Color,
        warmCream: Color
    ) -> Text {
        let basePt = CGFloat(25.0 * token.baseFontScale) * scaleUnit
        let font = KineticFontCache.font(for: token.voice, pointSize: basePt)

        var text = Text(token.formattedText)
            .font(font)
            .tracking(token.tracking * Double(scaleUnit))

        switch token.colorTreatment {
        case .ivoryCrisp:
            text = text.foregroundStyle(Color(white: isActive ? 0.99 : 0.94))
        case .artworkAccent:
            text = text.foregroundStyle(accent.opacity(isActivePhrase ? 0.98 : 0.80))
        case .artworkGradient:
            let grad = LinearGradient(
                colors: [Color(white: 0.99), isActive ? accent : secondary],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            text = text.foregroundStyle(grad)
        case .warmCream:
            text = text.foregroundStyle(warmCream)
        case .mutedMist:
            text = text.foregroundStyle(accent.opacity(0.62))
        }

        return text
    }

    private static func liftedAccentColor(_ color: Color) -> Color {
        guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return .white }
        let r = Double(ns.redComponent)
        let g = Double(ns.greenComponent)
        let b = Double(ns.blueComponent)
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let boost = lum < 0.58 ? min(0.76, (0.64 - lum) * 1.15 + 0.24) : 0.22
        return Color(
            red: min(1.0, r + (1.0 - r) * boost),
            green: min(1.0, g + (1.0 - g) * boost),
            blue: min(1.0, b + (1.0 - b) * boost)
        )
    }

    private static func warmCreamColor(from accent: Color) -> Color {
        guard let ns = NSColor(accent).usingColorSpace(.sRGB) else {
            return Color(red: 0.97, green: 0.94, blue: 0.88)
        }
        return Color(
            red: 0.88 + Double(ns.redComponent) * 0.11,
            green: 0.86 + Double(ns.greenComponent) * 0.10,
            blue: 0.81 + Double(ns.blueComponent) * 0.12
        )
    }
}

// MARK: - Efficient Cached System & Editorial Font Loader

private enum KineticFontCache {
    private static let availableFontSet: Set<String> = {
        var set = Set<String>()
        for family in NSFontManager.shared.availableFontFamilies {
            if let members = NSFontManager.shared.availableMembers(ofFontFamily: family) {
                for member in members {
                    if let postScriptName = member.first as? String {
                        set.insert(postScriptName)
                    }
                }
            }
        }
        return set
    }()

    private static let didotBold = availableFontSet.contains("Didot-Bold")
    private static let baskervilleItalic = availableFontSet.contains("Baskerville-Italic")
    private static let avenirCondensedHeavyItalic = availableFontSet.contains("AvenirNextCondensed-HeavyItalic")
    private static let futuraMedium = availableFontSet.contains("Futura-Medium")
    private static let snellBold = availableFontSet.contains("SnellRoundhand-Bold")
    private static let bodoniBold = availableFontSet.contains("BodoniSvtyTwoITCTT-Bold")

    static func font(for voice: KineticTypographyVoice, pointSize: CGFloat) -> Font {
        let pt = max(11, min(116, pointSize))
        switch voice {
        case .monumentalSerif:
            return .system(size: pt, weight: .black, design: .serif)
        case .editorialItalic:
            if baskervilleItalic {
                return .custom("Baskerville-Italic", size: pt)
            }
            return .system(size: pt, weight: .regular, design: .serif).italic()
        case .whisperExtended:
            return .system(size: pt, weight: .light, design: .default).width(.expanded)
        case .brutalistCompressed:
            return .system(size: pt, weight: .black, design: .default).width(.compressed)
        case .highContrastDisplay:
            if didotBold {
                return .custom("Didot-Bold", size: pt)
            }
            if bodoniBold {
                return .custom("BodoniSvtyTwoITCTT-Bold", size: pt)
            }
            return .system(size: pt, weight: .bold, design: .serif)
        case .condensedOblique:
            if avenirCondensedHeavyItalic {
                return .custom("AvenirNextCondensed-HeavyItalic", size: pt)
            }
            return .system(size: pt, weight: .heavy, design: .default).width(.condensed).italic()
        case .swissMono:
            return .system(size: pt, weight: .light, design: .monospaced)
        case .scriptAccent:
            if snellBold {
                return .custom("SnellRoundhand-Bold", size: pt)
            }
            return .system(size: pt, weight: .medium, design: .serif).italic()
        case .architectSans:
            if futuraMedium {
                return .custom("Futura-Medium", size: pt)
            }
            return .system(size: pt, weight: .heavy, design: .default)
        }
    }
}
