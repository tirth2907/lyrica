import Foundation
import ServiceManagement
import SwiftUI

/// Controls how the screensaver responds to user input.
public enum ScreensaverExitBehavior: String, Codable, CaseIterable, Identifiable, Sendable {
    case anyInput = "Mouse Move, Click, or Key"
    case clickOrKey = "Click or Keyboard"
    case escapeOnly = "Escape Key Only"

    public var id: String { rawValue }
}

/// Selectable signature visual experience modes in Lyrica.
public enum LyricsVisualExperience: String, Codable, CaseIterable, Identifiable, Sendable {
    case conversation = "Conversational Chat"
    case constellation = "Constellation of Words"
    case kinetic = "Kinetic Lyrics"

    public var id: String { rawValue }

    public var catalogueNumber: String {
        switch self {
        case .conversation: return "01"
        case .constellation: return "02"
        case .kinetic: return "03"
        }
    }

    public var displayName: String {
        switch self {
        case .conversation: return "Interactive Dialogues"
        case .constellation: return "Celestial Canvas"
        case .kinetic: return "Kinetic Lyrics"
        }
    }

    public var categoryLabel: String {
        switch self {
        case .conversation: return "01 · Dialogue"
        case .constellation: return "02 · Constellation"
        case .kinetic: return "03 · Typography"
        }
    }

    public var subtitle: String {
        switch self {
        case .conversation:
            return "Experience lyrics as an evolving conversation between two people, with alternating messages appearing at the actual moment they are sung."
        case .constellation:
            return "Watch lyrics transform into luminous stars and delicate connections, gradually forming a unique constellation throughout the song."
        case .kinetic:
            return "Experience expressive typography where words fall, float, rotate, expand and disappear in a constantly evolving visual composition."
        }
    }
}

/// Appearance preference for Settings and adaptive glass surfaces.
public enum AppAppearancePreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case system = "System"
    case dark = "Dark"
    case light = "Light"

    public var id: String { rawValue }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

/// Persistent application preferences backed by UserDefaults and SMAppService.
@MainActor
public final class SettingsManager: ObservableObject {
    public static let shared = SettingsManager()

    private enum Keys {
        static let enabledPlatforms = "lyrica.enabledPlatforms"
        static let automaticActivation = "lyrica.automaticActivation"
        static let activateOnlyWhenIdle = "lyrica.activateOnlyWhenIdle"
        static let idleThresholdSeconds = "lyrica.idleThresholdSeconds"
        static let activationDelaySeconds = "lyrica.activationDelaySeconds"
        static let visualExperience = "lyrica.visualExperience"
        static let lyricsAnimationStyle = "lyrica.lyricsAnimationStyle"
        static let wordLevelSyncEnabled = "lyrica.wordLevelSyncEnabled"
        static let floatingIslandVisible = "lyrica.floatingIslandVisible"
        static let backgroundBlurIntensity = "lyrica.backgroundBlurIntensity"
        static let backgroundBrightness = "lyrica.backgroundBrightness"
        static let animationIntensity = "lyrica.animationIntensity"
        static let exitBehavior = "lyrica.exitBehavior"
        static let keepVisibleDuringControlInteraction = "lyrica.keepVisibleDuringControlInteraction"
        static let appearance = "lyrica.appearance"
        static let preventActivationWhileTypingOrFullscreen = "lyrica.preventActivationWhileTypingOrFullscreen"
    }

    private let defaults: UserDefaults
    private var isBootstrapping = true

    @Published public var enabledPlatforms: Set<MusicPlatform> {
        didSet { persistPlatforms() }
    }

    @Published public var automaticActivation: Bool {
        didSet { if !isBootstrapping { defaults.set(automaticActivation, forKey: Keys.automaticActivation) } }
    }

    @Published public var activateOnlyWhenIdle: Bool {
        didSet { if !isBootstrapping { defaults.set(activateOnlyWhenIdle, forKey: Keys.activateOnlyWhenIdle) } }
    }

