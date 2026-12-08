import AppKit
import Foundation
import Network

/// Detects and controls YouTube Music across browsers (Chrome, Brave, Safari, Arc, Edge, Vivaldi, Opera)
/// and Chrome/Brave PWAs via:
/// 1) Localhost HTTP bridge (`127.0.0.1:48123`) paired with `Extensions/ytmusic-bridge`
/// 2) Direct Browser AppleScript + JavaScript inspection
/// 3) Official YouTube oEmbed metadata fallback when Browser JS & Extension are not yet enabled
@MainActor
public final class YouTubeMusicProvider: MusicProvider {
    public let platform: MusicPlatform = .youtubeMusic
    public var onSnapshotUpdate: ((PlayerSnapshot) -> Void)?

    private struct BridgePayload: Codable {
        let title: String
        let artist: String
        let album: String?
        let duration: Double
        let position: Double
        let playbackRate: Double?
        let paused: Bool
        let buffering: Bool?
        let sentAtMs: Double?
        let artworkUrl: String?
        let url: String?
    }

    private struct BridgeCommand: Codable {
        let action: String
        let position: Double?
    }

    private struct YouTubeOEmbedResponse: Decodable {
        let title: String?
        let author_name: String?
        let thumbnail_url: String?
    }

    private enum BrowserKind: CaseIterable {
        case chrome
        case brave
        case arc
        case edge
        case vivaldi
        case opera
        case safari

        var bundleID: String {
            switch self {
            case .chrome: return "com.google.Chrome"
            case .brave: return "com.brave.Browser"
            case .arc: return "company.thebrowser.Browser"
            case .edge: return "com.microsoft.edgemac"
            case .vivaldi: return "com.vivaldi.Vivaldi"
            case .opera: return "com.operasoftware.Opera"
            case .safari: return "com.apple.Safari"
            }
        }

        var appName: String {
            switch self {
            case .chrome: return "Google Chrome"
            case .brave: return "Brave Browser"
            case .arc: return "Arc"
            case .edge: return "Microsoft Edge"
            case .vivaldi: return "Vivaldi"
            case .opera: return "Opera"
            case .safari: return "Safari"
            }
        }

        var isSafari: Bool { self == .safari }
    }

    public static let bridgePort: UInt16 = 48123

    private var listener: NWListener?
    private var syncTask: Task<Void, Never>?
    private var lastBridgeHeartbeat: Date = .distantPast
    private var lastBridgeSnapshot: PlayerSnapshot = .inactive(.youtubeMusic)
    private var pendingCommands: [BridgeCommand] = []
    private var lastAppleScriptNote: String?
    private var lastSuccessAt: Date?
    private var activeBrowser: BrowserKind?
    private var lastSnapshot: PlayerSnapshot = .inactive(.youtubeMusic)
    private var oEmbedCache: [String: YouTubeOEmbedResponse] = [:]

    public init() {}

    public func startMonitoring() {
        stopMonitoring()
        startBridgeServer()

        syncTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let now = Date()
                // Hold off AppleScript fallback while the extension bridge is heartbeating cleanly (<= 6s)
                if now.timeIntervalSince(self.lastBridgeHeartbeat) > 6.0 {
                    let snapshot = await self.fetchCurrentSnapshot()
                    self.lastSnapshot = snapshot
                    self.onSnapshotUpdate?(snapshot)
                }
                let isPlaying = self.lastSnapshot.state == .playing
                let intervalNs: UInt64 = isPlaying ? 1_500_000_000 : 4_500_000_000
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
    }

    public func stopMonitoring() {
        syncTask?.cancel()
        syncTask = nil
        listener?.cancel()
        listener = nil
    }

    // MARK: - Local Bridge Server (127.0.0.1:48123)

