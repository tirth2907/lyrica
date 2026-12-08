import CoreGraphics
import Foundation

/// A glowing lyric word (or balanced phrase when line-synced) acting as a star inside an evolving constellation.
/// Once revealed at its coordinate `(nx, ny)`, it remains anchored at that exact spatial slot
/// while subsequent lyrics extend the constellation around it.
public struct ConstellationStar: Identifiable, Equatable, Sendable {
    public let id: String
    public let formationID: String
    public let slotIndex: Int
    public let lineID: Int
    public let wordIndex: Int?
    public let starName: String
    public let text: String
    public let revealSongTime: TimeInterval
    public let revealMotionTime: TimeInterval
    /// Locked spatial coordinate inside the normalized sky (0...1).
    public let nx: Double
    public let ny: Double
    /// Subtle prominence weight (`0.88...1.26`) so key words shine gently while keeping cohesion.
    public let visualProminence: Double
    /// Astronomical host brightness derived from catalog magnitude.
    public let starMagnitude: Double
    public let twinklePhase: Double
    public let isCurrentCue: Bool
}

/// Delicate astronomical filament connecting two already-revealed word-stars in chronological/structural order.
public struct ConstellationEdge: Identifiable, Equatable, Sendable {
    public let id: String
    public let fromStarID: String
    public let toStarID: String
    public let fromPoint: CGPoint
    public let toPoint: CGPoint
    public let createdMotionTime: TimeInterval
    public let isCanonicalSkeletonLink: Bool
}

/// Completed or fading constellation formation preserved smoothly during transitions.
public struct ConstellationChapter: Equatable, Sendable {
    public let formationOrdinal: Int
    public let formationID: String
    public let patternID: String
    public let constellationName: String
    public let iauCode: String
    public let latinSubtitle: String
    public let primaryStarName: String
    public let startMotionTime: TimeInterval
    public let stars: [ConstellationStar]
    public let edges: [ConstellationEdge]
}

/// Pre-planned astronomical slot geometry derived from J2000 catalog constellations
/// (used purely internally so revealed words never jump or shift as later words emerge).
private struct FormationBlueprint {
    let formationOrdinal: Int
    let formationID: String
    let pattern: AstronomicalConstellationCatalog.ConstellationPattern
    /// Relaxed, aspect-preserving normalized sky positions ordered for organic progressive drawing.
    let orderedSlots: [(starIndex: Int, starName: String, magnitude: Double, point: CGPoint)]
    /// Canonical edges mapped into `orderedSlots` index space (`0..<orderedSlots.count`).
    let slotEdges: [(Int, Int, Bool)]
    /// Song unit slices `[...]` deterministically assigned to `0..<orderedSlots.count`.
    let assignedCues: [FormationCue]

    struct FormationCue: Equatable {
        let slotIndex: Int
        let lineID: Int
        let wordIndex: Int?
        let text: String
        let revealSongTime: TimeInterval
        let prominence: Double
    }
}

/// Authoritative "Celestial Canvas" state machine where the lyrics themselves progressively form
/// recognizable constellations in the night sky.
///
/// Key invariants:
/// - **Zero pre-drawn skeleton stars**: Every constellation star is a revealed lyric word/phrase.
/// - **Coordinate stability**: Once a word appears at `(nx, ny)`, it never jumps when subsequent words emerge.
/// - **Strict synchronization**: Words appear strictly at `revealSongTime <= position` with zero upcoming text leaked.
/// - **Pause/Seek/Track isolation**: Driven purely by `LyricsPlaybackCoordinator` (or preview clock).
@MainActor
public final class ConstellationEngine: ObservableObject {
    @Published public private(set) var stars: [ConstellationStar] = []
    @Published public private(set) var edges: [ConstellationEdge] = []
    @Published public private(set) var currentChapter: ConstellationChapter?
    @Published public private(set) var outgoingChapter: ConstellationChapter?
    @Published public private(set) var outgoingFadeStartedMotionTime: TimeInterval = 0

    @Published public private(set) var activeStarID: String?
    @Published public private(set) var activeLineID: Int?
    @Published public private(set) var activeLine: LyricLine?
    @Published public private(set) var activeWordIndex: Int?
    @Published public private(set) var isInstrumental: Bool = false
    @Published public private(set) var trackKey: String = ""

