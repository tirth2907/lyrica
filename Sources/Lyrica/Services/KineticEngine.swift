import CoreGraphics
import Foundation

/// Curated 16-voice editorial, calligraphic, brush, display, and modern typographic palette for Kinetic Lyrics.
public enum KineticTypographyVoice: String, CaseIterable, Equatable, Sendable {
    case monumentalSerif
    case fashionEditorialSerif
    case dramaticItalicSerif
    case flourishCalligraphy
    case copperplateScript
    case painterlyBrush
    case handwrittenNote
    case brutalistCompressed
    case geometricExtraBold
    case ultrawideWhisper
    case condensedOblique
    case delicateHairline
    case humanistSculpted
    case smallCapsSpecimen
    case editorialMonospace
    case architectSans
}

/// Three-level visual hierarchy governing scale, presence, and spatial territory.
public enum KineticHierarchyTier: Int, CaseIterable, Equatable, Sendable {
    case primary = 0    // Towering focal word/statement anchoring composition
    case secondary = 1  // Medium contrasting editorial voice
    case accent = 2     // Small delicate calligraphic/tracked marginalia in negative space
}

/// Selective art-directed highlight embellishments (applied sparingly so key words genuinely shine).
public enum KineticHighlightStyle: Int, Equatable, Sendable {
    case none = 0
    case editorialUnderline = 1
    case luminousHalo = 2
    case hairlineFrameAccent = 3
}

/// Diverse spatial & typographic animation trajectories paired with font personality.
public enum KineticMotionStyle: String, CaseIterable, Equatable, Sendable {
    case gravityFall
    case horizonDrift
    case risingDissolve
    case pinpointBloom
    case elasticCompress
    case slitClipReveal
    case diagonalSweep
    case verticalSidebar
}

/// Depth plane within the typographic poster composition.
public enum KineticDepthLayer: Int, Equatable, Sendable {
    case backgroundEcho = 0
    case midgroundEditorial = 1
    case foregroundHero = 2
}

/// Artwork-reactive ink & gradient treatment.
public enum KineticColorTreatment: Int, Equatable, Sendable {
    case ivoryCrisp = 0
    case artworkAccent = 1
    case artworkGradient = 2
    case warmCream = 3
    case mutedMist = 4
}

/// Text casing treatment aligned with each typographic voice.
public enum KineticTextCase: Int, Equatable, Sendable {
    case original = 0
    case uppercase = 1
    case lowercase = 2
}

/// A single typographic element positioned and animated inside the Kinetic Lyrics stage.
public struct KineticGlyphToken: Identifiable, Equatable, Sendable {
    public let id: String
    public let lineID: Int
    public let wordIndex: Int?
    public let text: String
    public let formattedText: String
    public let revealSongTime: TimeInterval
    public let revealMotionTime: TimeInterval
    public let lifetime: TimeInterval

    /// Normalized stage anchor (0...1 in both axes).
    public let nx: Double
    public let ny: Double

    /// Motion vector & angular parameters in normalized coordinates / degrees.
    public let driftX: Double
    public let driftY: Double
    public let startAngleDegrees: Double
    public let endAngleDegrees: Double
    public let entranceOffsetX: Double
    public let entranceOffsetY: Double
    public let visualStaggerDelay: TimeInterval

    /// Typographic characteristics.
    public let voice: KineticTypographyVoice
    public let hierarchyTier: KineticHierarchyTier
    public let highlightStyle: KineticHighlightStyle
    public let motionStyle: KineticMotionStyle
    public let depthLayer: KineticDepthLayer
    public let colorTreatment: KineticColorTreatment
    public let baseFontScale: Double
    public let tracking: Double
    public let isHeroWord: Bool
    public let prefersMaskClip: Bool
    public let seedPhase: Double

    public var isLineCluster: Bool { wordIndex == nil }

    func withRevealMotionTime(_ newMotionTime: TimeInterval) -> KineticGlyphToken {
        KineticGlyphToken(
            id: id,
            lineID: lineID,
            wordIndex: wordIndex,
            text: text,
            formattedText: formattedText,
            revealSongTime: revealSongTime,
            revealMotionTime: newMotionTime,
            lifetime: lifetime,
            nx: nx,
            ny: ny,
            driftX: driftX,
            driftY: driftY,
            startAngleDegrees: startAngleDegrees,
            endAngleDegrees: endAngleDegrees,
            entranceOffsetX: entranceOffsetX,
            entranceOffsetY: entranceOffsetY,
            visualStaggerDelay: visualStaggerDelay,
            voice: voice,
            hierarchyTier: hierarchyTier,
            highlightStyle: highlightStyle,
            motionStyle: motionStyle,
            depthLayer: depthLayer,
            colorTreatment: colorTreatment,
            baseFontScale: baseFontScale,
            tracking: tracking,
            isHeroWord: isHeroWord,
            prefersMaskClip: prefersMaskClip,
            seedPhase: seedPhase
        )
    }
}

