import AppKit
import SwiftUI

/// Owns shared long-lived services so monitoring starts immediately at app launch.
@MainActor
final class AppCoordinator: ObservableObject {
    static let shared = AppCoordinator()

    let settings = SettingsManager.shared
    let musicService: MusicDetectionService
    let lyricsService = LyricsRetrievalService()
    let artworkService = AlbumArtworkService()
    let playbackCoordinator: LyricsPlaybackCoordinator
    let screensaverController: ScreensaverController

    private var mainWindow: NSWindow?

    private init() {
        let music = MusicDetectionService(settings: settings)
        let coordinator = LyricsPlaybackCoordinator(
            musicService: music,
            lyricsService: lyricsService,
            settings: settings
        )
        self.musicService = music
        self.playbackCoordinator = coordinator
        self.screensaverController = ScreensaverController(
            musicService: music,
            lyricsService: lyricsService,
            artworkService: artworkService,
            settings: settings,
            playbackCoordinator: coordinator
        )
    }

    func start() {
        NetworkMonitor.shared.onReconnect = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.lyricsService.retryActiveTrackIfNeeded()
                self.artworkService.retryIfMissing()
            }
        }
        NetworkMonitor.shared.start()
        musicService.start()
        showMainWindow()
    }

    func stop() {
        screensaverController.dismiss(userInitiated: false)
        musicService.stop()
        NetworkMonitor.shared.stop()
    }

    func showMainWindow(tab: SettingsTab? = nil) {
        if let window = mainWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if let tab {
                NotificationCenter.default.post(name: .lyricaSelectSettingsTab, object: tab)
            }
            return
        }

        let contentView = SettingsView(
            settings: settings,
            musicService: musicService,
            lyricsService: lyricsService,
            artworkService: artworkService,
            screensaverController: screensaverController,
            playbackCoordinator: playbackCoordinator,
            initialTab: tab ?? .catalogue
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 940, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 780, height: 600)
        window.title = "Lyrica"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.center()
        let hostingView = NSHostingView(rootView: contentView)
        hostingView.sizingOptions = []
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        mainWindow = window
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        Task { @MainActor in
            AppCoordinator.shared.start()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in
            AppCoordinator.shared.showMainWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        Task { @MainActor in
            AppCoordinator.shared.stop()
        }
    }
}

@main
struct LyricaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var coordinator = AppCoordinator.shared

    var body: some Scene {
        MenuBarExtra {
            menuContent
        } label: {
            Label("Lyrica", systemImage: coordinator.musicService.playbackState == .playing ? "waveform" : "music.note")
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(
                settings: coordinator.settings,
                musicService: coordinator.musicService,
                lyricsService: coordinator.lyricsService,
                artworkService: coordinator.artworkService,
                screensaverController: coordinator.screensaverController,
                playbackCoordinator: coordinator.playbackCoordinator
            )
        }
    }

    @ViewBuilder
    private var menuContent: some View {
        if let track = coordinator.musicService.currentTrack {
            Text("\(track.title) — \(track.artist.isEmpty ? track.platform.displayName : track.artist)")
                .disabled(true)

            Divider()

            Button(coordinator.musicService.playbackState == .playing ? "Pause" : "Play") {
                Task { await coordinator.musicService.togglePlayPause() }
            }

            Button("Next Track") {
                Task { await coordinator.musicService.nextTrack() }
            }

            Button("Previous Track") {
                Task { await coordinator.musicService.previousTrack() }
            }

            Divider()
        } else {
            Text("No active music detected")
                .disabled(true)
            Divider()
        }

        Menu("Visual Experience") {
            ForEach(LyricsVisualExperience.allCases) { exp in
                Button {
                    coordinator.settings.visualExperience = exp
                } label: {
                    if coordinator.settings.visualExperience == exp {
                        Label("\(exp.catalogueNumber). \(exp.displayName)", systemImage: "checkmark")
                    } else {
                        Text("\(exp.catalogueNumber). \(exp.displayName)")
                    }
                }
            }
        }

        Button("Open Lyrics Catalogue…") {
            coordinator.showMainWindow(tab: .catalogue)
        }

        Button(coordinator.screensaverController.isActive ? "Exit Screensaver" : "Activate Screensaver") {
            coordinator.screensaverController.toggleManual()
        }
        .keyboardShortcut("l", modifiers: [.command, .shift])

        Button("Open Lyrica…") {
            coordinator.showMainWindow()
        }
        .keyboardShortcut(",", modifiers: .command)

        Divider()

        Button("Quit Lyrica") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: .command)
    }
}
