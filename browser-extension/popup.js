const PAGE_LABELS = {
  storage: "Google One 存储",
  subscriptions: "订阅与付款地区",
  family: "Google Families",
  play: "Play 订阅",
  country: "付款地区",
  auto: "Google 页面",
};

const hubPill = document.getElementById("hub-pill");
const pageTypeEl = document.getElementById("page-type");
const emailEl = document.getElementById("detected-email");
const matchEl = document.getElementById("match-status");

const syncBtn = document.getElementById("sync-btn");
const statusMsg = document.getElementById("status-msg");

let extractedPage = null;
let currentTabId = null;

function setStatus(text, kind = "") {
  statusMsg.textContent = text;
  statusMsg.className = "status" + (kind ? ` ${kind}` : "");
}

async function init() {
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
    setStatus("请打开支持的官方页面，安装或更新扩展后请刷新页面。");
    return;
  }

  pageTypeEl.textContent = PAGE_LABELS[extractedPage.source] || "非支持页面";
  emailEl.textContent = extractedPage.detectedEmail || "未识别";

  if (!extractedPage.detectedEmail) {
    matchEl.textContent = "防串号拦截";
    setStatus("未识别到顶栏登录邮箱，已禁用同步以防串号。", "err");
    return;
  }

  if (knownEmails.has(extractedPage.detectedEmail.toLowerCase())) {
    matchEl.textContent = "已匹配";
    syncBtn.disabled = extractedPage.status !== "imported";
    setStatus(syncBtn.disabled ? "此页没有可确认的导入条目。" : "可以导入当前页面。");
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