/// Authoritative timestamp-driven choreography engine for Kinetic Lyrics.
/// Driven exclusively by `LyricsPlaybackCoordinator` (or isolated Catalogue demo clock) — never spawns independent timers.
@MainActor
public final class KineticEngine: ObservableObject {
    @Published public private(set) var tokens: [KineticGlyphToken] = []
    @Published public private(set) var activeTokenID: String?
    @Published public private(set) var activeLineID: Int?
    @Published public private(set) var trackKey: String = ""

    private var lastProcessedLineIndex: Int?
    private var lastProcessedPosition: TimeInterval = 0
    private var lastWordMode: Bool = true
    private let maxRetainedTokens = 26

    public init() {}

    public func reset(for newTrackKey: String = "") {
        trackKey = newTrackKey
        tokens = []
        activeTokenID = nil
        activeLineID = nil
        lastProcessedLineIndex = nil
        lastProcessedPosition = 0
    }

    public func sync(
        trackKey: String,
        document: LyricsDocument?,
        syncState: LyricsSyncState,
        position: TimeInterval,
        wordLevelEnabled: Bool,
        atMotionTime motionTime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        if trackKey != self.trackKey {
            reset(for: trackKey)
        }

        if wordLevelEnabled != lastWordMode {
            lastWordMode = wordLevelEnabled
            reset(for: trackKey)
        }

        guard let document,
              document.trackIdentityKey == trackKey,
              !document.lines.isEmpty else {
            if !tokens.isEmpty {
                reset(for: trackKey)
            }
            lastProcessedPosition = position
            return
        }

        let lines = document.lines

        guard let activeIdx = syncState.activeLineIndex, lines.indices.contains(activeIdx) else {
            if !tokens.isEmpty && position < lines[0].startTime {
                tokens = []
                activeTokenID = nil
                activeLineID = nil
                lastProcessedLineIndex = nil
            }
            lastProcessedPosition = position
            return
        }

        let isBackwardJump = position < lastProcessedPosition - 0.8 ||
            (lastProcessedLineIndex != nil && activeIdx < lastProcessedLineIndex!)

        if isBackwardJump {
            tokens.removeAll { $0.revealSongTime > position + 0.001 }
            tokens = tokens.map { tok in
                let offset = min(1.2, max(0.0, position - tok.revealSongTime))
                return tok.withRevealMotionTime(max(0.0, motionTime - offset))
            }
        }

        let currentLine = lines[activeIdx]

        // Mid-song late load or forward scrub: reset stale past visuals cleanly and render only current active lyric
        let skippedMultipleLines: Bool
        if let prevIdx = lastProcessedLineIndex, activeIdx > prevIdx + 1 {
            let onlyInstrumentalsSkipped = lines[(prevIdx + 1)..<activeIdx].allSatisfy(\.isInstrumental)
            skippedMultipleLines = !onlyInstrumentalsSkipped
        } else {
            skippedMultipleLines = (lastProcessedLineIndex == nil && activeIdx > 0 && tokens.isEmpty)
        }

        if skippedMultipleLines && !isBackwardJump {
            reset(for: trackKey)
        }

        // Instrumental sections: clear active focal highlight, prune expired echoes, and never synthesize words
        if currentLine.isInstrumental {
            tokens.removeAll { (motionTime - $0.revealMotionTime) > ($0.lifetime + 0.6) }
            activeLineID = currentLine.id
            activeTokenID = nil
            lastProcessedLineIndex = activeIdx
            lastProcessedPosition = position
            return
        }

        let useWordTimings = wordLevelEnabled && currentLine.hasWordTimings
        var didMutate = false

        if useWordTimings {
            let dueWords = currentLine.words.filter { $0.startTime <= position + 0.005 }
            let heroWordID = Self.selectHeroWordID(in: currentLine.words)
            let archetype = Self.archetype(forLineID: currentLine.id, trackKey: trackKey)

            for (slotIdx, word) in dueWords.enumerated() {
                let tokenID = "K-\(currentLine.id)-W\(word.id)"
                if !tokens.contains(where: { $0.id == tokenID }) {
                    let token = makeWordToken(
                        id: tokenID,
                        line: currentLine,
                        word: word,
                        wordOrdinal: word.id,
                        totalWords: max(1, currentLine.words.count),
                        isHero: word.id == heroWordID,
                        archetype: archetype,
                        slotIndex: slotIdx,
                        motionTime: motionTime
                    )
                    tokens.append(token)
                    didMutate = true
                }
            }

            if let activeWord = syncState.activeWordIndex {
                activeTokenID = "K-\(currentLine.id)-W\(activeWord)"
            } else if let lastDue = dueWords.last {
                activeTokenID = "K-\(currentLine.id)-W\(lastDue.id)"
            }
        } else {
            // Line-level timestamps: decompose into curated multi-hierarchy clusters sharing exact `line.startTime`.
            let linePrefix = "K-\(currentLine.id)-C"
            if !tokens.contains(where: { $0.id.hasPrefix(linePrefix) }) {
                let builtClusters = makeLineClusters(
                    line: currentLine,
                    linePrefix: linePrefix,
                    motionTime: motionTime
                )
                tokens.append(contentsOf: builtClusters)
                activeTokenID = builtClusters.first(where: \.isHeroWord)?.id ?? builtClusters.last?.id
                didMutate = true
            } else if activeTokenID == nil || !tokens.contains(where: { $0.id == activeTokenID && $0.lineID == currentLine.id }) {
                let lineTokens = tokens.filter { $0.lineID == currentLine.id }
                activeTokenID = lineTokens.first(where: \.isHeroWord)?.id ?? lineTokens.last?.id
            }
        }

        activeLineID = currentLine.id
        lastProcessedLineIndex = activeIdx
        lastProcessedPosition = position

        tokens.removeAll { (motionTime - $0.revealMotionTime) > ($0.lifetime + 0.6) && $0.lineID != currentLine.id }
        if didMutate && tokens.count > maxRetainedTokens {
            let overflow = tokens.count - maxRetainedTokens
            tokens.removeFirst(overflow)
        }
    }

