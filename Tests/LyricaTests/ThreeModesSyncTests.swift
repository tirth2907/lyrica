import CoreGraphics
import Foundation
import Testing
@testable import Lyrica

@Suite("Three Signature Modes — Sync, Celestial, Dialogues, Kinetic, and Stress Verification")
struct ThreeModesSyncTests {
    // MARK: - Fixtures (Slow Ballad, Fast Lyric-Dense Track, Long Instrumental Track)

    private static func makeRepresentativeDocument(kind: String, key: String, wordSynced: Bool = true) -> LyricsDocument {
        switch kind {
        case "slow":
            let specs: [(Double, Double, String)] = [
                (4.0, 9.5, "Quiet water mirrors winter moon"),
                (10.0, 16.0, "Silver shadows breathe across the room"),
                (16.5, 22.0, "Every syllable lingers gently in space"),
                (22.5, 28.5, "Hold the silence till the chords awake")
            ]
            return buildDoc(key: key, title: "Slow Tide", specs: specs, wordSynced: wordSynced)
        case "fast":
            var specs: [(Double, Double, String)] = []
            for i in 0..<24 {
                let s = 1.2 + Double(i) * 1.45
                specs.append((s, s + 1.38, "Rapid pulse \(i) moves straight across every beat"))
            }
            return buildDoc(key: key, title: "Fast Pulse", specs: specs, wordSynced: wordSynced)
        default: // instrumental heavy track
            let specs: [(Double, Double, String)] = [
                (6.0, 10.5, "Opening horizon glows before the break"),
                (10.6, 36.0, "•••"),
                (36.0, 41.0, "Voices return over distant brass"),
                (41.2, 68.0, "•••"),
                (68.0, 73.5, "Final chorus lifts into the night")
            ]
            return buildDoc(key: key, title: "Instrumental Horizon", specs: specs, wordSynced: wordSynced)
        }
    }

    private static func buildDoc(key: String, title: String, specs: [(Double, Double, String)], wordSynced: Bool) -> LyricsDocument {
        let lines: [LyricLine] = specs.enumerated().map { idx, spec in
            if spec.2 == "•••" {
                return LyricLine(id: idx, startTime: spec.0, endTime: spec.1, text: "•••", words: [], isInstrumental: true)
            }
            let tokens = spec.2.split(separator: " ").map(String.init)
            let span = max(0.3, spec.1 - spec.0 - 0.1)
            let step = span / Double(max(1, tokens.count))
            let words: [LyricWord] = wordSynced ? tokens.enumerated().map { wIdx, w in
                let ws = spec.0 + Double(wIdx) * step
                let we = ws + step * 0.85
                return LyricWord(id: wIdx, text: w, startTime: ws, endTime: we)
            } : []
            return LyricLine(id: idx, startTime: spec.0, endTime: spec.1, text: spec.2, words: words, isInstrumental: false)
        }
        return LyricsDocument(
            trackIdentityKey: key,
            title: title,
            artist: "Test Artist",
            lines: lines,
            syncKind: wordSynced ? .wordSynced : .lineSynced,
            source: "TestSuite"
        )
    }

    // MARK: - 1. 60 Parameterized Cross-Mode Synchronization Cases

