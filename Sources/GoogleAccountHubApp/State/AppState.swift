import AppKit
import Foundation
import GoogleAccountHubCore
import Observation
import UniformTypeIdentifiers

public enum SidebarSection: String, CaseIterable, Identifiable, Sendable {
    case overview
    case accounts
    case subscriptions
    case storage
    case cloud
    case family
    case aiQuota
    case alerts
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: return "总览"
        case .accounts: return "账号中心"
        case .subscriptions: return "订阅与付款"
        case .storage: return "存储空间"
        case .cloud: return "云资源 (GCP)"
        case .family: return "家庭组"
        case .aiQuota: return "AI 额度 (AGY)"
        case .alerts: return "提醒中心"
        case .settings: return "设置"
        }
    }

    public var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .accounts: return "person.crop.circle.badge.checkmark"
        case .subscriptions: return "creditcard"
        case .storage: return "externaldrive.connected.to.line.below"
        case .cloud: return "cloud"
        case .family: return "person.3"
        case .aiQuota: return "sparkles"
        case .alerts: return "bell.badge"
        case .settings: return "gearshape"
        }
    }
}

@MainActor
@Observable
final class AppState {
    let db: DatabaseManager
    let vault: CredentialVault
    let oauthService: OAuthSessionService
    let syncOrchestrator: SyncOrchestrator
    let manualService: ManualEntryService
    let queryService: DashboardQueryService
    let alertEngine: AlertEngine
    let exportService: ExportService

    var selectedSection: SidebarSection = .overview
    var selectedAccountID: String?
    var snapshot: DashboardSnapshot
    var storageHistory: [StorageHistoryPoint] = []

    var oauthClientConfigured: Bool = false
    var configuredClientIDPreview: String?
    var isSyncingAll: Bool = false
    var syncingAccountIDs: Set<String> = []
    var pendingAuthURL: URL?
    var isAuthorizing: Bool = false

    var toastMessage: String?
    var errorMessage: String?
    var lastRefreshAt: Date?

    init() {
        do {
            let db = try DatabaseManager.openOnDisk()
            let vault = CredentialVault(db: db, keyProvider: KeychainMasterKeyProvider())
            let oauth = OAuthSessionService(db: db, vault: vault)
            let driveAdapter = DriveAdapter(db: db, tokenProvider: oauth)
            let agyStub = AntigravityAdapterStub()
            let orchestrator = SyncOrchestrator(db: db, adapters: [driveAdapter, agyStub], maxConcurrency: 3)
            let manual = ManualEntryService(db: db)
            let query = DashboardQueryService(db: db)
            let alerts = AlertEngine(db: db, enableSystemNotifications: true)
            let exporter = ExportService(db: db)

            self.db = db
            self.vault = vault
            self.oauthService = oauth
            self.syncOrchestrator = orchestrator
            self.manualService = manual
            self.queryService = query
            self.alertEngine = alerts
            self.exportService = exporter
            self.snapshot = (try? query.fetchDashboardSnapshot()) ?? .empty

            refreshOAuthConfigStatus()
            if selectedAccountID == nil {
                selectedAccountID = snapshot.accountRows.first?.id
            }
            loadStorageHistoryForSelected()

            Task {
                await orchestrator.setPostSyncHook { [weak self] in
                    guard let self else { return }
                    _ = try? await self.alertEngine.evaluateAllRules()
                    await MainActor.run {
                        self.reloadSnapshot()
                    }
                }
                await runStartupChecks()
            }
        } catch {
            fatalError("Failed to initialize GoogleAccountHub database: \(error)")
        }
    }

    var hasDemoAccounts: Bool {
        snapshot.accountRows.contains(where: \.account.isDemo)
    }

    func runStartupChecks() async {
        _ = try? await alertEngine.evaluateAllRules()
        reloadSnapshot()
    }

