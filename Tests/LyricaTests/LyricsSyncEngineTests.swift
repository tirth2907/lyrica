import Testing
@testable import Lyrica

@Suite("Lyrics Synchronization Engine Tests")
struct LyricsSyncEngineTests {
    private func makeDocument() -> LyricsDocument {
        let wordsLine1 = [
            LyricWord(id: 0, text: "Sing", startTime: 10.0, endTime: 11.0),
            LyricWord(id: 1, text: "along", startTime: 11.0, endTime: 12.5),
            LyricWord(id: 2, text: "now", startTime: 12.5, endTime: 14.0)
        ]
        let lines = [
            LyricLine(id: 0, startTime: 10.0, endTime: 14.0, text: "Sing along now", words: wordsLine1),
            LyricLine(id: 1, startTime: 14.0, endTime: 19.0, text: "Next phrase"),
            LyricLine(id: 2, startTime: 19.0, endTime: 25.0, text: "Final phrase")
        ]
        return LyricsDocument(
            trackIdentityKey: "test",
            title: "Test",
            artist: "Artist",
            lines: lines,
            syncKind: .wordSynced,
            source: "Test"
        )
    }

    @Test("Detects song intro before first lyric")
    func introBeforeFirstLyric() {
        let doc = makeDocument()
        let state = LyricsSynchronizationEngine.evaluate(document: doc, at: 4.0, wordLevelSyncEnabled: true)
        #expect(state.activeLineIndex == nil)
        #expect(state.isInIntro)
        #expect(abs(state.introProgress - 0.4) < 0.01)
    }

    @Test("Supports word-level sync and forward/backward seek")
    func wordLevelSyncAndSeek() {
        let doc = makeDocument()

        let forward = LyricsSynchronizationEngine.evaluate(document: doc, at: 20.5, wordLevelSyncEnabled: true)
        #expect(forward.activeLineIndex == 2)
        #expect(forward.activeWordIndex == nil)

        let backward = LyricsSynchronizationEngine.evaluate(document: doc, at: 11.5, wordLevelSyncEnabled: true)
        #expect(backward.activeLineIndex == 0)
        #expect(backward.activeWordIndex == 1)
    }

    @Test("Falls back to line-level sync when word-level sync disabled")
    func wordLevelDisabledFallsBack() {
        let doc = makeDocument()
        let state = LyricsSynchronizationEngine.evaluate(document: doc, at: 11.5, wordLevelSyncEnabled: false)
        #expect(state.activeLineIndex == 0)
        #expect(state.activeWordIndex == nil)
    }
}