    // MARK: - 9 Full-Canvas Art-Directed Composition Archetypes

    private enum PhraseArchetype: Int, CaseIterable {
        case centerpieceSatellite = 0
        case diagonalTension = 1
        case flushLeftManifesto = 2
        case flushRightMirror = 3
        case cascadeRain = 4
        case horizonDualTrack = 5
        case verticalAxisCross = 6
        case depthForegroundEcho = 7
        case risingCalligraphyArc = 8
    }

    private static func archetype(forLineID lineID: Int, trackKey: String) -> PhraseArchetype {
        let baseHash = deterministicInt(from: "\(trackKey)#\(lineID / 5)")
        let all = PhraseArchetype.allCases
        let index = (abs(baseHash) + lineID * 5) % all.count
        return all[index]
    }

    private func makeWordToken(
        id: String,
        line: LyricLine,
        word: LyricWord,
        wordOrdinal: Int,
        totalWords: Int,
        isHero: Bool,
        archetype: PhraseArchetype,
        slotIndex: Int,
        motionTime: TimeInterval
    ) -> KineticGlyphToken {
        let seed = Self.deterministicDouble(from: id)
        let seed2 = Self.deterministicDouble(from: id + ":b")
        let progress = totalWords > 1 ? Double(wordOrdinal) / Double(totalWords - 1) : 0.5
        let zone = Self.posterZone(forLineID: line.id, seed: Self.deterministicDouble(from: "\(trackKey)-\(line.id)"))

        let tier: KineticHierarchyTier = {
            if isHero { return .primary }
            let trimmed = word.text.trimmingCharacters(in: .punctuationCharacters).lowercased()
            if trimmed.count <= 3 || Self.connectorWords.contains(trimmed) || wordOrdinal % 4 == 2 {
                return .accent
            }
            return .secondary
        }()

        let depth: KineticDepthLayer = {
            if tier == .primary { return .foregroundHero }
            if tier == .accent && wordOrdinal % 5 == 4 { return .backgroundEcho }
            return .midgroundEditorial
        }()

        let voice = pickVoice(tier: tier, depth: depth, wordText: word.text, seed: seed, ordinal: wordOrdinal + line.id)
        let motion = pickMotion(archetype: archetype, tier: tier, voice: voice, depth: depth, wordText: word.text, seed: seed2)
        let colorTreatment = pickColor(tier: tier, depth: depth, seed: seed)
        let highlight = pickHighlight(tier: tier, voice: voice, seed: seed2)

        let textCase: KineticTextCase = {
            switch voice {
            case .ultrawideWhisper, .brutalistCompressed, .smallCapsSpecimen, .geometricExtraBold:
                return .uppercase
            case .dramaticItalicSerif, .editorialMonospace, .delicateHairline:
                return .lowercase
            case .flourishCalligraphy, .copperplateScript, .painterlyBrush, .handwrittenNote:
                return word.text.count <= 9 ? .original : .lowercase
            case .monumentalSerif, .fashionEditorialSerif, .condensedOblique, .humanistSculpted, .architectSans:
                return seed > 0.72 && word.text.count <= 7 ? .lowercase : .original
            }
        }()

        let formatted = applyTextCase(word.text, treatment: textCase)
        let scale = computeFontScale(voice: voice, tier: tier, depth: depth, charCount: formatted.count, seed: seed)

        let rawCoords = computeWordCoordinates(
            archetype: archetype,
            tier: tier,
            zone: zone,
            progress: progress,
            wordOrdinal: wordOrdinal,
            totalWords: totalWords,
            seed: seed,
            seed2: seed2
        )
        let (anchorX, anchorY) = avoidActivePhraseCollision(near: rawCoords, tier: tier, charCount: formatted.count, lineID: line.id)

        let (dx, dy, entX, entY, sDeg, eDeg) = computeTrajectory(
            motion: motion,
            tier: tier,
            anchorX: anchorX,
            seed: seed,
            seed2: seed2
        )

        let lifetime: TimeInterval = (tier == .primary) ? 6.0 : (depth == .backgroundEcho ? 5.2 : 4.6)
        let tracking = computeTracking(for: voice)
        let prefersMask = (motion == .slitClipReveal || voice == .flourishCalligraphy || voice == .copperplateScript || voice == .painterlyBrush)

        _ = slotIndex
        return KineticGlyphToken(
            id: id,
            lineID: line.id,
            wordIndex: word.id,
            text: word.text,
            formattedText: formatted,
            revealSongTime: word.startTime,
            revealMotionTime: motionTime,
            lifetime: lifetime,
            nx: anchorX,
            ny: anchorY,
            driftX: dx,
            driftY: dy,
            startAngleDegrees: sDeg,
            endAngleDegrees: eDeg,
            entranceOffsetX: entX,
            entranceOffsetY: entY,
            visualStaggerDelay: 0,
            voice: voice,
            hierarchyTier: tier,
            highlightStyle: highlight,
            motionStyle: motion,
            depthLayer: depth,
            colorTreatment: colorTreatment,
            baseFontScale: scale,
            tracking: tracking,
            isHeroWord: isHero,
            prefersMaskClip: prefersMask,
            seedPhase: seed * .pi * 2.0
        )
    }

