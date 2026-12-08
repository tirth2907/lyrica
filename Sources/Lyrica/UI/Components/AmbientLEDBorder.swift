import SwiftUI

/// Continuous, seamless rotating liquid LED perimeter lighting around all four screen edges.
/// - Uses Canvas concentric conic gradients instead of expensive full-screen Gaussian blur passes.
/// - Emits travelling liquid wave ripples along the perimeter when phrase/beat pulses occur.
/// - Remains isolated inside its own TimelineView so lyrics, clock, and island never re-render.
public struct AmbientLEDBorder: View {
    public let palette: ArtworkPalette
    public let playbackState: PlaybackState
    public let beatEvent: BeatPulseEvent
    public let animationIntensity: Double

    private struct LiquidWave {
        let startTime: TimeInterval
        let originAngle: Double
        let intensity: Double
    }

    @State private var waves: [LiquidWave] = []

    public init(
        palette: ArtworkPalette,
        playbackState: PlaybackState,
        beatEvent: BeatPulseEvent = .zero,
        animationIntensity: Double
    ) {
        self.palette = palette
        self.playbackState = playbackState
        self.beatEvent = beatEvent
        self.animationIntensity = animationIntensity
    }

    public var body: some View {
        let isPlaying = (playbackState == .playing)
        let interval = isPlaying ? (1.0 / 30.0) : (1.0 / 12.0)

        TimelineView(.animation(minimumInterval: interval, paused: animationIntensity <= 0.01)) { context in
            let now = context.date.timeIntervalSinceReferenceDate
            let baseAngle = (now * 10.0 * max(0.25, animationIntensity)).truncatingRemainder(dividingBy: 360.0)
            let baseOpacity = isPlaying ? 0.56 : 0.26

            Canvas { gfx, size in
                let rect = CGRect(origin: .zero, size: size)
                let center = CGPoint(x: rect.midX, y: rect.midY)

                // Seamless loop: first and last gradient colors match identically
                let liquidGradient = Gradient(colors: [
                    palette.primary,
                    palette.accent,
                    palette.secondary,
                    palette.primary.opacity(0.80),
                    palette.accent.opacity(0.92),
                    palette.secondary.opacity(0.85),
                    palette.primary
                ])

                let shading = GraphicsContext.Shading.conicGradient(
                    liquidGradient,
                    center: center,
                    angle: .degrees(baseAngle)
                )

                // Soft inward diffused glow via layered concentric edge strokes (zero GaussianBlur shader cost)
                let layers: [(inset: CGFloat, width: CGFloat, alpha: Double)] = [
                    (10, 22, 0.07),
                    (6, 12, 0.14),
                    (2.5, 5.0, 0.28),
                    (0.9, 1.8, 0.88)
                ]

                for layer in layers {
                    let pathRect = rect.insetBy(dx: layer.inset, dy: layer.inset)
                    let path = RoundedRectangle(cornerRadius: 6, style: .continuous).path(in: pathRect)
                    gfx.opacity = min(0.95, baseOpacity * layer.alpha)
                    gfx.stroke(path, with: shading, lineWidth: layer.width)
                }

                // Travelling liquid wave ripples along the perimeter on beat/phrase onset
                if isPlaying {
                    let waveDuration: TimeInterval = 1.15
                    for wave in waves {
                        let elapsed = now - wave.startTime
                        guard elapsed >= 0 && elapsed < waveDuration else { continue }
                        let progress = elapsed / waveDuration
                        let strength = max(0.30, min(1.0, wave.intensity))
                        let envelope = sin(progress * .pi) * animationIntensity * (0.55 + strength * 0.60)
                        guard envelope > 0.01 else { continue }

                        let travelAngle = wave.originAngle + progress * 110.0
                        let waveGradient = Gradient(stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .clear, location: 0.36),
                            .init(color: palette.primary.opacity(0.55 * envelope), location: 0.44),
                            .init(color: Color.white.opacity(0.42 * envelope), location: 0.50),
                            .init(color: palette.accent.opacity(0.65 * envelope), location: 0.56),
                            .init(color: .clear, location: 0.64),
                            .init(color: .clear, location: 1.0)
                        ])

                        let waveShading = GraphicsContext.Shading.conicGradient(
                            waveGradient,
                            center: center,
                            angle: .degrees(travelAngle)
                        )

                        let outerPath = RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .path(in: rect.insetBy(dx: 7, dy: 7))
                        gfx.opacity = 0.65 * envelope
                        gfx.stroke(outerPath, with: waveShading, lineWidth: 16 + CGFloat(envelope * 12))

                        let corePath = RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .path(in: rect.insetBy(dx: 1.5, dy: 1.5))
                        gfx.opacity = 0.90 * envelope
                        gfx.stroke(corePath, with: waveShading, lineWidth: 3.4 + CGFloat(envelope * 1.8))
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 1.2), value: palette)
        .onChange(of: beatEvent.generation) { _, newGen in
            guard newGen > 0, playbackState == .playing, animationIntensity > 0.05 else { return }
            let now = Date().timeIntervalSinceReferenceDate
            let currentBase = (now * 10.0 * max(0.25, animationIntensity)).truncatingRemainder(dividingBy: 360.0)
            // Keep at most 2 concurrent waves so rapid beats blend gracefully without chaos
            var updated = waves.filter { now - $0.startTime < 1.15 }
            if updated.count >= 2 {
                updated.removeFirst()
            }
            let offset = Double((newGen % 4) * 90)
            updated.append(
                LiquidWave(
                    startTime: now,
                    originAngle: currentBase + offset,
                    intensity: beatEvent.intensity
                )
            )
            waves = updated
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
