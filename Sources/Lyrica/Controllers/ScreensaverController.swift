import AppKit
import Combine
import SwiftUI

/// Manages the dedicated immersive screensaver overlay windows across all displays,
/// intelligent activation scheduling, HID idle checks, and exit event monitors.
@MainActor
public final class ScreensaverController: ObservableObject {
    @Published public private(set) var isActive: Bool = false

    private let musicService: MusicDetectionService
    private let lyricsService: LyricsRetrievalService
    private let artworkService: AlbumArtworkService
    private let settings: SettingsManager
    private let playbackCoordinator: LyricsPlaybackCoordinator

    private var overlayWindows: [NSWindow] = []
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var evaluationTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    private var playbackEligibleSince: Date?
    private var lastDismissedAt: Date = .distantPast
    private var activationMouseOrigin: NSPoint = .zero
    private var isInteractingWithControls: Bool = false
    private var lastLoadedTrackKey: String = ""
    private var lastLoadedSessionID: Int = -1
    private var lyricsLoadTask: Task<Void, Never>?

    public init(
        musicService: MusicDetectionService,
        lyricsService: LyricsRetrievalService,
        artworkService: AlbumArtworkService,
        settings: SettingsManager,
        playbackCoordinator: LyricsPlaybackCoordinator
    ) {
        self.musicService = musicService
        self.lyricsService = lyricsService
        self.artworkService = artworkService
        self.settings = settings
        self.playbackCoordinator = playbackCoordinator

        bindTrackUpdates()
        startActivationLoop()
    }

    deinit {
        evaluationTask?.cancel()
        lyricsLoadTask?.cancel()
    }

    // MARK: - Track Synchronization

    private func bindTrackUpdates() {
        // Observe coherent post-reconciliation updates synchronously on @MainActor
        musicService.stateDidReconcile
            .sink { [weak self] _ in
                guard let self else { return }
                if self.musicService.playbackState != .playing {
                    self.playbackEligibleSince = nil
                } else if self.playbackEligibleSince == nil {
                    self.playbackEligibleSince = Date()
                }
                self.handleTrackChange(self.musicService.currentTrack)
            }
            .store(in: &cancellables)
    }

    private func handleTrackChange(_ track: TrackMetadata?) {
        guard let track else {
            lyricsLoadTask?.cancel()
            lyricsLoadTask = nil
            lastLoadedTrackKey = ""
            lastLoadedSessionID = musicService.trackSessionID
            artworkService.loadArtwork(for: nil)
            lyricsService.clearCurrentLyrics()
            playbackEligibleSince = nil
            return
        }

        // Prioritize artwork load/upgrade synchronously on the current track frame
        artworkService.loadArtwork(for: track)

        let sessionID = musicService.trackSessionID
        guard track.identityKey != lastLoadedTrackKey || sessionID != lastLoadedSessionID else {
            return
        }
        lastLoadedTrackKey = track.identityKey
        lastLoadedSessionID = sessionID

        lyricsLoadTask?.cancel()
        lyricsService.prepareForTrackTransition(for: track)

        lyricsLoadTask = Task { [weak self] in
            guard let self else { return }
            let embeddedProvider: (() async -> String?)? = track.platform == .appleMusic
                ? { [weak self] in await self?.musicService.appleMusicProvider.fetchEmbeddedLyricsIfAny() }
                : nil
            _ = await self.lyricsService.loadLyrics(for: track, embeddedFallbackProvider: embeddedProvider)
        }
    }

    // MARK: - Automatic Activation Loop

