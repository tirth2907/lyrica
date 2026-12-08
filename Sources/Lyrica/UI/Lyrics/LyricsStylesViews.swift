import SwiftUI

/// Wraps word tokens naturally without layout shifts across word-highlight frames.
public struct WordFlowLayout: Layout {
    public var horizontalSpacing: CGFloat = 10
    public var verticalSpacing: CGFloat = 8
    public var alignment: HorizontalAlignment = .center

    public init(
        horizontalSpacing: CGFloat = 10,
        verticalSpacing: CGFloat = 8,
        alignment: HorizontalAlignment = .center
    ) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
        self.alignment = alignment
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 760
        let rows = computeRows(maxWidth: maxWidth, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * verticalSpacing
        return CGSize(width: maxWidth, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = computeRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY

        for row in rows {
            var x: CGFloat
            switch alignment {
            case .leading:
                x = bounds.minX
            case .trailing:
                x = bounds.maxX - row.width
            default:
                x = bounds.minX + (bounds.width - row.width) / 2.0
            }

            for item in row.items {
                let size = item.size
                item.subview.place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2.0),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + horizontalSpacing
            }
            y += row.height + verticalSpacing
        }
    }

    private struct RowItem {
        let subview: LayoutSubview
        let size: CGSize
    }

    private struct Row {
        var items: [RowItem] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].items.isEmpty ? size.width : size.width + horizontalSpacing
            if !rows[rows.count - 1].items.isEmpty && rows[rows.count - 1].width + needed > maxWidth {
                rows.append(Row())
            }
            var current = rows[rows.count - 1]
            current.width += current.items.isEmpty ? size.width : size.width + horizontalSpacing
            current.height = max(current.height, size.height)
            current.items.append(RowItem(subview: subview, size: size))
            rows[rows.count - 1] = current
        }
        return rows.filter { !$0.items.isEmpty }
    }
}

// MARK: - Style 1: Smooth Fade

struct SmoothFadeLyricsView: View {
    let lines: [LyricLine]
    let syncState: LyricsSyncState
    let animationIntensity: Double

    var body: some View {
        let activeLine = syncState.activeLineIndex.flatMap { idx in
            lines.indices.contains(idx) ? lines[idx] : nil
        }

        ZStack {
            if let line = activeLine, !line.isInstrumental {
                Text(line.text)
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineSpacing(8)
                    .shadow(color: .black.opacity(0.28), radius: 18, y: 6)
                    .id(line.id)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.96)),
                            removal: .opacity.combined(with: .scale(scale: 1.03))
                        )
                    )
            } else if syncState.isInstrumentalGap {
                InstrumentalPulseView(progress: syncState.isInIntro ? syncState.introProgress : syncState.lineProgress)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.48 - animationIntensity * 0.12), value: syncState.activeLineIndex)
        .frame(maxWidth: 820)
    }
}

// MARK: - Style 2: Word Highlight

struct WordHighlightLyricsView: View {
    let lines: [LyricLine]
    let syncState: LyricsSyncState
    let wordLevelEnabled: Bool
    let currentTime: TimeInterval
    let animationIntensity: Double

    var body: some View {
        let activeIdx = syncState.activeLineIndex
        let prevLine = activeIdx.flatMap { $0 > 0 ? lines[$0 - 1] : nil }
        let activeLine = activeIdx.flatMap { lines.indices.contains($0) ? lines[$0] : nil }
        let nextLine = activeIdx.flatMap { $0 + 1 < lines.count ? lines[$0 + 1] : nil }

        VStack(spacing: 28) {
            if let prev = prevLine, !prev.isInstrumental {
                Text(prev.text)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.24))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .transition(.opacity)
            } else {
                Color.clear.frame(height: 30)
            }