    public static let defaultSkyBounds = CGRect(x: 0.12, y: 0.12, width: 0.76, height: 0.76)
    public static let maxTotalActiveStars = 28

    private var cachedDocumentKey: String = ""
    private var cachedWordMode: Bool = true
    private var blueprints: [FormationBlueprint] = []
    private var activeFormationOrdinal: Int = -1
    private var lastProcessedPosition: TimeInterval = 0

    public init() {}

    public func reset(for trackKey: String = "") {
        self.trackKey = trackKey
        stars = []
        edges = []
        currentChapter = nil
        outgoingChapter = nil
        outgoingFadeStartedMotionTime = 0
        activeStarID = nil
        activeLineID = nil
        activeLine = nil
        activeWordIndex = nil
        isInstrumental = false
        cachedDocumentKey = ""
        blueprints = []
        activeFormationOrdinal = -1
        lastProcessedPosition = 0
    }

    public func sync(
        trackKey: String,
        document: LyricsDocument?,
        syncState: LyricsSyncState,
        position: TimeInterval,
        wordLevelEnabled: Bool,
        atUptime nowUptime: TimeInterval = ProcessInfo.processInfo.systemUptime,
        motionTime: TimeInterval? = nil
    ) {
        let effectiveMotion = motionTime ?? nowUptime

        if trackKey != self.trackKey {
            reset(for: trackKey)
        }

        if wordLevelEnabled != cachedWordMode {
            cachedWordMode = wordLevelEnabled
            cachedDocumentKey = ""
            blueprints = []
            stars = []
            edges = []
            currentChapter = nil
            outgoingChapter = nil
            activeFormationOrdinal = -1
        }

        guard let document,
              document.trackIdentityKey == trackKey,
              !document.lines.isEmpty else {
            if !stars.isEmpty || currentChapter != nil {
                reset(for: trackKey)
            }
            lastProcessedPosition = position
            return
        }

        // Pre-plan spatial constellation blueprints once per `(trackKey, wordLevelEnabled)` internally.
        // Zero unreached cues are ever emitted or rendered ahead of their timestamp.
        let planKey = "\(trackKey)#\(document.lines.count)#\(document.syncKind.rawValue)#\(wordLevelEnabled)"
        if cachedDocumentKey != planKey {
            cachedDocumentKey = planKey
            blueprints = Self.buildTrackBlueprints(
                trackKey: trackKey,
                document: document,
                wordLevelEnabled: wordLevelEnabled,
                skyBounds: Self.defaultSkyBounds
            )
            activeFormationOrdinal = -1
        }

        let lines = document.lines

        // Intro before first timed lyric: deep sky rests serenely with 0 lyric-stars
        guard let activeIdx = syncState.activeLineIndex, lines.indices.contains(activeIdx) else {
            if !stars.isEmpty || currentChapter != nil || activeLine != nil {
                stars = []
                edges = []
                currentChapter = nil
                outgoingChapter = nil
                activeStarID = nil
                activeLineID = nil
                activeLine = nil
                activeWordIndex = nil
                isInstrumental = false
                activeFormationOrdinal = -1
            }
            lastProcessedPosition = position
            return
        }

        let currentLine = lines[activeIdx]
        let isBackwardJump = position < lastProcessedPosition - 0.8

        // Instrumental breaks hold the already-formed constellation serenely without adding words
        if currentLine.isInstrumental {
            isInstrumental = true
            activeLine = nil
            activeLineID = currentLine.id
            activeWordIndex = nil
            activeStarID = nil
            stars = stars.map { Self.updatingCurrentFlag($0, isCurrent: false) }
            lastProcessedPosition = position
            return
        }

        isInstrumental = false
        activeLine = currentLine
        activeLineID = currentLine.id

        // Locate which pre-planned constellation formation holds the current cue at `position`
        guard let targetBlueprintIndex = Self.targetFormationIndex(in: blueprints, at: position, fallbackLineID: currentLine.id) else {
            lastProcessedPosition = position
            return
        }

        let blueprint = blueprints[targetBlueprintIndex]

        // Transition between formations ONLY when completing one formation and moving cleanly to another
        let skippedFormation = abs(targetBlueprintIndex - activeFormationOrdinal) > 1
        let formationChanged = (targetBlueprintIndex != activeFormationOrdinal)

        if !outgoingChapterIsStillVisible(at: effectiveMotion) {
            outgoingChapter = nil
        }

        if formationChanged {
            if !isBackwardJump && !skippedFormation && !stars.isEmpty, let prevChapter = currentChapter {
                outgoingChapter = ConstellationChapter(
                    formationOrdinal: prevChapter.formationOrdinal,
                    formationID: prevChapter.formationID,
                    patternID: prevChapter.patternID,
                    constellationName: prevChapter.constellationName,
                    iauCode: prevChapter.iauCode,
                    latinSubtitle: prevChapter.latinSubtitle,
                    primaryStarName: prevChapter.primaryStarName,
                    startMotionTime: prevChapter.startMotionTime,
                    stars: stars.map { Self.updatingCurrentFlag($0, isCurrent: false) },
                    edges: edges
                )
                outgoingFadeStartedMotionTime = effectiveMotion
            } else {
                outgoingChapter = nil
            }

            stars = []
            edges = []
            activeFormationOrdinal = targetBlueprintIndex
        }

        // Strict timestamp filter: ONLY cues with `revealSongTime <= position + 0.005` are revealed!
        let dueCues = blueprint.assignedCues.filter { $0.revealSongTime <= position + 0.005 }

        // Handle backward seek inside active formation cleanly by pruning future word-stars & edges
        if isBackwardJump || stars.contains(where: { $0.revealSongTime > position + 0.005 }) {
            stars.removeAll { $0.revealSongTime > position + 0.005 }
            let validIDs = Set(stars.map(\.id))
            edges.removeAll { !validIDs.contains($0.fromStarID) || !validIDs.contains($0.toStarID) }
        }

        // Determine active spotlight word ID cleanly
        let latestCueID = dueCues.last.map { Self.starID(formationID: blueprint.formationID, cue: $0) }
        activeWordIndex = (wordLevelEnabled && currentLine.hasWordTimings) ? syncState.activeWordIndex : nil

        // Update current flag on existing stars WITHOUT altering their `(nx, ny)` coordinates or edge order
        var nextStars: [ConstellationStar] = stars.map { existing in
            Self.updatingCurrentFlag(existing, isCurrent: existing.id == latestCueID)
        }

        var didAddNewStar = false
        for cue in dueCues {
            let sid = Self.starID(formationID: blueprint.formationID, cue: cue)
            if nextStars.contains(where: { $0.id == sid }) {
                continue
            }

            let slot = blueprint.orderedSlots[cue.slotIndex]
            let star = ConstellationStar(
                id: sid,
                formationID: blueprint.formationID,
                slotIndex: cue.slotIndex,
                lineID: cue.lineID,
                wordIndex: cue.wordIndex,
                starName: slot.starName,
                text: cue.text,
                revealSongTime: cue.revealSongTime,
                revealMotionTime: effectiveMotion,
                nx: slot.point.x,
                ny: slot.point.y,
                visualProminence: cue.prominence,
                starMagnitude: slot.magnitude,
                twinklePhase: Self.deterministicPhase(from: sid),
                isCurrentCue: sid == latestCueID
            )
            nextStars.append(star)
            didAddNewStar = true
        }

        if didAddNewStar || nextStars != stars {
            stars = nextStars
            edges = Self.reconcileEdges(
                blueprint: blueprint,
                revealedStars: nextStars,
                existingEdges: edges,
                motionTime: effectiveMotion
            )
        }

        activeStarID = latestCueID
        currentChapter = ConstellationChapter(
            formationOrdinal: blueprint.formationOrdinal,
            formationID: blueprint.formationID,
            patternID: blueprint.pattern.id,
            constellationName: blueprint.pattern.name,
            iauCode: blueprint.pattern.iauCode,
            latinSubtitle: blueprint.pattern.latinSubtitle,
            primaryStarName: blueprint.pattern.primaryStarName,
            startMotionTime: currentChapter?.formationID == blueprint.formationID
                ? (currentChapter?.startMotionTime ?? effectiveMotion)
                : effectiveMotion,
            stars: stars,
            edges: edges
        )

        lastProcessedPosition = position
    }

