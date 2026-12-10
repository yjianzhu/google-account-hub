const PAGE_LABELS = {
  google_one_storage: "Google One 存储",
  payments_subscriptions: "订阅与付款地区",
  families: "Google Families",
  play_subscriptions: "Play 订阅",
  auto: "Google 页面",
};

const hubPill = document.getElementById("hub-pill");
const pageTypeEl = document.getElementById("page-type");
const emailEl = document.getElementById("detected-email");
const matchEl = document.getElementById("match-status");
const autoToggle = document.getElementById("auto-sync-toggle");
const syncBtn = document.getElementById("sync-btn");
const statusMsg = document.getElementById("status-msg");

let extractedPage = null;
let currentTabId = null;

function setStatus(text, kind = "") {
  statusMsg.textContent = text;
  statusMsg.className = "status" + (kind ? ` ${kind}` : "");
}

async function init() {
  const stored = await chrome.storage.local.get({ passiveAutoSync: true });
  autoToggle.checked = Boolean(stored.passiveAutoSync);
  autoToggle.addEventListener("change", () => {
    chrome.storage.local.set({ passiveAutoSync: autoToggle.checked });
  });

  const ping = await new Promise((resolve) => {
    chrome.runtime.sendMessage({ type: "GAHUB_PING" }, resolve);
  });

  if (!ping || !ping.ok) {
    hubPill.textContent = "App 未启动";
    hubPill.className = "pill err";
    setStatus((ping && ping.error) || "请先打开 macOS Google Account Hub 应用。", "err");
    return;
  }

  hubPill.textContent = "已直连 App";
  hubPill.className = "pill ok";
  const knownEmails = new Set((ping.knownEmails || []).map((e) => e.toLowerCase()));

  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (!tab || !tab.id) return;
  currentTabId = tab.id;

  try {
    extractedPage = await chrome.tabs.sendMessage(tab.id, { type: "GAHUB_EXTRACT_PAGE" });
  } catch (_) {
    pageTypeEl.textContent = "非支持页面";
    emailEl.textContent = "—";
    setStatus("打开 Google One / 订阅 / Payments / Families 页面即可自动同步（刚装完扩展请刷新当前页）。");
    return;
  }

  pageTypeEl.textContent = PAGE_LABELS[extractedPage.pageType] || extractedPage.pageType;
  emailEl.textContent = extractedPage.detectedEmail || "未识别";

  if (!extractedPage.detectedEmail) {
    matchEl.textContent = "防串号拦截";
    setStatus("未识别到顶栏登录邮箱，已禁用同步以防串号。", "err");
    return;
  }

  if (knownEmails.has(extractedPage.detectedEmail.toLowerCase())) {
    matchEl.textContent = "已匹配";
    syncBtn.disabled = false;
    setStatus("就绪：开启自动同步时无需手动点击，也可点下方立即同步。");
  } else {
    matchEl.textContent = "未在 App 中登录";
    setStatus(`请先在 macOS App 中连接 ${extractedPage.detectedEmail}。`, "err");
  }
}

syncBtn.addEventListener("click", async () => {
  if (!extractedPage) return;
  syncBtn.disabled = true;
  setStatus("正在同步…");

  const res = await new Promise((resolve) => {
    chrome.runtime.sendMessage(
      {
        type: "GAHUB_MANUAL_INGEST",
        payload: extractedPage,
        tabId: currentTabId,
      },
      resolve
    );
  });

  if (res && res.ok) {
    setStatus(res.summary || "同步完成", "ok");
  } else {
    setStatus((res && res.error) || "同步失败", "err");
  }
  syncBtn.disabled = false;
});

init();
