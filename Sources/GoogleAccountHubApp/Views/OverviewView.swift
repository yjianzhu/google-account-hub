import Foundation
import GoogleAccountHubCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""
    @State private var filterMode: FilterMode = .all

    enum FilterMode: String, CaseIterable, Identifiable {
        case all = "全部"
        case verified = "已连接"
        case attention = "需关注"
        var id: String { rawValue }
    }

    private var filteredRows: [AccountDashboardRow] {
        appState.snapshot.accountRows.filter { row in
            let matchesSearch: Bool
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if q.isEmpty {
                matchesSearch = true
            } else {
                matchesSearch = row.account.displayName.lowercased().contains(q)
                    || row.account.email.lowercased().contains(q)
                    || row.account.paymentsCountry.lowercased().contains(q)
                    || row.account.tags.joined(separator: " ").lowercased().contains(q)
                    || row.primarySubscriptionLabel.lowercased().contains(q)
            }

            let matchesFilter: Bool
            switch filterMode {
            case .all: matchesFilter = true
            case .verified: matchesFilter = row.account.isVerified
            case .attention: matchesFilter = row.overallStatus != .ok
            }
            return matchesSearch && matchesFilter
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if appState.snapshot.accountRows.isEmpty {
                    welcomeHero
                } else {
                    metricsStrip
                    alertCalloutIfNeeded
                    accountsSection
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("总览")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    appState.authorizeAccount()
                } label: {
                    Label("连接 Google 账号并同步", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(appState.isAuthorizing)

                Button {
                    Task { await appState.syncAll() }
                } label: {
                    if appState.isSyncingAll {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(appState.isSyncingAll)
                .keyboardShortcut("r", modifiers: .command)

                Button {
                    appState.isInspectorPresented.toggle()
                } label: {
                    Label("详情面板", systemImage: "sidebar.right")
                }
            }
        }
    }

    // MARK: - Clean Zero-Friction Empty State

    private var welcomeHero: some View {
        VStack(spacing: 22) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.blue.opacity(0.18), Color.indigo.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 84, height: 84)
                Image(systemName: "person.2.badge.key.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
            }

            VStack(spacing: 8) {
                Text("连接你的第一个 Google 账号")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                Text("选择一次账号即可读取 Drive 容量。安装 Chrome 扩展后，会同时检查订阅、家庭组、存储分项和付款地区。")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            VStack(spacing: 12) {
                Button {
                    appState.authorizeAccount()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "globe")
                        Text("连接 Google 账号并同步")
                            .fontWeight(.semibold)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(appState.isAuthorizing)

                HStack(spacing: 16) {
                    Button("手工建立档案") {
                        appState.selectedSection = .accounts
                    }
                    .buttonStyle(.link)

                    Text("·").foregroundStyle(.tertiary)

                    Button("载入示例数据预览") {
                        appState.loadDemoData()
                    }
                    .buttonStyle(.link)
                }
                .font(.callout)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
        .padding(.horizontal, 32)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - 4 Equal-Height Metric Tiles

    private var metricsStrip: some View {
        let s = appState.snapshot.summary
        let subPrimary: String
        let subCaption: String
        if let first = s.currencyMonthlyTotals.first {
            subPrimary = first.formattedMonthly
            if s.currencyMonthlyTotals.count > 1 {
                let others = s.currencyMonthlyTotals.dropFirst().map(\.formattedMonthly).joined(separator: " · ")
                subCaption = "月均 · 另有 \(others)"
            } else {
                subCaption = "\(s.activeSubscriptionCount) 项活跃 · 原币种月均"
            }
        } else {
            subPrimary = "暂无"
            subCaption = "在「订阅」中添加套餐"
        }

        let storageValue = s.deduplicatedCapacityBytes > 0
            ? ByteFormatter.formatGoogleOne(s.deduplicatedUsedBytes)
            : "待同步"
        let storageCaption = s.deduplicatedCapacityBytes > 0
            ? "共 \(ByteFormatter.formatGoogleOne(s.deduplicatedCapacityBytes)) · \(s.distinctStoragePoolCount) 个存储池"
            : "点击右上角刷新获取容量"

        let accountCaption = s.needsReauthAccounts > 0
            ? "已连接 \(s.authorizedAccounts) · \(s.needsReauthAccounts) 个需重授权"
            : "已连接 \(s.authorizedAccounts) · 全部正常"

        let alertCaption = s.unacknowledgedAlertCount > 0
            ? "14 天内续费/到期 \(s.upcomingRenewalCount) 项"
            : "近期无异常告警"

        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 205), spacing: 14)],
            spacing: 14
        ) {
            MetricTile(
                title: "账号",
                value: "\(s.totalAccounts)",
                subtitle: accountCaption,
                icon: "person.2.fill",
                tint: .blue
            )
            MetricTile(
                title: "去重存储",
                value: storageValue,
                subtitle: storageCaption,
                icon: "externaldrive.fill",
                tint: .indigo
            )
            MetricTile(
                title: "月度订阅",
                value: subPrimary,
                subtitle: subCaption,
                icon: "creditcard.fill",
                tint: .teal
            )
            MetricTile(
                title: "提醒待办",
                value: "\(s.unacknowledgedAlertCount)",
                subtitle: alertCaption,
                icon: "bell.badge.fill",
                tint: s.unacknowledgedAlertCount > 0 ? .red : .green
            )
        }
    }

    // MARK: - Compact Alert Callout

    @ViewBuilder
    private var alertCalloutIfNeeded: some View {
        let openAlerts = appState.snapshot.alerts.filter { $0.acknowledgedAt == nil }
        if !openAlerts.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(openAlerts[0].title)
                        .font(.subheadline.weight(.semibold))
                    if openAlerts.count > 1 {
                        Text("另有 \(openAlerts.count - 1) 条未读提醒")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(openAlerts[0].body)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Button("查看提醒") {
                    appState.selectedSection = .alerts
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.24), lineWidth: 1)
            )
        }
    }

    // MARK: - Polished Account Cards List

    private var accountsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("账号列表")
                    .font(.headline)
                Text("\(filteredRows.count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                    .foregroundStyle(.secondary)

                Spacer()

                Picker("", selection: $filterMode) {
                    ForEach(FilterMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("搜索账号、邮箱或地区", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(width: 220)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
            }

            HubCard(padding: 6, cornerRadius: 14) {
                VStack(spacing: 2) {
                    if filteredRows.isEmpty {
                        Text("没有匹配的账号")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(28)
                    } else {
                        ForEach(Array(filteredRows.enumerated()), id: \.element.id) { idx, row in
                            OverviewAccountRow(
                                row: row,
                                isSelected: appState.selectedAccountID == row.id && appState.isInspectorPresented,
                                onSelect: {
                                    appState.selectedAccountID = row.id
                                    appState.loadStorageHistoryForSelected()
                                    appState.isInspectorPresented = true
                                }
                            )
                            if idx < filteredRows.count - 1 {
                                Divider().padding(.leading, 62)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct OverviewAccountRow: View {
    @Environment(AppState.self) private var appState
    let row: AccountDashboardRow
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 14) {
            AccountAvatar(
                name: row.account.displayName,
                seed: row.account.email.isEmpty ? row.id : row.account.email,
                verified: row.account.isVerified,
                size: 38
            )

            // Account identity & badges
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(row.account.displayName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if !row.account.paymentsCountry.isEmpty {
                        CountryPill(country: row.account.paymentsCountry)
                    }
                    if row.account.isDemo {
                        Text("示例")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 6) {
                    Text(row.account.email.isEmpty ? "未绑定邮箱" : row.account.email)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let sub = row.activeSubscriptions.first {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Text(sub.product)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.indigo)
                            .lineLimit(1)
                    } else if let pool = row.storagePoolLabel {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Text(pool)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(minWidth: 230, maxWidth: .infinity, alignment: .leading)

            // Compact storage progress
            Group {
                if let quota = row.driveQuota {
                    CompactStorageBar(quota: quota)
                } else {
                    Text("未同步存储")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(width: 195)

            // Status + freshness
            VStack(alignment: .trailing, spacing: 3) {
                StatusBadge(status: row.overallStatus)
                Text(DateDisplay.relative(row.driveLastOkAt))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(width: 94, alignment: .trailing)

            // Clean compact actions
            HStack(spacing: 8) {
                Button {
                    Task { await appState.syncAccount(row.id) }
                } label: {
                    if appState.syncingAccountIDs.contains(row.id) {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                .buttonStyle(.borderless)
                .disabled(row.account.isDemo || !row.account.isVerified)
                .help("刷新 Drive 容量")

                OfficialPortalMenu(email: row.account.email.isEmpty ? nil : row.account.email)
            }
            .frame(width: 58, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.11) : (isHovered ? Color.primary.opacity(0.04) : .clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.32) : .clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .onTapGesture {
            onSelect()
        }
    }
}

// MARK: - Native Right Slide-Over Inspector

struct AccountInspectorView: View {
    @Environment(AppState.self) private var appState
    let row: AccountDashboardRow

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Header
                HStack(spacing: 12) {
                    AccountAvatar(
                        name: row.account.displayName,
                        seed: row.account.email.isEmpty ? row.id : row.account.email,
                        verified: row.account.isVerified,
                        size: 46
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.account.displayName)
                            .font(.headline)
                        Text(row.account.email.isEmpty ? "未绑定邮箱" : row.account.email)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        StatusBadge(status: row.overallStatus)
                    }
                    Spacer()
                }

                // Quick action row
                HStack(spacing: 8) {
                    Button {
                        Task { await appState.syncAccount(row.id) }
                    } label: {
                        Label("同步容量", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(row.account.isDemo || !row.account.isVerified || appState.syncingAccountIDs.contains(row.id))

                    Button {
                        appState.startOneClickBrowserSync(for: row.id)
                    } label: {
                        Label("同步订阅/家庭", systemImage: "arrow.triangle.2.circlepath")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(row.account.isDemo)
                    .help("一键在浏览器打开订阅、家庭组与存储页，扩展自动回传并关闭临时标签")

                    Button {
                        appState.selectedAccountID = row.id
                        appState.selectedSection = .accounts
                    } label: {
                        Label("编辑", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Divider()

                // Storage donut breakdown
                if let quota = row.driveQuota {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("存储构成")
                            .font(.subheadline.weight(.semibold))
                        HStack(spacing: 16) {
                            StorageDonutView(quota: quota, breakdown: row.googleOneBreakdown, diameter: 112)
                            VStack(alignment: .leading, spacing: 7) {
                                legendItem(color: .blue, label: "Drive", value: (row.googleOneBreakdown?.driveBytes ?? quota.usageInDriveBytes).map(ByteFormatter.formatGoogleOne) ?? "—")
                                if let bd = row.googleOneBreakdown, (bd.gmailBytes != nil || bd.photosBytes != nil) {
                                    legendItem(color: .red, label: "Gmail", value: bd.gmailBytes.map(ByteFormatter.formatGoogleOne) ?? "—")
                                    legendItem(color: .green, label: "Google 相册", value: bd.photosBytes.map(ByteFormatter.formatGoogleOne) ?? "—")
                                } else {
                                    legendItem(color: .indigo, label: "Gmail / 相册", value: quota.otherServicesBytes.map(ByteFormatter.formatGoogleOne) ?? "—")
                                }
                                legendItem(color: .orange, label: "回收站", value: quota.usageInDriveTrashBytes.map(ByteFormatter.formatGoogleOne) ?? "—")
                            }
                        }
                    }
                    Divider()
                }

                // Official 1-click portals (?authuser=)
                VStack(alignment: .leading, spacing: 8) {
                    Text("官方页面直达")
                        .font(.subheadline.weight(.semibold))
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(GooglePortal.allCases, id: \.self) { portal in
                            Button {
                                appState.openOfficialPortal(portal, email: row.account.email.isEmpty ? nil : row.account.email)
                            } label: {
                                HStack(spacing: 6) {
                                    Text(portal.displayName.replacingOccurrences(of: "Google ", with: ""))
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }

                Divider()

                // Metadata summary
                VStack(alignment: .leading, spacing: 8) {
                    Text("基础信息")
                        .font(.subheadline.weight(.semibold))
                    infoRow("付款地区", value: row.account.paymentsCountry.isEmpty ? "—" : row.account.paymentsCountry)
                    infoRow("Play 地区", value: row.account.playCountry.isEmpty ? "—" : row.account.playCountry)
                    infoRow("家庭组", value: row.familyLabel ?? "未加入")
                    infoRow("AI 额度", value: "待配置方案")
                    if let sub = row.account.googleSub {
                        infoRow("身份指纹", value: Redaction.subFingerprint(sub))
                    }
                    infoRow("上次更新", value: DateDisplay.relative(row.driveLastOkAt))
                }
            }
            .padding(16)
        }
    }

    private func legendItem(color: Color, label: String, value: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.caption.weight(.semibold).monospacedDigit())
        }
    }

    private func infoRow(_ key: String, value: String) -> some View {
        HStack {
            Text(key)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
        }
    }
}
