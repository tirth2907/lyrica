import AppKit
import Foundation

/// Detects playback and controls Apple Music (Music.app) using DistributedNotificationCenter and AppleScript.
@MainActor
public final class AppleMusicProvider: MusicProvider {
    public let platform: MusicPlatform = .appleMusic
    public var onSnapshotUpdate: ((PlayerSnapshot) -> Void)?

    private var notificationObserver: NSObjectProtocol?
    private var syncTask: Task<Void, Never>?
    private var cachedTrackID: String?
    private var cachedArtworkData: Data?
    private var lastSnapshot: PlayerSnapshot = .inactive(.appleMusic)
    private var lastPermissionError: String?
    private var lastSuccessAt: Date?

    public init() {}

    public func startMonitoring() {
        stopMonitoring()

        notificationObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshAndEmit()
            }
        }

        syncTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshAndEmit()
                let isPlaying = self?.lastSnapshot.state == .playing
                let intervalNs: UInt64 = isPlaying ? 1_000_000_000 : 4_500_000_000
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
    }

    public func stopMonitoring() {
        if let observer = notificationObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            notificationObserver = nil
        }
        syncTask?.cancel()
        syncTask = nil
    }

    private func refreshAndEmit() async {
        let snapshot = await fetchCurrentSnapshot()
        lastSnapshot = snapshot
        onSnapshotUpdate?(snapshot)
    }

    public func fetchCurrentSnapshot() async -> PlayerSnapshot {
        guard AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: platform.bundleIdentifiers) else {
            cachedTrackID = nil
            cachedArtworkData = nil
            lastPermissionError = nil
            return .inactive(.appleMusic)
        }

        // Read player position LAST right before returning so metadata IPC never skews `capturedUptime`.
        let script = """
        tell application "Music"
            set st to player state as string
            if st is "stopped" then
                return "STOPPED"
            end if
            set tid to ""
            set tname to ""
            set tartist to ""
            set talbum to ""
            set tdur to 0
            set tgenre to ""
            set tyear to 0
            set tnum to 0
            try
                set t to current track
                try
                    set tname to name of t
                end try
                try
                    set tid to (database ID of t) as string
                end try
                try
                    set tartist to artist of t
                end try
                try
                    set talbum to album of t
                end try
                try
                    set tdur to duration of t
                end try
                try
                    set tgenre to genre of t
                end try
                try
                    set tyear to year of t
                end try
                try
                    set tnum to track number of t
                end try
            on error
                return "STOPPED"
            end try
            set pos to 0
            try
                set pos to player position
            end try
            return {st, pos, tid, tname, tartist, talbum, tdur, tgenre, tyear, tnum}
        end tell
        """

        let beforeUptime = ProcessInfo.processInfo.systemUptime
        let result = await AppleScriptRunner.shared.execute(script)
        let afterUptime = ProcessInfo.processInfo.systemUptime
        let sampleUptime = beforeUptime + (afterUptime - beforeUptime) * 0.75
        let sampleDate = Date().addingTimeInterval(-(afterUptime - sampleUptime))
        switch result {
        case .failure(let error):
            lastPermissionError = error.message
            DiagnosticLogger.shared.log("AppleMusic", "AppleScript failed (\(error.code)): \(error.message)", isError: true)
            return .inactive(.appleMusic)

        case .success(let desc):
            lastPermissionError = nil
            lastSuccessAt = Date()

            if desc.stringValue == "STOPPED" || desc.numberOfItems < 7 {
                return .inactive(.appleMusic)
            }

            let stateRaw = desc.atIndex(1)?.stringValue ?? "stopped"
            let state: PlaybackState
            switch stateRaw {
            case "playing": state = .playing
            case "paused": state = .paused
            default: return .inactive(.appleMusic)
            }

            let position = desc.atIndex(2)?.doubleValue ?? 0
            let rawID = desc.atIndex(3)?.stringValue ?? ""
            let title = (desc.atIndex(4)?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let artist = (desc.atIndex(5)?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let album = (desc.atIndex(6)?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let duration = desc.atIndex(7)?.doubleValue ?? 0
            let genre = desc.numberOfItems >= 8 ? (desc.atIndex(8)?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let yearInt = desc.numberOfItems >= 9 ? (desc.atIndex(9)?.int32Value ?? 0) : 0
            let trackNumInt = desc.numberOfItems >= 10 ? (desc.atIndex(10)?.int32Value ?? 0) : 0

            guard !title.isEmpty else {
                return .inactive(.appleMusic)
            }

            let stableID = rawID.isEmpty ? "\(title)::\(artist)" : rawID
            let trackChanged = (cachedTrackID != stableID)
            if trackChanged {
                cachedTrackID = stableID
                cachedArtworkData = nil
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let artData = await self.fetchArtworkData()
                    guard self.cachedTrackID == stableID, let artData else { return }
                    self.cachedArtworkData = artData
                    // Refresh with artwork without introducing stale position lag
                    await self.refreshAndEmit()
                }
            }

            let track = TrackMetadata(
                id: "applemusic:\(stableID)",
                title: title,
                artist: artist,
                album: album,
                duration: duration,
                platform: .appleMusic,
                artworkURL: nil,
                artworkData: cachedArtworkData,
                trackURL: nil,
                albumID: nil,
                releaseInfo: yearInt > 0 ? String(yearInt) : nil,
                genre: genre.isEmpty ? nil : genre,
                trackNumber: trackNumInt > 0 ? Int(trackNumInt) : nil
            )

            return PlayerSnapshot(
                platform: .appleMusic,
                state: state,
                track: track,
                position: position,
                playbackRate: 1.0,
                isPositionReliable: true,
                capturedAt: sampleDate,
                capturedUptime: sampleUptime
            )
        }
    }

    private func fetchArtworkData() async -> Data? {
        let artworkScript = """
        tell application "Music"
            try
                if (count of artworks of current track) > 0 then
                    return raw data of artwork 1 of current track
                end if
            end try
        end tell
        """
        let result = await AppleScriptRunner.shared.execute(artworkScript)
        if case .success(let desc) = result {
            let data = desc.data
            return data.isEmpty ? nil : data
        }
        return nil
    }

    /// Reads optional user-embedded lyrics stored inside Apple Music's track metadata.
    public func fetchEmbeddedLyricsIfAny() async -> String? {
        guard AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: platform.bundleIdentifiers) else {
            return nil
        }
        let script = """
        tell application "Music"
            try
                return lyrics of current track
            on error
                return ""
            end try
        end tell
        """
        if case .success(let desc) = await AppleScriptRunner.shared.execute(script),
           let lyrics = desc.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !lyrics.isEmpty {
            return lyrics
        }
        return nil
    }

    public func diagnosticStatus() async -> ProviderDiagnostic {
        let isRunning = AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: platform.bundleIdentifiers)
        if !isRunning {
            return ProviderDiagnostic(
                platform: .appleMusic,
                isRunning: false,
                isConnected: true,
                statusDetail: "Music.app is not running.",
                lastSuccessfulUpdate: lastSuccessAt,
                lastError: nil
            )
        }
        if let err = lastPermissionError {
            return ProviderDiagnostic(
                platform: .appleMusic,
                isRunning: true,
                isConnected: false,
                statusDetail: "Automation permission needed: \(err)",
                lastSuccessfulUpdate: lastSuccessAt,
                lastError: err
            )
        }
        return ProviderDiagnostic(
            platform: .appleMusic,
            isRunning: true,
            isConnected: true,
            statusDetail: lastSnapshot.track.map { "Connected • \($0.title)" } ?? "Connected • Idle",
            lastSuccessfulUpdate: lastSuccessAt,
            lastError: nil
        )
    }

    public func togglePlayPause() async {
        guard AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: platform.bundleIdentifiers) else { return }
        _ = await AppleScriptRunner.shared.execute("tell application \"Music\" to playpause")
        await refreshAndEmit()
    }

    public func nextTrack() async {
        guard AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: platform.bundleIdentifiers) else { return }
        _ = await AppleScriptRunner.shared.execute("tell application \"Music\" to next track")
        await refreshAndEmit()
    }

    public func previousTrack() async {
        guard AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: platform.bundleIdentifiers) else { return }
        _ = await AppleScriptRunner.shared.execute("tell application \"Music\" to previous track")
        await refreshAndEmit()
    }

    public func seek(to position: TimeInterval) async {
        guard AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: platform.bundleIdentifiers) else { return }
        let clamped = max(0, position)
        _ = await AppleScriptRunner.shared.execute("tell application \"Music\" to set player position to \(clamped)")
        await refreshAndEmit()
    }
}
