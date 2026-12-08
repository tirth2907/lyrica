import SwiftUI

/// Identifies whether a rhythmic pulse came from a real synced musical cue or the restrained fallback cadence.
public enum BeatPulseSource: String, Equatable, Sendable {
    case syncedLine
    case syncedWord
    case fallbackCadence
}

/// Shared synchronized beat/onset event consumed simultaneously by the Liquid Glass clock and LED border.
public struct BeatPulseEvent: Equatable, Sendable {
    public let generation: Int
    /// Normalized beat strength in 0...1.
    public let intensity: Double
    public let source: BeatPulseSource
    /// Deterministic wave direction (+1 or -1) for organic fluid motion.
    public let direction: Double
    public let timestamp: Date

    public static let zero = BeatPulseEvent(
        generation: 0,
        intensity: 0,
        source: .fallbackCadence,
        direction: 1.0,
        timestamp: .distantPast
    )
}

/// Immutable music-reactivity pulse state shared across the Top Status Bar and LED edge border.
/// Derived deterministically from active playback state and lyric/phrase cadence (zero random timers).
public struct MusicReactivitySnapshot: Equatable, Sendable {
    /// Instantaneous pulse envelope in 0...1 that peaks briefly on phrase/word transitions and decays smoothly.
    public let pulse: Double
    /// Steady ambient energy level in 0...1 (higher while playing, calm when paused/stopped).
    public let ambientLevel: Double
    /// Monotonically increasing pulse counter to drive crisp one-shot glass ripple sweeps.
    public let pulseGeneration: Int

    public static let calm = MusicReactivitySnapshot(pulse: 0, ambientLevel: 0.15, pulseGeneration: 0)
}

/// Centralized motion & spring curves plus unified music-reactivity state.
@MainActor
public final class AnimationController: ObservableObject {
    public static let shared = AnimationController()

    @Published public private(set) var reactivity = MusicReactivitySnapshot.calm

    private var lastLineIndex: Int?
    private var lastWordIndex: Int?
    private var lastBeatBucket: Int = -1
    private var lastPulseDate: Date = .distantPast
    private var generationCounter: Int = 0

    private init() {}

    public func lineTransitionSpring(intensity: Double) -> Animation {
        let clamped = max(0.1, min(1.0, intensity))
        return .spring(response: 0.56 - clamped * 0.14, dampingFraction: 0.84)
    }

    public func islandEntranceSpring(intensity: Double) -> Animation {
        let clamped = max(0.1, min(1.0, intensity))
        return .spring(response: 0.62 - clamped * 0.12, dampingFraction: 0.82)
    }

    public func buttonPressSpring() -> Animation {
        .spring(response: 0.24, dampingFraction: 0.72)
    }

    /// Evaluates reactivity at the current frame without allocating extra timers.
    /// Triggers a smooth decaying pulse on lyric/word transitions or playback cadence when playing.
    public func evaluateReactivity(
        playbackState: PlaybackState,
        position: TimeInterval,
        syncState: LyricsSyncState,
        animationIntensity: Double,
        at now: Date = Date()
    ) -> MusicReactivitySnapshot {
        guard playbackState == .playing, animationIntensity > 0.02 else {
            return MusicReactivitySnapshot(
                pulse: 0,
                ambientLevel: 0.12,
                pulseGeneration: generationCounter
            )
        }

        // Detect real musical onset from synced line/word changes, or 0.5s playback cadence fallback when unsynced
        let lineChanged = syncState.activeLineIndex != nil && syncState.activeLineIndex != lastLineIndex
        let wordChanged = syncState.activeWordIndex != nil && syncState.activeWordIndex != lastWordIndex
        let beatBucket = Int((position * 1.6).rounded(.down)) // ~96 BPM phrase pulse when no word cues exist
        let cadenceChanged = syncState.activeLineIndex == nil && beatBucket != lastBeatBucket && position > 0.1

        if lineChanged || wordChanged || cadenceChanged {
            if now.timeIntervalSince(lastPulseDate) >= 0.28 {
                lastPulseDate = now
                generationCounter += 1
            }
        }

        lastLineIndex = syncState.activeLineIndex
        lastWordIndex = syncState.activeWordIndex
        lastBeatBucket = beatBucket

        let elapsed = max(0, now.timeIntervalSince(lastPulseDate))
        // Smooth exponential decay over ~0.42s, remaining completely stable between pulses
        let rawDecay = elapsed < 0.55 ? exp(-elapsed * 7.2) : 0.0
        let scaledPulse = min(1.0, max(0.0, rawDecay * animationIntensity))

        return MusicReactivitySnapshot(
            pulse: scaledPulse,
            ambientLevel: 0.35 + 0.30 * animationIntensity,
            pulseGeneration: generationCounter
        )
    }

