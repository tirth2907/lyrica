import Combine
import CryptoKit
import Foundation

// MARK: - LRC & Enhanced LRC Parser

public enum LRCParser {
    private static let lineTagRegex = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
    private static let wordTagRegex = try! NSRegularExpression(pattern: #"<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>"#)
    private static let offsetRegex = try! NSRegularExpression(pattern: #"\[offset:\s*([+-]?\d+)\]"#, options: .caseInsensitive)

    public static func parse(
        _ rawLRC: String,
        trackDuration: TimeInterval = 0
    ) -> (lines: [LyricLine], hasWordTimings: Bool) {
        let normalized = rawLRC.replacingOccurrences(of: "\r\n", with: "\n")
        var offsetSeconds: TimeInterval = 0

        if let match = offsetRegex.firstMatch(in: normalized, range: NSRange(normalized.startIndex..., in: normalized)),
           let range = Range(match.range(at: 1), in: normalized),
           let offsetMs = Double(normalized[range]) {
            offsetSeconds = offsetMs / 1000.0
        }

        struct RawEntry {
            let startTime: TimeInterval
            let body: String
        }

        var entries: [RawEntry] = []

        for rawLine in normalized.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)
            let matches = lineTagRegex.matches(in: line, range: fullRange)
            guard !matches.isEmpty else { continue }

            var leadingTimes: [TimeInterval] = []
            var bodyStart = 0
            for match in matches {
                if match.range.location == bodyStart {
                    if let t = parseTimestamp(match: match, in: nsLine) {
                        leadingTimes.append(max(0, t - offsetSeconds))
                    }
                    bodyStart = match.range.location + match.range.length
                } else {
                    break
                }
            }

            guard !leadingTimes.isEmpty else { continue }
            let body = nsLine.substring(from: bodyStart).trimmingCharacters(in: .whitespaces)

            for time in leadingTimes {
                entries.append(RawEntry(startTime: time, body: body))
            }
        }

        // Stable sort by timestamp, placing non-empty lyrics after empty spacers if equal timestamp
        entries.sort {
            if abs($0.startTime - $1.startTime) < 0.001 {
                return $0.body.isEmpty && !$1.body.isEmpty
            }
            return $0.startTime < $1.startTime
        }

        var parsedLines: [LyricLine] = []
        var detectedWordTimings = false

        for index in entries.indices {
            let entry = entries[index]
            let nextStart: TimeInterval = index + 1 < entries.count
                ? entries[index + 1].startTime
                : max(entry.startTime + 5.0, trackDuration > entry.startTime ? trackDuration : entry.startTime + 5.0)

            let parsedWords = parseWords(in: entry.body, lineStart: entry.startTime, lineEnd: nextStart, offsetSeconds: offsetSeconds)
            if !parsedWords.isEmpty {
                detectedWordTimings = true
            }

            let plainText = stripWordTags(from: entry.body).trimmingCharacters(in: .whitespaces)
            let explicitInstrumental = plainText == "♪" || plainText.lowercased() == "[instrumental]" || plainText.lowercased() == "instrumental"

            if plainText.isEmpty {
                // Blank timestamped lines in LRC files (e.g. `[00:27.96]` right before `[00:27.96]Verse`)
                // are stanza dividers unless the gap before the next line is >= 4 seconds.
                guard nextStart - entry.startTime >= 4.0 else { continue }
                if let last = parsedLines.last, last.isInstrumental { continue }
                parsedLines.append(
                    LyricLine(
                        id: parsedLines.count,
                        startTime: entry.startTime,
                        endTime: max(entry.startTime, nextStart),
                        text: "•••",
                        words: [],
                        isInstrumental: true
                    )
                )
            } else if explicitInstrumental {
                if let last = parsedLines.last, last.isInstrumental { continue }
                parsedLines.append(
                    LyricLine(
                        id: parsedLines.count,
                        startTime: entry.startTime,
                        endTime: max(entry.startTime, nextStart),
                        text: "•••",
                        words: [],
                        isInstrumental: true
                    )
                )
            } else {
                // Inject an instrumental break indicator when there is a long musical interlude (> 12s)
                if let prev = parsedLines.last,
                   !prev.isInstrumental,
                   entry.startTime - prev.startTime > 12.0 {
                    let breakStart = prev.startTime + 4.5
                    if entry.startTime - breakStart >= 6.0 {
                        parsedLines[parsedLines.count - 1] = LyricLine(
                            id: prev.id,
                            startTime: prev.startTime,
                            endTime: breakStart,
                            text: prev.text,
                            words: prev.words,
                            isInstrumental: false
                        )
                        parsedLines.append(
                            LyricLine(
                                id: parsedLines.count,
                                startTime: breakStart,
                                endTime: entry.startTime,
                                text: "•••",
                                words: [],
                                isInstrumental: true
                            )
                        )
                    }
                }

                parsedLines.append(
                    LyricLine(
                        id: parsedLines.count,
                        startTime: entry.startTime,
                        endTime: max(entry.startTime + 0.4, nextStart),
                        text: plainText,
                        words: parsedWords,
                        isInstrumental: false
                    )
                )
            }
        }

        for i in parsedLines.indices {
            let nextStart = i + 1 < parsedLines.count
                ? parsedLines[i + 1].startTime
                : parsedLines[i].endTime
            let words = adjustWordEndTimes(parsedLines[i].words, lineEnd: nextStart)
            parsedLines[i] = LyricLine(
                id: i,
                startTime: parsedLines[i].startTime,
                endTime: max(parsedLines[i].startTime, nextStart),
                text: parsedLines[i].text,
                words: words,
                isInstrumental: parsedLines[i].isInstrumental
            )
        }

        return (parsedLines, detectedWordTimings)
    }

