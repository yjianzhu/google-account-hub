import AppKit
import Foundation
import GoogleAccountHubCore
import Observation
import UniformTypeIdentifiers

public enum SidebarSection: String, CaseIterable, Identifiable, Sendable {
    case overview
    case accounts
    case storage
    case subscriptions
    case cloud
    case family
    case aiQuota
    case alerts

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: return "总览"
        case .accounts: return "账号"
        case .storage: return "存储"
        case .subscriptions: return "订阅"
        case .cloud: return "云资源"
        case .family: return "家庭组"
        case .aiQuota: return "AI 额度"
        case .alerts: return "提醒"
        }
    }

    public var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .accounts: return "person.crop.circle"
        case .storage: return "externaldrive"
        case .subscriptions: return "creditcard"
        case .cloud: return "cloud"
        case .family: return "person.3"
        case .aiQuota: return "sparkles"
        case .alerts: return "bell"
        }
    }

    public static let primarySections: [SidebarSection] = [.overview, .accounts, .storage, .subscriptions]
    public static let secondarySections: [SidebarSection] = [.cloud, .family, .aiQuota, .alerts]
}

struct AccountSyncReport: Codable {
    var generation: UUID
    var lastFullAttempt: Date?
    var lastAttempt: Date?
    var pages: [BrowserSyncSource: BrowserSyncStatus]
    var drive: BrowserSyncStatus?
    var pending: Bool { pages.values.contains(.pending) || drive == .pending }
    var needsRetry: Bool { pages.values.contains { !$0.successful } || drive == .retry }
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
    let ingestionService: BrowserIngestionService
    let localIngestServer: LocalIngestServer

    var selectedSection: SidebarSection = .overview
    var selectedAccountID: String?
    var isInspectorPresented: Bool = false
    var showingSettingsSheet: Bool = false
    var showingSmartImportSheet: Bool = false
    var smartImportAccountID: String?
    var snapshot: DashboardSnapshot
    var storageHistory: [StorageHistoryPoint] = []
    var ingestServerPort: UInt16 = 0
    var extensionConnected: Bool = false
    var visibleReportAccountID: String?
    private(set) var syncReports: [String: AccountSyncReport] = {
        guard let data = UserDefaults.standard.data(forKey: "accountSyncReports"),
              let reports = try? JSONDecoder().decode([String: AccountSyncReport].self, from: data) else { return [:] }
        return reports.mapValues { saved in
            var report = saved
            report.pages = saved.pages.mapValues { $0 == .pending ? .retry : $0 }
            if report.drive == .pending { report.drive = .retry }
            return report
        }
    }() {
        didSet {
            if let data = try? JSONEncoder().encode(syncReports) { UserDefaults.standard.set(data, forKey: "accountSyncReports") }
        }
    }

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
            let ingestion = BrowserIngestionService(db: db)
            let ingestServer = LocalIngestServer(db: db)

            self.db = db
            self.vault = vault
            self.oauthService = oauth
            self.syncOrchestrator = orchestrator
            self.manualService = manual
            self.queryService = query
            self.alertEngine = alerts
            self.exportService = exporter
            self.ingestionService = ingestion
            self.localIngestServer = ingestServer
            self.snapshot = (try? query.fetchDashboardSnapshot()) ?? .empty