    public func resetReactivity() {
        lastLineIndex = nil
        lastWordIndex = nil
        lastBeatBucket = -1
        lastPulseDate = .distantPast
    }

    /// Computes the next synchronized beat event from real lyric/word cues or the restrained instrumental/unsynced fallback.
    /// Enforces cooldown gating so closely spaced transitions never cause overlapping chaotic jitter.
    public func nextBeatEvent(
        current: BeatPulseEvent,
        playbackState: PlaybackState,
        position: TimeInterval,
        syncState: LyricsSyncState,
        hasSyncedLyrics: Bool,
        previousLineIndex: Int?,
        previousWordIndex: Int?,
        animationIntensity: Double,
        at now: Date = Date()
    ) -> BeatPulseEvent? {
        guard playbackState == .playing, animationIntensity > 0.02 else {
            return nil
        }

        let elapsed = current.timestamp == .distantPast
            ? TimeInterval.greatestFiniteMagnitude
            : max(0, now.timeIntervalSince(current.timestamp))
        let intensityScale = max(0.25, min(1.0, animationIntensity))
        let nextGeneration = current.generation + 1
        let nextDirection: Double = (nextGeneration % 2 == 0) ? 1.0 : -1.0

        // 1. Synced lyric line transition (primary musical phrase onset)
        if let activeLine = syncState.activeLineIndex, activeLine != previousLineIndex {
            guard elapsed >= 0.36 else { return nil }
            let rawStrength: Double
            if current.timestamp == .distantPast {
                rawStrength = 0.72
            } else if elapsed < 1.35 {
                rawStrength = 0.90
            } else if elapsed <= 3.2 {
                rawStrength = 0.72
            } else {
                rawStrength = 0.56
            }
            return BeatPulseEvent(
                generation: nextGeneration,
                intensity: min(1.0, rawStrength * intensityScale),
                source: .syncedLine,
                direction: nextDirection,
                timestamp: now
            )
        }

        // 2. Enhanced word-level onset for fast vocal subdivisions (strictly rate-limited)
        if let activeWord = syncState.activeWordIndex, activeWord != previousWordIndex {
            guard elapsed >= 0.42 else { return nil }
            return BeatPulseEvent(
                generation: nextGeneration,
                intensity: min(1.0, 0.58 * intensityScale),
                source: .syncedWord,
                direction: nextDirection,
                timestamp: now
            )
        }

        // 3. Explicit restrained fallback when real beat cues are unavailable
        // (instrumental tracks, intros, interludes, unsynced tracks, or >2.8s held phrases)
        let inQuietOrUnsyncedPhase = !hasSyncedLyrics
            || syncState.activeLineIndex == nil
            || syncState.isInIntro
            || syncState.isInstrumentalGap
        let fallbackInterval: TimeInterval = inQuietOrUnsyncedPhase ? 1.35 : 2.80

        if elapsed >= fallbackInterval && (position > 0.05 || !hasSyncedLyrics) {
            let fallbackStrength = inQuietOrUnsyncedPhase ? 0.34 : 0.28
            return BeatPulseEvent(
                generation: nextGeneration,
                intensity: min(1.0, fallbackStrength * intensityScale),
                source: .fallbackCadence,
                direction: nextDirection,
                timestamp: now
            )
        }

        return nil
    }
}
