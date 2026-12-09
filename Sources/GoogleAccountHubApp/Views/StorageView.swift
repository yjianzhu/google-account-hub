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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                poolsOverviewSection
                perAccountStorageSection
                storageHistoryChartSection
            }
            .padding(20)
        }
        .navigationTitle("存储空间")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showingNewPoolSheet = true
                } label: {
                    Label("新建共享存储池", systemImage: "plus.rectangle.on.folder")
                }

                Button {
                    Task { await appState.syncAll() }
                } label: {
                    Label("同步全部 Drive", systemImage: "arrow.clockwise")
                }
                .disabled(appState.isSyncingAll)
            }
        }
        .sheet(isPresented: $showingNewPoolSheet) {
            NewStoragePoolSheet(accounts: appState.snapshot.accountRows.map(\.account))
        }
    }

    private var poolsOverviewSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("存储资源池去重总览")
                    .font(.headline)
                Spacer()
                Text("同家庭成员绑定到同一共享池后，总容量仅统计一次")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if appState.snapshot.storagePools.isEmpty {
                Text("暂无存储观测数据。请先完成账号 OAuth 授权并同步 Drive。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12)], spacing: 12) {
                    ForEach(appState.snapshot.storagePools) { pool in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label(pool.label, systemImage: pool.isShared ? "person.3.fill" : "person.fill")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                if pool.isShared {
                                    Button(role: .destructive) {
                                        appState.deleteResourcePool(pool.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("删除该共享存储池定义")
                                }
                            }
                            if let used = pool.usedBytes, let cap = pool.capacityBytes {
                                Text("\(ByteFormatter.formatGoogleOne(used)) / \(ByteFormatter.formatGoogleOne(cap))")
                                    .font(.headline.monospacedDigit())
                                ProgressView(value: min(1.0, Double(used) / Double(max(1, cap))))
                                    .tint((pool.usagePercent ?? 0) >= 80 ? .orange : .blue)
                            } else if let cap = pool.capacityBytes {
                                Text("总上限 \(ByteFormatter.formatGoogleOne(cap))（待成员同步用量）")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("无固定容量上限或待同步")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Text("覆盖账号：\(pool.memberLabels.isEmpty ? "尚未绑定成员" : pool.memberLabels.joined(separator: "、"))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
    }

    private var perAccountStorageSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("各账号存储明细与共享池归属")
                    .font(.headline)
                Spacer()
                HStack(spacing: 12) {
                    Label("Drive", systemImage: "circle.fill").font(.caption).foregroundStyle(.blue)
                    Label("Gmail / 相册等（推算）", systemImage: "circle.fill").font(.caption).foregroundStyle(.purple)
                }
            }

            VStack(spacing: 10) {
                ForEach(appState.snapshot.accountRows) { row in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.account.displayName)
                                    .font(.subheadline.weight(.semibold))
                                Text(row.account.email)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()

                            Picker("存储池", selection: Binding(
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
                            .frame(width: 220)

                            Button("查看趋势") {
                                appState.selectedAccountID = row.id
                                appState.loadStorageHistoryForSelected()
                            }
                            .controlSize(.small)
                        }

                        if let quota = row.driveQuota {
                            StorageProgressBar(quota: quota)
                            HStack(spacing: 16) {
                                if let d = quota.usageInDriveBytes {
                                    Text("Drive：\(ByteFormatter.formatGoogleOne(d))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.blue)
                                }
                                if let o = quota.otherServicesBytes {
                                    Text("Gmail / 相册等：\(ByteFormatter.formatGoogleOne(o))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.purple)
                                }
                                if let t = quota.usageInDriveTrashBytes {
                                    Text("回收站：\(ByteFormatter.formatGoogleOne(t))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                StatusBadge(status: row.driveSyncStatus)
                            }
                        } else {
                            Text("尚未获取容量数据。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private var storageHistoryChartSection: some View {
        let selectedAccount = appState.snapshot.accountRows.first(where: { $0.id == appState.selectedAccountID })?.account
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("存储用量历史趋势" + (selectedAccount.map { " — \($0.displayName)" } ?? ""))
                    .font(.headline)
                Spacer()
                Text("共 \(appState.storageHistory.count) 条历史快照")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if appState.storageHistory.isEmpty {
                Text("多次同步后将自动绘制存储增长曲线。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(24)
                    .frame(maxWidth: .infinity)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
            } else {
                let gb: Double = 1_073_741_824
                Chart(appState.storageHistory) { point in
                    let usedGB = Double(point.usageBytes) / gb
                    AreaMark(
                        x: .value("时间", point.observedAt),
                        y: .value("已用 (GB)", usedGB)
                    )
                    .foregroundStyle(Color.blue.opacity(0.18))
                    LineMark(
                        x: .value("时间", point.observedAt),
                        y: .value("已用 (GB)", usedGB)
                    )
                    .foregroundStyle(Color.blue)
                    PointMark(
                        x: .value("时间", point.observedAt),
                        y: .value("已用 (GB)", usedGB)
                    )
                    .foregroundStyle(Color.blue)
                }
                .chartYAxisLabel("GB (1024 进制)")
                .frame(height: 220)
                .padding(14)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }
}

private struct NewStoragePoolSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let accounts: [AccountRecord]
    @State private var label = "家庭组共享池"
    @State private var ownerID = ""
    @State private var capacityTBText = "2"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新建共享存储资源池")
                .font(.title3.weight(.semibold))
            Text("创建后可在「各账号存储明细」中把同一家庭组的成员归入该池，避免重复累加总容量。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Form {
                TextField("资源池名称", text: $label)
                Picker("拥有者账号（可选）", selection: $ownerID) {
                    Text("不指定").tag("")
                    ForEach(accounts) { acc in
                        Text(acc.displayName).tag(acc.id)
                    }
                }
                TextField("总容量 (TB，如 2 / 20 / 30，可留空自动取成员上报上限)", text: $capacityTBText)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("创建") {
                    let tbBytes: Double = 1_099_511_627_776
                    let capBytes = Double(capacityTBText).map { Int64($0 * tbBytes) }
                    let pool = ResourcePoolRecord(
                        ownerAccountID: ownerID.isEmpty ? nil : ownerID,
                        sharingScope: .sharedPool,
                        label: label.trimmingCharacters(in: .whitespacesAndNewlines),
                        capacityBytes: capBytes
                    )
                    appState.saveResourcePool(pool)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