    private func makeLineClusters(
        line: LyricLine,
        linePrefix: String,
        motionTime: TimeInterval
    ) -> [KineticGlyphToken] {
        let words = line.text
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !words.isEmpty else { return [] }

        let archetype = Self.archetype(forLineID: line.id, trackKey: trackKey)
        let zone = Self.posterZone(forLineID: line.id, seed: Self.deterministicDouble(from: "\(trackKey)-\(line.id)"))

        let heroIdx = Self.selectHeroIndex(inWords: words)
        var slices: [(text: String, tier: KineticHierarchyTier)] = []
        if words.count <= 2 {
            slices = [(line.text, .primary)]
        } else {
            if heroIdx > 0 {
                let leadText = words[0..<heroIdx].joined(separator: " ")
                slices.append((leadText, leadText.count <= 10 ? .accent : .secondary))
            }
            slices.append((words[heroIdx], .primary))
            if heroIdx + 1 < words.count {
                let tailText = words[(heroIdx + 1)..<words.count].joined(separator: " ")
                slices.append((tailText, tailText.count <= 10 ? .accent : .secondary))
            }
        }

        return slices.enumerated().map { idx, cluster in
            let tokenID = "\(linePrefix)\(idx)"
            let seed = Self.deterministicDouble(from: tokenID)
            let seed2 = Self.deterministicDouble(from: tokenID + ":c")

            let tier = cluster.tier
            let isHero = (tier == .primary)
            let depth: KineticDepthLayer = isHero ? .foregroundHero : .midgroundEditorial

            let yBand: Double
            let xBand: Double
            if isHero {
                xBand = 0.50 + (seed - 0.5) * 0.22
                yBand = 0.48 + (seed2 - 0.5) * 0.14
            } else if idx == 0 {
                xBand = 0.28 + seed * 0.22
                yBand = 0.25 + seed2 * 0.08
            } else {
                xBand = 0.52 + seed * 0.24
                yBand = 0.72 + seed2 * 0.08
            }

            let nx = min(0.84, max(0.16, zone.x * 0.25 + xBand * 0.75))
            let ny = min(0.82, max(0.15, yBand))

            let voice = pickVoice(tier: tier, depth: depth, wordText: cluster.text, seed: seed, ordinal: idx + line.id)
            let motion = pickMotion(archetype: archetype, tier: tier, voice: voice, depth: depth, wordText: cluster.text, seed: seed2)
            let color = pickColor(tier: tier, depth: depth, seed: seed)
            let highlight = pickHighlight(tier: tier, voice: voice, seed: seed2)

            let formatted: String
            switch voice {
            case .ultrawideWhisper, .brutalistCompressed, .smallCapsSpecimen, .geometricExtraBold:
                formatted = cluster.text.uppercased()
            case .dramaticItalicSerif, .editorialMonospace, .delicateHairline:
                formatted = cluster.text.lowercased()
            default:
                formatted = cluster.text
            }

            let scale = computeFontScale(voice: voice, tier: tier, depth: depth, charCount: formatted.count, seed: seed)
            let (dx, dy, entX, entY, sDeg, eDeg) = computeTrajectory(
                motion: motion,
                tier: tier,
                anchorX: nx,
                seed: seed,
                seed2: seed2
            )

            return KineticGlyphToken(
                id: tokenID,
                lineID: line.id,
                wordIndex: nil,
                text: cluster.text,
                formattedText: formatted,
                revealSongTime: line.startTime,
                revealMotionTime: motionTime,
                lifetime: isHero ? 5.9 : 4.9,
                nx: nx,
                ny: ny,
                driftX: dx,
                driftY: dy,
                startAngleDegrees: sDeg,
                endAngleDegrees: eDeg,
                entranceOffsetX: entX,
                entranceOffsetY: entY,
                visualStaggerDelay: 0,
                voice: voice,
                hierarchyTier: tier,
                highlightStyle: highlight,
                motionStyle: motion,
                depthLayer: depth,
                colorTreatment: color,
                baseFontScale: scale,
                tracking: computeTracking(for: voice),
                isHeroWord: isHero,
                prefersMaskClip: (motion == .slitClipReveal || voice == .flourishCalligraphy || voice == .copperplateScript),
                seedPhase: seed * .pi * 2.0
            )
        }
    }

