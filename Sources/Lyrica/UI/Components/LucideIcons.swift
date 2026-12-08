import SwiftUI

/// Exact Lucide 24x24 vector icon shapes rendered natively at Retina crispness.
public enum Lucide {
    public struct SkipBack: Shape {
        public init() {}
        public func path(in rect: CGRect) -> Path {
            let sx = rect.width / 24.0
            let sy = rect.height / 24.0
            var path = Path()
            // Polygon: M19 20 L9 12 L19 4 Z
            path.move(to: CGPoint(x: 19 * sx, y: 20 * sy))
            path.addLine(to: CGPoint(x: 9 * sx, y: 12 * sy))
            path.addLine(to: CGPoint(x: 19 * sx, y: 4 * sy))
            path.closeSubpath()
            // Bar: M5 19 L5 5
            path.move(to: CGPoint(x: 5 * sx, y: 19 * sy))
            path.addLine(to: CGPoint(x: 5 * sx, y: 5 * sy))
            return path
        }
    }

    public struct SkipForward: Shape {
        public init() {}
        public func path(in rect: CGRect) -> Path {
            let sx = rect.width / 24.0
            let sy = rect.height / 24.0
            var path = Path()
            // Polygon: M5 4 L15 12 L5 20 Z
            path.move(to: CGPoint(x: 5 * sx, y: 4 * sy))
            path.addLine(to: CGPoint(x: 15 * sx, y: 12 * sy))
            path.addLine(to: CGPoint(x: 5 * sx, y: 20 * sy))
            path.closeSubpath()
            // Bar: M19 5 L19 19
            path.move(to: CGPoint(x: 19 * sx, y: 5 * sy))
            path.addLine(to: CGPoint(x: 19 * sx, y: 19 * sy))
            return path
        }
    }

    public struct Play: Shape {
        public init() {}
        public func path(in rect: CGRect) -> Path {
            let sx = rect.width / 24.0
            let sy = rect.height / 24.0
            var path = Path()
            // Polygon: M6 3 L20 12 L6 21 Z
            path.move(to: CGPoint(x: 6 * sx, y: 3 * sy))
            path.addLine(to: CGPoint(x: 20 * sx, y: 12 * sy))
            path.addLine(to: CGPoint(x: 6 * sx, y: 21 * sy))
            path.closeSubpath()
            return path
        }
    }

    public struct Pause: Shape {
        public init() {}
        public func path(in rect: CGRect) -> Path {
            let sx = rect.width / 24.0
            let sy = rect.height / 24.0
            var path = Path()
            path.addRoundedRect(in: CGRect(x: 6 * sx, y: 4 * sy, width: 4 * sx, height: 16 * sy), cornerSize: CGSize(width: 1 * sx, height: 1 * sy))
            path.addRoundedRect(in: CGRect(x: 14 * sx, y: 4 * sy, width: 4 * sx, height: 16 * sy), cornerSize: CGSize(width: 1 * sx, height: 1 * sy))
            return path
        }
    }

    public struct MusicNote: Shape {
        public init() {}
        public func path(in rect: CGRect) -> Path {
            let sx = rect.width / 24.0
            let sy = rect.height / 24.0
            var path = Path()
            // Stem & beam
            path.move(to: CGPoint(x: 9 * sx, y: 18 * sy))
            path.addLine(to: CGPoint(x: 9 * sx, y: 5 * sy))
            path.addLine(to: CGPoint(x: 21 * sx, y: 3 * sy))
            path.addLine(to: CGPoint(x: 21 * sx, y: 16 * sy))
            // Circles
            path.addEllipse(in: CGRect(x: 3 * sx, y: 15 * sy, width: 6 * sx, height: 6 * sy))
            path.addEllipse(in: CGRect(x: 15 * sx, y: 13 * sy, width: 6 * sx, height: 6 * sy))
            return path
        }
    }

    public struct Disc: Shape {
        public init() {}
        public func path(in rect: CGRect) -> Path {
            let sx = rect.width / 24.0
            let sy = rect.height / 24.0
            var path = Path()
            path.addEllipse(in: CGRect(x: 2 * sx, y: 2 * sy, width: 20 * sx, height: 20 * sy))
            path.addEllipse(in: CGRect(x: 10 * sx, y: 10 * sy, width: 4 * sx, height: 4 * sy))
            return path
        }
    }
}

/// Renders a Lucide vector icon with crisp stroke and optional subtle fill.
public struct LucideIcon<S: Shape>: View {
    public let shape: S
    public var size: CGFloat = 18
    public var lineWidth: CGFloat = 2.0
    public var filled: Bool = false

    public init(_ shape: S, size: CGFloat = 18, lineWidth: CGFloat = 2.0, filled: Bool = false) {
        self.shape = shape
        self.size = size
        self.lineWidth = lineWidth
        self.filled = filled
    }

    public var body: some View {
        ZStack {
            if filled {
                shape.fill(.primary)
            }
            shape.stroke(
                .primary,
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(width: size, height: size)
    }
}
