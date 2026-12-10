import Foundation
import GoogleAccountHubCore
import SwiftUI

struct AlertsView: View {
    @Environment(AppState.self) private var appState
    @State private var showUnreadOnly = false

    private var displayedAlerts: [AlertEventRecord] {
        showUnreadOnly ? appState.snapshot.alerts.filter { $0.acknowledgedAt == nil } : appState.snapshot.alerts
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if displayedAlerts.isEmpty {
                    ContentUnavailableView {
                        Label(showUnreadOnly ? "暂无未读提醒" : "暂无提醒记录", systemImage: "bell.slash")
                    } description: {
                        Text("OAuth 失效、存储超 80%/90%、续费或赠金临期时将自动通知。")
                    }
                    .padding(.vertical, 60)
                } else {
                    HubCard(padding: 6) {
                        VStack(spacing: 2) {
                            ForEach(Array(displayedAlerts.enumerated()), id: \.element.id) { idx, alert in
                                HStack(alignment: .center, spacing: 12) {
                                    SeverityBadge(severity: alert.severity)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(alert.title).font(.subheadline.weight(.semibold))
                                        Text(alert.body).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(DateDisplay.relative(alert.createdAt))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                    if alert.acknowledgedAt == nil {
                                        Button("已读") { appState.acknowledgeAlert(alert.id) }
                                            .controlSize(.small)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .opacity(alert.acknowledgedAt == nil ? 1.0 : 0.55)
                                if idx < displayedAlerts.count - 1 {
                                    Divider()
                                }
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("提醒")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Toggle("仅看未读", isOn: $showUnreadOnly)
                    .toggleStyle(.checkbox)
                Button("立即检查") { appState.evaluateAlertsNow() }
                Button("全部已读") { appState.acknowledgeAllAlerts() }
                    .disabled(appState.snapshot.summary.unacknowledgedAlertCount == 0)
            }
        }
    }
}

/// Native macOS System Settings-style grouped Form.
struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var manualClientID = ""
    @State private var manualClientSecret = ""
    @State private var showManualEntry = false

    var body: some View {
        Form {
            Section("浏览器自动同步（零桥接注册）") {
                LabeledContent("本地直连接收器") {
                    if appState.ingestServerPort > 0 {
                        Text("运行中 · 127.0.0.1:\(appState.ingestServerPort)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.green)
                    } else {
                        Text("未启动")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                LabeledContent("Chrome / Arc 扩展") {
                    Text(appState.extensionConnected ? "已直连（无需注册桥接）" : "装上即连（无需扩展 ID）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(appState.extensionConnected ? .green : .secondary)
                }
                Text("在 chrome://extensions 开启开发者模式，选择「加载已解压的扩展程序」并选中 browser-extension 文件夹。已安装旧版时请点「重新加载」。Chrome 运行时会在后台检查订阅、家庭组、存储分项和付款地区，无需打开页面。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button("打开 browser-extension 目录…") {
                        appState.revealExtensionFolderInFinder()
                    }
                    Button("Safari / 免扩展粘贴解析…") {
                        appState.showingSettingsSheet = false
                        appState.openSmartImport()
                    }
                }
            }

            Section("Google OAuth 登录配置") {
                LabeledContent("状态") {
                    StatusBadge(status: appState.oauthClientConfigured ? .ok : .notConfigured)
                }
                if let cid = appState.configuredClientIDPreview {
                    LabeledContent("Client ID") {
                        Text(cid)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                HStack(spacing: 10) {
                    Button("更换 OAuth JSON 文件…") {
                        appState.importOAuthCredentialsJSON()
                    }
                    Button(showManualEntry ? "收起手工填写" : "手工填写…") {
                        showManualEntry.toggle()
                    }
                    if appState.oauthClientConfigured {
                        Spacer()
                        Button("重置", role: .destructive) {
                            appState.clearOAuthClientConfig()
                        }
                    }
                }
                if showManualEntry {
                    TextField("Client ID", text: $manualClientID)
                    SecureField("Client Secret", text: $manualClientSecret)
                    Button("保存") {
                        appState.saveManualOAuthClient(clientID: manualClientID, clientSecret: manualClientSecret)
                        manualClientID = ""
                        manualClientSecret = ""
                        showManualEntry = false
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            Section("数据与脱敏导出") {
                LabeledContent("本地数据库") {
                    Button("在 Finder 中显示") {
                        appState.revealDatabaseInFinder()
                    }
                }
                HStack(spacing: 10) {
                    Button("导出脱敏 JSON…") {
                        appState.exportSanitizedJSONWithPanel()
                    }
                    Button("导出账号 CSV…") {
                        appState.exportAccountsCSVWithPanel()
                    }
                }
            }

            Section("演示数据") {
                HStack(spacing: 10) {
                    Button("载入示例数据") {
                        appState.loadDemoData()
                    }
                    if appState.hasDemoAccounts {
                        Button("清除示例数据", role: .destructive) {
                            appState.clearDemoData()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("设置")
    }
}