    private func outgoingChapterIsStillVisible(at motionTime: TimeInterval) -> Bool {
        guard outgoingChapter != nil else { return false }
        return (motionTime - outgoingFadeStartedMotionTime) < 0.95
    }

    // MARK: - Internal Spatial Constellation Formation Planner

    /// Groups track cues deterministically into recognizable astronomical constellation formations.
    /// Guarantees already-revealed words stay locked to identical coordinates while the constellation grows.
    private static func buildTrackBlueprints(
        trackKey: String,
        document: LyricsDocument,
        wordLevelEnabled: Bool,
        skyBounds: CGRect
    ) -> [FormationBlueprint] {
        let vocalLines = document.lines.filter { !$0.isInstrumental }
        guard !vocalLines.isEmpty else { return [] }

        let sequence = deterministicSequence(for: trackKey)

        // Flatten due units chronologically: words when word-level timings exist & enabled;
        // natural balanced phrases all anchored at `line.startTime` when line-level only.
        struct RawUnit {
            let lineID: Int
            let wordIndex: Int?
            let text: String
            let revealSongTime: TimeInterval
            let isHero: Bool
        }

        var units: [RawUnit] = []
        for line in vocalLines {
            if wordLevelEnabled && !line.words.isEmpty {
                let heroWordIdx = selectHeroWordIndex(in: line.words.map(\.text))
                for word in line.words {
                    units.append(RawUnit(
                        lineID: line.id,
                        wordIndex: word.id,
                        text: word.text,
                        revealSongTime: word.startTime,
                        isHero: word.id == heroWordIdx
                    ))
                }
            } else {
                let phrases = splitLineIntoBalancedStarPhrases(text: line.text, maxSegments: 3)
                for (segIdx, seg) in phrases.enumerated() {
                    units.append(RawUnit(
                        lineID: line.id,
                        wordIndex: nil,
                        text: seg,
                        revealSongTime: line.startTime,
                        isHero: phrases.count == 1 || segIdx == phrases.count - 1
                    ))
                }
            }
        }

        guard !units.isEmpty else { return [] }

        var result: [FormationBlueprint] = []
        var cursor = 0
        var formationOrd = 0

        while cursor < units.count {
            let pattern = sequence[formationOrd % sequence.count]
            let layout = buildFormationLayout(
                formationOrdinal: formationOrd,
                pattern: pattern,
                skyBounds: skyBounds
            )
            let slotCount = layout.orderedSlots.count
            let remaining = units.count - cursor

            // Group nicely without leaving a tiny 1-word orphan formation when possible
            let takeCount: Int
            if remaining <= slotCount {
                takeCount = remaining
            } else if remaining - slotCount <= 2 && slotCount >= 6 {
                takeCount = max(4, remaining / 2)
            } else {
                takeCount = slotCount
            }

            let slice = Array(units[cursor..<(cursor + takeCount)])
            var placedBoxes: [CGRect] = []
            var assigned: [FormationBlueprint.FormationCue] = []
            assigned.reserveCapacity(slice.count)

            for (i, unit) in slice.enumerated() {
                let prominence = computeVisualProminence(text: unit.text, isHero: unit.isHero)
                let slot = layout.orderedSlots[i]
                let candidateBox = estimatedWordBox(
                    text: unit.text,
                    prominence: prominence,
                    center: slot.point
                )

                // Record lightly relaxed box tracking so extreme neighboring words adapt cleanly
                let overlapsExisting = placedBoxes.contains { $0.insetBy(dx: -0.008, dy: -0.006).intersects(candidateBox) }
                let finalProminence = overlapsExisting ? min(prominence, 0.90) : prominence
                placedBoxes.append(estimatedWordBox(text: unit.text, prominence: finalProminence, center: slot.point))

                assigned.append(FormationBlueprint.FormationCue(
                    slotIndex: i,
                    lineID: unit.lineID,
                    wordIndex: unit.wordIndex,
                    text: unit.text,
                    revealSongTime: unit.revealSongTime,
                    prominence: finalProminence
                ))
            }

            result.append(FormationBlueprint(
                formationOrdinal: formationOrd,
                formationID: "F\(formationOrd)-\(pattern.id)",
                pattern: pattern,
                orderedSlots: layout.orderedSlots,
                slotEdges: layout.slotEdges,
                assignedCues: assigned
            ))

            cursor += takeCount
            formationOrd += 1
        }

        return result
    }

