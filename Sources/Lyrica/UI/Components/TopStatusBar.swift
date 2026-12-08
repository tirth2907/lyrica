import SwiftUI

/// Stationary, maximal native macOS screensaver clock, day & date lockup near the top of the screen.
/// Uses genuine translucent Liquid Glass typography over the album artwork and responds gently to shared
/// beat/onset events via GPU-accelerated elastic glass transforms (zero layout shift, paused when idle).
public struct TopStatusBar: View {
    public let currentDate: Date
    public let playbackState: PlaybackState
    public let palette: ArtworkPalette
    public let beatEvent: BeatPulseEvent
    public let animationIntensity: Double

    private struct GlassBeatWave: Equatable {
        let startTime: TimeInterval
        let intensity: Double
        let direction: Double
    }

    private static let waveDuration: TimeInterval = 0.90

    @State private var waves: [GlassBeatWave] = []
    @State private var settleTask: Task<Void, Never>?

    public init(
        currentDate: Date,
        playbackState: PlaybackState,
        palette: ArtworkPalette,
        beatEvent: BeatPulseEvent = .zero,
        animationIntensity: Double = 0.75
    ) {
        self.currentDate = currentDate
        self.playbackState = playbackState
        self.palette = palette
        self.beatEvent = beatEvent
        self.animationIntensity = animationIntensity
    }