    private static func parseTimestamp(match: NSTextCheckingResult, in nsString: NSString) -> TimeInterval? {
        guard match.numberOfRanges >= 3 else { return nil }
        let minStr = nsString.substring(with: match.range(at: 1))
        let secStr = nsString.substring(with: match.range(at: 2))
        guard let minutes = Double(minStr), let seconds = Double(secStr) else { return nil }

        var fraction: Double = 0
        let fracRange = match.range(at: 3)
        if fracRange.location != NSNotFound && fracRange.length > 0 {
            let fracStr = nsString.substring(with: fracRange)
            if let val = Double(fracStr) {
                fraction = fracStr.count == 3 ? val / 1000.0 : (fracStr.count == 2 ? val / 100.0 : val / 10.0)
            }
        }
        return minutes * 60.0 + seconds + fraction
    }

    private static func parseWords(
        in body: String,
        lineStart: TimeInterval,
        lineEnd: TimeInterval,
        offsetSeconds: TimeInterval
    ) -> [LyricWord] {
        let nsBody = body as NSString
        let fullRange = NSRange(location: 0, length: nsBody.length)

        let angleMatches = wordTagRegex.matches(in: body, range: fullRange)
        let bracketMatches = angleMatches.isEmpty ? lineTagRegex.matches(in: body, range: fullRange) : []
        let matches = angleMatches.isEmpty ? bracketMatches : angleMatches

        guard !matches.isEmpty else { return [] }

        var tokens: [(time: TimeInterval, text: String)] = []

        if matches[0].range.location > 0 {
            let prefix = nsBody.substring(to: matches[0].range.location).trimmingCharacters(in: .whitespaces)
            if !prefix.isEmpty {
                tokens.append((lineStart, prefix))
            }
        }

        for idx in matches.indices {
            let match = matches[idx]
            guard let t = parseTimestamp(match: match, in: nsBody) else { continue }
            let adjusted = max(0, t - offsetSeconds)
            let start = match.range.location + match.range.length
            let end = idx + 1 < matches.count ? matches[idx + 1].range.location : nsBody.length
            let rawText = nsBody.substring(with: NSRange(location: start, length: max(0, end - start)))
                .trimmingCharacters(in: .whitespaces)
            if !rawText.isEmpty {
                tokens.append((adjusted, rawText))
            }
        }

        guard !tokens.isEmpty else { return [] }

        var words: [LyricWord] = []
        for i in tokens.indices {
            let start = tokens[i].time
            let end = i + 1 < tokens.count ? max(start, tokens[i + 1].time) : max(start + 0.25, lineEnd)
            words.append(LyricWord(id: i, text: tokens[i].text, startTime: start, endTime: end))
        }
        return words
    }

    private static func adjustWordEndTimes(_ words: [LyricWord], lineEnd: TimeInterval) -> [LyricWord] {
        guard !words.isEmpty else { return [] }
        return words.enumerated().map { idx, word in
            let nextEnd = idx + 1 < words.count ? words[idx + 1].startTime : max(word.startTime + 0.2, lineEnd)
            return LyricWord(id: word.id, text: word.text, startTime: word.startTime, endTime: max(word.startTime, nextEnd))
        }
    }

    private static func stripWordTags(from body: String) -> String {
        let step1 = wordTagRegex.stringByReplacingMatches(
            in: body,
            range: NSRange(location: 0, length: (body as NSString).length),
            withTemplate: ""
        )
        let step2 = lineTagRegex.stringByReplacingMatches(
            in: step1,
            range: NSRange(location: 0, length: (step1 as NSString).length),
            withTemplate: ""
        )
        return step2.replacingOccurrences(of: "  ", with: " ")
    }
}

// MARK: - Title Normalization & Candidate Scoring

public struct LyricsCandidate: Decodable, Sendable {
    public let id: Int?
    public let trackName: String?
    public let artistName: String?
    public let albumName: String?
    public let duration: Double?
    public let instrumental: Bool?
    public let plainLyrics: String?
    public let syncedLyrics: String?

    public init(
        id: Int? = nil,
        trackName: String?,
        artistName: String?,
        albumName: String? = nil,
        duration: Double?,
        instrumental: Bool? = false,
        plainLyrics: String? = nil,
        syncedLyrics: String? = nil
    ) {
        self.id = id
        self.trackName = trackName
        self.artistName = artistName
        self.albumName = albumName
        self.duration = duration
        self.instrumental = instrumental
        self.plainLyrics = plainLyrics
        self.syncedLyrics = syncedLyrics
    }
}

public enum LyricsMatcher {
    private static let clutterPatterns = [
        #"\(official\s*(music\s*)?video\)"#,
        #"\(official\s*audio\)"#,
        #"\(lyric\s*video\)"#,
        #"\(lyrics\)"#,
        #"\(visualizer\)"#,
        #"\[official\s*(music\s*)?video\]"#,
        #"\(audio\)"#,
        #"\(explicit\)"#,
        #"\[explicit\]"#,
        #"\(remaster(ed)?(\s*\d{4})?\)"#,
        #"\[remaster(ed)?(\s*\d{4})?\]"#,
        #"\((feat\.|ft\.)[^)]*\)"#,
        #"\[(feat\.|ft\.)[^\]]*\]"#,
        #"\s+-\s*(remaster(ed)?(\s*\d{4})?|single version|radio edit|album version)$"#
    ]