    /// Computes isotropic sky coordinates grounded in `pattern`'s J2000 stars,
    /// gently ensuring comfortable separation (`>= 0.145`) so lyric words remain crystal clear
    /// while preserving the recognizable constellation silhouette and traversal sequence.
    private static func buildFormationLayout(
        formationOrdinal: Int,
        pattern: AstronomicalConstellationCatalog.ConstellationPattern,
        skyBounds: CGRect
    ) -> (
        orderedSlots: [(starIndex: Int, starName: String, magnitude: Double, point: CGPoint)],
        slotEdges: [(Int, Int, Bool)]
    ) {
        let driftSign: Double = (formationOrdinal % 2 == 0) ? 1.0 : -1.0
        let panX = driftSign * Double(formationOrdinal % 3) * 0.022
        let panY = (formationOrdinal % 3 == 1 ? -0.02 : (formationOrdinal % 2 == 0 ? 0.016 : -0.01))
        let subtleTilt = driftSign * (Double(formationOrdinal % 3) - 1.0) * 0.055
        let cosT = cos(subtleTilt)
        let sinT = sin(subtleTilt)

        let scale = min(skyBounds.width, skyBounds.height) * 0.92
        let centerX = skyBounds.midX + panX
        let centerY = skyBounds.midY + panY

        var points: [CGPoint] = pattern.stars.map { star in
            let dx = star.nx - 0.5
            let dy = star.ny - 0.5
            let rx = dx * cosT - dy * sinT
            let ry = dx * sinT + dy * cosT
            return CGPoint(
                x: min(0.88, max(0.12, centerX + rx * scale)),
                y: min(0.87, max(0.12, centerY + ry * scale))
            )
        }

        // Mild topology-preserving relaxation only where stars sit very close (e.g. Orion's belt / Lyra pair)
        // so words sit legibly on every constellation vertex without deforming the constellation's silhouette.
        for _ in 0..<5 {
            for i in 0..<points.count {
                for j in (i + 1)..<points.count {
                    let dx = points[j].x - points[i].x
                    let dy = points[j].y - points[i].y
                    let dist = hypot(dx, dy)
                    let minSep: CGFloat = 0.155
                    if dist > 0.0001 && dist < minSep {
                        let push = (minSep - dist) * 0.34
                        let ux = dx / dist
                        let uy = dy / dist
                        points[i].x = min(0.88, max(0.12, points[i].x - ux * push))
                        points[i].y = min(0.87, max(0.12, points[i].y - uy * push))
                        points[j].x = min(0.88, max(0.12, points[j].x + ux * push))
                        points[j].y = min(0.87, max(0.12, points[j].y + uy * push))
                    }
                }
            }
        }

        // Order vertices along a connected traversal through the constellation's astronomical edges
        let traversal = connectedTraversalOrder(starCount: pattern.stars.count, edges: pattern.edges)
        var slotByStarIndex: [Int: Int] = [:]
        var orderedSlots: [(starIndex: Int, starName: String, magnitude: Double, point: CGPoint)] = []
        for (slotIdx, starIdx) in traversal.enumerated() {
            slotByStarIndex[starIdx] = slotIdx
            let rawStar = pattern.stars[starIdx]
            orderedSlots.append((
                starIndex: starIdx,
                starName: rawStar.name,
                magnitude: rawStar.brightnessWeight,
                point: points[starIdx]
            ))
        }

        var slotEdges: [(Int, Int, Bool)] = []
        var existingPairs = Set<String>()
        for edge in pattern.edges {
            if let a = slotByStarIndex[edge.fromIndex], let b = slotByStarIndex[edge.toIndex], a != b {
                let key = "\(min(a, b))-\(max(a, b))"
                if existingPairs.insert(key).inserted {
                    slotEdges.append((a, b, true))
                }
            }
        }

        // Ensure consecutive revealed steps always visibly connect (`m-1 -> m`) if an astronomical jump occurred
        if orderedSlots.count > 1 {
            for m in 1..<orderedSlots.count {
                // Only add bridge if `m` has NO canonical link to any `< m` vertex yet
                let alreadyLinkedToEarlier = slotEdges.contains { e in
                    (e.0 == m && e.1 < m) || (e.1 == m && e.0 < m)
                }
                if !alreadyLinkedToEarlier {
                    let prev = m - 1
                    let key = "\(prev)-\(m)"
                    if existingPairs.insert(key).inserted {
                        slotEdges.append((prev, m, false))
                    }
                }
            }
        }

        return (orderedSlots, slotEdges)
    }

