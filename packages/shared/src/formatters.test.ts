import { describe, expect, it } from "vitest";
import {
  buildOfficialPortalUrl,
  formatCurrencyMinor,
  formatGoogleOneBytes,
  monthlyEquivalentMinor,
  parseCurrencyMinor,
  parseGoogleOneBytes,
  sanitizeSecretText,
} from "./index.js";

describe("@gahub/shared formatters & portals", () => {
  it("formats and parses original currencies without FX mixing", () => {
    expect(formatCurrencyMinor(1999, "USD")).toBe("USD 19.99");
    expect(formatCurrencyMinor(2900, "JPY")).toBe("JPY 2,900");
    expect(parseCurrencyMinor("19.99", "USD")).toBe(1999);
    expect(parseCurrencyMinor("2,900", "JPY")).toBe(2900);
    expect(
      monthlyEquivalentMinor({
        billingCycle: "yearly",
        regularAmountMinor: 11988,
        promoAmountMinor: null,
        promoEndsAt: null,
      })
    ).toBe(999);
  });

  it("formats and parses Google One 1024-based capacities", () => {
    expect(formatGoogleOneBytes(20 * 1_099_511_627_776)).toBe("20 TB");
    expect(formatGoogleOneBytes(30 * 1_099_511_627_776)).toBe("30 TB");
    expect(parseGoogleOneBytes("28.09 GB")).toBe(Math.round(28.09 * 1_073_741_824));
  });

  it("builds whitelisted official Google portal URLs with authuser", () => {
    const url = buildOfficialPortalUrl("payments_settings", "alice@gmail.com");
    expect(url).toBe("https://payments.google.com/gp/w/home/settings?authuser=alice%40gmail.com");
  });

  it("sanitizes tokens and secrets", () => {
    expect(sanitizeSecretText("Bearer ya29.abc_123 refresh_token=1//xyz")).not.toContain("ya29.abc_123");
    expect(sanitizeSecretText("Bearer ya29.abc_123 refresh_token=1//xyz")).not.toContain("1//xyz");
  });
});