    public var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 960
            let clockSize: CGFloat = compact ? 78 : 106
            let dateSize: CGFloat = compact ? 18 : 22
            let timeString = Self.formattedTime(from: currentDate)
            let dateString = Self.formattedDate(from: currentDate)

            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: waves.isEmpty)) { timeline in
                let now = timeline.date.timeIntervalSinceReferenceDate
                let clockMotion = Self.sampleMotion(waves: waves, at: now, phaseDelay: 0.0)
                let dateMotion = Self.sampleMotion(waves: waves, at: now, phaseDelay: 0.045)

                VStack(spacing: compact ? 0 : -2) {
                    LiquidGlassTypography(
                        text: dateString,
                        font: .system(size: dateSize, weight: .semibold, design: .rounded),
                        tracking: 0.5,
                        monospacedDigits: false,
                        palette: palette,
                        isSecondaryLabel: true,
                        refractionShift: dateMotion.refractionShift
                    )
                    .modifier(
                        LiquidGlassWaveEffect(
                            scaleX: 1.0 - 0.008 * dateMotion.primary,
                            scaleY: 1.0 + 0.011 * dateMotion.primary,
                            shearX: 0.011 * dateMotion.secondary,
                            rotationRadians: (-0.36 * dateMotion.secondary) * (.pi / 180.0),
                            translationY: -0.9 * abs(dateMotion.primary)
                        )
                    )

                    LiquidGlassTypography(
                        text: timeString,
                        font: .system(size: clockSize, weight: .heavy, design: .rounded),
                        tracking: 0,
                        monospacedDigits: true,
                        palette: palette,
                        isSecondaryLabel: false,
                        refractionShift: clockMotion.refractionShift
                    )
                    .modifier(
                        LiquidGlassWaveEffect(
                            scaleX: 1.0 - 0.013 * clockMotion.primary,
                            scaleY: 1.0 + 0.017 * clockMotion.primary,
                            shearX: 0.016 * clockMotion.secondary,
                            rotationRadians: (0.50 * clockMotion.secondary) * (.pi / 180.0),
                            translationY: -1.5 * abs(clockMotion.primary)
                        )
                    )
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .frame(height: 136)
        .allowsHitTesting(false)
        .onChange(of: beatEvent.generation) { _, newGen in
            guard newGen > 0, playbackState == .playing, animationIntensity > 0.02 else { return }

            let now = Date().timeIntervalSinceReferenceDate
            var updated = waves.filter { (now - $0.startTime) < Self.waveDuration }
            if updated.count >= 2 {
                updated.removeFirst()
            }
            updated.append(
                GlassBeatWave(
                    startTime: now,
                    intensity: max(0.20, min(1.0, beatEvent.intensity)),
                    direction: beatEvent.direction
                )
            )
            waves = updated
            scheduleWaveSettleCleanup(after: Self.waveDuration + 0.04)
        }
        .onChange(of: playbackState) { _, newState in
            if newState != .playing, !waves.isEmpty {
                // Allow active oscillations to smoothly decay back to perfectly still rest
                scheduleWaveSettleCleanup(after: Self.waveDuration)
            }
        }
        .onDisappear {
            settleTask?.cancel()
            settleTask = nil
            waves.removeAll()
        }
    }

    private func scheduleWaveSettleCleanup(after delay: TimeInterval) {
        settleTask?.cancel()
        let sleepNs = UInt64(max(0.05, delay) * 1_000_000_000)
        settleTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: sleepNs)
            guard !Task.isCancelled else { return }
            let now = Date().timeIntervalSinceReferenceDate
            let remaining = waves.filter { (now - $0.startTime) < Self.waveDuration }
            waves = remaining
        }
    }

    private struct WaveMotionSample {
        let primary: Double
        let secondary: Double
        let refractionShift: Double

        static let still = WaveMotionSample(primary: 0, secondary: 0, refractionShift: 0)
    }

    private static func sampleMotion(
        waves: [GlassBeatWave],
        at now: TimeInterval,
        phaseDelay: TimeInterval
    ) -> WaveMotionSample {
        guard !waves.isEmpty else { return .still }

        var primarySum = 0.0
        var secondarySum = 0.0

        for wave in waves {
            let elapsed = now - wave.startTime - phaseDelay
            guard elapsed >= 0, elapsed < waveDuration else { continue }

            // Smooth end taper so wave amplitude touches exactly 0.000 before cleanup
            let taperStart = waveDuration * 0.78
            let taper: Double
            if elapsed > taperStart {
                let u = min(1.0, (elapsed - taperStart) / (waveDuration - taperStart))
                taper = 1.0 - (u * u * (3.0 - 2.0 * u))
            } else {
                taper = 1.0
            }

            let envelope = exp(-elapsed * 4.6) * taper * wave.intensity
            // Sine starts at 0.0 at t=0, preventing sudden jumps when overlapping waves begin
            let osc1 = sin(elapsed * 2.0 * .pi * 1.42)
            let osc2 = sin(elapsed * 2.0 * .pi * 1.08)

            primarySum += envelope * osc1
            secondarySum += envelope * osc2 * wave.direction
        }

        let clampedPrimary = max(-1.0, min(1.0, primarySum))
        let clampedSecondary = max(-1.0, min(1.0, secondarySum))
        let refraction = max(-0.14, min(0.14, clampedSecondary * 0.14))

        return WaveMotionSample(
            primary: clampedPrimary,
            secondary: clampedSecondary,
            refractionShift: refraction
        )
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = .autoupdatingCurrent
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "EEEE, MMMM d"
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = .autoupdatingCurrent
        f.timeZone = .autoupdatingCurrent
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private static func formattedDate(from date: Date) -> String {
        dateFormatter.string(from: date)
    }

    private static func formattedTime(from date: Date) -> String {
        timeFormatter.string(from: date)
    }
}

/// Renders translucent optical Liquid Glass typography with carved inner bevel edges,
/// artwork chromatic refraction through `.ultraThinMaterial`, and zero opaque white fill.
private struct LiquidGlassTypography: View {
    let text: String
    let font: Font
    let tracking: CGFloat
    let monospacedDigits: Bool
    let palette: ArtworkPalette
    let isSecondaryLabel: Bool
    let refractionShift: Double

    @ViewBuilder
    private var baseText: some View {
        let raw = Text(text)
            .font(font)
            .tracking(tracking)
        if monospacedDigits {
            raw.monospacedDigit()
        } else {
            raw
        }
    }