    /// Walks connected edges organically (DFS-inspired) from a prominent star so the constellation silhouette
    /// unfolds naturally step-by-step across the sky.
    private static func connectedTraversalOrder(
        starCount: Int,
        edges: [AstronomicalConstellationCatalog.Edge]
    ) -> [Int] {
        guard starCount > 0 else { return [] }
        var adjacency = Array(repeating: [Int](), count: starCount)
        for e in edges {
            if e.fromIndex < starCount, e.toIndex < starCount {
                adjacency[e.fromIndex].append(e.toIndex)
                adjacency[e.toIndex].append(e.fromIndex)
            }
        }

        // Prefer starting at a degree-1 endpoint (head/wing/tail) so constellation traces cleanly end-to-end
        let start = (0..<starCount).first(where: { adjacency[$0].count == 1 }) ?? 0
        var visited = Set<Int>()
        var order: [Int] = []

        func visit(_ node: Int) {
            guard visited.insert(node).inserted else { return }
            order.append(node)
            for neighbor in adjacency[node] where !visited.contains(neighbor) {
                visit(neighbor)
            }
        }

        visit(start)
        for idx in 0..<starCount where !visited.contains(idx) {
            visit(idx)
        }
        return order
    }

    private static func reconcileEdges(
        blueprint: FormationBlueprint,
        revealedStars: [ConstellationStar],
        existingEdges: [ConstellationEdge],
        motionTime: TimeInterval
    ) -> [ConstellationEdge] {
        let starBySlot = Dictionary(uniqueKeysWithValues: revealedStars.map { ($0.slotIndex, $0) })
        var result = existingEdges

        for (edgeIdx, edge) in blueprint.slotEdges.enumerated() {
            guard let starA = starBySlot[edge.0], let starB = starBySlot[edge.1] else { continue }
            let eid = "\(blueprint.formationID)-E\(edgeIdx)"
            if !result.contains(where: { $0.id == eid }) {
                // Draw edge chronologically from the earlier revealed word-star toward the newly arrived word-star
                let earlierFirst = starA.revealSongTime <= starB.revealSongTime
                let origin = earlierFirst ? starA : starB
                let dest = earlierFirst ? starB : starA
                result.append(ConstellationEdge(
                    id: eid,
                    fromStarID: origin.id,
                    toStarID: dest.id,
                    fromPoint: CGPoint(x: origin.nx, y: origin.ny),
                    toPoint: CGPoint(x: dest.nx, y: dest.ny),
                    createdMotionTime: motionTime,
                    isCanonicalSkeletonLink: edge.2
                ))
            }
        }
        return result
    }

