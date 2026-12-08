import Foundation
import Testing
@testable import Lyrica

@Suite("Cache and Idle Service Tests")
struct LyricsCacheAndIdleTests {
    @Test("IOKit HID idle time returns valid non-negative duration")
    func systemIdleTimeIsValid() {
        let idle = SystemIdleService.systemIdleSeconds()
        #expect(idle.isFinite)
        #expect(idle >= 0)
    }

    @Test("LyricsRetrievalService caches embedded fallback to disk and reuses it")
    @MainActor
    func diskCacheRoundTrip() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lyrica-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let track = TrackMetadata(
            id: "test-cache-1",
            title: "Unique Cache Song XYZ",
            artist: "Unique Artist XYZ",
            album: "Test Album",
            duration: 180,
            platform: .appleMusic
        )

        let service1 = LyricsRetrievalService(cacheDirectory: tempDir)
        let firstDoc = await service1.loadLyrics(for: track) {
            "[00:02.00]Cached line one\n[00:08.00]Cached line two"
        }
        #expect(firstDoc.syncKind == .lineSynced)
        #expect(firstDoc.lines.count == 2)

        // Second instance with empty memory cache must load straight from disk cache
        let service2 = LyricsRetrievalService(cacheDirectory: tempDir)
        let secondDoc = await service2.loadLyrics(for: track) {
            nil
        }
        #expect(secondDoc.syncKind == .lineSynced)
        #expect(secondDoc.lines.count == 2)
        #expect(secondDoc.lines[0].text == "Cached line one")
    }

    @Test("Metadata secondary merge preserves primary fields and fills missing ones")
    func metadataMergePreservesPrimary() {
        let primary = TrackMetadata(
            id: "ytm:123",
            title: "For A Reason",
            artist: "Karan Aujla and Ikky",
            album: "",
            duration: 188,
            platform: .youtubeMusic
        )
        let merged = primary.mergingSecondary(
            album: "P-POP CULTURE",
            artworkURL: URL(string: "https://example.com/1200x1200.jpg"),
            releaseInfo: "2025",
            genre: "Punjabi Pop"
        )
        #expect(merged.title == "For A Reason")
        #expect(merged.artist == "Karan Aujla and Ikky")
        #expect(merged.album == "P-POP CULTURE")
        #expect(merged.genre == "Punjabi Pop")
        #expect(merged.releaseInfo == "2025")
        #expect(merged.artworkURL?.absoluteString == "https://example.com/1200x1200.jpg")
    }

    @Test("Cached unsynced lyrics automatically upgrade to synced when provider matches")
    @MainActor
    func unsyncedCacheUpgradesToSynced() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lyrica-upgrade-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let track = TrackMetadata(
            id: "ytm:upgrade",
            title: "FREAKED OUT",
            artist: "Fat Papi and prodshushy",
            duration: 158,
            platform: .youtubeMusic
        )

        struct UnsyncedOnlyProvider: LyricsProvider {
            let name = "PlainFallback"
            func fetchLyrics(for track: TrackMetadata) async throws -> LyricsDocument? {
                LyricsDocument(
                    trackIdentityKey: track.identityKey,
                    title: track.title,
                    artist: track.artist,
                    lines: [],
                    plainLines: ["La-la"],
                    syncKind: .unsynced,
                    source: name
                )
            }
        }

        struct SyncedProvider: LyricsProvider {
            let name = "LRCLIB"
            func fetchLyrics(for track: TrackMetadata) async throws -> LyricsDocument? {
                LyricsDocument(
                    trackIdentityKey: track.identityKey,
                    title: track.title,
                    artist: track.artist,
                    lines: [LyricLine(id: 0, startTime: 2.76, endTime: 5.59, text: "La-la")],
                    syncKind: .lineSynced,
                    source: name
                )
            }
        }

        let service1 = LyricsRetrievalService(cacheDirectory: tempDir, providers: [UnsyncedOnlyProvider()])
        let plainDoc = await service1.loadLyrics(for: track)
        #expect(plainDoc.syncKind == .unsynced)

        let service2 = LyricsRetrievalService(cacheDirectory: tempDir, providers: [SyncedProvider()])
        let upgradedDoc = await service2.loadLyrics(for: track)
        #expect(upgradedDoc.syncKind == .lineSynced)
        #expect(upgradedDoc.lines.count == 1)
    }
}