    // MARK: - Full-Canvas Negative-Space Distribution & Scale Hierarchy

    private func computeWordCoordinates(
        archetype: PhraseArchetype,
        tier: KineticHierarchyTier,
        zone: (x: Double, y: Double),
        progress: Double,
        wordOrdinal: Int,
        totalWords: Int,
        seed: Double,
        seed2: Double
    ) -> (Double, Double) {
        let wideSpread = min(0.70, max(0.38, Double(max(2, totalWords)) * 0.115))
        let jitterX = (seed - 0.5) * 0.08
        let jitterY = (seed2 - 0.5) * 0.09

        let rawX: Double
        let rawY: Double

        switch archetype {
        case .centerpieceSatellite:
            if tier == .primary {
                rawX = 0.50 + (seed - 0.5) * 0.14
                rawY = 0.49 + (seed2 - 0.5) * 0.10
            } else {
                // Orbit supporting/accent words cleanly into top & bottom peripheral negative space
                let upper = (wordOrdinal % 2 == 0)
                rawX = 0.20 + progress * 0.62 + jitterX
                rawY = upper ? (0.19 + seed2 * 0.13) : (0.71 + seed2 * 0.12)
            }

        case .diagonalTension:
            let flip = (Int(zone.x * 10) % 2 == 0) ? 1.0 : -1.0
            rawX = 0.18 + progress * 0.66
            rawY = 0.50 + (progress - 0.5) * 0.54 * flip + (tier == .accent ? (seed2 - 0.5) * 0.14 : 0)

        case .flushLeftManifesto:
            if tier == .accent && wordOrdinal % 2 == 1 {
                rawX = 0.72 + seed * 0.12
                rawY = 0.24 + progress * 0.54
            } else {
                rawX = (tier == .primary ? 0.34 : 0.26) + seed * 0.14
                rawY = 0.18 + progress * 0.62
            }

        case .flushRightMirror:
            if tier == .accent && wordOrdinal % 2 == 0 {
                rawX = 0.22 + seed * 0.12
                rawY = 0.22 + progress * 0.56
            } else {
                rawX = (tier == .primary ? 0.64 : 0.72) - seed * 0.10
                rawY = 0.20 + progress * 0.60
            }

        case .cascadeRain:
            rawX = 0.17 + ((progress + seed * 0.18).truncatingRemainder(dividingBy: 0.72))
            rawY = tier == .primary ? 0.36 + seed2 * 0.14 : 0.16 + seed2 * 0.16

        case .horizonDualTrack:
            rawX = 0.19 + progress * wideSpread * 0.92 + jitterX * 0.6
            if tier == .primary {
                rawY = 0.48 + (seed2 - 0.5) * 0.08
            } else {
                rawY = (wordOrdinal % 2 == 0) ? (0.20 + seed * 0.09) : (0.74 + seed * 0.08)
            }

        case .verticalAxisCross:
            if tier == .primary {
                rawX = 0.50 + (seed - 0.5) * 0.18
                rawY = 0.48 + (seed2 - 0.5) * 0.16
            } else {
                rawX = (wordOrdinal % 2 == 0) ? 0.16 + seed * 0.08 : 0.80 - seed * 0.08
                rawY = 0.22 + progress * 0.56
            }

        case .depthForegroundEcho:
            rawX = tier == .primary ? (0.48 + (seed - 0.5) * 0.18) : (0.20 + progress * 0.62)
            rawY = tier == .primary ? 0.47 : ((wordOrdinal % 2 == 0) ? 0.23 + seed * 0.10 : 0.72 + seed2 * 0.10)

        case .risingCalligraphyArc:
            rawX = 0.18 + progress * 0.66
            rawY = 0.72 - sin(progress * .pi) * 0.44 + jitterY * 0.5
        }

        // Guard edges cleanly without clustering everything in one tiny box
        let marginX = (tier == .primary) ? 0.22 : 0.14
        let marginY = (tier == .primary) ? 0.20 : 0.14
        return (
            min(1.0 - marginX, max(marginX, rawX)),
            min(1.0 - marginY, max(marginY, rawY))
        )
    }