    var body: some View {
        let materialOpacity = isSecondaryLabel ? 0.56 : 0.40
        let shadowOpacity = isSecondaryLabel ? 0.18 : 0.14
        let topRimStrength = isSecondaryLabel ? 0.72 : 0.80
        let bevelOffset = isSecondaryLabel ? 0.60 : 0.95

        ZStack {
            // 1. Subtle localized depth separation for bright or high-key album artwork
            //    (kept behind the glass stack so the transparent body interior remains crystal clear)
            baseText
                .foregroundStyle(Color.black.opacity(shadowOpacity))
                .blur(radius: isSecondaryLabel ? 2.8 : 5.0)
                .offset(y: isSecondaryLabel ? 1.2 : 2.0)

            baseText
                .foregroundStyle(Color.black.opacity(isSecondaryLabel ? 0.22 : 0.16))
                .blur(radius: 1.2)
                .offset(y: 0.8)

            // 2. Real translucent frosted backdrop sampling & refracting album artwork inside glyphs
            baseText
                .foregroundStyle(.ultraThinMaterial)
                .opacity(materialOpacity)

            // 3. Delicate internal chromatic dispersion tinted by album artwork palette
            baseText
                .foregroundStyle(
                    LinearGradient(
                        stops: [
                            .init(color: palette.primary.opacity(isSecondaryLabel ? 0.22 : 0.18), location: 0.0),
                            .init(color: palette.secondary.opacity(0.06), location: 0.50),
                            .init(color: palette.accent.opacity(isSecondaryLabel ? 0.20 : 0.16), location: 1.0)
                        ],
                        startPoint: UnitPoint(x: 0.25 + refractionShift, y: 0.0),
                        endPoint: UnitPoint(x: 0.75 - refractionShift, y: 1.0)
                    )
                )

            // 4. Translucent Liquid Glass body sheen (sheer middle window lets artwork shine through)
            baseText
                .foregroundStyle(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(isSecondaryLabel ? 0.56 : 0.46), location: 0.0),
                            .init(color: Color.white.opacity(isSecondaryLabel ? 0.14 : 0.06), location: 0.48),
                            .init(color: Color.white.opacity(isSecondaryLabel ? 0.34 : 0.24), location: 1.0)
                        ],
                        startPoint: UnitPoint(x: 0.45 + refractionShift, y: 0.0),
                        endPoint: UnitPoint(x: 0.55 - refractionShift, y: 1.0)
                    )
                )

            // 5. Carved optical top-left glass specular edge via destinationOut punch-out
            ZStack {
                baseText
                    .foregroundStyle(Color.white.opacity(topRimStrength))
                baseText
                    .offset(x: bevelOffset, y: bevelOffset * 1.15)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()

            // 6. Subtle opposite-side lower-right caustic glass rim
            ZStack {
                baseText
                    .foregroundStyle(Color.white.opacity(isSecondaryLabel ? 0.24 : 0.30))
                baseText
                    .offset(x: -bevelOffset * 0.72, y: -bevelOffset * 0.85)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
        }
    }
}

/// Pure GPU `GeometryEffect` applying center-pivoted elastic scale, shear, rotation, and lift
/// without disturbing text metrics, layout frame, or sibling views.
private struct LiquidGlassWaveEffect: GeometryEffect, Sendable {
    var scaleX: Double
    var scaleY: Double
    var shearX: Double
    var rotationRadians: Double
    var translationY: Double

    func effectValue(size: CGSize) -> ProjectionTransform {
        let cx = size.width * 0.5
        let cy = size.height * 0.5

        var transform = CGAffineTransform(translationX: cx, y: cy + translationY)
        transform = transform.rotated(by: rotationRadians)
        transform = transform.scaledBy(x: scaleX, y: scaleY)
        transform = CGAffineTransform(a: 1, b: 0, c: shearX, d: 1, tx: 0, ty: 0)
            .concatenating(transform)
        transform = transform.translatedBy(x: -cx, y: -cy)

        return ProjectionTransform(transform)
    }
}
