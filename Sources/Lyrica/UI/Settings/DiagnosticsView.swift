import AppKit
import SwiftUI

/// Developer Diagnostics panel showing end-to-end detection, enrichment, artwork, lyrics, sync, and live logs.
public struct DiagnosticsView: View {
    @ObservedObject public var musicService: MusicDetectionService
    @ObservedObject public var lyricsService: LyricsRetrievalService
    @ObservedObject public var artworkService: AlbumArtworkService
    @ObservedObject public var networkMonitor: NetworkMonitor
    @ObservedObject public var logger: DiagnosticLogger
    @ObservedObject public var syncTracker: SyncDiagnosticsTracker

    public init(
        musicService: MusicDetectionService,
        lyricsService: LyricsRetrievalService,
        artworkService: AlbumArtworkService,
        networkMonitor: NetworkMonitor = .shared,
        logger: DiagnosticLogger = .shared,
        syncTracker: SyncDiagnosticsTracker = .shared
    ) {
        self.musicService = musicService
        self.lyricsService = lyricsService
        self.artworkService = artworkService
        self.networkMonitor = networkMonitor
        self.logger = logger
        self.syncTracker = syncTracker
    }

    public var body: some View {
        Form {
            Section("Pipeline Summary") {
                LabeledRow("Active Provider", musicService.activePlatform?.displayName ?? "None")
                LabeledRow("Connection", networkMonitor.isConnected ? "Online" : "Offline")
                LabeledRow("Playback State", musicService.playbackState.rawValue.capitalized)
                LabeledRow("Detected Track", musicService.currentTrack.map { "\($0.title) — \($0.artist)" } ?? "None")
                LabeledRow("Metadata Enrichment", musicService.enrichmentService.lastStatus)
                LabeledRow("Album Artwork", artworkService.retrievalStatus)
                LabeledRow("Lyrics Provider", lyricsService.activeProviderName)
                LabeledRow("Lyrics Matching", lyricsService.matchStatus)
                LabeledRow("Playback Sync", musicService.syncStatusNote)
                LabeledRow("Last Update", musicService.lastUpdateAt.map { Self.timeFormatter.string(from: $0) } ?? "-")
            }

            Section("Synchronization Monitor (Dev Only)") {
                let s = syncTracker.snapshot
                LabeledRow("Active Provider", s.activeProvider)
                LabeledRow("Track & Session", "#\(s.trackSessionID) • \(s.trackIdentity)")
                LabeledRow("Matched Lyrics", s.matchedSourceSummary)
                LabeledRow("Sync Mode", s.syncMode)
                LabeledRow("Clock Reliable", s.isClockReliable ? "Trusted (Authoritative)" : "Untrusted (Lyrics Halted)")
                LabeledRow("Active Schedulers", "\(s.activeSchedulerCount)")
                LabeledRow("Timestamp Precision", s.timestampPrecisionNote)
                LabeledRow("Discrepancy Origin", s.discrepancyOrigin)
                if let dDelta = s.durationDeltaSeconds {
                    LabeledRow("Track/LRC Duration Delta", String(format: "%+.2fs", dDelta))
                }
                LabeledRow("Playback Rate", String(format: "%.2fx (%@)", s.playbackRate, s.playbackState))
                LabeledRow("Provider Position", String(format: "%.3fs", s.reportedPosition))
                LabeledRow("Authoritative Clock", String(format: "%.3fs", s.estimatedPosition))
                LabeledRow("Active Lyric Time", s.activeLyricTimestamp.map { String(format: "%.3fs", $0) } ?? "-")
                LabeledRow("Next Lyric Time", s.nextLyricTimestamp.map { String(format: "%.3fs", $0) } ?? "-")
                LabeledRow("Scheduler Delta", String(format: "%+.1f ms", s.lastSchedulerErrorMs))
                LabeledRow("UI Commit Latency", String(format: "%.1f ms", s.lastUICommitLatencyMs))
                LabeledRow("Clock Drift Delta", String(format: "%+.1f ms", s.lastClockDriftMs))
                LabeledRow("Est. Total Sync Error", String(format: "%.1f ms", s.estimatedTotalSyncErrorMs))
                LabeledRow("Last Provider Update", s.lastProviderUpdateAt.map { Self.preciseTimeFormatter.string(from: $0) } ?? "-")
                LabeledRow("Scheduler Dispatch", s.lastSchedulerDispatchAt.map { Self.preciseTimeFormatter.string(from: $0) } ?? "-")
                LabeledRow("UI Commit Time", s.lastUICommitAt.map { Self.preciseTimeFormatter.string(from: $0) } ?? "-")

                if !s.recentEvents.isEmpty {
                    ForEach(s.recentEvents.prefix(8), id: \.self) { evt in
                        Text(evt)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Active Errors") {
                let errors = collectErrors()
                if errors.isEmpty {
                    Text("No active errors")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(errors, id: \.self) { err in
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }

            Section("Event Log") {
                HStack {
                    Button("Refresh All") {
                        Task { await musicService.refreshAllNow() }
                    }
                    Button("Retry Metadata & Lyrics") {
                        Task {
                            await lyricsService.retryActiveTrackIfNeeded()
                            artworkService.retryIfMissing()
                        }
                    }
                    Spacer()
                    Button("Copy Log") {
                        copyLogToPasteboard()
                    }
                    Button("Clear") {
                        logger.clear()
                    }
                }

                if logger.events.isEmpty {
                    Text("No events recorded yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(logger.events.prefix(30)) { entry in
                        HStack(alignment: .top, spacing: 8) {
                            Text(Self.timeFormatter.string(from: entry.timestamp))
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text("[\(entry.category)]")
                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                .foregroundStyle(entry.isError ? .red : .accentColor)
                            Text(entry.message)
                                .font(.caption2)
                                .foregroundStyle(entry.isError ? .red : .primary)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func collectErrors() -> [String] {
        var list: [String] = []
        for diag in musicService.diagnostics where !diag.isConnected {
            list.append("\(diag.platform.displayName): \(diag.lastError ?? diag.statusDetail)")
        }
        if let err = musicService.enrichmentService.lastError {
            list.append("Metadata Enrichment: \(err)")
        }
        if let err = artworkService.lastError {
            list.append("Artwork: \(err)")
        }
        if let err = lyricsService.lastError {
            list.append("Lyrics: \(err)")
        }
        return list
    }

    private func copyLogToPasteboard() {
        let lines = logger.events.map {
            "\(Self.timeFormatter.string(from: $0.timestamp)) [\($0.category)] \($0.message)"
        }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines, forType: .string)
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    private static let preciseTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        return df
    }()
}

private struct LabeledRow: View {
    let title: String
    let value: String

    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .textSelection(.enabled)
        }
    }
}
