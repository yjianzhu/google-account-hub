const hub = "http://127.0.0.1:47821";
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));

async function request(path, body, job) {
  const headers = { "X-GAHub-Client": "chrome-mv3-jobs-v1" };
  if (job) headers["X-GAHub-Job"] = job;
  if (body) headers["Content-Type"] = "application/json";
  const response = await fetch(hub + path, { method: body ? "POST" : "GET", headers, body: JSON.stringify(body) });
  return { ...(await response.json()), httpStatus: response.status };
}

async function runPage(job, email, page, windowId) {
  let tab;
  let result = { status: "retry" };
  let lastSnapshot;
  try {
    tab = await chrome.tabs.create({ windowId, url: page.url, active: false });
    // The worker addresses only tabs it created for this claim.
    for (let attempt = 0; attempt < 24; attempt++) {
      await delay(900);
      const data = await chrome.tabs.sendMessage(tab.id, { type: "GAHUB_EXTRACT_PAGE" }).catch(() => null);
      if (!data || data.source !== page.source) continue;
      result = data;
      if (data.detectedEmail && data.detectedEmail !== email) {
        result = { status: "identity" };
        break;
      }
      if (data.status === "verification") break;
      // Wait for two matching reads so a partially rendered card does not finish a task.
      const signature = JSON.stringify(data);
      if (["imported", "empty"].includes(data.status) && signature === lastSnapshot) break;
      lastSnapshot = signature;
      if (["imported", "empty"].includes(data.status)) result = { status: "retry" };
    }
  } catch (_) { /* A closed tab becomes a retryable source. */ }
  const reply = await request("/result", { ...result, source: page.source }, job);
  if (reply.close && tab) {
    const current = await chrome.tabs.get(tab.id).catch(() => null);
    if (current?.url === result.pageURL && !current.pendingUrl) await chrome.tabs.remove(tab.id);
  }
}

async function dispatch(job, sender) {
  if (!sender.tab || new URL(sender.url).origin !== hub || new URL(sender.url).pathname !== "/sync") {
    return { ok: false };
  }
  // The OAuth callback may arrive just before the native token exchange finishes.
  const reply = await request("/claim", {}, job);
  if (!reply.ok) return reply;
  await Promise.allSettled(reply.pages.map(page => runPage(job, reply.email, page, sender.tab.windowId)));
  return { ok: true };
}

chrome.runtime.onMessage.addListener((message, sender, respond) => {
  let operation;
  if (message.type === "GAHUB_JOB") operation = dispatch(message.job, sender);
  else if (message.type === "GAHUB_PING") operation = request("/ping");
  else if (message.type === "GAHUB_MANUAL_INGEST" && sender.url === chrome.runtime.getURL("popup.html")) {
    operation = request("/manual", message.payload);
  } else return false;
  operation.then(respond, () => respond({ ok: false, error: "无法连接本地 App，请确认 Google Account Hub 正在运行。" }));
  return true;
});
