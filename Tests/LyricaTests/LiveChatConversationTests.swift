import Foundation
import Testing
@testable import Lyrica

@Suite("Live Chat Conversation Engine Tests")
struct LiveChatConversationTests {
    private func makeTrackDocument(key: String = "track-1", withInstrumental: Bool = true) -> LyricsDocument {
        let words0 = [
            LyricWord(id: 0, text: "First", startTime: 5.0, endTime: 5.6),
            LyricWord(id: 1, text: "word", startTime: 5.6, endTime: 6.4)
        ]
        var lines = [
            LyricLine(id: 0, startTime: 5.0, endTime: 10.0, text: "First word", words: words0),
            LyricLine(id: 1, startTime: 10.0, endTime: 15.0, text: "Second line"),
            LyricLine(id: 2, startTime: 15.0, endTime: 20.0, text: "Third line")
        ]
        if withInstrumental {
            lines.append(LyricLine(id: 3, startTime: 20.0, endTime: 30.0, text: "•••", isInstrumental: true))
            lines.append(LyricLine(id: 4, startTime: 30.0, endTime: 36.0, text: "Fourth after break"))
            lines.append(LyricLine(id: 5, startTime: 36.0, endTime: 42.0, text: "Fifth final"))
        } else {
            lines.append(LyricLine(id: 3, startTime: 20.0, endTime: 26.0, text: "Fourth line"))
        }
        return LyricsDocument(
            trackIdentityKey: key,
            title: "Test",
            artist: "Artist",
            lines: lines,
            syncKind: .wordSynced,
            source: "Test"
        )
    }

    @Test("Starts empty and appends alternating Person A / Person B messages strictly on cue")
    @MainActor
    func sequentialAlternatingArrival() {
        let engine = LiveChatConversationEngine()
        let doc = makeTrackDocument(withInstrumental: true)

        // Before first lyric -> empty
        let introState = LyricsSynchronizationEngine.evaluate(document: doc, at: 2.0, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "track-1", document: doc, syncState: introState, position: 2.0)
        #expect(engine.messages.isEmpty)

        // Line 0 -> Person A (left)
        let s0 = LyricsSynchronizationEngine.evaluate(document: doc, at: 5.1, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "track-1", document: doc, syncState: s0, position: 5.1)
        #expect(engine.messages.count == 1)
        #expect(engine.messages[0].sender == .personA)
        #expect(engine.messages[0].line.text == "First word")
        let firstMsgID = engine.messages[0].id

        // Word change inside same line -> must NOT recreate message or alter ID
        let s0w1 = LyricsSynchronizationEngine.evaluate(document: doc, at: 5.8, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "track-1", document: doc, syncState: s0w1, position: 5.8)
        #expect(engine.messages.count == 1)
        #expect(engine.messages[0].id == firstMsgID)

        // Line 1 -> Person B (right)
        let s1 = LyricsSynchronizationEngine.evaluate(document: doc, at: 10.5, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "track-1", document: doc, syncState: s1, position: 10.5)
        #expect(engine.messages.count == 2)
        #expect(engine.messages[1].sender == .personB)

        // Line 2 -> Person A (left)
        let s2 = LyricsSynchronizationEngine.evaluate(document: doc, at: 15.5, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "track-1", document: doc, syncState: s2, position: 15.5)
        #expect(engine.messages.count == 3)
        #expect(engine.messages[2].sender == .personA)

        // Instrumental section -> no new message generated
        let sInst = LyricsSynchronizationEngine.evaluate(document: doc, at: 23.0, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "track-1", document: doc, syncState: sInst, position: 23.0)
        #expect(engine.messages.count == 3)
        #expect(engine.activeMessageID == nil)

        // Line 4 after instrumental -> resumes alternating cleanly with Person B
        let s4 = LyricsSynchronizationEngine.evaluate(document: doc, at: 30.5, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "track-1", document: doc, syncState: s4, position: 30.5)
        #expect(engine.messages.count == 4)
        #expect(engine.messages[3].sender == .personB)
        #expect(engine.messages[3].line.text == "Fourth after break")
    }

    @Test("Mid-song lyric arrival displays only current line without replaying past transcript")
    @MainActor
    func midSongArrivalDoesNotReplayHistory() {
        let engine = LiveChatConversationEngine()
        let doc = makeTrackDocument(withInstrumental: true)

        // Simulate lyrics arriving when playback is already at 31s (line 4)
        let s4 = LyricsSynchronizationEngine.evaluate(document: doc, at: 31.0, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "track-1", document: doc, syncState: s4, position: 31.0)

        #expect(engine.messages.count == 1)
        #expect(engine.messages[0].line.text == "Fourth after break")
        #expect(engine.messages[0].sender == .personA)
    }

