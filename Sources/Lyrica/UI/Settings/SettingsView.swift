import AppKit
import SwiftUI

public enum SettingsTab: String, Hashable, Sendable {
    case catalogue
    case activation
    case visuals
    case integrations
    case diagnostics
}

extension Notification.Name {
    static let lyricaSelectSettingsTab = Notification.Name("lyrica.selectSettingsTab")
}

/// Minimal, native macOS grouped Settings interface with dedicated Lyrics Catalogue gallery.
public struct SettingsView: View {
    @ObservedObject public var settings: SettingsManager
    @ObservedObject public var musicService: MusicDetectionService
    @ObservedObject public var lyricsService: LyricsRetrievalService
    @ObservedObject public var artworkService: AlbumArtworkService
    @ObservedObject public var screensaverController: ScreensaverController
    public let playbackCoordinator: LyricsPlaybackCoordinator?

    @State private var selectedTab: SettingsTab

    public init(
        settings: SettingsManager,
        musicService: MusicDetectionService,
        lyricsService: LyricsRetrievalService,
        artworkService: AlbumArtworkService,
        screensaverController: ScreensaverController,
        playbackCoordinator: LyricsPlaybackCoordinator? = nil,
        initialTab: SettingsTab = .catalogue
    ) {
        self.settings = settings
        self.musicService = musicService
        self.lyricsService = lyricsService
        self.artworkService = artworkService
        self.screensaverController = screensaverController
        self.playbackCoordinator = playbackCoordinator
        self._selectedTab = State(initialValue: initialTab)
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    if let track = musicService.currentTrack {
                        Text(track.title)
                            .font(.headline)
                            .lineLimit(1)
                        Text("\(track.artist.isEmpty ? track.platform.displayName : track.artist) • \(track.platform.displayName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("Lyrica")
                            .font(.headline)
                        Text("Play music on Spotify, Apple Music, or YouTube Music")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(screensaverController.isActive ? "Exit Screensaver" : "Activate Screensaver") {
                    screensaverController.toggleManual()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            if let issue = musicService.diagnostics.first(where: { $0.isRunning && !$0.isConnected && settings.isPlatformEnabled($0.platform) }) {
                Divider()
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(issue.platform.displayName) requires setup")
                            .font(.caption.weight(.semibold))
                        Text(issue.statusDetail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    if issue.platform == .youtubeMusic {
                        Button("Extension") {
                            revealExtensionFolder()
                        }
                        .controlSize(.small)
                    }
                    Button("Setup") {
                        selectedTab = .integrations
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(Color.orange.opacity(0.08))
            }

            Divider()

            TabView(selection: $selectedTab) {
                LyricsCatalogueView(
                    settings: settings,
                    musicService: musicService,
                    lyricsService: lyricsService,
                    artworkService: artworkService,
                    playbackCoordinator: playbackCoordinator
                )
                .tabItem {
                    Label("Catalogue", systemImage: "square.grid.2x2")
                }
                .tag(SettingsTab.catalogue)

                generalTab
                    .tabItem {
                        Label("Activation", systemImage: "sparkles")
                    }
                    .tag(SettingsTab.activation)

                lyricsVisualsTab
                    .tabItem {
                        Label("Visuals & Lyrics", systemImage: "text.quote")
                    }
                    .tag(SettingsTab.visuals)

                integrationsTab
                    .tabItem {
                        Label("Integrations", systemImage: "cable.connector")
                    }
                    .tag(SettingsTab.integrations)

                DiagnosticsView(
                    musicService: musicService,
                    lyricsService: lyricsService,
                    artworkService: artworkService
                )
                .tabItem {
                    Label("Diagnostics", systemImage: "stethoscope")
                }
                .tag(SettingsTab.diagnostics)
            }
        }
        .frame(minWidth: 780, idealWidth: 940, minHeight: 600, idealHeight: 680)
        .preferredColorScheme(settings.appearance.colorScheme)
        .onReceive(NotificationCenter.default.publisher(for: .lyricaSelectSettingsTab)) { note in
            if let tab = note.object as? SettingsTab {
                selectedTab = tab
            }
        }
    }

    // MARK: - Tab 1: Activation & Players

    private var generalTab: some View {
        Form {
            Section("Supported Music Players") {
                ForEach(MusicPlatform.allCases) { platform in
                    Toggle(platform.displayName, isOn: Binding(
                        get: { settings.isPlatformEnabled(platform) },
                        set: { settings.setPlatform(platform, enabled: $0) }
                    ))
                }
            }

            Section("Screensaver Activation") {
                Toggle("Activate automatically when music plays", isOn: $settings.automaticActivation)

                if settings.automaticActivation {
                    HStack {
                        Text("Activation delay")
                        Spacer()
                        Slider(value: $settings.activationDelaySeconds, in: 0...30, step: 1)
                            .frame(width: 180)
                        Text("\(Int(settings.activationDelaySeconds))s")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }

                    Toggle("Activate only when Mac is idle", isOn: $settings.activateOnlyWhenIdle)

                    if settings.activateOnlyWhenIdle {
                        HStack {
                            Text("Idle threshold")
                            Spacer()
                            Slider(value: $settings.idleThresholdSeconds, in: 5...120, step: 5)
                                .frame(width: 180)
                            Text("\(Int(settings.idleThresholdSeconds))s")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .trailing)
                        }
                    }

                    Toggle("Prevent accidental activation while working", isOn: $settings.preventActivationWhileActive)
                }
            }

            Section("Exit & Controls Behaviour") {
                HStack {
                    Text("Exit screensaver")
                    Spacer()
                    Text("Escape key")
                        .foregroundStyle(.secondary)
                }

                Toggle("Keep visible while using music controls", isOn: $settings.keepVisibleDuringControlInteraction)
            }

            Section("System") {
                Toggle("Launch Lyrica at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }
                ))

                if let note = settings.launchAtLoginStatusNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 2: Lyrics & Visuals

    private var lyricsVisualsTab: some View {
        Form {
            Section("Lyrics Presentation") {
                HStack {
                    Picker("Visual experience", selection: $settings.visualExperience) {
                        ForEach(LyricsVisualExperience.allCases) { exp in
                            Text("\(exp.catalogueNumber). \(exp.displayName)").tag(exp)
                        }
                    }

                    Button("Browse Catalogue…") {
                        selectedTab = .catalogue
                    }
                    .controlSize(.small)
                }

                Text(settings.visualExperience.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Word-level synchronization (when available)", isOn: $settings.wordLevelSyncEnabled)
            }

            Section("Screensaver Aesthetics") {
                Toggle("Show Floating Music Island", isOn: $settings.floatingIslandVisible)

                HStack {
                    Text("Background blur")
                    Spacer()
                    Slider(value: $settings.backgroundBlurIntensity, in: 0.2...1.0)
                        .frame(width: 190)
                    Text("\(Int(settings.backgroundBlurIntensity * 100))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }

                HStack {
                    Text("Background brightness")
                    Spacer()
                    Slider(value: $settings.backgroundBrightness, in: 0.25...0.90)
                        .frame(width: 190)
                    Text("\(Int(settings.backgroundBrightness * 100))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }

                HStack {
                    Text("Animation intensity")
                    Spacer()
                    Slider(value: $settings.animationIntensity, in: 0.0...1.0)
                        .frame(width: 190)
                    Text("\(Int(settings.animationIntensity * 100))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }

                Picker("Interface appearance", selection: $settings.appearance) {
                    ForEach(AppAppearancePreference.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
            }

            Section {
                HStack {
                    Button("Reset Defaults") {
                        settings.resetDefaults()
                    }
                    Spacer()
                    Button("Preview Screensaver") {
                        screensaverController.activateManually()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 3: Integrations

    private var integrationsTab: some View {
        Form {
            Section("Live Provider Status") {
                if musicService.diagnostics.isEmpty {
                    Text("Checking music players…")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(musicService.diagnostics, id: \.platform) { diag in
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(diag.isConnected ? (diag.isRunning ? Color.green : Color.secondary.opacity(0.5)) : Color.orange)
                                .frame(width: 9, height: 9)
                                .padding(.top, 5)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(diag.platform.displayName)
                                    .font(.headline)
                                Text(diag.statusDetail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                HStack {
                    Spacer()
                    Button("Refresh Status") {
                        Task { await musicService.refreshAllNow() }
                    }
                }
            }

            Section("YouTube Music Setup (Browser & PWA)") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Option A — Chrome / Brave / Edge Extension (Recommended for Browser & PWA)")
                        .font(.subheadline.weight(.semibold))
                    Text("Load the bundled unpacked extension from Extensions/ytmusic-bridge in chrome://extensions (or brave://extensions) with Developer Mode enabled. This provides instant playback sync and full controls in both browser tabs and YouTube Music PWAs.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("Option B — Native Browser AppleScript")
                        .font(.subheadline.weight(.semibold))
                        .padding(.top, 4)
                    Text("In Chrome/Brave/Safari/Edge, enable View → Developer → Allow JavaScript from Apple Events.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button("Reveal Extension Folder in Finder") {
                        revealExtensionFolder()
                    }
                    .padding(.top, 4)
                }
                .padding(.vertical, 4)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            Task { await musicService.refreshDiagnostics() }
        }
    }

    private func revealExtensionFolder() {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("Extensions/ytmusic-bridge"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Extensions/ytmusic-bridge")
        ].compactMap { $0 }

        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
    }
}