    public static func cleanTrackTitle(_ title: String) -> String {
        var cleaned = title
        for pattern in clutterPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(location: 0, length: (cleaned as NSString).length)
                cleaned = regex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
            }
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func cleanArtistName(_ artist: String) -> String {
        var cleaned = artist
        for suffix in [" - Topic", " VEVO", " Official"] {
            if let range = cleaned.range(of: suffix, options: [.caseInsensitive, .anchored, .backwards]) {
                cleaned.removeSubrange(range)
            }
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func primaryArtist(from artist: String) -> String {
        let separators = [" and ", " & ", ", ", " • ", " × ", " x ", " vs. ", " vs ", " feat. ", " ft. ", " featuring ", " with ", " / "]
        var current = cleanArtistName(artist)
        for sep in separators {
            if let range = current.range(of: sep, options: .caseInsensitive) {
                current = String(current[..<range.lowerBound])
            }
        }
        return current.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func normalizeForComparison(_ value: String) -> String {
        let preCleaned = value
            .replacingOccurrences(of: " - Topic", with: "", options: .caseInsensitive)
        let folded = cleanTrackTitle(preCleaned)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
        let allowed = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == " " ? Character($0) : " " }
        return String(allowed)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static let distinctVersionKeywords: [(pattern: String, canonical: String)] = [
        ("trending version", "trending"),
        ("radio edit", "radio edit"),
        ("single version", "single version"),
        ("club mix", "club mix"),
        ("speed up", "sped up"),
        ("sped up", "sped up"),
        ("slowed", "slowed"),
        ("reverb", "reverb"),
        ("nightcore", "nightcore"),
        ("unplugged", "unplugged"),
        ("acoustic", "acoustic"),
        ("instrumental", "instrumental"),
        ("karaoke", "karaoke"),
        ("extended", "extended"),
        ("remix", "remix"),
        ("reprise", "reprise"),
        ("lo-fi", "lofi"),
        ("lofi", "lofi"),
        ("live", "live"),
        ("demo", "demo")
    ]

    private static let minorEditionKeywords: [(pattern: String, canonical: String)] = [
        ("remastered", "remastered"),
        ("remaster", "remastered"),
        ("album version", "album version"),
        ("deluxe", "deluxe"),
        ("clean", "clean")
    ]

    private static let suffixClauseRegex = try! NSRegularExpression(
        pattern: #"\(([^)]+)\)|\[([^\]]+)\]|(?:\s+-\s+(.+))$"#,
        options: .caseInsensitive
    )

    private static let lrcTagPrecisionRegex = try! NSRegularExpression(
        pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#
    )

    public struct VersionQualifiers: Equatable, Sendable {
        public let distinct: Set<String>
        public let minor: Set<String>
    }

    public struct LRCQualityMetrics: Sendable {
        public let lineCount: Int
        public let subSecondCount: Int
        public let wordTagCount: Int
        public let firstTimestamp: TimeInterval?
        public let lastTimestamp: TimeInterval?
        public let scoreAdjustment: Double
        public let precisionNote: String
    }

    /// Extracts recording version qualifiers exclusively from parenthetical, bracketed, or trailing `- ...` suffixes
    /// so song titles like "Live Forever" are not misclassified as live recordings.
    public static func extractVersionQualifiers(from title: String) -> VersionQualifiers {
        let ns = title as NSString
        let matches = suffixClauseRegex.matches(in: title, range: NSRange(location: 0, length: ns.length))
        var clauses: [String] = []
        for match in matches {
            for group in 1..<match.numberOfRanges {
                let r = match.range(at: group)
                if r.location != NSNotFound && r.length > 0 {
                    clauses.append(ns.substring(with: r).lowercased())
                }
            }
        }
        guard !clauses.isEmpty else {
            return VersionQualifiers(distinct: [], minor: [])
        }
        let joined = " " + clauses.joined(separator: " | ") + " "
        var distinct = Set<String>()
        for entry in distinctVersionKeywords where joined.range(of: #"\b\#(NSRegularExpression.escapedPattern(for: entry.pattern))\b"#, options: .regularExpression) != nil {
            distinct.insert(entry.canonical)
        }
        var minor = Set<String>()
        for entry in minorEditionKeywords where joined.range(of: #"\b\#(NSRegularExpression.escapedPattern(for: entry.pattern))\b"#, options: .regularExpression) != nil {
            minor.insert(entry.canonical)
        }
        return VersionQualifiers(distinct: distinct, minor: minor)
    }

    /// Evaluates sub-second precision, enhanced word timings, line count coverage, and end-span sanity of raw LRC.
    public static func analyzeLRCQuality(_ rawLRC: String?, candidateDuration: TimeInterval?) -> LRCQualityMetrics {
        guard let raw = rawLRC, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return LRCQualityMetrics(
                lineCount: 0,
                subSecondCount: 0,
                wordTagCount: 0,
                firstTimestamp: nil,
                lastTimestamp: nil,
                scoreAdjustment: 0,
                precisionNote: "Untimed"
            )
        }

        var lineCount = 0
        var subSecondCount = 0
        var wordTagCount = 0
        var firstTime: TimeInterval?
        var lastTime: TimeInterval?

        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let nsLine = trimmed as NSString
            let matches = lrcTagPrecisionRegex.matches(in: trimmed, range: NSRange(location: 0, length: nsLine.length))
            guard let firstMatch = matches.first, firstMatch.range.location == 0 else { continue }

            let bodyAfterTags = nsLine.substring(from: matches.last!.range.location + matches.last!.range.length)
                .trimmingCharacters(in: .whitespaces)
            if bodyAfterTags.isEmpty { continue }

            let minVal = Double(nsLine.substring(with: firstMatch.range(at: 1))) ?? 0
            let secVal = Double(nsLine.substring(with: firstMatch.range(at: 2))) ?? 0
            let fracRange = firstMatch.range(at: 3)
            var frac: Double = 0
            if fracRange.location != NSNotFound && fracRange.length > 0 {
                subSecondCount += 1
                let fStr = nsLine.substring(with: fracRange)
                if let fVal = Double(fStr) {
                    frac = fStr.count == 3 ? fVal / 1000.0 : (fStr.count == 2 ? fVal / 100.0 : fVal / 10.0)
                }
            }

            let t = minVal * 60.0 + secVal + frac
            if firstTime == nil { firstTime = t }
            lastTime = t
            lineCount += 1

            if trimmed.contains("<") && trimmed.contains(">") {
                wordTagCount += 1
            }
        }

        var adj = 0.0
        let subRatio = lineCount > 0 ? Double(subSecondCount) / Double(lineCount) : 0
        if subRatio >= 0.75 {
            adj += 26.0
        } else if subSecondCount == 0 && lineCount >= 4 {
            adj -= 24.0
        }

        if wordTagCount > 0 {
            adj += 18.0
        }

        if let dur = candidateDuration, dur > 60, lineCount < 5 {
            adj -= 40.0
        } else if lineCount >= 8 {
            adj += 15.0
        }

        if let dur = candidateDuration, dur > 30, let last = lastTime, last > dur + 10.0 {
            adj -= 45.0
        }

        // Mild tie-breaker preferring complete intros over truncated opening verses
        if let first = firstTime, first <= 15.0, lineCount >= 12 {
            adj += 6.0
        }

        let note: String
        if wordTagCount > 0 {
            note = "Word-level • 10ms resolution (\(lineCount) lines)"
        } else if subRatio >= 0.5 {
            note = "Sub-second LRC • 10ms resolution (\(lineCount) lines)"
        } else {
            note = "Coarse whole-second LRC tags (\(lineCount) lines)"
        }

        return LRCQualityMetrics(
            lineCount: lineCount,
            subSecondCount: subSecondCount,
            wordTagCount: wordTagCount,
            firstTimestamp: firstTime,
            lastTimestamp: lastTime,
            scoreAdjustment: adj,
            precisionNote: note
        )
    }

    /// Returns true only when `/api/get` matches duration tightly, preserves version identity, and uses sub-second tags.
    public static func isHighConfidenceExactMatch(_ candidate: LyricsCandidate, for track: TrackMetadata) -> Bool {
        let targetVersions = extractVersionQualifiers(from: track.title)
        let candVersions = extractVersionQualifiers(from: candidate.trackName ?? "")
        guard targetVersions.distinct == candVersions.distinct else { return false }

        if track.duration > 1 {
            guard let candDur = candidate.duration, candDur > 1, abs(candDur - track.duration) <= 1.8 else {
                return false
            }
        }

        let quality = analyzeLRCQuality(candidate.syncedLyrics, candidateDuration: candidate.duration)
        guard quality.lineCount >= 8 else { return false }
        let subRatio = Double(quality.subSecondCount) / Double(max(1, quality.lineCount))
        return subRatio >= 0.75
    }

    public static func selectBestCandidate(
        from candidates: [LyricsCandidate],
        title: String,
        artist: String,
        album: String = "",
        duration: TimeInterval
    ) -> LyricsCandidate? {
        let targetTitle = normalizeForComparison(title)
        let targetArtist = normalizeForComparison(artist)
        let targetAlbum = normalizeForComparison(album)
        let targetVersions = extractVersionQualifiers(from: title)
        guard !targetTitle.isEmpty else { return nil }

        var best: (candidate: LyricsCandidate, score: Double)?

        for candidate in candidates {
            let hasAnyLyrics = !(candidate.syncedLyrics ?? "").isEmpty ||
                               !(candidate.plainLyrics ?? "").isEmpty ||
                               (candidate.instrumental == true)
            guard hasAnyLyrics else { continue }

            if duration > 15, let candDur = candidate.duration, candDur > 0 {
                if abs(candDur - duration) > 25.0 {
                    continue
                }
            }

            let candTitle = normalizeForComparison(candidate.trackName ?? "")
            let candArtist = normalizeForComparison(candidate.artistName ?? "")

            let titleSim = tokenSimilarity(targetTitle, candTitle)
            let requiredTitleSim = targetArtist.isEmpty ? 0.85 : 0.60
            if titleSim < requiredTitleSim { continue }

            var score = titleSim * 100.0

            // Version-qualifier integrity: reject mismatched distinct versions (live/acoustic/remix/slowed vs studio)
            let candVersions = extractVersionQualifiers(from: candidate.trackName ?? "")
            guard targetVersions.distinct == candVersions.distinct else {
                continue
            }
            if !targetVersions.distinct.isEmpty {
                score += 65.0
            }
            if !targetVersions.minor.isEmpty && targetVersions.minor == candVersions.minor {
                score += 18.0
            }

            if !targetArtist.isEmpty {
                let artSim = artistSimilarity(targetArtist, candArtist)
                if artSim < 0.30 && !candArtist.contains(targetArtist) && !targetArtist.contains(candArtist) {
                    continue
                }
                score += artSim * 65.0
            } else if duration <= 15 {
                // Without artist or duration, require near-exact title match before trusting any lyric candidate
                if titleSim < 0.92 { continue }
            }

            if !targetAlbum.isEmpty, let candAlbum = candidate.albumName, !candAlbum.isEmpty {
                let albSim = tokenSimilarity(targetAlbum, normalizeForComparison(candAlbum))
                score += albSim * 25.0
            }

            // Penalize noisy/YouTube-rip placeholder albums
            if let rawAlbum = candidate.albumName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !rawAlbum.isEmpty {
                if rawAlbum == "unknown" || rawAlbum == "null" || rawAlbum.hasSuffix(" views") || rawAlbum == "youtube" {
                    score -= 16.0
                }
            }

            // Tight version-accurate duration weighting
            if duration > 15, let candDur = candidate.duration, candDur > 0 {
                let diff = abs(candDur - duration)
                if diff <= 1.5 {
                    score += 70.0
                } else if diff <= 4.0 {
                    score += 50.0
                } else if diff <= 10.0 {
                    score += 28.0 + max(0, (10.0 - diff) * 3.0)
                } else {
                    score -= (diff - 10.0) * 2.5
                }
            }

            if !(candidate.syncedLyrics ?? "").isEmpty {
                let quality = analyzeLRCQuality(candidate.syncedLyrics, candidateDuration: candidate.duration)
                score += 110.0 + quality.scoreAdjustment
            } else if !(candidate.plainLyrics ?? "").isEmpty {
                score += 10.0
            }

            if best == nil || score > best!.score {
                best = (candidate, score)
            }
        }

        return best?.candidate
    }

    public static func tokenSimilarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1.0 }
        let tokensA = Set(a.split(separator: " ").map(String.init))
        let tokensB = Set(b.split(separator: " ").map(String.init))
        guard !tokensA.isEmpty, !tokensB.isEmpty else { return 0 }
        let intersection = tokensA.intersection(tokensB).count
        let union = tokensA.union(tokensB).count
        let jaccard = Double(intersection) / Double(union)
        if a.contains(b) || b.contains(a) {
            return max(jaccard, 0.8)
        }
        return jaccard
    }

    /// Normalizes collaborator connectors ("and", "ft", "feat", "x") before comparing artist tokens.
    public static func artistSimilarity(_ a: String, _ b: String) -> Double {
        let stopWords: Set<String> = ["and", "feat", "ft", "featuring", "with", "x"]
        let tokensA = Set(a.split(separator: " ").map(String.init).filter { !stopWords.contains($0) })
        let tokensB = Set(b.split(separator: " ").map(String.init).filter { !stopWords.contains($0) })
        guard !tokensA.isEmpty, !tokensB.isEmpty else { return tokenSimilarity(a, b) }
        if tokensA == tokensB { return 1.0 }
        let intersection = tokensA.intersection(tokensB).count
        let smaller = min(tokensA.count, tokensB.count)
        let overlap = Double(intersection) / Double(max(1, smaller))
        let union = tokensA.union(tokensB).count
        let jaccard = Double(intersection) / Double(union)
        return max(jaccard, overlap * 0.85)
    }
}

