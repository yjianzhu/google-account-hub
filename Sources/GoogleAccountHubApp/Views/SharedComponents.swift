import Foundation
import GoogleAccountHubCore
import SwiftUI

struct StatusBadge: View {
    let status: MetricStatus

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
                .font(.caption2)
            Text(status.displayTitle)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tintColor.opacity(0.14), in: Capsule())
        .foregroundStyle(tintColor)
    }

    private var iconName: String {
        switch status {
        case .ok: return "checkmark.circle.fill"
        case .stale: return "clock.badge.exclamationmark"
        case .notConfigured: return "minus.circle"
        case .authRequired: return "key.slash.fill"
        case .permissionDenied: return "lock.slash.fill"
        case .rateLimited: return "tortoise.fill"
        case .unavailable, .parseError: return "exclamationmark.triangle.fill"
        case .unknown: return "questionmark.circle"
        }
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
            Text(severity.displayTitle)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tintColor.opacity(0.15), in: Capsule())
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

struct KPICard<Content: View>: View {
    let title: String
    let systemImage: String
    let accent: Color
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .foregroundStyle(accent)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

struct OAuthInProgressBanner: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if appState.isAuthorizing {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("正在等待浏览器完成 Google OAuth 授权…")
                        .font(.subheadline.weight(.semibold))
                    Text("请在默认浏览器中选择目标 Google 账号并点击允许（支持同浏览器多账号直接选号）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let url = appState.pendingAuthURL {
                    Button("复制授权链接") {
                        appState.copyToClipboard(url.absoluteString, label: "OAuth 授权链接")
                    }
                    .buttonStyle(.bordered)
                }
                Button("取消") {
                    appState.cancelAuthorization()
                }
                .buttonStyle(.bordered)
            }
            .padding(12)
            .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.accentColor.opacity(0.3), lineWidth: 1)
            )
        }
    }
}

struct OfficialPortalMenu: View {
    @Environment(AppState.self) private var appState
    let email: String?

    var body: some View {
        Menu {
            ForEach(GooglePortal.allCases, id: \.self) { portal in
                Button {
                    appState.openOfficialPortal(portal, email: email)
                } label: {
                    Text("打开 \(portal.displayName)")
                }
            }
        } label: {
            Label("官方入口", systemImage: "arrow.up.right.square")
        }
        .help("自动附带 ?authuser=\(email ?? "") 精准跳转到对应账号页面")
    }
}

struct StorageProgressBar: View {
    let quota: DriveStorageQuota

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let limit = Double(quota.limitBytes ?? 0)
                let driveRatio = limit > 0 ? min(1.0, Double(quota.usageInDriveBytes ?? 0) / limit) : 0
                let otherRatio = limit > 0 ? min(1.0 - driveRatio, Double(quota.otherServicesBytes ?? 0) / limit) : 0

                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    if limit > 0 {
                        HStack(spacing: 0) {
                            Rectangle()
                                .fill(Color.blue)
                                .frame(width: max(driveRatio > 0 ? 2 : 0, width * driveRatio))
                            Rectangle()
                                .fill(Color.purple)
                                .frame(width: max(otherRatio > 0 ? 2 : 0, width * otherRatio))
                        }
                        .clipShape(Capsule())
                    }
                }
            }
            .frame(height: 8)

            HStack {
                if let used = quota.usageBytes, let limit = quota.limitBytes {
                    Text("\(ByteFormatter.formatGoogleOne(used)) / \(ByteFormatter.formatGoogleOne(limit))")
                        .font(.caption.monospacedDigit())
                    Spacer()
                    if let pct = quota.usagePercent {
                        Text(String(format: "%.1f%%", pct))
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(pct >= 90 ? .red : (pct >= 80 ? .orange : .secondary))
                    }
                } else if let used = quota.usageBytes {
                    Text("已用 \(ByteFormatter.formatGoogleOne(used)) / 无固定上限")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("暂无容量数据")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

enum DateDisplay {
    static func relative(_ date: Date?) -> String {
        guard let date else { return "从未" }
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
