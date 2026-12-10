const hub = "http://127.0.0.1:47821";
const alarmName = "background-sync";
let polling;

async function request(path, body = {}, extraHeaders = {}) {
  const response = await fetch(hub + path, {
    method: "POST",
    headers: { "X-GAHub-Client": "chrome-mv3-silent-v1", "Content-Type": "application/json", ...extraHeaders },
    body: JSON.stringify(body), signal: AbortSignal.timeout(8000),
  });
  return response.json();
}

async function readPage(task, page, tabs) {
  for (const tab of tabs) {
    if (tab.discarded) continue;
    const data = await chrome.tabs.sendMessage(tab.id, {
      type: "GAHUB_EXTRACT_PAGE", expectedEmail: task.email, expectedSource: page.source,
    }).catch(() => null);
    if (data?.source === page.source && data.detectedEmail === task.email && ["empty", "imported"].includes(data.status)) return data;
  }
  return chrome.runtime.sendMessage({ type: "GAHUB_READ_HTML", source: page.source, email: task.email });
}

async function sync() {
  const stored = await chrome.storage.local.get("profileID");
  const profileID = stored.profileID || crypto.randomUUID();
  if (!stored.profileID) await chrome.storage.local.set({ profileID });
  const reply = await request("/work", {}, { "X-GAHub-Profile": profileID });
  if (!reply.work?.length) return;
  const contexts = await chrome.runtime.getContexts({ contextTypes: ["OFFSCREEN_DOCUMENT"] });
  if (!contexts.length) {
    await chrome.offscreen.createDocument({
      url: "offscreen.html", reasons: ["DOM_PARSER"], justification: "在本机解析官方页面，后台同步账号资料",
    });
  }
  try {
    const tabs = await chrome.tabs.query({ url: chrome.runtime.getManifest().content_scripts[0].matches });
    // Submit each account independently. The receiver checks source, ticket, and actual page identity.
    for (const task of reply.work) {
      await Promise.allSettled(task.pages.map(async page => {
        const data = await readPage(task, page, tabs).catch(() => ({ status: "retry" }));
        await request("/result", { ...data, source: page.source }, { "X-GAHub-Job": task.ticket });
      }));
    }
  } finally {
    await chrome.offscreen.closeDocument();
  }
}

function poll() {
  if (!polling) polling = sync().catch(() => {}).finally(() => { polling = null; });
  return polling;
}
async function start() {
  if (!await chrome.alarms.get(alarmName)) await chrome.alarms.create(alarmName, { periodInMinutes: 1 });
  await poll();
}

chrome.runtime.onInstalled.addListener(start);
chrome.runtime.onStartup.addListener(start);
chrome.alarms.onAlarm.addListener(alarm => { if (alarm.name === alarmName) poll(); });
chrome.runtime.onMessage.addListener((message, sender, respond) => {
  let operation;
  if (sender.url !== chrome.runtime.getURL("popup.html")) return false;
  if (message.type === "GAHUB_PING") operation = request("/ping");
  else if (message.type === "GAHUB_MANUAL_INGEST") operation = request("/manual", message.payload);
  else return false;
  operation.then(respond, () => respond({ ok: false, error: "暂时无法连接本地 App。" }));
  return true;
});
