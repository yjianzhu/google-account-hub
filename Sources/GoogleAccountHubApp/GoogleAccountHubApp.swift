import AppKit
import GoogleAccountHubCore
import SwiftUI

@main
struct GoogleAccountHubApp: App {
    @State private var appState = AppState()
    @Environment(\.openWindow) private var openWindow

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    var body: some Scene {
        WindowGroup("Google Account Hub", id: "main") {
            MainRootView()
                .environment(appState)
                .frame(minWidth: 1000, minHeight: 660)
        }
        .defaultSize(width: 1200, height: 780)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .newItem) {
                Button("连接 Google 账号并同步") {
                    appState.authorizeAccount()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(appState.isAuthorizing)

                Button("刷新全部账号") {
                    Task { await appState.syncAll() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(appState.isSyncingAll)
            }
        }

        Settings {
            SettingsView()
                .environment(appState)
                .frame(width: 560, height: 420)
        }

        MenuBarExtra {
            MenuBarContentView(openMainWindow: {
                openWindow(id: "main")
                NSApplication.shared.activate(ignoringOtherApps: true)
            })
            .environment(appState)
        } label: {
            let unread = appState.snapshot.summary.unacknowledgedAlertCount
            Label(
                unread > 0 ? "\(unread)" : "Hub",
                systemImage: unread > 0 ? "person.2.badge.key.fill" : "person.2.badge.key"
            )
        }
    }
}

private struct MainRootView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState
        NavigationSplitView {
            VStack(spacing: 0) {
                List(selection: $state.selectedSection) {
                    Section("工作台") {
                        ForEach(SidebarSection.primarySections) { section in
                            sidebarRow(section)
                        }
                    }
                    Section("更多") {
                        ForEach(SidebarSection.secondarySections) { section in
                            sidebarRow(section)
                        }
                    }
                }
                .listStyle(.sidebar)

                Divider()

                // Sleek bottom sidebar footer
                HStack(spacing: 8) {
                    Circle()
                        .fill(appState.extensionConnected ? Color.green : (appState.ingestServerPort > 0 ? Color.blue : Color.orange))
                        .frame(width: 7, height: 7)
                    Text(appState.extensionConnected ? "Chrome 扩展已直连" : (appState.ingestServerPort > 0 ? "本地直连就绪" : "初始化中"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        appState.showingSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.subheadline)
                    }
                    .buttonStyle(.borderless)
                    .help("打开设置")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .navigationSplitViewColumnWidth(min: 175, ideal: 196, max: 230)
        } detail: {
            ZStack(alignment: .bottom) {
                detailContent(for: appState.selectedSection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: 10) {
                    OAuthFloatingPill()
                    BrowserSyncFloatingPill()

                    if let error = appState.errorMessage {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundStyle(.red)
                            Text(error)
                                .font(.caption)
                                .lineLimit(3)
                            Spacer()
                            Button("关闭") { appState.errorMessage = nil }
                                .controlSize(.small)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.red.opacity(0.35)))
                        .frame(maxWidth: 560)
                    }

                    if let toast = appState.toastMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text(toast)
                                .font(.caption.weight(.medium))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
                        .shadow(color: .black.opacity(0.1), radius: 10, y: 4)
                    }
                }
                .padding(18)
            }
        }
        .inspector(isPresented: Binding(
            get: { appState.isInspectorPresented && appState.selectedSection == .overview && appState.selectedRow != nil },
            set: { appState.isInspectorPresented = $0 }
        )) {
            if let row = appState.selectedRow {
                AccountInspectorView(row: row)
                    .inspectorColumnWidth(min: 300, ideal: 330, max: 380)
            }
        }
        .sheet(isPresented: $state.showingSettingsSheet) {
            VStack(spacing: 0) {
                SettingsView()
                    .environment(appState)
                Divider()
                HStack {
                    Spacer()
                    Button("完成") { appState.showingSettingsSheet = false }
                        .buttonStyle(.borderedProminent)
                }
                .padding(14)
            }
            .frame(width: 560, height: 520)
        }
        .sheet(isPresented: $state.showingSmartImportSheet) {
            SmartImportSheet(initialAccountID: appState.smartImportAccountID)
                .environment(appState)
        }
    }

    private func sidebarRow(_ section: SidebarSection) -> some View {
        HStack {
            Label(section.title, systemImage: section.systemImage)
            Spacer()
            badgeCount(for: section)
        }
        .tag(section)
    }

    @ViewBuilder
    private func detailContent(for section: SidebarSection) -> some View {
        switch section {
        case .overview:
            OverviewView()
        case .accounts:
            AccountsView()
        case .storage:
            StorageView()
        case .subscriptions:
            SubscriptionsView()
        case .cloud:
            CloudView()
        case .family:
            FamilyView()
        case .aiQuota:
            AIQuotaPlaceholderView()
        case .alerts:
            AlertsView()
        }
    }

    @ViewBuilder
    private func badgeCount(for section: SidebarSection) -> some View {
        switch section {
        case .accounts:
            if appState.snapshot.summary.totalAccounts > 0 {
                Text("\(appState.snapshot.summary.totalAccounts)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        case .alerts:
            let unread = appState.snapshot.summary.unacknowledgedAlertCount
            if unread > 0 {
                Text("\(unread)")
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.red, in: Capsule())
                    .foregroundStyle(.white)
            }
        default:
            EmptyView()
        }
    }
}

private struct MenuBarContentView: View {
    @Environment(AppState.self) private var appState
    let openMainWindow: () -> Void

    var body: some View {
        let s = appState.snapshot.summary
        Text("Google Account Hub")
            .font(.headline)
        Text("账号 \(s.totalAccounts) · 未读提醒 \(s.unacknowledgedAlertCount)")
        if s.deduplicatedCapacityBytes > 0 {
            Text("存储 \(ByteFormatter.formatGoogleOne(s.deduplicatedUsedBytes)) / \(ByteFormatter.formatGoogleOne(s.deduplicatedCapacityBytes))")
        }
        Divider()
        Button("打开主窗口") { openMainWindow() }
        Button("连接 Google 账号并同步") {
            openMainWindow()
            appState.authorizeAccount()
        }
        Button(appState.isSyncingAll ? "正在刷新…" : "立即刷新全部") {
            Task { await appState.syncAll() }
        }
        .disabled(appState.isSyncingAll)
        Divider()
        Button("退出") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}
