import Foundation

/// Pure-Swift bilingual (Chinese & English) parser for visible text copied or extracted from
/// Google One, Google Payments, Google Play Subscriptions, and Google Families official pages.
public enum GooglePageTextParser {
    private static let emailRegex = try! NSRegularExpression(
        pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#,
        options: []
    )

    private static let sizeRegex = try! NSRegularExpression(
        pattern: #"(\d+(?:[.,]\d+)?)\s*(TB|GB|MB|KB|TiB|GiB|MiB|KiB)\b"#,
        options: [.caseInsensitive]
    )

    private static let priceRegex = try! NSRegularExpression(
        pattern: #"(?:(US\$|HK\$|NT\$|CN¥|S\$|USD|JPY|CNY|HKD|TWD|EUR|GBP|TRY|SGD|KRW|[$¥￥€£₺₩])\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?))|(?:([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*(USD|JPY|CNY|HKD|TWD|EUR|GBP|TRY|SGD|KRW|円|元))"#,
        options: [.caseInsensitive]
    )

    private static let knownProducts: [(pattern: String, canonical: String)] = [
        ("google ai ultra", "Google AI Ultra"),
        ("google ai pro", "Google AI Pro"),
        ("ai premium", "Google AI Pro"),
        ("google one", "Google One"),
        ("youtube premium", "YouTube Premium"),
        ("youtube music", "YouTube Music"),
        ("google play pass", "Google Play Pass"),
        ("google workspace", "Google Workspace"),
        ("nest aware", "Nest Aware"),
        ("fitbit premium", "Fitbit Premium"),
    ]

    private static let countryAliases: [(keywords: [String], canonical: String)] = [
        (["united states", "美国", "美國"], "美国"),
        (["japan", "日本"], "日本"),
        (["hong kong", "香港"], "香港"),
        (["taiwan", "台湾", "台灣"], "台湾"),
        (["singapore", "新加坡"], "新加坡"),
        (["united kingdom", "英国", "英國"], "英国"),
        (["turkey", "türkiye", "土耳其"], "土耳其"),
        (["india", "印度"], "印度"),
        (["nigeria", "尼日利亚"], "尼日利亚"),
        (["china", "中国", "中國"], "中国"),
        (["germany", "德国", "德國"], "德国"),
        (["canada", "加拿大"], "加拿大"),
        (["australia", "澳大利亚", "澳洲"], "澳大利亚"),
        (["south korea", "korea", "韩国", "韓國"], "韩国"),
    ]

    public static func parse(
        rawText: String,
        pageTypeHint: IngestPageType = .auto,
        pageURL: String? = nil,
        detectedEmail: String? = nil,
        source: String = "clipboard_parse"
    ) -> BrowserPageSnapshotPayload {
        let lines = rawText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let inferredType = inferPageType(hint: pageTypeHint, pageURL: pageURL, lines: lines)
        let extractedEmail = detectedEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            ?? extractHeaderAccountEmail(from: lines)

        var payload = BrowserPageSnapshotPayload(
            pageType: inferredType,
            source: source,
            pageURL: pageURL,
            detectedEmail: extractedEmail,
            capturedAt: Date()
        )

        // Always try extracting country, storage breakdown, subscriptions, and family members
        // so mixed pages (e.g. myaccount.google.com/payments-and-subscriptions or one.google.com) capture everything cleanly.
        if let country = parsePaymentsCountry(lines: lines, pageType: inferredType) {
            if inferredType == .playSubscriptions {
                payload.playCountry = country
            } else {
                payload.paymentsCountry = country
            }
        }

        if inferredType == .googleOneStorage || inferredType == .auto {
            payload.storageBreakdown = parseGoogleOneStorageBreakdown(lines: lines)
        }

        if inferredType == .families || inferredType == .auto {
            let members = parseFamilyMembers(lines: lines)
            if !members.isEmpty {
                payload.familyMembers = members
                if let mgr = members.first(where: { $0.role == "manager" }) {
                    payload.familyGroupLabel = "\(mgr.name.isEmpty ? mgr.email : mgr.name) 的家庭组"
                } else {
                    payload.familyGroupLabel = "Google 家庭组"
                }
            }
        }

        if inferredType == .paymentsSubscriptions || inferredType == .playSubscriptions || inferredType == .googleOneStorage || inferredType == .auto {
            payload.subscriptions = parseSubscriptions(lines: lines, pageType: inferredType)
        }

        return payload
    }