    func reloadSnapshot() {
        do {
            snapshot = try queryService.fetchDashboardSnapshot()
            if let current = selectedAccountID,
               !snapshot.accountRows.contains(where: { $0.id == current })
            {
                selectedAccountID = snapshot.accountRows.first?.id
            } else if selectedAccountID == nil {
                selectedAccountID = snapshot.accountRows.first?.id
            }
            loadStorageHistoryForSelected()
        } catch {
            errorMessage = "读取本地数据失败：\(error.localizedDescription)"
        }
    }

    func loadStorageHistoryForSelected() {
        guard let id = selectedAccountID else {
            storageHistory = []
            return
        }
        storageHistory = (try? queryService.fetchStorageHistory(forAccountID: id)) ?? []
    }

    func refreshOAuthConfigStatus() {
        oauthClientConfigured = vault.hasOAuthClientConfig()
        if let cfg = try? vault.loadOAuthClientConfig() {
            configuredClientIDPreview = cfg.clientID
        } else {
            configuredClientIDPreview = nil
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task {
            try? await Task.sleep(for: .seconds(4))
            if toastMessage == message {
                toastMessage = nil
            }
        }
    }

    // MARK: - OAuth Client Config

    func importOAuthCredentialsJSON() {
        let panel = NSOpenPanel()
        panel.title = "选择 Google Desktop OAuth JSON 文件 (client_secret_*.json)"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        let localDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("local", isDirectory: true)
        if FileManager.default.fileExists(atPath: localDir.path) {
            panel.directoryURL = localDir
        }

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let config = try GoogleOAuthConfig.loadFromGoogleCredentialsJSON(at: url)
            try vault.saveOAuthClientConfig(config)
            refreshOAuthConfigStatus()
            errorMessage = nil
            showToast("已导入并加密保存 Google Desktop OAuth 客户端配置。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveManualOAuthClient(clientID: String, clientSecret: String) {
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            errorMessage = "Client ID 不能为空。"
            return
        }
        let trimmedSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let config = GoogleOAuthConfig(
                clientID: trimmedID,
                clientSecret: trimmedSecret.isEmpty ? nil : trimmedSecret
            )
            try vault.saveOAuthClientConfig(config)
            refreshOAuthConfigStatus()
            errorMessage = nil
            showToast("已加密保存 Google OAuth 客户端配置。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearOAuthClientConfig() {
        do {
            try vault.deleteOAuthClientConfig()
            refreshOAuthConfigStatus()
            showToast("已清除本地保存的 OAuth 客户端配置。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Interactive OAuth & Sync

    func authorizeAccount(targetAccountID: String? = nil, openInBrowser: Bool = true) {
        guard !isAuthorizing else { return }
        isAuthorizing = true
        errorMessage = nil
        pendingAuthURL = nil

        Task {
            do {
                let account = try await oauthService.authorizeBaseAccount(
                    targetAccountID: targetAccountID,
                    openInBrowser: openInBrowser
                ) { url in
                    Task { @MainActor in
                        self.pendingAuthURL = url
                    }
                }
                isAuthorizing = false
                pendingAuthURL = nil
                selectedAccountID = account.id
                reloadSnapshot()
                showToast("账号 \(account.displayName) 授权成功，正在拉取 Drive 容量…")
                await syncAccount(account.id)
            } catch {
                isAuthorizing = false
                pendingAuthURL = nil
                if case LoopbackServerError.cancelled = error {
                    showToast("已取消本次 OAuth 授权。")
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    func cancelAuthorization() {
        Task {
            await oauthService.cancelOngoingAuthorization()
            isAuthorizing = false
            pendingAuthURL = nil
        }
    }

    func disconnectAccount(_ accountID: String, revokeRemote: Bool) {
        Task {
            do {
                try await oauthService.disconnect(
                    accountID: accountID,
                    provider: .googleBase,
                    revokeRemote: revokeRemote
                )
                reloadSnapshot()
                showToast(revokeRemote ? "已断开连接并请求撤销 Google 授权。" : "已清除本地连接凭证。")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func syncAll() async {
        guard !isSyncingAll else { return }
        isSyncingAll = true
        errorMessage = nil
        let outcomes = await syncOrchestrator.syncAll(trigger: "manual")
        isSyncingAll = false
        lastRefreshAt = Date()
        reloadSnapshot()

        let okCount = outcomes.filter { $0.status == .ok }.count
        let failCount = outcomes.count - okCount
        if outcomes.isEmpty {
            showToast("当前没有已授权的真实账号可同步。")
        } else if failCount == 0 {
            showToast("全部同步完成：\(okCount) 个模块更新成功。")
        } else {
            showToast("同步完成：\(okCount) 成功，\(failCount) 失败（已保留上次有效值）。")
        }
    }

    func syncAccount(_ accountID: String) async {
        guard !syncingAccountIDs.contains(accountID) else { return }
        syncingAccountIDs.insert(accountID)
        defer { syncingAccountIDs.remove(accountID) }

        let outcomes = await syncOrchestrator.syncAccount(accountID, trigger: "manual")
        lastRefreshAt = Date()
        reloadSnapshot()
        if let first = outcomes.first {
            if first.status == .ok {
                showToast("Drive 容量已更新。")
            } else {
                errorMessage = first.errorMessage ?? "同步失败（\(first.status.displayTitle)）"
            }
        } else {
            showToast("该账号尚未授权 Drive 连接，请先点击 OAuth 授权。")
        }
    }

    // MARK: - Official Portal Jump (?authuser=<email>)

    func openOfficialPortal(_ portal: GooglePortal, email: String?) {
        guard let url = OfficialLinkRouter.url(for: portal, accountEmail: email) else { return }
        NSWorkspace.shared.open(url)
    }

    func copyToClipboard(_ text: String, label: String = "链接") {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        showToast("已复制\(label)到剪贴板。")
    }

    // MARK: - Manual CRUD Wrappers

    func createManualAccount(
        alias: String,
        email: String,
        paymentsCountry: String,
        playCountry: String,
        tagsText: String,
        notes: String
    ) {
        let tags = tagsText
            .split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        do {
            let acc = try manualService.createManualAccount(
                alias: alias,
                email: email,
                paymentsCountry: paymentsCountry,
                playCountry: playCountry,
                tags: tags,
                notes: notes
            )
            selectedAccountID = acc.id
            reloadSnapshot()
            showToast("已创建本地账号档案：\(acc.displayName)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveAccount(_ account: AccountRecord) {
        do {
            try manualService.updateAccount(account)
            reloadSnapshot()
            showToast("账号档案已保存。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteAccount(_ accountID: String) {
        do {
            try manualService.deleteAccount(id: accountID)
            reloadSnapshot()
            showToast("已删除该账号档案与关联凭证。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveSubscription(_ sub: SubscriptionRecord) {
        do {
            try manualService.upsertSubscription(sub)
            Task {
                _ = try? await alertEngine.evaluateAllRules()
                reloadSnapshot()
            }
            showToast("订阅记录已保存。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteSubscription(_ id: String) {
        do {
            try manualService.deleteSubscription(id: id)
            reloadSnapshot()
            showToast("订阅记录已删除。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveResourcePool(_ pool: ResourcePoolRecord) {
        do {
            try manualService.upsertResourcePool(pool)
            reloadSnapshot()
            showToast("存储池已保存。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteResourcePool(_ id: String) {
        do {
            try manualService.deleteResourcePool(id: id)
            reloadSnapshot()
            showToast("存储池已删除。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func assignAccount(_ accountID: String, toStoragePoolID poolID: String?) {
        do {
            try manualService.assignAccount(accountID, toStoragePoolID: poolID)
            reloadSnapshot()
            showToast(poolID == nil ? "已取消共享存储池绑定。" : "已绑定到共享存储池并自动去重。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func recordManualStorage(accountID: String, limitGB: Double?, usedGB: Double, driveGB: Double?) {
        let gb: Double = 1_073_741_824
        let quota = DriveStorageQuota(
            limitBytes: limitGB.map { Int64($0 * gb) },
            usageBytes: Int64(usedGB * gb),
            usageInDriveBytes: driveGB.map { Int64($0 * gb) },
            usageInDriveTrashBytes: nil
        )
        do {
            try manualService.recordManualDriveStorage(accountID: accountID, quota: quota)
            Task {
                _ = try? await alertEngine.evaluateAllRules()
                reloadSnapshot()
            }
            showToast("已录入存储快照（来源标记为手工）。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveFamilyGroup(_ group: FamilyGroupRecord) {
        do {
            try manualService.upsertFamilyGroup(group)
            reloadSnapshot()
            showToast("家庭组已保存。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteFamilyGroup(_ id: String) {
        do {
            try manualService.deleteFamilyGroup(id: id)
            reloadSnapshot()
            showToast("家庭组已删除。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveFamilyMember(_ member: FamilyMemberRecord) {
        do {
            try manualService.upsertFamilyMember(member)
            reloadSnapshot()
            showToast("家庭成员关系已更新。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeFamilyMember(familyID: String, accountID: String) {
        do {
            try manualService.removeFamilyMember(familyID: familyID, accountID: accountID)
            reloadSnapshot()
            showToast("已移除家庭成员。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveGCPCredit(_ credit: GCPCreditRecord) {
        do {
            try manualService.upsertGCPCredit(credit)
            Task {
                _ = try? await alertEngine.evaluateAllRules()
                reloadSnapshot()
            }
            showToast("GCP 赠金台账已保存。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteGCPCredit(_ id: String) {
        do {
            try manualService.deleteGCPCredit(id: id)
            reloadSnapshot()
            showToast("GCP 赠金记录已删除。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Alerts, Export & Demo Data

    func evaluateAlertsNow() {
        Task {
            do {
                let created = try await alertEngine.evaluateAllRules()
                reloadSnapshot()
                showToast(created.isEmpty ? "提醒规则检查完毕，无新增告警。" : "新增 \(created.count) 条提醒。")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func acknowledgeAlert(_ id: String) {
        try? alertEngine.acknowledge(eventID: id)
        reloadSnapshot()
    }

    func acknowledgeAllAlerts() {
        try? alertEngine.acknowledgeAll()
        reloadSnapshot()
        showToast("所有提醒已标记为已读。")
    }

    func exportSanitizedJSONWithPanel() {
        let panel = NSSavePanel()
        panel.title = "导出脱敏 JSON 备份（不含任何 Token）"
        panel.nameFieldStringValue = "google-account-hub-sanitized.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try exportService.exportSanitizedJSON()
            try data.write(to: url, options: .atomic)
            showToast("已导出脱敏 JSON 至 \(url.lastPathComponent)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func exportAccountsCSVWithPanel() {
        let panel = NSSavePanel()
        panel.title = "导出账号汇总 CSV（不含任何 Token）"
        panel.nameFieldStringValue = "google-account-hub-accounts.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let csv = try exportService.exportAccountsCSV()
            try Data(csv.utf8).write(to: url, options: .atomic)
            showToast("已导出 CSV 至 \(url.lastPathComponent)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadDemoData() {
        do {
            try DemoFixtures.load(into: db)
            Task {
                _ = try? await alertEngine.evaluateAllRules()
                reloadSnapshot()
            }
            showToast("已载入虚构演示数据，可在「设置」中一键清除。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearDemoData() {
        do {
            try DemoFixtures.clear(from: db)
            reloadSnapshot()
            showToast("已清除演示数据，真实账号未受影响。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func revealDatabaseInFinder() {
        if let path = db.databasePath {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
    }
}
