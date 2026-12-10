import { createHubServer } from "./app.js";
import { detectInstalledChrome, hasDesktopDisplay } from "./browser/chrome-locator.js";

const HOST = process.env.GAHUB_HOST?.trim() || "127.0.0.1";
const PORT = Number(process.env.GAHUB_PORT || "47820");

async function main() {
  const ctx = await createHubServer({ host: HOST, port: PORT });

  const shutdown = async () => {
    await ctx.close();
    process.exit(0);
  };
  process.on("SIGINT", shutdown);
  process.on("SIGTERM", shutdown);

  await ctx.app.listen({ host: HOST, port: PORT });
  const chrome = detectInstalledChrome();
  console.log(`\n🚀 Google Account Hub Server running at http://${HOST}:${PORT}`);
  console.log(`   Platform: ${process.platform} | Display: ${hasDesktopDisplay() ? "Desktop GUI" : "Headless (Remote Viewport Login enabled)"}`);
  console.log(`   Browser:  ${chrome ? `${chrome.name} (${chrome.executablePath})` : "Not detected (install Google Chrome or set GAHUB_CHROME_PATH)"}\n`);
}

main().catch((err) => {
  console.error("Failed to start Google Account Hub:", err);
  process.exit(1);
});