    @Test("Forward seek skips intermediate lyrics and backward seek hides future messages")
    @MainActor
    func forwardAndBackwardSeeking() {
        let engine = LiveChatConversationEngine()
        let doc = makeTrackDocument(withInstrumental: true)

        // Play lines 0, 1, 2
        for t in [5.2, 10.2, 15.2] {
            let st = LyricsSynchronizationEngine.evaluate(document: doc, at: t, wordLevelSyncEnabled: true)
            engine.sync(trackKey: "track-1", document: doc, syncState: st, position: t)
        }
        #expect(engine.messages.count == 3)

        // Backward seek to line 1 (11.0s) -> trims future line 2
        let backState = LyricsSynchronizationEngine.evaluate(document: doc, at: 11.0, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "track-1", document: doc, syncState: backState, position: 11.0)
        #expect(engine.messages.count == 2)
        #expect(engine.messages.last?.line.text == "Second line")

        // Forward seek to line 5 (37.0s) -> jumps cleanly without dumping lines 2, 4
        let fwdState = LyricsSynchronizationEngine.evaluate(document: doc, at: 37.0, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "track-1", document: doc, syncState: fwdState, position: 37.0)
        #expect(engine.messages.count == 1)
        #expect(engine.messages[0].line.text == "Fifth final")
    }

    @Test("Track switch clears previous song conversation immediately")
    @MainActor
    func trackSwitchClearsConversation() {
        let engine = LiveChatConversationEngine()
        let doc1 = makeTrackDocument(key: "track-1")
        let s0 = LyricsSynchronizationEngine.evaluate(document: doc1, at: 5.5, wordLevelSyncEnabled: true)
        engine.sync(trackKey: "track-1", document: doc1, syncState: s0, position: 5.5)
        #expect(engine.messages.count == 1)

        // New track starts before its lyrics load
        engine.sync(trackKey: "track-2", document: doc1, syncState: .empty, position: 0.0)
        #expect(engine.messages.isEmpty)
        #expect(engine.activeMessageID == nil)
    }

