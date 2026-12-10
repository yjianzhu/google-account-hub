const endpoints = {
  subscriptions: "https://payments.google.com/gp/w/home/subscriptionsandservices",
  play: "https://play.google.com/store/account/subscriptions",
  country: "https://payments.google.com/gp/w/home/settings",
  storage: "https://one.google.com/storage",
  family: "https://families.google.com/families",
};

async function readSource({ source, email }) {
  const endpoint = endpoints[source];
  if (!Object.hasOwn(endpoints, source)) return { status: "retry" };
  const url = new URL(endpoint);
  url.searchParams.set("authuser", email);
  const response = await fetch(url, {
    credentials: "include", cache: "no-store", referrerPolicy: "no-referrer", signal: AbortSignal.timeout(12000),
  });
  if (response.status === 401 || response.status === 403) return { status: "verification" };
  if (!response.ok || !response.headers.get("content-type")?.includes("text/html") || !response.body) return { status: "retry" };
  const finalURL = new URL(response.url);
  const reader = response.body.getReader();
  const decoder = new TextDecoder();
  let size = 0, html = "";
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.length;
    if (size > 4 * 1024 * 1024) {
      await reader.cancel();
      return { status: "retry" };
    }
    html += decoder.decode(value, { stream: true });
  }
  const doc = new DOMParser().parseFromString(html + decoder.decode(), "text/html");
  const data = captureGooglePage(doc, finalURL, false, email, source);
  return data.source === source ? data : { status: "retry" };
}

chrome.runtime.onMessage.addListener((message, sender, respond) => {
  if (message.type !== "GAHUB_READ_HTML" || sender.id !== chrome.runtime.id || sender.tab) return false;
  readSource(message).then(respond, () => respond({ status: "retry" }));
  return true;
});