    private func startBridgeServer() {
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let port = NWEndpoint.Port(rawValue: Self.bridgePort)!
            let listener = try NWListener(using: params, on: port)
            listener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .main)
                Task { @MainActor [weak self] in
                    self?.receiveHTTPRequest(on: connection)
                }
            }
            listener.start(queue: .main)
            self.listener = listener
            DiagnosticLogger.shared.log("YouTubeMusic", "Bridge server listening on 127.0.0.1:\(Self.bridgePort)")
        } catch {
            lastAppleScriptNote = "Bridge server unavailable: \(error.localizedDescription)"
            DiagnosticLogger.shared.log("YouTubeMusic", "Bridge server failed: \(error.localizedDescription)", isError: true)
        }
    }

    private func receiveHTTPRequest(on connection: NWConnection, buffer: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, _ in
            Task { @MainActor [weak self] in
                guard let self else {
                    connection.cancel()
                    return
                }
                var accumulated = buffer
                if let data {
                    accumulated.append(data)
                }

                if let separatorRange = accumulated.range(of: Data("\r\n\r\n".utf8)) {
                    let headerData = accumulated[..<separatorRange.lowerBound]
                    let bodyData = accumulated[separatorRange.upperBound...]
                    let headerText = String(data: headerData, encoding: .utf8) ?? ""
                    let contentLength = Self.parseContentLength(from: headerText)

                    if bodyData.count >= contentLength || isComplete {
                        self.handleHTTPRequest(headerText: headerText, bodyData: Data(bodyData), connection: connection)
                        return
                    }
                } else if isComplete {
                    connection.cancel()
                    return
                }

                if accumulated.count > 262_144 {
                    connection.cancel()
                    return
                }
                self.receiveHTTPRequest(on: connection, buffer: accumulated)
            }
        }
    }

    private static func parseContentLength(from headerText: String) -> Int {
        for line in headerText.components(separatedBy: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let value = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                return Int(value) ?? 0
            }
        }
        return 0
    }

    private func handleHTTPRequest(headerText: String, bodyData: Data, connection: NWConnection) {
        let firstLine = headerText.components(separatedBy: "\r\n").first ?? ""
        let tokens = firstLine.split(separator: " ")
        let method = tokens.first.map(String.init) ?? "GET"
        let path = tokens.dropFirst().first.map(String.init) ?? "/"

        if method == "OPTIONS" {
            sendHTTPResponse(status: "204 No Content", body: "", on: connection)
            return
        }

        if method == "GET" && path == "/ytm/health" {
            sendHTTPResponse(status: "200 OK", body: "{\"status\":\"ok\"}", on: connection)
            return
        }

        if method == "POST" && path == "/ytm/state" {
            if let payload = try? JSONDecoder().decode(BridgePayload.self, from: bodyData) {
                ingestBridgePayload(payload)
                sendHTTPResponse(status: "200 OK", body: "{\"ok\":true}", on: connection)
            } else {
                sendHTTPResponse(status: "400 Bad Request", body: "{\"ok\":false}", on: connection)
            }
            return
        }

        if method == "GET" && path == "/ytm/command" {
            if !pendingCommands.isEmpty {
                let cmd = pendingCommands.removeFirst()
                if let encoded = try? JSONEncoder().encode(cmd),
                   let json = String(data: encoded, encoding: .utf8) {
                    sendHTTPResponse(status: "200 OK", body: json, on: connection)
                    return
                }
            }
            sendHTTPResponse(status: "200 OK", body: "{\"action\":\"none\"}", on: connection)
            return
        }

        sendHTTPResponse(status: "404 Not Found", body: "{\"error\":\"not_found\"}", on: connection)
    }

    private func sendHTTPResponse(status: String, body: String, on connection: NWConnection) {
        let bodyData = Data(body.utf8)
        let headers = """
        HTTP/1.1 \(status)\r
        Content-Type: application/json\r
        Content-Length: \(bodyData.count)\r
        Access-Control-Allow-Origin: *\r
        Access-Control-Allow-Methods: GET, POST, OPTIONS\r
        Access-Control-Allow-Headers: Content-Type\r
        Connection: close\r
        \r

        """
        var responseData = Data(headers.utf8)
        responseData.append(bodyData)
        connection.send(content: responseData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func ingestBridgePayload(_ payload: BridgePayload) {
        let receiveDate = Date()
        let receiveUptime = ProcessInfo.processInfo.systemUptime
        let transitDelay: TimeInterval
        if let sentMs = payload.sentAtMs {
            let delta = receiveDate.timeIntervalSince1970 - (sentMs / 1000.0)
            transitDelay = max(0, min(0.45, delta))
        } else {
            transitDelay = 0
        }
        let sampleDate = receiveDate.addingTimeInterval(-transitDelay)
        let sampleUptime = receiveUptime - transitDelay

        lastBridgeHeartbeat = receiveDate
        lastSuccessAt = receiveDate
        lastAppleScriptNote = nil
        let cleanedArtist = Self.cleanArtist(payload.artist)
        let cleanedTitle = Self.cleanTitle(payload.title)

        guard !cleanedTitle.isEmpty else {
            lastBridgeSnapshot = .inactive(.youtubeMusic)
            lastSnapshot = lastBridgeSnapshot
            onSnapshotUpdate?(lastBridgeSnapshot)
            return
        }

        let trackURL = payload.url.flatMap(URL.init(string:))
        let trackID = Self.extractVideoID(from: trackURL) ?? "ytm:\(cleanedTitle):\(cleanedArtist)"
        let track = TrackMetadata(
            id: trackID,
            title: cleanedTitle,
            artist: cleanedArtist,
            album: (payload.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            duration: payload.duration,
            platform: .youtubeMusic,
            artworkURL: payload.artworkUrl.flatMap(URL.init(string:)),
            artworkData: nil,
            trackURL: trackURL
        )
        let state: PlaybackState
        if payload.paused {
            state = .paused
        } else if payload.buffering == true {
            state = .buffering
        } else {
            state = .playing
        }
        let snapshot = PlayerSnapshot(
            platform: .youtubeMusic,
            state: state,
            track: track,
            position: payload.position,
            playbackRate: payload.playbackRate ?? 1.0,
            isPositionReliable: true,
            capturedAt: sampleDate,
            capturedUptime: sampleUptime
        )
        lastBridgeSnapshot = snapshot
        lastSnapshot = snapshot
        onSnapshotUpdate?(snapshot)
    }

    // MARK: - Snapshot Fetching

    public func fetchCurrentSnapshot() async -> PlayerSnapshot {
        if Date().timeIntervalSince(lastBridgeHeartbeat) <= 6.0 {
            lastAppleScriptNote = nil
            return lastBridgeSnapshot
        }

        lastAppleScriptNote = nil
        for browser in BrowserKind.allCases {
            guard AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: [browser.bundleID]) else {
                continue
            }
            if let snapshot = await queryBrowserViaAppleScript(browser) {
                activeBrowser = browser
                return snapshot
            }
        }

        activeBrowser = nil
        return .inactive(.youtubeMusic)
    }

    private func queryBrowserViaAppleScript(_ browser: BrowserKind) async -> PlayerSnapshot? {
        let js = """
        (() => {
            const v = document.querySelector('video');
            const ms = navigator.mediaSession && navigator.mediaSession.metadata;
            const titleEl = document.querySelector('ytmusic-player-bar .title');
            const bylineEl = document.querySelector('ytmusic-player-bar .byline');
            const title = (titleEl && titleEl.textContent && titleEl.textContent.trim()) || (ms && ms.title) || document.title.replace(/ - YouTube Music$/, '');
            const artist = (ms && ms.artist) || (bylineEl && bylineEl.textContent ? bylineEl.textContent.split('•')[0].trim() : '');
            const album = (ms && ms.album) || '';
            const arts = (ms && ms.artwork) ? ms.artwork : [];
            const artwork = arts.length ? arts[arts.length - 1].src : '';
            if (!title) return JSON.stringify({active:false});
            return JSON.stringify({
                active: true,
                title: title.trim(),
                artist: artist.trim(),
                album: album.trim(),
                duration: v && isFinite(v.duration) ? v.duration : 0,
                position: v && isFinite(v.currentTime) ? v.currentTime : 0,
                playbackRate: v && isFinite(v.playbackRate) && v.playbackRate > 0 ? v.playbackRate : 1.0,
                paused: v ? v.paused : true,
                buffering: v ? (!v.paused && v.readyState < 3) : false,
                artworkUrl: artwork,
                url: window.location.href
            });
        })();
        """
        let escapedJS = js
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")

        let script: String
        if browser.isSafari {
            // Prefer any actively playing YouTube Music tab before falling back to a paused/other tab.
            script = """
            tell application "Safari"
                set fallbackRes to "NO_TAB"
                repeat with w in windows
                    repeat with t in tabs of w
                        set tabURL to (URL of t as string)
                        if tabURL contains "music.youtube.com" then
                            try
                                set res to do JavaScript "\(escapedJS)" in t
                                if res contains "\\"paused\\":false" then
                                    return res
                                end if
                                if fallbackRes is "NO_TAB" or (fallbackRes starts with "NO_JS|" and not (res starts with "NO_JS|")) then
                                    set fallbackRes to res
                                end if
                            on error errMsg
                                if fallbackRes is "NO_TAB" then
                                    set fallbackRes to "NO_JS|" & (name of t as string) & "|" & tabURL & "|" & errMsg
                                end if
                            end try
                        end if
                    end repeat
                end repeat
                return fallbackRes
            end tell
            """
        } else {
            // Prefer any actively playing YouTube Music tab before falling back to a paused/other tab.
            script = """
            tell application "\(browser.appName)"
                set fallbackRes to "NO_TAB"
                repeat with w in windows
                    repeat with t in tabs of w
                        set tabURL to (URL of t as string)
                        if tabURL contains "music.youtube.com" then
                            try
                                set res to execute t javascript "\(escapedJS)"
                                if res contains "\\"paused\\":false" then
                                    return res
                                end if
                                if fallbackRes is "NO_TAB" or (fallbackRes starts with "NO_JS|" and not (res starts with "NO_JS|")) then
                                    set fallbackRes to res
                                end if
                            on error errMsg
                                if fallbackRes is "NO_TAB" then
                                    set fallbackRes to "NO_JS|" & (title of t as string) & "|" & tabURL & "|" & errMsg
                                end if
                            end try
                        end if
                    end repeat
                end repeat
                return fallbackRes
            end tell
            """
        }

        let beforeUptime = ProcessInfo.processInfo.systemUptime
        let result = await AppleScriptRunner.shared.execute(script)
        let afterUptime = ProcessInfo.processInfo.systemUptime
        let sampleUptime = beforeUptime + (afterUptime - beforeUptime) * 0.72
        let sampleDate = Date().addingTimeInterval(-(afterUptime - sampleUptime))
        // If the HTTP bridge pushed fresher state while AppleScript was executing, prefer the bridge state
        if lastBridgeHeartbeat.timeIntervalSince1970 > 0,
           lastBridgeSnapshot.capturedUptime > beforeUptime {
            return lastBridgeSnapshot
        }
        switch result {
        case .failure(let error):
            lastAppleScriptNote = "\(browser.appName): \(error.message)"
            DiagnosticLogger.shared.log("YouTubeMusic", "\(browser.appName) AppleScript failed: \(error.message)", isError: true)
            return nil

        case .success(let desc):
            guard let text = desc.stringValue else { return nil }
            if text == "NO_TAB" { return nil }

            if text.hasPrefix("NO_JS|") {
                let parts = text.components(separatedBy: "|")
                let rawTabTitle = parts.count > 1 ? parts[1] : ""
                let tabURLString = parts.count > 2 ? parts[2] : ""
                let tabURL = URL(string: tabURLString)
                let videoID = Self.extractVideoID(from: tabURL)

                lastAppleScriptNote = "Enable 'Allow JavaScript from Apple Events' in \(browser.appName) (View → Developer) or load the Lyrica Extension for live playback timestamps & controls."

                // Attempt official YouTube oEmbed lookup when tab URL has ?v=VIDEO_ID
                if let videoID,
                   let oembed = await fetchYouTubeOEmbed(videoID: videoID) {
                    let title = Self.cleanTitle(oembed.title ?? rawTabTitle)
                    let artist = Self.cleanArtist(oembed.author_name ?? "")
                    if !title.isEmpty && title != "YouTube Music" {
                        lastSuccessAt = Date()
                        let track = TrackMetadata(
                            id: "ytm:\(videoID)",
                            title: title,
                            artist: artist,
                            album: "",
                            duration: 0,
                            platform: .youtubeMusic,
                            artworkURL: oembed.thumbnail_url.flatMap(URL.init(string:)),
                            trackURL: tabURL
                        )
                        // Position is unreliable without JS or Extension; marked false so UI won't fake timestamps.
                        return PlayerSnapshot(
                            platform: .youtubeMusic,
                            state: .playing,
                            track: track,
                            position: 0,
                            isPositionReliable: false
                        )
                    }
                }

                let cleaned = Self.cleanTitle(rawTabTitle)
                guard !cleaned.isEmpty, cleaned != "YouTube Music" else { return nil }
                let track = TrackMetadata(
                    id: "ytm-title:\(cleaned)",
                    title: cleaned,
                    artist: "",
                    album: "",
                    duration: 0,
                    platform: .youtubeMusic,
                    trackURL: tabURL
                )
                return PlayerSnapshot(
                    platform: .youtubeMusic,
                    state: .playing,
                    track: track,
                    position: 0,
                    isPositionReliable: false
                )
            }

            lastAppleScriptNote = nil
            lastSuccessAt = Date()

            guard let data = text.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (json["active"] as? Bool) == true else {
                return nil
            }

            let rawTitle = (json["title"] as? String) ?? ""
            let rawArtist = (json["artist"] as? String) ?? ""
            let album = (json["album"] as? String) ?? ""
            let duration = (json["duration"] as? Double) ?? 0
            let position = (json["position"] as? Double) ?? 0
            let playbackRate = (json["playbackRate"] as? Double) ?? 1.0
            let paused = (json["paused"] as? Bool) ?? true
            let buffering = (json["buffering"] as? Bool) ?? false
            let artworkUrlString = (json["artworkUrl"] as? String) ?? ""
            let urlString = (json["url"] as? String) ?? ""

            let title = Self.cleanTitle(rawTitle)
            let artist = Self.cleanArtist(rawArtist)
            guard !title.isEmpty, title != "YouTube Music" else { return nil }

            let trackURL = URL(string: urlString)
            let trackID = Self.extractVideoID(from: trackURL) ?? "ytm:\(title):\(artist)"

            let track = TrackMetadata(
                id: trackID,
                title: title,
                artist: artist,
                album: album.trimmingCharacters(in: .whitespacesAndNewlines),
                duration: duration,
                platform: .youtubeMusic,
                artworkURL: URL(string: artworkUrlString),
                artworkData: nil,
                trackURL: trackURL
            )
            let state: PlaybackState
            if paused {
                state = .paused
            } else if buffering {
                state = .buffering
            } else {
                state = .playing
            }
            return PlayerSnapshot(
                platform: .youtubeMusic,
                state: state,
                track: track,
                position: position,
                playbackRate: playbackRate,
                isPositionReliable: true,
                capturedAt: sampleDate,
                capturedUptime: sampleUptime
            )
        }
    }

    private func fetchYouTubeOEmbed(videoID: String) async -> YouTubeOEmbedResponse? {
        if let cached = oEmbedCache[videoID] {
            return cached
        }
        guard let targetURL = URL(string: "https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=\(videoID)&format=json") else {
            return nil
        }
        var request = URLRequest(url: targetURL)
        request.timeoutInterval = 5
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            let decoded = try JSONDecoder().decode(YouTubeOEmbedResponse.self, from: data)
            oEmbedCache[videoID] = decoded
            return decoded
        } catch {
            return nil
        }
    }

    // MARK: - Controls

    public func togglePlayPause() async {
        if Date().timeIntervalSince(lastBridgeHeartbeat) <= 10.0 {
            pendingCommands.append(BridgeCommand(action: "playpause", position: nil))
            return
        }
        await runBrowserJSCommand("""
        (() => {
            const btn = document.querySelector('ytmusic-player-bar #play-pause-button') || document.querySelector('.play-pause-button');
            if (btn) { btn.click(); return; }
            const v = document.querySelector('video');
            if (v) { v.paused ? v.play() : v.pause(); }
        })();
        """)
    }

    public func nextTrack() async {
        if Date().timeIntervalSince(lastBridgeHeartbeat) <= 10.0 {
            pendingCommands.append(BridgeCommand(action: "next", position: nil))
            return
        }
        await runBrowserJSCommand("""
        (() => {
            const btn = document.querySelector('ytmusic-player-bar .next-button');
            if (btn) btn.click();
        })();
        """)
    }

    public func previousTrack() async {
        if Date().timeIntervalSince(lastBridgeHeartbeat) <= 10.0 {
            pendingCommands.append(BridgeCommand(action: "previous", position: nil))
            return
        }
        await runBrowserJSCommand("""
        (() => {
            const btn = document.querySelector('ytmusic-player-bar .previous-button');
            if (btn) btn.click();
        })();
        """)
    }

    public func seek(to position: TimeInterval) async {
        let clamped = max(0, position)
        if Date().timeIntervalSince(lastBridgeHeartbeat) <= 10.0 {
            pendingCommands.append(BridgeCommand(action: "seek", position: clamped))
            return
        }
        await runBrowserJSCommand("""
        (() => {
            const v = document.querySelector('video');
            if (v) v.currentTime = \(clamped);
        })();
        """)
    }

    private func runBrowserJSCommand(_ js: String) async {
        let target = activeBrowser ?? BrowserKind.allCases.first(where: {
            AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: [$0.bundleID])
        })
        guard let browser = target else { return }

        let escapedJS = js
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")

        let script: String
        if browser.isSafari {
            script = """
            tell application "Safari"
                repeat with w in windows
                    repeat with t in tabs of w
                        if (URL of t as string) contains "music.youtube.com" then
                            do JavaScript "\(escapedJS)" in t
                            return
                        end if
                    end repeat
                end repeat
            end tell
            """
        } else {
            script = """
            tell application "\(browser.appName)"
                repeat with w in windows
                    repeat with t in tabs of w
                        if (URL of t as string) contains "music.youtube.com" then
                            execute t javascript "\(escapedJS)"
                            return
                        end if
                    end repeat
                end repeat
            end tell
            """
        }
        _ = await AppleScriptRunner.shared.execute(script)
    }

    public func diagnosticStatus() async -> ProviderDiagnostic {
        let bridgeRecent = Date().timeIntervalSince(lastBridgeHeartbeat) <= 10.0
        if bridgeRecent {
            return ProviderDiagnostic(
                platform: .youtubeMusic,
                isRunning: true,
                isConnected: true,
                statusDetail: lastBridgeSnapshot.track.map { "Extension Bridge • \($0.title)" } ?? "Extension Bridge Connected",
                lastSuccessfulUpdate: lastSuccessAt,
                lastError: nil
            )
        }

        let runningBrowsers = BrowserKind.allCases.filter {
            AppleScriptRunner.isAnyAppRunning(bundleIdentifiers: [$0.bundleID])
        }
        if runningBrowsers.isEmpty {
            return ProviderDiagnostic(
                platform: .youtubeMusic,
                isRunning: false,
                isConnected: true,
                statusDetail: "No supported browser running (Chrome, Brave, Safari, Arc, Edge).",
                lastSuccessfulUpdate: lastSuccessAt,
                lastError: nil
            )
        }

        if let note = lastAppleScriptNote {
            return ProviderDiagnostic(
                platform: .youtubeMusic,
                isRunning: true,
                isConnected: false,
                statusDetail: note,
                lastSuccessfulUpdate: lastSuccessAt,
                lastError: note
            )
        }

        return ProviderDiagnostic(
            platform: .youtubeMusic,
            isRunning: true,
            isConnected: true,
            statusDetail: lastSnapshot.track.map { "Browser • \($0.title)" } ?? "Monitoring \(runningBrowsers.map(\.appName).joined(separator: ", "))",
            lastSuccessfulUpdate: lastSuccessAt,
            lastError: nil
        )
    }

    private static func extractVideoID(from url: URL?) -> String? {
        guard let url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        return components.queryItems?.first(where: { $0.name == "v" })?.value
    }

    private static func cleanArtist(_ artist: String) -> String {
        artist
            .replacingOccurrences(of: " - Topic", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanTitle(_ title: String) -> String {
        title
            .replacingOccurrences(of: " - YouTube Music", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