            // Silently bootstrap Desktop OAuth client from bundled Resources or workspace `local/`
            // so the user can click "Browser Login" directly with zero manual JSON import.
            bootstrapOAuthClientConfigIfNeeded()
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
                await startLocalIngestServer()
                await runStartupChecks()
                while !Task.isCancelled {
                    scheduleBackgroundSync()
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                }
            }
        } catch {
            fatalError("Failed to initialize GoogleAccountHub database: \(error)")
        }
    }

    var hasDemoAccounts: Bool {
        snapshot.accountRows.contains(where: \.account.isDemo)
    }

    var selectedRow: AccountDashboardRow? {
        snapshot.accountRows.first(where: { $0.id == selectedAccountID })
    }

    /// Auto-discovers a local Desktop OAuth JSON from the `.app` bundle Resources (injected locally at build time, gitignored)
    /// or from `./local/client_secret*.json`, encrypts it into Keychain-backed CredentialVault automatically.
    @discardableResult
    func bootstrapOAuthClientConfigIfNeeded() -> Bool {
        if vault.hasOAuthClientConfig() {
            return true
        }

        var candidateURLs: [URL] = []

        if let bundled = Bundle.main.url(forResource: "oauth_client", withExtension: "json") {
            candidateURLs.append(bundled)
        }

        let cwdLocal = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("local", isDirectory: true)
        if let files = try? FileManager.default.contentsOfDirectory(at: cwdLocal, includingPropertiesForKeys: nil) {
            let matching = files
                .filter { $0.pathExtension.lowercased() == "json" && $0.lastPathComponent.hasPrefix("client_secret") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            candidateURLs.append(contentsOf: matching)
        }

        for url in candidateURLs {
            if let config = try? GoogleOAuthConfig.loadFromGoogleCredentialsJSON(at: url) {
                if (try? vault.saveOAuthClientConfig(config)) != nil {
                    return true
                }
            }
        }
        return false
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
            try? await Task.sleep(for: .seconds(3.5))
            if toastMessage == message {
                toastMessage = nil
            }
        }
    }

    // MARK: - OAuth Client Config (Advanced Fallback)

    func importOAuthCredentialsJSON() {
        let panel = NSOpenPanel()
        panel.title = "选择 Google Desktop OAuth JSON 文件"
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
            showToast("已更新并加密保存 OAuth 客户端配置")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveManualOAuthClient(clientID: String, clientSecret: String) {
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            errorMessage = "Client ID 不能为空"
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
            showToast("已加密保存 OAuth 客户端配置")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearOAuthClientConfig() {
        do {
            try vault.deleteOAuthClientConfig()
            refreshOAuthConfigStatus()
            showToast("已清除本地 OAuth 客户端配置")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - One-Click Browser OAuth & Sync

    func authorizeAccount(targetAccountID: String? = nil, openInBrowser: Bool = true) {
        guard !isAuthorizing else { return }

        if !oauthClientConfigured {
            _ = bootstrapOAuthClientConfigIfNeeded()
            refreshOAuthConfigStatus()
        }
        guard oauthClientConfigured else {
            errorMessage = "未检测到内置或本地 OAuth 客户端配置，请先在设置中指定一次 client_secret_*.json。"
            showingSettingsSheet = true
            return
        }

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
                isInspectorPresented = true
                reloadSnapshot()
                startSync(for: account, retryOnly: false, includeDrive: true)
            } catch {
                isAuthorizing = false
                pendingAuthURL = nil
                if case LoopbackServerError.cancelled = error {
                    showToast("已取消浏览器授权")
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
                if let report = syncReports.removeValue(forKey: accountID) {
                    localIngestServer.cancelJob(report.generation)
                }
                reloadSnapshot()
                showToast(revokeRemote ? "已断开并请求撤销 Google 授权" : "已清除本地连接凭证")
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
            showToast("暂无已授权账号可同步")
        } else if failCount == 0 {
            showToast("已更新 \(okCount) 个账号的 Drive 容量")
        } else {
            showToast("同步完成：\(okCount) 成功，\(failCount) 失败")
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
                showToast("Drive 容量已更新")
            } else {
                errorMessage = first.errorMessage ?? "同步失败（\(first.status.displayTitle)）"
            }
        } else {
            showToast("该账号尚未授权，请先点击浏览器登录")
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
        showToast("已复制\(label)")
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
            showToast("已创建档案：\(acc.displayName)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveAccount(_ account: AccountRecord) {
        do {
            try manualService.updateAccount(account)
            reloadSnapshot()
            showToast("档案已保存")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteAccount(_ accountID: String) {
        do {
            try manualService.deleteAccount(id: accountID)
            if let report = syncReports.removeValue(forKey: accountID) { localIngestServer.cancelJob(report.generation) }
            if visibleReportAccountID == accountID { visibleReportAccountID = nil }
            reloadSnapshot()
            showToast("已删除账号档案")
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
            showToast("订阅已保存")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteSubscription(_ id: String) {
        do {
            try manualService.deleteSubscription(id: id)
            reloadSnapshot()
            showToast("订阅已删除")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveResourcePool(_ pool: ResourcePoolRecord) {
        do {
            try manualService.upsertResourcePool(pool)
            reloadSnapshot()
            showToast("存储池已保存")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteResourcePool(_ id: String) {
        do {
            try manualService.deleteResourcePool(id: id)
            reloadSnapshot()
            showToast("存储池已删除")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func assignAccount(_ accountID: String, toStoragePoolID poolID: String?) {
        do {
            try manualService.assignAccount(accountID, toStoragePoolID: poolID)
            reloadSnapshot()
            showToast(poolID == nil ? "已设为独立存储" : "已归入共享存储池")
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
            showToast("存储快照已保存")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveFamilyGroup(_ group: FamilyGroupRecord) {
        do {
            try manualService.upsertFamilyGroup(group)
            reloadSnapshot()
            showToast("家庭组已保存")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteFamilyGroup(_ id: String) {
        do {
            try manualService.deleteFamilyGroup(id: id)
            reloadSnapshot()
            showToast("家庭组已删除")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveFamilyMember(_ member: FamilyMemberRecord) {
        do {
            try manualService.upsertFamilyMember(member)
            reloadSnapshot()
            showToast("成员已更新")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeFamilyMember(familyID: String, accountID: String) {
        do {
            try manualService.removeFamilyMember(familyID: familyID, accountID: accountID)
            reloadSnapshot()
            showToast("已移除成员")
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
            showToast("赠金记录已保存")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteGCPCredit(_ id: String) {
        do {
            try manualService.deleteGCPCredit(id: id)
            reloadSnapshot()
            showToast("赠金记录已删除")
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
                showToast(created.isEmpty ? "检查完成，无新增提醒" : "新增 \(created.count) 条提醒")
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
        showToast("已全部标为已读")
    }

    func exportSanitizedJSONWithPanel() {
        let panel = NSSavePanel()
        panel.title = "导出脱敏 JSON 备份"
        panel.nameFieldStringValue = "google-account-hub-sanitized.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try exportService.exportSanitizedJSON()
            try data.write(to: url, options: .atomic)
            showToast("已导出 \(url.lastPathComponent)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func exportAccountsCSVWithPanel() {
        let panel = NSSavePanel()
        panel.title = "导出账号汇总 CSV"
        panel.nameFieldStringValue = "google-account-hub-accounts.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let csv = try exportService.exportAccountsCSV()
            try Data(csv.utf8).write(to: url, options: .atomic)
            showToast("已导出 \(url.lastPathComponent)")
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
            showToast("已载入演示数据")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearDemoData() {
        do {
            try DemoFixtures.clear(from: db)
            reloadSnapshot()
            showToast("已清除演示数据")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func revealDatabaseInFinder() {
        if let path = db.databasePath {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
    }

    // MARK: - Local receiver and background account refresh

    private func startLocalIngestServer() async {
        localIngestServer.setCallbacks(
            onIngested: { [weak self] event in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.extensionConnected = true
                    _ = try? await self.alertEngine.evaluateAllRules()
                    self.reloadSnapshot()
                }
            },
            onExtensionHeartbeat: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let resumed = !self.extensionConnected
                    self.extensionConnected = true
                    if resumed { self.scheduleBackgroundSync(extensionResumed: true) }
                }
            },
            onError: { [weak self] message in
                Task { @MainActor [weak self] in
                    self?.errorMessage = message
                }
            }
        )

        do {
            ingestServerPort = try await localIngestServer.start(port: LocalIngestServer.defaultPort)
        } catch {
            errorMessage = "网页同步接收器未能启动：\(error.localizedDescription)"
        }
    }

    private func scheduleBackgroundSync(extensionResumed: Bool = false) {
        let now = Date()
        extensionConnected = localIngestServer.lastExtensionHeartbeatAt.map { now.timeIntervalSince($0) < 150 } ?? false
        for row in snapshot.accountRows {
            guard row.account.isVerified, !row.account.isDemo, !row.account.email.isEmpty,
                  let connection = row.baseConnection, connection.status != .notConfigured else { continue }
            let report = syncReports[row.id]
            if report?.pending == true { continue }
            let fullDue = now.timeIntervalSince(report?.lastFullAttempt ?? .distantPast) >= 3600
            let retryDue = report?.needsRetry == true && now.timeIntervalSince(report?.lastAttempt ?? .distantPast) >= 900
            let waitingForBrowser = extensionResumed && report?.pages.values.contains(.extensionRequired) == true
            if fullDue || retryDue || waitingForBrowser {
                startSync(for: row.account, retryOnly: !fullDue, includeDrive: connection.status != .authRequired)
            }
        }
    }

    func refreshAccountData(for accountID: String?) {
        guard let account = snapshot.accountRows.first(where: { $0.id == (accountID ?? selectedAccountID) })?.account,
              !account.isDemo, !account.email.isEmpty else {
            showToast("请先添加带邮箱的 Google 账号")
            return
        }
        visibleReportAccountID = account.id
        if syncReports[account.id]?.pending == true { return }
        startSync(for: account, retryOnly: syncReports[account.id]?.needsRetry == true,
                  includeDrive: account.isVerified)
    }

    private func startSync(for account: AccountRecord, retryOnly: Bool, includeDrive: Bool) {
        let id = UUID()
        let previous = syncReports[account.id]
        let sources = BrowserSyncSource.allCases.filter { !retryOnly || previous?.pages[$0]?.successful != true }
        let runDrive = includeDrive && (!retryOnly || previous?.drive != .imported)
        var pages = previous?.pages ?? [:]
        for source in sources { pages[source] = ingestServerPort > 0 ? .pending : .extensionRequired }
        syncReports[account.id] = AccountSyncReport(generation: id,
            lastFullAttempt: retryOnly ? previous?.lastFullAttempt : Date(), lastAttempt: Date(),
            pages: pages, drive: runDrive ? .pending : previous?.drive)

        if runDrive {
            Task {
                let outcomes = await syncOrchestrator.syncAccount(account.id, providerFilter: ConnectionProvider.googleBase.rawValue)
                guard syncReports[account.id]?.generation == id else { return }
                syncReports[account.id]?.drive = outcomes.first?.status == .ok ? .imported : .retry
                lastRefreshAt = Date()
                reloadSnapshot()
            }
        }

        guard !sources.isEmpty, ingestServerPort > 0 else { return }
        localIngestServer.beginJob(id: id, accountID: account.id, email: account.email, sources: sources)
        Task {
            while syncReports[account.id]?.generation == id, let job = localIngestServer.job(id) {
                var updated = syncReports[account.id]?.pages ?? [:]
                updated.merge(job.statuses) { _, new in new }
                if updated != syncReports[account.id]?.pages { syncReports[account.id]?.pages = updated }
                if job.finished { break }
                try? await Task.sleep(for: .seconds(2))
            }
            localIngestServer.cancelJob(id)
        }
    }

    func openSmartImport(for accountID: String? = nil) {
        smartImportAccountID = accountID ?? selectedAccountID ?? snapshot.accountRows.first?.id
        showingSmartImportSheet = true
    }

    func commitBrowserIngestion(_ payload: BrowserPageSnapshotPayload, targetAccountID: String) {
        do {
            let result = try ingestionService.ingest(
                payload,
                explicitTargetAccountID: targetAccountID,
                postDistributedNotification: false
            )
            Task {
                _ = try? await alertEngine.evaluateAllRules()
                reloadSnapshot()
            }
            showToast(result.summaryText)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func revealExtensionFolderInFinder() {
        let candidates = [
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("browser-extension"),
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/browser-extension"),
        ]
        if let dir = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: dir.path)
        } else {
            errorMessage = "未找到 browser-extension 目录。"
        }
    }
}