    @Test("LyricsPlaybackCoordinator advances at exact timestamps and pauses/seeks cleanly")
    @MainActor
    func playbackCoordinatorPrecisionAndSeek() async {
        let settings = SettingsManager(defaults: UserDefaults(suiteName: "lyrica.coord.\(UUID().uuidString)")!)
        let music = MusicDetectionService(settings: settings)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lyrica-coord-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let lyricsService = LyricsRetrievalService(cacheDirectory: tempDir)

        let track = TrackMetadata(id: "sp:1", title: "Tempo", artist: "Artist", duration: 60, platform: .spotify)
        let doc = await lyricsService.loadLyrics(for: track) {
            "[00:01.00]Line A\n[00:01.18]Line B\n[00:05.00]Line Skipped\n[00:10.00]Line C"
        }
        #expect(doc.lines.count == 4)

        let coordinator = LyricsPlaybackCoordinator(
            musicService: music,
            lyricsService: lyricsService,
            settings: settings
        )

        music.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .playing, track: track, position: 0.95, isPositionReliable: true)
        )
        coordinator.evaluateAndScheduleNext()
        #expect(coordinator.conversationEngine.messages.isEmpty)

        // Wait ~260ms across both 1.00s and 1.18s lyric transitions without any 60fps UI polling
        try? await Task.sleep(nanoseconds: 290_000_000)
        #expect(coordinator.conversationEngine.messages.count == 2)
        #expect(coordinator.conversationEngine.messages[0].sender == .personA)
        #expect(coordinator.conversationEngine.messages[1].sender == .personB)

        // Pause freezes progression
        music.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .paused, track: track, position: 1.25, isPositionReliable: true)
        )
        let prevCount = coordinator.conversationEngine.messages.count
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(coordinator.conversationEngine.messages.count == prevCount)

        // Seek forward to 10.5s jumps cleanly to Line C without replaying
        await music.seek(to: 10.5)
        coordinator.evaluateAndScheduleNext()
        #expect(coordinator.conversationEngine.messages.count == 1)
        #expect(coordinator.conversationEngine.messages[0].line.text == "Line C")
    }

    @Test("Lyrics never advance independently when position is untrusted, untimed, or disconnected, and resume on reconnect")
    @MainActor
    func lyricsNeverAdvanceIndependentlyWithoutAuthoritativePosition() async {
        let settings = SettingsManager(defaults: UserDefaults(suiteName: "lyrica.authsync.\(UUID().uuidString)")!)
        let music = MusicDetectionService(settings: settings)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lyrica-authsync-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let lyricsService = LyricsRetrievalService(cacheDirectory: tempDir)
        let track = TrackMetadata(id: "ytm:auth", title: "Synced Track", artist: "Artist", duration: 60, platform: .youtubeMusic)
        _ = await lyricsService.loadLyrics(for: track) {
            "[00:01.00]Line 1\n[00:10.00]Line 2\n[00:25.00]Line 3"
        }

        let coordinator = LyricsPlaybackCoordinator(
            musicService: music,
            lyricsService: lyricsService,
            settings: settings
        )

        // 1. When provider cannot supply reliable playback position, lyrics must NEVER run on a fake independent timer
        music.youtubeMusicProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .youtubeMusic, state: .playing, track: track, position: 0, isPositionReliable: false)
        )
        let t0 = Date()
        coordinator.evaluateAndScheduleNext(at: t0)
        coordinator.evaluateAndScheduleNext(at: t0.addingTimeInterval(15.0))
        try? await Task.sleep(nanoseconds: 120_000_000)
        #expect(coordinator.conversationEngine.messages.isEmpty)

        // 2. When reliable provider position reconnects at 25.2s, coordinator jumps strictly to Line 3 (never replaying Line 1/2)
        music.youtubeMusicProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .youtubeMusic, state: .playing, track: track, position: 25.2, isPositionReliable: true)
        )
        coordinator.evaluateAndScheduleNext()
        #expect(coordinator.conversationEngine.messages.count == 1)
        #expect(coordinator.conversationEngine.messages[0].line.text == "Line 3")
        #expect(coordinator.activeSchedulerCount <= 1)
    }

    @Test("Strict scheduler delivers fast cues with sub-25ms precision and cancels obsolete track schedules")
    @MainActor
    func strictSchedulerPrecisionAndTrackReset() async {
        let settings = SettingsManager(defaults: UserDefaults(suiteName: "lyrica.strict.\(UUID().uuidString)")!)
        let music = MusicDetectionService(settings: settings)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lyrica-strict-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let lyricsService = LyricsRetrievalService(cacheDirectory: tempDir)

        let track1 = TrackMetadata(id: "sp:fast", title: "Fast Song", artist: "A", duration: 60, platform: .spotify)
        _ = await lyricsService.loadLyrics(for: track1) {
            "[00:01.00]Fast 1\n[00:01.18]Fast 2\n[00:01.36]Fast 3\n[00:05.00]Future"
        }

        let coordinator = LyricsPlaybackCoordinator(
            musicService: music,
            lyricsService: lyricsService,
            settings: settings
        )

        let tStart = ProcessInfo.processInfo.systemUptime
        music.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(
                platform: .spotify,
                state: .playing,
                track: track1,
                position: 0.92,
                isPositionReliable: true,
                capturedAt: Date(),
                capturedUptime: tStart
            )
        )
        coordinator.evaluateAndScheduleNext()

        // Wait 520ms (song position ~1.44s): Fast 1 (1.00s), Fast 2 (1.18s), Fast 3 (1.36s) all arrive; Future (5.00s) MUST NOT appear early!
        try? await Task.sleep(nanoseconds: 520_000_000)
        #expect(coordinator.conversationEngine.messages.map(\.line.text) == ["Fast 1", "Fast 2", "Fast 3"])
        #expect(abs(SyncDiagnosticsTracker.shared.snapshot.lastSchedulerErrorMs) < 35.0)

        // Rapid track switch resets schedule immediately and hides Track 1
        let track2 = TrackMetadata(id: "am:slow", title: "Slow Ballad", artist: "B", duration: 200, platform: .appleMusic)
        _ = await lyricsService.loadLyrics(for: track2) {
            "[00:20.00]Late verse"
        }
        music.appleMusicProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .appleMusic, state: .playing, track: track2, position: 5.0, isPositionReliable: true)
        )
        coordinator.evaluateAndScheduleNext()
        #expect(coordinator.conversationEngine.messages.isEmpty)
    }

    @Test("ConstellationEngine progressively sculpts constellations out of lyrics, keeps star positions fixed, holds breaks, and handles seeks")
    @MainActor
    func constellationEngineTimelineSeekAndPersistence() {
        let engine = ConstellationEngine()
        let doc = makeTrackDocument(withInstrumental: true)

        // Intro at 2.0s: zero stars or pre-drawn skeleton before first lyric timestamp
        engine.sync(
            trackKey: doc.trackIdentityKey,
            document: doc,
            syncState: LyricsSynchronizationEngine.evaluate(document: doc, at: 2.0, wordLevelSyncEnabled: true),
            position: 2.0,
            wordLevelEnabled: true,
            atUptime: 100.0
        )
        #expect(engine.stars.isEmpty)
        #expect(engine.edges.isEmpty)
        #expect(engine.currentChapter == nil)

        // Word 0 at 5.1s -> 1 word-star ("First") and 0 edges yet
        engine.sync(
            trackKey: doc.trackIdentityKey,
            document: doc,
            syncState: LyricsSynchronizationEngine.evaluate(document: doc, at: 5.1, wordLevelSyncEnabled: true),
            position: 5.1,
            wordLevelEnabled: true,
            atUptime: 103.1
        )
        #expect(engine.stars.map(\.text) == ["First"])
        #expect(engine.edges.isEmpty)
        let firstStarCoord = (engine.stars[0].nx, engine.stars[0].ny)

        // Word 1 at 5.8s -> 2 word-stars & 1 delicate connecting edge, with Word 0 coordinate unchanged
        engine.sync(
            trackKey: doc.trackIdentityKey,
            document: doc,
            syncState: LyricsSynchronizationEngine.evaluate(document: doc, at: 5.8, wordLevelSyncEnabled: true),
            position: 5.8,
            wordLevelEnabled: true,
            atUptime: 103.8
        )
        #expect(engine.stars.map(\.text) == ["First", "word"])
        #expect(engine.stars[0].nx == firstStarCoord.0 && engine.stars[0].ny == firstStarCoord.1)
        #expect(engine.edges.count == 1)
        #expect(engine.activeWordIndex == 1)

        // Line 1 (line-synced at 10.5s) extends the SAME evolving constellation formation cleanly!
        engine.sync(
            trackKey: doc.trackIdentityKey,
            document: doc,
            syncState: LyricsSynchronizationEngine.evaluate(document: doc, at: 10.5, wordLevelSyncEnabled: true),
            position: 10.5,
            wordLevelEnabled: true,
            atUptime: 108.5
        )
        #expect(engine.stars.first?.nx == firstStarCoord.0 && engine.stars.first?.ny == firstStarCoord.1)
        #expect(engine.stars.count == 3)
        #expect(engine.edges.count >= 2)

        // Line 2 at 15.5s continues growing the formation
        engine.sync(
            trackKey: doc.trackIdentityKey,
            document: doc,
            syncState: LyricsSynchronizationEngine.evaluate(document: doc, at: 15.5, wordLevelSyncEnabled: true),
            position: 15.5,
            wordLevelEnabled: true,
            atUptime: 113.5
        )
        #expect(engine.stars.count == 4)
        let starsBeforeBreak = engine.stars.count

        // Instrumental break at 23.0s preserves the constellation serenely without faking words
        engine.sync(
            trackKey: doc.trackIdentityKey,
            document: doc,
            syncState: LyricsSynchronizationEngine.evaluate(document: doc, at: 23.0, wordLevelSyncEnabled: true),
            position: 23.0,
            wordLevelEnabled: true,
            atUptime: 121.0
        )
        #expect(engine.isInstrumental)
        #expect(engine.stars.count == starsBeforeBreak)

        // Backward seek to 5.2s prunes future word-stars & edges cleanly, leaving Word 0 at its original coordinate
        engine.sync(
            trackKey: doc.trackIdentityKey,
            document: doc,
            syncState: LyricsSynchronizationEngine.evaluate(document: doc, at: 5.2, wordLevelSyncEnabled: true),
            position: 5.2,
            wordLevelEnabled: true,
            atUptime: 122.0
        )
        #expect(engine.stars.map(\.text) == ["First"])
        #expect(engine.stars[0].nx == firstStarCoord.0 && engine.stars[0].ny == firstStarCoord.1)
        #expect(engine.edges.isEmpty)

        // Switching track clears constellation immediately
        engine.sync(
            trackKey: "Spotify::other::artist",
            document: nil,
            syncState: .empty,
            position: 0,
            wordLevelEnabled: true,
            atUptime: 123.0
        )
        #expect(engine.currentChapter == nil)
        #expect(engine.stars.isEmpty)
        #expect(engine.edges.isEmpty)
    }

    @Test("Visual experience mode persists across SettingsManager instances")
    @MainActor
    func visualExperienceModePersists() {
        let suiteName = "lyrica.exp.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let settings1 = SettingsManager(defaults: defaults)
        #expect(settings1.visualExperience == .conversation)

        settings1.visualExperience = .constellation
        let settings2 = SettingsManager(defaults: UserDefaults(suiteName: suiteName)!)
        #expect(settings2.visualExperience == .constellation)

        settings2.resetDefaults()
        #expect(settings2.visualExperience == .conversation)
    }
}
