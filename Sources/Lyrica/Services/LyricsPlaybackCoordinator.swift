import Combine
import Dispatch
import Foundation

/// Single authoritative timestamp-driven lyric scheduler per active track session.
/// Evaluates lyrics strictly against the authoritative playback clock in `MusicDetectionService`;
/// never advances lyrics using an independent song-duration timer or untrusted clock.
@MainActor
public final class LyricsPlaybackCoordinator: ObservableObject {
    @Published public private(set) var syncState: LyricsSyncState = .empty
    @Published public private(set) var activeWordIndex: Int?
    @Published public private(set) var ledPulseGeneration: Int = 0
    @Published public private(set) var beatEvent: BeatPulseEvent = .zero
    @Published public private(set) var isPlayingNow: Bool = false

    public let conversationEngine = LiveChatConversationEngine()
    public let constellationEngine = ConstellationEngine()
    public let kineticEngine = KineticEngine()

    /// Live number of active wake timers held by the scheduler (0 or 1).
    public var activeSchedulerCount: Int {
        nextWakeTimer == nil ? 0 : 1
    }

    /// Reads the current authoritative position strictly from `MusicDetectionService` (never advances when untrusted).
    public func currentEvaluationPosition() -> TimeInterval {
        musicService.isPositionReliable ? musicService.currentPositionNow() : 0
    }

    /// Pause-aware monotonic visual motion time so kinetic choreography freezes cleanly on pause and resumes without jumps.
    public func currentKineticMotionTime(atWallUptime nowUptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
        if musicService.playbackState == .playing, let start = activeMotionSinceUptime {
            return accumulatedMotionSeconds + max(0, nowUptime - start)
        }
        return accumulatedMotionSeconds
    }

    private let musicService: MusicDetectionService
    private let lyricsService: LyricsRetrievalService
    private let settings: SettingsManager

    private var cancellables = Set<AnyCancellable>()
    private var nextWakeTimer: DispatchSourceTimer?
    private var activeTimerToken: UUID?
    private var lastLineIndex: Int?
    private var lastWordIndex: Int?
    private var lastScheduledTargetSongTime: TimeInterval?
    private var lastEvaluatedSessionID: Int = -1
    private var accumulatedMotionSeconds: TimeInterval = 0
    private var activeMotionSinceUptime: TimeInterval?

    public init(
        musicService: MusicDetectionService,
        lyricsService: LyricsRetrievalService,
        settings: SettingsManager
    ) {
        self.musicService = musicService
        self.lyricsService = lyricsService
        self.settings = settings

        bindSources()
        evaluateAndScheduleNext()
    }

    deinit {
        nextWakeTimer?.setEventHandler {}
        nextWakeTimer?.cancel()
        nextWakeTimer = nil
    }