    @Published public var idleThresholdSeconds: Double {
        didSet { if !isBootstrapping { defaults.set(idleThresholdSeconds, forKey: Keys.idleThresholdSeconds) } }
    }

    @Published public var activationDelaySeconds: Double {
        didSet { if !isBootstrapping { defaults.set(activationDelaySeconds, forKey: Keys.activationDelaySeconds) } }
    }

    @Published public var visualExperience: LyricsVisualExperience {
        didSet {
            if !isBootstrapping {
                defaults.set(visualExperience.rawValue, forKey: Keys.visualExperience)
            }
        }
    }

    @Published public var lyricsAnimationStyle: LyricsAnimationStyle {
        didSet { if !isBootstrapping { defaults.set(lyricsAnimationStyle.rawValue, forKey: Keys.lyricsAnimationStyle) } }
    }

    @Published public var wordLevelSyncEnabled: Bool {
        didSet { if !isBootstrapping { defaults.set(wordLevelSyncEnabled, forKey: Keys.wordLevelSyncEnabled) } }
    }

    @Published public var floatingIslandVisible: Bool {
        didSet { if !isBootstrapping { defaults.set(floatingIslandVisible, forKey: Keys.floatingIslandVisible) } }
    }

    /// Range: 0.2 ... 1.0
    @Published public var backgroundBlurIntensity: Double {
        didSet { if !isBootstrapping { defaults.set(backgroundBlurIntensity, forKey: Keys.backgroundBlurIntensity) } }
    }

    /// Range: 0.25 ... 0.90 (scrim darkness inverse: higher = brighter artwork backdrop)
    @Published public var backgroundBrightness: Double {
        didSet { if !isBootstrapping { defaults.set(backgroundBrightness, forKey: Keys.backgroundBrightness) } }
    }

    /// Range: 0.0 ... 1.0
    @Published public var animationIntensity: Double {
        didSet { if !isBootstrapping { defaults.set(animationIntensity, forKey: Keys.animationIntensity) } }
    }

    @Published public var exitBehavior: ScreensaverExitBehavior {
        didSet { if !isBootstrapping { defaults.set(exitBehavior.rawValue, forKey: Keys.exitBehavior) } }
    }

    @Published public var keepVisibleDuringControlInteraction: Bool {
        didSet { if !isBootstrapping { defaults.set(keepVisibleDuringControlInteraction, forKey: Keys.keepVisibleDuringControlInteraction) } }
    }

    @Published public var preventActivationWhileActive: Bool {
        didSet { if !isBootstrapping { defaults.set(preventActivationWhileActive, forKey: Keys.preventActivationWhileTypingOrFullscreen) } }
    }

    @Published public var appearance: AppAppearancePreference {
        didSet { if !isBootstrapping { defaults.set(appearance.rawValue, forKey: Keys.appearance) } }
    }

    @Published public var launchAtLogin: Bool = false
    @Published public var launchAtLoginStatusNote: String?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let rawPlatforms = defaults.array(forKey: Keys.enabledPlatforms) as? [String] {
            let parsed = Set(rawPlatforms.compactMap(MusicPlatform.init(rawValue:)))
            self.enabledPlatforms = parsed.isEmpty ? Set(MusicPlatform.allCases) : parsed
        } else {
            self.enabledPlatforms = Set(MusicPlatform.allCases)
        }

        self.automaticActivation = defaults.object(forKey: Keys.automaticActivation) as? Bool ?? true
        self.activateOnlyWhenIdle = defaults.object(forKey: Keys.activateOnlyWhenIdle) as? Bool ?? true
        self.idleThresholdSeconds = defaults.object(forKey: Keys.idleThresholdSeconds) as? Double ?? 20.0
        self.activationDelaySeconds = defaults.object(forKey: Keys.activationDelaySeconds) as? Double ?? 3.0

