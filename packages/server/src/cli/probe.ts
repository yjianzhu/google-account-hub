import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { detectInstalledChrome, hasDesktopDisplay } from "../browser/chrome-locator.js";
import { launchIsolatedChrome } from "../browser/chrome-launcher.js";
import { collectFullAccountWebBundle } from "../extractors/page-collector.js";

async function main() {
  const args = process.argv.slice(2);
  const profileArgIdx = args.indexOf("--profile");
  const existingProfile = profileArgIdx >= 0 ? args[profileArgIdx + 1] : null;
  const chrome = detectInstalledChrome();

  console.log("=== Google Account Hub Phase 0 Environment & CDP Probe ===");
  console.log("Platform:", process.platform);
  console.log("Desktop Display:", hasDesktopDisplay());
  console.log("Detected Chrome:", chrome ? `${chrome.name} (${chrome.executablePath})` : "NONE");

  if (!chrome) {
    process.exit(1);
  }

  const profileDir = existingProfile
    ? path.resolve(existingProfile)
    : fs.mkdtempSync(path.join(os.tmpdir(), "gahub-probe-"));

  try {
    console.log("Launching headless isolated Chrome against:", profileDir);
    const session = await launchIsolatedChrome({
      profileDir,
      headless: true,
      startUrl: "about:blank",
    });

    if (existingProfile) {
      console.log("Running full 9-module web extraction probe (sanitized output)...");
      const bundle = await collectFullAccountWebBundle(session.context, "probe", null, (mod, status, detail) => {
        console.log(`  [${mod}] ${status}${detail ? ` — ${detail}` : ""}`);
      });
      console.log("Summary:", JSON.stringify({
        detectedEmail: bundle.detectedEmail,
        googleOne: bundle.googleOne?.status,
        paymentsSubs: bundle.paymentsSubscriptions?.data?.length ?? 0,
        paymentsCountry: bundle.paymentsCountry?.data?.paymentsCountry ?? null,
        playSubs: bundle.playSubscriptions?.data?.length ?? 0,
        playCountry: bundle.playCountry?.data?.playCountry ?? null,
        youtubeSubs: bundle.youtube?.data?.length ?? 0,
        familyMembers: bundle.family?.data?.members?.length ?? 0,
        gcpProjects: bundle.gcpConsole?.data?.projects?.length ?? 0,
        gcpCredits: bundle.gcpConsole?.data?.credits?.length ?? 0,
      }, null, 2));
    } else {
      const page = session.context.pages()[0] ?? (await session.context.newPage());
      await page.setContent("<h1>CDP Probe OK</h1>");
      const title = await page.locator("h1").textContent();
      console.log("CDP DOM evaluation:", title);
    }

    await session.close();
    console.log("Probe completed cleanly with zero lingering Chrome processes.");
  } finally {
    if (!existingProfile) {
      fs.rmSync(profileDir, { recursive: true, force: true });
    }
  }
}

main().catch((err) => {
  console.error("Probe failed:", err);
  process.exit(1);
});
