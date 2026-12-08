import AppKit
import CoreImage
import CryptoKit
import Foundation
import ImageIO
import SwiftUI

/// Harmonious color palette extracted from album artwork.
public struct ArtworkPalette: Equatable, Sendable {
    public let deepBase: Color
    public let primary: Color
    public let secondary: Color
    public let accent: Color

    public static let fallback = ArtworkPalette(
        deepBase: Color(red: 0.05, green: 0.06, blue: 0.09),
        primary: Color(red: 0.16, green: 0.22, blue: 0.34),
        secondary: Color(red: 0.24, green: 0.18, blue: 0.32),
        accent: Color(red: 0.34, green: 0.44, blue: 0.58)
    )
}

public struct LoadedArtwork: Equatable {
    public let trackIdentityKey: String
    public let visualKey: String
    public let image: NSImage?
    public let thumbnailImage: NSImage?
    public let palette: ArtworkPalette
    public let sourceDescription: String
    public let pixelDimensions: String

    public init(
        trackIdentityKey: String,
        visualKey: String? = nil,
        image: NSImage?,
        thumbnailImage: NSImage? = nil,
        palette: ArtworkPalette,
        sourceDescription: String,
        pixelDimensions: String
    ) {
        self.trackIdentityKey = trackIdentityKey
        self.visualKey = visualKey ?? trackIdentityKey
        self.image = image
        self.thumbnailImage = thumbnailImage ?? image
        self.palette = palette
        self.sourceDescription = sourceDescription
        self.pixelDimensions = pixelDimensions
    }

    public static func == (lhs: LoadedArtwork, rhs: LoadedArtwork) -> Bool {
        lhs.trackIdentityKey == rhs.trackIdentityKey &&
        lhs.visualKey == rhs.visualKey &&
        lhs.palette == rhs.palette &&
        lhs.pixelDimensions == rhs.pixelDimensions &&
        (lhs.image != nil) == (rhs.image != nil)
    }
}

/// Loads, caches, upgrades, and extracts refined dominant color palettes from album artwork.
@MainActor
public final class AlbumArtworkService: ObservableObject {
    @Published public private(set) var currentArtwork = LoadedArtwork(
        trackIdentityKey: "",
        visualKey: "",
        image: nil,
        palette: .fallback,
        sourceDescription: "Idle",
        pixelDimensions: "-"
    )
    @Published public private(set) var retrievalStatus: String = "Idle"
    @Published public private(set) var lastError: String?

    private var memoryCache: [String: LoadedArtwork] = [:]
    private var urlMemoryCache: [String: LoadedArtwork] = [:]
    private let cacheDirectory: URL
    private let session: URLSession
    private var activeTask: Task<Void, Never>?
    private var activeRequestToken = UUID()
    private var activeTrack: TrackMetadata?
    private var lastAttemptedURLByTrack: [String: URL] = [:]