            if let line = activeLine, !line.isInstrumental {
                HighlightedLineContent(
                    line: line,
                    syncState: syncState,
                    wordLevelEnabled: wordLevelEnabled,
                    currentTime: currentTime
                )
                .id(line.id)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else if syncState.isInstrumentalGap {
                InstrumentalPulseView(progress: syncState.isInIntro ? syncState.introProgress : syncState.lineProgress)
            }

            if let next = nextLine, !next.isInstrumental {
                Text(next.text)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.32))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .transition(.opacity)
            } else {
                Color.clear.frame(height: 30)
            }
        }
        .animation(AnimationController.shared.lineTransitionSpring(intensity: animationIntensity), value: activeIdx)
        .frame(maxWidth: 860)
    }
}

private struct HighlightedLineContent: View {
    let line: LyricLine
    let syncState: LyricsSyncState
    let wordLevelEnabled: Bool
    let currentTime: TimeInterval

    var body: some View {
        if wordLevelEnabled && line.hasWordTimings {
            WordFlowLayout(horizontalSpacing: 11, verticalSpacing: 8, alignment: .center) {
                ForEach(line.words) { word in
                    let state = wordVisualState(for: word)
                    Text(word.text)
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(state.opacity))
                        .scaleEffect(state.scale)
                        .shadow(color: Color.white.opacity(state.isActive ? 0.28 : 0), radius: 14)
                }
            }
        } else if wordLevelEnabled {
            // Graceful line-level fallback when exact word timestamps are unavailable:
            // softly sweeps across words proportional to line duration.
            let tokens = line.text.split(separator: " ").map(String.init)
            let totalChars = max(1, tokens.reduce(0) { $0 + $1.count })
            let targetCharPos = syncState.lineProgress * Double(totalChars)

            WordFlowLayout(horizontalSpacing: 11, verticalSpacing: 8, alignment: .center) {
                ForEach(Array(tokens.enumerated()), id: \.offset) { idx, token in
                    let prefixChars = tokens.prefix(idx).reduce(0) { $0 + $1.count }
                    let endChars = prefixChars + token.count
                    let isSung = targetCharPos >= Double(endChars)
                    let isCurrent = targetCharPos >= Double(prefixChars) && targetCharPos < Double(endChars)
                    let opacity = isSung ? 0.96 : (isCurrent ? 1.0 : 0.34)
                    let scale: CGFloat = isCurrent ? 1.04 : 1.0

                    Text(token)
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(opacity))
                        .scaleEffect(scale)
                        .shadow(color: Color.white.opacity(isCurrent ? 0.24 : 0), radius: 12)
                }
            }
        } else {
            // Pure line-level sync when user turns off word-level synchronization
            Text(line.text)
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
        }
    }

    private func wordVisualState(for word: LyricWord) -> (opacity: Double, scale: CGFloat, isActive: Bool) {
        if currentTime >= word.endTime {
            return (0.96, 1.0, false)
        } else if currentTime >= word.startTime {
            let duration = max(0.08, word.endTime - word.startTime)
            let p = min(1, max(0, (currentTime - word.startTime) / duration))
            return (0.45 + p * 0.55, 1.0 + sin(p * .pi) * 0.05, true)
        } else {
            return (0.34, 1.0, false)
        }
    }
}

// MARK: - Style 3: Typewriter

struct TypewriterLyricsView: View {
    let lines: [LyricLine]
    let syncState: LyricsSyncState
    let animationIntensity: Double

