import Foundation

/// Supported music playback platforms.
public enum MusicPlatform: String, Codable, CaseIterable, Identifiable, Sendable {
    case spotify = "Spotify"
    case appleMusic = "Apple Music"
    case youtubeMusic = "YouTube Music"

    public var id: String { rawValue }
    public var displayName: String { rawValue }

    public var bundleIdentifiers: [String] {
        switch self {
        case .spotify:
            return ["com.spotify.client"]
        case .appleMusic:
            return ["com.apple.Music"]
        case .youtubeMusic:
            return [
                "com.google.Chrome",
                "com.brave.Browser",
                "com.apple.Safari",
                "company.thebrowser.Browser",
                "com.microsoft.edgemac",
                "com.vivaldi.Vivaldi",
                "com.operasoftware.Opera"
            ]
        }
    }
}

/// Unified playback state across all providers.
public enum PlaybackState: String, Codable, Sendable, Equatable {
    case playing
    case paused
    case buffering
    case stopped
}

/// Shared immutable track metadata model consumed by all UI and services.
public struct TrackMetadata: Equatable, Sendable, Codable {
    public let id: String
    public let title: String
    public let artist: String
    public let album: String
    public let duration: TimeInterval
    public let platform: MusicPlatform
    public let artworkURL: URL?
    public let artworkData: Data?
    public let trackURL: URL?
    public let albumID: String?
    public let releaseInfo: String?
    public let genre: String?
    public let trackNumber: Int?
    public let isEnriched: Bool

    public init(
        id: String,
        title: String,
        artist: String,
        album: String = "",
        duration: TimeInterval,
        platform: MusicPlatform,
        artworkURL: URL? = nil,
        artworkData: Data? = nil,
        trackURL: URL? = nil,
        albumID: String? = nil,
        releaseInfo: String? = nil,
        genre: String? = nil,
        trackNumber: Int? = nil,
        isEnriched: Bool = false
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = max(0, duration)
        self.platform = platform
        self.artworkURL = artworkURL
        self.artworkData = artworkData
        self.trackURL = trackURL
        self.albumID = albumID
        self.releaseInfo = releaseInfo
        self.genre = genre
        self.trackNumber = trackNumber
        self.isEnriched = isEnriched
    }

    /// Stable identity key for detecting track changes without false positives on metadata enrichment.
    public var identityKey: String {
        "\(platform.rawValue)::\(title.lowercased())::\(artist.lowercased())"
    }

    /// Returns a merged copy preferring primary player metadata and filling only missing fields.
    public func mergingSecondary(
        album: String? = nil,
        artworkURL: URL? = nil,
        trackURL: URL? = nil,
        albumID: String? = nil,
        releaseInfo: String? = nil,
        genre: String? = nil,
        trackNumber: Int? = nil,
        duration: TimeInterval? = nil
    ) -> TrackMetadata {
        TrackMetadata(
            id: id,
            title: title,
            artist: artist,
            album: self.album.isEmpty ? (album ?? "") : self.album,
            duration: self.duration > 1 ? self.duration : (duration ?? self.duration),
            platform: platform,
            artworkURL: artworkURL ?? self.artworkURL,
            artworkData: artworkData,
            trackURL: self.trackURL ?? trackURL,
            albumID: self.albumID ?? albumID,
            releaseInfo: self.releaseInfo ?? releaseInfo,
            genre: self.genre ?? genre,
            trackNumber: self.trackNumber ?? trackNumber,
            isEnriched: true
        )
    }

    public static func == (lhs: TrackMetadata, rhs: TrackMetadata) -> Bool {
        lhs.id == rhs.id &&
        lhs.title == rhs.title &&
        lhs.artist == rhs.artist &&
        lhs.album == rhs.album &&
        abs(lhs.duration - rhs.duration) < 0.5 &&
        lhs.platform == rhs.platform &&
        lhs.artworkURL == rhs.artworkURL &&
        (lhs.artworkData?.count ?? 0) == (rhs.artworkData?.count ?? 0) &&
        lhs.trackURL == rhs.trackURL &&
        lhs.albumID == rhs.albumID &&
        lhs.releaseInfo == rhs.releaseInfo &&
        lhs.genre == rhs.genre
    }
}

/// Snapshot emitted by an individual music provider.
public struct PlayerSnapshot: Equatable, Sendable {
    public let platform: MusicPlatform
    public let state: PlaybackState
    public let track: TrackMetadata?
    public let position: TimeInterval
    public let playbackRate: Double
    public let isPositionReliable: Bool
    public let capturedAt: Date
    /// Monotonic uptime (seconds) when `position` was sampled at the provider.
    public let capturedUptime: TimeInterval