    private static func targetFormationIndex(
        in blueprints: [FormationBlueprint],
        at position: TimeInterval,
        fallbackLineID: Int
    ) -> Int? {
        guard !blueprints.isEmpty else { return nil }
        var matchedIdx: Int?
        for (idx, bp) in blueprints.enumerated() {
            if let firstTime = bp.assignedCues.first?.revealSongTime, firstTime <= position + 0.005 {
                matchedIdx = idx
            } else {
                break
            }
        }
        if let matchedIdx { return matchedIdx }
        return blueprints.firstIndex { $0.assignedCues.contains(where: { $0.lineID == fallbackLineID }) } ?? 0
    }

    private static func starID(formationID: String, cue: FormationBlueprint.FormationCue) -> String {
        "\(formationID)-S\(cue.slotIndex)-L\(cue.lineID)-\(cue.wordIndex.map(String.init) ?? "P")"
    }

    private static func updatingCurrentFlag(_ star: ConstellationStar, isCurrent: Bool) -> ConstellationStar {
        guard star.isCurrentCue != isCurrent else { return star }
        return ConstellationStar(
            id: star.id,
            formationID: star.formationID,
            slotIndex: star.slotIndex,
            lineID: star.lineID,
            wordIndex: star.wordIndex,
            starName: star.starName,
            text: star.text,
            revealSongTime: star.revealSongTime,
            revealMotionTime: star.revealMotionTime,
            nx: star.nx,
            ny: star.ny,
            visualProminence: star.visualProminence,
            starMagnitude: star.starMagnitude,
            twinklePhase: star.twinklePhase,
            isCurrentCue: isCurrent
        )
    }