// MARK: - Provider Protocol & Implementations

public protocol LyricsProvider: Sendable {
    var name: String { get }
    func fetchLyrics(for track: TrackMetadata) async throws -> LyricsDocument?
}

public struct LRCLIBLyricsProvider: LyricsProvider {
    public let name = "LRCLIB"
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchLyrics(for track: TrackMetadata) async throws -> LyricsDocument? {
        var plainFallbackDoc: LyricsDocument?
        var pool: [LyricsCandidate] = []
        var seenIDs = Set<Int>()

        func merge(_ batch: [LyricsCandidate]) {
            for item in batch {
                if let id = item.id {
                    if seenIDs.insert(id).inserted {
                        pool.append(item)
                    }
                } else {
                    pool.append(item)
                }
            }
        }

        // Pass 1: exact GET — short-circuit only on high-confidence exact version/duration/sub-second matches;
        // otherwise place into `pool` so search candidates can compete on version & timestamp quality.
        if let exact = try await fetchGet(track: track),
           let doc = buildDocument(from: exact, track: track) {
            if doc.syncKind == .instrumental || doc.syncKind == .wordSynced || LyricsMatcher.isHighConfidenceExactMatch(exact, for: track) {
                return doc
            }
            if doc.syncKind == .unsynced {
                plainFallbackDoc = doc
            } else {
                merge([exact])
            }
        }

        let cleanedTitle = LyricsMatcher.cleanTrackTitle(track.title)
        let cleanedArtist = LyricsMatcher.cleanArtistName(track.artist)
        let primary = LyricsMatcher.primaryArtist(from: track.artist)

        func bestSyncedDocument() -> LyricsDocument? {
            let syncedOnly = pool.filter { !($0.syncedLyrics ?? "").isEmpty || $0.instrumental == true }
            if let bestSynced = LyricsMatcher.selectBestCandidate(
                from: syncedOnly,
                title: track.title,
                artist: track.artist,
                album: track.album,
                duration: track.duration
            ), let doc = buildDocument(from: bestSynced, track: track),
               doc.syncKind != .unsynced {
                return doc
            }
            return nil
        }

        // Pass 2: structured track + artist search
        if !cleanedArtist.isEmpty {
            merge(try await fetchSearch(title: cleanedTitle, artist: cleanedArtist))
            if let doc = bestSyncedDocument() { return doc }
        }

        // Pass 3: primary collaborator artist search ("Fat Papi and prodshushy" -> "Fat Papi")
        if !primary.isEmpty && primary.lowercased() != cleanedArtist.lowercased() {
            merge(try await fetchSearch(title: cleanedTitle, artist: primary))
            if let doc = bestSyncedDocument() { return doc }
        }

        // Pass 4: broad query & track-only search, strictly scored by LyricsMatcher
        let broadQuery = [cleanedTitle, primary].filter { !$0.isEmpty }.joined(separator: " ")
        if !broadQuery.isEmpty {
            merge(try await fetchGeneralSearch(query: broadQuery))
            if let doc = bestSyncedDocument() { return doc }
        }

        merge(try await fetchSearch(title: cleanedTitle, artist: ""))
        if let doc = bestSyncedDocument() { return doc }

        if let bestPlain = LyricsMatcher.selectBestCandidate(
            from: pool,
            title: track.title,
            artist: track.artist,
            album: track.album,
            duration: track.duration
        ), let doc = buildDocument(from: bestPlain, track: track) {
            return doc
        }

        return plainFallbackDoc
    }

