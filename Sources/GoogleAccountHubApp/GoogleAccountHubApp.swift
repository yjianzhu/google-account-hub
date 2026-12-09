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
                .frame(minWidth: 1020, minHeight: 680)
        }
        .defaultSize(width: 1260, height: 820)
        .commands {
            CommandGroup(after: .newItem) {
                Button("OAuth 授权添加 Google 账号") {
                    appState.authorizeAccount()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!appState.oauthClientConfigured || appState.isAuthorizing)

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
                .frame(width: 680, height: 520)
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
                unread > 0 ? "Hub (\(unread))" : "Hub",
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
            List(SidebarSection.allCases, selection: $state.selectedSection) { section in
                HStack {
                    Label(section.title, systemImage: section.systemImage)
                    Spacer()
                    badgeCount(for: section)
                }
                .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 185, ideal: 210, max: 250)
        } detail: {
            ZStack(alignment: .bottom) {
                detailContent(for: appState.selectedSection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: 8) {
                    if let error = appState.errorMessage {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.octagon.fill")
                                .foregroundStyle(.red)
                            Text(error)
                                .font(.caption)
                                .lineLimit(3)
                            Spacer()
                            Button("关闭") { appState.errorMessage = nil }
                                .controlSize(.small)
                        }
                        .padding(12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.red.opacity(0.4)))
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
                        .background(.regularMaterial, in: Capsule())
                        .shadow(radius: 4, y: 2)
                    }
                }
                .padding(16)
            }
        }
    }

    @ViewBuilder
    private func detailContent(for section: SidebarSection) -> some View {
        switch section {
        case .overview:
            OverviewView()
        case .accounts:
            AccountsView()
        case .subscriptions:
            SubscriptionsView()
        case .storage:
            StorageView()
        case .cloud:
            CloudView()
        case .family:
            FamilyView()
        case .aiQuota:
            AIQuotaPlaceholderView()
        case .alerts:
            AlertsView()
        case .settings:
            SettingsView()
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
        Text("账号：\(s.totalAccounts)（已授权 \(s.authorizedAccounts)） · 未读提醒：\(s.unacknowledgedAlertCount)")
        if s.deduplicatedCapacityBytes > 0 {
            Text("存储：\(ByteFormatter.formatGoogleOne(s.deduplicatedUsedBytes)) / \(ByteFormatter.formatGoogleOne(s.deduplicatedCapacityBytes))")
        }
        Divider()
        Button("打开主窗口") {
            openMainWindow()
        }
        Button(appState.isSyncingAll ? "正在刷新…" : "立即刷新全部 Drive") {
            Task { await appState.syncAll() }
        }
        .disabled(appState.isSyncingAll)
        Divider()
        Button("退出 Google Account Hub") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
