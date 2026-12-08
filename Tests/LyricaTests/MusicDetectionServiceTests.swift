import Foundation
import Testing
@testable import Lyrica

@Suite("Music Detection and Sync Tests")
struct MusicDetectionServiceTests {
    @Test("MusicDetectionService arbitrates platforms, handles seek, pause/resume, and track switch")
    @MainActor
    func arbitratesAndTracksClock() async {
        let settings = SettingsManager(defaults: UserDefaults(suiteName: "lyrica.test.\(UUID().uuidString)")!)
        let service = MusicDetectionService(settings: settings)

        // 1. Before any player starts
        #expect(service.currentTrack == nil)
        #expect(service.playbackState == .stopped)

        // 2. Simulate Spotify playing via internal provider callback
        let spotifyTrack = TrackMetadata(
            id: "spotify:track:1",
            title: "Starlight",
            artist: "Muse",
            album: "Black Holes and Revelations",
            duration: 240,
            platform: .spotify
        )
        service.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .playing, track: spotifyTrack, position: 32.0, isPositionReliable: true)
        )

        #expect(service.activePlatform == .spotify)
        #expect(service.playbackState == .playing)
        #expect(service.currentTrack?.title == "Starlight")
        #expect(service.currentPosition() >= 32.0)

        // 3. Pause freezes position interpolation
        service.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .paused, track: spotifyTrack, position: 45.5, isPositionReliable: true)
        )
        #expect(service.playbackState == .paused)
        #expect(abs(service.currentPosition(at: Date().addingTimeInterval(5.0)) - 45.5) < 0.01)

        // 4. Seek updates anchor immediately
        await service.seek(to: 120.0)
        #expect(abs(service.anchorPosition - 120.0) < 0.01)

        // 5. Switch from Spotify to Apple Music playing
        let appleTrack = TrackMetadata(
            id: "applemusic:99",
            title: "Yellow",
            artist: "Coldplay",
            album: "Parachutes",
            duration: 266,
            platform: .appleMusic
        )
        service.appleMusicProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .appleMusic, state: .playing, track: appleTrack, position: 10.0, isPositionReliable: true)
        )

        #expect(service.activePlatform == .appleMusic)
        #expect(service.currentTrack?.title == "Yellow")
        #expect(service.playbackState == .playing)
    }

    @Test("LyricsRetrievalService prevents stale track overwrite and handles no-lyrics / plain fallback")
    @MainActor
    func staleResponseGuardAndFallbacks() async {
        struct SlowStubProvider: LyricsProvider {
            let name = "SlowStub"
            func fetchLyrics(for track: TrackMetadata) async throws -> LyricsDocument? {
                if track.title == "Old Song" {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    return LyricsDocument(
                        trackIdentityKey: track.identityKey,
                        title: track.title,
                        artist: track.artist,
                        lines: [],
                        plainLines: ["Old lyrics"],
                        syncKind: .unsynced,
                        source: name
                    )
                }
                return nil
            }
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lyrica-stale-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let service = LyricsRetrievalService(cacheDirectory: tempDir, providers: [SlowStubProvider()])
        let oldTrack = TrackMetadata(id: "1", title: "Old Song", artist: "A", duration: 100, platform: .spotify)
        let newTrack = TrackMetadata(id: "2", title: "No Lyrics Track", artist: "B", duration: 100, platform: .spotify)

        async let oldLoad = service.loadLyrics(for: oldTrack)
        try? await Task.sleep(nanoseconds: 20_000_000)
        let newDoc = await service.loadLyrics(for: newTrack)
        _ = await oldLoad

        // Current lyrics must reflect newTrack (unavailable), never overwritten by slow oldTrack
        #expect(newDoc.syncKind == .unavailable)
        #expect(service.currentLyrics?.trackIdentityKey == newTrack.identityKey)
        #expect(service.currentLyrics?.syncKind == .unavailable)
    }

    @Test("AnimationController reactivity triggers on lyric changes and stays calm when paused")
    @MainActor
    func reactivityEnvelopeBehavior() {
        let controller = AnimationController.shared
        controller.resetReactivity()

        let now = Date()
        let line0 = LyricsSyncState(
            activeLineIndex: 0,
            activeWordIndex: 0,
            lineProgress: 0.1,
            wordProgress: 0.1,
            isInIntro: false,
            isInstrumentalGap: false,
            introProgress: 1.0
        )

        let playingPulse = controller.evaluateReactivity(
            playbackState: .playing,
            position: 5.0,
            syncState: line0,
            animationIntensity: 0.8,
            at: now
        )
        #expect(playingPulse.pulse > 0.5)
        #expect(playingPulse.ambientLevel > 0.3)

        let decayed = controller.evaluateReactivity(
            playbackState: .playing,
            position: 5.6,
            syncState: line0,
            animationIntensity: 0.8,
            at: now.addingTimeInterval(0.7)
        )
        #expect(decayed.pulse == 0)

        let paused = controller.evaluateReactivity(
            playbackState: .paused,
            position: 5.6,
            syncState: line0,
            animationIntensity: 0.8,
            at: now.addingTimeInterval(0.8)
        )
        #expect(paused.pulse == 0)
    }

    @Test("FloatingMusicIsland formats elapsed and total times in zero-padded MM:SS")
    @MainActor
    func floatingIslandTimeFormatting() {
        #expect(FloatingMusicIsland.formatTime(0) == "00:00")
        #expect(FloatingMusicIsland.formatTime(154.8) == "02:34")
        #expect(FloatingMusicIsland.formatTime(258.0) == "04:18")
        #expect(FloatingMusicIsland.formatTime(-5) == "00:00")
        #expect(FloatingMusicIsland.formatTime(.nan) == "00:00")
    }

    @Test("Beat engine handles slow, fast cooldown gating, instrumental fallback, and pause stillness")
    @MainActor
    func sharedBeatEngineAcrossTemposAndInstrumental() {
        let controller = AnimationController.shared
        let t0 = Date(timeIntervalSince1970: 1_000)

        let line0 = LyricsSyncState(
            activeLineIndex: 0,
            activeWordIndex: nil,
            lineProgress: 0.0,
            wordProgress: 0.0,
            isInIntro: false,
            isInstrumentalGap: false,
            introProgress: 1.0
        )
        let line1 = LyricsSyncState(
            activeLineIndex: 1,
            activeWordIndex: nil,
            lineProgress: 0.0,
            wordProgress: 0.0,
            isInIntro: false,
            isInstrumentalGap: false,
            introProgress: 1.0
        )
        let line2 = LyricsSyncState(
            activeLineIndex: 2,
            activeWordIndex: nil,
            lineProgress: 0.0,
            wordProgress: 0.0,
            isInIntro: false,
            isInstrumentalGap: false,
            introProgress: 1.0
        )

        // 1. Initial synced line onset
        let first = controller.nextBeatEvent(
            current: .zero,
            playbackState: .playing,
            position: 4.0,
            syncState: line0,
            hasSyncedLyrics: true,
            previousLineIndex: nil,
            previousWordIndex: nil,
            animationIntensity: 1.0,
            at: t0
        )
        #expect(first != nil)
        #expect(first?.source == .syncedLine)
        #expect(first?.generation == 1)

        // 2. Rapid line transition within 0.36s cooldown is coalesced (prevents chaotic overlap)
        let coalesced = controller.nextBeatEvent(
            current: first!,
            playbackState: .playing,
            position: 4.18,
            syncState: line1,
            hasSyncedLyrics: true,
            previousLineIndex: 0,
            previousWordIndex: nil,
            animationIntensity: 1.0,
            at: t0.addingTimeInterval(0.18)
        )
        #expect(coalesced == nil)

        // 3. Fast phrase outside cooldown (~0.65s later) produces strong beat reaction
        let fast = controller.nextBeatEvent(
            current: first!,
            playbackState: .playing,
            position: 4.65,
            syncState: line1,
            hasSyncedLyrics: true,
            previousLineIndex: 0,
            previousWordIndex: nil,
            animationIntensity: 1.0,
            at: t0.addingTimeInterval(0.65)
        )
        #expect(fast != nil)
        #expect(fast?.source == .syncedLine)
        #expect(fast!.intensity >= 0.85)

        // 4. Slow ballad onset (4.5s later) produces softer response than fast cadence
        let slow = controller.nextBeatEvent(
            current: fast!,
            playbackState: .playing,
            position: 9.15,
            syncState: line2,
            hasSyncedLyrics: true,
            previousLineIndex: 1,
            previousWordIndex: nil,
            animationIntensity: 1.0,
            at: t0.addingTimeInterval(5.15)
        )
        #expect(slow != nil)
        #expect(slow?.source == .syncedLine)
        #expect(slow!.intensity < fast!.intensity)

        // 5. Paused state never emits beat events
        let paused = controller.nextBeatEvent(
            current: slow!,
            playbackState: .paused,
            position: 9.5,
            syncState: .empty,
            hasSyncedLyrics: false,
            previousLineIndex: 2,
            previousWordIndex: nil,
            animationIntensity: 1.0,
            at: t0.addingTimeInterval(7.0)
        )
        #expect(paused == nil)

        // 6. Instrumental / unsynced music uses explicit restrained fallback after >= 1.35s
        let instrumentalTooSoon = controller.nextBeatEvent(
            current: slow!,
            playbackState: .playing,
            position: 10.0,
            syncState: .empty,
            hasSyncedLyrics: false,
            previousLineIndex: nil,
            previousWordIndex: nil,
            animationIntensity: 1.0,
            at: t0.addingTimeInterval(5.80)
        )
        #expect(instrumentalTooSoon == nil)

        let instrumentalFallback = controller.nextBeatEvent(
            current: slow!,
            playbackState: .playing,
            position: 11.2,
            syncState: .empty,
            hasSyncedLyrics: false,
            previousLineIndex: nil,
            previousWordIndex: nil,
            animationIntensity: 1.0,
            at: t0.addingTimeInterval(6.60)
        )
        #expect(instrumentalFallback != nil)
        #expect(instrumentalFallback?.source == .fallbackCadence)
        #expect(instrumentalFallback!.intensity < slow!.intensity)
    }

    @Test("LyricsPlaybackCoordinator synchronizes beatEvent and ledPulseGeneration for instrumental and vocal playback")
    @MainActor
    func coordinatorSynchronizesClockAndLEDOnSameBeat() async {
        let settings = SettingsManager(defaults: UserDefaults(suiteName: "lyrica.beat.\(UUID().uuidString)")!)
        let music = MusicDetectionService(settings: settings)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lyrica-beat-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let lyricsService = LyricsRetrievalService(cacheDirectory: tempDir)

        let instrumentalTrack = TrackMetadata(
            id: "ytm:inst",
            title: "Time (Instrumental)",
            artist: "Hans Zimmer",
            duration: 240,
            platform: .youtubeMusic
        )

        let coordinator = LyricsPlaybackCoordinator(
            musicService: music,
            lyricsService: lyricsService,
            settings: settings
        )

        music.youtubeMusicProvider.onSnapshotUpdate?(
            PlayerSnapshot(
                platform: .youtubeMusic,
                state: .playing,
                track: instrumentalTrack,
                position: 12.0,
                isPositionReliable: true
            )
        )
        let t0 = Date()
        coordinator.evaluateAndScheduleNext(at: t0)
        #expect(coordinator.beatEvent.source == .fallbackCadence)
        #expect(coordinator.beatEvent.generation == coordinator.ledPulseGeneration)
        #expect(coordinator.beatEvent.generation >= 1)

        // Pause freezes beat generation and preserves synchronization
        let pausedGen = coordinator.beatEvent.generation
        music.youtubeMusicProvider.onSnapshotUpdate?(
            PlayerSnapshot(
                platform: .youtubeMusic,
                state: .paused,
                track: instrumentalTrack,
                position: 12.5,
                isPositionReliable: true
            )
        )
        coordinator.evaluateAndScheduleNext(at: t0.addingTimeInterval(2.0))
        #expect(coordinator.beatEvent.generation == pausedGen)
        #expect(coordinator.ledPulseGeneration == pausedGen)
    }

    @Test("Authoritative clock reconciles micro-drift, rejects stale snapshots, scales rate, and detects buffering")
    @MainActor
    func authoritativeClockMicroDriftStaleAndRate() {
        let settings = SettingsManager(defaults: UserDefaults(suiteName: "lyrica.clock.\(UUID().uuidString)")!)
        let service = MusicDetectionService(settings: settings)
        let track = TrackMetadata(id: "sp:clock", title: "Clock Test", artist: "Artist", duration: 200, platform: .spotify)

        let baseUptime = ProcessInfo.processInfo.systemUptime
        let baseDate = Date()

        // 1. Start playing at position 10.0s, rate 1.0x
        service.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(
                platform: .spotify,
                state: .playing,
                track: track,
                position: 10.0,
                playbackRate: 1.0,
                isPositionReliable: true,
                capturedAt: baseDate,
                capturedUptime: baseUptime
            )
        )
        #expect(abs(service.position(atUptime: baseUptime + 1.0) - 11.0) < 0.005)

        // 2. Micro-drift correction (120ms late — previously ignored by old 0.55s threshold!)
        service.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(
                platform: .spotify,
                state: .playing,
                track: track,
                position: 11.12,
                playbackRate: 1.0,
                isPositionReliable: true,
                capturedAt: baseDate.addingTimeInterval(1.0),
                capturedUptime: baseUptime + 1.0
            )
        )
        #expect(abs(service.anchorPosition - 11.12) < 0.005)

        // 3. Stale out-of-order snapshot from an earlier uptime is rejected cleanly
        service.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(
                platform: .spotify,
                state: .playing,
                track: track,
                position: 9.0,
                playbackRate: 1.0,
                isPositionReliable: true,
                capturedAt: baseDate.addingTimeInterval(0.4),
                capturedUptime: baseUptime + 0.4
            )
        )
        #expect(abs(service.anchorPosition - 11.12) < 0.005)

        // 4. Playback rate scaling (1.5x speed advances 1.5s per real second)
        service.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(
                platform: .spotify,
                state: .playing,
                track: track,
                position: 20.0,
                playbackRate: 1.5,
                isPositionReliable: true,
                capturedAt: baseDate.addingTimeInterval(2.0),
                capturedUptime: baseUptime + 2.0
            )
        )
        #expect(abs(service.position(atUptime: baseUptime + 4.0) - 23.0) < 0.01)

        // 5. Buffering stall detection: identical position reported >= 1.3s later freezes clock
        service.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(
                platform: .spotify,
                state: .playing,
                track: track,
                position: 20.0,
                playbackRate: 1.5,
                isPositionReliable: true,
                capturedAt: baseDate.addingTimeInterval(3.5),
                capturedUptime: baseUptime + 3.5
            )
        )
        #expect(service.playbackState == .buffering)
        #expect(abs(service.position(atUptime: baseUptime + 6.0) - 20.0) < 0.01)
    }

    @Test("Rapid track switches synchronize session ID, reset clock, cancel stale lyrics, and share artwork cleanly")
    @MainActor
    func coherentTrackTransitionsAndArtworkCache() async {
        let settings = SettingsManager(defaults: UserDefaults(suiteName: "lyrica.transition.\(UUID().uuidString)")!)
        let music = MusicDetectionService(settings: settings)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lyrica-trans-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        struct SlowFirstLyricsProvider: LyricsProvider {
            let name = "SlowTrackA"
            func fetchLyrics(for track: TrackMetadata) async throws -> LyricsDocument? {
                if track.id == "tr:1" {
                    try await Task.sleep(nanoseconds: 250_000_000)
                    return LyricsDocument(
                        trackIdentityKey: track.identityKey,
                        title: track.title,
                        artist: track.artist,
                        lines: [LyricLine(id: 0, startTime: 1.0, endTime: 5.0, text: "Stale Song A lyric")],
                        syncKind: .lineSynced,
                        source: name
                    )
                }
                return LyricsDocument(
                    trackIdentityKey: track.identityKey,
                    title: track.title,
                    artist: track.artist,
                    lines: [LyricLine(id: 0, startTime: 0.5, endTime: 4.0, text: "Track C lyric")],
                    syncKind: .lineSynced,
                    source: name
                )
            }
        }

        let lyrics = LyricsRetrievalService(cacheDirectory: tempDir, providers: [SlowFirstLyricsProvider()])
        let artwork = AlbumArtworkService(cacheDirectory: tempDir)
        let coordinator = LyricsPlaybackCoordinator(musicService: music, lyricsService: lyrics, settings: settings)

        // Minimal 1x1 PNG for embedded artwork test
        let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
        let pngData = Data(base64Encoded: pngBase64)!

        let sharedURL = URL(string: "https://example.com/shared-album.jpg")!
        let trackA = TrackMetadata(id: "tr:1", title: "Song A", artist: "Artist", duration: 180, platform: .appleMusic, artworkData: pngData)
        let trackB = TrackMetadata(id: "tr:2", title: "Song B", artist: "Artist", duration: 200, platform: .spotify, artworkURL: sharedURL)
        let trackC = TrackMetadata(id: "tr:3", title: "Song C", artist: "Artist", duration: 210, platform: .youtubeMusic, artworkURL: sharedURL, artworkData: pngData)

        var reconciledCount = 0
        let token = music.stateDidReconcile.sink { reconciledCount += 1 }
        _ = token

        // 1. Switch rapidly A -> B -> C
        music.appleMusicProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .appleMusic, state: .playing, track: trackA, position: 42.0, isPositionReliable: true)
        )
        let sessionA = music.trackSessionID
        lyrics.prepareForTrackTransition(for: trackA)
        async let loadA = lyrics.loadLyrics(for: trackA)

        try? await Task.sleep(nanoseconds: 20_000_000)

        music.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .playing, track: trackB, position: 0.1, isPositionReliable: true)
        )
        let sessionB = music.trackSessionID
        lyrics.prepareForTrackTransition(for: trackB)
        #expect(sessionB > sessionA)
        #expect(lyrics.currentLyrics == nil)
        #expect(abs(music.anchorPosition - 0.1) < 0.05)

        music.youtubeMusicProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .youtubeMusic, state: .playing, track: trackC, position: 0.8, isPositionReliable: true)
        )
        let sessionC = music.trackSessionID
        #expect(sessionC > sessionB)
        #expect(reconciledCount >= 3)

        // Wait for Song C lyrics & artwork and verify stale Song A never leaks in
        lyrics.prepareForTrackTransition(for: trackC)
        _ = await lyrics.loadLyrics(for: trackC)
        _ = await loadA
        coordinator.evaluateAndScheduleNext()

        #expect(lyrics.currentLyrics?.trackIdentityKey == trackC.identityKey)
        #expect(coordinator.conversationEngine.messages.last?.line.text == "Track C lyric")

        // Verify Artwork pre-decoding produces both background & compact thumbnail off main thread
        artwork.loadArtwork(for: trackC)
        try? await Task.sleep(nanoseconds: 120_000_000)
        #expect(artwork.currentArtwork.trackIdentityKey == trackC.identityKey)
        #expect(artwork.currentArtwork.image != nil)
        #expect(artwork.currentArtwork.thumbnailImage != nil)
    }

    @Test("Lyrics Catalogue modes, demo timeline evaluation, and non-disruptive mode switching")
    @MainActor
    func lyricsCatalogueModesAndNonDisruptiveSwitch() async {
        let suiteName = "lyrica.catalogue.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let settings = SettingsManager(defaults: defaults)

        // 1. Verify Catalogue contains ONLY the 3 curated modes with exact numbers/names & persistence
        let allModes = LyricsVisualExperience.allCases
        #expect(allModes.count == 3)
        #expect(allModes.map(\.displayName) == ["Interactive Dialogues", "Celestial Canvas", "Kinetic Lyrics"])
        #expect(allModes.map(\.catalogueNumber) == ["01", "02", "03"])

        for mode in allModes {
            #expect(!mode.categoryLabel.isEmpty)
            #expect(!mode.subtitle.isEmpty)

            settings.visualExperience = mode
            let reloaded = SettingsManager(defaults: defaults)
            #expect(reloaded.visualExperience == mode)
        }

        // Legacy removed rawValue in UserDefaults falls back safely
        defaults.set("Vertical Scroll", forKey: "lyrica.visualExperience")
        #expect(SettingsManager(defaults: defaults).visualExperience == .conversation)

        // 2. Verify Catalogue demo track evaluates cleanly in all 3 isolated preview engines
        let demoDoc = CatalogueDemoTrack.document
        #expect(demoDoc.lines.count == 6)
        #expect(demoDoc.syncKind == .wordSynced)

        let introState = LyricsSynchronizationEngine.evaluate(document: demoDoc, at: 0.5, wordLevelSyncEnabled: true)
        #expect(introState.activeLineIndex == nil)

        let line2State = LyricsSynchronizationEngine.evaluate(document: demoDoc, at: 9.2, wordLevelSyncEnabled: true)
        #expect(line2State.activeLineIndex == 2)
        #expect(line2State.activeWordIndex != nil)

        let isolatedConversation = LiveChatConversationEngine()
        let isolatedConstellation = ConstellationEngine()
        let isolatedKinetic = KineticEngine()
        isolatedConversation.sync(trackKey: demoDoc.trackIdentityKey, document: demoDoc, syncState: line2State, position: 9.2)
        isolatedConstellation.sync(trackKey: demoDoc.trackIdentityKey, document: demoDoc, syncState: line2State, position: 9.2, wordLevelEnabled: true, atUptime: 100.0)
        isolatedKinetic.sync(trackKey: demoDoc.trackIdentityKey, document: demoDoc, syncState: line2State, position: 9.2, wordLevelEnabled: true, atMotionTime: 9.2)

        #expect(!isolatedConversation.messages.isEmpty)
        #expect(!isolatedConstellation.stars.isEmpty)
        #expect(!isolatedKinetic.tokens.isEmpty)

        // 3. Switching modes while playback is active preserves coordinator session and sync state
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lyrica-cat-\(UUID().uuidString)")
        struct StaticTrackLyricsProvider: LyricsProvider {
            let name = "StaticTrack"
            func fetchLyrics(for track: TrackMetadata) async throws -> LyricsDocument? {
                LyricsDocument(
                    trackIdentityKey: track.identityKey,
                    title: track.title,
                    artist: track.artist,
                    lines: [
                        LyricLine(id: 0, startTime: 1.0, endTime: 5.0, text: "First active line"),
                        LyricLine(id: 1, startTime: 5.2, endTime: 9.0, text: "Second active line")
                    ],
                    syncKind: .lineSynced,
                    source: name
                )
            }
        }

        let music = MusicDetectionService(settings: settings)
        let lyrics = LyricsRetrievalService(cacheDirectory: tempDir, providers: [StaticTrackLyricsProvider()])
        let coordinator = LyricsPlaybackCoordinator(musicService: music, lyricsService: lyrics, settings: settings)

        let track = TrackMetadata(id: "sp:cat:1", title: "Live Track", artist: "Artist", duration: 180, platform: .spotify)
        music.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .playing, track: track, position: 2.4, isPositionReliable: true)
        )
        let initialSessionID = music.trackSessionID
        _ = await lyrics.loadLyrics(for: track)
        coordinator.evaluateAndScheduleNext()

        #expect(coordinator.syncState.activeLineIndex == 0)
        #expect(!coordinator.kineticEngine.tokens.isEmpty)

        for mode in allModes {
            settings.visualExperience = mode
            #expect(music.trackSessionID == initialSessionID)
            #expect(coordinator.syncState.activeLineIndex == 0)
            #expect(lyrics.currentLyrics?.trackIdentityKey == track.identityKey)
        }
    }

    @Test("KineticEngine enforces timestamp timing, typography diversity, seek/pause/mid-song join, and bounded tokens")
    @MainActor
    func kineticEngineSyncDiversityAndBounds() async {
        let engine = KineticEngine()
        let key = "tr:kinetic:1"

        // Build word-synced + instrumental + many-line document
        var lines: [LyricLine] = [
            LyricLine(
                id: 0,
                startTime: 4.0,
                endTime: 7.5,
                text: "Midnight reflections drift away",
                words: [
                    LyricWord(id: 0, text: "Midnight", startTime: 4.0, endTime: 4.8),
                    LyricWord(id: 1, text: "reflections", startTime: 4.9, endTime: 5.8),
                    LyricWord(id: 2, text: "drift", startTime: 5.9, endTime: 6.5),
                    LyricWord(id: 3, text: "away", startTime: 6.6, endTime: 7.4)
                ]
            ),
            LyricLine(id: 1, startTime: 7.6, endTime: 12.0, text: "", isInstrumental: true)
        ]

        for idx in 2..<16 {
            let start = 12.0 + Double(idx - 2) * 3.0
            let words = [
                LyricWord(id: 0, text: "Echo\(idx)", startTime: start, endTime: start + 0.7),
                LyricWord(id: 1, text: "inside", startTime: start + 0.8, endTime: start + 1.4),
                LyricWord(id: 2, text: "luminous", startTime: start + 1.5, endTime: start + 2.2),
                LyricWord(id: 3, text: "motion", startTime: start + 2.3, endTime: start + 2.9)
            ]
            lines.append(LyricLine(id: idx, startTime: start, endTime: start + 2.9, text: "Echo\(idx) inside luminous motion", words: words))
        }

        let wordDoc = LyricsDocument(trackIdentityKey: key, title: "Kinetic", artist: "Art", lines: lines, syncKind: .wordSynced, source: "Test")

        // 1. Intro before first lyric exposes zero tokens
        let sIntro = LyricsSynchronizationEngine.evaluate(document: wordDoc, at: 2.0, wordLevelSyncEnabled: true)
        engine.sync(trackKey: key, document: wordDoc, syncState: sIntro, position: 2.0, wordLevelEnabled: true, atMotionTime: 2.0)
        #expect(engine.tokens.isEmpty)

        // 2. At t=5.1 only words 0 and 1 are revealed (never words 2, 3 or future lines)
        let sWord1 = LyricsSynchronizationEngine.evaluate(document: wordDoc, at: 5.1, wordLevelSyncEnabled: true)
        engine.sync(trackKey: key, document: wordDoc, syncState: sWord1, position: 5.1, wordLevelEnabled: true, atMotionTime: 5.1)
        #expect(engine.tokens.count == 2)
        #expect(engine.tokens.map(\.text) == ["Midnight", "reflections"])
        #expect(engine.activeTokenID == "K-0-W1")

        // 3. Instrumental break clears active highlight and adds no fake tokens
        let sInst = LyricsSynchronizationEngine.evaluate(document: wordDoc, at: 8.5, wordLevelSyncEnabled: true)
        engine.sync(trackKey: key, document: wordDoc, syncState: sInst, position: 8.5, wordLevelEnabled: true, atMotionTime: 8.5)
        #expect(engine.tokens.count == 2)
        #expect(engine.activeTokenID == nil)

        // 4. Mid-song forward jump resets past tokens and reveals only active cue without replaying skipped verses
        let sLate = LyricsSynchronizationEngine.evaluate(document: wordDoc, at: 30.9, wordLevelSyncEnabled: true)
        engine.sync(trackKey: key, document: wordDoc, syncState: sLate, position: 30.9, wordLevelEnabled: true, atMotionTime: 30.9)
        #expect(engine.tokens.allSatisfy { $0.lineID == sLate.activeLineIndex })

        // 5. Continuous progression through many lines enforces <= 26 token clutter cap and rich typographic/motion diversity
        for step in 0..<45 {
            let pos = 31.0 + Double(step) * 0.45
            let st = LyricsSynchronizationEngine.evaluate(document: wordDoc, at: pos, wordLevelSyncEnabled: true)
            engine.sync(trackKey: key, document: wordDoc, syncState: st, position: pos, wordLevelEnabled: true, atMotionTime: pos)
            #expect(engine.tokens.count <= 26)
        }
        #expect(Set(engine.tokens.map(\.voice)).count >= 2)
        #expect(Set(engine.tokens.map(\.motionStyle)).count >= 2)

        // 6. Backward seek prunes future tokens strictly
        let sBack = LyricsSynchronizationEngine.evaluate(document: wordDoc, at: 5.1, wordLevelSyncEnabled: true)
        engine.sync(trackKey: key, document: wordDoc, syncState: sBack, position: 5.1, wordLevelEnabled: true, atMotionTime: 52.0)
        #expect(engine.tokens.allSatisfy { $0.revealSongTime <= 5.101 })

        // 7. Line-level mode reveals clusters at exact line startTime without inventing future word timings
        let lineOnlyDoc = LyricsDocument(
            trackIdentityKey: "tr:lineonly",
            title: "Line",
            artist: "Art",
            lines: [LyricLine(id: 0, startTime: 3.0, endTime: 7.0, text: "Shadows dance through amber glass")],
            syncKind: .lineSynced,
            source: "Test"
        )
        let sLine = LyricsSynchronizationEngine.evaluate(document: lineOnlyDoc, at: 3.2, wordLevelSyncEnabled: false)
        engine.sync(trackKey: "tr:lineonly", document: lineOnlyDoc, syncState: sLine, position: 3.2, wordLevelEnabled: false, atMotionTime: 3.2)
        #expect(!engine.tokens.isEmpty)
        #expect(engine.tokens.allSatisfy { $0.revealSongTime == 3.0 && $0.isLineCluster })

        // 8. Coordinator pause freezes motion time cleanly
        let settings = SettingsManager(defaults: UserDefaults(suiteName: "lyrica.kinetic.pause.\(UUID().uuidString)")!)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lyrica-kin-\(UUID().uuidString)")
        let music = MusicDetectionService(settings: settings)
        let lyrics = LyricsRetrievalService(cacheDirectory: tempDir, providers: [])
        let coord = LyricsPlaybackCoordinator(musicService: music, lyricsService: lyrics, settings: settings)
        let track = TrackMetadata(id: "sp:kin:1", title: "Kin", artist: "Art", duration: 180, platform: .spotify)
        music.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .playing, track: track, position: 5.0, isPositionReliable: true)
        )
        try? await Task.sleep(nanoseconds: 50_000_000)
        music.spotifyProvider.onSnapshotUpdate?(
            PlayerSnapshot(platform: .spotify, state: .paused, track: track, position: 5.05, isPositionReliable: true)
        )
        let frozen1 = coord.currentKineticMotionTime()
        try? await Task.sleep(nanoseconds: 60_000_000)
        let frozen2 = coord.currentKineticMotionTime()
        #expect(abs(frozen1 - frozen2) < 0.001)
    }
}
