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
            leftAccountList
                .frame(minWidth: 260, idealWidth: 300, maxWidth: 360)

            Group {
                if let row = selectedRow {
                    AccountDetailPane(
                        row: row,
                        onOpenManualStorage: { showingManualStorageSheet = true }
                    )
                } else {
                    ContentUnavailableView(
                        "选择一个 Google 账号",
                        systemImage: "person.crop.circle",
                        description: Text("从左侧列表选择账号查看详情、管理地区与标签，或通过 OAuth 添加新账号。")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("账号中心")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    appState.authorizeAccount()
                } label: {
                    Label("OAuth 授权添加", systemImage: "person.badge.plus")
                }
                .disabled(!appState.oauthClientConfigured || appState.isAuthorizing)

                Button {
                    showingNewManualSheet = true
                } label: {
                    Label("手工建档", systemImage: "plus")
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

    private var leftAccountList: some View {
        @Bindable var state = appState
        return List(selection: $state.selectedAccountID) {
            ForEach(appState.snapshot.accountRows) { row in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(row.account.displayName)
                                .font(.subheadline.weight(.semibold))
                            if row.account.isVerified {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.blue)
                                    .help("已通过 Google OAuth sub 身份核验")
                            }
                        }
                        Text(row.account.email.isEmpty ? "未填写邮箱" : row.account.email)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    StatusBadge(status: row.overallStatus)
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

private struct AccountDetailPane: View {
    @Environment(AppState.self) private var appState
    let row: AccountDashboardRow
    let onOpenManualStorage: () -> Void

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
                OAuthInProgressBanner()

                headerCard
                officialPortalsCard
                connectionCard
                storageCard
                profileEditorCard
            }
            .padding(20)
        }
        .onAppear { syncFormFields() }
        .onChange(of: row.id) { _, _ in syncFormFields() }
        .confirmationDialog("确定删除账号「\(row.account.displayName)」？", isPresented: $confirmDelete) {
            Button("删除账号与本地凭证", role: .destructive) {
                appState.deleteAccount(row.id)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("该操作将删除本地档案、关联加密 Token 与历史快照，不会修改任何 Google 远端设置。")
        }
    }

    private func syncFormFields() {
        alias = row.account.alias
        email = row.account.email
        paymentsCountry = row.account.paymentsCountry
        playCountry = row.account.playCountry
        tagsText = row.account.tags.joined(separator: ", ")
        notes = row.account.notes
    }

    private var headerCard: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(row.account.displayName)
                        .font(.title2.weight(.bold))
                    StatusBadge(status: row.overallStatus)
                    if row.account.isDemo {
                        Text("虚构演示账号")
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.16), in: Capsule())
                    }
                }
                Text(row.account.email.isEmpty ? "尚未关联邮箱" : row.account.email)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if let sub = row.account.googleSub {
                    Text("Google sub（脱敏）：\(Redaction.maskSub(sub))  ·  指纹 sha256:\(Redaction.subFingerprint(sub))")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                } else {
                    Text("手工未验证档案（尚未绑定 OAuth sub）")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Label("删除档案", systemImage: "trash")
            }
            .buttonStyle(.bordered)
        }
    }

    private var officialPortalsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("官方页面一键跳转（自动附带 ?authuser= 精准切号）", systemImage: "safari")
                    .font(.headline)
                Spacer()
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 10)], spacing: 10) {
                ForEach(GooglePortal.allCases, id: \.self) { portal in
                    Button {
                        appState.openOfficialPortal(portal, email: row.account.email.isEmpty ? nil : row.account.email)
                    } label: {
                        HStack {
                            Text(portal.displayName)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("OAuth 授权与同步连接", systemImage: "key.fill")
                    .font(.headline)
                Spacer()
                if let conn = row.baseConnection {
                    StatusBadge(status: conn.status)
                } else {
                    StatusBadge(status: .notConfigured)
                }
            }

            if let conn = row.baseConnection {
                Text("已授 Scope：\(conn.grantedScopes.joined(separator: ", "))")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                if let okAt = conn.lastOkAt {
                    Text("最近成功同步：\(DateDisplay.relative(okAt))（\(okAt.formatted(date: .abbreviated, time: .shortened))）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let err = conn.lastErrorCode {
                    Text("最近错误码：\(err)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.red)
                }
            } else {
                Text("尚未绑定 Google OAuth 连接。授权后将自动使用已验证的 drive.file（Non-Sensitive）只读拉取容量。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button {
                    appState.authorizeAccount(targetAccountID: row.id)
                } label: {
                    Label(row.account.isVerified ? "重新授权" : "OAuth 绑定此账号", systemImage: "person.badge.key")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!appState.oauthClientConfigured || appState.isAuthorizing || row.account.isDemo)

                Button {
                    Task { await appState.syncAccount(row.id) }
                } label: {
                    Label("立即同步 Drive", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(!row.account.isVerified || row.account.isDemo || appState.syncingAccountIDs.contains(row.id))

                if row.baseConnection != nil && !row.account.isDemo {
                    Menu("断开连接") {
                        Button("仅清除本地加密凭证") {
                            appState.disconnectAccount(row.id, revokeRemote: false)
                        }
                        Button("清除本地凭证并撤销 Google 远端授权", role: .destructive) {
                            appState.disconnectAccount(row.id, revokeRemote: true)
                        }
                    }
                    .menuStyle(.borderedButton)
                    .fixedSize()
                }
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("存储容量详情", systemImage: "externaldrive.fill")
                    .font(.headline)
                Spacer()
                if let source = row.driveSource {
                    Text("来源：\(source)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("手工录入容量") {
                    onOpenManualStorage()
                }
                .controlSize(.small)
            }

            if let quota = row.driveQuota {
                StorageProgressBar(quota: quota)
                HStack(spacing: 18) {
                    if let d = quota.usageInDriveBytes {
                        Label("Drive：\(ByteFormatter.formatGoogleOne(d))", systemImage: "doc.fill")
                            .font(.caption)
                            .foregroundStyle(.blue)
                    }
                    if let other = quota.otherServicesBytes {
                        Label("Gmail / 相册等（推算）：\(ByteFormatter.formatGoogleOne(other))", systemImage: "photo.fill")
                            .font(.caption)
                            .foregroundStyle(.purple)
                    }
                    if let trash = quota.usageInDriveTrashBytes {
                        Label("回收站：\(ByteFormatter.formatGoogleOne(trash))", systemImage: "trash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("暂无存储数据。点击「立即同步 Drive」或使用「手工录入容量」。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var profileEditorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("本地档案信息（不会修改 Google 账号设置）", systemImage: "square.and.pencil")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text("别名").foregroundStyle(.secondary)
                    TextField("例如：主力美区 Ultra", text: $alias).textFieldStyle(.roundedBorder)
                    Text("邮箱").foregroundStyle(.secondary)
                    TextField("example@gmail.com", text: $email)
                        .textFieldStyle(.roundedBorder)
                        .disabled(row.account.isVerified)
                }
                GridRow {
                    Text("付款资料地区").foregroundStyle(.secondary)
                    TextField("例如：美国 / 日本", text: $paymentsCountry).textFieldStyle(.roundedBorder)
                    Text("Play 商店地区").foregroundStyle(.secondary)
                    TextField("可与付款地区不同", text: $playCountry).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("标签").foregroundStyle(.secondary)
                    TextField("逗号分隔，如：主力, 美区, AI", text: $tagsText)
                        .textFieldStyle(.roundedBorder)
                        .gridCellColumns(3)
                }
                GridRow {
                    Text("备注").foregroundStyle(.secondary)
                    TextField("用途、恢复方式备注等（切勿填密码）", text: $notes)
                        .textFieldStyle(.roundedBorder)
                        .gridCellColumns(3)
                }
            }

            HStack {
                Spacer()
                Button("保存本地档案") {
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
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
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
            Text("手工建立 Google 账号档案")
                .font(.title3.weight(.semibold))
            Text("无需立即 OAuth 授权即可先建立本地档案并录入订阅、地区或存储记录，日后随时可绑定 OAuth。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Form {
                TextField("别名（必填）", text: $alias)
                TextField("邮箱", text: $email)
                TextField("付款资料地区（如 美国 / 日本）", text: $paymentsCountry)
                TextField("Google Play 地区（可留空）", text: $playCountry)
                TextField("标签（逗号分隔）", text: $tagsText)
                TextField("备注", text: $notes)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("创建档案") {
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
        .frame(width: 460)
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
            Text("手工录入存储快照 — \(account.displayName)")
                .font(.title3.weight(.semibold))
            Text("单位为 GB（1024 进制，如 2 TB 填 2048；总上限可留空表示无固定上限）。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Form {
                TextField("总上限 (GB，可留空)", text: $limitGBText)
                TextField("总已用 (GB，必填)", text: $usedGBText)
                TextField("其中 Drive 已用 (GB，可选)", text: $driveGBText)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存快照") {
                    guard let used = Double(usedGBText) else { return }
                    let limit = Double(limitGBText)
                    let drive = Double(driveGBText)
                    appState.recordManualStorage(accountID: account.id, limitGB: limit, usedGB: used, driveGB: drive)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(Double(usedGBText) == nil)
            }
        }
        .padding(20)
        .frame(width: 430)
        .onAppear {
            let gb: Double = 1_073_741_824
            if let l = currentQuota?.limitBytes { limitGBText = String(format: "%.2f", Double(l) / gb) }
            if let u = currentQuota?.usageBytes { usedGBText = String(format: "%.2f", Double(u) / gb) }
            if let d = currentQuota?.usageInDriveBytes { driveGBText = String(format: "%.2f", Double(d) / gb) }
        }
    }
}