    // MARK: - Page Type & Header Email

    private static func inferPageType(hint: IngestPageType, pageURL: String?, lines: [String]) -> IngestPageType {
        if hint != .auto { return hint }
        if let url = pageURL?.lowercased() {
            if url.contains("families.google.com") { return .families }
            if url.contains("one.google.com") { return .googleOneStorage }
            if url.contains("play.google.com") { return .playSubscriptions }
            if url.contains("payments.google.com") || url.contains("payments-and-subscriptions") {
                return .paymentsSubscriptions
            }
        }
        let joined = lines.joined(separator: "\n").lowercased()
        if joined.contains("家庭组管理员") || joined.contains("family manager") || joined.contains("你的家庭组") || joined.contains("your family group") {
            return .families
        }
        if (joined.contains("google 云端硬盘") || joined.contains("google drive"))
            && joined.contains("gmail")
            && (joined.contains("google 相册") || joined.contains("google photos"))
        {
            return .googleOneStorage
        }
        if joined.contains("付款资料") || joined.contains("payments profile") || joined.contains("订阅和服务") || joined.contains("subscriptions") {
            return .paymentsSubscriptions
        }
        return .auto
    }

    private static func extractHeaderAccountEmail(from lines: [String]) -> String? {
        for line in lines.prefix(12) {
            let lower = line.lowercased()
            if lower.contains("google account") || lower.contains("google 账号") || lower.contains("google 帳戶") {
                if let email = firstEmail(in: line) {
                    return email
                }
            }
        }
        return nil
    }

    // MARK: - Google One Exact Storage Breakdown

    public static func parseGoogleOneBytes(from text: String) -> Int64? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = sizeRegex.firstMatch(in: text, options: [], range: range),
              let numRange = Range(match.range(at: 1), in: text),
              let unitRange = Range(match.range(at: 2), in: text)
        else { return nil }