        if let rawExp = defaults.string(forKey: Keys.visualExperience),
           let parsedExp = LyricsVisualExperience(rawValue: rawExp) {
            self.visualExperience = parsedExp
        } else {
            self.visualExperience = .conversation
        }

        if let rawStyle = defaults.string(forKey: Keys.lyricsAnimationStyle),
           let parsedStyle = LyricsAnimationStyle(rawValue: rawStyle) {
            self.lyricsAnimationStyle = parsedStyle
        } else {
            self.lyricsAnimationStyle = .wordHighlight
        }

        self.wordLevelSyncEnabled = defaults.object(forKey: Keys.wordLevelSyncEnabled) as? Bool ?? true
        self.floatingIslandVisible = defaults.object(forKey: Keys.floatingIslandVisible) as? Bool ?? true
        self.backgroundBlurIntensity = defaults.object(forKey: Keys.backgroundBlurIntensity) as? Double ?? 0.42
        self.backgroundBrightness = defaults.object(forKey: Keys.backgroundBrightness) as? Double ?? 0.64
        self.animationIntensity = defaults.object(forKey: Keys.animationIntensity) as? Double ?? 0.75

        if let rawExit = defaults.string(forKey: Keys.exitBehavior),
           let parsedExit = ScreensaverExitBehavior(rawValue: rawExit) {
            self.exitBehavior = parsedExit
        } else {
            self.exitBehavior = .escapeOnly
        }

        self.keepVisibleDuringControlInteraction = defaults.object(forKey: Keys.keepVisibleDuringControlInteraction) as? Bool ?? true
        self.preventActivationWhileActive = defaults.object(forKey: Keys.preventActivationWhileTypingOrFullscreen) as? Bool ?? true

        if let rawAppearance = defaults.string(forKey: Keys.appearance),
           let parsedAppearance = AppAppearancePreference(rawValue: rawAppearance) {
            self.appearance = parsedAppearance
        } else {
            self.appearance = .dark
        }

        self.isBootstrapping = false
        refreshLaunchAtLoginStatus()
    }

    public func isPlatformEnabled(_ platform: MusicPlatform) -> Bool {
        enabledPlatforms.contains(platform)
    }

    public func setPlatform(_ platform: MusicPlatform, enabled: Bool) {
        if enabled {
            enabledPlatforms.insert(platform)
        } else if enabledPlatforms.count > 1 {
            enabledPlatforms.remove(platform)
        }
    }

    private func persistPlatforms() {
        guard !isBootstrapping else { return }
        defaults.set(enabledPlatforms.map(\.rawValue), forKey: Keys.enabledPlatforms)
    }

    public func refreshLaunchAtLoginStatus() {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            launchAtLogin = false
            launchAtLoginStatusNote = "Launch at Login requires running from Lyrica.app."
            return
        }
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled)
        if status == .requiresApproval {
            launchAtLoginStatusNote = "Approve Lyrica in System Settings → General → Login Items."
        } else {
            launchAtLoginStatusNote = nil
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            launchAtLogin = false
            launchAtLoginStatusNote = "Package and run Lyrica.app to register a macOS Login Item."
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshLaunchAtLoginStatus()
        } catch {
            launchAtLoginStatusNote = "Login Item update failed: \(error.localizedDescription)"
            refreshLaunchAtLoginStatus()
        }
    }

    public func resetDefaults() {
        enabledPlatforms = Set(MusicPlatform.allCases)
        automaticActivation = true
        activateOnlyWhenIdle = true
        idleThresholdSeconds = 20.0
        activationDelaySeconds = 3.0
        visualExperience = .conversation
        lyricsAnimationStyle = .wordHighlight
        wordLevelSyncEnabled = true
        floatingIslandVisible = true
        backgroundBlurIntensity = 0.42
        backgroundBrightness = 0.64
        animationIntensity = 0.75
        exitBehavior = .escapeOnly
        keepVisibleDuringControlInteraction = true
        preventActivationWhileActive = true
        appearance = .dark
    }
}