    public init(cacheDirectory: URL? = nil, session: URLSession = .shared) {
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.cacheDirectory = appSupport.appendingPathComponent("Lyrica/ArtworkCache", isDirectory: true)
        }
        self.session = session
        try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
    }

    public func loadArtwork(for track: TrackMetadata?) {
        guard let track else {
            activeTask?.cancel()
            activeRequestToken = UUID()
            activeTrack = nil
            retrievalStatus = "Idle"
            lastError = nil
            currentArtwork = LoadedArtwork(
                trackIdentityKey: "",
                visualKey: "",
                image: nil,
                palette: .fallback,
                sourceDescription: "None",
                pixelDimensions: "-"
            )
            return
        }

        let key = track.identityKey
        let isSameTrack = activeTrack?.identityKey == key
        let urlUpgraded = track.artworkURL != nil && lastAttemptedURLByTrack[key] != track.artworkURL
        let hasEmbeddedForCurrent = isSameTrack && track.artworkData != nil && currentArtwork.trackIdentityKey == key && currentArtwork.image == nil

        if isSameTrack && currentArtwork.trackIdentityKey == key && currentArtwork.image != nil && !urlUpgraded {
            return
        }

        activeTrack = track
        if let url = track.artworkURL {
            lastAttemptedURLByTrack[key] = url
        }

        // 1. Track memory cache hit (skip only when a higher-res URL arrived)
        if let cached = memoryCache[key], cached.image != nil, !urlUpgraded {
            activeTask?.cancel()
            activeRequestToken = UUID()
            currentArtwork = cached
            retrievalStatus = "Memory cache (\(cached.pixelDimensions))"
            lastError = nil
            return
        }

        // 2. Shared cover URL memory cache hit (zero download/decode when adjacent tracks share album art)
        if let url = track.artworkURL, let urlCached = urlMemoryCache[url.absoluteString], urlCached.image != nil {
            activeTask?.cancel()
            activeRequestToken = UUID()
            let shared = LoadedArtwork(
                trackIdentityKey: key,
                visualKey: urlCached.visualKey,
                image: urlCached.image,
                thumbnailImage: urlCached.thumbnailImage,
                palette: urlCached.palette,
                sourceDescription: "Memory Cache (Shared)",
                pixelDimensions: urlCached.pixelDimensions
            )
            memoryCache[key] = shared
            currentArtwork = shared
            retrievalStatus = "Shared cover cache (\(shared.pixelDimensions))"
            lastError = nil
            return
        }

        // Preserve previous artwork briefly while waiting for initial catalog URL if track lacks embedded art yet
        if track.artworkData == nil && track.artworkURL == nil && !track.isEnriched && !hasEmbeddedForCurrent {
            activeTask?.cancel()
            activeRequestToken = UUID()
            retrievalStatus = "Waiting for catalog artwork…"
            return
        }

        activeTask?.cancel()
        let requestToken = UUID()
        activeRequestToken = requestToken
        retrievalStatus = "Loading artwork…"
        lastError = nil

        let artworkURLString = track.artworkURL?.absoluteString

        activeTask = Task { [weak self] in
            guard let self else { return }
            let (imageData, sourceDesc) = await self.resolveArtworkData(for: track)
            guard !Task.isCancelled, self.activeRequestToken == requestToken, self.activeTrack?.identityKey == key else {
                return
            }

            let prepared: PreparedArtwork? = await Task.detached(priority: .userInitiated) {
                guard let imageData else { return nil }
                return Self.prepareArtworkImages(from: imageData)
            }.value

            guard !Task.isCancelled, self.activeRequestToken == requestToken, self.activeTrack?.identityKey == key else {
                return
            }

            let loaded: LoadedArtwork
            if let prepared {
                let bgImage = NSImage(
                    cgImage: prepared.backgroundCG,
                    size: NSSize(width: prepared.backgroundCG.width, height: prepared.backgroundCG.height)
                )
                let thumbImage = NSImage(
                    cgImage: prepared.thumbnailCG,
                    size: NSSize(width: prepared.thumbnailCG.width, height: prepared.thumbnailCG.height)
                )
                let visualKey = artworkURLString ?? "\(key)::\(prepared.contentHash)"
                loaded = LoadedArtwork(
                    trackIdentityKey: key,
                    visualKey: visualKey,
                    image: bgImage,
                    thumbnailImage: thumbImage,
                    palette: prepared.palette,
                    sourceDescription: sourceDesc,
                    pixelDimensions: prepared.sizeText
                )
                self.retrievalStatus = "\(sourceDesc) • \(prepared.sizeText)"
                self.lastError = nil
                DiagnosticLogger.shared.log("Artwork", "Loaded \(prepared.sizeText) via \(sourceDesc) for '\(track.title)'")
                if let artworkURLString {
                    self.storeURLCache(loaded, urlKey: artworkURLString)
                }
            } else {
                // Keep existing artwork for the same track if an upgrade attempt failed
                if isSameTrack && self.currentArtwork.trackIdentityKey == key && self.currentArtwork.image != nil {
                    return
                }
                loaded = LoadedArtwork(
                    trackIdentityKey: key,
                    visualKey: "fallback::\(key)",
                    image: nil,
                    palette: .fallback,
                    sourceDescription: "Unavailable",
                    pixelDimensions: "-"
                )
                self.retrievalStatus = "Artwork unavailable"
            }

            self.storeTrackCache(loaded, key: key)
            self.currentArtwork = loaded
        }
    }

    private func storeTrackCache(_ artwork: LoadedArtwork, key: String) {
        if memoryCache.count >= 24 {
            memoryCache.removeAll(keepingCapacity: true)
        }
        memoryCache[key] = artwork
    }

    private func storeURLCache(_ artwork: LoadedArtwork, urlKey: String) {
        if urlMemoryCache.count >= 24 {
            urlMemoryCache.removeAll(keepingCapacity: true)
        }
        urlMemoryCache[urlKey] = artwork
    }

    public func retryIfMissing() {
        guard let track = activeTrack, currentArtwork.image == nil else { return }
        lastAttemptedURLByTrack.removeValue(forKey: track.identityKey)
        memoryCache.removeValue(forKey: track.identityKey)
        loadArtwork(for: track)
    }

    private func resolveArtworkData(for track: TrackMetadata) async -> (Data?, String) {
        if let embedded = track.artworkData, !embedded.isEmpty {
            return (embedded, "Player Embedded")
        }
        guard let url = track.artworkURL else {
            return (nil, "No URL")
        }

        let diskURL = cacheFileURL(for: url.absoluteString)
        if let diskData = try? Data(contentsOf: diskURL), !diskData.isEmpty {
            return (diskData, "Disk Cache")
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10

        for attempt in 0..<2 {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !data.isEmpty else {
                    throw URLError(.badServerResponse)
                }
                try? data.write(to: diskURL, options: .atomic)
                return (data, url.host ?? "Remote")
            } catch is CancellationError {
                return (nil, "Cancelled")
            } catch {
                lastError = error.localizedDescription
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
        }
        DiagnosticLogger.shared.log("Artwork", "Failed to download artwork for '\(track.title)': \(lastError ?? "unknown")", isError: true)
        return (nil, "Download Failed")
    }

    private func cacheFileURL(for urlString: String) -> URL {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent("\(hex).img")
    }

    // MARK: - Off-Main-Thread Pre-Decoded Sizing & Palette Extraction (nonisolated)

    private struct PreparedArtwork: @unchecked Sendable {
        let backgroundCG: CGImage
        let thumbnailCG: CGImage
        let palette: ArtworkPalette
        let sizeText: String
        let contentHash: String
    }

    private nonisolated static func prepareArtworkImages(from data: Data) -> PreparedArtwork? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let origW = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let origH = props?[kCGImagePropertyPixelHeight] as? Int ?? 0

        let bgOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 960,
            kCGImageSourceShouldCacheImmediately: true
        ]
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 384,
            kCGImageSourceShouldCacheImmediately: true
        ]

        guard let backgroundCG = CGImageSourceCreateThumbnailAtIndex(source, 0, bgOptions as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let thumbnailCG = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) ?? backgroundCG

        let palette = extractPalette(from: thumbnailCG)
        let dims = (origW > 0 && origH > 0) ? "\(origW)×\(origH)" : "\(backgroundCG.width)×\(backgroundCG.height)"
        let prefixDigest = SHA256.hash(data: data.prefix(4096))
        let contentHash = prefixDigest.prefix(8).map { String(format: "%02x", $0) }.joined()

        return PreparedArtwork(
            backgroundCG: backgroundCG,
            thumbnailCG: thumbnailCG,
            palette: palette,
            sizeText: dims,
            contentHash: contentHash
        )
    }

    private nonisolated static func extractPalette(from cgImage: CGImage) -> ArtworkPalette {
        let sampleSize = 40
        let bytesPerPixel = 4
        let bytesPerRow = sampleSize * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: sampleSize * sampleSize * bytesPerPixel)

        guard let context = CGContext(
            data: &pixels,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return .fallback
        }

        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        struct RGBSample {
            var r: Double
            var g: Double
            var b: Double
            var saturation: Double
            var brightness: Double
        }

        var samples: [RGBSample] = []
        samples.reserveCapacity(sampleSize * sampleSize)

        for idx in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[idx + 3]) / 255.0
            if alpha < 0.5 { continue }

            let r = Double(pixels[idx]) / 255.0
            let g = Double(pixels[idx + 1]) / 255.0
            let b = Double(pixels[idx + 2]) / 255.0

            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let sat = maxC > 0 ? (maxC - minC) / maxC : 0
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b

            if lum < 0.04 || lum > 0.94 { continue }
            samples.append(RGBSample(r: r, g: g, b: b, saturation: sat, brightness: lum))
        }

        guard !samples.isEmpty else { return .fallback }

        var buckets: [Int: (r: Double, g: Double, b: Double, weight: Double)] = [:]
        for s in samples {
            let qr = min(3, Int(s.r * 4.0))
            let qg = min(3, Int(s.g * 4.0))
            let qb = min(3, Int(s.b * 4.0))
            let key = (qr << 4) | (qg << 2) | qb
            let w = 1.0 + s.saturation * 2.2
            let current = buckets[key] ?? (0, 0, 0, 0)
            buckets[key] = (current.r + s.r * w, current.g + s.g * w, current.b + s.b * w, current.weight + w)
        }

        let ranked = buckets.values
            .sorted { $0.weight > $1.weight }
            .map { (r: $0.r / $0.weight, g: $0.g / $0.weight, b: $0.b / $0.weight) }

        let c1 = ranked.first ?? (0.18, 0.24, 0.36)
        let c2 = ranked.dropFirst().first(where: { colorDistance($0, c1) > 0.18 }) ?? ranked.dropFirst().first ?? c1
        let c3 = ranked.dropFirst(2).first(where: { colorDistance($0, c1) > 0.22 && colorDistance($0, c2) > 0.18 }) ?? c2

        let deepBase = Color(
            red: max(0.03, c1.r * 0.22),
            green: max(0.03, c1.g * 0.22),
            blue: max(0.04, c1.b * 0.25)
        )

        let primary = tonedColor(r: c1.r, g: c1.g, b: c1.b, minLuma: 0.14, maxLuma: 0.52)
        let secondary = tonedColor(r: c2.r, g: c2.g, b: c2.b, minLuma: 0.14, maxLuma: 0.50)
        let accent = tonedColor(r: c3.r, g: c3.g, b: c3.b, minLuma: 0.26, maxLuma: 0.68)

        return ArtworkPalette(deepBase: deepBase, primary: primary, secondary: secondary, accent: accent)
    }

    private nonisolated static func colorDistance(_ a: (r: Double, g: Double, b: Double), _ b: (r: Double, g: Double, b: Double)) -> Double {
        let dr = a.r - b.r
        let dg = a.g - b.g
        let db = a.b - b.b
        return sqrt(dr * dr + dg * dg + db * db)
    }

    private nonisolated static func tonedColor(r: Double, g: Double, b: Double, minLuma: Double, maxLuma: Double) -> Color {
        let luma = max(0.001, 0.2126 * r + 0.7152 * g + 0.0722 * b)
        var nr = r
        var ng = g
        var nb = b
        if luma < minLuma {
            let scale = minLuma / luma
            nr = min(1, r * scale)
            ng = min(1, g * scale)
            nb = min(1, b * scale)
        } else if luma > maxLuma {
            let scale = maxLuma / luma
            nr = r * scale
            ng = g * scale
            nb = b * scale
        }
        return Color(red: nr, green: ng, blue: nb)
    }
}
