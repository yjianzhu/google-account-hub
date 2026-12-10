// Run with the JavaScriptCore shell from the repository root. No browser or Google login needed.
const checks = [];
const results = [];
const timers = [];
let alarmsListener, installs, opens = 0, closes = 0, pageReads = 0, hubAvailable = true;
let work = [];
let profile;
const AbortSignal = { timeout: () => ({}) };
const crypto = { randomUUID: () => "fixture-profile" };
const chrome = {
  runtime: {
    onMessage: { addListener() {} }, onInstalled: { addListener(fn) { installs = fn; } },
    onStartup: { addListener() {} }, getContexts: async () => [],
    getManifest: () => ({content_scripts: [{ matches: ["https://one.google.com/*"] }]}),
    sendMessage: async message => {
      pageReads++;
      return { source: message.source, status: "identity", detectedEmail: null };
    },
  },
  storage: { local: { get: async () => ({ profileID: profile }), set: async value => { profile = value.profileID; } } },
  alarms: { get: async () => null, create: (name, config) => timers.push(config),
    onAlarm: { addListener(fn) { alarmsListener = fn; } } },
  offscreen: { createDocument: async () => { opens++; }, closeDocument: async () => { closes++; } },
  // Only read-only tab methods exist in this fixture.
  tabs: { query: async () => [{ id: 42 }], sendMessage: async (_, message) => ({
    source: message.expectedSource, detectedEmail: "one@example.test", status: "empty",
  }) },
};
async function fetch(url, options) {
  if (!hubAvailable) throw Error("Local App offline");
  if (url.endsWith("/work")) return { json: async () => ({ work }) };
  results.push({ ticket: options.headers["X-GAHub-Job"], ...JSON.parse(options.body) });
  return { json: async () => ({ok:true}) };
}
function assert(value, message) { if (!value) throw Error(message); checks.push(message); }
load("browser-extension/background.js");
async function test() {
  await installs();
  assert(timers[0].periodInMinutes === 1 && opens === 0, "idle install schedules background checking");
  work = ["one@example.test", "two@example.test"].map(email => ({email, ticket:email, pages:[{source:"play"}]}));
  alarmsListener({name: "background-sync"});
  await poll();
  assert(opens === 1 && closes === 1, "one offscreen reader used and released");
  assert(results[0].ticket === "one@example.test" && results[0].status === "empty", "matching existing tab used");
  assert(pageReads === 1 && results[1].status === "identity", "other profile never inherits first identity");
  hubAvailable = false;
  await poll();
  assert(opens === 1 && results.length === 2, "App offline does not start any reads");
  print(checks.length + " background sync checks passed");
}
test().catch(error => { print(error); quit(1); });
