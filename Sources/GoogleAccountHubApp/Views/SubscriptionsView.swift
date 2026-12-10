import Foundation
import GoogleAccountHubCore
import SwiftUI

struct SubscriptionsView: View {
    @Environment(AppState.self) private var appState
    @State private var editingSubscription: SubscriptionRecord?
    @State private var showingEditor = false

    private var accountLookup: [String: AccountRecord] {
        Dictionary(uniqueKeysWithValues: appState.snapshot.accountRows.map { ($0.id, $0.account) })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !appState.snapshot.summary.currencyMonthlyTotals.isEmpty {
                    HStack(spacing: 12) {
                        ForEach(appState.snapshot.summary.currencyMonthlyTotals) { item in
                            MetricTile(
                                title: "月度支出（\(item.currency)）",
                                value: item.formattedMonthly,
                                subtitle: "\(item.activeSubscriptionCount) 项生效中 · 原币种统计",
                                icon: "creditcard.fill",
                                tint: .indigo
                            )
                            .frame(maxWidth: 260)
                        }
                        Spacer()
                    }
                }

                if appState.snapshot.subscriptions.isEmpty {
                    ContentUnavailableView {
                        Label("暂无订阅记录", systemImage: "creditcard")
                    } description: {
                        Text("按原币种记录套餐、优惠到期日与下次续费日期。")
                    } actions: {
                        Button("新增订阅") {
                            editingSubscription = nil
                            showingEditor = true
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(appState.snapshot.accountRows.isEmpty)
                    }
                    .padding(.vertical, 60)
                } else {
                    HubCard(padding: 6) {
                        VStack(spacing: 2) {
                            ForEach(Array(appState.snapshot.subscriptions.enumerated()), id: \.element.id) { idx, sub in
                                subscriptionRow(sub)
                                if idx < appState.snapshot.subscriptions.count - 1 {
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
        .navigationTitle("订阅")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    ForEach(appState.snapshot.accountRows.filter { !$0.account.isDemo }) { row in
                        Button("同步 \(row.account.displayName)") {
                            appState.startOneClickBrowserSync(for: row.id)
                        }
                    }
                    Divider()
                    Button("免扩展剪贴板粘贴解析…") {
                        appState.openSmartImport()
                    }
                } label: {
                    Label("一键同步订阅", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(appState.snapshot.accountRows.isEmpty)

                Button {
                    editingSubscription = nil
                    showingEditor = true
                } label: {
                    Label("新增订阅", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(appState.snapshot.accountRows.isEmpty)
            }
        }
        .sheet(isPresented: $showingEditor) {
            SubscriptionEditorSheet(
                accounts: appState.snapshot.accountRows.map(\.account),
                existing: editingSubscription
            )
        }
    }

    private func subscriptionRow(_ sub: SubscriptionRecord) -> some View {
        let payer = accountLookup[sub.payerAccountID]
        let hasActivePromo = sub.promoAmountMinor != nil && (sub.promoEndsAt.map { $0 > Date() } ?? false)

        return HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.indigo.opacity(0.14))
                    .frame(width: 36, height: 36)
                Image(systemName: "creditcard.fill")
                    .foregroundStyle(.indigo)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(sub.product)
                        .font(.subheadline.weight(.semibold))
                    if !sub.planName.isEmpty {
                        Text(sub.planName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(sub.channel)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                HStack(spacing: 10) {
                    Text(payer?.displayName ?? "未知账号")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let renewal = sub.renewalAt {
                        Text("续费 \(DateDisplay.shortDate(renewal))（\(DateDisplay.daysUntil(renewal) ?? "")）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if hasActivePromo, let promoEnd = sub.promoEndsAt {
                        Text("优惠至 \(DateDisplay.shortDate(promoEnd))")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(CurrencyFormatter.format(minorAmount: sub.effectiveAmountMinor(), currency: sub.currency)) / \(sub.billingCycle.displayTitle)")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                if hasActivePromo {
                    Text(CurrencyFormatter.format(minorAmount: sub.regularAmountMinor, currency: sub.currency))
                        .font(.caption2.monospacedDigit())
                        .strikethrough()
                        .foregroundStyle(.tertiary)
                }
            }

            HStack(spacing: 6) {
                if let email = payer?.email, !email.isEmpty {
                    Button {
                        appState.openOfficialPortal(.payments, email: email)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .buttonStyle(.borderless)
                    .help("打开 Payments 核对")
                }
                Button {
                    editingSubscription = sub
                    showingEditor = true
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.borderless)
                Button(role: .destructive) {
                    appState.deleteSubscription(sub.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

private struct SubscriptionEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let accounts: [AccountRecord]
    let existing: SubscriptionRecord?

    @State private var payerAccountID: String = ""
    @State private var product = "Google One"
    @State private var planName = "2 TB"
    @State private var channel = "Google"
    @State private var billingCycle: BillingCycle = .monthly
    @State private var currency = "USD"
    @State private var regularPriceText = "19.99"
    @State private var hasPromo = false
    @State private var promoPriceText = ""
    @State private var promoEndsAt = Date().addingTimeInterval(86_400 * 30)
    @State private var hasRenewalDate = true
    @State private var renewalAt = Date().addingTimeInterval(86_400 * 30)
    @State private var status = "active"
    @State private var notes = ""

    private let commonCurrencies = ["USD", "JPY", "CNY", "HKD", "TWD", "EUR", "GBP", "TRY"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "新增订阅" : "编辑订阅")
                .font(.title3.weight(.semibold))
            Form {
                Picker("付款账号", selection: $payerAccountID) {
                    ForEach(accounts) { acc in
                        Text("\(acc.displayName) (\(acc.email))").tag(acc.id)
                    }
                }
                TextField("产品", text: $product)
                TextField("套餐", text: $planName)
                TextField("渠道", text: $channel)
                Picker("周期", selection: $billingCycle) {
                    ForEach(BillingCycle.allCases, id: \.self) { cycle in
                        Text(cycle.displayTitle).tag(cycle)
                    }
                }
                HStack {
                    Picker("原币种", selection: $currency) {
                        ForEach(commonCurrencies, id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                    TextField("常规价", text: $regularPriceText)
                }
                Toggle("优惠期价格", isOn: $hasPromo)
                if hasPromo {
                    TextField("优惠价", text: $promoPriceText)
                    DatePicker("优惠结束日", selection: $promoEndsAt, displayedComponents: .date)
                }
                Toggle("下次续费日提醒", isOn: $hasRenewalDate)
                if hasRenewalDate {
                    DatePicker("下次续费日", selection: $renewalAt, displayedComponents: .date)
                }
                TextField("备注", text: $notes)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    guard let regularMinor = CurrencyFormatter.parseMinorAmount(majorString: regularPriceText, currency: currency) else { return }
                    let promoMinor = hasPromo ? CurrencyFormatter.parseMinorAmount(majorString: promoPriceText, currency: currency) : nil
                    appState.saveSubscription(SubscriptionRecord(
                        id: existing?.id ?? UUID().uuidString,
                        payerAccountID: payerAccountID,
                        product: product.trimmingCharacters(in: .whitespacesAndNewlines),
                        planName: planName.trimmingCharacters(in: .whitespacesAndNewlines),
                        channel: channel.trimmingCharacters(in: .whitespacesAndNewlines),
                        billingCycle: billingCycle,
                        regularAmountMinor: regularMinor,
                        promoAmountMinor: promoMinor,
                        promoEndsAt: hasPromo ? promoEndsAt : nil,
                        currency: currency,
                        renewalAt: hasRenewalDate ? renewalAt : nil,
                        status: status,
                        source: "manual",
                        notes: notes
                    ))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    payerAccountID.isEmpty
                        || product.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || CurrencyFormatter.parseMinorAmount(majorString: regularPriceText, currency: currency) == nil
                )
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            if let existing {
                payerAccountID = existing.payerAccountID
                product = existing.product
                planName = existing.planName
                channel = existing.channel
                billingCycle = existing.billingCycle
                currency = existing.currency
                regularPriceText = CurrencyFormatter.majorInputString(minorAmount: existing.regularAmountMinor, currency: existing.currency)
                if let p = existing.promoAmountMinor {
                    hasPromo = true
                    promoPriceText = CurrencyFormatter.majorInputString(minorAmount: p, currency: existing.currency)
                }
                if let pe = existing.promoEndsAt { promoEndsAt = pe }
                hasRenewalDate = existing.renewalAt != nil
                if let r = existing.renewalAt { renewalAt = r }
                status = existing.status
                notes = existing.notes
            } else {
                payerAccountID = accounts.first?.id ?? ""
            }
        }
    }
}