    var body: some View {
        let activeIdx = syncState.activeLineIndex
        let activeLine = activeIdx.flatMap { lines.indices.contains($0) ? lines[$0] : nil }
        let nextLine = activeIdx.flatMap { $0 + 1 < lines.count ? lines[$0 + 1] : nil }

        VStack(spacing: 28) {
            if let line = activeLine, !line.isInstrumental {
                let revealFraction = min(1.0, max(0.0, syncState.lineProgress * 1.18))
                let count = Int((Double(line.text.count) * revealFraction).rounded(.up))
                let splitIndex = line.text.index(line.text.startIndex, offsetBy: min(count, line.text.count))
                let revealed = String(line.text[..<splitIndex])
                let hidden = String(line.text[splitIndex...])

                // Pre-laid out with ghost remainder so centered lines never jitter horizontally
                (
                    Text(revealed)
                        .foregroundColor(.white)
                    + Text(hidden)
                        .foregroundColor(.white.opacity(0.16))
                )
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .lineSpacing(8)
                .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
                .id(line.id)
                .transition(.opacity)
            } else if syncState.isInstrumentalGap {
                InstrumentalPulseView(progress: syncState.isInIntro ? syncState.introProgress : syncState.lineProgress)
            }

            if let next = nextLine, !next.isInstrumental {
                Text(next.text)
                    .font(.system(size: 22, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.26))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
            }
        }
        .animation(AnimationController.shared.lineTransitionSpring(intensity: animationIntensity), value: activeIdx)
        .frame(maxWidth: 840)
    }
}

// MARK: - Style 4: Vertical Scroll

struct VerticalScrollLyricsView: View {
    let lines: [LyricLine]
    let syncState: LyricsSyncState
    let wordLevelEnabled: Bool
    let currentTime: TimeInterval
    let animationIntensity: Double
    let onSeekToLine: (TimeInterval) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 24) {
                    Color.clear.frame(height: 180)

                    ForEach(lines) { line in
                        let isActive = syncState.activeLineIndex == line.id
                        let distance = syncState.activeLineIndex.map { abs($0 - line.id) } ?? 99
                        let opacity = isActive ? 1.0 : max(0.14, 0.56 - Double(distance) * 0.12)
                        let blurAmount: CGFloat = isActive ? 0 : min(3.2, CGFloat(distance) * 0.7)
                        let scale: CGFloat = isActive ? 1.04 : 0.94

                        Group {
                            if line.isInstrumental {
                                if isActive {
                                    InstrumentalPulseView(progress: syncState.lineProgress)
                                } else {
                                    Text("•••")
                                        .font(.system(size: 24, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.25))
                                }
                            } else if isActive && wordLevelEnabled && line.hasWordTimings {
                                HighlightedLineContent(
                                    line: line,
                                    syncState: syncState,
                                    wordLevelEnabled: true,
                                    currentTime: currentTime
                                )
                            } else {
                                Text(line.text)
                                    .font(.system(size: isActive ? 38 : 30, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white.opacity(opacity))
                                    .multilineTextAlignment(.center)
                                    .lineSpacing(6)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 6)
                        .scaleEffect(scale)
                        .blur(radius: blurAmount)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onSeekToLine(line.startTime)
                        }
                        .id(line.id)
                    }

                    Color.clear.frame(height: 200)
                }
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity)
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.16),
                        .init(color: .black, location: 0.84),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .onChange(of: syncState.activeLineIndex) { _, newIndex in
                guard let newIndex else { return }
                withAnimation(AnimationController.shared.lineTransitionSpring(intensity: animationIntensity)) {
                    proxy.scrollTo(newIndex, anchor: .center)
                }
            }
            .onAppear {
                if let idx = syncState.activeLineIndex {
                    proxy.scrollTo(idx, anchor: .center)
                }
            }
        }
    }
}

// MARK: - Style 5: Floating Lyrics

struct FloatingLyricsView: View {
    let lines: [LyricLine]
    let syncState: LyricsSyncState
    let animationIntensity: Double