    private func buildDocument(from candidate: LyricsCandidate, track: TrackMetadata) -> LyricsDocument? {
        if candidate.instrumental == true {
            return LyricsDocument(
                trackIdentityKey: track.identityKey,
                title: track.title,
                artist: track.artist,
                lines: [],
                plainLines: [],
                syncKind: .instrumental,
                source: name
            )
        }

        if let synced = candidate.syncedLyrics, !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let quality = LyricsMatcher.analyzeLRCQuality(synced, candidateDuration: candidate.duration)
            let parsed = LRCParser.parse(synced, trackDuration: track.duration)
            if !parsed.lines.isEmpty {
                return LyricsDocument(
                    trackIdentityKey: track.identityKey,
                    title: track.title,
                    artist: track.artist,
                    lines: parsed.lines,
                    syncKind: parsed.hasWordTimings ? .wordSynced : .lineSynced,
                    source: name,
                    matchedTitle: candidate.trackName,
                    matchedArtist: candidate.artistName,
                    matchedAlbum: candidate.albumName,
                    matchedDuration: candidate.duration,
                    timestampPrecisionNote: quality.precisionNote
                )
            }
        }

        if let plain = candidate.plainLyrics, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lines = plain
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if !lines.isEmpty {
                return LyricsDocument(
                    trackIdentityKey: track.identityKey,
                    title: track.title,
                    artist: track.artist,
                    lines: [],
                    plainLines: lines,
                    syncKind: .unsynced,
                    source: name
                )
            }
        }

        return nil
    }

    private func fetchGet(track: TrackMetadata) async throws -> LyricsCandidate? {
        guard !track.title.isEmpty, !track.artist.isEmpty else { return nil }
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        var items = [
            URLQueryItem(name: "track_name", value: LyricsMatcher.cleanTrackTitle(track.title)),
            URLQueryItem(name: "artist_name", value: track.artist)
        ]
        if !track.album.isEmpty {
            items.append(URLQueryItem(name: "album_name", value: track.album))
        }
        if track.duration > 1 {
            items.append(URLQueryItem(name: "duration", value: String(Int(track.duration.rounded()))))
        }
        components.queryItems = items

        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Lyrica/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 8

        let (data, response) = try await performWithBackoff(request: request)
        guard let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 404 { return nil }
        guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(LyricsCandidate.self, from: data)
    }

    private func fetchSearch(title: String, artist: String) async throws -> [LyricsCandidate] {
        let cleanedTitle = LyricsMatcher.cleanTrackTitle(title)
        guard !cleanedTitle.isEmpty else { return [] }

        var components = URLComponents(string: "https://lrclib.net/api/search")!
        var items = [URLQueryItem(name: "track_name", value: cleanedTitle)]
        if !artist.isEmpty {
            items.append(URLQueryItem(name: "artist_name", value: artist))
        }
        components.queryItems = items

        guard let url = components.url else { return [] }
        var request = URLRequest(url: url)
        request.setValue("Lyrica/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 8

        let (data, response) = try await performWithBackoff(request: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return [] }
        return try JSONDecoder().decode([LyricsCandidate].self, from: data)
    }

    private func fetchGeneralSearch(query: String) async throws -> [LyricsCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url)
        request.setValue("Lyrica/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 8

        let (data, response) = try await performWithBackoff(request: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return [] }
        return try JSONDecoder().decode([LyricsCandidate].self, from: data)
    }

    private func performWithBackoff(request: URLRequest) async throws -> (Data, URLResponse) {
        var lastErr: Error = URLError(.unknown)
        for attempt in 0..<2 {
            do {
                return try await session.data(for: request)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastErr = error
                if attempt == 0 {
                    try await Task.sleep(nanoseconds: 500_000_000)
                }
            }
        }
        throw lastErr
    }
}