    public init(
        platform: MusicPlatform,
        state: PlaybackState,
        track: TrackMetadata?,
        position: TimeInterval,
        playbackRate: Double = 1.0,
        isPositionReliable: Bool = true,
        capturedAt: Date? = nil,
        capturedUptime: TimeInterval? = nil
    ) {
        let now = Date()
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let effectiveDate = capturedAt ?? now
        let effectiveUptime = capturedUptime ?? (nowUptime + effectiveDate.timeIntervalSince(now))

        self.platform = platform
        self.state = state
        self.track = track
        self.position = max(0, position)
        self.playbackRate = playbackRate > 0.1 && playbackRate.isFinite ? playbackRate : 1.0
        self.isPositionReliable = isPositionReliable
        self.capturedAt = effectiveDate
        self.capturedUptime = effectiveUptime
    }

    public static func inactive(_ platform: MusicPlatform) -> PlayerSnapshot {
        PlayerSnapshot(platform: platform, state: .stopped, track: nil, position: 0, isPositionReliable: false)
    }
}

/// Development telemetry snapshot for diagnosing provider, scheduler, and UI commit latency.
public struct SyncTelemetrySnapshot: Equatable, Sendable {
    public var trackSessionID: Int = 0
    public var activeProvider: String = "None"
    public var trackIdentity: String = "None"
    public var playbackState: String = "stopped"
    public var playbackRate: Double = 1.0
    public var isClockReliable: Bool = false
    public var activeSchedulerCount: Int = 0
    public var syncMode: String = "Idle"
    public var matchedSourceSummary: String = "None"
    public var durationDeltaSeconds: TimeInterval?
    public var timestampPrecisionNote: String = "-"
    public var discrepancyOrigin: String = "Nominal"
    public var reportedPosition: TimeInterval = 0
    public var estimatedPosition: TimeInterval = 0
    public var activeLyricTimestamp: TimeInterval?
    public var nextLyricTimestamp: TimeInterval?
    public var lyricFetchStatus: String = "Waiting for track"
    public var lastClockDriftMs: Double = 0
    public var lastSchedulerErrorMs: Double = 0
    public var lastUICommitLatencyMs: Double = 0
    public var estimatedTotalSyncErrorMs: Double = 0
    public var lastProviderUpdateAt: Date?
    public var lastSchedulerDispatchAt: Date?
    public var lastUICommitAt: Date?
    public var recentEvents: [String] = []
}

/// Isolated telemetry store observed strictly by DiagnosticsView (zero screensaver re-renders).
@MainActor
public final class SyncDiagnosticsTracker: ObservableObject {
    public static let shared = SyncDiagnosticsTracker()

    @Published public var snapshot = SyncTelemetrySnapshot()

    private var pendingDispatchUptime: TimeInterval?
    private var pendingDispatchLineID: Int?
    private var pendingDispatchSchedulerErrorMs: Double = 0

