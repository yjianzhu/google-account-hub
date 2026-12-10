import Charts
import Foundation
import GoogleAccountHubCore
import SwiftUI

// MARK: - Surface & Card Primitives

struct HubCard<Content: View>: View {
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = 14
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.035), radius: 8, x: 0, y: 2)
    }
}

struct MetricTile: View {
    let title: String
    let value: String
    let subtitle: String
    let icon: String
    let tint: Color

    var body: some View {
        HubCard(padding: 15, cornerRadius: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(tint.opacity(0.14))
                            .frame(width: 28, height: 28)
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(tint)
                    }
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }

                Text(value)
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
        }
    }
}

// MARK: - Deterministic Account Avatar & Region Flag

struct AccountAvatar: View {
    let name: String
    let seed: String
    let verified: Bool
    var size: CGFloat = 36

    private static let palettes: [(Color, Color)] = [
        (Color(red: 0.23, green: 0.51, blue: 0.96), Color(red: 0.15, green: 0.36, blue: 0.85)),
        (Color(red: 0.48, green: 0.36, blue: 0.95), Color(red: 0.34, green: 0.22, blue: 0.80)),
        (Color(red: 0.08, green: 0.68, blue: 0.58), Color(red: 0.04, green: 0.50, blue: 0.46)),
        (Color(red: 0.94, green: 0.49, blue: 0.18), Color(red: 0.82, green: 0.32, blue: 0.14)),
        (Color(red: 0.88, green: 0.28, blue: 0.50), Color(red: 0.70, green: 0.18, blue: 0.42)),
        (Color(red: 0.16, green: 0.62, blue: 0.85), Color(red: 0.10, green: 0.45, blue: 0.72)),
    ]

    private var colors: (Color, Color) {
        let hash = seed.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        return Self.palettes[abs(hash) % Self.palettes.count]
    }

    private var initials: String {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "G" }
        let words = cleaned.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" })
        if words.count >= 2, let a = words[0].first, let b = words[1].first {
            return "\(a)\(b)".uppercased()
        }
        return String(cleaned.prefix(2)).uppercased()
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(LinearGradient(colors: [colors.0, colors.1], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)
                .overlay(
                    Text(initials)
                        .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                )

            if verified {
                Circle()
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .frame(width: size * 0.38, height: size * 0.38)
                    .overlay(
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: size * 0.32))
                            .foregroundStyle(.blue)
                    )
                    .offset(x: 2, y: 2)
            }
        }
    }
}

struct CountryPill: View {
    let country: String

    private var formatted: String {
        let trimmed = country.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        let flag: String
        if lower.contains("美") || lower == "us" || lower == "usa" {
            flag = "🇺🇸"
        } else if lower.contains("日") || lower == "jp" {
            flag = "🇯🇵"
        } else if lower.contains("港") || lower == "hk" {
            flag = "🇭🇰"
        } else if lower.contains("台") || lower == "tw" {
            flag = "🇹🇼"
        } else if lower.contains("新") || lower == "sg" {
            flag = "🇸🇬"
        } else if lower.contains("英") || lower == "uk" || lower == "gb" {
            flag = "🇬🇧"
        } else if lower.contains("土") || lower == "tr" {
            flag = "🇹🇷"
        } else if lower.contains("中") || lower == "cn" {
            flag = "🇨🇳"
        } else if lower.contains("印") || lower == "in" {
            flag = "🇮🇳"
        } else {
            flag = "🌐"
        }
        return "\(flag) \(trimmed)"
    }

    var body: some View {
        if !formatted.isEmpty {
            Text(formatted)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Color.primary.opacity(0.06), in: Capsule())
        }
    }
}

// MARK: - Status & Severity Pills

struct StatusBadge: View {
    let status: MetricStatus

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(tintColor)
                .frame(width: 6, height: 6)
            Text(status.displayTitle)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tintColor.opacity(0.12), in: Capsule())
        .foregroundStyle(tintColor)
    }

    private var tintColor: Color {
        switch status {
        case .ok: return .green
        case .stale, .rateLimited: return .orange
        case .authRequired, .permissionDenied, .unavailable, .parseError: return .red
        case .notConfigured, .unknown: return .secondary
        }
    }
}

