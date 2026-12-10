import Foundation
import GoogleAccountHubCore
import SwiftUI

struct AccountsView: View {
    @Environment(AppState.self) private var appState
    @State private var showingNewManualSheet = false
    @State private var showingManualStorageSheet = false

    private var selectedRow: AccountDashboardRow? {
        appState.snapshot.accountRows.first(where: { $0.id == appState.selectedAccountID })
    }

    var body: some View {
        HSplitView {
            accountSidebarList
                .frame(minWidth: 250, idealWidth: 280, maxWidth: 330)

            Group {
                if let row = selectedRow {
                    AccountDetailWorkspace(
                        row: row,
                        onOpenManualStorage: { showingManualStorageSheet = true }
                    )
                } else {
                    ContentUnavailableView {
                        Label("暂无选中账号", systemImage: "person.crop.circle")
                    } description: {
                        Text("点击右上角连接 Google 账号并同步。")
                    } actions: {
                        Button("连接 Google 账号并同步") {
                            appState.authorizeAccount()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .navigationTitle("账号")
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
                    showingNewManualSheet = true
                } label: {
                    Label("手工建档", systemImage: "square.and.pencil")
                }
                .keyboardShortcut("n", modifiers: .command)
            }
        }
        .sheet(isPresented: $showingNewManualSheet) {
            ManualAccountSheet()
        }
        .sheet(isPresented: $showingManualStorageSheet) {
            if let row = selectedRow {
                ManualStorageSheet(account: row.account, currentQuota: row.driveQuota)
            }
        }
    }

    private var accountSidebarList: some View {
        @Bindable var state = appState
        return List(selection: $state.selectedAccountID) {
            ForEach(appState.snapshot.accountRows) { row in
                HStack(spacing: 10) {
                    AccountAvatar(
                        name: row.account.displayName,
                        seed: row.account.email.isEmpty ? row.id : row.account.email,
                        verified: row.account.isVerified,
                        size: 30
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.account.displayName)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text(row.account.email.isEmpty ? "未绑定邮箱" : row.account.email)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Circle()
                        .fill(row.overallStatus == .ok ? Color.green : (row.overallStatus == .authRequired ? Color.red : Color.orange))
                        .frame(width: 7, height: 7)
                }
                .padding(.vertical, 4)
                .tag(row.id)
            }
        }
        .onChange(of: appState.selectedAccountID) { _, _ in
            appState.loadStorageHistoryForSelected()
        }
    }
}

private struct AccountDetailWorkspace: View {
    @Environment(AppState.self) private var appState
    let row: AccountDashboardRow
    let onOpenManualStorage: () -> Void

    enum DetailTab: String, CaseIterable, Identifiable {
        case overview = "概览与快捷入口"
        case profile = "档案编辑"
        var id: String { rawValue }
    }

    @State private var activeTab: DetailTab = .overview
    @State private var alias: String = ""
    @State private var email: String = ""
    @State private var paymentsCountry: String = ""
    @State private var playCountry: String = ""
    @State private var tagsText: String = ""
    @State private var notes: String = ""
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerBanner

                Picker("", selection: $activeTab) {
                    ForEach(DetailTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)

                switch activeTab {
                case .overview:
                    overviewTabContent
                case .profile:
                    profileTabContent
                }
            }
            .padding(24)
        }
        .onAppear { syncFields() }
        .onChange(of: row.id) { _, _ in syncFields() }
        .confirmationDialog("删除账号「\(row.account.displayName)」？", isPresented: $confirmDelete) {
            Button("删除本地档案与凭证", role: .destructive) {
                appState.deleteAccount(row.id)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅删除本机档案与加密 Token，不改动任何 Google 账号远端数据。")
        }
    }

    private func syncFields() {
        alias = row.account.alias
        email = row.account.email
        paymentsCountry = row.account.paymentsCountry
        playCountry = row.account.playCountry
        tagsText = row.account.tags.joined(separator: ", ")
        notes = row.account.notes
    }

    private var headerBanner: some View {
        HubCard(padding: 18) {
            HStack(spacing: 16) {
                AccountAvatar(
                    name: row.account.displayName,
                    seed: row.account.email.isEmpty ? row.id : row.account.email,
                    verified: row.account.isVerified,
                    size: 54
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(row.account.displayName)
                            .font(.title2.weight(.bold))
                        StatusBadge(status: row.overallStatus)
                        if !row.account.paymentsCountry.isEmpty {
                            CountryPill(country: row.account.paymentsCountry)
                        }
                    }
                    Text(row.account.email.isEmpty ? "尚未关联邮箱" : row.account.email)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    if let sub = row.account.googleSub {
                        Text("身份指纹 \(Redaction.maskSub(sub)) · 更新于 \(DateDisplay.relative(row.driveLastOkAt))")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        appState.startOneClickBrowserSync(for: row.id)
                    } label: {
                        Label("同步", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(row.account.isDemo || !row.account.isVerified || appState.syncingAccountIDs.contains(row.id))

                    Button {
                        appState.authorizeAccount(targetAccountID: row.id)
                    } label: {
                        Label(row.account.isVerified ? "重授权" : "浏览器登录绑定", systemImage: "key")
                    }
                    .buttonStyle(.bordered)
                    .disabled(row.account.isDemo || appState.isAuthorizing)

                    Menu {
                        if row.baseConnection != nil && !row.account.isDemo {
                            Button("仅断开本地连接") {
                                appState.disconnectAccount(row.id, revokeRemote: false)
                            }
                            Button("断开并撤销 Google 授权", role: .destructive) {
                                appState.disconnectAccount(row.id, revokeRemote: true)
                            }
                            Divider()
                        }
                        Button("手工录入存储容量") {
                            onOpenManualStorage()
                        }
                        Divider()
                        Button("删除此账号档案", role: .destructive) {
                            confirmDelete = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
        }
    }

    private var overviewTabContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Storage + Portals side-by-side
            HStack(alignment: .top, spacing: 16) {
                HubCard {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Google One / Drive 存储")
                                .font(.headline)
                            Spacer()
                            if let src = row.driveSource {
                                Text(src == "drive_api" ? "官方 API" : "手工")
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.blue.opacity(0.12), in: Capsule())
                                    .foregroundStyle(.blue)
                            }
                        }

                        if let quota = row.driveQuota {
                            HStack(spacing: 20) {
                                StorageDonutView(quota: quota, diameter: 126)
                                VStack(alignment: .leading, spacing: 10) {
                                    storageMetricRow(dot: .blue, title: "Google Drive", value: quota.usageInDriveBytes.map(ByteFormatter.formatGoogleOne) ?? "—")
                                    storageMetricRow(dot: .indigo, title: "Gmail / 相册等", value: quota.otherServicesBytes.map(ByteFormatter.formatGoogleOne) ?? "—")
                                    storageMetricRow(dot: .orange, title: "回收站", value: quota.usageInDriveTrashBytes.map(ByteFormatter.formatGoogleOne) ?? "—")
                                }
                                .frame(maxWidth: .infinity)
                            }
                        } else {
                            Text("尚未获取容量，点击右上角「同步」立即拉取。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 24)
                        }
                    }
                }
                .frame(maxWidth: .infinity)

                HubCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("官方页面直达")
                            .font(.headline)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(GooglePortal.allCases, id: \.self) { portal in
                                Button {
                                    appState.openOfficialPortal(portal, email: row.account.email.isEmpty ? nil : row.account.email)
                                } label: {
                                    HStack {
                                        Text(portal.displayName.replacingOccurrences(of: "Google ", with: ""))
                                            .font(.subheadline)
                                            .lineLimit(1)
                                        Spacer()
                                        Image(systemName: "arrow.up.right")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }
                .frame(width: 310)
            }

            // OAuth status compact footer card
            if let conn = row.baseConnection {
                HubCard(padding: 14) {
                    HStack {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(conn.status == .ok ? .green : .orange)
                        Text("已授权限：\(conn.grantedScopes.map { $0.components(separatedBy: "/").last ?? $0 }.joined(separator: ", "))")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let err = conn.lastErrorCode {
                            Text(err)
                                .font(.caption.monospaced())
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
        }
    }

    private func storageMetricRow(dot: Color, title: String, value: String) -> some View {
        HStack {
            Circle().fill(dot).frame(width: 8, height: 8)
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit())
        }
    }

    private var profileTabContent: some View {
        HubCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                Form {
                    TextField("显示别名", text: $alias)
                    TextField("邮箱", text: $email)
                        .disabled(row.account.isVerified)
                    TextField("付款资料地区（如 美国 / 日本）", text: $paymentsCountry)
                    TextField("Google Play 地区", text: $playCountry)
                    TextField("标签（逗号分隔）", text: $tagsText)
                    TextField("备注", text: $notes)
                }
                .formStyle(.grouped)

                HStack {
                    Spacer()
                    Button("保存更改") {
                        var updated = row.account
                        updated.alias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !updated.isVerified {
                            updated.email = email.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                        updated.paymentsCountry = paymentsCountry.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.playCountry = playCountry.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.tags = tagsText
                            .split(whereSeparator: { $0 == "," || $0 == "，" })
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        updated.notes = notes
                        appState.saveAccount(updated)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

private struct ManualAccountSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var alias = ""
    @State private var email = ""
    @State private var paymentsCountry = ""
    @State private var playCountry = ""
    @State private var tagsText = ""
    @State private var notes = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("手工建立账号档案")
                .font(.title3.weight(.semibold))
            Form {
                TextField("别名", text: $alias)
                TextField("邮箱", text: $email)
                TextField("付款资料地区", text: $paymentsCountry)
                TextField("Play 商店地区", text: $playCountry)
                TextField("标签（逗号分隔）", text: $tagsText)
                TextField("备注", text: $notes)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("创建") {
                    appState.createManualAccount(
                        alias: alias,
                        email: email,
                        paymentsCountry: paymentsCountry,
                        playCountry: playCountry,
                        tagsText: tagsText,
                        notes: notes
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

private struct ManualStorageSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let account: AccountRecord
    let currentQuota: DriveStorageQuota?

    @State private var limitGBText = ""
    @State private var usedGBText = ""
    @State private var driveGBText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("手工录入存储 — \(account.displayName)")
                .font(.title3.weight(.semibold))
            Form {
                TextField("总上限 (GB，1024 进制，可留空)", text: $limitGBText)
                TextField("总已用 (GB)", text: $usedGBText)
                TextField("Drive 已用 (GB，可选)", text: $driveGBText)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    guard let used = Double(usedGBText) else { return }
                    appState.recordManualStorage(
                        accountID: account.id,
                        limitGB: Double(limitGBText),
                        usedGB: used,
                        driveGB: Double(driveGBText)
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(Double(usedGBText) == nil)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            let gb: Double = 1_073_741_824
            if let l = currentQuota?.limitBytes { limitGBText = String(format: "%.2f", Double(l) / gb) }
            if let u = currentQuota?.usageBytes { usedGBText = String(format: "%.2f", Double(u) / gb) }
            if let d = currentQuota?.usageInDriveBytes { driveGBText = String(format: "%.2f", Double(d) / gb) }
        }
    }
}
