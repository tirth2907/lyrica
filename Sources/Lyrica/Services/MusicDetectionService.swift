import Combine
import Foundation

/// Aggregates all music providers, resolves the active platform cleanly,
/// enriches incomplete metadata via MetadataEnrichmentService, and maintains
/// a drift-compensated 60 FPS interpolated playback clock.
@MainActor
public final class MusicDetectionService: ObservableObject {
    @Published public private(set) var activePlatform: MusicPlatform?
    @Published public private(set) var playbackState: PlaybackState = .stopped
    @Published public private(set) var currentTrack: TrackMetadata?
    @Published public private(set) var trackSessionID: Int = 0
    @Published public private(set) var isPositionReliable: Bool = false

    /// Fires synchronously at the end of `reconcileActivePlatform`, `seek`, and enrichment on `@MainActor`
    /// after `currentTrack`, `playbackState`, `trackSessionID`, and clock anchors are all coherently updated.
    public let stateDidReconcile = PassthroughSubject<Void, Never>()
    @Published public private(set) var diagnostics: [ProviderDiagnostic] = []
    @Published public private(set) var lastUpdateAt: Date?
    @Published public private(set) var syncStatusNote: String = "Waiting for playback"

    /// Authoritative playback clock anchor updated whenever providers report a state, rate, seek, or drift correction.
    @Published public private(set) var playbackRate: Double = 1.0
    @Published public private(set) var anchorPosition: TimeInterval = 0
    @Published public private(set) var anchorTimestamp: Date = Date()
    @Published public private(set) var anchorUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    @Published public private(set) var lastProviderPosition: TimeInterval = 0

    public let appleMusicProvider: AppleMusicProvider
    public let spotifyProvider: SpotifyProvider
    public let youtubeMusicProvider: YouTubeMusicProvider
    public let enrichmentService: MetadataEnrichmentService

    private let providers: [MusicPlatform: any MusicProvider]
    private var latestSnapshots: [MusicPlatform: PlayerSnapshot] = [:]
    private var lastActivityTime: [MusicPlatform: Date] = [:]
    private let settings: SettingsManager
    private var settingsCancellable: AnyCancellable?
    private var enrichmentTask: Task<Void, Never>?
    private var lastEnrichedIdentityKey: String = ""
    private var lastAppliedUptimeByPlatform: [MusicPlatform: TimeInterval] = [:]
    private var stallTrackerByPlatform: [MusicPlatform: (position: TimeInterval, uptime: TimeInterval)] = [:]
    private var lastAppliedActiveUptime: TimeInterval = 0
    private var lastDiagnosticsRefreshAt: Date = .distantPast
    private var watchdogTask: Task<Void, Never>?
    private var lastVerifiedSnapshotUptime: TimeInterval = 0

