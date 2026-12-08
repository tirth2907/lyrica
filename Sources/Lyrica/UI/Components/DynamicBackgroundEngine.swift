import AppKit
import SwiftUI

/// Renders a stationary, edge-to-edge full-screen album artwork background so the cover art
/// remains recognizable beneath subtle blur, extracted-color gradients, and a dark Liquid Glass veil.
/// Transitions smoothly across song changes via opacity crossfade without drifting, zooming, or parallax.
public struct DynamicBackgroundEngine: View {
    public let artwork: LoadedArtwork
    public let blurIntensity: Double
    public let brightness: Double
    public let animationIntensity: Double
    public let parallaxOffset: CGSize

    public init(
        artwork: LoadedArtwork,
        blurIntensity: Double,
        brightness: Double,
        animationIntensity: Double = 0,
        parallaxOffset: CGSize = .zero
    ) {
        self.artwork = artwork
        self.blurIntensity = blurIntensity
        self.brightness = brightness
        self.animationIntensity = animationIntensity
        self.parallaxOffset = parallaxOffset
    }

    public var body: some View {
        GeometryReader { geo in
            let blurRadius = 2.0 + blurIntensity * 20.0

            ZStack {
                artwork.palette.deepBase
                    .animation(.easeInOut(duration: 0.85), value: artwork.palette)

                if let nsImage = artwork.image {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .blur(radius: blurRadius, opaque: true)
                        .saturation(1.10)
                        .opacity(0.62 + brightness * 0.34)
                        .id(artwork.visualKey)
                        .transition(.opacity.animation(.easeInOut(duration: 0.85)))
                }

                // Static artwork-derived horizontal gradient veil
                LinearGradient(
                    stops: [
                        .init(color: artwork.palette.deepBase.opacity(0.66 - brightness * 0.24), location: 0.0),
                        .init(color: Color.black.opacity(0.24 - brightness * 0.10), location: 0.45),
                        .init(color: artwork.palette.deepBase.opacity(0.74 - brightness * 0.22), location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )

                // Static extracted-color atmospheric tint
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [artwork.palette.primary.opacity(0.55), .clear],
                                center: .center,
                                startRadius: 10,
                                endRadius: geo.size.width * 0.42
                            )
                        )
                        .frame(width: geo.size.width * 0.85, height: geo.size.width * 0.85)
                        .offset(x: -geo.size.width * 0.22, y: -geo.size.height * 0.16)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [artwork.palette.secondary.opacity(0.50), .clear],
                                center: .center,
                                startRadius: 10,
                                endRadius: geo.size.width * 0.40
                            )
                        )
                        .frame(width: geo.size.width * 0.78, height: geo.size.width * 0.78)
                        .offset(x: geo.size.width * 0.22, y: geo.size.height * 0.18)
                }
                .blendMode(.softLight)
                .opacity(0.42)
                .animation(.easeInOut(duration: 0.85), value: artwork.palette)

                // Dark translucent contrast scrim
                RadialGradient(
                    colors: [
                        Color.black.opacity(max(0.14, 0.46 - brightness * 0.36)),
                        Color.black.opacity(max(0.32, 0.72 - brightness * 0.34))
                    ],
                    center: .center,
                    startRadius: geo.size.width * 0.14,
                    endRadius: max(geo.size.width, geo.size.height) * 0.80
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .drawingGroup(opaque: true)
        }
        .ignoresSafeArea()
    }
}