public struct LyricsOVHLyricsProvider: LyricsProvider {
    public let name = "Lyrics.ovh"
    private let session: URLSession

    private struct ResponsePayload: Decodable {
        let lyrics: String?
    }

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchLyrics(for track: TrackMetadata) async throws -> LyricsDocument? {
        let cleanedTitle = LyricsMatcher.cleanTrackTitle(track.title)
        let artist = LyricsMatcher.primaryArtist(from: track.artist)
        guard !cleanedTitle.isEmpty, !artist.isEmpty else { return nil }

        let encodedArtist = artist.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? artist
        let encodedTitle = cleanedTitle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanedTitle
        guard let url = URL(string: "https://api.lyrics.ovh/v1/\(encodedArtist)/\(encodedTitle)") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue("Lyrica/1.0 (macOS)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            return nil
        }
        let decoded = try JSONDecoder().decode(ResponsePayload.self, from: data)
        guard let raw = decoded.lyrics?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }

        let lines = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }

        return LyricsDocument(
            trackIdentityKey: track.identityKey,
            title: track.title,
            artist: track.artist,
            lines: [],
            plainLines: lines,
            syncKind: .unsynced,
            source: name
        )
    }
}

// MARK: - Multi-Provider Lyrics Retrieval & Persistent Disk Cache