        let numStr = text[numRange].replacingOccurrences(of: ",", with: ".")
        guard let value = Double(numStr) else { return nil }
        let unit = text[unitRange].uppercased()
        let multiplier: Double
        switch unit {
        case "TB", "TIB": multiplier = 1_099_511_627_776
        case "GB", "GIB": multiplier = 1_073_741_824
        case "MB", "MIB": multiplier = 1_048_576
        case "KB", "KIB": multiplier = 1_024
        default: return nil
        }
        return Int64((value * multiplier).rounded())
    }

    private static func parseGoogleOneStorageBreakdown(lines: [String]) -> GoogleOneStorageBreakdown? {
        var driveBytes: Int64?
        var gmailBytes: Int64?
        var photosBytes: Int64?
        var totalUsed: Int64?
        var totalLimit: Int64?

        for (idx, line) in lines.enumerated() {
            let lower = line.lowercased()
            let window = ([line] + (idx + 1 < lines.count ? [lines[idx + 1]] : [])).joined(separator: " ")

            // Total used / limit pattern e.g. "已用 28.09 GB（共 20 TB）" or "28.09 GB of 20 TB used"
            if totalLimit == nil, (lower.contains("共") || lower.contains(" of ")) {
                let sizes = allByteSizes(in: line)
                if sizes.count >= 2 {
                    totalUsed = sizes[0]
                    totalLimit = sizes[1]
                }
            }

            if driveBytes == nil,
               (lower == "google 云端硬盘" || lower == "google drive" || lower.hasPrefix("google 云端硬盘") || lower.hasPrefix("google drive"))
            {
                driveBytes = parseGoogleOneBytes(from: window)
            } else if gmailBytes == nil, (lower == "gmail" || lower.hasPrefix("gmail ")) {
                gmailBytes = parseGoogleOneBytes(from: window)
            } else if photosBytes == nil,
                      (lower == "google 相册" || lower == "google 相簿" || lower == "google photos" || lower.hasPrefix("google 相册") || lower.hasPrefix("google photos"))
            {
                photosBytes = parseGoogleOneBytes(from: window)
            }
        }

        if driveBytes == nil && gmailBytes == nil && photosBytes == nil && totalUsed == nil && totalLimit == nil {
            return nil
        }

        return GoogleOneStorageBreakdown(
            totalLimitBytes: totalLimit,
            totalUsedBytes: totalUsed,
            driveBytes: driveBytes,
            gmailBytes: gmailBytes,
            photosBytes: photosBytes,
            otherBytes: nil,
            familyMembersUsage: []
        )
    }

    // MARK: - Family Members Parser

    private static func parseFamilyMembers(lines: [String]) -> [ParsedFamilyMemberCandidate] {
        var results: [ParsedFamilyMemberCandidate] = []
        var seenEmails: Set<String> = []

        for (idx, line) in lines.enumerated() {
            guard let email = firstEmail(in: line) else { continue }
            guard !seenEmails.contains(email) else { continue }

            // Skip top Google Account switcher header if it's purely "Google Account: Name (email)"
            if line.lowercased().contains("google account:") || line.lowercased().contains("google 账号：") {
                continue
            }

            // Inspect only immediate adjacent non-email lines (`idx - 1` prioritized over `idx + 1`)
            // so a neighboring member's role line never bleeds across entries.
            var roleLines: [String] = []
            if idx - 1 >= 0, firstEmail(in: lines[idx - 1]) == nil {
                roleLines.append(lines[idx - 1].lowercased())
            }
            if idx + 1 < lines.count, firstEmail(in: lines[idx + 1]) == nil {
                roleLines.append(lines[idx + 1].lowercased())
            }
            let contextJoined = roleLines.joined(separator: " ")

            let role: String
            let status: String
            if let prev = roleLines.first, isManagerKeyword(prev) {
                role = "manager"
                status = "active"
            } else if let prev = roleLines.first, isInvitedKeyword(prev) {
                role = "invited"
                status = "invited"
            } else if let prev = roleLines.first, isMemberKeyword(prev) {
                role = "member"
                status = "active"
            } else if isManagerKeyword(contextJoined) {
                role = "manager"
                status = "active"
            } else if isInvitedKeyword(contextJoined) {
                role = "invited"
                status = "invited"
            } else if isMemberKeyword(contextJoined) {
                role = "member"
                status = "active"
            } else {
                // Only treat as member if we are confidently on a family page or already saw a manager/member
                guard !results.isEmpty || lines.joined(separator: "\n").lowercased().contains("family")
                    || lines.joined(separator: "\n").contains("家庭")
                else { continue }
                role = "member"
                status = "active"
            }

            // Pick best display name from 1-2 lines above the email
            var displayName = ""
            for back in stride(from: idx - 1, through: max(0, idx - 2), by: -1) {
                let candidate = lines[back]
                let lower = candidate.lowercased()
                if firstEmail(in: candidate) != nil { continue }
                if isRoleOrControlLine(lower) { continue }
                if candidate.count <= 48 {
                    displayName = candidate
                    break
                }
            }

            seenEmails.insert(email)
            results.append(ParsedFamilyMemberCandidate(
                name: displayName,
                email: email,
                role: role,
                status: status
            ))
        }

        return results
    }

    private static func isManagerKeyword(_ lower: String) -> Bool {
        lower.contains("家庭组管理员") || lower.contains("家庭管理员")
            || lower.contains("family manager") || lower.contains("群组管理员")
    }

    private static func isInvitedKeyword(_ lower: String) -> Bool {
        lower.contains("已发送邀请") || lower.contains("已邀请")
            || lower.contains("invitation sent") || lower.contains("invited")
            || lower.contains("pending invitation")
    }

    private static func isMemberKeyword(_ lower: String) -> Bool {
        lower.contains("家庭成员") || lower.contains("成员")
            || lower.contains("member") || lower.contains("家长")
            || lower.contains("parent")
    }

    private static func isRoleOrControlLine(_ lower: String) -> Bool {
        let ignoreTokens = [
            "家庭组管理员", "家庭管理员", "家庭成员", "成员", "已发送邀请", "已邀请",
            "family manager", "member", "invited", "invitation sent", "parent",
            "管理", "移除", "manage", "remove", "send invitations", "发送邀请",
            "你的家庭组", "your family group", "家庭成员人数",
        ]
        return ignoreTokens.contains(where: { lower == $0 || lower.hasPrefix($0) })
    }

    // MARK: - Subscriptions & Payments Country Parser

    private static func parsePaymentsCountry(lines: [String], pageType: IngestPageType) -> String? {
        for (idx, line) in lines.enumerated() {
            let lower = line.lowercased()
            let isCountryLabel = lower.contains("国家/地区") || lower.contains("國家/地區")
                || lower.contains("country/region") || lower.contains("billing country")
                || lower.contains("付款资料") || lower.contains("payments profile")
            guard isCountryLabel else { continue }

            let searchSlice = ([line] + Array(lines.dropFirst(idx + 1).prefix(3))).joined(separator: " ").lowercased()
            for entry in countryAliases {
                if entry.keywords.contains(where: { searchSlice.contains($0) }) {
                    return entry.canonical
                }
            }
        }
        return nil
    }

    /// The extension supplies one semantic card, with its visible title first for third-party products.
    static func subscriptionCard(_ text: String, pageType: IngestPageType) -> ParsedSubscriptionCandidate? {
        let lines = text.components(separatedBy: .newlines).filter { !$0.isEmpty }
        guard let title = lines.first, title.count <= 160,
              priceRegex.numberOfMatches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) == 1,
              let (currency, amount) = extractFirstPrice(in: text) else { return nil }
        let products = Set(knownProducts.filter { text.localizedCaseInsensitiveContains($0.pattern) }.map(\.canonical))
        guard products.count <= 1 else { return nil }
        let product = products.first ?? title
        let lower = text.lowercased()
        let status: String
        if ["已取消", "cancelled", "canceled"].contains(where: lower.contains) { status = "cancelled" }
        else if ["暂停", "paused"].contains(where: lower.contains) { status = "paused" }
        else if ["有效", "生效中", "续订", "下次", "renews", "next payment", "active subscription"].contains(where: lower.contains)
                    || lines.contains(where: { $0.lowercased() == "active" }) { status = "active" }
        else { status = "unknown" }
        return ParsedSubscriptionCandidate(product: product, planName: extractPlanName(in: text, product: product),
            channel: pageType == .playSubscriptions || lower.contains("google play") ? "Google Play" : "Google",
            billingCycle: extractBillingCycle(in: text), regularAmountMinor: amount, currency: currency,
            renewalAt: renewalDate(in: lines), status: status)
    }

    private static func renewalDate(in lines: [String]) -> Date? {
        for (index, line) in lines.enumerated() {
            let label = line.lowercased()
            if ["续订", "续费", "下次", "renews", "renewal", "next payment", "next billing"].contains(where: label.contains) {
                return extractDate(in: lines[index...].prefix(2).joined(separator: " "))
            }
        }
        return nil
    }

    private static func parseSubscriptions(lines: [String], pageType: IngestPageType) -> [ParsedSubscriptionCandidate] {
        var found: [ParsedSubscriptionCandidate] = []
        var seenProducts: Set<String> = []

        for (idx, line) in lines.enumerated() {
            let lower = line.lowercased()
            guard let matched = knownProducts.first(where: { lower.contains($0.pattern) }) else {
                continue
            }

            // Look in a compact 6-line neighborhood around the product name for price, plan & renewal date
            let windowEnd = min(lines.count - 1, idx + 6)
            let blockLines = [line] + lines[(idx + 1)..<(windowEnd + 1)].prefix { next in
                !knownProducts.contains { next.localizedCaseInsensitiveContains($0.pattern) }
            }
            let blockText = blockLines.joined(separator: " ")

            guard let (currency, amountMinor) = extractFirstPrice(in: blockText) else {
                continue
            }

            let dedupKey = "\(matched.canonical)|\(currency)|\(amountMinor)"
            guard !seenProducts.contains(dedupKey) else { continue }
            seenProducts.insert(dedupKey)

            let cycle = extractBillingCycle(in: blockText)
            let plan = extractPlanName(in: blockText, product: matched.canonical)
            let renewal = extractDate(in: blockText)
            let lowerBlock = blockText.lowercased()
            let status: String
            if lowerBlock.contains("已取消") || lowerBlock.contains("canceled") || lowerBlock.contains("cancelled") {
                status = "cancelled"
            } else if lowerBlock.contains("已暂停") || lowerBlock.contains("paused") {
                status = "paused"
            } else {
                status = "active"
            }

            let channel = (pageType == .playSubscriptions || lowerBlock.contains("google play"))
                ? "Google Play"
                : (lowerBlock.contains("apple") ? "Apple" : "Google")

            found.append(ParsedSubscriptionCandidate(
                product: matched.canonical,
                planName: plan,
                channel: channel,
                billingCycle: cycle,
                regularAmountMinor: amountMinor,
                currency: currency,
                renewalAt: renewal,
                status: status
            ))
        }

        return found
    }

    private static func extractFirstPrice(in text: String) -> (currency: String, minorAmount: Int64)? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = priceRegex.firstMatch(in: text, options: [], range: range) else {
            return nil
        }

        let symbolOrCode: String
        let numberText: String
        if let symRange = Range(match.range(at: 1), in: text),
           let numRange = Range(match.range(at: 2), in: text)
        {
            symbolOrCode = String(text[symRange])
            numberText = String(text[numRange])
        } else if let numRange = Range(match.range(at: 3), in: text),
                  let symRange = Range(match.range(at: 4), in: text)
        {
            symbolOrCode = String(text[symRange])
            numberText = String(text[numRange])
        } else {
            return nil
        }

        let currency = normalizeCurrency(symbolOrCode, context: text)
        guard let minor = CurrencyFormatter.parseMinorAmount(majorString: numberText, currency: currency) else {
            return nil
        }
        return (currency, minor)
    }

    private static func normalizeCurrency(_ raw: String, context: String) -> String {
        let u = raw.uppercased()
        switch u {
        case "US$", "$", "USD": return "USD"
        case "HK$", "HKD": return "HKD"
        case "NT$", "TWD": return "TWD"
        case "CN¥", "CNY", "元": return "CNY"
        case "S$", "SGD": return "SGD"
        case "€", "EUR": return "EUR"
        case "£", "GBP": return "GBP"
        case "₺", "TRY": return "TRY"
        case "₩", "KRW": return "KRW"
        case "¥", "￥", "JPY", "円":
            if context.contains("人民币") || context.contains("CNY") || context.contains("RMB") {
                return "CNY"
            }
            return "JPY"
        default:
            return u
        }
    }

    private static func extractBillingCycle(in text: String) -> BillingCycle {
        let lower = text.lowercased()
        if lower.contains("每年") || lower.contains("/年") || lower.contains("/yr")
            || lower.contains("per year") || lower.contains("yearly") || lower.contains("annual")
        {
            return .yearly
        }
        if lower.contains("每月") || lower.contains("/月") || lower.contains("/mo")
            || lower.contains("per month") || lower.contains("monthly")
        {
            return .monthly
        }
        return .other
    }

    private static func extractPlanName(in text: String, product: String) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        if let sizeMatch = sizeRegex.firstMatch(in: text, options: [], range: range),
           let full = Range(sizeMatch.range(at: 0), in: text)
        {
            return String(text[full])
        }
        let lower = text.lowercased()
        if lower.contains("家庭") || lower.contains("family") { return "家庭方案" }
        if lower.contains("学生") || lower.contains("student") { return "学生方案" }
        if lower.contains("个人") || lower.contains("individual") { return "个人方案" }
        return ""
    }

    private static func extractDate(in text: String) -> Date? {
        // 1) YYYY年M月D日 or YYYY-MM-DD or YYYY/MM/DD
        let numericPatterns = [
            #"(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日"#,
            #"(\d{4})[-/](\d{1,2})[-/](\d{1,2})"#,
        ]
        for pat in numericPatterns {
            if let regex = try? NSRegularExpression(pattern: pat),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
               let yR = Range(match.range(at: 1), in: text),
               let mR = Range(match.range(at: 2), in: text),
               let dR = Range(match.range(at: 3), in: text),
               let y = Int(text[yR]), let m = Int(text[mR]), let d = Int(text[dR])
            {
                var comps = DateComponents()
                comps.year = y
                comps.month = m
                comps.day = d
                comps.hour = 12
                return Calendar(identifier: .gregorian).date(from: comps)
            }
        }

        // 2) English month format e.g. "Dec 25, 2026" or "December 25, 2026"
        let engPattern = #"(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\s+(\d{1,2}),?\s+(\d{4})"#
        if let regex = try? NSRegularExpression(pattern: engPattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
           let full = Range(match.range(at: 0), in: text)
        {
            let slice = String(text[full])
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            for fmt in ["MMM d, yyyy", "MMMM d, yyyy", "MMM d yyyy", "MMMM d yyyy"] {
                formatter.dateFormat = fmt
                if let date = formatter.date(from: slice) {
                    return date
                }
            }
        }
        return nil
    }

    private static func firstEmail(in text: String) -> String? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = emailRegex.firstMatch(in: text, options: [], range: range),
              let r = Range(match.range(at: 0), in: text)
        else { return nil }
        return String(text[r]).lowercased()
    }

    private static func allByteSizes(in text: String) -> [Int64] {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return sizeRegex.matches(in: text, options: [], range: range).compactMap { match in
            guard let full = Range(match.range(at: 0), in: text) else { return nil }
            return parseGoogleOneBytes(from: String(text[full]))
        }
    }
}
