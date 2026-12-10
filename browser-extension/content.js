(() => {
  const EMAIL_RE = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/;

  function detectActiveGoogleEmail() {
    // 1. Standard Google top-bar account switcher button (most reliable across multi-login tabs)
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

    // 2. Fallback: look for query param `?authuser=email@domain` ONLY if no header switcher found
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
    if (host.includes("payments.google.com") || path.includes("payments-and-subscriptions")) {
      return "payments_subscriptions";
    }
    return "auto";
  }

  function extractVisibleText() {
    const raw = (document.body && document.body.innerText) ? document.body.innerText : "";
    return raw.slice(0, 120000);
  }

  chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (msg && msg.type === "GAHUB_EXTRACT_PAGE") {
      sendResponse({
        pageURL: window.location.href,
        pageType: detectPageType(),
        detectedEmail: detectActiveGoogleEmail(),
        rawText: extractVisibleText(),
      });
      return false;
    }
    return false;
  });
})();
