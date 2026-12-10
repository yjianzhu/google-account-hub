import Charts
import Foundation
import GoogleAccountHubCore
import SwiftUI

struct StorageView: View {
    @Environment(AppState.self) private var appState
    @State private var showingNewPoolSheet = false

    private var storagePoolsList: [ResourcePoolRecord] {
        appState.snapshot.resourcePools.filter { $0.resourceType == "storage" }
    }

    private var selectedRow: AccountDashboardRow? {
        appState.snapshot.accountRows.first(where: { $0.id == appState.selectedAccountID })
            ?? appState.snapshot.accountRows.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                poolsStrip
                HStack(alignment: .top, spacing: 18) {
                    accountStorageList
                        .frame(maxWidth: .infinity)
                    selectedAccountAnalytics
                        .frame(width: 360)
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("存储")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    appState.startOneClickBrowserSync(for: selectedRow?.id)
                } label: {
                    Label("同步精确分项", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(appState.snapshot.accountRows.isEmpty)

                Button {
                    showingNewPoolSheet = true
                } label: {
                    Label("新建共享池", systemImage: "plus.rectangle.on.folder")
                }

                Button {
                    Task { await appState.syncAll() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .disabled(appState.isSyncingAll)
            }
        }
        .sheet(isPresented: $showingNewPoolSheet) {
            NewStoragePoolSheet(accounts: appState.snapshot.accountRows.map(\.account))
        }
    }

    private var poolsStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("存储池去重总览")
                .font(.headline)

            if appState.snapshot.storagePools.isEmpty {
                HubCard {
                    Text("暂无存储数据，连接账号后自动拉取。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 14)], spacing: 14) {
                    ForEach(appState.snapshot.storagePools) { pool in
                        HubCard(padding: 15) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Image(systemName: pool.isShared ? "person.3.fill" : "externaldrive.fill")
                                        .foregroundStyle(pool.isShared ? .indigo : .blue)
                                    Text(pool.label)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer()
                                    if pool.isShared {
                                        Button(role: .destructive) {
                                            appState.deleteResourcePool(pool.id)
                                        } label: {
                                            Image(systemName: "trash").font(.caption)
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                }

                                if let used = pool.usedBytes, let cap = pool.capacityBytes {
                                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                                        Text(ByteFormatter.formatGoogleOne(used))
                                            .font(.system(.title3, design: .rounded, weight: .bold))
                                            .monospacedDigit()
                                        Text("/ \(ByteFormatter.formatGoogleOne(cap))")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    ProgressView(value: min(1.0, Double(used) / Double(max(1, cap))))
                                        .tint((pool.usagePercent ?? 0) >= 80 ? .orange : .blue)
                                } else {
                                    Text("待成员同步容量")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Text(pool.memberLabels.isEmpty ? "尚未归入账号" : pool.memberLabels.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
    }

    private var accountStorageList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("账号存储明细")
                    .font(.headline)
                Spacer()
                HStack(spacing: 12) {
                    Label("Drive", systemImage: "circle.fill").font(.caption).foregroundStyle(.blue)
                    Label("Gmail / 相册", systemImage: "circle.fill").font(.caption).foregroundStyle(.indigo)
                }
            }

            HubCard(padding: 6) {
                VStack(spacing: 2) {
                    ForEach(Array(appState.snapshot.accountRows.enumerated()), id: \.element.id) { idx, row in
                        let isSel = selectedRow?.id == row.id
                        HStack(spacing: 12) {
                            AccountAvatar(
                                name: row.account.displayName,
                                seed: row.account.email.isEmpty ? row.id : row.account.email,
                                verified: row.account.isVerified,
                                size: 34
                            )
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(row.account.displayName)
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Picker("", selection: Binding(
                                        get: { row.storagePoolID ?? "" },
                                        set: { newVal in
                                            appState.assignAccount(row.id, toStoragePoolID: newVal.isEmpty ? nil : newVal)
                                        }
                                    )) {
                                        Text("独立存储").tag("")
                                        ForEach(storagePoolsList) { pool in
                                            Text(pool.label).tag(pool.id)
                                        }
                                    }
                                    .labelsHidden()
                                    .controlSize(.small)
                                    .frame(width: 155)
                                }
                                if let quota = row.driveQuota {
                                    CompactStorageBar(quota: quota)
                                } else {
                                    Text("未同步")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isSel ? Color.accentColor.opacity(0.10) : .clear)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            appState.selectedAccountID = row.id
                            appState.loadStorageHistoryForSelected()
                        }
                        if idx < appState.snapshot.accountRows.count - 1 {
                            Divider().padding(.leading, 56)
                        }
                    }
                }
            }
        }
    }

    private var selectedAccountAnalytics: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let row = selectedRow, let quota = row.driveQuota {
                HubCard {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("\(row.account.displayName) · 占比分析")
                                .font(.headline)
                            Spacer()
                            if row.googleOneBreakdown != nil {
                                Text("精确分项")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.14), in: Capsule())
                                    .foregroundStyle(.green)
                            }
                        }
                        HStack {
                            Spacer()
                            StorageDonutView(quota: quota, breakdown: row.googleOneBreakdown, diameter: 150)
                            Spacer()
                        }
                        VStack(spacing: 8) {
                            breakdownRow(color: .blue, label: "Google Drive", bytes: row.googleOneBreakdown?.driveBytes ?? quota.usageInDriveBytes)
                            if let bd = row.googleOneBreakdown, (bd.gmailBytes != nil || bd.photosBytes != nil) {
                                breakdownRow(color: .red, label: "Gmail", bytes: bd.gmailBytes)
                                breakdownRow(color: .green, label: "Google 相册", bytes: bd.photosBytes)
                            } else {
                                breakdownRow(color: .indigo, label: "Gmail / 相册（推算）", bytes: quota.otherServicesBytes)
                            }
                            breakdownRow(color: .orange, label: "回收站", bytes: quota.usageInDriveTrashBytes)
                        }
                    }
                }
            }

            HubCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("用量趋势")
                        .font(.headline)
                    if appState.storageHistory.count < 2 {
                        Text("累计 2 次以上同步后自动绘制增长曲线。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 140)
                    } else {
                        let gb: Double = 1_073_741_824
                        Chart(appState.storageHistory) { point in
                            let usedGB = Double(point.usageBytes) / gb
                            AreaMark(
                                x: .value("时间", point.observedAt),
                                y: .value("GB", usedGB)
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [Color.blue.opacity(0.28), Color.blue.opacity(0.02)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            LineMark(
                                x: .value("时间", point.observedAt),
                                y: .value("GB", usedGB)
                            )
                            .foregroundStyle(Color.blue)
                            .interpolationMethod(.catmullRom)
                        }
                        .frame(height: 165)
                    }
                }
            }
        }
    }

    private func breakdownRow(color: Color, label: String, bytes: Int64?) -> some View {
        HStack {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(bytes.map(ByteFormatter.formatGoogleOne) ?? "—")
                .font(.caption.weight(.semibold).monospacedDigit())
        }
    }
}

private struct NewStoragePoolSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let accounts: [AccountRecord]
    @State private var label = "家庭组共享池"
    @State private var ownerID = ""
    @State private var capacityTBText = "20"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新建共享存储池").font(.title3.weight(.semibold))
            Form {
                TextField("名称", text: $label)
                Picker("拥有者账号", selection: $ownerID) {
                    Text("不指定").tag("")
                    ForEach(accounts) { acc in
                        Text(acc.displayName).tag(acc.id)
                    }
                }
                TextField("总容量 (TB，如 2 / 20 / 30)", text: $capacityTBText)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("创建") {
                    let tbBytes: Double = 1_099_511_627_776
                    let pool = ResourcePoolRecord(
                        ownerAccountID: ownerID.isEmpty ? nil : ownerID,
                        sharingScope: .sharedPool,
                        label: label.trimmingCharacters(in: .whitespacesAndNewlines),
                        capacityBytes: Double(capacityTBText).map { Int64($0 * tbBytes) }
                    )
                    appState.saveResourcePool(pool)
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
