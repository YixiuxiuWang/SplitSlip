import SwiftUI
import ReceiptSplitterCore

struct LedgerView: View {
    let viewModel: LedgerViewModel
    @State private var showAddPerson = false
    @State private var selectedCurrency: Currency = .usd
    @State private var exportedLedgerFile: LedgerExportFile?
    @State private var exportErrorMessage: String?
    @State private var isExporting = false
    @State private var showSettled = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    header
                    settlementCTA
                    peopleSection
                    recentSection
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 32)
            }
            .appScreenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showAddPerson) {
                AddPersonSheet { name, themeColorHex in
                    viewModel.addPerson(name: name, themeColorHex: themeColorHex) != nil
                }
            }
            .sheet(item: $exportedLedgerFile) { file in
                ActivityShareSheet(activityItems: [file.url])
            }
            .alert("导出失败", isPresented: exportErrorBinding) {
                Button("好", role: .cancel) {
                    exportErrorMessage = nil
                }
            } message: {
                Text(exportErrorMessage ?? "无法生成 Excel 文件")
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("未结账款")
                        .font(.largeTitle.weight(.bold))
                    Text("按人查看，两套账本互不抵消")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.muted)
                }
                Spacer()
                Button {
                    exportLedger()
                } label: {
                    Image(systemName: isExporting ? "hourglass" : "square.and.arrow.up")
                        .font(.title3.weight(.semibold))
                        .frame(width: 48, height: 48)
                        .background(AppTheme.surfaceTint)
                        .foregroundStyle(AppTheme.ink)
                        .clipShape(Circle())
                        .overlay {
                            Circle().stroke(AppTheme.line, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .disabled(isExporting)
                .accessibilityLabel("导出 Excel")

                Button {
                    showAddPerson = true
                } label: {
                    Image(systemName: "plus")
                        .font(.title3.weight(.semibold))
                        .frame(width: 48, height: 48)
                        .background(AppTheme.primary)
                        .foregroundStyle(.white)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加成员")
            }
            CurrencySegmentedControl(selection: $selectedCurrency)
        }
    }

    private var exportErrorBinding: Binding<Bool> {
        Binding(
            get: { exportErrorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    exportErrorMessage = nil
                }
            }
        )
    }

    private func exportLedger() {
        isExporting = true
        defer { isExporting = false }

        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SplitSlipExports", isDirectory: true)
            let url = try LedgerExcelExporter.writeWorkbook(from: viewModel, to: directory)
            exportedLedgerFile = LedgerExportFile(url: url)
        } catch {
            exportErrorMessage = "无法生成 Excel 文件，请稍后再试"
        }
    }

    @ViewBuilder
    private var settlementCTA: some View {
        if !viewModel.outstandingPeople.isEmpty {
            NavigationLink {
                SettlementOverviewView(viewModel: viewModel)
            } label: {
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(AppTheme.chipTint)
                            .frame(width: 42, height: 42)
                        Image(systemName: "arrow.left.arrow.right")
                            .foregroundStyle(AppTheme.primary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("结算总览")
                            .font(.headline)
                        Text("\(viewModel.outstandingPeople.count) 人待结清")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppTheme.quiet)
                }
                .appCard(cornerRadius: 20, padding: 16)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var peopleSection: some View {
        if viewModel.people.isEmpty {
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(AppTheme.chipTint)
                        .frame(width: 56, height: 56)
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.title2)
                        .foregroundStyle(AppTheme.primary)
                }
                Text("还没有成员")
                    .font(.headline)
                Text("点右上角的 + 添加成员，分账后这里会显示每个人的未结余额")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
                    .multilineTextAlignment(.center)
                Button("添加成员") {
                    showAddPerson = true
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(AppTheme.primary)
                .clipShape(Capsule())
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity)
            .appCard(cornerRadius: 24, padding: 24)
        } else {
            VStack(spacing: 14) {
                peopleList
                settledSection
            }
        }
    }

    private var peopleList: some View {
        let activePeople = viewModel.activePeople
        return LazyVStack(spacing: 14) {
            if activePeople.isEmpty {
                allSettledHint
            } else {
                ForEach(activePeople) { person in
                    personLink(person)
                }
            }
        }
    }

    @ViewBuilder
    private var settledSection: some View {
        if !viewModel.settledPeople.isEmpty {
            settledGroup(viewModel.settledPeople)
        }
    }

    private func settledGroup(_ settledPeople: [Person]) -> some View {
        LazyVStack(spacing: 14) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { showSettled.toggle() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(AppTheme.primary)
                    Text("已结清")
                        .font(.headline)
                        .foregroundStyle(AppTheme.ink)
                    Text("\(settledPeople.count)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.muted)
                        .monospacedDigit()
                    Spacer()
                    Image(systemName: showSettled ? "chevron.up" : "chevron.down")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.quiet)
                }
                .appCard(cornerRadius: 18, padding: 16)
            }
            .buttonStyle(.plain)

            if showSettled {
                ForEach(settledPeople) { person in
                    personLink(person)
                }
            }
        }
    }

    private func personLink(_ person: Person) -> some View {
        NavigationLink {
            PersonDetailView(person: person, viewModel: viewModel)
        } label: {
            PersonBalanceCard(
                person: person,
                usdMinor: viewModel.balances[person.id]?.usd ?? 0,
                rmbMinor: viewModel.balances[person.id]?.rmb ?? 0,
                selectedCurrency: selectedCurrency
            )
        }
        .buttonStyle(.plain)
    }

    private var allSettledHint: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark.circle")
                .foregroundStyle(AppTheme.primary)
            Text("目前没有未结清的账")
                .font(.subheadline)
                .foregroundStyle(AppTheme.muted)
            Spacer()
        }
        .appCard(cornerRadius: 20, padding: 16)
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最近账单")
                    .font(.title3.weight(.bold))
                Spacer()
                if !viewModel.receipts.isEmpty {
                    NavigationLink {
                        AllReceiptsView(viewModel: viewModel)
                    } label: {
                        HStack(spacing: 4) {
                            Text("全部 \(viewModel.receipts.count)")
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.primary)
                    }
                }
            }

            if viewModel.receipts.isEmpty {
                HStack(spacing: 14) {
                    Image(systemName: "doc.text")
                        .foregroundStyle(AppTheme.primary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("暂无账单记录")
                            .font(.headline)
                        Text("完成一次分账后会显示在这里")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.muted)
                    }
                    Spacer()
                }
                .appCard(cornerRadius: 20, padding: 16)
            } else {
                ForEach(viewModel.receipts(matching: "", currency: nil).prefix(6).map { $0 }) { receipt in
                    NavigationLink {
                        ReceiptDetailView(receipt: receipt, viewModel: viewModel)
                    } label: {
                        ReceiptRowLabel(receipt: receipt)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Shared row for a receipt in the recent list and the searchable all-receipts
/// list: merchant, receipt date (UTC, matching the printed date), and total.
private struct ReceiptRowLabel: View {
    let receipt: Receipt

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(AppTheme.chipTint)
                    .frame(width: 42, height: 42)
                Image(systemName: "doc.text")
                    .foregroundStyle(AppTheme.primary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(receipt.merchantName)
                    .font(.headline)
                Text(Self.receiptDateFormatter.string(from: receipt.date))
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
            }
            Spacer()
            Text(Money(minorUnits: receipt.rawTotalMinor, currency: receipt.currency).displayString)
                .font(.headline.weight(.semibold))
                .monospacedDigit()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(AppTheme.quiet)
        }
        .appCard(cornerRadius: 20, padding: 16)
    }

    // 收据日期按 UTC 午夜存储，展示也用 UTC，保证显示日期与小票上印的一致
    private static let receiptDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "zh_Hans_US")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}

