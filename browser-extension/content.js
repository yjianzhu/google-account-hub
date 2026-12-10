(() => {
  const EMAIL_RE = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/;
  let lastAutoSentSignature = "";

  function detectActiveGoogleEmail() {
    const selectors = [
      'header a[aria-label*="@"]',
      'a[aria-label*="Google Account"]',
      'a[aria-label*="Google 账号"]',
      'a[aria-label*="Google 帳戶"]',
      'a[href*="SignOutOptions"][aria-label*="@"]',
      '[data-email*="@"]',
      'div[role="banner"] [aria-label*="@"]',
    ];

    for (const selector of selectors) {
      const nodes = document.querySelectorAll(selector);
      for (const el of nodes) {
        const candidates = [
          el.getAttribute("data-email"),
          el.getAttribute("aria-label"),
          el.getAttribute("title"),
          el.textContent,
        ];
        for (const text of candidates) {
          if (!text) continue;
          const match = text.match(EMAIL_RE);
          if (match) return match[0].toLowerCase();
        }
      }
    }

    try {
      const params = new URLSearchParams(window.location.search);
      const authuser = params.get("authuser");
      if (authuser && EMAIL_RE.test(authuser)) {
        return authuser.toLowerCase();
      }
    } catch (_) {}

    return null;
  }

  function detectPageType() {
    const host = window.location.hostname.toLowerCase();
    const path = window.location.pathname.toLowerCase();
    if (host.includes("families.google.com")) return "families";
    if (host.includes("one.google.com")) return "google_one_storage";
    if (host.includes("play.google.com")) return "play_subscriptions";
    if (
      host.includes("payments.google.com") ||
      path.includes("payments-and-subscriptions") ||
      path.includes("subscriptions")
    ) {
      return "payments_subscriptions";
    }
    return "auto";
  }

  function extractVisibleText() {
    const chunks = [];
    if (document.body && document.body.innerText) {
      chunks.push(document.body.innerText);
    }
    // Also capture accessible same-origin iframes (used by Google Payments cards)
    const iframes = document.querySelectorAll("iframe");
    for (const frame of iframes) {
      try {
        const text = frame.contentDocument && frame.contentDocument.body && frame.contentDocument.body.innerText;
        if (text && text.trim().length > 20) {
          chunks.push(text);
        }
      } catch (_) {
        // cross-origin iframe — safely skip
      }
    }
    return chunks.join("\n").slice(0, 120000);
  }

  function hasMeaningfulContent(pageType, text) {
    if (!text || text.length < 40) return false;
    const lower = text.toLowerCase();
    if (pageType === "families") {
      return EMAIL_RE.test(text) && (lower.includes("family") || text.includes("家庭"));
    }
    if (pageType === "google_one_storage") {
      return /\d+(?:[.,]\d+)?\s*(tb|gb|mb)/i.test(text) && (lower.includes("gmail") || lower.includes("drive") || text.includes("云端硬盘"));
    }
    if (pageType === "payments_subscriptions" || pageType === "play_subscriptions") {
      return /[$¥￥€£]|USD|JPY|HKD|CNY|TWD|国家\/地区|country\/region/i.test(text);
    }
    return text.length > 200;
  }

  function buildPayload() {
    return {
      pageURL: window.location.href,
      pageType: detectPageType(),
      detectedEmail: detectActiveGoogleEmail(),
      rawText: extractVisibleText(),
    };
  }

  // Wait cleanly for Google's SPA skeleton to finish rendering real data before auto-pushing
  function scheduleAutoExtract() {
    const pageType = detectPageType();
    if (pageType === "auto") return;

    let attempts = 0;
    const maxAttempts = 12; // ~7.2s max wait

    const timer = setInterval(() => {
      attempts += 1;
      const payload = buildPayload();
      const ready = Boolean(payload.detectedEmail) && hasMeaningfulContent(pageType, payload.rawText);

      if (ready || attempts >= maxAttempts) {
        clearInterval(timer);
        if (!payload.detectedEmail || !hasMeaningfulContent(pageType, payload.rawText)) {
          return;
        }
        const sig = `${pageType}|${payload.detectedEmail}|${payload.rawText.length}`;
        if (sig === lastAutoSentSignature) return;
        lastAutoSentSignature = sig;

        chrome.runtime.sendMessage({ type: "GAHUB_AUTO_INGEST", payload }).catch(() => {});
      }
    }, 600);
  }

  // Listen for manual extraction trigger from popup
  chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (msg && msg.type === "GAHUB_EXTRACT_PAGE") {
      sendResponse(buildPayload());
      return false;
    }
    return false;
  });

  // Trigger auto-extract after initial load + SPA navigation changes
  scheduleAutoExtract();
  let lastHref = window.location.href;
  setInterval(() => {
    if (window.location.href !== lastHref) {
      lastHref = window.location.href;
      scheduleAutoExtract();
    }
  }, 1200);
})();
