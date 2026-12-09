import Foundation
import GoogleAccountHubCore
import SwiftUI

struct AlertsView: View {
    @Environment(AppState.self) private var appState
    @State private var showUnreadOnly = false

    private var displayedAlerts: [AlertEventRecord] {
        if showUnreadOnly {
            return appState.snapshot.alerts.filter { $0.acknowledgedAt == nil }
        }
        return appState.snapshot.alerts
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Toggle("仅看未读", isOn: $showUnreadOnly)
                    Spacer()
                    Button("立即扫描提醒规则") {
                        appState.evaluateAlertsNow()
                    }
                    Button("全部标为已读") {
                        appState.acknowledgeAllAlerts()
                    }
                    .disabled(appState.snapshot.summary.unacknowledgedAlertCount == 0)
                }

                if displayedAlerts.isEmpty {
                    ContentUnavailableView(
                        showUnreadOnly ? "暂无未读提醒" : "暂无历史提醒记录",
                        systemImage: "bell.slash",
                        description: Text("触发条件：OAuth 失效、Drive 使用率 ≥80%/90%、订阅续费/优惠或 GCP 赠金距到期 ≤7 天/1 天（24 小时去重冷却）。")
                    )
                    .padding(40)
                } else {
                    ForEach(displayedAlerts) { alert in
                        HStack(alignment: .top, spacing: 12) {
                            SeverityBadge(severity: alert.severity)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(alert.title)
                                    .font(.subheadline.weight(.semibold))
                                Text(alert.body)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text("触发时间：\(alert.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            if alert.acknowledgedAt == nil {
                                Button("标为已读") {
                                    appState.acknowledgeAlert(alert.id)
                                }
                                .controlSize(.small)
                            } else {
                                Text("已读")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(12)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
                        .opacity(alert.acknowledgedAt == nil ? 1.0 : 0.65)
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle("提醒中心")
    }
}

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var manualClientID = ""
    @State private var manualClientSecret = ""
    @State private var showManualEntry = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                oauthConfigCard
                exportAndStorageCard
                demoDataCard
            }
            .padding(20)
        }
        .navigationTitle("设置")
    }

    private var oauthConfigCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Google Desktop OAuth 客户端配置", systemImage: "key.viewfinder")
                    .font(.headline)
                Spacer()
                StatusBadge(status: appState.oauthClientConfigured ? .ok : .notConfigured)
            }

            Text("使用 Phase 0 已验证的方案：Desktop app 客户端 + In Production + Non-Sensitive scope `drive.file`。凭证经 macOS Keychain 256-bit 主密钥 + AES-GCM 加密存储，磁盘零明文。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let cid = appState.configuredClientIDPreview {
                Text("当前已导入 Client ID：\(cid)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button {
                    appState.importOAuthCredentialsJSON()
                } label: {
                    Label("导入 client_secret_*.json", systemImage: "doc.badge.plus")
                }
                .buttonStyle(.borderedProminent)

                Button(showManualEntry ? "收起手工填写" : "手工填写 Client ID") {
                    showManualEntry.toggle()
                }
                .buttonStyle(.bordered)

                if appState.oauthClientConfigured {
                    Button("清除客户端配置", role: .destructive) {
                        appState.clearOAuthClientConfig()
                    }
                    .buttonStyle(.bordered)
                }
            }

            if showManualEntry {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Client ID (*.apps.googleusercontent.com)", text: $manualClientID)
                        .textFieldStyle(.roundedBorder)
                    SecureField("Client Secret（Desktop app JSON 内提供）", text: $manualClientSecret)
                        .textFieldStyle(.roundedBorder)
                    Button("加密保存") {
                        appState.saveManualOAuthClient(clientID: manualClientID, clientSecret: manualClientSecret)
                        manualClientID = ""
                        manualClientSecret = ""
                        showManualEntry = false
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 6)
            }
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var exportAndStorageCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("本地存储与脱敏导出", systemImage: "externaldrive.badge.checkmark")
                .font(.headline)

            Text("数据库路径：\(appState.db.databasePath ?? "In-Memory")（SQLite WAL 模式）")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button {
                    appState.exportSanitizedJSONWithPanel()
                } label: {
                    Label("导出脱敏 JSON", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)

                Button {
                    appState.exportAccountsCSVWithPanel()
                } label: {
                    Label("导出账号 CSV", systemImage: "tablecells")
                }
                .buttonStyle(.bordered)

                Button {
                    appState.revealDatabaseInFinder()
                } label: {
                    Label("在 Finder 中定位数据库", systemImage: "folder")
                }
                .buttonStyle(.bordered)
            }

            Text("导出内容自动脱敏：仅包含账号档案、指标快照、订阅与提醒，显式排除 encrypted_credentials 与 app_secrets 表。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var demoDataCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("虚构演示数据（Fixtures）", systemImage: "wand.and.stars")
                .font(.headline)
            Text("用于快速体验多账号总览、共享存储池去重、原币种订阅分组与提醒流；清除时仅移除演示记录，绝不影响真实已授权账号。")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button("载入演示数据") {
                    appState.loadDemoData()
                }
                .buttonStyle(.bordered)

                if appState.hasDemoAccounts {
                    Button("一键清除演示数据", role: .destructive) {
                        appState.clearDemoData()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}