@MainActor
public final class LyricsRetrievalService: ObservableObject {
    @Published public private(set) var currentLyrics: LyricsDocument?
    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var activeProviderName: String = "Idle"
    @Published public private(set) var matchStatus: String = "Waiting for track"
    @Published public private(set) var lastError: String?

    /// Fires synchronously on `@MainActor` immediately after `currentLyrics` updates.
    public let lyricsDidUpdate = PassthroughSubject<Void, Never>()

    private var memoryCache: [String: LyricsDocument] = [:]
    private var inFlightTasks: [String: Task<LyricsDocument, Never>] = [:]
    private var unsyncedUpgradeCheckedKeys = Set<String>()
    private var activeGeneration: Int = 0
    private var activeTrackKey: String = ""
    private var lastTrackForRetry: TrackMetadata?
    private var lastEmbeddedProviderForRetry: (() async -> String?)?

    private let cacheDirectory: URL
    private let providers: [any LyricsProvider]

    public init(
        cacheDirectory: URL? = nil,
        session: URLSession = .shared,
        providers: [any LyricsProvider]? = nil
    ) {
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.cacheDirectory = appSupport.appendingPathComponent("Lyrica/LyricsCache", isDirectory: true)
        }
        self.providers = providers ?? [
            LRCLIBLyricsProvider(session: session),
            LyricsOVHLyricsProvider(session: session)
        ]
        try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
    }

    /// Synchronously clears stale lyrics or applies an instant memory-cache hit on track transitions,
    /// cancelling obsolete network lookups from previous tracks immediately.
    public func prepareForTrackTransition(for track: TrackMetadata) {
        let key = track.identityKey
        cancelObsoleteRequests(exceptKey: key)

        if let cached = memoryCache[key] {
            activeGeneration += 1
            activeTrackKey = key
            lastTrackForRetry = track
            applyLoadedDocument(cached, generation: activeGeneration, cacheLabel: "Memory Cache")
            return
        }

        if activeTrackKey != key {
            activeGeneration += 1
            activeTrackKey = key
            lastTrackForRetry = track
            lastError = nil
            currentLyrics = nil
            isLoading = true
            activeProviderName = "Searching…"
            matchStatus = "Querying lyrics providers for '\(track.title)'"
            lyricsDidUpdate.send(())
        }
    }

    private func cancelObsoleteRequests(exceptKey keepKey: String?) {
        for (taskKey, task) in inFlightTasks where taskKey != keepKey {
            task.cancel()
            inFlightTasks.removeValue(forKey: taskKey)
        }
    }

    @discardableResult
    public func loadLyrics(
        for track: TrackMetadata,
        embeddedFallbackProvider: (() async -> String?)? = nil
    ) async -> LyricsDocument {
        let key = track.identityKey
        cancelObsoleteRequests(exceptKey: key)
        activeGeneration += 1
        let myGeneration = activeGeneration
        activeTrackKey = key
        lastTrackForRetry = track
        lastEmbeddedProviderForRetry = embeddedFallbackProvider
        lastError = nil

        if let cached = memoryCache[key] {
            applyLoadedDocument(cached, generation: myGeneration, cacheLabel: "Memory Cache")
            if cached.syncKind == .unsynced, !unsyncedUpgradeCheckedKeys.contains(key) {
                return await attemptSyncedUpgrade(from: cached, track: track, generation: myGeneration, embeddedFallbackProvider: embeddedFallbackProvider)
            }
            return cached
        }

        if let diskCached = readFromDisk(key: key) {
            memoryCache[key] = diskCached
            applyLoadedDocument(diskCached, generation: myGeneration, cacheLabel: "Disk Cache")
            if diskCached.syncKind == .unsynced, !unsyncedUpgradeCheckedKeys.contains(key) {
                return await attemptSyncedUpgrade(from: diskCached, track: track, generation: myGeneration, embeddedFallbackProvider: embeddedFallbackProvider)
            }
            return diskCached
        }

        // Clear stale lyrics immediately while fetching the new song
        currentLyrics = nil
        isLoading = true
        activeProviderName = "Searching…"
        matchStatus = "Querying lyrics providers for '\(track.title)'"
        lyricsDidUpdate.send(())

        if let existingTask = inFlightTasks[key] {
            let doc = await existingTask.value
            applyLoadedDocument(doc, generation: myGeneration, cacheLabel: nil)
            return doc
        }

        let task = Task<LyricsDocument, Never> {
            await fetchAcrossProviders(for: track, embeddedFallbackProvider: embeddedFallbackProvider)
        }
        inFlightTasks[key] = task

        let document = await task.value
        inFlightTasks[key] = nil

        if document.syncKind != .unavailable {
            memoryCache[key] = document
            writeToDisk(document, key: key)
        }

        applyLoadedDocument(document, generation: myGeneration, cacheLabel: nil)
        return document
    }

    private func attemptSyncedUpgrade(
        from existing: LyricsDocument,
        track: TrackMetadata,
        generation: Int,
        embeddedFallbackProvider: (() async -> String?)?
    ) async -> LyricsDocument {
        let key = track.identityKey
        unsyncedUpgradeCheckedKeys.insert(key)
        let refreshed = await fetchAcrossProviders(for: track, embeddedFallbackProvider: embeddedFallbackProvider)
        if refreshed.syncKind == .wordSynced || refreshed.syncKind == .lineSynced || refreshed.syncKind == .instrumental {
            memoryCache[key] = refreshed
            writeToDisk(refreshed, key: key)
            applyLoadedDocument(refreshed, generation: generation, cacheLabel: nil)
            return refreshed
        }
        return existing
    }

    public func retryActiveTrackIfNeeded() async {
        guard let track = lastTrackForRetry else { return }
        if let existing = currentLyrics, existing.syncKind != .unavailable { return }
        DiagnosticLogger.shared.log("Lyrics", "Retrying lyrics lookup after network recovery for '\(track.title)'")
        _ = await loadLyrics(for: track, embeddedFallbackProvider: lastEmbeddedProviderForRetry)
    }

    public func clearCurrentLyrics() {
        cancelObsoleteRequests(exceptKey: nil)
        activeGeneration += 1
        activeTrackKey = ""
        lastTrackForRetry = nil
        currentLyrics = nil
        isLoading = false
        activeProviderName = "Idle"
        matchStatus = "No active track"
        lastError = nil
        lyricsDidUpdate.send(())
    }

    private func applyLoadedDocument(_ doc: LyricsDocument, generation: Int, cacheLabel: String?) {
        // Prevent stale responses from an earlier track overwriting the current song
        guard generation == activeGeneration && doc.trackIdentityKey == activeTrackKey else { return }
        isLoading = false
        currentLyrics = doc
        let sourceTag = cacheLabel.map { "\(doc.source) (\($0))" } ?? doc.source
        activeProviderName = sourceTag

        switch doc.syncKind {
        case .wordSynced:
            matchStatus = "Matched • Word-level sync (\(doc.lines.count) lines)"
        case .lineSynced:
            matchStatus = "Matched • Line-level LRC (\(doc.lines.count) lines)"
        case .unsynced:
            matchStatus = "Matched • Plain lyrics (\(doc.plainLines.count) lines)"
        case .instrumental:
            matchStatus = "Confirmed instrumental track"
        case .unavailable:
            matchStatus = "No verified match found"
        }
        lyricsDidUpdate.send(())
    }

    private func fetchAcrossProviders(
        for track: TrackMetadata,
        embeddedFallbackProvider: (() async -> String?)?
    ) async -> LyricsDocument {
        var providerErrors: [String] = []
        var plainFallback: LyricsDocument?

        for provider in providers {
            do {
                if let doc = try await provider.fetchLyrics(for: track) {
                    if doc.syncKind == .wordSynced || doc.syncKind == .lineSynced || doc.syncKind == .instrumental {
                        DiagnosticLogger.shared.log("Lyrics", "Loaded \(doc.syncKind.rawValue) via \(provider.name) for '\(track.title)'")
                        return doc
                    }
                    if plainFallback == nil {
                        plainFallback = doc
                    }
                }
            } catch is CancellationError {
                return unavailableDoc(for: track)
            } catch {
                providerErrors.append("\(provider.name): \(error.localizedDescription)")
                DiagnosticLogger.shared.log("Lyrics", "\(provider.name) failed: \(error.localizedDescription)", isError: true)
            }
        }

        // Embedded Apple Music lyrics fallback
        if let embedded = await embeddedFallbackProvider?(), !embedded.isEmpty {
            let parsed = LRCParser.parse(embedded, trackDuration: track.duration)
            if !parsed.lines.isEmpty {
                return LyricsDocument(
                    trackIdentityKey: track.identityKey,
                    title: track.title,
                    artist: track.artist,
                    lines: parsed.lines,
                    syncKind: parsed.hasWordTimings ? .wordSynced : .lineSynced,
                    source: "Embedded"
                )
            }
            if plainFallback == nil {
                let plain = embedded
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                if !plain.isEmpty {
                    plainFallback = LyricsDocument(
                        trackIdentityKey: track.identityKey,
                        title: track.title,
                        artist: track.artist,
                        lines: [],
                        plainLines: plain,
                        syncKind: .unsynced,
                        source: "Embedded"
                    )
                }
            }
        }

        if let plainFallback {
            DiagnosticLogger.shared.log("Lyrics", "Loaded plain lyrics via \(plainFallback.source) for '\(track.title)'")
            return plainFallback
        }

        if !providerErrors.isEmpty {
            lastError = providerErrors.joined(separator: " | ")
        }
        return unavailableDoc(for: track)
    }

    private func unavailableDoc(for track: TrackMetadata) -> LyricsDocument {
        LyricsDocument(
            trackIdentityKey: track.identityKey,
            title: track.title,
            artist: track.artist,
            lines: [],
            plainLines: [],
            syncKind: .unavailable,
            source: "None"
        )
    }

    // MARK: - Disk Cache

    private func cacheFileURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent("\(hex).json")
    }

    private func readFromDisk(key: String) -> LyricsDocument? {
        let url = cacheFileURL(for: key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(LyricsDocument.self, from: data)
    }

    private func writeToDisk(_ document: LyricsDocument, key: String) {
        let url = cacheFileURL(for: key)
        if let data = try? JSONEncoder().encode(document) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