    private func startActivationLoop() {
        evaluationTask?.cancel()
        evaluationTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self?.evaluateActivationRules()
            }
        }
    }

    private func evaluateActivationRules() {
        guard !isActive else { return }
        guard settings.automaticActivation else { return }
        guard musicService.playbackState == .playing, musicService.currentTrack != nil else {
            playbackEligibleSince = nil
            return
        }

        let now = Date()
        if playbackEligibleSince == nil {
            playbackEligibleSince = now
        }

        // Prevent immediate re-activation right after user dismissed the screensaver.
        if settings.preventActivationWhileActive && now.timeIntervalSince(lastDismissedAt) < 12.0 {
            return
        }

        // Require playback delay to elapse.
        let playingElapsed = now.timeIntervalSince(playbackEligibleSince ?? now)
        guard playingElapsed >= settings.activationDelaySeconds else {
            return
        }

        // Require genuine macOS HID idle time when enabled.
        if settings.activateOnlyWhenIdle {
            let idle = SystemIdleService.systemIdleSeconds()
            guard idle >= settings.idleThresholdSeconds else {
                return
            }
        } else if settings.preventActivationWhileActive {
            // Even when full idle mode is off, require at least 2.5s of no active typing/clicking
            // so it never interrupts someone mid-keystroke.
            let idle = SystemIdleService.systemIdleSeconds()
            guard idle >= 2.5 else {
                return
            }
        }

        presentScreensaver()
    }

    // MARK: - Public Presentation Controls

    public func activateManually() {
        if let track = musicService.currentTrack {
            handleTrackChange(track)
        }
        presentScreensaver()
    }

    public func toggleManual() {
        if isActive {
            dismiss(userInitiated: true)
        } else {
            activateManually()
        }
    }

    public func presentScreensaver() {
        guard !isActive else { return }
        isActive = true
        isInteractingWithControls = false
        activationMouseOrigin = NSEvent.mouseLocation

        let screens = NSScreen.screens
        let primaryScreen = NSScreen.main ?? screens.first

        var newWindows: [NSWindow] = []

        for screen in screens {
            let isPrimary = (screen == primaryScreen)
            let window = createOverlayWindow(for: screen, isPrimary: isPrimary)
            window.alphaValue = 0
            window.orderFrontRegardless()
            if isPrimary {
                window.makeKeyAndOrderFront(nil)
            }
            newWindows.append(window)
        }

        overlayWindows = newWindows

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.55
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for window in newWindows {
                window.animator().alphaValue = 1.0
            }
        }

        installExitMonitors()
    }

    public func dismiss(userInitiated: Bool = true) {
        guard isActive else { return }
        isActive = false
        isInteractingWithControls = false
        if userInitiated {
            lastDismissedAt = Date()
        }

        removeExitMonitors()

        let windowsToClose = overlayWindows
        overlayWindows = []

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.32
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            for window in windowsToClose {
                window.animator().alphaValue = 0.0
            }
        }, completionHandler: {
            Task { @MainActor in
                for window in windowsToClose {
                    window.orderOut(nil)
                    window.close()
                }
            }
        })
    }

    // MARK: - Window Construction

    private func createOverlayWindow(for screen: NSScreen, isPrimary: Bool) -> NSWindow {
        let window = ScreensaverOverlayWindow(
            contentRect: screen.frame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.acceptsMouseMovedEvents = true
        window.isReleasedWhenClosed = false

        let rootView: AnyView
        if isPrimary {
            rootView = AnyView(
                ScreensaverView(
                    musicService: musicService,
                    lyricsService: lyricsService,
                    artworkService: artworkService,
                    settings: settings,
                    playbackCoordinator: playbackCoordinator,
                    topSafeInset: screen.safeAreaInsets.top,
                    onControlInteractionChanged: { [weak self] interacting in
                        self?.isInteractingWithControls = interacting
                    },
                    onDismissRequested: { [weak self] in
                        self?.dismiss(userInitiated: true)
                    }
                )
            )
        } else {
            rootView = AnyView(
                SecondaryScreensaverView(
                    artworkService: artworkService,
                    settings: settings,
                    playbackState: musicService.playbackState
                )
            )
        }

        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = CGRect(origin: .zero, size: screen.frame.size)
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting
        return window
    }

    // MARK: - Exit Event Monitoring (Escape key only)

    private func installExitMonitors() {
        removeExitMonitors()

        // Stationary screensaver remains open on mouse moves and screen clicks;
        // Escape (keyCode 53) is the explicit exit trigger.
        let mask: NSEvent.EventTypeMask = [.keyDown]

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self else { return event }
            if self.shouldDismiss(for: event) {
                self.dismiss(userInitiated: true)
                return nil
            }
            return event
        }

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.shouldDismiss(for: event) {
                    self.dismiss(userInitiated: true)
                }
            }
        }
    }

    private func removeExitMonitors() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
    }

    private func shouldDismiss(for event: NSEvent) -> Bool {
        guard isActive else { return false }
        return event.type == .keyDown && event.keyCode == 53
    }

    private func isPointerInsideIslandRegion() -> Bool {
        guard settings.floatingIslandVisible,
              let screen = NSScreen.main ?? NSScreen.screens.first else {
            return false
        }
        let loc = NSEvent.mouseLocation
        let frame = screen.frame
        let islandZone = CGRect(
            x: frame.minX + 16,
            y: frame.midY - 230,
            width: 310,
            height: 460
        )
        return islandZone.contains(loc)
    }
}

private final class ScreensaverOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