    private func avoidActivePhraseCollision(
        near point: (Double, Double),
        tier: KineticHierarchyTier,
        charCount: Int,
        lineID: Int
    ) -> (Double, Double) {
        let sameLine = tokens.filter { $0.lineID == lineID && $0.depthLayer != .backgroundEcho }
        guard !sameLine.isEmpty else { return point }

        let sepX = tier == .primary ? min(0.32, 0.14 + Double(charCount) * 0.016) : 0.14
        let sepY = tier == .primary ? 0.14 : 0.095
        let marginX = (tier == .primary) ? 0.22 : 0.14
        let marginY = (tier == .primary) ? 0.20 : 0.14

        var candX = point.0
        var candY = point.1
        for attempt in 0..<10 {
            let overlaps = sameLine.contains { existing in
                let reqX = max(sepX, existing.hierarchyTier == .primary ? 0.22 : 0.13)
                let reqY = max(sepY, existing.hierarchyTier == .primary ? 0.13 : 0.085)
                return abs(existing.nx - candX) < reqX && abs(existing.ny - candY) < reqY
            }
            if !overlaps {
                return (candX, candY)
            }
            let dirY = (attempt % 2 == 0) ? 1.0 : -1.0
            let dirX = ((attempt / 2) % 2 == 0) ? 1.0 : -1.0
            candY = min(1.0 - marginY, max(marginY, point.1 + dirY * Double((attempt / 2) + 1) * 0.09))
            candX = min(1.0 - marginX, max(marginX, point.0 + dirX * Double((attempt % 3) + 1) * 0.075))
        }
        return (candX, candY)
    }

    // MARK: - Editorial Voice, Motion & Highlight Matching

    private func pickVoice(
        tier: KineticHierarchyTier,
        depth: KineticDepthLayer,
        wordText: String,
        seed: Double,
        ordinal: Int
    ) -> KineticTypographyVoice {
        let cleanCount = wordText.trimmingCharacters(in: .punctuationCharacters).count

        if depth == .backgroundEcho {
            return seed > 0.5 ? .ultrawideWhisper : .monumentalSerif
        }

        switch tier {
        case .primary:
            // Combine commanding display serifs, bold geometry, brutalist compressed & bold brush/calligraphy
            let primaryPool: [KineticTypographyVoice] = [
                .monumentalSerif,
                .fashionEditorialSerif,
                .brutalistCompressed,
                .geometricExtraBold,
                .painterlyBrush,
                .flourishCalligraphy,
                .humanistSculpted
            ]
            // Favor sweeping calligraphy selectively on poetic 4-10 char words
            if cleanCount >= 4 && cleanCount <= 9 && (ordinal % 4 == 1) {
                return seed > 0.45 ? .flourishCalligraphy : .painterlyBrush
            }
            return primaryPool[(ordinal + Int(seed * 17)) % primaryPool.count]

        case .secondary:
            let secondaryPool: [KineticTypographyVoice] = [
                .dramaticItalicSerif,
                .condensedOblique,
                .architectSans,
                .fashionEditorialSerif,
                .humanistSculpted,
                .copperplateScript
            ]
            return secondaryPool[(ordinal + Int(seed * 13)) % secondaryPool.count]

        case .accent:
            let accentPool: [KineticTypographyVoice] = [
                .copperplateScript,
                .handwrittenNote,
                .ultrawideWhisper,
                .delicateHairline,
                .smallCapsSpecimen,
                .editorialMonospace,
                .dramaticItalicSerif
            ]
            return accentPool[(ordinal + Int(seed * 19)) % accentPool.count]
        }
    }

