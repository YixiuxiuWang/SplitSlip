import SwiftUI
import ReceiptSplitterCore

/// 先按字形的理想宽度保留净额。剩余空间放不下最小插画时让插画消失。
struct NetLayout: Layout {
    static func figureWidth(available: CGFloat, text: CGFloat) -> CGFloat {
        let room = available - text - Space.lg - Space.md
        return room < Space.peekMinimum ? 0 : min(room, Space.peekWidth)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let text = subviews[0].sizeThatFits(.unspecified)
        let width = proposal.width ?? text.width
        let height = subviews[0].sizeThatFits(.init(width: width, height: nil)).height
        let figure = Self.figureWidth(available: width, text: text.width)
        return CGSize(width: width, height: max(height, figure * 0.7))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let text = subviews[0].sizeThatFits(.unspecified)
        let width = Self.figureWidth(available: bounds.width, text: text.width)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading,
                          proposal: .init(width: bounds.width, height: nil))
        subviews[1].place(at: CGPoint(x: bounds.maxX - Space.md, y: bounds.maxY + 2), anchor: .bottomTrailing,
                          proposal: .init(width: width, height: width * 0.7))
    }
}

struct LedgerView: View {
    let viewModel: LedgerViewModel
    var showingSavedNotice = false
    @ScaledMetric(relativeTo: .largeTitle) private var netSize: CGFloat = 46
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showAddPerson = false
    @State private var selectedCurrency: Currency = .usd
    @State private var exportedLedgerFile: LedgerExportFile?
    @State private var exportErrorMessage: String?
    @State private var isExporting = false
    @State private var showSettled = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    heroPanel
                    VStack(alignment: .leading, spacing: Space.lg) {
                        balanceSummary
                        peopleSection
                        recentSection
                    }
                    .padding(.horizontal, Space.lg)
                }
                .padding(.bottom, Space.xxl)
            }
            .oceanScreen()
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

    // MARK: - 账本页头

    private var heroPanel: some View {
        let totals = viewModel.outstandingTotal(for: selectedCurrency)
        let net = totals.theyOweMe - totals.iOwe
        return HeroPanel(floatingCard: true) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.sm) {
                    Text("账本").font(.largeTitle.bold()).foregroundStyle(AppTheme.onHero).fixedSize()
                    Spacer(minLength: 0)
                    DarkCurrencyPicker(selection: $selectedCurrency)
                    HistoryLink(ledger: viewModel, placement: .clock)
                    HeroCircleButton(icon: isExporting ? "hourglass" : "square.and.arrow.up",
                                     label: "导出 Excel") { exportLedger() }
                        .disabled(isExporting)
                    HeroCircleButton(icon: "plus", label: "添加成员", filled: true) { showAddPerson = true }
                }
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text("账本").font(.largeTitle.bold()).foregroundStyle(AppTheme.onHero)
                    AdaptiveHStack(spacing: Space.sm, alignment: .center) {
                        DarkCurrencyPicker(selection: $selectedCurrency)
                        HStack(spacing: Space.sm) {
                            HistoryLink(ledger: viewModel, placement: .clock)
                            Menu {
                                Button("导出 Excel", systemImage: "square.and.arrow.up") { exportLedger() }
                                    .disabled(isExporting)
                            } label: {
                                Image(systemName: "ellipsis").font(.system(size: 18, weight: .bold)).foregroundStyle(AppTheme.onHero)
                                    .frame(width: 48, height: 48)
                                    .background(AppTheme.onHero.opacity(0.13), in: Circle())
                                    .accessibilityLabel("更多账本操作")
                            }
                            HeroCircleButton(icon: "plus", label: "添加成员", filled: true) { showAddPerson = true }
                        }
                    }
                }
            }

            NetLayout {
                netAmount(net, hasDebt: totals.iOwe > 0)
                Image(decorative: "Fish-peek").resizable().scaledToFit()
                    .opacity(showingSavedNotice ? 0 : 1)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    private func netAmount(_ net: Int, hasDebt: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(net == 0 && hasDebt ? "净额 · 收付相抵" : netLabel(net))
                .fixedSize(horizontal: false, vertical: true)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppTheme.onHeroMuted)
            let value = AmountFormatter.signed(net, currency: selectedCurrency)
            Text(value)
                .accessibilityLabel("净额")
                .accessibilityValue(value)
                .displayNumber(size: netSize)
                .foregroundStyle(net >= 0 ? AppTheme.onHero : AppTheme.onHeroDebt)
                .lineLimit(1).minimumScaleFactor(0.2)
        }
        .padding(.bottom, Space.lg)
    }

    private func netLabel(_ net: Int) -> String {
        if net > 0 { return "净额 · 别人欠我" }
        if net < 0 { return "净额 · 我欠别人" }
        return "净额 · 已结清"
    }

    private var balanceSummary: some View {
        let totals = viewModel.outstandingTotal(for: selectedCurrency)
        let amounts = viewModel.people.map { viewModel.balances[$0.id]?.amount(for: selectedCurrency) ?? 0 }
        return AdaptivePair(stacked: typeSize.isAccessibilitySize) {
            balanceTile("待收", icon: "arrow.down.left", tint: AppTheme.primary,
                        amount: totals.theyOweMe, count: amounts.filter { $0 > 0 }.count)
            balanceTile("待付", icon: "arrow.up.right", tint: AppTheme.negative,
                        amount: totals.iOwe, count: amounts.filter { $0 < 0 }.count)
        }
        .moduleCard()
    }

    private func balanceTile(_ title: String, icon: String, tint: Color, amount: Int, count: Int) -> some View {
        let tint = amount == 0 ? AppTheme.muted : tint
        return VStack(alignment: .leading, spacing: Space.sm) {
            AdaptiveHStack(spacing: Space.xs, alignment: .center) {
                HStack(spacing: Space.xs) {
                    Image(systemName: icon).font(.footnote.bold()).foregroundStyle(tint).accessibilityHidden(true)
                    Text(title).font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(count) 人").font(.supporting).foregroundStyle(AppTheme.muted)
            }
            Text(Money(minorUnits: amount, currency: selectedCurrency).displayString)
                .font(.system(.title2, design: .rounded).bold().monospacedDigit())
                .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.2)
        }
        .moduleTile()
        .accessibilityElement(children: .combine)
    }

    private var settlementCTA: some View {
        let count = viewModel.outstandingPeople.count
        return CardHeader(icon: "person.2.fill", title: count == 0 ? "成员" : "未结账款", tint: AppTheme.primary) {
            if count > 0 {
                NavigationLink {
                    SettlementOverviewView(viewModel: viewModel)
                } label: {
                    HStack(spacing: Space.xs) {
                        Text("结算总览")
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.primary)
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("\(count) 人待结清，结算总览")
            }
        }
    }

    @ViewBuilder
    private var peopleSection: some View {
        if viewModel.people.isEmpty {
            VStack(spacing: Space.md) {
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
                .foregroundStyle(AppTheme.onAccent)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(AppTheme.primary)
                .clipShape(Capsule())
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity)
            .moduleCard(light: true)
        } else {
            VStack(spacing: 0) {
                settlementCTA
                peopleList
                settledSection
            }
            .moduleCard(light: viewModel.outstandingPeople.isEmpty, vertical: Space.sm)
        }
    }

    private var peopleList: some View {
        let activePeople = viewModel.activePeople
        return Group {
            if activePeople.isEmpty {
                allSettledHint
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(activePeople.enumerated()), id: \.element.id) { index, person in
                        personLink(person)
                        if index < activePeople.count - 1 {
                            RowRule()
                        }
                    }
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
        VStack(spacing: 0) {
            Button {
                showSettled.toggle()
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
                .padding(.vertical, Space.md)
            }
            .buttonStyle(CardButtonStyle())

            if showSettled {
                ForEach(settledPeople) { person in
                    RowRule()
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
                selectedCurrency: selectedCurrency,
                showsCard: false
            )
        }
        .buttonStyle(RowButtonStyle())
    }

    private var allSettledHint: some View {
        HStack(spacing: Space.md) {
            Image(systemName: "checkmark.circle")
                .foregroundStyle(AppTheme.primary)
            Text("目前没有未结清的账")
                .font(.subheadline)
                .foregroundStyle(AppTheme.muted)
            Spacer()
        }
        .padding(.vertical, Space.md)
    }

    private var recentSection: some View {
        let recent = Array(viewModel.receipts(matching: "", currency: nil).prefix(8))
        return VStack(alignment: .leading, spacing: Space.sm) {
            CardHeader(icon: "doc.text.fill", title: "最近账单", tint: AppTheme.primary) {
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
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                }
            }

            if viewModel.receipts.isEmpty {
                HStack(spacing: Space.md) {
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
                .padding(.vertical, Space.md)
            } else {
                ReceiptRows(receipts: recent, ledger: viewModel, grouped: true)
            }
        }
        .moduleCard(light: recent.isEmpty, vertical: Space.md)
    }
}

struct ReceiptRows: View {
    let receipts: [Receipt]
    let ledger: LedgerViewModel
    var grouped = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(receipts.enumerated()), id: \.element.id) { index, receipt in
                let day = AppDateFormat.receiptDay(receipt.date)
                if grouped && (index == 0 || day != AppDateFormat.receiptDay(receipts[index - 1].date)) {
                    Text(day).font(.supporting.weight(.medium)).foregroundStyle(AppTheme.muted)
                        .padding(.top, index == 0 ? 0 : Space.md)
                        .accessibilityHidden(true)
                } else if index > 0 {
                    RowRule()
                }
                NavigationLink {
                    ReceiptDetailView(receipt: receipt, viewModel: ledger)
                } label: {
                    ReceiptRowLabel(receipt: receipt, showsCard: false, showsDate: !grouped)
                }
                .buttonStyle(RowButtonStyle())
            }
        }
    }
}

