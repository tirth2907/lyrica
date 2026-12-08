const BASE_URL = "http://127.0.0.1:48123";

chrome.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (msg && msg.type === "YTM_STATE") {
    fetch(`${BASE_URL}/ytm/state`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(msg.payload)
    }).catch(() => {});
  } else if (msg && msg.type === "YTM_POLL_COMMAND") {
    fetch(`${BASE_URL}/ytm/command`)
      .then((res) => (res.ok ? res.json() : { action: "none" }))
      .then((cmd) => sendResponse(cmd))
      .catch(() => sendResponse({ action: "none" }));
    return true;
  }
});
