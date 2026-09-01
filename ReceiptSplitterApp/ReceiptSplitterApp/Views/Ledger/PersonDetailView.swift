import SwiftUI
import ReceiptSplitterCore

struct PersonDetailView: View {
    let person: Person
    let viewModel: LedgerViewModel
    @State private var showSettlement = false
    @State private var showCurrencySelection = false
    @State private var selectedActivityCurrency: Currency = .usd
    @State private var selectedSettlementCurrency: Currency = .usd
    @State private var pendingDeleteSettlementId: UUID?
    @State private var exportedFile: PersonExportFile?
    @State private var exportErrorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                personHeader
                balancesCard
                activitySection
            }
            .padding(24)
        }
        .glassTabBarClearance()
        .appScreenBackground()
        .navigationTitle(person.name)
        .sensoryFeedback(.success, trigger: viewModel.settlements.count)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    exportPerson()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("导出该成员账单")

                Button("结清") {
                    startSettlement()
                }
                .disabled(usdMinor == 0 && rmbMinor == 0)
            }
        }
        .confirmationDialog("选择结清币种", isPresented: $showCurrencySelection, titleVisibility: .visible) {
            if usdMinor != 0 {
                Button("USD") {
                    presentSettlement(currency: .usd)
                }
            }
            if rmbMinor != 0 {
                Button("RMB") {
                    presentSettlement(currency: .rmb)
                }
            }
        }
        .sheet(isPresented: $showSettlement) {
            SettlementSheet(
                viewModel: SettlementViewModel(
                    currency: selectedSettlementCurrency,
                    maxAmountMinor: settlementMaxAmountMinor(for: selectedSettlementCurrency)
                ) { amountMinor in
                    withAnimation(.snappy(duration: 0.3)) {
                        _ = viewModel.recordSettlement(person: person, currency: selectedSettlementCurrency, amountMinor: amountMinor)
                    }
                }
            )
        }
        .confirmationDialog("删除这条结清记录？", isPresented: settlementDeleteBinding, titleVisibility: .visible) {
            Button("删除结清", role: .destructive) {
                if let id = pendingDeleteSettlementId {
                    withAnimation(.snappy(duration: 0.3)) { _ = viewModel.deleteSettlement(id: id) }
                }
                pendingDeleteSettlementId = nil
            }
            Button("取消", role: .cancel) { pendingDeleteSettlementId = nil }
        } message: {
            Text("删除后这笔结清会撤销，余额相应恢复。")
        }
        .sheet(item: $exportedFile) { file in
            ActivityShareSheet(activityItems: [file.url])
        }
        .alert("导出失败", isPresented: exportErrorBinding) {
            Button("好", role: .cancel) { exportErrorMessage = nil }
        } message: {
            Text(exportErrorMessage ?? "无法生成 Excel 文件")
        }
    }

    private func exportPerson() {
        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SplitSlipExports", isDirectory: true)
            let url = try LedgerExcelExporter.writePersonWorkbook(from: viewModel, person: person, to: directory)
            exportedFile = PersonExportFile(url: url)
        } catch {
            exportErrorMessage = "无法生成 \(person.name) 的账单，请稍后再试"
        }
    }

    private var exportErrorBinding: Binding<Bool> {
        Binding(
            get: { exportErrorMessage != nil },
            set: { isPresented in
                if !isPresented { exportErrorMessage = nil }
            }
        )
    }

    private var settlementDeleteBinding: Binding<Bool> {
        Binding(
            get: { pendingDeleteSettlementId != nil },
            set: { isPresented in
                if !isPresented { pendingDeleteSettlementId = nil }
            }
        )
    }

    private var personHeader: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(Color(hex: person.themeColorHex))
                .frame(width: 62, height: 62)
                .overlay {
                    Text(String(person.name.prefix(1)))
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                }
            VStack(alignment: .leading, spacing: 6) {
                Text(person.name)
                    .font(.largeTitle.weight(.bold))
                Text("单独账页")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
            }
            Spacer()
        }
    }

    private var balancesCard: some View {
        VStack(spacing: 14) {
            balanceRow(currency: .usd, amountMinor: usdMinor)
            Divider().overlay(AppTheme.line)
            balanceRow(currency: .rmb, amountMinor: rmbMinor)
        }
        .appCard(cornerRadius: 24, padding: 18)
    }

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 同设置页：货币胶囊在无障碍字号下要 350pt 开外，和标题并排会顶穿整页。
            AdaptiveHStack(alignment: .center) {
                Text("明细")
                    .font(.title3.weight(.bold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                CurrencySegmentedControl(selection: $selectedActivityCurrency)
            }

            if filteredActivities.isEmpty {
                detailsEmptyState
            } else {
                ForEach(filteredActivities) { activity in
                    ActivityRowView(
                        activity: activity,
                        breakdown: activity.kind == .receipt
                            ? viewModel.receiptBreakdown(receiptId: activity.id, person: person)
                            : nil,
                        onDelete: activity.kind == .settlement
                            ? { pendingDeleteSettlementId = activity.id }
                            : nil
                    )
                }
            }
        }
    }

    private var filteredActivities: [LedgerActivity] {
        viewModel.activities(for: person).filter { $0.currency == selectedActivityCurrency }
    }

    private func balanceRow(currency: Currency, amountMinor: Int) -> some View {
        HStack {
            Text(currency.rawValue)
                .font(.headline)
            Spacer()
            Text(displayAmount(amountMinor, currency: currency))
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(AppTheme.amountColor(minorUnits: amountMinor))
        }
    }

    private var detailsEmptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.title2)
                .foregroundStyle(AppTheme.primary)
            Text("暂无明细")
                .font(.headline)
            Text("该币种下还没有账单或结清记录")
                .font(.subheadline)
                .foregroundStyle(AppTheme.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .appCard(cornerRadius: 24, padding: 24)
    }

    private func displayAmount(_ amountMinor: Int, currency: Currency) -> String {
        AmountFormatter.signed(amountMinor, currency: currency)
    }

    private func startSettlement() {
        switch (hasUSDBalance, hasRMBBalance) {
        case (true, true):
            showCurrencySelection = true
        case (true, false):
            presentSettlement(currency: .usd)
        case (false, true):
            presentSettlement(currency: .rmb)
        case (false, false):
            break
        }
    }

    private func presentSettlement(currency: Currency) {
        selectedSettlementCurrency = currency
        showSettlement = true
    }

    private func settlementMaxAmountMinor(for currency: Currency) -> Int {
        SettlementViewModel.absoluteMinorUnits(currency == .usd ? usdMinor : rmbMinor)
    }

    private var usdMinor: Int {
        viewModel.balances[person.id]?.usd ?? 0
    }

    private var rmbMinor: Int {
        viewModel.balances[person.id]?.rmb ?? 0
    }

    private var hasUSDBalance: Bool {
        usdMinor != 0
    }

    private var hasRMBBalance: Bool {
        rmbMinor != 0
    }

}

