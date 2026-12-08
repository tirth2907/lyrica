import CryptoKit
import Foundation

/// Secondary metadata enrichment service backed by the public iTunes Search API.
/// Fills missing album, genre, release date, track URL, and ultra-high-resolution artwork
/// while preserving primary player metadata as the source of truth.
@MainActor
public final class MetadataEnrichmentService: ObservableObject {
    @Published public private(set) var lastStatus: String = "Idle"
    @Published public private(set) var lastError: String?

    private struct ITunesSearchResponse: Decodable {
        let results: [ITunesTrack]
    }

    private struct ITunesTrack: Codable {
        let trackId: Int?
        let collectionId: Int?
        let artistName: String?
        let collectionName: String?
        let trackName: String?
        let trackViewUrl: String?
        let artworkUrl100: String?
        let releaseDate: String?
        let primaryGenreName: String?
        let trackNumber: Int?
        let trackTimeMillis: Double?
    }

    private var memoryCache: [String: TrackMetadata] = [:]
    private let cacheDirectory: URL
    private let session: URLSession

    public init(cacheDirectory: URL? = nil, session: URLSession = .shared) {
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.cacheDirectory = appSupport.appendingPathComponent("Lyrica/MetadataCache", isDirectory: true)
        }
        self.session = session
        try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
    }

    /// Enriches `track` without overwriting existing primary player fields.
    public func enrich(_ track: TrackMetadata) async -> TrackMetadata {
        let key = track.identityKey
        if let cached = memoryCache[key] {
            lastStatus = "Cache hit (\(track.title))"
            return merge(primary: track, withCached: cached)
        }

        if let disk = readFromDisk(key: key) {
            let merged = apply(itunes: disk, onto: track)
            memoryCache[key] = merged
            lastStatus = "Disk cache hit (\(track.title))"
            return merged
        }

        guard !track.title.isEmpty else { return track }

        lastStatus = "Querying iTunes catalog…"
        lastError = nil

        let queryTerm = buildSearchTerm(title: track.title, artist: track.artist)
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: queryTerm),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "8")
        ]
        guard let url = components.url else { return track }

        var request = URLRequest(url: url)
        request.timeoutInterval = 7
        request.setValue("Lyrica/1.0 (macOS)", forHTTPHeaderField: "User-Agent")

        for attempt in 0..<2 {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    throw URLError(.badServerResponse)
                }
                let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
                if let best = selectBestMatch(from: decoded.results, for: track) {
                    writeToDisk(best, key: key)
                    let enriched = apply(itunes: best, onto: track)
                    memoryCache[key] = enriched
                    lastStatus = "Enriched via iTunes (\(best.collectionName ?? "Catalog"))"
                    DiagnosticLogger.shared.log("Metadata", "Enriched '\(track.title)' via iTunes Search")
                    return enriched
                } else {
                    lastStatus = "Primary metadata only (no close catalog match)"
                    return track
                }
            } catch is CancellationError {
                return track
            } catch {
                lastError = error.localizedDescription
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                }
            }
        }

        lastStatus = "Enrichment failed (using primary metadata)"
        DiagnosticLogger.shared.log("Metadata", "Enrichment failed for '\(track.title)': \(lastError ?? "unknown")", isError: true)
        return track
    }

    private func buildSearchTerm(title: String, artist: String) -> String {
        let cleanTitle = LyricsMatcher.cleanTrackTitle(title)
        let cleanArtist = artist
            .replacingOccurrences(of: " - Topic", with: "")
            .replacingOccurrences(of: " and ", with: " ")
            .replacingOccurrences(of: " & ", with: " ")
        return "\(cleanTitle) \(cleanArtist)".trimmingCharacters(in: .whitespaces)
    }

    private func selectBestMatch(from candidates: [ITunesTrack], for track: TrackMetadata) -> ITunesTrack? {
        let targetTitle = LyricsMatcher.normalizeForComparison(track.title)
        let targetArtist = LyricsMatcher.normalizeForComparison(track.artist)
        guard !targetTitle.isEmpty else { return nil }

        var best: (item: ITunesTrack, score: Double)?

        for item in candidates {
            let candTitle = LyricsMatcher.normalizeForComparison(item.trackName ?? "")
            let candArtist = LyricsMatcher.normalizeForComparison(item.artistName ?? "")

            let titleSim = LyricsMatcher.tokenSimilarity(targetTitle, candTitle)
            guard titleSim >= 0.55 else { continue }

            var score = titleSim * 100.0

            if !targetArtist.isEmpty {
                let artistSim = LyricsMatcher.artistSimilarity(targetArtist, candArtist)
                guard artistSim >= 0.35 else { continue }
                score += artistSim * 70.0
            }

            if track.duration > 15, let ms = item.trackTimeMillis, ms > 0 {
                let diff = abs(ms / 1000.0 - track.duration)
                guard diff <= 12.0 else { continue }
                score += max(0, 30.0 - diff * 3.0)
            }

            if best == nil || score > best!.score {
                best = (item, score)
            }
        }

        return best?.item
    }

    private func apply(itunes: ITunesTrack, onto primary: TrackMetadata) -> TrackMetadata {
        let highResArtURL: URL? = itunes.artworkUrl100.flatMap { raw in
            let upgraded = raw
                .replacingOccurrences(of: "100x100bb", with: "1200x1200bb")
                .replacingOccurrences(of: "100x100", with: "1200x1200")
            return URL(string: upgraded)
        }

        let formattedYear: String? = itunes.releaseDate.flatMap { iso in
            iso.count >= 4 ? String(iso.prefix(4)) : nil
        }

        // Prefer primary artworkData (e.g., embedded Apple Music art) or high-res iTunes URL over low-res thumbnails
        let chosenArtURL: URL?
        if primary.artworkData != nil {
            chosenArtURL = primary.artworkURL ?? highResArtURL
        } else if primary.platform == .youtubeMusic {
            // Upgrade low-res YouTube thumbnails to 1200x1200 official album art when available
            chosenArtURL = highResArtURL ?? primary.artworkURL
        } else {
            chosenArtURL = primary.artworkURL ?? highResArtURL
        }

        return primary.mergingSecondary(
            album: itunes.collectionName,
            artworkURL: chosenArtURL,
            trackURL: itunes.trackViewUrl.flatMap(URL.init(string:)),
            albumID: itunes.collectionId.map(String.init),
            releaseInfo: formattedYear,
            genre: itunes.primaryGenreName,
            trackNumber: itunes.trackNumber,
            duration: itunes.trackTimeMillis.map { $0 / 1000.0 }
        )
    }

    private func merge(primary: TrackMetadata, withCached cached: TrackMetadata) -> TrackMetadata {
        primary.mergingSecondary(
            album: cached.album,
            artworkURL: primary.artworkData != nil ? (primary.artworkURL ?? cached.artworkURL) : (cached.artworkURL ?? primary.artworkURL),
            trackURL: cached.trackURL,
            albumID: cached.albumID,
            releaseInfo: cached.releaseInfo,
            genre: cached.genre,
            trackNumber: cached.trackNumber,
            duration: cached.duration
        )
    }

    private func cacheFileURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent("\(hex).json")
    }

    private func readFromDisk(key: String) -> ITunesTrack? {
        let url = cacheFileURL(for: key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ITunesTrack.self, from: data)
    }

    private func writeToDisk(_ item: ITunesTrack, key: String) {
        let url = cacheFileURL(for: key)
        if let data = try? JSONEncoder().encode(item) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
