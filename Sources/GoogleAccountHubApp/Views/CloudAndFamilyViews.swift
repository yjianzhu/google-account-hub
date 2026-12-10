import Foundation
import GoogleAccountHubCore
import SwiftUI

// MARK: - Cloud (GCP)

struct CloudView: View {
    @Environment(AppState.self) private var appState
    @State private var showingCreditSheet = false

    private var accountLookup: [String: AccountRecord] {
        Dictionary(uniqueKeysWithValues: appState.snapshot.accountRows.map { ($0.id, $0.account) })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("GCP 赠金台账")
                        .font(.headline)
                    Spacer()
                    Text("项目与计算实例自动扫描将在 V0.3 接入")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if appState.snapshot.gcpCredits.isEmpty {
                    ContentUnavailableView {
                        Label("暂无 GCP 赠金记录", systemImage: "giftcard")
                    } description: {
                        Text("登记免费试用或促销赠金后，到期前 7 天 / 1 天自动提醒。")
                    } actions: {
                        Button("记录赠金") { showingCreditSheet = true }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 60)
                } else {
                    HubCard(padding: 6) {
                        VStack(spacing: 2) {
                            ForEach(Array(appState.snapshot.gcpCredits.enumerated()), id: \.element.id) { idx, credit in
                                let acc = credit.accountID.flatMap { accountLookup[$0] }
                                HStack(spacing: 14) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(Color.blue.opacity(0.14))
                                            .frame(width: 36, height: 36)
                                        Image(systemName: "cloud.fill").foregroundStyle(.blue)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(credit.label).font(.subheadline.weight(.semibold))
                                        HStack(spacing: 10) {
                                            if let acc {
                                                Text(acc.displayName).font(.caption).foregroundStyle(.secondary)
                                            }
                                            if let exp = credit.expiresAt {
                                                Text("到期 \(DateDisplay.shortDate(exp))（\(DateDisplay.daysUntil(exp) ?? "")）")
                                                    .font(.caption)
                                                    .foregroundStyle(.orange)
                                            }
                                        }
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text(credit.remainingAmountMinor.map { "剩余 \(CurrencyFormatter.format(minorAmount: $0, currency: credit.currency))" } ?? "剩余未知")
                                            .font(.subheadline.weight(.semibold).monospacedDigit())
                                        Text("原始 \(CurrencyFormatter.format(minorAmount: credit.originalAmountMinor, currency: credit.currency))")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    if let email = acc?.email, !email.isEmpty {
                                        Button {
                                            appState.openOfficialPortal(.gcpConsole, email: email)
                                        } label: {
                                            Image(systemName: "arrow.up.right.square")
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                    Button(role: .destructive) {
                                        appState.deleteGCPCredit(credit.id)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                if idx < appState.snapshot.gcpCredits.count - 1 {
                                    Divider().padding(.leading, 56)
                                }
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("云资源")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showingCreditSheet = true } label: {
                    Label("记录赠金", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
        }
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
            Text("记录 GCP 赠金").font(.title3.weight(.semibold))
            Form {
                Picker("关联账号", selection: $accountID) {
                    Text("不指定").tag("")
                    ForEach(accounts) { acc in
                        Text(acc.displayName).tag(acc.id)
                    }
                }
                TextField("名称", text: $label)
                TextField("币种", text: $currency)
                TextField("原始金额", text: $originalText)
                TextField("剩余金额（可留空）", text: $remainingText)
                Toggle("到期提醒", isOn: $hasExpiry)
                if hasExpiry {
                    DatePicker("到期日", selection: $expiresAt, displayedComponents: .date)
                }
                TextField("备注", text: $scopeNote)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    guard let orig = CurrencyFormatter.parseMinorAmount(majorString: originalText, currency: currency) else { return }
                    let rem = remainingText.isEmpty ? nil : CurrencyFormatter.parseMinorAmount(majorString: remainingText, currency: currency)
                    appState.saveGCPCredit(GCPCreditRecord(
                        accountID: accountID.isEmpty ? nil : accountID,
                        label: label,
                        originalAmountMinor: orig,
                        remainingAmountMinor: rem,
                        currency: currency,
                        expiresAt: hasExpiry ? expiresAt : nil,
                        scopeNote: scopeNote
                    ))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(CurrencyFormatter.parseMinorAmount(majorString: originalText, currency: currency) == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

// MARK: - Family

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
                    ContentUnavailableView {
                        Label("暂无家庭组", systemImage: "person.3")
                    } description: {
                        Text("维护管理员与成员关系，配合「存储」页面共享池去重。")
                    } actions: {
                        Button("新建家庭组") { showingNewFamilySheet = true }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 60)
                } else {
                    ForEach(appState.snapshot.familyGroups) { group in
                        familyCard(group)
                    }
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("家庭组")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    ForEach(appState.snapshot.accountRows.filter { !$0.account.isDemo }) { row in
                        Button("同步 \(row.account.displayName) 的家庭组") {
                            appState.startOneClickBrowserSync(for: row.id)
                        }
                    }
                    Divider()
                    Button("免扩展剪贴板粘贴解析…") {
                        appState.openSmartImport()
                    }
                } label: {
                    Label("一键同步家庭组", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(appState.snapshot.accountRows.isEmpty)

                Button { showingNewFamilySheet = true } label: {
                    Label("新建家庭组", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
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
        let dirMembers = appState.snapshot.familyDirectoryMembers.filter { $0.familyID == group.id }
        let linkedMembers = appState.snapshot.familyMembers.filter { $0.familyID == group.id }
        let dirLinkedAccountIDs = Set(dirMembers.compactMap(\.linkedAccountID))
        let extraManualMembers = linkedMembers.filter { !dirLinkedAccountIDs.contains($0.accountID) }
        let manager = group.managerAccountID.flatMap { accountLookup[$0] }
        return HubCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(group.label, systemImage: "person.3.fill")
                        .font(.headline)
                    Text("\(dirMembers.count + extraManualMembers.count) 人")
                        .font(.caption.monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let email = manager?.email, !email.isEmpty {
                        Button("打开 Families") {
                            appState.openOfficialPortal(.families, email: email)
                        }
                        .controlSize(.small)
                    }
                    Button("添加成员") { addingMemberToFamilyID = group.id }
                        .controlSize(.small)
                    Button(role: .destructive) {
                        appState.deleteFamilyGroup(group.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }

                if dirMembers.isEmpty && extraManualMembers.isEmpty {
                    Text("暂无成员，可点击右上角「从 Families 页面采集」或手工添加。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(dirMembers) { dm in
                        let linkedAcc = dm.linkedAccountID.flatMap { accountLookup[$0] }
                        HStack(spacing: 10) {
                            AccountAvatar(
                                name: dm.memberName.isEmpty ? dm.memberEmail : dm.memberName,
                                seed: dm.memberEmail,
                                verified: linkedAcc?.isVerified ?? false,
                                size: 28
                            )
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(dm.memberName.isEmpty ? dm.memberEmail : dm.memberName)
                                        .font(.subheadline.weight(.medium))
                                    if linkedAcc != nil {
                                        Text("已关联 Hub")
                                            .font(.caption2.weight(.medium))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.blue.opacity(0.12), in: Capsule())
                                            .foregroundStyle(.blue)
                                    }
                                }
                                Text(dm.memberEmail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(dm.role == "manager" ? "管理员" : (dm.role == "invited" ? "已邀请" : "成员"))
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background((dm.role == "invited" ? Color.orange : Color.accentColor).opacity(0.14), in: Capsule())
                                .foregroundStyle(dm.role == "invited" ? .orange : .accentColor)
                        }
                    }

                    ForEach(extraManualMembers, id: \.accountID) { m in
                        let acc = accountLookup[m.accountID]
                        HStack(spacing: 10) {
                            AccountAvatar(
                                name: acc?.displayName ?? m.accountID,
                                seed: acc?.email ?? m.accountID,
                                verified: acc?.isVerified ?? false,
                                size: 28
                            )
                            Text(acc?.displayName ?? m.accountID)
                                .font(.subheadline.weight(.medium))
                            Text(acc?.email ?? "")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(m.role == "manager" ? "管理员" : "成员")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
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
        }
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
                TextField("名称", text: $label)
                Picker("管理员", selection: $managerID) {
                    Text("暂不指定").tag("")
                    ForEach(accounts) { acc in
                        Text(acc.displayName).tag(acc.id)
                    }
                }
                TextField("备注", text: $notes)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("创建") {
                    let group = FamilyGroupRecord(managerAccountID: managerID.isEmpty ? nil : managerID, label: label, notes: notes)
                    appState.saveFamilyGroup(group)
                    if !managerID.isEmpty {
                        appState.saveFamilyMember(FamilyMemberRecord(familyID: group.id, accountID: managerID, role: "manager", status: "active", joinedAt: Date()))
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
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
                    appState.saveFamilyMember(FamilyMemberRecord(familyID: familyID, accountID: accountID, role: role, status: "active", joinedAt: Date()))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(accountID.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { accountID = accounts.first?.id ?? "" }
    }
}

// MARK: - AI Quota (AGY Placeholder)

struct AIQuotaPlaceholderView: View {
    var body: some View {
        ContentUnavailableView {
            Label("AI 额度（待接入）", systemImage: "sparkles")
        } description: {
            Text("AGY Adapter 接口槽位已就绪，待确定具体方案后直接挂载。")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("AI 额度")
    }
}
