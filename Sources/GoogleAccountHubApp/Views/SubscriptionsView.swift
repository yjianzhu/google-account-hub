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
                currencySummaryRow

                if appState.snapshot.subscriptions.isEmpty {
                    ContentUnavailableView(
                        "尚未录入订阅记录",
                        systemImage: "creditcard",
                        description: Text("消费级 Google 订阅暂无统一公开 API，支持按原币种手工录入套餐、优惠结束日与下次续费提醒。")
                    )
                    .frame(maxWidth: .infinity)
                    .padding(40)
                } else {
                    VStack(spacing: 10) {
                        ForEach(appState.snapshot.subscriptions) { sub in
                            subscriptionCard(sub)
                        }
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle("订阅与付款")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    editingSubscription = nil
                    showingEditor = true
                } label: {
                    Label("新增订阅", systemImage: "plus")
                }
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

    private var currencySummaryRow: some View {
        HStack(spacing: 12) {
            KPICard(title: "按原币种汇总固定月度折算（不做汇率合并）", systemImage: "banknote", accent: .indigo) {
                if appState.snapshot.summary.currencyMonthlyTotals.isEmpty {
                    Text("暂无活跃订阅")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 20) {
                        ForEach(appState.snapshot.summary.currencyMonthlyTotals) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(item.formattedMonthly) / 月")
                                    .font(.title3.weight(.bold).monospacedDigit())
                                Text("\(item.activeSubscriptionCount) 项活跃（原币种 \(item.currency)）")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func subscriptionCard(_ sub: SubscriptionRecord) -> some View {
        let payer = accountLookup[sub.payerAccountID]
        let hasActivePromo = sub.promoAmountMinor != nil && (sub.promoEndsAt.map { $0 > Date() } ?? false)

        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(sub.product)
                        .font(.headline)
                    if !sub.planName.isEmpty {
                        Text(sub.planName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text(sub.channel)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                }

                HStack(spacing: 12) {
                    Label("付款人：\(payer?.displayName ?? "未知账号")", systemImage: "person.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let renewal = sub.renewalAt {
                        Label("下次续费：\(DateDisplay.shortDate(renewal))（\(DateDisplay.daysUntil(renewal) ?? "")）", systemImage: "calendar")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if hasActivePromo, let promoEnd = sub.promoEndsAt {
                        Label("优惠截止：\(DateDisplay.shortDate(promoEnd))", systemImage: "tag.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                if !sub.notes.isEmpty {
                    Text(sub.notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(CurrencyFormatter.format(minorAmount: sub.effectiveAmountMinor(), currency: sub.currency)) / \(sub.billingCycle.displayTitle)")
                    .font(.headline.monospacedDigit())
                if hasActivePromo {
                    Text("原价 \(CurrencyFormatter.format(minorAmount: sub.regularAmountMinor, currency: sub.currency))")
                        .font(.caption.monospacedDigit())
                        .strikethrough()
                        .foregroundStyle(.secondary)
                }
                if sub.billingCycle == .yearly, let monthly = sub.monthlyEquivalentMinor() {
                    Text("月均折算 \(CurrencyFormatter.format(minorAmount: monthly, currency: sub.currency))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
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
                    .help("用该付款账号打开 Google Payments 核对")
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
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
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
            Text(existing == nil ? "新增订阅记录" : "编辑订阅记录")
                .font(.title3.weight(.semibold))

            Form {
                Picker("付款账号", selection: $payerAccountID) {
                    ForEach(accounts) { acc in
                        Text("\(acc.displayName) (\(acc.email))").tag(acc.id)
                    }
                }
                TextField("产品名称（如 Google AI Pro / Ultra / YouTube Premium）", text: $product)
                TextField("套餐规格（如 2 TB / 20 TB / 家庭版）", text: $planName)
                TextField("扣款渠道（Google / Apple / 运营商）", text: $channel)
                Picker("付费周期", selection: $billingCycle) {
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
                    TextField("常规价（原币种）", text: $regularPriceText)
                }

                Toggle("包含优惠期价格", isOn: $hasPromo)
                if hasPromo {
                    TextField("优惠价（原币种）", text: $promoPriceText)
                    DatePicker("优惠结束日", selection: $promoEndsAt, displayedComponents: .date)
                }

                Toggle("设置下次续费日期（自动触发提前 7 天 / 1 天提醒）", isOn: $hasRenewalDate)
                if hasRenewalDate {
                    DatePicker("下次续费日", selection: $renewalAt, displayedComponents: .date)
                }

                Picker("状态", selection: $status) {
                    Text("生效中").tag("active")
                    Text("已取消").tag("cancelled")
                    Text("已暂停").tag("paused")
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
                    let record = SubscriptionRecord(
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
                    )
                    appState.saveSubscription(record)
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
        .frame(width: 520)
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