    @Test("60 cross-mode synchronization timestamps keep Dialogues, Celestial Canvas, and Kinetic Lyrics locked to identical cues",
          arguments: Array(0..<60))
    @MainActor
    func sixtyCrossModeSyncCases(_ caseIndex: Int) async {
        let kinds = ["slow", "fast", "instrumental"]
        let kind = kinds[caseIndex % kinds.count]
        let wordSynced = (caseIndex % 4 != 3)
        let trackID = "sync-case-\(kind)-\(caseIndex)"
        let track = TrackMetadata(id: trackID, title: "Track \(kind) \(caseIndex)", artist: "Test Artist", duration: 90, platform: .spotify)
        let doc = Self.makeRepresentativeDocument(kind: kind, key: track.identityKey, wordSynced: wordSynced)

        let settings = SettingsManager(defaults: UserDefaults(suiteName: "lyrica.60sync.\(UUID().uuidString)")!)
        settings.wordLevelSyncEnabled = wordSynced
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lyrica-60-\(UUID().uuidString)")

        struct FixedDocProvider: LyricsProvider {
            let name = "Fixed"
            let doc: LyricsDocument
            func fetchLyrics(for track: TrackMetadata) async throws -> LyricsDocument? { doc }
        }

        let music = MusicDetectionService(settings: settings)
        let lyrics = LyricsRetrievalService(cacheDirectory: tempDir, providers: [FixedDocProvider(doc: doc)])
        let coordinator = LyricsPlaybackCoordinator(musicService: music, lyricsService: lyrics, settings: settings)

        let firstVocal = doc.lines.first { !$0.isInstrumental }!
        let maxTime = (doc.lines.last?.endTime ?? 40) - 0.5
        let frac = Double((caseIndex * 17) % 100) / 100.0
        let samplePosition = max(0.2, min(maxTime, frac * maxTime))

        music.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .playing, track: track, position: samplePosition, isPositionReliable: true)
        )
        _ = await lyrics.loadLyrics(for: track)
        coordinator.evaluateAndScheduleNext()

        let livePosition = coordinator.currentEvaluationPosition()
        #expect(livePosition >= samplePosition - 0.005)

        let expected = LyricsSynchronizationEngine.evaluate(
            document: doc,
            at: livePosition,
            wordLevelSyncEnabled: wordSynced
        )

        #expect(coordinator.syncState.activeLineIndex == expected.activeLineIndex)
        #expect(coordinator.activeSchedulerCount <= 1)

        if let expectedIdx = expected.activeLineIndex {
            let expectedLine = doc.lines[expectedIdx]
            if expectedLine.isInstrumental {
                #expect(coordinator.conversationEngine.activeMessageID == nil)
                #expect(coordinator.constellationEngine.isInstrumental)
                #expect(coordinator.constellationEngine.stars.allSatisfy { $0.revealSongTime <= livePosition + 0.05 })
                #expect(coordinator.kineticEngine.activeTokenID == nil)
            } else {
                // Zero unsung future lyrics exposed across all 3 engines
                #expect(coordinator.conversationEngine.messages.allSatisfy { $0.line.startTime <= livePosition + 0.05 })
                #expect(coordinator.constellationEngine.activeLine?.id == expectedLine.id)
                #expect(coordinator.constellationEngine.stars.allSatisfy { $0.revealSongTime <= livePosition + 0.05 })
                #expect(coordinator.kineticEngine.activeLineID == expectedLine.id)
                #expect(coordinator.kineticEngine.tokens.allSatisfy { $0.revealSongTime <= livePosition + 0.05 })
            }
        } else {
            // Before first vocal line: zero early reveals
            #expect(livePosition < firstVocal.startTime || doc.lines[0].isInstrumental)
            #expect(coordinator.conversationEngine.messages.isEmpty)
            #expect(coordinator.constellationEngine.stars.isEmpty)
            #expect(coordinator.kineticEngine.tokens.isEmpty)
        }
    }

    // MARK: - 2. 24 Pause/Resume and Forward/Backward Seek Scenarios

    @Test("24 pause, resume, forward seek, and backward seek scenarios across all three modes",
          arguments: Array(0..<24))
    @MainActor
    func twentyFourPauseResumeAndSeekScenarios(_ scenarioIdx: Int) async {
        let track = TrackMetadata(id: "sp:seek:\(scenarioIdx)", title: "Seek Track \(scenarioIdx)", artist: "Artist", duration: 90, platform: .spotify)
        let doc = Self.makeRepresentativeDocument(kind: scenarioIdx % 2 == 0 ? "fast" : "slow", key: track.identityKey, wordSynced: true)
        let settings = SettingsManager(defaults: UserDefaults(suiteName: "lyrica.seek24.\(UUID().uuidString)")!)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lyrica-seek24-\(UUID().uuidString)")
        struct StaticDocProvider: LyricsProvider {
            let name = "StaticSeek"
            let doc: LyricsDocument
            func fetchLyrics(for track: TrackMetadata) async throws -> LyricsDocument? { doc }
        }
        let music = MusicDetectionService(settings: settings)
        let lyrics = LyricsRetrievalService(cacheDirectory: tempDir, providers: [StaticDocProvider(doc: doc)])
        let coord = LyricsPlaybackCoordinator(musicService: music, lyricsService: lyrics, settings: settings)

        let jumpPos = 10.5 + Double(scenarioIdx % 6) * 2.2
        music.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .playing, track: track, position: jumpPos, isPositionReliable: true)
        )
        _ = await lyrics.loadLyrics(for: track)
        coord.evaluateAndScheduleNext()

        // Pause freezes typing indicator & motion clock cleanly
        music.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .paused, track: track, position: jumpPos + 0.05, isPositionReliable: true)
        )
        let motionFrozen1 = coord.currentKineticMotionTime()
        try? await Task.sleep(nanoseconds: 25_000_000)
        let motionFrozen2 = coord.currentKineticMotionTime()
        #expect(abs(motionFrozen1 - motionFrozen2) < 0.001)
        #expect(coord.conversationEngine.typingIndicatorSender == nil)
        #expect(coord.activeSchedulerCount == 0)

        // Forward seek jumps cleanly without replaying skipped messages
        let farTarget = min(doc.lines.last!.startTime + 0.2, jumpPos + 14.0)
        music.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .playing, track: track, position: farTarget, isPositionReliable: true)
        )
        #expect(coord.conversationEngine.messages.count <= 2)
        #expect(coord.kineticEngine.tokens.allSatisfy { $0.revealSongTime <= farTarget + 0.05 })
        #expect(coord.constellationEngine.activeLine != nil)

        // Backward seek reconstructs earlier line cleanly without stale future state
        let backTarget = doc.lines[0].startTime + 0.4
        music.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .playing, track: track, position: backTarget, isPositionReliable: true)
        )
        #expect(coord.conversationEngine.messages.allSatisfy { $0.line.startTime <= backTarget + 0.05 })
        #expect(coord.constellationEngine.activeLine?.id == 0)
        #expect(coord.constellationEngine.stars.allSatisfy { $0.revealSongTime <= backTarget + 0.05 })
        #expect(coord.kineticEngine.tokens.allSatisfy { $0.revealSongTime <= backTarget + 0.05 })
        #expect(coord.kineticEngine.activeLineID == 0)
    }

    // MARK: - 3. 16 Rapid Track Switch & Stale Async Rejection Scenarios

    @Test("16 rapid cross-provider track switches isolate sessions, cancel stale lyrics, and prevent duplicate schedulers",
          arguments: Array(0..<16))
    @MainActor
    func sixteenRapidTrackSwitchScenarios(_ runIdx: Int) async {
        let settings = SettingsManager(defaults: UserDefaults(suiteName: "lyrica.switch16.\(UUID().uuidString)")!)
        let music = MusicDetectionService(settings: settings)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lyrica-sw16-\(UUID().uuidString)")

        actor SlowAwareProvider: LyricsProvider {
            let name = "RaceProvider"
            func fetchLyrics(for track: TrackMetadata) async throws -> LyricsDocument? {
                let isFirst = track.id.contains("stale")
                try? await Task.sleep(nanoseconds: isFirst ? 80_000_000 : 12_000_000)
                return LyricsDocument(
                    trackIdentityKey: track.identityKey,
                    title: track.title,
                    artist: track.artist,
                    lines: [LyricLine(id: 0, startTime: 0.4, endTime: 4.5, text: "Active lyric for \(track.title)")],
                    syncKind: .lineSynced,
                    source: name
                )
            }
        }

        let lyrics = LyricsRetrievalService(cacheDirectory: tempDir, providers: [SlowAwareProvider()])
        let coord = LyricsPlaybackCoordinator(musicService: music, lyricsService: lyrics, settings: settings)

        let staleTrack = TrackMetadata(id: "stale-\(runIdx)", title: "Stale Song \(runIdx)", artist: "Old", duration: 180, platform: .appleMusic)
        let freshTrack = TrackMetadata(id: "fresh-\(runIdx)", title: "Fresh Song \(runIdx)", artist: "New", duration: 200, platform: .spotify)

        music.appleMusicProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .appleMusic, state: .playing, track: staleTrack, position: 1.0, isPositionReliable: true)
        )
        let sess1 = music.trackSessionID
        lyrics.prepareForTrackTransition(for: staleTrack)
        async let oldFetch = lyrics.loadLyrics(for: staleTrack)

        music.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .playing, track: freshTrack, position: 1.2, isPositionReliable: true)
        )
        let sess2 = music.trackSessionID
        lyrics.prepareForTrackTransition(for: freshTrack)
        async let newFetch = lyrics.loadLyrics(for: freshTrack)

        _ = await (oldFetch, newFetch)
        coord.evaluateAndScheduleNext()

        #expect(sess2 > sess1)
        #expect(lyrics.currentLyrics?.trackIdentityKey == freshTrack.identityKey)
        #expect(coord.conversationEngine.messages.last?.line.text == "Active lyric for Fresh Song \(runIdx)")
        #expect(coord.constellationEngine.activeLine?.text == "Active lyric for Fresh Song \(runIdx)")
        #expect(coord.activeSchedulerCount <= 1)
    }

    // MARK: - 4. 15 Long-Session Memory Bounds & Cleanup Scenarios

    @Test("15 long-session stress scenarios bound retained objects and prevent memory leaks across 120-line tracks",
          arguments: Array(0..<15))
    @MainActor
    func fifteenLongSessionBoundsScenarios(_ iteration: Int) async {
        var lines: [LyricLine] = []
        for i in 0..<120 {
            let s = Double(i) * 2.5
            let words = [
                LyricWord(id: 0, text: "Verse", startTime: s, endTime: s + 0.5),
                LyricWord(id: 1, text: "line", startTime: s + 0.5, endTime: s + 1.0),
                LyricWord(id: 2, text: "number", startTime: s + 1.0, endTime: s + 1.6),
                LyricWord(id: 3, text: "\(i)", startTime: s + 1.6, endTime: s + 2.3)
            ]
            lines.append(LyricLine(id: i, startTime: s, endTime: s + 2.4, text: "Verse line number \(i)", words: words))
        }
        let key = "long-session-\(iteration)"
        let doc = LyricsDocument(trackIdentityKey: key, title: "Long Track", artist: "Artist", lines: lines, syncKind: .wordSynced, source: "Test")

        let conv = LiveChatConversationEngine()
        let sky = ConstellationEngine()
        let kin = KineticEngine()

        // Step incrementally across the entire 5-minute track
        let startIdx = (iteration * 3) % 20
        for lineIdx in startIdx..<120 {
            for wordOffset in [0.1, 1.7] {
                let t = Double(lineIdx) * 2.5 + wordOffset
                let st = LyricsSynchronizationEngine.evaluate(document: doc, at: t, wordLevelSyncEnabled: true)
                conv.sync(trackKey: key, document: doc, syncState: st, position: t, isPlaying: true)
                sky.sync(trackKey: key, document: doc, syncState: st, position: t, wordLevelEnabled: true, atUptime: t, motionTime: t)
                kin.sync(trackKey: key, document: doc, syncState: st, position: t, wordLevelEnabled: true, atMotionTime: t)

                #expect(conv.messages.count <= 18)
                #expect(sky.stars.count <= ConstellationEngine.maxTotalActiveStars)
                #expect(kin.tokens.count <= 26)
            }
        }

        // Track switch cleanup zeroes all visual containers
        conv.reset(for: "next")
        sky.reset(for: "next")
        kin.reset(for: "next")
        #expect(conv.messages.isEmpty)
        #expect(sky.stars.isEmpty && sky.currentChapter == nil)
        #expect(kin.tokens.isEmpty)
    }

    // MARK: - 5. 20 Constellation Accuracy, Progressive Word-Star Growth, and Stability Scenarios

    @Test("All 20 astronomical constellations guide progressive word-star formation without jumping already-revealed words",
          arguments: Array(0..<20))
    @MainActor
    func twentyConstellationsAndSafeZoneVerification(_ index: Int) {
        let all = AstronomicalConstellationCatalog.constellations
        #expect(all.count == 20)

        let expectedNames = Set([
            "Orion", "Ursa Major", "Ursa Minor", "Cassiopeia", "Andromeda",
            "Pegasus", "Cygnus", "Lyra", "Scorpius", "Leo",
            "Gemini", "Taurus", "Aquila", "Draco", "Perseus",
            "Canis Major", "Crux", "Sagittarius", "Aquarius", "Virgo"
        ])
        #expect(Set(all.map(\.name)) == expectedNames)

        let pattern = all[index]
        #expect(pattern.stars.count >= 5)
        #expect(!pattern.edges.isEmpty)
        #expect(!pattern.primaryStarName.isEmpty)

        // Progressive word-by-word constellation emergence
        let line = LyricLine(
            id: 0,
            startTime: 2.0,
            endTime: 9.0,
            text: "Starlight reveals living sky patterns",
            words: [
                LyricWord(id: 0, text: "Starlight", startTime: 2.0, endTime: 3.0),
                LyricWord(id: 1, text: "reveals", startTime: 3.1, endTime: 4.1),
                LyricWord(id: 2, text: "living", startTime: 4.2, endTime: 5.2),
                LyricWord(id: 3, text: "sky", startTime: 5.3, endTime: 6.3),
                LyricWord(id: 4, text: "patterns", startTime: 6.4, endTime: 8.5)
            ]
        )

        let engine = ConstellationEngine()
        let key = "Spotify::FormationProg-\(index)::Artist"
        let doc = LyricsDocument(trackIdentityKey: key, title: "Formation", artist: "Artist", lines: [line], syncKind: .wordSynced, source: "Test")

        var anchoredPositions: [String: (Double, Double)] = [:]
        for wIdx in 0..<5 {
            let t = 2.05 + Double(wIdx) * 1.1
            let st = LyricsSynchronizationEngine.evaluate(document: doc, at: t, wordLevelSyncEnabled: true)
            engine.sync(trackKey: key, document: doc, syncState: st, position: t, wordLevelEnabled: true, atUptime: t, motionTime: t)

            #expect(engine.stars.count == wIdx + 1)
            #expect(engine.edges.count >= wIdx) // progressive connections grow cleanly with each word
            for star in engine.stars {
                #expect(star.nx >= 0.10 && star.nx <= 0.90)
                #expect(star.ny >= 0.10 && star.ny <= 0.90)
                if let prev = anchoredPositions[star.id] {
                    #expect(star.nx == prev.0 && star.ny == prev.1) // coordinate stability invariant!
                } else {
                    anchoredPositions[star.id] = (star.nx, star.ny)
                }
            }
        }

        // Verify deterministic song sequence consistency
        let seqA = ConstellationEngine.deterministicSequence(for: "Spotify::SongX::ArtistY")
        let seqB = ConstellationEngine.deterministicSequence(for: "Spotify::SongX::ArtistY")
        #expect(seqA.map(\.id) == seqB.map(\.id))
    }

    // MARK: - 6. Interactive Dialogues DM Typing & Indicator Tests

    @Test("Interactive Dialogues progressive DM typing never exposes future text, drives typing indicators strictly inside lead window, and freezes on pause")
    @MainActor
    func interactiveDialoguesProgressiveTypingAndIndicators() {
        let doc = Self.makeRepresentativeDocument(kind: "slow", key: "dm-live", wordSynced: true)
        let line0 = doc.lines[0] // starts 4.0s, words: Quiet, water, mirrors, winter, moon
        let engine = LiveChatConversationEngine()

        // Early intro at 1.0s -> empty, NO typing indicator yet (4.0 - 1.0 = 3.0s > 1.15s)
        let st1 = LyricsSynchronizationEngine.evaluate(document: doc, at: 1.0, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "dm-live", document: doc, syncState: st1, position: 1.0, isPlaying: true)
        #expect(engine.messages.isEmpty)
        #expect(engine.typingIndicatorSender == nil)
        #expect(LiveChatConversationEngine.revealedWordCount(for: line0, at: 1.0, wordLevelEnabled: true) == 0)

        // Pre-cue lead window at 3.2s (0.8s before 4.0s) -> typing indicator appears for Person A, still zero lyric exposed
        let stLead = LyricsSynchronizationEngine.evaluate(document: doc, at: 3.2, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "dm-live", document: doc, syncState: stLead, position: 3.2, isPlaying: true)
        #expect(engine.typingIndicatorSender == .personA)
        #expect(engine.messages.isEmpty)

        // Exactly at 4.0s -> typing indicator vanishes immediately (`0ms` delay) and message opens with 1st word ONLY
        let stStart = LyricsSynchronizationEngine.evaluate(document: doc, at: 4.05, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "dm-live", document: doc, syncState: stStart, position: 4.05, isPlaying: true)
        #expect(engine.typingIndicatorSender == nil)
        #expect(engine.messages.count == 1)
        let countAt405 = LiveChatConversationEngine.revealedWordCount(for: line0, at: 4.05, wordLevelEnabled: true)
        #expect(countAt405 == 1) // ONLY "Quiet", never future words!

        // Mid-line word reveal matches word timestamps progressively
        let midPos = line0.words[2].startTime + 0.05
        let countMid = LiveChatConversationEngine.revealedWordCount(for: line0, at: midPos, wordLevelEnabled: true)
        #expect(countMid == 3)

        // Line-level fallback: reveals progressively across line without claiming fake word timestamps, and freezes identically at fixed position
        let lineCountStart = LiveChatConversationEngine.revealedWordCount(for: line0, at: 4.01, wordLevelEnabled: false)
        let lineCountMid = LiveChatConversationEngine.revealedWordCount(for: line0, at: 5.0, wordLevelEnabled: false)
        let lineCountEnd = LiveChatConversationEngine.revealedWordCount(for: line0, at: 8.5, wordLevelEnabled: false)
        #expect(lineCountStart == 1)
        #expect(lineCountMid > lineCountStart && lineCountMid <= 5)
        #expect(lineCountEnd == 5)

        // Pause immediately suppresses typing indicator
        engine.sync(trackKey: "dm-live", document: doc, syncState: stLead, position: 3.2, isPlaying: false)
        #expect(engine.typingIndicatorSender == nil)

        // Long instrumental silence keeps typing indicator OFF until last 1.15s before vocals resume
        let instDoc = Self.makeRepresentativeDocument(kind: "instrumental", key: "dm-inst", wordSynced: false)
        let stInstMiddle = LyricsSynchronizationEngine.evaluate(document: instDoc, at: 20.0, wordLevelSyncEnabled: false)
        engine.sync(trackKey: "dm-inst", document: instDoc, syncState: stInstMiddle, position: 20.0, isPlaying: true)
        #expect(engine.typingIndicatorSender == nil)

        let stInstPreResume = LyricsSynchronizationEngine.evaluate(document: instDoc, at: 35.1, wordLevelSyncEnabled: false)
        engine.sync(trackKey: "dm-inst", document: instDoc, syncState: stInstPreResume, position: 35.1, isPlaying: true)
        #expect(engine.typingIndicatorSender != nil)
    }

    // MARK: - 7. 12 Kinetic Typography Non-Blocking & Performance Scenarios

    @Test("12 Kinetic Typography rapid cadence scenarios allow overlapping animations without blocking cues and keep CPU light",
          arguments: Array(0..<12))
    @MainActor
    func twelveKineticPerformanceScenarios(_ variant: Int) {
        let doc = Self.makeRepresentativeDocument(kind: "fast", key: "kin-perf-\(variant)", wordSynced: variant % 2 == 0)
        let engine = KineticEngine()
        var voicesSeen = Set<KineticTypographyVoice>()
        var motionsSeen = Set<KineticMotionStyle>()

        for step in 0..<60 {
            let t = 1.2 + Double(step) * 0.19
            let st = LyricsSynchronizationEngine.evaluate(document: doc, at: t, wordLevelSyncEnabled: variant % 2 == 0)
            engine.sync(
                trackKey: doc.trackIdentityKey,
                document: doc,
                syncState: st,
                position: t,
                wordLevelEnabled: variant % 2 == 0,
                atMotionTime: t
            )
            #expect(engine.tokens.count <= 26)
            for tok in engine.tokens {
                voicesSeen.insert(tok.voice)
                motionsSeen.insert(tok.motionStyle)
                #expect(tok.revealSongTime <= t + 0.05)
            }
        }
        #expect(voicesSeen.count >= 2)
        #expect(motionsSeen.count >= 2)
    }
}