/// Shared row for a receipt in the recent list and the searchable all-receipts
/// list: merchant, receipt date (UTC, matching the printed date), and total.
/// 注：**不设 private** —— 录入页要复用同一种账单行，
/// 否则那边就得再画一遍分类色图标和日期/金额胶囊，两处迟早走样。
struct ReceiptRowLabel: View {
    let receipt: Receipt
    @Environment(\.dynamicTypeSize) private var typeSize
    /// 自带卡片外壳。多行合并进同一张卡时传 `false`，同 `PersonBalanceCard`。
    var showsCard = true
    var showsDate = true

    var body: some View {
        let tint = AppTheme.categoryColor(receipt.category)
        let date = AppDateFormat.receiptDay(receipt.date)
        let title = receipt.merchantName.shopTitle

        return AdaptivePair(style: .amount, stacked: typeSize.isAccessibilitySize) {
            HStack(spacing: Space.md) {
                Image(systemName: receipt.category?.symbolName ?? "tag.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: Space.rowIcon, height: Space.rowIcon)
                    .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: Radius.small))
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(title).font(.rowTitle).fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(showsDate ? title : "\(title)，\(date)")
                    if showsDate {
                        Text(date)
                            .font(.supporting).foregroundStyle(AppTheme.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: Space.sm) {
                RowAmount(value: Money(minorUnits: receipt.rawTotalMinor, currency: receipt.currency).displayString)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.quiet)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, showsCard ? 0 : Space.md)
        .modifier(OptionalCard(enabled: showsCard, cornerRadius: Radius.compact))
    }

}

/// Searchable, currency-filterable list of every receipt, newest first.
struct AllReceiptsView: View {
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