    public init(
        settings: SettingsManager = .shared,
        enrichmentService: MetadataEnrichmentService = MetadataEnrichmentService()
    ) {
        self.settings = settings
        self.enrichmentService = enrichmentService
        self.appleMusicProvider = AppleMusicProvider()
        self.spotifyProvider = SpotifyProvider()
        self.youtubeMusicProvider = YouTubeMusicProvider()
        self.providers = [
            .appleMusic: appleMusicProvider,
            .spotify: spotifyProvider,
            .youtubeMusic: youtubeMusicProvider
        ]

        for provider in providers.values {
            provider.onSnapshotUpdate = { [weak self] snapshot in
                self?.handleSnapshot(snapshot)
            }
        }

        settingsCancellable = settings.$enabledPlatforms
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.reconcileActivePlatform()
            }
    }

    public func start() {
        DiagnosticLogger.shared.log("Detection", "Starting music detection providers")
        for provider in providers.values {
            provider.startMonitoring()
        }
        Task {
            await refreshAllNow()
        }
    }

    public func stop() {
        watchdogTask?.cancel()
        watchdogTask = nil
        enrichmentTask?.cancel()
        for provider in providers.values {
            provider.stopMonitoring()
        }
    }

    public func refreshAllNow() async {
        for platform in MusicPlatform.allCases {
            if let provider = providers[platform] {
                let snapshot = await provider.fetchCurrentSnapshot()
                handleSnapshot(snapshot)
            }
        }
        await refreshDiagnostics()
    }

    public func refreshDiagnostics() async {
        var result: [ProviderDiagnostic] = []
        for platform in MusicPlatform.allCases {
            if let provider = providers[platform] {
                result.append(await provider.diagnosticStatus())
            }
        }
        diagnostics = result
    }

    /// High-resolution monotonic playback position at current system uptime, accounting for playback rate.
    public func currentPositionNow() -> TimeInterval {
        position(atUptime: ProcessInfo.processInfo.systemUptime)
    }

    /// Monotonic playback position evaluated at a specific `systemUptime`.
    public func position(atUptime uptime: TimeInterval) -> TimeInterval {
        guard let track = currentTrack, isPositionReliable else { return 0 }
        let elapsed = playbackState == .playing ? max(0, uptime - anchorUptime) * playbackRate : 0
        let computed = anchorPosition + elapsed
        if track.duration > 0 {
            return min(track.duration, max(0, computed))
        }
        return max(0, computed)
    }

    /// Interpolated playback position at `date` (aligned identically with the monotonic anchor).
    public func currentPosition(at date: Date = Date()) -> TimeInterval {
        guard let track = currentTrack, isPositionReliable else { return 0 }
        let elapsed = playbackState == .playing ? max(0, date.timeIntervalSince(anchorTimestamp)) * playbackRate : 0
        let computed = anchorPosition + elapsed
        if track.duration > 0 {
            return min(track.duration, max(0, computed))
        }
        return max(0, computed)
    }

    // MARK: - Controls routed to active provider

    public func togglePlayPause() async {
        guard let platform = activePlatform, let provider = providers[platform] else { return }
        await provider.togglePlayPause()
    }

    public func nextTrack() async {
        guard let platform = activePlatform, let provider = providers[platform] else { return }
        await provider.nextTrack()
    }

    public func previousTrack() async {
        guard let platform = activePlatform, let provider = providers[platform] else { return }
        await provider.previousTrack()
    }

    public func seek(to position: TimeInterval) async {
        guard let platform = activePlatform, let provider = providers[platform], isPositionReliable else { return }
        let nowDate = Date()
        let nowUptime = ProcessInfo.processInfo.systemUptime
        anchorPosition = max(0, position)
        anchorTimestamp = nowDate
        anchorUptime = nowUptime
        lastProviderPosition = anchorPosition
        syncStatusNote = "Seeked to \(Int(position))s"
        stateDidReconcile.send(())
        await provider.seek(to: position)
    }

    // MARK: - Arbitration & Deduplication

    private func handleSnapshot(_ snapshot: PlayerSnapshot) {
        // Never allow an older/out-of-order async snapshot to overwrite a newer update
        if let prevUptime = lastAppliedUptimeByPlatform[snapshot.platform],
           snapshot.capturedUptime < prevUptime - 0.002,
           snapshot.state != .stopped {
            return
        }
        lastAppliedUptimeByPlatform[snapshot.platform] = snapshot.capturedUptime

        // Detect buffering stall when reported position stops advancing across >= 1.3s while supposedly playing
        var normalizedSnapshot = snapshot
        if snapshot.state == .playing && snapshot.isPositionReliable {
            if let prev = stallTrackerByPlatform[snapshot.platform] {
                if snapshot.position > 0.25 && abs(snapshot.position - prev.position) < 0.04 {
                    if snapshot.capturedUptime - prev.uptime >= 1.3 {
                        normalizedSnapshot = PlayerSnapshot(
                            platform: snapshot.platform,
                            state: .buffering,
                            track: snapshot.track,
                            position: snapshot.position,
                            playbackRate: snapshot.playbackRate,
                            isPositionReliable: snapshot.isPositionReliable,
                            capturedAt: snapshot.capturedAt,
                            capturedUptime: snapshot.capturedUptime
                        )
                    }
                } else {
                    stallTrackerByPlatform[snapshot.platform] = (snapshot.position, snapshot.capturedUptime)
                }
            } else {
                stallTrackerByPlatform[snapshot.platform] = (snapshot.position, snapshot.capturedUptime)
            }
        } else {
            stallTrackerByPlatform[snapshot.platform] = nil
        }

        let previous = latestSnapshots[snapshot.platform]
        latestSnapshots[snapshot.platform] = normalizedSnapshot

        if normalizedSnapshot.state == .playing {
            if previous?.state != .playing || previous?.track?.identityKey != normalizedSnapshot.track?.identityKey {
                lastActivityTime[snapshot.platform] = Date()
            }
        } else if (normalizedSnapshot.state == .paused || normalizedSnapshot.state == .buffering) && previous?.state == .stopped {
            lastActivityTime[snapshot.platform] = Date()
        }

        reconcileActivePlatform()

        let now = Date()
        if previous?.state != normalizedSnapshot.state
            || previous?.track?.identityKey != normalizedSnapshot.track?.identityKey
            || now.timeIntervalSince(lastDiagnosticsRefreshAt) >= 2.0 {
            lastDiagnosticsRefreshAt = now
            Task { [weak self] in
                await self?.refreshDiagnostics()
            }
        }
    }

    private func reconcileActivePlatform() {
        let enabled = settings.enabledPlatforms
        let candidates = latestSnapshots.values.filter {
            enabled.contains($0.platform) && $0.track != nil && $0.state != .stopped
        }

        let playingCandidates = candidates.filter { $0.state == .playing }
        let chosen: PlayerSnapshot?
        if !playingCandidates.isEmpty {
            chosen = playingCandidates.max {
                (lastActivityTime[$0.platform] ?? .distantPast) < (lastActivityTime[$1.platform] ?? .distantPast)
            }
        } else {
            chosen = candidates.max {
                (lastActivityTime[$0.platform] ?? .distantPast) < (lastActivityTime[$1.platform] ?? .distantPast)
            }
        }

        guard let active = chosen, let incomingTrack = active.track else {
            watchdogTask?.cancel()
            watchdogTask = nil
            if playbackState != .stopped || currentTrack != nil {
                enrichmentTask?.cancel()
                trackSessionID += 1
                activePlatform = nil
                playbackState = .stopped
                playbackRate = 1.0
                currentTrack = nil
                isPositionReliable = false
                anchorPosition = 0
                anchorTimestamp = Date()
                anchorUptime = ProcessInfo.processInfo.systemUptime
                lastProviderPosition = 0
                lastEnrichedIdentityKey = ""
                syncStatusNote = "Stopped"
                SyncDiagnosticsTracker.shared.recordClockUpdate(
                    provider: nil,
                    trackIdentity: "None",
                    state: .stopped,
                    playbackRate: 1.0,
                    reportedPosition: 0,
                    estimatedPosition: 0,
                    driftSeconds: 0
                )
                stateDidReconcile.send(())
            }
            return
        }

        let trackIdentityChanged = Self.tracksDiffer(currentTrack, incomingTrack)
        let stateChanged = playbackState != active.state
        let platformChanged = activePlatform != active.platform
        let reliabilityChanged = isPositionReliable != active.isPositionReliable
        let rateChanged = abs(playbackRate - active.playbackRate) > 0.01

        // Never let an older reconciled update rewind a newer active platform anchor
        if !trackIdentityChanged && !platformChanged && active.capturedUptime < lastAppliedActiveUptime - 0.002 {
            return
        }
        lastAppliedActiveUptime = active.capturedUptime

        if trackIdentityChanged {
            trackSessionID += 1
        }
        if platformChanged { activePlatform = active.platform }
        if stateChanged { playbackState = active.state }
        if reliabilityChanged { isPositionReliable = active.isPositionReliable }
        if rateChanged { playbackRate = active.playbackRate }

        lastUpdateAt = active.capturedAt
        var metadataUpdated = false

        if trackIdentityChanged {
            currentTrack = incomingTrack
            lastEnrichedIdentityKey = ""
            metadataUpdated = true
            DiagnosticLogger.shared.log("Detection", "Detected \(active.platform.displayName): \(incomingTrack.title) — \(incomingTrack.artist)")
            triggerMetadataEnrichment(for: incomingTrack)
        } else if let existing = currentTrack, existing.isEnriched {
            // Preserve enriched secondary fields (genre, releaseInfo, high-res art, album) across routine polls
            let merged = incomingTrack.mergingSecondary(
                album: existing.album.isEmpty ? nil : existing.album,
                artworkURL: existing.artworkURL,
                trackURL: existing.trackURL,
                albumID: existing.albumID,
                releaseInfo: existing.releaseInfo,
                genre: existing.genre,
                trackNumber: existing.trackNumber,
                duration: existing.duration > 1 ? existing.duration : nil
            )
            if merged != existing {
                currentTrack = merged
                metadataUpdated = true
            }
        } else if currentTrack != incomingTrack {
            currentTrack = incomingTrack
            metadataUpdated = true
        }

        var anchorUpdated = false
        if active.isPositionReliable {
            let estimatedAtSample = position(atUptime: active.capturedUptime)
            let signedDrift = active.position - estimatedAtSample
            let absDrift = abs(signedDrift)
            lastProviderPosition = active.position
            lastVerifiedSnapshotUptime = active.capturedUptime
            scheduleFreshnessWatchdogIfNeeded()

            // Reconcile immediately on track/state change, seek discontinuity (>= 0.35s), or micro-drift (>= 0.035s)
            if trackIdentityChanged || stateChanged || platformChanged || reliabilityChanged || rateChanged || absDrift >= 0.035 {
                anchorPosition = active.position
                anchorTimestamp = active.capturedAt
                anchorUptime = active.capturedUptime
                anchorUpdated = true

                if absDrift >= 0.35 && !trackIdentityChanged && !stateChanged && !platformChanged {
                    syncStatusNote = "Resynced (\(String(format: "%.2fs", signedDrift)) seek/jump)"
                } else if absDrift >= 0.035 && !trackIdentityChanged && !stateChanged {
                    syncStatusNote = "Synced (\(active.platform.displayName) • \(String(format: "%+.0fms", signedDrift * 1000)) drift corrected)"
                } else {
                    syncStatusNote = "Synced (\(active.platform.displayName))"
                }
            }

            SyncDiagnosticsTracker.shared.recordClockUpdate(
                provider: active.platform,
                trackIdentity: incomingTrack.identityKey,
                state: active.state,
                playbackRate: active.playbackRate,
                reportedPosition: active.position,
                estimatedPosition: position(atUptime: active.capturedUptime),
                driftSeconds: signedDrift,
                lastProviderUpdateAt: active.capturedAt
            )
        } else {
            watchdogTask?.cancel()
            watchdogTask = nil
            anchorPosition = 0
            anchorTimestamp = active.capturedAt
            anchorUptime = active.capturedUptime
            lastProviderPosition = 0
            syncStatusNote = "Live timestamps unavailable (Browser JS/Extension required)"
            SyncDiagnosticsTracker.shared.recordClockUpdate(
                provider: active.platform,
                trackIdentity: incomingTrack.identityKey,
                state: active.state,
                playbackRate: active.playbackRate,
                reportedPosition: 0,
                estimatedPosition: 0,
                driftSeconds: 0,
                lastProviderUpdateAt: active.capturedAt
            )
        }

        if trackIdentityChanged || stateChanged || platformChanged || reliabilityChanged || rateChanged || anchorUpdated || metadataUpdated {
            stateDidReconcile.send(())
        }
    }

    /// Prevents an unverified local timer from running indefinitely if a music provider disconnects or stalls silently.
    private func scheduleFreshnessWatchdogIfNeeded() {
        watchdogTask?.cancel()
        guard playbackState == .playing, isPositionReliable else {
            watchdogTask = nil
            return
        }
        let expectedSession = trackSessionID
        let expectedUptime = lastVerifiedSnapshotUptime
        watchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_500_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.trackSessionID == expectedSession,
                  self.playbackState == .playing,
                  self.isPositionReliable,
                  abs(self.lastVerifiedSnapshotUptime - expectedUptime) < 0.001 else {
                return
            }
            self.isPositionReliable = false
            self.syncStatusNote = "Provider connection timed out — awaiting fresh playback position"
            SyncDiagnosticsTracker.shared.logSyncEvent("Provider disconnect timeout (>5.5s without position update)")
            self.stateDidReconcile.send(())
        }
    }

    private func triggerMetadataEnrichment(for track: TrackMetadata) {
        let key = track.identityKey
        let expectedSession = trackSessionID
        guard lastEnrichedIdentityKey != key else { return }
        enrichmentTask?.cancel()
        enrichmentTask = Task { [weak self] in
            guard let self else { return }
            let enriched = await self.enrichmentService.enrich(track)
            guard !Task.isCancelled else { return }
            guard self.trackSessionID == expectedSession, self.currentTrack?.identityKey == key else { return }
            self.lastEnrichedIdentityKey = key
            self.currentTrack = enriched
            self.stateDidReconcile.send(())
        }
    }

    private static func tracksDiffer(_ lhs: TrackMetadata?, _ rhs: TrackMetadata) -> Bool {
        guard let lhs else { return true }
        if lhs.identityKey != rhs.identityKey { return true }
        if lhs.platform == rhs.platform {
            let cleanL = lhs.id.replacingOccurrences(of: "ytm:", with: "")
            let cleanR = rhs.id.replacingOccurrences(of: "ytm:", with: "")
            if !cleanL.isEmpty && !cleanR.isEmpty && cleanL != cleanR {
                return true
            }
        }
        return false
    }
}
