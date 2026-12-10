const PAGE_LABELS = {
  google_one_storage: "Google One 存储与套餐",
  payments_subscriptions: "Payments 订阅与地区",
  families: "Google Families 家庭组",
  play_subscriptions: "Google Play 订阅",
  auto: "Google 官方页面",
};

const bridgePill = document.getElementById("bridge-pill");
const pageTypeEl = document.getElementById("page-type");
const emailEl = document.getElementById("detected-email");
const matchEl = document.getElementById("match-status");
const syncBtn = document.getElementById("sync-btn");
const statusMsg = document.getElementById("status-msg");

let extractedPage = null;

function setStatus(text, kind = "") {
  statusMsg.textContent = text;
  statusMsg.className = "status" + (kind ? ` ${kind}` : "");
}

async function init() {
  // 1. Ping macOS native bridge
  const ping = await new Promise((resolve) => {
    chrome.runtime.sendMessage({ bridgeAction: "ping" }, resolve);
  });

  if (!ping || !ping.ok) {
    bridgePill.textContent = "未注册桥接";
    bridgePill.className = "pill err";
    setStatus(
      (ping && ping.error) || "请先在项目目录运行 ./scripts/install_chrome_bridge.sh <扩展ID> 完成注册。",
      "err"
    );
    return;
  }

  bridgePill.textContent = "已连接 macOS";
  bridgePill.className = "pill ok";
  const knownEmails = new Set((ping.knownEmails || []).map((e) => e.toLowerCase()));

  // 2. Ask active tab content script to extract visible text + header email
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (!tab || !tab.id) {
    setStatus("未找到当前标签页。", "err");
    return;
  }

  try {
    extractedPage = await chrome.tabs.sendMessage(tab.id, { type: "GAHUB_EXTRACT_PAGE" });
  } catch (_) {
    pageTypeEl.textContent = "不支持的页面";
    emailEl.textContent = "—";
    setStatus("仅支持在 one.google.com / payments.google.com / families.google.com / myaccount.google.com / play.google.com 使用（如刚安装扩展请先刷新页面）。", "err");
    return;
  }

  pageTypeEl.textContent = PAGE_LABELS[extractedPage.pageType] || extractedPage.pageType;
  emailEl.textContent = extractedPage.detectedEmail || "未识别（将拒写）";

  if (!extractedPage.detectedEmail) {
    matchEl.textContent = "防串号拦截";
    setStatus("未在页面顶栏识别到当前登录的 Google 邮箱，为防止多账号串号已禁用同步。", "err");
    return;
  }

  if (knownEmails.has(extractedPage.detectedEmail.toLowerCase())) {
    matchEl.textContent = "已匹配本地档案";
    syncBtn.disabled = false;
    setStatus("就绪：点击按钮即可把本页订阅、家庭成员或存储分项写入本地 Hub。");
  } else {
    matchEl.textContent = "本地未建档";
    setStatus(`本地 Hub 中暂无 ${extractedPage.detectedEmail}，请先在 App 中登录或添加该账号。`, "err");
  }
}

syncBtn.addEventListener("click", async () => {
  if (!extractedPage) return;
  syncBtn.disabled = true;
  setStatus("正在解析并写入本地 SQLite…");

  const res = await new Promise((resolve) => {
    chrome.runtime.sendMessage(
      {
        bridgeAction: "ingest_page",
        pageURL: extractedPage.pageURL,
        pageType: extractedPage.pageType,
        detectedEmail: extractedPage.detectedEmail,
        rawText: extractedPage.rawText,
      },
      resolve
    );
  });

  if (res && res.ok) {
    setStatus(res.summary || "同步成功，macOS App 已自动刷新。", "ok");
  } else {
    setStatus((res && res.error) || "同步失败。", "err");
    syncBtn.disabled = false;
  }
});

init();
