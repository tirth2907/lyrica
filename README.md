# Lyrica — Premium Music Lyrics Screensaver for macOS

Lyrica is a native macOS SwiftUI + AppKit companion that detects active music playback from **Spotify**, **Apple Music**, and **YouTube Music** (browser & PWA), fetches synchronized LRC / Enhanced LRC lyrics, and transforms your song's album artwork into an atmospheric Liquid Glass screensaver.

## Architecture

- **Music Detection (`MusicDetectionService`)**
  - `AppleMusicProvider`: Instant updates via `com.apple.Music.playerInfo` (`DistributedNotificationCenter`) + AppleScript metadata, embedded artwork bytes, and playback controls.
  - `SpotifyProvider`: Instant updates via `com.spotify.client.PlaybackStateChanged` + AppleScript metadata, artwork URL, and playback controls.
  - `YouTubeMusicProvider`: Local loopback bridge (`127.0.0.1:48123`) paired with `Extensions/ytmusic-bridge` (works across Chrome, Brave, Edge, and YouTube Music PWAs) + native AppleScript/JavaScript inspection across Safari, Chrome, Brave, Arc, and Edge.
- **Lyrics Retrieval & Sync (`LyricsRetrievalService`, `LyricsSynchronizationEngine`)**
  - Queries LRCLIB (`/api/get` and validated `/api/search` with duration & title/artist anti-mismatch scoring) plus embedded Apple Music lyrics fallback.
  - Parses standard LRC, multi-timestamp chorus lines, `[offset:]`, instrumental breaks, and Enhanced LRC (`<mm:ss.xx>`) word-level timings, cached persistently in `~/Library/Application Support/Lyrica/LyricsCache/`.
- **Visuals & Screensaver (`AlbumArtworkService`, `DynamicBackgroundEngine`, `FloatingMusicIsland`, `ScreensaverController`)**
  - Extracts dominant artwork colors to drive blurred parallax backgrounds and Apple Liquid Glass (`glassEffect` on macOS 26+ with frosted `NSVisualEffectView` fallback on macOS 14/15).
  - Left-side Floating Music Island with artwork, platform indicator, interactive scrub bar, and Lucide playback controls.
  - 6 synchronized lyrics styles: Smooth Fade, Word Highlight, Typewriter, Vertical Scroll, Floating Lyrics, Minimal Focus.
  - Dedicated multi-display borderless `.screenSaver`-level overlay windows with hardware `IOHIDSystem` idle detection (`SystemIdleService`).

## Build & Run

```zsh
chmod +x scripts/build_app.sh
./scripts/build_app.sh release
open dist/Lyrica.app
```

## Run Unit Tests

```zsh
TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk swift test --disable-sandbox -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

## Setup & Permissions

1. **Automation (Apple Events)**: When prompted by macOS, allow Lyrica to control Music, Spotify, or your browser so it can read playback state and execute Play/Pause/Next/Previous/Seek.
2. **YouTube Music (Browser & PWA)**:
   - **Recommended**: Open `chrome://extensions` (or `brave://extensions` / `edge://extensions`), enable **Developer mode**, click **Load unpacked**, and select `Extensions/ytmusic-bridge` (also bundled inside `Lyrica.app/Contents/Resources/Extensions/ytmusic-bridge`). This works inside both browser tabs and YouTube Music PWAs.
   - **Alternative (No extension)**: Enable **View → Developer → Allow JavaScript from Apple Events** in Chrome, Brave, Safari, Arc, or Edge.