    var body: some View {
        let filteredReceipts = viewModel.receipts(matching: searchText, currency: currencyFilter.currency)
        ScrollView {
            VStack(spacing: Space.lg) {
                PillSegmentedControl(
                    values: CurrencyFilter.allCases,
                    selection: $currencyFilter,
                    title: \.title
                )
                .accessibilityLabel("币种")

                if filteredReceipts.isEmpty {
                    EmptyStateView(
                        icon: "doc.text.magnifyingglass",
                        title: "没有匹配的账单",
                        message: "换个商家名或币种再试试",
                        tint: AppTheme.paletteColor(AppTheme.alexHex), pose: .search
                    )
                    .moduleCard(light: true)
                } else {
                    ReceiptRows(receipts: filteredReceipts, ledger: viewModel, grouped: true)
                        .moduleCard()
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, 16)
        }
        .glassTabBarClearance()
        .appScreenBackground()
        .navigationTitle("所有账单")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索商家")
    }
}

/// One-screen summary of every outstanding balance with a batch "全部结清".
struct SettlementOverviewView: View {
    let viewModel: LedgerViewModel
    @State private var showSettleAllConfirm = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if viewModel.outstandingPeople.isEmpty {
                    EmptyStateView(
                        icon: "checkmark.seal",
                        title: "没有待结清",
                        message: "所有人的账都已结清",
                        tint: AppTheme.paletteColor(AppTheme.selfHex)
                    )
                    .moduleCard(light: true)
                } else {
                    totalsCard
                    VStack(spacing: 0) {
                        ForEach(viewModel.outstandingPeople) { person in
                            if person.id != viewModel.outstandingPeople.first?.id { RowRule() }
                            NavigationLink {
                                PersonDetailView(person: person, viewModel: viewModel)
                            } label: {
                                outstandingRow(person)
                            }
                            .buttonStyle(CardButtonStyle())
                        }
                    }
                    .moduleCard(light: true)
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, 16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !viewModel.outstandingPeople.isEmpty { settleAllButton.actionSurface() }
        }
        .glassTabBarClearance()
        .appScreenBackground()
        .navigationTitle("结算总览")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("全部结清？", isPresented: $showSettleAllConfirm, titleVisibility: .visible) {
            Button("全部结清", role: .destructive) {
                _ = viewModel.settleAllBalances()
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
                    AdaptiveHStack(alignment: .firstTextBaseline) {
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
        .moduleCard()
    }

    private func outstandingRow(_ person: Person) -> some View {
        let totals = viewModel.balances[person.id] ?? .zero
        return AdaptivePair(style: .amount) {
            HStack(spacing: Space.md) {
                PersonAvatar(name: person.name, colorHex: person.themeColorHex, size: Space.rowIcon)
                Text(person.name).font(.rowTitle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Space.sm) {
                VStack(alignment: .trailing, spacing: 2) {
                    if totals.usd != 0 { signedAmount(totals.usd, currency: .usd) }
                    if totals.rmb != 0 { signedAmount(totals.rmb, currency: .rmb) }
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.quiet)
            }
        }
        .padding(.vertical, Space.md)
    }

    private func signedAmount(_ minorUnits: Int, currency: Currency) -> some View {
        RowAmount(value: "\(currency.rawValue) \(AmountFormatter.signed(minorUnits, currency: currency))")
            .foregroundStyle(AppTheme.amountColor(minorUnits: minorUnits))
    }

    private var settleAllButton: some View {
        Button {
            showSettleAllConfirm = true
        } label: {
            Label("全部结清", systemImage: "checkmark.circle.fill")
                .font(.headline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(minHeight: 54)
                .background(AppTheme.primary)
                .foregroundStyle(AppTheme.onAccent)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct LedgerExportFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ReceiptDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .largeTitle) private var totalSize: CGFloat = 40
    let receiptId: UUID
    let viewModel: LedgerViewModel

    @State private var editLease: FishEdit?
    @State private var original: FishGraph?
    @State private var deleteError: String?
    private func protectReceipt() {
        deleteError = nil
        original = FishGraph.read(receiptId, in: viewModel.currentSnapshot)
        let lease = FishEdit(receiptId)
        editLease = lease
        viewModel.editingFish.add(lease)
    }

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
                    VStack(alignment: .leading, spacing: 0) {
                        HeroPanel(floatingCard: true) {
                            Text("账单详情").font(.title.bold()).foregroundStyle(AppTheme.onHero)
                                .padding(.bottom, Space.lg)
                        }
                        VStack(alignment: .leading, spacing: Space.lg) {
                            VStack(alignment: .leading, spacing: Space.md) {
                                header(for: receipt)
                                summarySection(for: receipt)
                                sharesSection(for: receipt)
                            }
                            .moduleCard()
                            itemsSection.moduleCard(light: receiptItems.isEmpty)
                            HistoryLink(ledger: viewModel, placement: .receipt(receipt.id))
                                .moduleCard(light: true, vertical: Space.xs)
                        }
                        .padding(.horizontal, Space.lg)
                        .padding(.bottom, Space.lg)
                    }
                }
            } else {
                EmptyStateView(
                    icon: "trash",
                    title: "账单已删除",
                    message: "这张账单已经不在当前账本中",
                    tint: AppTheme.muted
                )
            }
        }
        .glassTabBarClearance()
        .oceanScreen()
        .navigationTitle("")
        .toolbar(.visible, for: .navigationBar)
        .safeAreaInset(edge: .top) {
            if let deleteError { Text(deleteError).font(.footnote).foregroundStyle(AppTheme.onHero).fixedSize(horizontal: false, vertical: true) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    protectReceipt()
                    showEditReceipt = true
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .disabled(receipt == nil)
                .accessibilityLabel("编辑账单内容")

                Button {
                    protectReceipt()
                    showEditSplit = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .disabled(receipt == nil)
                .accessibilityLabel("编辑分账")

                Button(role: .destructive) {
                    protectReceipt()
                    showDeleteConfirmation = true
                } label: {
                    Image(systemName: "trash")
                }
                .disabled(receipt == nil)
                .accessibilityLabel("删除账单")
            }
        }
        .onChange(of: showEditReceipt || showEditSplit || showDeleteConfirmation) { _, open in
            if !open { editLease = nil }
        }
        .navigationDestination(isPresented: $showEditReceipt) {
            if let original {
                ReceiptReviewView(
                    viewModel: ReceiptReviewViewModel(receipt: original.receipt, items: original.receiptItems),
                    ledgerViewModel: viewModel,
                    source: original.receipt.source,
                    original: original,
                    debugOCRLayout: original.receipt.rawOCRLayout
                ) {
                    showEditReceipt = false
                }
            }
        }
        .navigationDestination(isPresented: $showEditSplit) {
            if let original {
                SplitMatrixView(
                    viewModel: SplitMatrixViewModel(
                        receipt: original.receipt,
                        allItems: original.receiptItems,
                        allShares: original.itemShares,
                        people: [viewModel.selfPerson] + viewModel.people
                    ),
                    ledgerViewModel: viewModel
                ) {
                    showEditSplit = false
                }
                .environment(\.fishOriginal, original)
            }
        }
        .confirmationDialog("删除这张账单？", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
            Button("删除账单", role: .destructive) {
                let changed = FishCopy.edit(original, current: FishGraph.read(receiptId, in: viewModel.currentSnapshot))
                guard let original, changed == nil else { deleteError = changed; return }
                if viewModel.deleteReceipt(id: receiptId, original: original) { dismiss() }
                else { deleteError = "删除结果还没确认，请重新打开账本核对" }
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

    private func header(for receipt: Receipt) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(receipt.merchantName.shopTitle)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(AppTheme.ink)
            Text("\(AppDateFormat.receiptDate(receipt.date)) · \(payerText(for: receipt))")
                .font(.subheadline)
                .foregroundStyle(AppTheme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func summarySection(for receipt: Receipt) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("总额").font(.supporting).foregroundStyle(AppTheme.muted)
            Text(Money(minorUnits: receipt.rawTotalMinor, currency: receipt.currency).displayString)
                .displayNumber(size: totalSize).lineLimit(1).minimumScaleFactor(0.25)
                .foregroundStyle(AppTheme.primary)
            if receipt.taxMinor != 0 {
                amountRow(title: "税费", amountMinor: receipt.taxMinor, currency: receipt.currency)
            }
            if receipt.printedTipMinor != 0 {
                amountRow(title: "票面小费/费用", amountMinor: receipt.printedTipMinor, currency: receipt.currency)
            }
            if let customTip = receipt.customTip, customTip.amountMinor != 0 {
                amountRow(title: customTip.displayLabel, amountMinor: customTip.amountMinor, currency: receipt.currency)
            }
            if receipt.discountMinor != 0 {
                amountRow(title: "优惠", amountMinor: -receipt.discountMinor, currency: receipt.currency)
            }
        }
    }

    private func sharesSection(for receipt: Receipt) -> some View {
        let people = [viewModel.selfPerson] + viewModel.people
        let shares = LedgerCalculator.responsibilities(for: receipt, receiptItems: receiptItems,
                                                       itemShares: viewModel.itemShares, people: people)
        let participants = people.filter { shares[$0.id] != nil }
        return VStack(alignment: .leading, spacing: Space.md) {
            if !participants.isEmpty {
                RowRule(iconSize: 0)
                ForEach(participants) { person in
                    AdaptivePair(style: .amount) {
                        HStack(spacing: Space.sm) {
                            Capsule().fill(AppTheme.paletteColor(person.themeColorHex)).frame(width: 5, height: 20)
                            Text(person.name).font(.rowTitle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        RowAmount(value: Money(minorUnits: shares[person.id] ?? 0, currency: receipt.currency).displayString)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var itemsSection: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            CardHeader(icon: "list.bullet", title: "项目", tint: AppTheme.primary)
            if receiptItems.isEmpty {
                Text("暂无项目")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(receiptItems) { item in
                    if item.id != receiptItems.first?.id { RowRule(iconSize: 0) }
                    itemRow(item)
                }
            }
        }
    }

    private func amountRow(title: String, amountMinor: Int, currency: Currency) -> some View {
        AdaptivePair(style: .amount) {
            Text(title)
                .font(.rowTitle)
                .frame(maxWidth: .infinity, alignment: .leading)
            RowAmount(value: Money(minorUnits: amountMinor, currency: currency).displayString)
        }
    }

    private func itemRow(_ item: ReceiptItem) -> some View {
        AdaptivePair(style: .amount) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(UserDefaultsReceiptItemTranslationCache().translation(
                    forNormalizedName: ReceiptItemTranslationService.normalizedKey(item.name))?.name ?? item.name)
                    .font(.headline)
                    .foregroundStyle(AppTheme.ink)
                if let originalText = originalText(for: item) {
                    Text(originalText)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(participantsText(for: item))
                    .font(.caption)
                    .foregroundStyle(AppTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            RowAmount(value: Money(minorUnits: item.amountMinor, currency: receipt?.currency ?? .usd).displayString)
        }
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
}

struct MemberColorPicker: View {
    private static let names = [
        AppTheme.selfHex: "青蓝色", AppTheme.alexHex: "蓝色",
        AppTheme.miaHex: "玫红色", AppTheme.benHex: "紫色",
        AppTheme.warmHex: "紫红色", AppTheme.stoneHex: "蓝灰色"
    ]
    @Binding var selectedColorHex: String
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: Space.sm)], spacing: Space.sm) {
            ForEach(AppTheme.personColorPalette, id: \.self) { colorHex in
                    Button {
                        selectedColorHex = colorHex
                    } label: {
                        Circle()
                            .fill(AppTheme.paletteColor(colorHex))
                            .frame(width: 32, height: 32)
                            .overlay {
                                if AppTheme.displayHex(selectedColorHex) == colorHex {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(AppTheme.onAccent)
                                }
                            }
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("主题色，\(Self.names[colorHex] ?? colorHex)")
                    .accessibilityAddTraits(AppTheme.displayHex(selectedColorHex) == colorHex ? .isSelected : [])
                }
            }

    }
}

struct AddPersonSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var selectedColorHex = AppTheme.personColorPalette[1]

    let onSave: (String, String) -> Bool


    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("姓名", text: $name, prompt: Text("姓名").foregroundColor(AppTheme.muted))
                        .textInputAutocapitalization(.never)
                }
                .listRowBackground(AppTheme.surface)

                Section("主题色") {
                    MemberColorPicker(selectedColorHex: $selectedColorHex)
                }
                .listRowBackground(AppTheme.lightSurface)
            }
            .navigationTitle("新增成员")
            .navigationBarTitleDisplayMode(.inline)
            .moduleForm()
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
