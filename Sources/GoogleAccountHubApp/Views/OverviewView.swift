import Foundation
import GoogleAccountHubCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""
    @State private var statusFilter: String = "all"

    private var filteredRows: [AccountDashboardRow] {
        appState.snapshot.accountRows.filter { row in
            let matchesSearch: Bool
            if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                matchesSearch = true
            } else {
                let q = searchText.lowercased()
                matchesSearch = row.account.displayName.lowercased().contains(q)
                    || row.account.email.lowercased().contains(q)
                    || row.account.paymentsCountry.lowercased().contains(q)
                    || row.account.tags.joined(separator: " ").lowercased().contains(q)
                    || row.primarySubscriptionLabel.lowercased().contains(q)
            }

            let matchesStatus: Bool
            switch statusFilter {
            case "attention":
                matchesStatus = row.overallStatus != .ok
            case "verified":
                matchesStatus = row.account.isVerified
            default:
                matchesStatus = true
            }
            return matchesSearch && matchesStatus
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                OAuthInProgressBanner()

                if appState.snapshot.accountRows.isEmpty {
                    emptyWelcomeView
                } else {
                    kpiGrid
                    alertStripIfNeeded
                    accountTableSection
                }
            }
            .padding(20)
        }
        .navigationTitle("总览仪表盘")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    appState.authorizeAccount()
                } label: {
                    Label("OAuth 添加账号", systemImage: "person.badge.plus")
                }
                .disabled(!appState.oauthClientConfigured || appState.isAuthorizing)
                .help(appState.oauthClientConfigured ? "在默认浏览器中选择 Google 账号授权" : "请先在「设置」中导入 Desktop OAuth JSON")

                Button {
                    Task { await appState.syncAll() }
                } label: {
                    if appState.isSyncingAll {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("刷新全部", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(appState.isSyncingAll)
                .keyboardShortcut("r", modifiers: .command)
            }
        }
    }

    private var emptyWelcomeView: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.2.badge.key.fill")
                .font(.system(size: 46))
                .foregroundStyle(Color.accentColor)
            Text("欢迎使用 Google Account Hub")
                .font(.title2.weight(.semibold))
            Text("本地优先、只读监控的原生 macOS Google 多账号资源工作台。所有 OAuth 凭证均通过 Keychain 主密钥 + AES-GCM 加密保存在本机。")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)

            HStack(spacing: 12) {
                if !appState.oauthClientConfigured {
                    Button {
                        appState.importOAuthCredentialsJSON()
                    } label: {
                        Label("1. 导入 OAuth JSON", systemImage: "doc.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button {
                        appState.authorizeAccount()
                    } label: {
                        Label("OAuth 授权首个账号", systemImage: "person.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button {
                    appState.selectedSection = .accounts
                } label: {
                    Label("手工建立账号档案", systemImage: "square.and.pencil")
                }
                .buttonStyle(.bordered)

                Button {
                    appState.loadDemoData()
                } label: {
                    Label("载入演示数据预览", systemImage: "wand.and.stars")
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(40)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
    }

    private var kpiGrid: some View {
        let s = appState.snapshot.summary
        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 220), spacing: 14)],
            spacing: 14
        ) {
            KPICard(title: "Google 账号", systemImage: "person.2.fill", accent: .blue) {
                Text("\(s.totalAccounts)")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                HStack(spacing: 10) {
                    Text("已授权 \(s.authorizedAccounts)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if s.needsReauthAccounts > 0 {
                        Text("需重授权 \(s.needsReauthAccounts)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                }
            }

            KPICard(title: "固定月度订阅（原币种）", systemImage: "creditcard.fill", accent: .indigo) {
                if s.currencyMonthlyTotals.isEmpty {
                    Text("暂无活跃订阅")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(s.currencyMonthlyTotals) { item in
                            Text("\(item.formattedMonthly) / 月")
                                .font(.headline.monospacedDigit())
                        }
                    }
                }
                Text("共 \(s.activeSubscriptionCount) 项活跃订阅 · 暂不做跨币种换算")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            KPICard(title: "去重存储池", systemImage: "externaldrive.fill", accent: .purple) {
                if s.deduplicatedCapacityBytes > 0 {
                    Text("\(ByteFormatter.formatGoogleOne(s.deduplicatedUsedBytes)) / \(ByteFormatter.formatGoogleOne(s.deduplicatedCapacityBytes))")
                        .font(.title3.weight(.bold).monospacedDigit())
                } else {
                    Text("待同步")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                Text("\(s.distinctStoragePoolCount) 个独立存储池" + (s.accountsWithoutFixedLimitCount > 0 ? " · \(s.accountsWithoutFixedLimitCount) 账号无固定上限" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            KPICard(title: "提醒与待办", systemImage: "bell.badge.fill", accent: s.unacknowledgedAlertCount > 0 ? .red : .green) {
                Text("\(s.unacknowledgedAlertCount)")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(s.unacknowledgedAlertCount > 0 ? .red : .primary)
                Text("14 天内续费/优惠到期：\(s.upcomingRenewalCount) 项 · 家庭组 \(s.familyGroupCount)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var alertStripIfNeeded: some View {
        let openAlerts = appState.snapshot.alerts.filter { $0.acknowledgedAt == nil }
        if !openAlerts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("待处理提醒（\(openAlerts.count)）", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("查看全部") {
                        appState.selectedSection = .alerts
                    }
                    .buttonStyle(.link)
                }
                ForEach(openAlerts.prefix(3)) { alert in
                    HStack(spacing: 10) {
                        SeverityBadge(severity: alert.severity)
                        Text(alert.title)
                            .font(.subheadline.weight(.medium))
                        Text(alert.body)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button("已读") {
                            appState.acknowledgeAlert(alert.id)
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(14)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.orange.opacity(0.25), lineWidth: 1)
            )
        }
    }

    private var accountTableSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("多账号资源总览")
                    .font(.headline)
                Spacer()
                Picker("筛选", selection: $statusFilter) {
                    Text("全部").tag("all")
                    Text("已授权").tag("verified")
                    Text("需关注").tag("attention")
                }
                .pickerStyle(.segmented)
                .frame(width: 210)

                TextField("搜索别名 / 邮箱 / 地区 / 标签", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
            }

            VStack(spacing: 0) {
                // Header row
                HStack(spacing: 12) {
                    Text("账号").frame(minWidth: 180, alignment: .leading)
                    Text("付款地区").frame(width: 72, alignment: .leading)
                    Text("订阅 / 权益").frame(minWidth: 130, alignment: .leading)
                    Text("Drive / Google One 容量").frame(minWidth: 180, alignment: .leading)
                    Text("家庭组").frame(width: 96, alignment: .leading)
                    Text("AGY").frame(width: 64, alignment: .leading)
                    Text("状态").frame(width: 86, alignment: .leading)
                    Text("快捷操作").frame(width: 136, alignment: .trailing)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(0.04))

                Divider()

                ForEach(filteredRows) { row in
                    accountRowView(row)
                    Divider()
                }
            }
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private func accountRowView(_ row: AccountDashboardRow) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.account.displayName)
                        .font(.subheadline.weight(.semibold))
                    if row.account.isDemo {
                        Text("演示")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.18), in: Capsule())
                    }
                }
                Text(row.account.email.isEmpty ? "未填写邮箱" : row.account.email)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 180, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                appState.selectedAccountID = row.id
                appState.loadStorageHistoryForSelected()
                appState.selectedSection = .accounts
            }

            Text(row.account.paymentsCountry.isEmpty ? "—" : row.account.paymentsCountry)
                .font(.subheadline)
                .frame(width: 72, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.primarySubscriptionLabel)
                    .font(.subheadline)
                    .lineLimit(1)
                if let sub = row.activeSubscriptions.first {
                    Text(CurrencyFormatter.format(minorAmount: sub.effectiveAmountMinor(), currency: sub.currency) + " / " + sub.billingCycle.displayTitle)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 130, alignment: .leading)

            Group {
                if let quota = row.driveQuota {
                    StorageProgressBar(quota: quota)
                } else {
                    Text("未同步")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 180, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.familyLabel ?? "无")
                    .font(.caption)
                    .lineLimit(1)
                if let role = row.familyRole {
                    Text(role == "manager" ? "管理员" : "成员")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 96, alignment: .leading)

            Text("待配置")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                StatusBadge(status: row.overallStatus)
                if let okAt = row.driveLastOkAt {
                    Text(DateDisplay.relative(okAt))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 86, alignment: .leading)

            HStack(spacing: 6) {
                Button {
                    Task { await appState.syncAccount(row.id) }
                } label: {
                    if appState.syncingAccountIDs.contains(row.id) {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(row.account.isDemo || !row.account.isVerified)
                .help("立即刷新该账号 Drive 容量")

                OfficialPortalMenu(email: row.account.email.isEmpty ? nil : row.account.email)
                    .menuStyle(.borderlessButton)
                    .fixedSize()
            }
            .frame(width: 136, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