    var body: some View {
        let activeIdx = syncState.activeLineIndex
        let prevLine = activeIdx.flatMap { $0 > 0 ? lines[$0 - 1] : nil }
        let activeLine = activeIdx.flatMap { lines.indices.contains($0) ? lines[$0] : nil }
        let nextLine = activeIdx.flatMap { $0 + 1 < lines.count ? lines[$0 + 1] : nil }

        VStack(spacing: 34) {
            if let prev = prevLine, !prev.isInstrumental {
                Text(prev.text)
                    .font(.system(size: 25, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.20))
                    .blur(radius: 1.4)
                    .scaleEffect(0.90)
                    .offset(y: -8 * animationIntensity)
                    .multilineTextAlignment(.center)
                    .id("prev-\(prev.id)")
            } else {
                Color.clear.frame(height: 32)
            }

            if let line = activeLine, !line.isInstrumental {
                Text(line.text)
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineSpacing(8)
                    .shadow(color: .black.opacity(0.32), radius: 22, y: 10)
                    .id("active-\(line.id)")
                    .transition(
                        .asymmetric(
                            insertion: .opacity
                                .combined(with: .offset(y: 26 * animationIntensity))
                                .combined(with: .scale(scale: 0.92)),
                            removal: .opacity
                                .combined(with: .offset(y: -28 * animationIntensity))
                                .combined(with: .scale(scale: 1.04))
                        )
                    )
            } else if syncState.isInstrumentalGap {
                InstrumentalPulseView(progress: syncState.isInIntro ? syncState.introProgress : syncState.lineProgress)
            }

            if let next = nextLine, !next.isInstrumental {
                Text(next.text)
                    .font(.system(size: 25, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.28))
                    .blur(radius: 0.9)
                    .scaleEffect(0.94)
                    .offset(y: 8 * animationIntensity)
                    .multilineTextAlignment(.center)
                    .id("next-\(next.id)")
            } else {
                Color.clear.frame(height: 32)
            }
        }
        .animation(.spring(response: 0.65, dampingFraction: 0.84), value: activeIdx)
        .frame(maxWidth: 840)
    }
}

// MARK: - Style 6: Minimal Focus

struct MinimalFocusLyricsView: View {
    let lines: [LyricLine]
    let syncState: LyricsSyncState
    let animationIntensity: Double

    var body: some View {
        let activeIdx = syncState.activeLineIndex
        let prevLine = activeIdx.flatMap { $0 > 0 ? lines[$0 - 1] : nil }
        let activeLine = activeIdx.flatMap { lines.indices.contains($0) ? lines[$0] : nil }
        let nextLine = activeIdx.flatMap { $0 + 1 < lines.count ? lines[$0 + 1] : nil }

        VStack(spacing: 26) {
            if let prev = prevLine, !prev.isInstrumental {
                Text(prev.text)
                    .font(.system(size: 22, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.28))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            } else {
                Color.clear.frame(height: 26)
            }

            if let line = activeLine, !line.isInstrumental {
                Text(line.text)
                    .font(.system(size: 48, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineSpacing(8)
                    .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
                    .id(line.id)
                    .transition(.opacity.combined(with: .offset(y: 8)))
            } else if syncState.isInstrumentalGap {
                InstrumentalPulseView(progress: syncState.isInIntro ? syncState.introProgress : syncState.lineProgress)
            }

            if let next = nextLine, !next.isInstrumental {
                Text(next.text)
                    .font(.system(size: 22, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.36))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            } else {
                Color.clear.frame(height: 26)
            }
        }
        .animation(AnimationController.shared.lineTransitionSpring(intensity: animationIntensity), value: activeIdx)
        .frame(maxWidth: 840)
    }
}

// MARK: - Instrumental / Intro Indicator

struct InstrumentalPulseView: View {
    let progress: Double

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 14) {
                ForEach(0..<3, id: \.self) { idx in
                    let phase = sin(t * 2.4 - Double(idx) * 0.65)
                    let scale = 0.85 + (phase + 1.0) * 0.2
                    let opacity = 0.35 + (phase + 1.0) * 0.28
                    Circle()
                        .fill(Color.white.opacity(opacity))
                        .frame(width: 12, height: 12)
                        .scaleEffect(scale)
                }
            }
            .padding(.vertical, 16)
        }
    }
}
