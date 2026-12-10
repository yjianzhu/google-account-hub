import AppKit
import Foundation
import GoogleAccountHubCore
import SwiftUI

struct SmartImportSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var targetAccountID: String
    @State private var pageTypeHint: IngestPageType = .auto
    @State private var rawText: String = ""
    @State private var parsedPreview: BrowserPageSnapshotPayload?
    @State private var parseNotice: String?

    init(initialAccountID: String?) {
        _targetAccountID = State(initialValue: initialAccountID ?? "")
    }

    private var selectedAccount: AccountRecord? {
        appState.snapshot.accountRows.first(where: { $0.id == targetAccountID })?.account
    }

    private var emailMismatchWarning: String? {
        guard let detected = parsedPreview?.detectedEmail?.lowercased(),
              let targetEmail = selectedAccount?.email.lowercased(),
              !detected.isEmpty, !targetEmail.isEmpty,
              detected != targetEmail
        else { return nil }
        return "注意：剪贴板页面识别到的邮箱为 \(detected)，与当前目标账号（\(targetEmail)）不同！请确认没有复制错标签页。"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("采集订阅、家庭组与精确存储分项")
                        .font(.title3.weight(.bold))
                    Text("打开官方页后可用 Chrome 扩展一键同步，或直接 ⌘A ⌘C 复制页面内容粘贴解析。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
            }

            // Step 1: Select account + 1-click official page launchers
            HubCard(padding: 14, cornerRadius: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("1. 选择账号并打开官方页面")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Picker("目标账号", selection: $targetAccountID) {
                            ForEach(appState.snapshot.accountRows) { row in
                                Text("\(row.account.displayName) (\(row.account.email))").tag(row.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 280)
                    }

                    HStack(spacing: 8) {
                        portalLaunchButton(.payments, title: "Payments 订阅与地区", icon: "creditcard")
                        portalLaunchButton(.families, title: "Google Families 家庭组", icon: "person.3")
                        portalLaunchButton(.googleOneStorage, title: "Google One 存储分项", icon: "externaldrive")
                        portalLaunchButton(.playSubscriptions, title: "Play 订阅", icon: "bag")
                    }
                }
            }

            // Step 2: Paste from clipboard & parse
            HubCard(padding: 14, cornerRadius: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("2. 粘贴页面文本智能解析（支持任意浏览器）")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Picker("页面类型", selection: $pageTypeHint) {
                            ForEach(IngestPageType.allCases, id: \.self) { t in
                                Text(t.displayTitle).tag(t)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)

                        Button {
                            pasteFromClipboardAndParse()
                        } label: {
                            Label("读取剪贴板并解析", systemImage: "doc.on.clipboard")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    TextEditor(text: $rawText)
                        .font(.caption.monospaced())
                        .frame(height: 92)
                        .padding(6)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
                        .onChange(of: rawText) { _, newValue in
                            if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                runParse(newValue)
                            } else {
                                parsedPreview = nil
                                parseNotice = nil
                            }
                        }
                }
            }

            // Step 3: Live preview of parsed entities
            if let warning = emailMismatchWarning {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(warning)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.red)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            }

            if let preview = parsedPreview, preview.hasExtractableData {
                previewCard(preview)
            } else if let notice = parseNotice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            HStack {
                Button("安装 Chrome 一键同步扩展…") {
                    dismiss()
                    appState.showingSettingsSheet = true
                }
                .buttonStyle(.link)
                .font(.caption)

                Spacer()

                Button("取消") { dismiss() }
                Button("确认写入到本地 Hub") {
                    guard let preview = parsedPreview, !targetAccountID.isEmpty else { return }
                    appState.commitBrowserIngestion(preview, targetAccountID: targetAccountID)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(parsedPreview?.hasExtractableData != true || targetAccountID.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 720, height: 610)
        .onAppear {
            if targetAccountID.isEmpty {
                targetAccountID = appState.selectedAccountID ?? appState.snapshot.accountRows.first?.id ?? ""
            }
        }
    }

    private func portalLaunchButton(_ portal: GooglePortal, title: String, icon: String) -> some View {
        Button {
            appState.openOfficialPortal(portal, email: selectedAccount?.email)
        } label: {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func pasteFromClipboardAndParse() {
        guard let str = NSPasteboard.general.string(forType: .string), !str.isEmpty else {
            parseNotice = "剪贴板为空，请先在浏览器打开的官方页按 ⌘A → ⌘C 复制内容。"
            return
        }
        rawText = str
        runParse(str)
    }

    private func runParse(_ text: String) {
        let parsed = GooglePageTextParser.parse(
            rawText: text,
            pageTypeHint: pageTypeHint,
            source: "clipboard_parse"
        )
        parsedPreview = parsed
        if !parsed.hasExtractableData {
            parseNotice = "未识别出订阅价格、付款地区、家庭成员邮箱或 Google One 存储分项，可尝试切换上方「页面类型」或确认已全选页面正文。"
        } else {
            parseNotice = nil
        }
    }

    private func previewCard(_ p: BrowserPageSnapshotPayload) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("解析预览（\(p.pageType.displayTitle)）", systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                    Spacer()
                    if let email = p.detectedEmail {
                        Text("识别邮箱：\(email)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                if let country = p.paymentsCountry {
                    Text("• 付款资料地区：\(country)")
                        .font(.caption)
                }
                if let playCountry = p.playCountry {
                    Text("• Google Play 地区：\(playCountry)")
                        .font(.caption)
                }

                if !p.subscriptions.isEmpty {
                    Text("• 识别到 \(p.subscriptions.count) 项订阅：")
                        .font(.caption.weight(.semibold))
                    ForEach(p.subscriptions) { sub in
                        HStack {
                            Text("  - \(sub.product) \(sub.planName)")
                            Spacer()
                            Text("\(CurrencyFormatter.format(minorAmount: sub.regularAmountMinor, currency: sub.currency)) / \(sub.billingCycle.displayTitle)")
                                .monospacedDigit()
                            if let renew = sub.renewalAt {
                                Text("续费 \(DateDisplay.shortDate(renew))")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.caption)
                    }
                }

                if !p.familyMembers.isEmpty {
                    Text("• 识别到 \(p.familyMembers.count) 名家庭组成员：")
                        .font(.caption.weight(.semibold))
                    ForEach(p.familyMembers) { m in
                        HStack {
                            Text("  - \(m.name.isEmpty ? m.email : "\(m.name) (\(m.email))")")
                            Spacer()
                            Text(m.role == "manager" ? "管理员" : (m.role == "invited" ? "已邀请" : "成员"))
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                }

                if let bd = p.storageBreakdown {
                    Text("• 识别到 Google One 精确存储分项：")
                        .font(.caption.weight(.semibold))
                    HStack(spacing: 14) {
                        if let d = bd.driveBytes { Text("Drive: \(ByteFormatter.formatGoogleOne(d))") }
                        if let g = bd.gmailBytes { Text("Gmail: \(ByteFormatter.formatGoogleOne(g))") }
                        if let ph = bd.photosBytes { Text("相册: \(ByteFormatter.formatGoogleOne(ph))") }
                    }
                    .font(.caption.monospacedDigit())
                    .padding(.leading, 8)
                }
            }
            .padding(12)
        }
        .frame(maxHeight: 170)
        .background(Color.green.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.green.opacity(0.28), lineWidth: 1))
    }
}
