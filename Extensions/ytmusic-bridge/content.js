(() => {
  let lastSentAt = 0;
  let lastIdentity = "";
  let lastTrackSignature = "";
  let attachedVideo = null;

  function readState() {
    const video = document.querySelector("video");
    const ms = navigator.mediaSession && navigator.mediaSession.metadata;
    const titleEl = document.querySelector("ytmusic-player-bar .title");
    const bylineEl = document.querySelector("ytmusic-player-bar .byline");

    const rawTitle =
      (titleEl && titleEl.textContent && titleEl.textContent.trim()) ||
      (ms && ms.title) ||
      document.title.replace(/ - YouTube Music$/, "");

    let artist = (ms && ms.artist) || "";
    if (!artist && bylineEl && bylineEl.textContent) {
      artist = bylineEl.textContent.split("•")[0].trim();
    }

    const album = (ms && ms.album) || "";
    const artworks = ms && Array.isArray(ms.artwork) ? ms.artwork : [];
    const artworkUrl = artworks.length ? artworks[artworks.length - 1].src : "";

    const title = (rawTitle || "").trim();
    if (!title || title === "YouTube Music") {
      return null;
    }

    return {
      title,
      artist: artist.trim(),
      album: album.trim(),
      duration: video && Number.isFinite(video.duration) ? video.duration : 0,
      position: video && Number.isFinite(video.currentTime) ? video.currentTime : 0,
      playbackRate: video && Number.isFinite(video.playbackRate) && video.playbackRate > 0 ? video.playbackRate : 1.0,
      paused: video ? video.paused : true,
      buffering: video ? (!video.paused && video.readyState < 3) : false,
      sentAtMs: Date.now(),
      artworkUrl,
      url: window.location.href
    };
  }

  function pushState(force = false) {
    const payload = readState();
    if (!payload) return;

    const now = Date.now();
    const trackSignature = `${payload.title}::${payload.artist}::${payload.url}`;
    const identity = `${trackSignature}::${payload.paused}::${payload.buffering}::${payload.playbackRate}`;
    const trackChanged = trackSignature !== lastTrackSignature;
    if (!force && !trackChanged && identity === lastIdentity && now - lastSentAt < 400) {
      return;
    }
    lastTrackSignature = trackSignature;
    lastIdentity = identity;
    lastSentAt = now;

    try {
      chrome.runtime.sendMessage({ type: "YTM_STATE", payload });
    } catch (_) {}
  }

  function attachVideoListeners() {
    const video = document.querySelector("video");
    if (!video || video === attachedVideo) return;
    attachedVideo = video;

    for (const evt of ["play", "playing", "pause", "waiting", "canplay", "seeking", "seeked", "ratechange", "loadedmetadata", "loadeddata", "durationchange", "ended"]) {
      video.addEventListener(evt, () => pushState(true));
    }
    video.addEventListener("timeupdate", () => pushState(false));
  }

  function executeCommand(cmd) {
    if (!cmd || !cmd.action || cmd.action === "none") return;

    const video = document.querySelector("video");
    switch (cmd.action) {
      case "playpause": {
        const btn = document.querySelector("ytmusic-player-bar #play-pause-button") ||
                    document.querySelector(".play-pause-button");
        if (btn) btn.click();
        else if (video) video.paused ? video.play() : video.pause();
        setTimeout(() => pushState(true), 120);
        break;
      }
      case "next": {
        const btn = document.querySelector("ytmusic-player-bar .next-button");
        if (btn) btn.click();
        setTimeout(() => pushState(true), 300);
        break;
      }
      case "previous": {
        const btn = document.querySelector("ytmusic-player-bar .previous-button");
        if (btn) btn.click();
        setTimeout(() => pushState(true), 300);
        break;
      }
      case "seek": {
        if (video && typeof cmd.position === "number") {
          video.currentTime = Math.max(0, cmd.position);
          setTimeout(() => pushState(true), 80);
        }
        break;
      }
    }
  }

  const observer = new MutationObserver(() => {
    attachVideoListeners();
    pushState(false);
  });
  observer.observe(document.documentElement, { childList: true, subtree: true });

  setInterval(() => {
    attachVideoListeners();
    pushState(false);

    try {
      chrome.runtime.sendMessage({ type: "YTM_POLL_COMMAND" }, (cmd) => {
        if (chrome.runtime.lastError) return;
        executeCommand(cmd);
      });
    } catch (_) {}
  }, 500);

  attachVideoListeners();
  pushState(true);
})();