    private func pickMotion(
        archetype: PhraseArchetype,
        tier: KineticHierarchyTier,
        voice: KineticTypographyVoice,
        depth: KineticDepthLayer,
        wordText: String,
        seed: Double
    ) -> KineticMotionStyle {
        if tier == .accent && depth == .midgroundEditorial && wordText.count <= 6 && seed > 0.84 {
            return .verticalSidebar
        }

        // Pair motion physically with typography style
        switch voice {
        case .flourishCalligraphy, .copperplateScript, .painterlyBrush:
            return seed > 0.35 ? .slitClipReveal : .diagonalSweep
        case .dramaticItalicSerif, .condensedOblique:
            return seed > 0.40 ? .diagonalSweep : .horizonDrift
        case .monumentalSerif, .fashionEditorialSerif, .brutalistCompressed, .geometricExtraBold:
            return seed > 0.45 ? .pinpointBloom : .elasticCompress
        case .handwrittenNote, .delicateHairline, .ultrawideWhisper:
            return seed > 0.50 ? .risingDissolve : .gravityFall
        default:
            break
        }

        switch archetype {
        case .cascadeRain: return .gravityFall
        case .diagonalTension, .risingCalligraphyArc: return .diagonalSweep
        case .flushLeftManifesto, .flushRightMirror: return seed > 0.5 ? .horizonDrift : .slitClipReveal
        case .horizonDualTrack: return seed > 0.5 ? .elasticCompress : .risingDissolve
        case .centerpieceSatellite, .verticalAxisCross, .depthForegroundEcho:
            return tier == .primary ? .pinpointBloom : .risingDissolve
        }
    }

    private func pickColor(tier: KineticHierarchyTier, depth: KineticDepthLayer, seed: Double) -> KineticColorTreatment {
        if depth == .backgroundEcho {
            return .mutedMist
        }
        switch tier {
        case .primary:
            return seed > 0.36 ? .artworkGradient : .ivoryCrisp
        case .secondary:
            if seed > 0.65 { return .artworkAccent }
            if seed > 0.34 { return .warmCream }
            return .ivoryCrisp
        case .accent:
            return seed > 0.50 ? .warmCream : .artworkAccent
        }
    }

    private func pickHighlight(
        tier: KineticHierarchyTier,
        voice: KineticTypographyVoice,
        seed: Double
    ) -> KineticHighlightStyle {
        if tier == .primary {
            if voice == .flourishCalligraphy || voice == .painterlyBrush || seed > 0.62 {
                return .editorialUnderline
            }
            return seed > 0.30 ? .luminousHalo : .none
        }
        if tier == .accent && voice == .smallCapsSpecimen && seed > 0.72 {
            return .hairlineFrameAccent
        }
        return .none
    }

    /// Deliberate three-tier typography scaling: monumental primary anchors, balanced secondary voices, delicate accents.
    private func computeFontScale(
        voice: KineticTypographyVoice,
        tier: KineticHierarchyTier,
        depth: KineticDepthLayer,
        charCount: Int,
        seed: Double
    ) -> Double {
        let safeChars = max(1, charCount)
        let lenAttenuation: Double
        if safeChars > 16 {
            lenAttenuation = 0.54
        } else if safeChars > 11 {
            lenAttenuation = 0.68
        } else if safeChars > 8 {
            lenAttenuation = 0.82
        } else {
            lenAttenuation = 1.0
        }

        if depth == .backgroundEcho {
            return (1.65 + seed * 0.55) * lenAttenuation
        }

        switch tier {
        case .primary:
            let baseRange: Double
            switch voice {
            case .monumentalSerif, .fashionEditorialSerif, .brutalistCompressed:
                baseRange = 2.65 + seed * 0.85
            case .flourishCalligraphy, .painterlyBrush:
                baseRange = 2.35 + seed * 0.70
            default:
                baseRange = 2.15 + seed * 0.55
            }
            return baseRange * lenAttenuation

        case .secondary:
            switch voice {
            case .dramaticItalicSerif, .copperplateScript:
                return (1.32 + seed * 0.34) * lenAttenuation
            case .condensedOblique, .geometricExtraBold:
                return (1.42 + seed * 0.30) * lenAttenuation
            default:
                return (1.22 + seed * 0.28) * lenAttenuation
            }

        case .accent:
            switch voice {
            case .ultrawideWhisper, .editorialMonospace, .smallCapsSpecimen, .delicateHairline:
                return 0.64 + seed * 0.16
            case .handwrittenNote, .copperplateScript:
                return (0.94 + seed * 0.22) * lenAttenuation
            default:
                return (0.76 + seed * 0.18) * lenAttenuation
            }
        }
    }

    private func computeTracking(for voice: KineticTypographyVoice) -> Double {
        switch voice {
        case .ultrawideWhisper: return 5.4
        case .smallCapsSpecimen: return 3.6
        case .editorialMonospace: return 1.8
        case .delicateHairline: return 2.4
        case .brutalistCompressed: return -1.4
        case .monumentalSerif, .fashionEditorialSerif: return -1.0
        case .flourishCalligraphy, .copperplateScript, .painterlyBrush: return 0.1
        default: return 0.25
        }
    }