/// Searchable, currency-filterable list of every receipt, newest first.
private struct AllReceiptsView: View {
    let viewModel: LedgerViewModel
    @State private var searchText = ""
    @State private var currencyFilter: CurrencyFilter = .all

    private enum CurrencyFilter: Hashable, CaseIterable {
        case all, usd, rmb

        var title: String {
            switch self {
            case .all: "全部"
            case .usd: "USD"
            case .rmb: "RMB"
            }
        }

        var currency: Currency? {
            switch self {
            case .all: nil
            case .usd: .usd
            case .rmb: .rmb
            }
        }
    }

    private var filteredReceipts: [Receipt] {
        viewModel.receipts(matching: searchText, currency: currencyFilter.currency)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Picker("币种", selection: $currencyFilter) {
                    ForEach(CurrencyFilter.allCases, id: \.self) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.segmented)

                if filteredReceipts.isEmpty {
                    ContentUnavailableView(
                        "没有匹配的账单",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text("换个商家名或币种再试试")
                    )
                    .padding(.top, 40)
                } else {
                    ForEach(filteredReceipts) { receipt in
                        NavigationLink {
                            ReceiptDetailView(receipt: receipt, viewModel: viewModel)
                        } label: {
                            ReceiptRowLabel(receipt: receipt)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .appScreenBackground()
        .navigationTitle("所有账单")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索商家")
    }
}

/// One-screen summary of every outstanding balance with a batch "全部结清".
private struct SettlementOverviewView: View {
    let viewModel: LedgerViewModel
    @State private var showSettleAllConfirm = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if viewModel.outstandingPeople.isEmpty {
                    ContentUnavailableView(
                        "没有待结清",
                        systemImage: "checkmark.seal",
                        description: Text("所有人的账都已结清")
                    )
                    .padding(.top, 60)
                } else {
                    totalsCard
                    ForEach(viewModel.outstandingPeople) { person in
                        NavigationLink {
                            PersonDetailView(person: person, viewModel: viewModel)
                        } label: {
                            outstandingRow(person)
                        }
                        .buttonStyle(.plain)
                    }
                    settleAllButton
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .appScreenBackground()
        .navigationTitle("结算总览")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("全部结清？", isPresented: $showSettleAllConfirm, titleVisibility: .visible) {
            Button("全部结清", role: .destructive) {
                withAnimation(.snappy(duration: 0.3)) { _ = viewModel.settleAllBalances() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会为每个人每个币种各记一笔全额结清，余额清零。")
        }
    }

    private var totalsCard: some View {
        VStack(spacing: 12) {
            ForEach(Currency.allCases, id: \.self) { currency in
                let totals = viewModel.outstandingTotal(for: currency)
                if totals.theyOweMe != 0 || totals.iOwe != 0 {
                    HStack(alignment: .firstTextBaseline) {
                        Text(currency.rawValue)
                            .font(.subheadline.weight(.bold))
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            if totals.theyOweMe != 0 {
                                Text("欠我 \(Money(minorUnits: totals.theyOweMe, currency: currency).displayString)")
                                    .foregroundStyle(AppTheme.primary)
                            }
                            if totals.iOwe != 0 {
                                Text("我欠 \(Money(minorUnits: totals.iOwe, currency: currency).displayString)")
                                    .foregroundStyle(AppTheme.negative)
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    }
                }
            }
        }
        .appCard(cornerRadius: 24, padding: 18)
    }

    private func outstandingRow(_ person: Person) -> some View {
        let totals = viewModel.balances[person.id] ?? .zero
        return HStack(spacing: 14) {
            Circle()
                .fill(Color(hex: person.themeColorHex))
                .frame(width: 46, height: 46)
                .overlay {
                    Text(String(person.name.prefix(1)))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                }
            Text(person.name)
                .font(.headline)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if totals.usd != 0 { signedAmount(totals.usd, currency: .usd) }
                if totals.rmb != 0 { signedAmount(totals.rmb, currency: .rmb) }
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(AppTheme.quiet)
        }
        .appCard(cornerRadius: 20, padding: 16)
    }

    private func signedAmount(_ minorUnits: Int, currency: Currency) -> some View {
        let money = Money(minorUnits: abs(minorUnits), currency: currency).displayString
        let prefix = minorUnits > 0 ? "+" : (minorUnits < 0 ? "-" : "")
        return Text("\(currency.rawValue) \(prefix)\(money)")
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(AppTheme.amountColor(minorUnits: minorUnits))
    }

    private var settleAllButton: some View {
        Button {
            showSettleAllConfirm = true
        } label: {
            Label("全部结清", systemImage: "checkmark.circle.fill")
                .font(.headline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(AppTheme.primary)
                .foregroundStyle(.white)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }
}

private struct LedgerExportFile: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ReceiptDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let receiptId: UUID
    let viewModel: LedgerViewModel

    @State private var showEditSplit = false
    @State private var showEditReceipt = false
    @State private var showDeleteConfirmation = false

    init(receipt: Receipt, viewModel: LedgerViewModel) {
        self.receiptId = receipt.id
        self.viewModel = viewModel
    }

    var body: some View {
        Group {
            if let receipt {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header(for: receipt)
                        summarySection(for: receipt)
                        itemsSection
                    }
                    .padding(24)
                }
            } else {
                ContentUnavailableView("账单已删除", systemImage: "trash", description: Text("这张账单已经不在当前账本中"))
            }
        }
        .appScreenBackground()
        .navigationTitle("账单详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showEditReceipt = true
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .disabled(receipt == nil)
                .accessibilityLabel("编辑账单内容")

                Button {
                    showEditSplit = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .disabled(receipt == nil)
                .accessibilityLabel("编辑分账")

                Button(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    Image(systemName: "trash")
                }
                .disabled(receipt == nil)
                .accessibilityLabel("删除账单")
            }
        }
        .navigationDestination(isPresented: $showEditReceipt) {
            if let receipt {
                ReceiptReviewView(
                    viewModel: ReceiptReviewViewModel(receipt: receipt, items: receiptItems),
                    ledgerViewModel: viewModel,
                    source: receipt.source,
                    existingReceipt: receipt,
                    existingItems: receiptItems,
                    existingShares: sharesForReceipt
                ) {
                    showEditReceipt = false
                }
            }
        }
        .navigationDestination(isPresented: $showEditSplit) {
            if let receipt {
                SplitMatrixView(
                    viewModel: SplitMatrixViewModel(
                        receipt: receipt,
                        allItems: viewModel.receiptItems,
                        allShares: viewModel.itemShares,
                        people: [viewModel.selfPerson] + viewModel.people
                    ),
                    ledgerViewModel: viewModel
                ) {
                    showEditSplit = false
                }
            }
        }
        .confirmationDialog("删除这张账单？", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
            Button("删除账单", role: .destructive) {
                if viewModel.deleteReceipt(id: receiptId) {
                    dismiss()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后会移除对应项目和分账记录，并重新计算余额。")
        }
    }

    private var receipt: Receipt? {
        viewModel.receipts.first { $0.id == receiptId }
    }

    private var receiptItems: [ReceiptItem] {
        viewModel.receiptItems.filter { $0.receiptId == receiptId }
    }

    private var sharesByItemId: [UUID: [ItemShare]] {
        Dictionary(grouping: viewModel.itemShares, by: \.receiptItemId)
    }

    private var sharesForReceipt: [ItemShare] {
        let itemIds = Set(receiptItems.map(\.id))
        return viewModel.itemShares.filter { itemIds.contains($0.receiptItemId) }
    }

    private func header(for receipt: Receipt) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(receipt.merchantName)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(AppTheme.ink)
            Text("\(Self.dateFormatter.string(from: receipt.date)) · \(payerText(for: receipt))")
                .font(.subheadline)
                .foregroundStyle(AppTheme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func summarySection(for receipt: Receipt) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("汇总")
                .font(.title3.weight(.bold))
            amountRow(title: "总额", amountMinor: receipt.rawTotalMinor, currency: receipt.currency, emphasized: true)
            if receipt.taxMinor != 0 {
                amountRow(title: "税费", amountMinor: receipt.taxMinor, currency: receipt.currency)
            }
            if receipt.tipMinor != 0 {
                amountRow(title: "小费/费用", amountMinor: receipt.tipMinor, currency: receipt.currency)
            }
            if receipt.discountMinor != 0 {
                amountRow(title: "优惠", amountMinor: -receipt.discountMinor, currency: receipt.currency)
            }
        }
    }

    private var itemsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("项目")
                .font(.title3.weight(.bold))
            if receiptItems.isEmpty {
                Text("暂无项目")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appCard(cornerRadius: 18, padding: 16)
            } else {
                ForEach(receiptItems) { item in
                    itemRow(item)
                }
            }
        }
    }

    private func amountRow(title: String, amountMinor: Int, currency: Currency, emphasized: Bool = false) -> some View {
        HStack {
            Text(title)
                .font(emphasized ? .headline.weight(.bold) : .headline)
            Spacer()
            Text(Money(minorUnits: amountMinor, currency: currency).displayString)
                .font(.headline.weight(.semibold))
                .monospacedDigit()
        }
        .appCard(cornerRadius: 18, padding: 16)
    }

    private func itemRow(_ item: ReceiptItem) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(item.name)
                    .font(.headline)
                    .foregroundStyle(AppTheme.ink)
                if let originalText = originalText(for: item) {
                    Text(originalText)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.quiet)
                        .lineLimit(1)
                }
                Text(participantsText(for: item))
                    .font(.caption)
                    .foregroundStyle(AppTheme.muted)
                    .lineLimit(2)
            }
            Spacer()
            Text(Money(minorUnits: item.amountMinor, currency: receipt?.currency ?? .usd).displayString)
                .font(.headline.weight(.semibold))
                .monospacedDigit()
        }
        .appCard(cornerRadius: 18, padding: 16)
    }

