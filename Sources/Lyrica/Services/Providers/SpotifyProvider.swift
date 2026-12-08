import AppKit
import Foundation

/// Detects playback and controls Spotify Desktop using DistributedNotificationCenter and AppleScript.
@MainActor
public final class SpotifyProvider: MusicProvider {
    public let platform: MusicPlatform = .spotify
    public var onSnapshotUpdate: ((PlayerSnapshot) -> Void)?

    private var notificationObserver: NSObjectProtocol?
    private var syncTask: Task<Void, Never>?
    private var lastSnapshot: PlayerSnapshot = .inactive(.spotify)
    private var lastPermissionError: String?
    private var lastSuccessAt: Date?

    public init() {}

    public func startMonitoring() {
        stopMonitoring()

        notificationObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo
            let stateRaw = (info?["Player State"] as? String)?.lowercased() ?? ""
            let name = info?["Name"] as? String ?? ""
            let artist = info?["Artist"] as? String ?? ""
            let album = info?["Album"] as? String ?? ""
            let trackURI = info?["Track ID"] as? String ?? ""
            let duration = info?["Duration"] as? Double ?? 0
            let position = info?["Playback Position"] as? Double

            Task { @MainActor [weak self] in
                self?.ingestNotificationFields(
                    stateRaw: stateRaw,
                    name: name,
                    artist: artist,
                    album: album,
                    trackURI: trackURI,
                    duration: duration,
                    position: position
                )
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

    private func ingestNotificationFields(
        stateRaw: String,
        name: String,
        artist: String,
        album: String,
        trackURI: String,
        duration: Double,
        position: Double?
    ) {
        let state: PlaybackState
        switch stateRaw {
        case "playing": state = .playing
        case "paused": state = .paused
        case "stopped":
            lastSnapshot = .inactive(.spotify)
            onSnapshotUpdate?(lastSnapshot)
            return
        default: return
        }

        guard !name.isEmpty else { return }
        let durationSeconds = duration > 1800 ? duration / 1000.0 : duration
        let effectivePosition = position ?? lastSnapshot.position

        let existingArt = lastSnapshot.track?.id == trackURI ? lastSnapshot.track?.artworkURL : nil
        let track = TrackMetadata(
            id: trackURI.isEmpty ? "spotify:\(name):\(artist)" : trackURI,
            title: name,
            artist: artist,
            album: album,
            duration: durationSeconds,
            platform: .spotify,
            artworkURL: existingArt,
            artworkData: nil,
            trackURL: Self.spotifyWebURL(from: trackURI)
        )
        let nowDate = Date()
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let snapshot = PlayerSnapshot(
            platform: .spotify,
            state: state,
            track: track,
            position: effectivePosition,
            playbackRate: 1.0,
            isPositionReliable: true,
            capturedAt: nowDate,
            capturedUptime: nowUptime
        )
        lastSuccessAt = nowDate
        lastSnapshot = snapshot
        onSnapshotUpdate?(snapshot)
    }

    private func refreshAndEmit() async {
        let startUptime = ProcessInfo.processInfo.systemUptime
        let snapshot = await fetchCurrentSnapshot()
        // Never allow a slower AppleScript poll to overwrite a newer notification update
        guard lastSnapshot.capturedUptime <= startUptime || snapshot.capturedUptime >= lastSnapshot.capturedUptime else {
            return
        }
        lastSnapshot = snapshot
        onSnapshotUpdate?(snapshot)
    }

    public func fetchCurrentSnapshot() async -> PlayerSnapshot {
        guard AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: platform.bundleIdentifiers) else {
            lastPermissionError = nil
            return .inactive(.spotify)
        }

        // Read `player position` LAST before return so metadata fetches don't delay capturedUptime.
        let script = """
        tell application "Spotify"
            set st to player state as string
            if st is "stopped" then
                return "STOPPED"
            end if
            set tid to ""
            set tname to ""
            set tartist to ""
            set talbum to ""
            set tdur to 0
            set tartwork to ""
            set tnum to 0
            try
                set t to current track
                try
                    set tid to id of t
                end try
                try
                    set tname to name of t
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
                    set tartwork to artwork url of t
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
            return {st, pos, tid, tname, tartist, talbum, tdur, tartwork, tnum}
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
            DiagnosticLogger.shared.log("Spotify", "AppleScript failed (\(error.code)): \(error.message)", isError: true)
            return .inactive(.spotify)

        case .success(let desc):
            lastPermissionError = nil
            lastSuccessAt = Date()

            if desc.stringValue == "STOPPED" || desc.numberOfItems < 8 {
                return .inactive(.spotify)
            }

            let stateRaw = desc.atIndex(1)?.stringValue ?? "stopped"
            let state: PlaybackState
            switch stateRaw {
            case "playing": state = .playing
            case "paused": state = .paused
            default: return .inactive(.spotify)
            }

            let position = desc.atIndex(2)?.doubleValue ?? 0
            let trackID = desc.atIndex(3)?.stringValue ?? ""
            let title = (desc.atIndex(4)?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let artist = (desc.atIndex(5)?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let album = (desc.atIndex(6)?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // Spotify AppleScript duration is always in milliseconds.
            let rawDurationMs = desc.atIndex(7)?.doubleValue ?? 0
            let durationSeconds = rawDurationMs / 1000.0
            let artworkURLString = desc.atIndex(8)?.stringValue ?? ""
            let trackNumInt = desc.numberOfItems >= 9 ? (desc.atIndex(9)?.int32Value ?? 0) : 0

            guard !title.isEmpty else {
                return .inactive(.spotify)
            }

            let track = TrackMetadata(
                id: trackID.isEmpty ? "spotify:\(title):\(artist)" : trackID,
                title: title,
                artist: artist,
                album: album,
                duration: durationSeconds,
                platform: .spotify,
                artworkURL: URL(string: artworkURLString),
                artworkData: nil,
                trackURL: Self.spotifyWebURL(from: trackID),
                trackNumber: trackNumInt > 0 ? Int(trackNumInt) : nil
            )

            return PlayerSnapshot(
                platform: .spotify,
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

    private static func spotifyWebURL(from uri: String) -> URL? {
        guard uri.hasPrefix("spotify:track:") else { return nil }
        let trackCode = String(uri.dropFirst("spotify:track:".count))
        guard !trackCode.isEmpty else { return nil }
        return URL(string: "https://open.spotify.com/track/\(trackCode)")
    }

    public func diagnosticStatus() async -> ProviderDiagnostic {
        let isRunning = AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: platform.bundleIdentifiers)
        if !isRunning {
            return ProviderDiagnostic(
                platform: .spotify,
                isRunning: false,
                isConnected: true,
                statusDetail: "Spotify.app is not running.",
                lastSuccessfulUpdate: lastSuccessAt,
                lastError: nil
            )
        }
        if let err = lastPermissionError {
            return ProviderDiagnostic(
                platform: .spotify,
                isRunning: true,
                isConnected: false,
                statusDetail: "Automation permission needed: \(err)",
                lastSuccessfulUpdate: lastSuccessAt,
                lastError: err
            )
        }
        return ProviderDiagnostic(
            platform: .spotify,
            isRunning: true,
            isConnected: true,
            statusDetail: lastSnapshot.track.map { "Connected • \($0.title)" } ?? "Connected • Idle",
            lastSuccessfulUpdate: lastSuccessAt,
            lastError: nil
        )
    }

    public func togglePlayPause() async {
        guard AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: platform.bundleIdentifiers) else { return }
        _ = await AppleScriptRunner.shared.execute("tell application \"Spotify\" to playpause")
        await refreshAndEmit()
    }

    public func nextTrack() async {
        guard AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: platform.bundleIdentifiers) else { return }
        _ = await AppleScriptRunner.shared.execute("tell application \"Spotify\" to next track")
        await refreshAndEmit()
    }

    public func previousTrack() async {
        guard AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: platform.bundleIdentifiers) else { return }
        _ = await AppleScriptRunner.shared.execute("tell application \"Spotify\" to previous track")
        await refreshAndEmit()
    }

    public func seek(to position: TimeInterval) async {
        guard AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: platform.bundleIdentifiers) else { return }
        let clamped = max(0, position)
        _ = await AppleScriptRunner.shared.execute("tell application \"Spotify\" to set player position to \(clamped)")
        await refreshAndEmit()
    }
}