struct SeverityBadge: View {
    let severity: AlertSeverity

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
                .font(.caption2)
            Text(severity.displayTitle)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tintColor.opacity(0.14), in: Capsule())
        .foregroundStyle(tintColor)
    }

    private var iconName: String {
        switch severity {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        }
    }

    private var tintColor: Color {
        switch severity {
        case .info: return .blue
        case .warning: return .orange
        case .critical: return .red
        }
    }
}

// MARK: - Storage Visualizations

struct CompactStorageBar: View {
    let quota: DriveStorageQuota

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let limit = Double(quota.limitBytes ?? 0)
                let driveRatio = limit > 0 ? min(1.0, Double(quota.usageInDriveBytes ?? 0) / limit) : 0
                let otherRatio = limit > 0 ? min(1.0 - driveRatio, Double(quota.otherServicesBytes ?? 0) / limit) : 0

                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    if limit > 0 {
                        HStack(spacing: 1) {
                            if driveRatio > 0 {
                                Rectangle()
                                    .fill(Color.blue)
                                    .frame(width: max(3, width * driveRatio))
                            }
                            if otherRatio > 0 {
                                Rectangle()
                                    .fill(Color.indigo)
                                    .frame(width: max(3, width * otherRatio))
                            }
                        }
                        .clipShape(Capsule())
                    }
                }
            }
            .frame(height: 6)

            HStack(spacing: 6) {
                if let used = quota.usageBytes, let limit = quota.limitBytes {
                    Text("\(ByteFormatter.formatGoogleOne(used))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                    Text("/ \(ByteFormatter.formatGoogleOne(limit))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if let pct = quota.usagePercent {
                        Text(String(format: "%.2f%%", pct))
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(pct >= 90 ? .red : (pct >= 80 ? .orange : .secondary))
                    }
                } else if let used = quota.usageBytes {
                    Text("已用 \(ByteFormatter.formatGoogleOne(used))")
                        .font(.caption.weight(.medium).monospacedDigit())
                    Spacer()
                    Text("无固定上限")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct StorageDonutView: View {
    let quota: DriveStorageQuota
    var breakdown: GoogleOneStorageBreakdown? = nil
    var diameter: CGFloat = 148

    private struct Slice: Identifiable {
        let id: String
        let label: String
        let bytes: Int64
        let color: Color
    }

    private var slices: [Slice] {
        var list: [Slice] = []
        let used: Int64
        if let bd = breakdown, (bd.gmailBytes != nil || bd.photosBytes != nil) {
            let d = max(0, bd.driveBytes ?? quota.usageInDriveBytes ?? 0)
            let g = max(0, bd.gmailBytes ?? 0)
            let p = max(0, bd.photosBytes ?? 0)
            if d > 0 { list.append(Slice(id: "drive", label: "Drive", bytes: d, color: .blue)) }
            if g > 0 { list.append(Slice(id: "gmail", label: "Gmail", bytes: g, color: .red)) }
            if p > 0 { list.append(Slice(id: "photos", label: "Google 相册", bytes: p, color: .green)) }
            used = max(quota.usageBytes ?? 0, d + g + p)
        } else {
            let drive = max(0, quota.usageInDriveBytes ?? 0)
            let other = max(0, quota.otherServicesBytes ?? 0)
            if drive > 0 { list.append(Slice(id: "drive", label: "Drive", bytes: drive, color: .blue)) }
            if other > 0 { list.append(Slice(id: "other", label: "Gmail/相册", bytes: other, color: .indigo)) }
            used = max(0, quota.usageBytes ?? (drive + other))
        }
        let free = max(0, (quota.limitBytes ?? used) - used)
        if free > 0 { list.append(Slice(id: "free", label: "剩余可用", bytes: free, color: Color.primary.opacity(0.08))) }
        if list.isEmpty {
            list.append(Slice(id: "empty", label: "空闲", bytes: 1, color: Color.primary.opacity(0.08)))
        }
        return list
    }

    var body: some View {
        ZStack {
            Chart(slices) { slice in
                SectorMark(
                    angle: .value("容量", Double(slice.bytes)),
                    innerRadius: .ratio(0.68),
                    angularInset: 1.5
                )
                .foregroundStyle(slice.color)
                .cornerRadius(4)
            }
            .chartLegend(.hidden)
            .frame(width: diameter, height: diameter)

            VStack(spacing: 2) {
                Text(quota.usageBytes.map(ByteFormatter.formatGoogleOne) ?? "—")
                    .font(.system(.callout, design: .rounded, weight: .bold))
                    .monospacedDigit()
                if let limit = quota.limitBytes {
                    Text("共 \(ByteFormatter.formatGoogleOne(limit))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Portal Buttons & Floating OAuth Pill

struct OfficialPortalMenu: View {
    @Environment(AppState.self) private var appState
    let email: String?

    var body: some View {
        Menu {
            ForEach(GooglePortal.allCases, id: \.self) { portal in
                Button {
                    appState.openOfficialPortal(portal, email: email)
                } label: {
                    Label(portal.displayName, systemImage: icon(for: portal))
                }
            }
        } label: {
            Image(systemName: "arrow.up.right.square")
                .font(.system(size: 13))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("一键以该账号打开 Google 官方页面")
    }

    private func icon(for portal: GooglePortal) -> String {
        switch portal {
        case .account: return "person.crop.circle"
        case .googleOne: return "1.circle"
        case .googleOneStorage: return "externaldrive.badge.checkmark"
        case .drive: return "externaldrive"
        case .payments, .paymentSettings: return "creditcard"
        case .playSubscriptions: return "bag"
        case .families: return "person.3"
        case .gcpConsole: return "cloud"
        }
    }
}

struct OAuthFloatingPill: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if appState.isAuthorizing {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                Text("正在浏览器等待选择 Google 账号完成授权…")
                    .font(.callout.weight(.medium))
                if let url = appState.pendingAuthURL {
                    Button("复制链接") {
                        appState.copyToClipboard(url.absoluteString, label: "授权链接")
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }
                Button("取消") {
                    appState.cancelAuthorization()
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.14), radius: 14, x: 0, y: 6)
        }
    }
}

struct BrowserSyncFloatingPill: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let id = appState.visibleReportAccountID, let report = appState.syncReports[id] {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(appState.snapshot.accountRows.first { $0.id == id }?.account.email ?? "账号同步")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    if report.pending { ProgressView().controlSize(.small) }
                    Button { appState.visibleReportAccountID = nil } label: {
                        Image(systemName: "xmark")
                    }.buttonStyle(.plain).accessibilityLabel("收起同步结果")
                }
                if let drive = report.drive { statusRow("Drive 容量", drive) }
                ForEach(BrowserSyncSource.allCases, id: \.self) { source in
                    if let status = report.pages[source] { statusRow(source.title, status) }
                }
                if !report.pending && report.needsRetry {
                    HStack {
                        Button("重试未完成项") { appState.startOneClickBrowserSync(for: id) }
                        if report.pages.values.contains(.extensionRequired) {
                            Button("查看扩展设置") { appState.showingSettingsSheet = true }
                        }
                    }.controlSize(.small)
                }
            }
            .padding(14)
            .frame(maxWidth: 370)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .shadow(radius: 5)
        }
    }

    private func statusRow(_ title: String, _ status: BrowserSyncStatus) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(status == .empty ? (title == "家庭组" ? "未加入家庭组" : "无订阅") : status.label)
                .foregroundStyle(status.successful ? Color.green : Color.secondary)
        }.font(.caption)
    }
}

// MARK: - Date Formatters

enum DateDisplay {
    static func relative(_ date: Date?) -> String {
        guard let date else { return "从未同步" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    static func shortDate(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func daysUntil(_ date: Date?) -> String? {
        guard let date else { return nil }
        let days = Int(ceil(date.timeIntervalSinceNow / 86_400))
        if days < 0 { return "已过期 \(abs(days)) 天" }
        if days == 0 { return "今天到期" }
        return "\(days) 天后"
    }
}
