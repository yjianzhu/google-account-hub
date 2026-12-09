import Foundation
import GoogleAccountHubCore
import SwiftUI

// MARK: - Cloud (GCP) View (V0.1 Manual Credits Ledger + V0.3 API Roadmap)

struct CloudView: View {
    @Environment(AppState.self) private var appState
    @State private var showingCreditSheet = false

    private var accountLookup: [String: AccountRecord] {
        Dictionary(uniqueKeysWithValues: appState.snapshot.accountRows.map { ($0.id, $0.account) })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: "cloud.fill")
                        .font(.title2)
                        .foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("GCP 自动化扫描将在 V0.3 接入")
                            .font(.headline)
                        Text("V0.3 将按账号增量授权只读 GCP Scope，接入项目去重、Compute aggregatedList 闲置检测及带分区与扫描上限保护的 BigQuery 账单查询。当前 V0.1 已开放促销赠金台账与到期提醒。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))

                HStack {
                    Text("GCP 免费试用 / 促销赠金台账")
                        .font(.headline)
                    Spacer()
                    Button {
                        showingCreditSheet = true
                    } label: {
                        Label("记录赠金", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if appState.snapshot.gcpCredits.isEmpty {
                    ContentUnavailableView(
                        "尚未录入 GCP 赠金",
                        systemImage: "giftcard",
                        description: Text("GCP Console 赠金余额无公开 API，可在此手工登记原始金额、剩余金额与到期日期，自动触发提前 7 天 / 1 天提醒。")
                    )
                    .padding(32)
                } else {
                    ForEach(appState.snapshot.gcpCredits) { credit in
                        let acc = credit.accountID.flatMap { accountLookup[$0] }
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(credit.label)
                                    .font(.headline)
                                HStack(spacing: 12) {
                                    if let acc {
                                        Label(acc.displayName, systemImage: "person.fill")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    if let exp = credit.expiresAt {
                                        Label("到期：\(DateDisplay.shortDate(exp))（\(DateDisplay.daysUntil(exp) ?? "")）", systemImage: "calendar.badge.clock")
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                    }
                                    if !credit.scopeNote.isEmpty {
                                        Text(credit.scopeNote)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                if let rem = credit.remainingAmountMinor {
                                    Text("剩余 \(CurrencyFormatter.format(minorAmount: rem, currency: credit.currency))")
                                        .font(.headline.monospacedDigit())
                                } else {
                                    Text("剩余未知")
                                        .font(.headline)
                                        .foregroundStyle(.secondary)
                                }
                                Text("原始 \(CurrencyFormatter.format(minorAmount: credit.originalAmountMinor, currency: credit.currency))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if let email = acc?.email, !email.isEmpty {
                                Button {
                                    appState.openOfficialPortal(.gcpConsole, email: email)
                                } label: {
                                    Image(systemName: "arrow.up.right.square")
                                }
                                .buttonStyle(.borderless)
                                .help("打开该账号 GCP Console")
                            }
                            Button(role: .destructive) {
                                appState.deleteGCPCredit(credit.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(14)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle("云资源 (GCP)")
        .sheet(isPresented: $showingCreditSheet) {
            GCPCreditSheet(accounts: appState.snapshot.accountRows.map(\.account))
        }
    }
}

private struct GCPCreditSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let accounts: [AccountRecord]
    @State private var accountID = ""
    @State private var label = "GCP 免费试用赠金"
    @State private var currency = "USD"
    @State private var originalText = "300.00"
    @State private var remainingText = "300.00"
    @State private var hasExpiry = true
    @State private var expiresAt = Date().addingTimeInterval(86_400 * 90)
    @State private var scopeNote = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新增 GCP 赠金记录")
                .font(.title3.weight(.semibold))
            Form {
                Picker("关联账号", selection: $accountID) {
                    Text("不指定").tag("")
                    ForEach(accounts) { acc in
                        Text(acc.displayName).tag(acc.id)
                    }
                }
                TextField("赠金名称", text: $label)
                TextField("币种 (USD / JPY ...)", text: $currency)
                TextField("原始金额", text: $originalText)
                TextField("已知剩余金额（可留空）", text: $remainingText)
                Toggle("设置到期日期", isOn: $hasExpiry)
                if hasExpiry {
                    DatePicker("到期日", selection: $expiresAt, displayedComponents: .date)
                }
                TextField("适用范围备注", text: $scopeNote)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    guard let orig = CurrencyFormatter.parseMinorAmount(majorString: originalText, currency: currency) else { return }
                    let rem = remainingText.isEmpty ? nil : CurrencyFormatter.parseMinorAmount(majorString: remainingText, currency: currency)
                    let credit = GCPCreditRecord(
                        accountID: accountID.isEmpty ? nil : accountID,
                        label: label,
                        originalAmountMinor: orig,
                        remainingAmountMinor: rem,
                        currency: currency,
                        expiresAt: hasExpiry ? expiresAt : nil,
                        scopeNote: scopeNote
                    )
                    appState.saveGCPCredit(credit)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(CurrencyFormatter.parseMinorAmount(majorString: originalText, currency: currency) == nil)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

// MARK: - Family View

struct FamilyView: View {
    @Environment(AppState.self) private var appState
    @State private var showingNewFamilySheet = false
    @State private var addingMemberToFamilyID: String?

    private var accountLookup: [String: AccountRecord] {
        Dictionary(uniqueKeysWithValues: appState.snapshot.accountRows.map { ($0.id, $0.account) })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if appState.snapshot.familyGroups.isEmpty {
                    ContentUnavailableView(
                        "尚未维护家庭组关系",
                        systemImage: "person.3",
                        description: Text("可手工创建家庭组并关联管理员与成员，并在「存储空间」页面将成员绑定到同一个共享存储池以去重。")
                    )
                    .padding(40)
                } else {
                    ForEach(appState.snapshot.familyGroups) { group in
                        familyCard(group)
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle("家庭组")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingNewFamilySheet = true
                } label: {
                    Label("新建家庭组", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showingNewFamilySheet) {
            NewFamilyGroupSheet(accounts: appState.snapshot.accountRows.map(\.account))
        }
        .sheet(isPresented: Binding(
            get: { addingMemberToFamilyID != nil },
            set: { if !$0 { addingMemberToFamilyID = nil } }
        )) {
            if let fid = addingMemberToFamilyID {
                AddFamilyMemberSheet(familyID: fid, accounts: appState.snapshot.accountRows.map(\.account))
            }
        }
    }

    private func familyCard(_ group: FamilyGroupRecord) -> some View {
        let members = appState.snapshot.familyMembers.filter { $0.familyID == group.id }
        let manager = group.managerAccountID.flatMap { accountLookup[$0] }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(group.label, systemImage: "person.3.fill")
                    .font(.headline)
                Spacer()
                if let email = manager?.email, !email.isEmpty {
                    Button("打开 Google Families") {
                        appState.openOfficialPortal(.families, email: email)
                    }
                    .controlSize(.small)
                }
                Button("添加成员") {
                    addingMemberToFamilyID = group.id
                }
                .controlSize(.small)
                Button(role: .destructive) {
                    appState.deleteFamilyGroup(group.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }

            if !group.notes.isEmpty {
                Text(group.notes)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if members.isEmpty {
                Text("暂无成员记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(members, id: \.accountID) { m in
                    let acc = accountLookup[m.accountID]
                    HStack {
                        Text(acc?.displayName ?? m.accountID)
                            .font(.subheadline.weight(.medium))
                        Text(acc?.email ?? "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(m.role == "manager" ? "管理员" : "成员")
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                        Button(role: .destructive) {
                            appState.removeFamilyMember(familyID: group.id, accountID: m.accountID)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct NewFamilyGroupSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let accounts: [AccountRecord]
    @State private var label = "家庭组 A"
    @State private var managerID = ""
    @State private var notes = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新建家庭组").font(.title3.weight(.semibold))
            Form {
                TextField("家庭组名称", text: $label)
                Picker("家庭管理员", selection: $managerID) {
                    Text("暂不指定").tag("")
                    ForEach(accounts) { acc in
                        Text(acc.displayName).tag(acc.id)
                    }
                }
                TextField("备注（如共享区域/切换冷却记录）", text: $notes)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("创建") {
                    let group = FamilyGroupRecord(
                        managerAccountID: managerID.isEmpty ? nil : managerID,
                        label: label,
                        notes: notes
                    )
                    appState.saveFamilyGroup(group)
                    if !managerID.isEmpty {
                        appState.saveFamilyMember(FamilyMemberRecord(
                            familyID: group.id,
                            accountID: managerID,
                            role: "manager",
                            status: "active",
                            joinedAt: Date()
                        ))
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

private struct AddFamilyMemberSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let familyID: String
    let accounts: [AccountRecord]
    @State private var accountID = ""
    @State private var role = "member"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("添加家庭组成员").font(.title3.weight(.semibold))
            Form {
                Picker("账号", selection: $accountID) {
                    ForEach(accounts) { acc in
                        Text("\(acc.displayName) (\(acc.email))").tag(acc.id)
                    }
                }
                Picker("角色", selection: $role) {
                    Text("成员").tag("member")
                    Text("管理员").tag("manager")
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("添加") {
                    appState.saveFamilyMember(FamilyMemberRecord(
                        familyID: familyID,
                        accountID: accountID,
                        role: role,
                        status: "active",
                        joinedAt: Date()
                    ))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(accountID.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { accountID = accounts.first?.id ?? "" }
    }
}

// MARK: - AGY / AI Quota Placeholder View (Pending User Spec)

struct AIQuotaPlaceholderView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Antigravity / AI 额度模块（待配置）", systemImage: "sparkles")
        } description: {
            Text("""
            已按规划在核心层预留可插拔的 ServiceAdapter 槽位（AntigravityAdapterStub）与指标快照结构，当前状态为 not_configured。
            未内置任何非公开接口抓取、第三方 Token 提取或后台轮询逻辑；待你确定 AGY 数据源方案后即可直接接入此视图。
            """)
            .frame(maxWidth: 520)
        }
        .navigationTitle("AI 额度 (AGY)")
    }
}
