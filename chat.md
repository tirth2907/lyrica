# Lyrica — Project Chat & Activity Log

## Project Overview
- **Workspace**: `/Users/cryptorth/Downloads/lyrica`
- **App**: Lyrica (`com.lyrica.macos`), a native macOS SwiftUI + AppKit music lyrics screensaver supporting Spotify, Apple Music, and YouTube Music (via browser/PWA bridge).
- **Bundle Location**: `dist/Lyrica.app`

## Timeline & History

### 2026-12-08
- **Done**: Opened [Lyrica.app](file:///Users/cryptorth/Downloads/lyrica/dist/Lyrica.app) via `open /Users/cryptorth/Downloads/lyrica/dist/Lyrica.app`. Confirmed running process (`PID 73707`).
- **Done**: Researched 14+ global, regional, and indie lyrics APIs/libraries (Musixmatch, LyricFind, LRCLIB, Genius, TIDAL, Vagalume, Megalobiz, Lyrics.ovh, Happi, AudD, NetEase/QQ/KuGou, PetitLyrics, JioSaavn, BetterLyrics/AMLL TTML DB, plus multi-provider aggregators like `syncedlyrics` and AI alignment via AudioShake). Verified [LyricsRetrievalService.swift](file:///Users/cryptorth/Downloads/lyrica/Sources/Lyrica/Services/LyricsRetrievalService.swift) currently only uses `LRCLIB` and `Lyrics.ovh`.
- **Done**: Completed deep technical study of the 15 APIs (auth, endpoints, formats: LRC/Enhanced LRC/TTML/YRC/QRC/KRC, rate limits, legal status, regional/indie coverage) alongside Lyrica's [LyricsRetrievalService.swift](file:///Users/cryptorth/Downloads/lyrica/Sources/Lyrica/Services/LyricsRetrievalService.swift), [LyricModels.swift](file:///Users/cryptorth/Downloads/lyrica/Sources/Lyrica/Models/LyricModels.swift), and [MetadataEnrichmentService.swift](file:///Users/cryptorth/Downloads/lyrica/Sources/Lyrica/Services/MetadataEnrichmentService.swift). Identified key gaps: TTML/word-sync parser missing, no East/South Asian or Latin/indie fallback providers, sequential waterfall latency, and no script transliteration matching.
- **Done**: Scanned codebase for secrets/API keys (none found), created [.gitignore](file:///Users/cryptorth/Downloads/lyrica/.gitignore) excluding `.env`, secret/API key files, certificates, `.build/`, `dist/`, and `.DS_Store`, initialized git on `main`, and pushed the project to `https://github.com/tirth2907/lyrica` (`origin` via SSH `git@github.com:tirth2907/lyrica.git`).
- **Investigated**: Checked extended attributes and signature on [Lyrica.app](file:///Users/cryptorth/Downloads/lyrica/dist/Lyrica.app): it has `com.apple.quarantine` (`sharingd`) and an ad-hoc code signature (`TeamIdentifier=not set`), which triggers macOS Gatekeeper's unverified/malware warning. Did not bypass Gatekeeper; directed user to macOS Privacy & Security ("Open Anyway").
- **Open Issues**: App is ad-hoc signed and quarantined (`sharingd`), requiring user authorization in System Settings or Developer ID signing/notarization (or local rebuild from source if desired).