    private static let eventTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        return df
    }()

    private init() {}

    public func updateSchedulerCount(_ count: Int) {
        snapshot.activeSchedulerCount = count
    }

    public func logSyncEvent(_ message: String) {
        let entry = "\(Self.eventTimeFormatter.string(from: Date())) \(message)"
        snapshot.recentEvents.insert(entry, at: 0)
        if snapshot.recentEvents.count > 25 {
            snapshot.recentEvents.removeLast(snapshot.recentEvents.count - 25)
        }
        DiagnosticLogger.shared.log("Sync", message)
    }

    public func recordClockUpdate(
        provider: MusicPlatform?,
        trackIdentity: String,
        state: PlaybackState,
        playbackRate: Double,
        reportedPosition: TimeInterval,
        estimatedPosition: TimeInterval,
        driftSeconds: TimeInterval,
        lastProviderUpdateAt: Date? = nil
    ) {
        snapshot.activeProvider = provider?.displayName ?? "None"
        snapshot.trackIdentity = trackIdentity.isEmpty ? "None" : trackIdentity
        snapshot.playbackState = state.rawValue.capitalized
        snapshot.playbackRate = playbackRate
        snapshot.reportedPosition = reportedPosition
        snapshot.estimatedPosition = estimatedPosition
        snapshot.lastClockDriftMs = driftSeconds * 1000.0
        if let lastProviderUpdateAt {
            snapshot.lastProviderUpdateAt = lastProviderUpdateAt
        }
    }

    public func recordSchedulerDispatch(
        trackSessionID: Int = 0,
        isClockReliable: Bool = true,
        activeSchedulerCount: Int = 0,
        syncMode: String,
        fetchStatus: String,
        matchedSourceSummary: String = "None",
        durationDeltaSeconds: TimeInterval? = nil,
        timestampPrecisionNote: String = "-",
        estimatedPosition: TimeInterval,
        activeLine: LyricLine?,
        nextLine: LyricLine?,
        schedulerLatencySeconds: TimeInterval?,
        dispatchUptime: TimeInterval
    ) {
        snapshot.trackSessionID = trackSessionID
        snapshot.isClockReliable = isClockReliable
        snapshot.activeSchedulerCount = activeSchedulerCount
        snapshot.syncMode = syncMode
        snapshot.lyricFetchStatus = fetchStatus
        snapshot.matchedSourceSummary = matchedSourceSummary
        snapshot.durationDeltaSeconds = durationDeltaSeconds
        snapshot.timestampPrecisionNote = timestampPrecisionNote
        snapshot.estimatedPosition = estimatedPosition
        snapshot.activeLyricTimestamp = activeLine?.startTime
        snapshot.nextLyricTimestamp = nextLine?.startTime
        snapshot.lastSchedulerDispatchAt = Date()

        if let schedulerLatencySeconds {
            let ms = schedulerLatencySeconds * 1000.0
            snapshot.lastSchedulerErrorMs = ms
            pendingDispatchSchedulerErrorMs = ms
            if abs(ms) > 60 {
                logSyncEvent(String(format: "Scheduler delta %+.1f ms at %.2fs", ms, estimatedPosition))
            }
        } else {
            pendingDispatchSchedulerErrorMs = 0
        }

        if !isClockReliable {
            snapshot.discrepancyOrigin = "Playback clock untrusted / disconnected"
        } else if let delta = durationDeltaSeconds, abs(delta) > 3.5 {
            snapshot.discrepancyOrigin = "Source duration mismatch (\(String(format: "%+.1fs", delta)))"
        } else if timestampPrecisionNote.contains("Coarse") {
            snapshot.discrepancyOrigin = "Source whole-second LRC rounding"
        } else if abs(snapshot.lastClockDriftMs) > 120 {
            snapshot.discrepancyOrigin = "Player clock drift (\(String(format: "%+.0fms", snapshot.lastClockDriftMs)))"
        } else {
            snapshot.discrepancyOrigin = "Aligned"
        }

        if let activeLine {
            pendingDispatchUptime = dispatchUptime
            pendingDispatchLineID = activeLine.id
        } else {
            pendingDispatchUptime = nil
            pendingDispatchLineID = nil
        }
    }

    public func recordUICommit(forLineID lineID: Int) {
        guard let dispatchUptime = pendingDispatchUptime,
              pendingDispatchLineID == lineID else {
            return
        }
        let uiCommitMs = max(0, (ProcessInfo.processInfo.systemUptime - dispatchUptime) * 1000.0)
        pendingDispatchUptime = nil
        pendingDispatchLineID = nil

        snapshot.lastUICommitLatencyMs = uiCommitMs
        snapshot.lastUICommitAt = Date()
        snapshot.estimatedTotalSyncErrorMs =
            abs(snapshot.lastClockDriftMs) + abs(pendingDispatchSchedulerErrorMs) + uiCommitMs
    }
}

/// Diagnostic status for a music integration provider.
public struct ProviderDiagnostic: Sendable, Equatable {
    public let platform: MusicPlatform
    public let isRunning: Bool
    public let isConnected: Bool
    public let statusDetail: String
    public let lastSuccessfulUpdate: Date?
    public let lastError: String?

    public init(
        platform: MusicPlatform,
        isRunning: Bool,
        isConnected: Bool,
        statusDetail: String,
        lastSuccessfulUpdate: Date? = nil,
        lastError: String? = nil
    ) {
        self.platform = platform
        self.isRunning = isRunning
        self.isConnected = isConnected
        self.statusDetail = statusDetail
        self.lastSuccessfulUpdate = lastSuccessfulUpdate
        self.lastError = lastError
    }
}

/// Common music-player interface implemented separately by each platform provider.
@MainActor
public protocol MusicProvider: AnyObject {
    var platform: MusicPlatform { get }
    var onSnapshotUpdate: ((PlayerSnapshot) -> Void)? { get set }

    func startMonitoring()
    func stopMonitoring()
    func fetchCurrentSnapshot() async -> PlayerSnapshot
    func diagnosticStatus() async -> ProviderDiagnostic

    func togglePlayPause() async
    func nextTrack() async
    func previousTrack() async
    func seek(to position: TimeInterval) async
}
