const HUB_BASE = "http://127.0.0.1:47821";
const CLIENT_HEADER = "chrome-mv3-extension";

async function hubFetch(path, options = {}) {
  const headers = Object.assign(
    { "X-GAHub-Client": CLIENT_HEADER },
    options.headers || {}
  );
  const res = await fetch(`${HUB_BASE}${path}`, { ...options, headers });
  const data = await res.json().catch(() => ({ ok: false, error: `HTTP ${res.status}` }));
  return data;
}

async function isPassiveAutoSyncEnabled() {
  const stored = await chrome.storage.local.get({ passiveAutoSync: true });
  return Boolean(stored.passiveAutoSync);
}

function flashBadge(tabId, text, color) {
  if (!tabId) return;
  chrome.action.setBadgeText({ tabId, text }).catch(() => {});
  chrome.action.setBadgeBackgroundColor({ tabId, color }).catch(() => {});
  setTimeout(() => {
    chrome.action.setBadgeText({ tabId, text: "" }).catch(() => {});
  }, 4500);
}

// Announce presence to the local macOS app on extension load / browser startup
async function sendHeartbeat() {
  try {
    await hubFetch("/ping");
  } catch (_) {
    // macOS app may not be running right now — silent ignore
  }
}

chrome.runtime.onInstalled.addListener(() => { sendHeartbeat(); });
chrome.runtime.onStartup.addListener(() => { sendHeartbeat(); });

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (!message) return false;

  if (message.type === "GAHUB_PING") {
    hubFetch("/ping")
      .then((data) => sendResponse(data))
      .catch(() => sendResponse({ ok: false, error: "未检测到正在运行的 Google Account Hub，请先打开 macOS App。" }));
    return true;
  }

  if (message.type === "GAHUB_SYNC_STATE") {
    hubFetch("/sync-state")
      .then((data) => sendResponse(data))
      .catch(() => sendResponse({ ok: false, active: false }));
    return true;
  }

  if (message.type === "GAHUB_MANUAL_INGEST") {
    hubFetch("/ingest", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(message.payload),
    })
      .then((data) => {
        if (data && data.ok && message.tabId) {
          flashBadge(message.tabId, "✓", "#34C759");
        }
        sendResponse(data);
      })
      .catch(() => sendResponse({ ok: false, error: "无法连接本地 Google Account Hub，请确认 App 正在运行。" }));
    return true;
  }

  if (message.type === "GAHUB_AUTO_INGEST") {
    (async () => {
      try {
        const syncState = await hubFetch("/sync-state");
        const isExplicitSyncWindow = Boolean(syncState && syncState.ok && syncState.active);
        const passiveEnabled = await isPassiveAutoSyncEnabled();

        if (!isExplicitSyncWindow && !passiveEnabled) {
          sendResponse({ ok: false, skipped: true });
          return;
        }

        const payload = message.payload || {};
        if (!payload.detectedEmail) {
          sendResponse({ ok: false, skipped: true });
          return;
        }

        // During an explicit sync window, only ingest tabs matching the expected target email
        if (isExplicitSyncWindow && syncState.expectedEmail &&
            syncState.expectedEmail.toLowerCase() !== payload.detectedEmail.toLowerCase()) {
          sendResponse({ ok: false, skipped: true });
          return;
        }

        const result = await hubFetch("/ingest", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(payload),
        });

        const tabId = sender && sender.tab ? sender.tab.id : null;
        if (result && result.ok) {
          flashBadge(tabId, "✓", "#34C759");
          if (result.autoCloseTab && tabId) {
            setTimeout(() => {
              chrome.tabs.remove(tabId).catch(() => {});
            }, 650);
          }
        }
        sendResponse(result);
      } catch (_) {
        sendResponse({ ok: false, skipped: true });
      }
    })();
    return true;
  }

  return false;
});