    private func participantsText(for item: ReceiptItem) -> String {
        let shares = sharesByItemId[item.id, default: []]
        guard !shares.isEmpty else { return "未分配" }

        return shares
            .sorted { lhs, rhs in
                name(for: lhs.personId) < name(for: rhs.personId)
            }
            .map { share in
                "\(name(for: share.personId)) \(Money(minorUnits: share.amountMinor, currency: receipt?.currency ?? .usd).displayString)"
            }
            .joined(separator: " · ")
    }

    private func originalText(for item: ReceiptItem) -> String? {
        guard let sourceLine = item.sourceLineReference?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sourceLine.isEmpty,
              sourceLine != item.name else {
            return nil
        }
        return sourceLine
    }

    private func payerText(for receipt: Receipt) -> String {
        if receipt.payerPersonId == viewModel.selfPerson.id {
            return "我付款"
        }
        return "\(name(for: receipt.payerPersonId)) 付款"
    }

    private func name(for personId: UUID) -> String {
        if personId == viewModel.selfPerson.id {
            return viewModel.selfPerson.name
        }
        return viewModel.people.first { $0.id == personId }?.name ?? "未知成员"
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

struct AddPersonSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var selectedColorHex = AppTheme.personColorPalette[1]

    let onSave: (String, String) -> Bool

    private let colorChoices = AppTheme.personColorPalette

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("姓名", text: $name)
                        .textInputAutocapitalization(.never)
                }

                Section("主题色") {
                    HStack(spacing: 12) {
                        ForEach(colorChoices, id: \.self) { colorHex in
                            Button {
                                selectedColorHex = colorHex
                            } label: {
                                Circle()
                                    .fill(Color(hex: colorHex))
                                    .frame(width: 32, height: 32)
                                    .overlay {
                                        if selectedColorHex == colorHex {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .frame(width: 44, height: 44)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("主题色")
                            .accessibilityValue(selectedColorHex == colorHex ? "已选择" : "")
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("新增成员")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(AppTheme.background)
            .tint(AppTheme.primary)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if onSave(name, selectedColorHex) {
                            dismiss()
                        }
                    }
                    .disabled(!canSave)
                }
            }
        }
    }
}
