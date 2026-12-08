import AppKit
import SwiftUI

/// Native NSVisualEffectView wrapper for macOS Sonoma/Sequoia fallback translucency.
public struct VisualEffectGlassView: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode

    public init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = true
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

/// Adaptive Apple Liquid Glass surface: uses native macOS 26+ `.glassEffect` when available,
/// falling back cleanly to translucent frosted glass + specular edge highlight on macOS 14/15.
public struct LiquidGlassCard<Content: View>: View {
    public let cornerRadius: CGFloat
    public let tint: Color
    public let interactive: Bool
    @ViewBuilder public let content: () -> Content

    public init(
        cornerRadius: CGFloat = 26,
        tint: Color = .clear,
        interactive: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.interactive = interactive
        self.content = content
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        if #available(macOS 26.0, *) {
            content()
                .background(
                    shape.fill(tint.opacity(0.03))
                )
                .glassEffect(
                    .clear.tint(tint.opacity(0.05)).interactive(interactive),
                    in: shape
                )
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.22),
                                Color.white.opacity(0.05),
                                Color.white.opacity(0.12)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                )
                .shadow(color: Color.black.opacity(0.18), radius: 18, x: 0, y: 8)
        } else {
            content()
                .background {
                    ZStack {
                        VisualEffectGlassView(material: .hudWindow, blendingMode: .withinWindow)
                            .opacity(0.72)
                        shape.fill(tint.opacity(0.05))
                        shape.fill(Color.white.opacity(0.03))
                    }
                    .clipShape(shape)
                }
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.22),
                                Color.white.opacity(0.05),
                                Color.white.opacity(0.12)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                )
                .shadow(color: Color.black.opacity(0.18), radius: 18, x: 0, y: 8)
        }
    }
}

/// Asymmetric rounded message bubble shape with subtle Liquid Glass depth for conversational lyrics.
public struct LyricBubbleShape: InsettableShape {
    public let isTrailing: Bool
    public let radius: CGFloat
    public var insetAmount: CGFloat = 0

    public init(isTrailing: Bool, radius: CGFloat = 20, insetAmount: CGFloat = 0) {
        self.isTrailing = isTrailing
        self.radius = radius
        self.insetAmount = insetAmount
    }

    public func inset(by amount: CGFloat) -> LyricBubbleShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    public func path(in rect: CGRect) -> Path {
        let insetRect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let rVal = max(0, radius - insetAmount)
        let tailRadius = max(0, 7 - insetAmount)
        let r = UnevenRoundedRectangle(
            topLeadingRadius: rVal,
            bottomLeadingRadius: isTrailing ? rVal : tailRadius,
            bottomTrailingRadius: isTrailing ? tailRadius : rVal,
            topTrailingRadius: rVal,
            style: .continuous
        )
        return r.path(in: insetRect)
    }
}