private struct PersonExportFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// A single row in a person's activity list. Receipt rows with itemized data can
/// be tapped to expand an inline breakdown of who was assigned what; settlement
/// rows (and receipts with no items) are static.
private struct ActivityRowView: View {
    let activity: LedgerActivity
    let breakdown: ReceiptBreakdownDisplay?
    var onDelete: (() -> Void)?
    @State private var expanded = false

    private var canExpand: Bool {
        guard let breakdown else { return false }
        return !breakdown.lineItems.isEmpty
    }

    var body: some View {
        let card = VStack(alignment: .leading, spacing: 0) {
            headerRow
                .contentShape(Rectangle())
                .onTapGesture {
                    guard canExpand else { return }
                    withAnimation(.snappy(duration: 0.25)) { expanded.toggle() }
                }

            if expanded, let breakdown {
                breakdownDetail(breakdown)
            }
        }
        .appCard(cornerRadius: 18, padding: 16)

        if let onDelete {
            card.contextMenu {
                Button(role: .destructive, action: onDelete) {
                    Label("删除结清记录", systemImage: "trash")
                }
            }
        } else {
            card
        }
    }

    private var headerRow: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(activity.kind == .receipt ? AppTheme.chipTint : AppTheme.surfaceTint)
                    .frame(width: 42, height: 42)
                Image(systemName: activity.kind == .receipt ? "doc.text" : "arrow.left.arrow.right")
                    .foregroundStyle(AppTheme.primary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(activity.title)
                    .font(.headline)
                Text("\(activity.subtitle) · \(Self.dateFormatter.string(from: activity.date))")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text(displayAmount(activity.amountMinor, currency: activity.currency))
                    .font(.headline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.amountColor(minorUnits: activity.amountMinor))
                if canExpand {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(AppTheme.quiet)
                }
            }
        }
    }

    private func breakdownDetail(_ breakdown: ReceiptBreakdownDisplay) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
                .overlay(AppTheme.line)
                .padding(.vertical, 10)

            Text("\(breakdown.owingPersonName) 在这单分得")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.muted)

            ForEach(breakdown.lineItems, id: \.itemId) { line in
                HStack(spacing: 10) {
                    Text(line.name)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.ink)
                    Spacer()
                    Text(Money(minorUnits: line.amountMinor, currency: breakdown.currency).displayString)
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.ink)
                }
            }

            if breakdown.adjustmentMinor != 0 {
                HStack(spacing: 10) {
                    Text("税 / 小费 / 折扣分摊")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.muted)
                    Spacer()
                    Text(Money(minorUnits: breakdown.adjustmentMinor, currency: breakdown.currency).displayString)
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.muted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func displayAmount(_ amountMinor: Int, currency: Currency) -> String {
        AmountFormatter.signed(amountMinor, currency: currency)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "zh_Hans_US")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}