    private func computeTrajectory(
        motion: KineticMotionStyle,
        tier: KineticHierarchyTier,
        anchorX: Double,
        seed: Double,
        seed2: Double
    ) -> (dx: Double, dy: Double, entX: Double, entY: Double, sDeg: Double, eDeg: Double) {
        let sign: Double = anchorX < 0.5 ? 1.0 : -1.0
        let isPrimary = (tier == .primary)
        switch motion {
        case .gravityFall:
            return (
                dx: (seed - 0.5) * 0.08,
                dy: isPrimary ? 0.28 : 0.58,
                entX: 0,
                entY: -0.28,
                sDeg: (seed2 - 0.5) * 9.0,
                eDeg: (seed2 - 0.5) * 15.0
            )
        case .horizonDrift:
            return (
                dx: sign * (0.14 + seed * 0.14),
                dy: (seed2 - 0.5) * 0.05,
                entX: -sign * 0.22,
                entY: 0,
                sDeg: -sign * 3.5,
                eDeg: sign * 2.5
            )
        case .risingDissolve:
            return (
                dx: (seed - 0.5) * 0.07,
                dy: -(0.20 + seed2 * 0.18),
                entX: 0,
                entY: 0.14,
                sDeg: (seed - 0.5) * 5.0,
                eDeg: (seed2 - 0.5) * 7.0
            )
        case .pinpointBloom:
            return (
                dx: (seed - 0.5) * 0.03,
                dy: -0.03,
                entX: 0,
                entY: 0.02,
                sDeg: (seed2 - 0.5) * 3.5,
                eDeg: 0
            )
        case .elasticCompress:
            return (
                dx: sign * 0.08,
                dy: (seed2 - 0.5) * 0.05,
                entX: -sign * 0.26,
                entY: -0.04,
                sDeg: sign * 6.0,
                eDeg: -sign * 1.5
            )
        case .slitClipReveal:
            return (
                dx: (seed - 0.5) * 0.05,
                dy: (seed2 - 0.5) * 0.05,
                entX: -sign * 0.06,
                entY: 0.04,
                sDeg: (seed2 - 0.5) * 4.0,
                eDeg: (seed - 0.5) * 2.5
            )
        case .diagonalSweep:
            let slopeSign = seed > 0.5 ? 1.0 : -1.0
            return (
                dx: sign * 0.16,
                dy: slopeSign * 0.18,
                entX: -sign * 0.18,
                entY: -slopeSign * 0.14,
                sDeg: slopeSign * -8.5,
                eDeg: slopeSign * -3.5
            )
        case .verticalSidebar:
            return (
                dx: 0,
                dy: -0.14,
                entX: 0,
                entY: 0.16,
                sDeg: -90,
                eDeg: -90
            )
        }
    }

    private func applyTextCase(_ text: String, treatment: KineticTextCase) -> String {
        switch treatment {
        case .original: return text
        case .uppercase: return text.uppercased()
        case .lowercase: return text.lowercased()
        }
    }

    private static let connectorWords: Set<String> = [
        "the", "and", "but", "for", "with", "into", "from", "of", "in", "on", "to", "a", "an",
        "my", "your", "our", "is", "are", "was", "were", "i", "we", "you", "it", "at", "by", "as", "or"
    ]

    private static func posterZone(forLineID lineID: Int, seed: Double) -> (x: Double, y: Double) {
        let angle = Double(lineID) * 2.15 + seed * 3.1
        let rx = 0.24 * cos(angle)
        let ry = 0.22 * sin(angle * 0.85)
        return (
            x: min(0.76, max(0.24, 0.50 + rx)),
            y: min(0.74, max(0.24, 0.48 + ry))
        )
    }

    private static func selectHeroWordID(in words: [LyricWord]) -> Int? {
        guard !words.isEmpty else { return nil }
        let idx = selectHeroIndex(inWords: words.map(\.text))
        return words[idx].id
    }

    private static func selectHeroIndex(inWords rawWords: [String]) -> Int {
        guard rawWords.count > 1 else { return 0 }
        var bestIdx = rawWords.count - 1
        var bestScore = -1
        for (idx, word) in rawWords.enumerated() {
            let trimmed = word.trimmingCharacters(in: .punctuationCharacters)
            var score = trimmed.count * 2
            if !connectorWords.contains(trimmed.lowercased()) { score += 9 }
            if idx == rawWords.count - 1 { score += 3 }
            if score > bestScore {
                bestScore = score
                bestIdx = idx
            }
        }
        return bestIdx
    }

    private static func deterministicInt(from string: String) -> Int {
        var hash: UInt64 = 14695981039346656037
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return Int(truncatingIfNeeded: hash)
    }

    private static func deterministicDouble(from string: String) -> Double {
        var hash: UInt64 = 14695981039346656037
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return Double(hash % 10_000) / 10_000.0
    }
}
