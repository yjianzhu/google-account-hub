import {
  parseCurrencyMinor,
  parseGoogleOneBytes,
  type BillingCycle,
  type ExtractedFamilyData,
  type ExtractedFamilyMember,
  type ExtractedGCPBillingAccount,
  type ExtractedGCPConsoleData,
  type ExtractedGCPCredit,
  type ExtractedGCPProject,
  type ExtractedGoogleOneData,
  type ExtractedSubscription,
  type FamilyMemberStorageEntry,
  type GoogleOneStorageBreakdown,
} from "@gahub/shared";

const EMAIL_RE = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g;
const SIZE_RE = /(\d+(?:[.,]\d+)?)\s*(TB|GB|MB|KB|TiB|GiB|MiB|KiB)\b/gi;
const PRICE_RE =
  /(?:(US\$|HK\$|NT\$|CN¥|S\$|CA\$|A\$|USD|JPY|CNY|HKD|TWD|EUR|GBP|TRY|SGD|KRW|INR|AUD|CAD|[$¥￥€£₺₩₹])\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?))|(?:([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*(USD|JPY|CNY|HKD|TWD|EUR|GBP|TRY|SGD|KRW|INR|円|元))/gi;
const BILLING_ID_RE = /\b[0-9A-F]{6}-[0-9A-F]{6}-[0-9A-F]{6}\b/g;

const KNOWN_PRODUCTS: Array<{ pattern: RegExp; canonical: string }> = [
  { pattern: /google\s+ai\s+ultra/i, canonical: "Google AI Ultra" },
  { pattern: /google\s+ai\s+pro/i, canonical: "Google AI Pro" },
  { pattern: /ai\s+premium/i, canonical: "Google AI Pro" },
  { pattern: /google\s+one/i, canonical: "Google One" },
  { pattern: /youtube\s+premium/i, canonical: "YouTube Premium" },
  { pattern: /youtube\s+music/i, canonical: "YouTube Music" },
  { pattern: /google\s+play\s+pass/i, canonical: "Google Play Pass" },
  { pattern: /google\s+workspace/i, canonical: "Google Workspace" },
  { pattern: /nest\s+aware/i, canonical: "Nest Aware" },
  { pattern: /fitbit\s+premium/i, canonical: "Fitbit Premium" },
  { pattern: /gemini\s+advanced/i, canonical: "Google AI Pro" },
];

const COUNTRY_ALIASES: Array<{ keywords: string[]; canonical: string }> = [
  { keywords: ["united states", "u.s.", "usa", "美国", "美國"], canonical: "美国" },
  { keywords: ["japan", "日本"], canonical: "日本" },
  { keywords: ["hong kong", "香港"], canonical: "香港" },
  { keywords: ["taiwan", "台湾", "台灣"], canonical: "台湾" },
  { keywords: ["singapore", "新加坡"], canonical: "新加坡" },
  { keywords: ["united kingdom", "u.k.", "great britain", "英国", "英國"], canonical: "英国" },
  { keywords: ["turkey", "türkiye", "turkiye", "土耳其"], canonical: "土耳其" },
  { keywords: ["india", "印度"], canonical: "印度" },
  { keywords: ["nigeria", "尼日利亚", "奈及利亞"], canonical: "尼日利亚" },
  { keywords: ["argentina", "阿根廷"], canonical: "阿根廷" },
  { keywords: ["ukraine", "乌克兰", "烏克蘭"], canonical: "乌克兰" },
  { keywords: ["philippines", "菲律宾", "菲律賓"], canonical: "菲律宾" },
  { keywords: ["malaysia", "马来西亚", "馬來西亞"], canonical: "马来西亚" },
  { keywords: ["thailand", "泰国", "泰國"], canonical: "泰国" },
  { keywords: ["indonesia", "印度尼西亚", "印尼"], canonical: "印度尼西亚" },
  { keywords: ["vietnam", "viet nam", "越南"], canonical: "越南" },
  { keywords: ["south korea", "korea", "韩国", "韓國"], canonical: "韩国" },
  { keywords: ["china", "中国", "中國"], canonical: "中国" },
  { keywords: ["germany", "德国", "德國"], canonical: "德国" },
  { keywords: ["france", "法国", "法國"], canonical: "法国" },
  { keywords: ["canada", "加拿大"], canonical: "加拿大" },
  { keywords: ["australia", "澳大利亚", "澳洲", "澳大利亞"], canonical: "澳大利亚" },
  { keywords: ["brazil", "巴西"], canonical: "巴西" },
  { keywords: ["pakistan", "巴基斯坦"], canonical: "巴基斯坦" },
  { keywords: ["egypt", "埃及"], canonical: "埃及" },
  { keywords: ["netherlands", "荷兰", "荷蘭"], canonical: "荷兰" },
  { keywords: ["ireland", "爱尔兰", "愛爾蘭"], canonical: "爱尔兰" },
  { keywords: ["switzerland", "瑞士"], canonical: "瑞士" },
];

export function extractFirstEmail(text: string): string | null {
  const m = text.match(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/);
  return m ? m[0].toLowerCase() : null;
}

export function extractEmailFromWizGlobalData(wiz: unknown): string | null {
  if (!wiz || typeof wiz !== "object") return null;
  const obj = wiz as Record<string, unknown>;
  // Google Wiz/Boq standard keys carrying the active account email
  for (const key of ["oPEP7c", "S06Grb", "userEmail", "email"]) {
    const val = obj[key];
    if (typeof val === "string") {
      const email = extractFirstEmail(val);
      if (email) return email;
    }
  }
  // Fallback scan of short string values inside WIZ_global_data
  for (const val of Object.values(obj)) {
    if (typeof val === "string" && val.length <= 120 && val.includes("@") && !val.includes(" ")) {
      const email = extractFirstEmail(val);
      if (email && !email.endsWith("@google.com")) return email;
    }
  }
  return null;
}

export function isVerificationOrLoginPrompt(url: string, text: string): boolean {
  try {
    const parsed = new URL(url);
    if (
      parsed.hostname === "accounts.google.com" &&
      (parsed.pathname.includes("/signin") ||
        parsed.pathname.includes("/ServiceLogin") ||
        parsed.pathname.includes("/challenge") ||
        parsed.pathname.includes("/v3/signin") ||
        parsed.pathname.includes("/InteractiveLogin"))
    ) {
      return true;
    }
  } catch {
    // ignore invalid URL
  }
  const lines = text.split(/\r?\n/).map((l) => l.trim());
  return lines.some((line) =>
    /^(?:Verify (?:it['’]s you|your identity)|Confirm it['’]s you|验证您的身份|验证是您本人|驗證您的身分|Sign in to continue|请登录以继续)$/i.test(
      line
    )
  );
}

function normalizeCurrency(raw: string, context: string): string {
  const u = raw.toUpperCase();
  switch (u) {
    case "US$":
    case "$":
    case "USD":
      return "USD";
    case "HK$":
    case "HKD":
      return "HKD";
    case "NT$":
    case "TWD":
      return "TWD";
    case "CN¥":
    case "CNY":
    case "元":
      return "CNY";
    case "S$":
    case "SGD":
      return "SGD";
    case "CA$":
    case "CAD":
      return "CAD";
    case "A$":
    case "AUD":
      return "AUD";
    case "€":
    case "EUR":
      return "EUR";
    case "£":
    case "GBP":
      return "GBP";
    case "₺":
    case "TRY":
      return "TRY";
    case "₩":
    case "KRW":
      return "KRW";
    case "₹":
    case "INR":
      return "INR";
    case "¥":
    case "￥":
    case "JPY":
    case "円":
      if (/人民币|CNY|RMB/i.test(context)) return "CNY";
      return "JPY";
    default:
      return u;
  }
}

export function extractAllPrices(text: string): Array<{ currency: string; minorAmount: number; raw: string }> {
  const results: Array<{ currency: string; minorAmount: number; raw: string }> = [];
  const regex = new RegExp(PRICE_RE.source, "gi");
  let match: RegExpExecArray | null;
  while ((match = regex.exec(text)) !== null) {
    const sym = match[1] ?? match[4];
    const num = match[2] ?? match[3];
    if (!sym || !num) continue;
    const currency = normalizeCurrency(sym, text);
    const minorAmount = parseCurrencyMinor(num, currency);
    if (minorAmount != null) {
      results.push({ currency, minorAmount, raw: match[0] });
    }
  }
  return results;
}

export function extractDateISO(text: string): string | null {
  // 1) YYYY年M月D日 or YYYY-MM-DD or YYYY/MM/DD
  const cjk = text.match(/(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日/);
  if (cjk) {
    const d = new Date(Date.UTC(Number(cjk[1]), Number(cjk[2]) - 1, Number(cjk[3]), 12, 0, 0));
    if (!Number.isNaN(d.getTime())) return d.toISOString();
  }
  const iso = text.match(/(\d{4})[-/](\d{1,2})[-/](\d{1,2})/);
  if (iso) {
    const d = new Date(Date.UTC(Number(iso[1]), Number(iso[2]) - 1, Number(iso[3]), 12, 0, 0));
    if (!Number.isNaN(d.getTime())) return d.toISOString();
  }
  // 2) Month D, YYYY (English)
  const eng = text.match(/\b(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\s+(\d{1,2}),?\s+(\d{4})\b/i);
  if (eng) {
    const parsed = Date.parse(`${eng[1]} ${eng[2]}, ${eng[3]} 12:00:00 UTC`);
    if (!Number.isNaN(parsed)) return new Date(parsed).toISOString();
  }
  // 3) D Month YYYY
  const dmy = text.match(/\b(\d{1,2})\s+(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\s+(\d{4})\b/i);
  if (dmy) {
    const parsed = Date.parse(`${dmy[2]} ${dmy[1]}, ${dmy[3]} 12:00:00 UTC`);
    if (!Number.isNaN(parsed)) return new Date(parsed).toISOString();
  }
  return null;
}

function extractBillingCycle(text: string): BillingCycle {
  const lower = text.toLowerCase();
  if (/每年|\/年|\/yr|per year|yearly|annual/i.test(lower)) return "yearly";
  if (/每月|\/月|\/mo|per month|monthly/i.test(lower)) return "monthly";
  return "other";
}

function extractPlanName(text: string): string {
  const sizeMatch = text.match(/\b\d+(?:[.,]\d+)?\s*(?:TB|GB)\b/i);
  if (sizeMatch) return sizeMatch[0].toUpperCase();
  if (/家庭|family/i.test(text)) return "家庭方案";
  if (/学生|student/i.test(text)) return "学生方案";
  if (/个人|individual/i.test(text)) return "个人方案";
  return "";
}

function allByteSizes(text: string): number[] {
  const out: number[] = [];
  const re = new RegExp(SIZE_RE.source, "gi");
  let m: RegExpExecArray | null;
  while ((m = re.exec(text)) !== null) {
    const b = parseGoogleOneBytes(m[0]);
    if (b != null) out.push(b);
  }
  return out;
}

/**
 * Walks nested AF_initDataCallback / XHR JSON arrays for Google One storage structures.
 */
function walkJsonForGoogleOne(payloads: unknown[]): Partial<GoogleOneStorageBreakdown> {
  const found: Partial<GoogleOneStorageBreakdown> = {};
  const visit = (node: unknown, depth: number) => {
    if (depth > 10 || node == null) return;
    if (Array.isArray(node)) {
      // Look for [driveBytes, gmailBytes, photosBytes] or large integer quota tuples
      // Also look for labeled objects/tuples
      for (const item of node) visit(item, depth + 1);
    } else if (typeof node === "object") {
      const obj = node as Record<string, unknown>;
      if (typeof obj.storageQuota === "object" && obj.storageQuota) {
        const sq = obj.storageQuota as Record<string, unknown>;
        if (sq.limit != null) found.totalLimitBytes = Number(sq.limit);
        if (sq.usage != null) found.totalUsedBytes = Number(sq.usage);
        if (sq.usageInDrive != null) found.driveBytes = Number(sq.usageInDrive);
      }
      for (const val of Object.values(obj)) visit(val, depth + 1);
    }
  };
  for (const p of payloads) visit(p, 0);
  return found;
}

export function parseGoogleOneData(
  rawText: string,
  structuredPayloads: unknown[] = []
): ExtractedGoogleOneData | null {
  const fromJson = walkJsonForGoogleOne(structuredPayloads);
  const lines = rawText
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);

  let totalLimitBytes: number | null = fromJson.totalLimitBytes ?? null;
  let totalUsedBytes: number | null = fromJson.totalUsedBytes ?? null;
  let driveBytes: number | null = fromJson.driveBytes ?? null;
  let gmailBytes: number | null = fromJson.gmailBytes ?? null;
  let photosBytes: number | null = fromJson.photosBytes ?? null;
  let otherBytes: number | null = fromJson.otherBytes ?? null;
  const familyMembersUsage: FamilyMemberStorageEntry[] = [];
  const seenFamilyMemberNames = new Set<string>();

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const lower = line.toLowerCase();
    const nextLine = i + 1 < lines.length ? lines[i + 1] : "";
    const window = `${line} ${nextLine}`;

    // Total used of total limit: e.g. "已用 28.09 GB（共 20 TB）" or "28.09 GB of 20 TB used"
    if (totalLimitBytes == null && (lower.includes("共") || lower.includes(" of ") || lower.includes(" / "))) {
      const sizes = allByteSizes(window);
      if (sizes.length >= 2 && sizes[1] >= sizes[0]) {
        totalUsedBytes = sizes[0];
        totalLimitBytes = sizes[1];
      }
    }

    if (
      driveBytes == null &&
      /^(?:google\s+drive|google\s+云端硬盘|google\s+雲端硬碟)(?:$|[\s:：·(（])/i.test(line)
    ) {
      driveBytes = parseGoogleOneBytes(window);
    } else if (gmailBytes == null && /^gmail(?:$|[\s:：·(（])/i.test(line)) {
      gmailBytes = parseGoogleOneBytes(window);
    } else if (
      photosBytes == null &&
      /^(?:google\s+photos|google\s+相册|google\s+相簿)(?:$|[\s:：·(（])/i.test(line)
    ) {
      photosBytes = parseGoogleOneBytes(window);
    } else if (
      otherBytes == null &&
      /^(?:device\s+backup|设备备份|裝置備份|other|其他)(?:$|[\s:：·(（])/i.test(line)
    ) {
      otherBytes = parseGoogleOneBytes(window);
    }

    // Family member storage lines: e.g. "家庭成员 / Family members" section with Name / Email + size
    if (/家庭成员|family\s+member/i.test(line)) {
      const hasSizeRe = new RegExp(SIZE_RE.source, "i");
      for (let j = i + 1; j < Math.min(lines.length, i + 25); j++) {
        const candidate = lines[j];
        if (/^(?:google\s+drive|gmail|google\s+photos|清理空间|get\s+more\s+storage)/i.test(candidate)) {
          break;
        }
        const candNext = j + 1 < lines.length ? lines[j + 1] : "";
        const sz = parseGoogleOneBytes(candidate) ?? parseGoogleOneBytes(candNext);
        const email = extractFirstEmail(candidate) ?? extractFirstEmail(candNext);
        if (sz != null && candidate.length <= 80 && !hasSizeRe.test(candidate)) {
          const name = candidate.replace(EMAIL_RE, "").trim() || email || candidate;
          const key = (email || name).toLowerCase();
          if (!seenFamilyMemberNames.has(key) && !/^(?:已用|used|total|共|google)/i.test(name)) {
            seenFamilyMemberNames.add(key);
            familyMembersUsage.push({
              memberName: name,
              memberEmail: email,
              usedBytes: sz,
            });
          }
        }
      }
    }
  }

  // Detect Google One / AI plan tier & role
  const joined = lines.join("\n");
  let aiPlanTier: string | null = null;
  let planName: string | null = null;
  if (/google\s+ai\s+ultra/i.test(joined)) {
    aiPlanTier = "Google AI Ultra";
    planName = "Google AI Ultra";
  } else if (/google\s+ai\s+pro|ai\s+premium/i.test(joined)) {
    aiPlanTier = "Google AI Pro";
    planName = "Google AI Pro";
  } else if (/google\s+one/i.test(joined)) {
    planName = "Google One";
  }

  let aiPlanRole: "payer" | "shared" | "free" | "unknown" = "unknown";
  let isFamilyShared = false;
  if (/(?:共享.*家庭|家庭.*共享|与家人共享|shared\s+with\s+family|family\s+sharing|由.*共享|shared\s+by)/i.test(joined)) {
    isFamilyShared = true;
    if (/由.*共享|shared\s+by|家庭组管理员.*管理|managed\s+by\s+your\s+family\s+manager/i.test(joined)) {
      aiPlanRole = "shared";
    } else {
      aiPlanRole = "payer";
    }
  } else if (aiPlanTier || (totalLimitBytes != null && totalLimitBytes > 16 * 1_073_741_824)) {
    aiPlanRole = "payer";
  } else if (totalLimitBytes != null && totalLimitBytes <= 16 * 1_073_741_824) {
    aiPlanRole = "free";
  }

  let aiCreditsInfo: string | null = null;
  const creditsLine = lines.find((l) => /ai\s+credits?|ai\s*积分|ai\s*點數/i.test(l));
  if (creditsLine) {
    aiCreditsInfo = creditsLine.slice(0, 140);
  }

  const hasAny =
    totalLimitBytes != null ||
    totalUsedBytes != null ||
    driveBytes != null ||
    gmailBytes != null ||
    photosBytes != null ||
    aiPlanTier != null ||
    familyMembersUsage.length > 0;

  if (!hasAny) return null;

  const breakdown: GoogleOneStorageBreakdown = {
    totalLimitBytes,
    totalUsedBytes,
    driveBytes,
    gmailBytes,
    photosBytes,
    otherBytes,
    familyMembersUsage,
    planName,
    isFamilyShared,
  };

  return {
    breakdown,
    aiPlanTier,
    aiPlanRole,
    aiCreditsInfo,
    subscriptions: parseSubscriptionsFromText(rawText, "Google One"),
  };
}

export function parseSubscriptionsFromText(
  rawText: string,
  defaultChannel: string = "Google"
): ExtractedSubscription[] {
  const lines = rawText
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);

  const found: ExtractedSubscription[] = [];
  const seen = new Set<string>();

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const matchedProduct = KNOWN_PRODUCTS.find((p) => p.pattern.test(line));
    if (!matchedProduct) continue;

    // Collect compact neighborhood up to 8 lines until next known product heading
    const blockLines = [line];
    for (let j = i + 1; j < Math.min(lines.length, i + 9); j++) {
      if (KNOWN_PRODUCTS.some((p) => p.pattern.test(lines[j])) && j > i + 1) break;
      blockLines.push(lines[j]);
    }
    const blockText = blockLines.join(" ");
    const prices = extractAllPrices(blockText);
    if (prices.length === 0) continue;

    let regular = prices[0];
    let promoAmountMinor: number | null = null;
    let promoEndsAt: string | null = null;

    if (prices.length >= 2 && /优惠|折扣|促销|promo|offer|then\s+|之后|首月|试用|trial/i.test(blockText)) {
      // Often "US$9.99/mo for 3 months, then US$19.99/mo"
      const sorted = [...prices].sort((a, b) => a.minorAmount - b.minorAmount);
      if (sorted[0].currency === sorted[sorted.length - 1].currency && sorted[0].minorAmount < sorted[sorted.length - 1].minorAmount) {
        promoAmountMinor = sorted[0].minorAmount;
        regular = sorted[sorted.length - 1];
      }
      const promoLine = blockLines.find((l) => /优惠|promo|offer|trial|until|至|到期/i.test(l));
      if (promoLine) promoEndsAt = extractDateISO(promoLine);
    }

    const dedupKey = `${matchedProduct.canonical}|${regular.currency}|${regular.minorAmount}`;
    if (seen.has(dedupKey)) continue;
    seen.add(dedupKey);

    const lower = blockText.toLowerCase();
    let status = "active";
    if (/已取消|canceled|cancelled|已过期|expired/i.test(lower)) status = "cancelled";
    else if (/已暂停|paused/i.test(lower)) status = "paused";

    const renewalLine = blockLines.find((l) =>
      /续订|续费|下次|扣款|renews|renewal|next\s+payment|next\s+billing|billing\s+date/i.test(l)
    );
    const renewalAt = renewalLine ? extractDateISO(renewalLine) : extractDateISO(blockText);

    const channel = /google\s+play/i.test(lower)
      ? "Google Play"
      : /apple/i.test(lower)
      ? "Apple"
      : /youtube/i.test(defaultChannel)
      ? "YouTube"
      : defaultChannel;

    const beneficiaryScope: "individual" | "family_shared" | "unknown" = /家庭|family/i.test(lower)
      ? "family_shared"
      : /个人|individual/i.test(lower)
      ? "individual"
      : "unknown";

    found.push({
      product: matchedProduct.canonical,
      planName: extractPlanName(blockText),
      channel,
      billingCycle: extractBillingCycle(blockText),
      regularAmountMinor: regular.minorAmount,
      promoAmountMinor,
      promoEndsAt,
      currency: regular.currency,
      renewalAt,
      status,
      beneficiaryScope,
    });
  }

  return found;
}

export function isExplicitEmptySubscriptions(rawText: string): boolean {
  return /(?:no\s+(?:active\s+)?subscriptions|you\s+(?:have\s+no|don['’]t\s+have\s+any)\s+(?:active\s+)?(?:subscriptions|memberships)|暂无订阅|没有任何订阅|您没有任何订阅|无有效订阅|没有有效会员)/i.test(
    rawText
  );
}

export function parseRegionFromText(rawText: string): string | null {
  const lines = rawText
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const isLabel =
      /国家\s*\/\s*地区|國家\s*\/\s*地區|country\s*\/\s*region|billing\s+country|付款资料|payments\s+profile|google\s+play\s+country|国家或地区|地区设置/i.test(
        line
      );
    if (!isLabel) continue;
    const slice = lines
      .slice(i, Math.min(lines.length, i + 4))
      .join(" ")
      .toLowerCase();
    for (const entry of COUNTRY_ALIASES) {
      if (entry.keywords.some((kw) => slice.includes(kw))) {
        return entry.canonical;
      }
    }
  }
  return null;
}

export function parseFamilyData(rawText: string): ExtractedFamilyData | null {
  if (
    /(?:you(?:'re|’re|\s+are)\s+not\s+(?:in|part\s+of)\s+a\s+family\s+group|create\s+a\s+family\s+group|您尚未加入家庭组|你尚未加入家庭组|创建家庭组|尚未加入任何家庭组)/i.test(
      rawText
    )
  ) {
    return { inFamily: false, members: [] };
  }

  const lines = rawText
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);

  const members: ExtractedFamilyMember[] = [];
  const seenEmails = new Set<string>();
  const ignoreNameTokens = [
    "家庭组管理员",
    "家庭管理员",
    "家庭成员",
    "成员",
    "已发送邀请",
    "已邀请",
    "family manager",
    "member",
    "invited",
    "invitation sent",
    "parent",
    "管理",
    "移除",
    "manage",
    "remove",
    "你的家庭组",
    "your family group",
  ];

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const email = extractFirstEmail(line);
    if (!email || seenEmails.has(email)) continue;
    if (/google\s+account:|google\s+账号：|google\s+帳戶：/i.test(line)) continue;

    const prev = i > 0 && !extractFirstEmail(lines[i - 1]) ? lines[i - 1].toLowerCase() : "";
    const next = i + 1 < lines.length && !extractFirstEmail(lines[i + 1]) ? lines[i + 1].toLowerCase() : "";
    const ctx = `${prev} ${next}`;

    let role: "manager" | "member" | "invited" | null = null;
    let status: "active" | "invited" = "active";

    if (/家庭组管理员|家庭管理员|family\s+manager|群组管理员/i.test(prev) || /家庭组管理员|家庭管理员|family\s+manager|群组管理员/i.test(ctx)) {
      role = "manager";
    } else if (/已发送邀请|已邀请|invitation\s+sent|invited|pending\s+invitation/i.test(ctx)) {
      role = "invited";
      status = "invited";
    } else if (/家庭成员|成员|member|家长|parent/i.test(ctx)) {
      role = "member";
    } else if (members.length > 0 || /家庭组|family\s+group/i.test(rawText)) {
      role = "member";
    }

    if (!role) continue;

    let displayName = "";
    for (let back = i - 1; back >= Math.max(0, i - 2); back--) {
      const cand = lines[back];
      if (extractFirstEmail(cand)) continue;
      const lower = cand.toLowerCase();
      if (ignoreNameTokens.some((t) => lower === t || lower.startsWith(t))) continue;
      if (cand.length <= 48) {
        displayName = cand;
        break;
      }
    }

    seenEmails.add(email);
    members.push({ name: displayName, email, role, status });
  }

  if (members.length === 0) return null;
  const manager = members.find((m) => m.role === "manager");
  const groupLabel = manager ? `${manager.name || manager.email} 的家庭组` : "Google 家庭组";
  return { inFamily: true, groupLabel, members };
}

export function parseGCPConsoleData(
  rawText: string,
  networkPayloads: unknown[] = []
): ExtractedGCPConsoleData {
  const projectsMap = new Map<string, ExtractedGCPProject>();
  const billingMap = new Map<string, ExtractedGCPBillingAccount>();
  const credits: ExtractedGCPCredit[] = [];
  const seenCreditKeys = new Set<string>();

  // Layer 1: Walk structured JSON responses captured from console.cloud.google.com / clients6.google.com
  const walk = (node: unknown, depth: number) => {
    if (depth > 8 || node == null) return;
    if (Array.isArray(node)) {
      for (const item of node) walk(item, depth + 1);
      return;
    }
    if (typeof node === "object") {
      const obj = node as Record<string, unknown>;
      // Cloud Resource Manager style project object
      if (typeof obj.projectId === "string" && (typeof obj.projectNumber === "string" || typeof obj.projectNumber === "number")) {
        const pNum = String(obj.projectNumber);
        if (/^\d{6,}$/.test(pNum)) {
          projectsMap.set(pNum, {
            projectNumber: pNum,
            projectId: obj.projectId,
            displayName: typeof obj.name === "string" ? obj.name : typeof obj.displayName === "string" ? obj.displayName : obj.projectId,
            lifecycleState: typeof obj.lifecycleState === "string" ? obj.lifecycleState : typeof obj.state === "string" ? obj.state : "ACTIVE",
          });
        }
      }
      // Cloud Billing style billingAccount object
      if (typeof obj.name === "string" && /^billingAccounts\/[0-9A-F]{6}-[0-9A-F]{6}-[0-9A-F]{6}$/.test(obj.name)) {
        const bid = obj.name.replace("billingAccounts/", "");
        billingMap.set(bid, {
          billingAccountId: bid,
          displayName: typeof obj.displayName === "string" ? obj.displayName : bid,
          currency: typeof obj.currencyCode === "string" ? obj.currencyCode : "USD",
          open: typeof obj.open === "boolean" ? obj.open : true,
        });
      }
      for (const v of Object.values(obj)) walk(v, depth + 1);
    }
  };
  for (const payload of networkPayloads) walk(payload, 0);

  // Layer 2: Rendered console DOM text extraction for Billing IDs, Credits & Projects
  const lines = rawText
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const bidMatch = line.match(BILLING_ID_RE);
    if (bidMatch) {
      for (const bid of bidMatch) {
        if (!billingMap.has(bid)) {
          const prev = i > 0 ? lines[i - 1] : "";
          const next = i + 1 < lines.length ? lines[i + 1] : "";
          const ctx = `${prev} ${line} ${next}`;
          const prices = extractAllPrices(ctx);
          billingMap.set(bid, {
            billingAccountId: bid,
            displayName: prev && prev.length <= 64 && !BILLING_ID_RE.test(prev) ? prev : `Billing ${bid.slice(0, 6)}`,
            currency: prices[0]?.currency ?? "USD",
            open: !/closed|已关闭|停用/i.test(ctx),
            estimatedMonthSpendMinor: prices[0]?.minorAmount ?? null,
          });
        }
      }
    }

    // Free Trial / Promotional Credits
    if (/free\s+trial|免费试用|促销赠金|promotional\s+credit|billing\s+credit|赠金余额|credit\s+remaining/i.test(line)) {
      const slice = lines.slice(i, Math.min(lines.length, i + 7)).join(" ");
      const prices = extractAllPrices(slice);
      if (prices.length > 0) {
        const sorted = [...prices].sort((a, b) => a.minorAmount - b.minorAmount);
        const remaining = sorted[0];
        const original = sorted[sorted.length - 1];
        const expiresAt = extractDateISO(slice);
        const label = /free\s+trial|免费试用/i.test(line) ? "GCP 免费试用赠金" : line.slice(0, 64);
        const key = `${label}|${original.currency}|${original.minorAmount}`;
        if (!seenCreditKeys.has(key)) {
          seenCreditKeys.add(key);
          const firstBid = [...billingMap.keys()][0] ?? null;
          credits.push({
            label,
            billingAccountId: firstBid,
            originalAmountMinor: original.minorAmount,
            remainingAmountMinor: remaining.minorAmount,
            currency: original.currency,
            expiresAt,
            scopeNote: slice.slice(0, 140),
          });
        }
      }
    }
  }

  return {
    projects: [...projectsMap.values()],
    billingAccounts: [...billingMap.values()],
    credits,
  };
}
