import Testing
@testable import Lyrica

@Suite("Lyrics Matcher Tests")
struct LyricsMatcherTests {
    @Test("Cleans track title clutter without altering core title")
    func cleanTrackTitleStripsNoise() {
        #expect(
            LyricsMatcher.cleanTrackTitle("Blinding Lights (Official Audio)") == "Blinding Lights"
        )
        #expect(
            LyricsMatcher.cleanTrackTitle("Bohemian Rhapsody (Remastered 2011)") == "Bohemian Rhapsody"
        )
    }

    @Test("Rejects duration mismatch and prefers synced candidate")
    func rejectsDurationMismatchAndPrefersSynced() {
        let wrongLiveVersion = LyricsCandidate(
            trackName: "Starlight",
            artistName: "Muse",
            duration: 320,
            syncedLyrics: "[00:10.00]Wrong live"
        )
        let plainExact = LyricsCandidate(
            trackName: "Starlight",
            artistName: "Muse",
            duration: 240,
            plainLyrics: "Far away"
        )
        let syncedExact = LyricsCandidate(
            trackName: "Starlight",
            artistName: "Muse",
            duration: 241,
            syncedLyrics: "[00:15.00]Far away"
        )

        let selected = LyricsMatcher.selectBestCandidate(
            from: [wrongLiveVersion, plainExact, syncedExact],
            title: "Starlight",
            artist: "Muse",
            duration: 240
        )

        #expect(selected?.syncedLyrics == "[00:15.00]Far away")
    }

    @Test("Rejects wrong song with identical title but different artist")
    func rejectsWrongArtistWithSameTitle() {
        let wrongArtist = LyricsCandidate(
            trackName: "Hello",
            artistName: "Lionel Richie",
            duration: 250,
            syncedLyrics: "[00:10.00]Is it me you're looking for"
        )
        let selected = LyricsMatcher.selectBestCandidate(
            from: [wrongArtist],
            title: "Hello",
            artist: "Adele",
            duration: 295
        )
        #expect(selected == nil)
    }

    @Test("Matches collaboration artist formatting differences")
    func matchesCollabArtistVariants() {
        let candidate = LyricsCandidate(
            trackName: "For A Reason",
            artistName: "Karan Aujla & Ikky",
            albumName: "P-POP CULTURE",
            duration: 189,
            syncedLyrics: "[00:06.52]Tere ton meri na"
        )
        let selected = LyricsMatcher.selectBestCandidate(
            from: [candidate],
            title: "For A Reason",
            artist: "Karan Aujla and Ikky",
            duration: 188
        )
        #expect(selected != nil)
        #expect(LyricsMatcher.primaryArtist(from: "Karan Aujla and Ikky") == "Karan Aujla")
    }

    @Test("Matches YouTube Music collab & Topic artists across mild video duration variance")
    func matchesCollabAndMildDurationOffsetPreferringSynced() {
        let plainLong = LyricsCandidate(
            id: 1,
            trackName: "FREAKED OUT",
            artistName: "Fat Papi",
            duration: 171,
            plainLyrics: "La-la\nLa-la"
        )
        let syncedStudio = LyricsCandidate(
            id: 2,
            trackName: "FREAKED OUT",
            artistName: "Fat Papi",
            duration: 158,
            syncedLyrics: "[00:02.76]La-la\n[00:05.59]La-la"
        )
        let selected = LyricsMatcher.selectBestCandidate(
            from: [plainLong, syncedStudio],
            title: "FREAKED OUT",
            artist: "Fat Papi and prodshushy",
            duration: 172
        )
        #expect(selected?.id == 2)
        #expect(LyricsMatcher.primaryArtist(from: "Fat Papi - Topic") == "Fat Papi")
    }

    @Test("Rejects mismatched live/acoustic/remix versions and selects matching recording version")
    func versionSpecificSelectionPreventsEarlyOrLateDrift() {
        let liveCut = LyricsCandidate(
            id: 10,
            trackName: "Hotel California (Live)",
            artistName: "Eagles",
            duration: 390,
            syncedLyrics: "[00:18.00]On a dark desert highway\n[00:22.10]Cool wind in my hair"
        )
        let acousticCut = LyricsCandidate(
            id: 11,
            trackName: "Hotel California (Acoustic)",
            artistName: "Eagles",
            duration: 392,
            syncedLyrics: "[00:12.50]On a dark desert highway\n[00:16.40]Cool wind in my hair"
        )
        let studioCut = LyricsCandidate(
            id: 12,
            trackName: "Hotel California",
            artistName: "Eagles",
            albumName: "Hotel California",
            duration: 391,
            syncedLyrics: "[00:52.10]On a dark desert highway\n[00:56.30]Cool wind in my hair\n[01:00.20]Warm smell of colitas\n[01:04.50]Rising up through the air\n[01:08.90]Up ahead in the distance\n[01:12.40]I saw a shimmering light\n[01:16.80]My head grew heavy and my sight grew dim\n[01:21.10]I had to stop for the night"
        )

        // Studio track must select studio LRC despite similar ~391s durations (avoids ~35s early live/acoustic drift)
        let selectedStudio = LyricsMatcher.selectBestCandidate(
            from: [liveCut, acousticCut, studioCut],
            title: "Hotel California",
            artist: "Eagles",
            duration: 391
        )
        #expect(selectedStudio?.id == 12)

        // Acoustic track must prefer Acoustic version over studio
        let selectedAcoustic = LyricsMatcher.selectBestCandidate(
            from: [studioCut, acousticCut, liveCut],
            title: "Hotel California (Acoustic)",
            artist: "Eagles",
            duration: 392
        )
        #expect(selectedAcoustic?.id == 11)
    }

    @Test("Compares LRC timestamp precision and prefers sub-second complete lyrics over coarse/truncated tags")
    func comparesTimestampQualityAndPrecision() {
        let coarseWholeSecond = LyricsCandidate(
            id: 21,
            trackName: "AAAHH MEN!",
            artistName: "Doja Cat",
            albumName: "Unknown",
            duration: 194,
            syncedLyrics: "[00:21]He's a fight to the death\n[00:25]Next line\n[00:29]Third line\n[00:34]Fourth line\n[00:39]Fifth line"
        )
        let preciseSubSecond = LyricsCandidate(
            id: 22,
            trackName: "AAAHH MEN!",
            artistName: "Doja Cat",
            albumName: "Vie",
            duration: 194,
            syncedLyrics: """
            [00:00.82]She wants a man, a man she gets
            [00:04.86]First bridge line
            [00:14.23]Hahaha, hahaha
            [00:21.54]He's a fight to the death
            [00:25.64]Line five
            [00:29.88]Line six
            [00:34.12]Line seven
            [00:39.45]Line eight
            """
        )

        let chosen = LyricsMatcher.selectBestCandidate(
            from: [coarseWholeSecond, preciseSubSecond],
            title: "AAAHH MEN!",
            artist: "Doja Cat",
            album: "Vie",
            duration: 194
        )
        #expect(chosen?.id == 22)
    }

    @Test("Does not misclassify song titles containing 'Live' outside version suffix")
    func preservesTitleWordsOutsideVersionSuffixes() {
        let song = LyricsCandidate(
            id: 30,
            trackName: "Live Forever",
            artistName: "Liam",
            duration: 210,
            syncedLyrics: "[00:10.50]Maybe\n[00:14.20]I don't really want to know"
        )
        let qualifiers = LyricsMatcher.extractVersionQualifiers(from: "Live Forever")
        #expect(qualifiers.distinct.isEmpty)

        let selected = LyricsMatcher.selectBestCandidate(
            from: [song],
            title: "Live Forever",
            artist: "Liam",
            duration: 210
        )
        #expect(selected?.id == 30)
    }

    @Test("Rejects mismatched recording version even when no exact studio match exists")
    func rejectsWrongVersionEvenWithoutStudioFallback() {
        let wrongLive = LyricsCandidate(
            id: 40,
            trackName: "Creep (Acoustic)",
            artistName: "Radiohead",
            duration: 238,
            syncedLyrics: "[00:10.00]When you were here before"
        )
        let selected = LyricsMatcher.selectBestCandidate(
            from: [wrongLive],
            title: "Creep",
            artist: "Radiohead",
            duration: 238
        )
        #expect(selected == nil)

        // When artist is missing and title is partial, reject ambiguous wrong song
        let partialTitle = LyricsMatcher.selectBestCandidate(
            from: [LyricsCandidate(id: 41, trackName: "Time After Time", artistName: "Other", duration: 240, syncedLyrics: "[00:10.00]Clock")],
            title: "Time",
            artist: "",
            duration: 0
        )
        #expect(partialTitle == nil)
    }
}