    private static func computeVisualProminence(text: String, isHero: Bool) -> Double {
        let len = text.trimmingCharacters(in: .punctuationCharacters).count
        if len >= 14 { return 0.90 }
        if isHero { return len >= 6 ? 1.20 : 1.12 }
        return len <= 3 ? 0.90 : 1.0
    }

    public static func estimatedWordBox(text: String, prominence: Double, center: CGPoint) -> CGRect {
        let chars = Double(max(2, min(24, text.count)))
        let w = min(0.28, (0.04 + chars * 0.012) * prominence)
        let h = (text.count > 12 ? 0.065 : 0.044) * prominence
        return CGRect(x: center.x - w * 0.5, y: center.y - h * 0.5, width: w, height: h)
    }

    private static func selectHeroWordIndex(in words: [String]) -> Int? {
        guard !words.isEmpty else { return nil }
        let stop: Set<String> = ["the", "and", "or", "in", "on", "to", "a", "of", "for", "is", "it", "my", "you", "i"]
        return words.enumerated().max { a, b in
            let sa = a.element.trimmingCharacters(in: .punctuationCharacters)
            let sb = b.element.trimmingCharacters(in: .punctuationCharacters)
            let scoreA = sa.count + (stop.contains(sa.lowercased()) ? 0 : 6)
            let scoreB = sb.count + (stop.contains(sb.lowercased()) ? 0 : 6)
            return scoreA < scoreB
        }?.offset
    }

    public static func splitLineIntoBalancedStarPhrases(text: String, maxSegments: Int) -> [String] {
        let words = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return [] }
        let limit = max(1, maxSegments)
        if words.count <= 2 || limit == 1 {
            return [words.joined(separator: " ")]
        }
        let targetSegments = min(limit, max(2, Int(ceil(Double(words.count) / 2.4))))
        var result: [String] = []
        var cursor = 0
        for s in 0..<targetSegments {
            let remainingSegs = targetSegments - s
            let remainingWords = words.count - cursor
            let take = max(1, Int(ceil(Double(remainingWords) / Double(remainingSegs))))
            let end = min(words.count, cursor + take)
            if cursor < end {
                result.append(words[cursor..<end].joined(separator: " "))
                cursor = end
            }
        }
        return result
    }

    public static func deterministicSequence(for trackKey: String) -> [AstronomicalConstellationCatalog.ConstellationPattern] {
        var pool = AstronomicalConstellationCatalog.constellations
        guard pool.count > 1 else { return pool }

        var state: UInt64 = 14695981039346656037
        for byte in trackKey.utf8 {
            state ^= UInt64(byte)
            state &*= 1099511628211
        }
        if state == 0 { state = 0x9E3779B97F4A7C15 }

        for i in stride(from: pool.count - 1, through: 1, by: -1) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let j = Int((state >> 16) % UInt64(i + 1))
            pool.swapAt(i, j)
        }
        return pool
    }

    private static func deterministicPhase(from id: String) -> Double {
        var hash: UInt64 = 14695981039346656037
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return Double(hash % 6283) / 1000.0
    }
}