    private func bindSources() {
        // Observe coherent clock & track-session transitions synchronously on @MainActor
        musicService.stateDidReconcile
            .sink { [weak self] _ in
                self?.evaluateAndScheduleNext()
            }
            .store(in: &cancellables)

        lyricsService.lyricsDidUpdate
            .sink { [weak self] _ in
                self?.evaluateAndScheduleNext()
            }
            .store(in: &cancellables)

        settings.$wordLevelSyncEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.evaluateAndScheduleNext()
            }
            .store(in: &cancellables)
    }

    private func cancelWakeTimer() {
        activeTimerToken = nil
        nextWakeTimer?.setEventHandler {}
        nextWakeTimer?.cancel()
        nextWakeTimer = nil
    }

    /// Recomputes active lyrics strictly from the authoritative playback position and schedules the single next wake.
    public func evaluateAndScheduleNext(at now: Date = Date()) {
        cancelWakeTimer()

        let nowUptime = ProcessInfo.processInfo.systemUptime
        let evalUptime = nowUptime + now.timeIntervalSinceNow

        let trackKey = musicService.currentTrack?.identityKey ?? ""
        let sessionID = musicService.trackSessionID
        if sessionID != lastEvaluatedSessionID {
            lastEvaluatedSessionID = sessionID
            lastLineIndex = nil
            lastWordIndex = nil
            lastScheduledTargetSongTime = nil
            activeWordIndex = nil
            accumulatedMotionSeconds = 0
            activeMotionSinceUptime = (musicService.playbackState == .playing) ? nowUptime : nil
            syncState = .empty
            conversationEngine.reset(for: trackKey)
            constellationEngine.reset(for: trackKey)
            kineticEngine.reset(for: trackKey)
            SyncDiagnosticsTracker.shared.logSyncEvent(
                "Session #\(sessionID): switched to '\(musicService.currentTrack?.title ?? "None")'"
            )
        } else if musicService.playbackState == .playing {
            if activeMotionSinceUptime == nil {
                activeMotionSinceUptime = nowUptime
            }
        } else if let start = activeMotionSinceUptime {
            accumulatedMotionSeconds += max(0, nowUptime - start)
            activeMotionSinceUptime = nil
        }

        let kineticMotionTime = currentKineticMotionTime(atWallUptime: nowUptime)
        let document = lyricsService.currentLyrics
        let docMatchesTrack = (document?.trackIdentityKey == trackKey)
        let activeDocument = docMatchesTrack ? document : nil
        let hasTimestampedLyrics = activeDocument.map { !$0.lines.isEmpty } ?? false
        let positionReliable = musicService.isPositionReliable
        let effectivePlaying = (musicService.playbackState == .playing && positionReliable)
        if isPlayingNow != effectivePlaying {
            isPlayingNow = effectivePlaying
        }
        let position = positionReliable ? musicService.position(atUptime: evalUptime) : 0
        let wordEnabled = settings.wordLevelSyncEnabled

        let evaluated: LyricsSyncState
        if positionReliable && hasTimestampedLyrics {
            evaluated = LyricsSynchronizationEngine.evaluate(
                document: activeDocument,
                at: position,
                wordLevelSyncEnabled: wordEnabled
            )
            conversationEngine.sync(
                trackKey: trackKey,
                document: activeDocument,
                syncState: evaluated,
                position: position,
                isPlaying: effectivePlaying
            )
            constellationEngine.sync(
                trackKey: trackKey,
                document: activeDocument,
                syncState: evaluated,
                position: position,
                wordLevelEnabled: wordEnabled,
                atUptime: nowUptime,
                motionTime: kineticMotionTime
            )
            kineticEngine.sync(
                trackKey: trackKey,
                document: activeDocument,
                syncState: evaluated,
                position: position,
                wordLevelEnabled: wordEnabled,
                atMotionTime: kineticMotionTime
            )
        } else {
            // Never advance lyrics when playback position is unverified or source lyrics have no timestamps
            evaluated = .empty
            if !hasTimestampedLyrics {
                conversationEngine.reset(for: trackKey)
                constellationEngine.reset(for: trackKey)
                kineticEngine.reset(for: trackKey)
            } else {
                // Position temporarily unverified -> keep history frozen cleanly and silence typing indicator
                conversationEngine.sync(
                    trackKey: trackKey,
                    document: activeDocument,
                    syncState: conversationEngine.messages.isEmpty ? .empty : evaluated,
                    position: position,
                    isPlaying: false
                )
            }
        }

        if evaluated != syncState {
            syncState = evaluated
        }
        if evaluated.activeWordIndex != activeWordIndex {
            activeWordIndex = evaluated.activeWordIndex
        }

        let lines = activeDocument?.lines ?? []
        let activeLine = evaluated.activeLineIndex.flatMap { lines.indices.contains($0) ? lines[$0] : nil }
        let nextLine = evaluated.activeLineIndex.flatMap { lines.indices.contains($0 + 1) ? lines[$0 + 1] : nil }
            ?? (positionReliable && hasTimestampedLyrics ? lines.first : nil)

        if evaluated.activeLineIndex != lastLineIndex || activeDocument != nil {
            let syncModeLabel: String
            switch activeDocument?.syncKind {
            case .wordSynced:
                syncModeLabel = positionReliable
                    ? (wordEnabled ? "Word-level timestamps" : "Line-level (word sync disabled)")
                    : "Paused sync (untrusted clock)"
            case .lineSynced:
                syncModeLabel = positionReliable ? "Line-level timestamps" : "Paused sync (untrusted clock)"
            case .unsynced:
                syncModeLabel = "Untimed lyrics (no timestamps)"
            case .instrumental:
                syncModeLabel = "Instrumental"
            case .unavailable, .none:
                syncModeLabel = "No lyrics"
            }

            let schedulerError: TimeInterval?
            if let scheduledTarget = lastScheduledTargetSongTime,
               let activeLine,
               abs(activeLine.startTime - scheduledTarget) < 0.5 {
                schedulerError = position - activeLine.startTime
            } else {
                schedulerError = nil
            }

            let matchedSummary: String
            if let doc = activeDocument {
                let mTitle = doc.matchedTitle ?? doc.title
                let mAlbum = (doc.matchedAlbum?.isEmpty == false) ? " • \(doc.matchedAlbum!)" : ""
                let mDur = doc.matchedDuration.map { String(format: " (%.1fs)", $0) } ?? ""
                matchedSummary = "\(doc.source): \(mTitle)\(mAlbum)\(mDur)"
            } else {
                matchedSummary = "None"
            }

            let durationDelta: TimeInterval?
            if let mDur = activeDocument?.matchedDuration, mDur > 1,
               let tDur = musicService.currentTrack?.duration, tDur > 1 {
                durationDelta = tDur - mDur
            } else {
                durationDelta = nil
            }

            SyncDiagnosticsTracker.shared.recordSchedulerDispatch(
                trackSessionID: sessionID,
                isClockReliable: positionReliable,
                activeSchedulerCount: 0,
                syncMode: syncModeLabel,
                fetchStatus: lyricsService.matchStatus,
                matchedSourceSummary: matchedSummary,
                durationDeltaSeconds: durationDelta,
                timestampPrecisionNote: activeDocument?.timestampPrecisionNote ?? "-",
                estimatedPosition: position,
                activeLine: activeLine,
                nextLine: nextLine,
                schedulerLatencySeconds: schedulerError,
                dispatchUptime: ProcessInfo.processInfo.systemUptime
            )
        }

        let hasSyncedLines = (activeDocument?.syncKind == .lineSynced || activeDocument?.syncKind == .wordSynced)
            && hasTimestampedLyrics
        if let nextBeat = AnimationController.shared.nextBeatEvent(
            current: beatEvent,
            playbackState: musicService.playbackState,
            position: position,
            syncState: evaluated,
            hasSyncedLyrics: hasSyncedLines,
            previousLineIndex: lastLineIndex,
            previousWordIndex: lastWordIndex,
            animationIntensity: settings.animationIntensity,
            at: now
        ) {
            beatEvent = nextBeat
            ledPulseGeneration = nextBeat.generation
        }

        lastLineIndex = evaluated.activeLineIndex
        lastWordIndex = evaluated.activeWordIndex

        guard musicService.playbackState == .playing else {
            lastScheduledTargetSongTime = nil
            SyncDiagnosticsTracker.shared.updateSchedulerCount(0)
            return
        }

        let rate = max(0.25, musicService.playbackRate)
        let lyricDelayInfo: (delta: TimeInterval, targetTime: TimeInterval)? = (positionReliable && hasTimestampedLyrics)
            ? computeNextWakeTarget(lines: lines, syncState: evaluated, position: position, wordEnabled: wordEnabled)
            : nil
        let lyricWallDelay = lyricDelayInfo.map { max(0.002, $0.delta / rate) }

        let elapsedSinceBeat = beatEvent.timestamp == .distantPast
            ? 1.35
            : max(0, now.timeIntervalSince(beatEvent.timestamp))

        var fallbackDelay: TimeInterval?
        let needsAmbientBeatCadence = !hasSyncedLines
            || !positionReliable
            || evaluated.isInIntro
            || evaluated.isInstrumentalGap
            || evaluated.activeLineIndex == nil

        if needsAmbientBeatCadence {
            let candidate = max(0.08, 1.35 - elapsedSinceBeat)
            if lyricWallDelay == nil || candidate < (lyricWallDelay! - 0.35) {
                fallbackDelay = candidate
            }
        } else if let nextLyricDelay = lyricWallDelay, nextLyricDelay > 3.1 {
            let sustainCandidate = max(0.25, 2.80 - elapsedSinceBeat)
            if sustainCandidate < (nextLyricDelay - 0.5) {
                fallbackDelay = sustainCandidate
            }
        }

        let chosenWallDelay: TimeInterval?
        switch (lyricWallDelay, fallbackDelay) {
        case let (.some(a), .some(b)):
            chosenWallDelay = min(a, b)
            lastScheduledTargetSongTime = (a <= b) ? lyricDelayInfo?.targetTime : nil
        case let (.some(a), .none):
            chosenWallDelay = a
            lastScheduledTargetSongTime = lyricDelayInfo?.targetTime
        case let (.none, .some(b)):
            chosenWallDelay = b
            lastScheduledTargetSongTime = nil
        case (.none, .none):
            chosenWallDelay = nil
            lastScheduledTargetSongTime = nil
        }

        if let chosenWallDelay {
            scheduleStrictWake(afterWallSeconds: chosenWallDelay, forSessionID: sessionID)
            SyncDiagnosticsTracker.shared.updateSchedulerCount(activeSchedulerCount)
        } else {
            SyncDiagnosticsTracker.shared.updateSchedulerCount(0)
        }
    }

    private func scheduleStrictWake(afterWallSeconds delay: TimeInterval, forSessionID sessionID: Int) {
        let token = UUID()
        activeTimerToken = token

        let clampedMs = max(2, Int((delay * 1000.0).rounded(.up)))
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(clampedMs), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            // Strictly reject stale/cancelled callbacks or callbacks belonging to a superseded track session
            guard self.activeTimerToken == token,
                  self.musicService.trackSessionID == sessionID else {
                return
            }
            self.evaluateAndScheduleNext()
        }
        nextWakeTimer = timer
        timer.resume()
    }

    private func computeNextWakeTarget(
        lines: [LyricLine],
        syncState: LyricsSyncState,
        position: TimeInterval,
        wordEnabled: Bool
    ) -> (delta: TimeInterval, targetTime: TimeInterval)? {
        guard !lines.isEmpty else { return nil }
        guard let activeIdx = syncState.activeLineIndex, lines.indices.contains(activeIdx) else {
            let firstDelta = lines[0].startTime - position
            guard firstDelta > 0 else { return nil }
            var best: (delta: TimeInterval, targetTime: TimeInterval) = (firstDelta, lines[0].startTime)
            if let firstVocal = lines.first(where: { !$0.isInstrumental && $0.startTime > position + 0.004 }) {
                let triggerTime = firstVocal.startTime - LiveChatConversationEngine.typingLeadWindowSeconds
                let leadDelta = triggerTime - position
                if leadDelta > 0.004 && leadDelta < best.delta {
                    best = (leadDelta, triggerTime)
                }
            }
            return best
        }

        let currentLine = lines[activeIdx]
        var best: (delta: TimeInterval, targetTime: TimeInterval)?

        if activeIdx + 1 < lines.count {
            let nextStart = lines[activeIdx + 1].startTime
            let nextLineDelay = nextStart - position
            if nextLineDelay > 0 {
                best = (nextLineDelay, nextStart)
            }

            if let nextVocal = lines[(activeIdx + 1)...].first(where: { !$0.isInstrumental }) {
                let allowedLead: TimeInterval
                if currentLine.isInstrumental {
                    allowedLead = LiveChatConversationEngine.typingLeadWindowSeconds
                } else {
                    let span = max(0.4, nextVocal.startTime - currentLine.startTime)
                    allowedLead = min(LiveChatConversationEngine.typingLeadWindowSeconds, max(0.32, span * 0.34))
                }
                let triggerTime = nextVocal.startTime - allowedLead
                let leadDelta = triggerTime - position
                if leadDelta > 0.004 && (best == nil || leadDelta < best!.delta) {
                    best = (leadDelta, triggerTime)
                }
            }
        }

        if wordEnabled && !currentLine.words.isEmpty {
            if let nextWord = currentLine.words.first(where: { $0.startTime > position + 0.004 }) {
                let wordDelta = nextWord.startTime - position
                if best == nil || wordDelta < best!.delta {
                    best = (wordDelta, nextWord.startTime)
                }
            }
        }

        return best
    }
}
