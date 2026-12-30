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
                    // 英雄区**满幅出血**，不吃外层水平边距——整页唯一一块深色，
                    // 一眼就知道这页在讲什么。其余分段自己留边距。
                    heroPanel.cardEntrance(0)
                    VStack(alignment: .leading, spacing: 26) {
                        settlementCTA.cardEntrance(1)
                        peopleSection
                            .cardEntrance(2)
                            .animation(.snappy(duration: 0.3), value: viewModel.people.isEmpty)
                        recentSection
                            .cardEntrance(3)
                            .animation(.snappy(duration: 0.3), value: viewModel.receipts.isEmpty)
                    }
                    .padding(.horizontal, 24)
                }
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

    // MARK: - 英雄区

    /// 页头和净额合成的一块深色面板，满幅出血、向上盖过状态栏。
    ///
    /// 原来是「浅色页头 + 浅色卡片」两段，跟下面一摞白卡长得一模一样，
    /// 整页没有任何视觉锚点——通篇浅薄荷绿配浅白，对比度天生就低，
    /// 看着像个通用模板。现在把标题、操作、货币、净额全收进一块深林绿面板：
    /// 整页只有这一块深色，它就是这一页的脸。
    ///
    /// **正负不再换整块面板的颜色**，只换数字的颜色——面板是稳定的身份底，
    /// 语义色落在金额上，跟下面每一行的绿/红数字是同一套规则。
    private var heroPanel: some View {
        let totals = viewModel.outstandingTotal(for: selectedCurrency)
        let net = totals.theyOweMe - totals.iOwe
        let total = totals.theyOweMe + totals.iOwe
        let hasBalance = totals.theyOweMe != 0 || totals.iOwe != 0

        return HeroPanel {
            AdaptiveHStack(spacing: 8) {
                HeroPanelTitle(title: "未结账款", subtitle: "按人查看，两套账本互不抵消")

                HStack(spacing: 8) {
                    HistoryLink(ledger: viewModel, placement: .clock)
                    HeroCircleButton(
                        icon: isExporting ? "hourglass" : "square.and.arrow.up",
                        label: "导出 Excel"
                    ) { exportLedger() }
                    .disabled(isExporting)

                    HeroCircleButton(icon: "plus", label: "添加成员", filled: true) {
                        showAddPerson = true
                    }
                }
            }

            DarkCurrencyPicker(selection: $selectedCurrency)

            if hasBalance {
                VStack(alignment: .leading, spacing: 12) {
                    Text(netLabel(net))
                        .font(.fieldLabel)
                        .tracking(0.6)
                        .foregroundStyle(AppTheme.onHeroMuted)

                    // 字号拉到 52：整页最大的东西就该是这个数。
                    // 等宽数字，切换货币/金额跳动时不会左右晃。
                    Text(AmountFormatter.signed(net, currency: selectedCurrency))
                        .displayNumber(size: 44)
                        .foregroundStyle(Self.heroAmountColor(net: net))
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .contentTransition(.numericText())

                    AdaptiveHStack(spacing: 22) {
                        heroStat(icon: "arrow.down.left", title: "共收", amount: totals.theyOweMe)
                        heroStat(icon: "arrow.up.right", title: "共付", amount: totals.iOwe)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    GeometryReader { proxy in
                        let collectWidth = total > 0 ? proxy.size.width * CGFloat(totals.theyOweMe) / CGFloat(total) : 0
                        HStack(spacing: 3) {
                            Capsule()
                                // 用白色而不是强调色：强调色在这块卡里已经由金额扛了，
                                // 再出现一次就变成两个焦点，谁也不突出。
                                .fill(.white.opacity(0.85))
                                .frame(width: max(collectWidth - 1.5, 0))
                            Capsule()
                                .fill(.white.opacity(0.22))
                        }
                    }
                    .frame(height: 6)
                }
            }
        }
    }

    /// 净额的颜色：两档都落在**浅色系**，靠明度跟深绿底拉开，不靠色相。
    ///
    /// 走过一段弯路：先是霓虹薄荷（太喊），降饱和之后还是不对——
    /// **绿字压在绿底上是串色**。同一个色相挨在一起，亮度差再大也糊，
    /// 边缘发虚、读起来费劲。
    ///
    /// 所以正数干脆走「带一丝绿的白」，负数走浅玫瑰。两个都是浅色，
    /// 跟深绿底的明度差拉满，边缘干净。正负的区分本来也不只靠颜色扛——
    /// 上面有「别人共欠我／我共欠别人」的标签，数字自己还带 `+/−` 号，
    /// 下面每一行也照旧是绿/红。深色卡这里不必再重复一遍色相。
    private static func heroAmountColor(net: Int) -> Color {
        net >= 0 ? Color(hex: "#EDF7F1") : Color(hex: "#F4BCC6")
    }


    private func heroStat(icon: String, title: String, amount: Int) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .frame(width: 26, height: 26)
                .background(.white.opacity(0.18))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.82))
                Text(Money(minorUnits: amount, currency: selectedCurrency).displayString)
                    .font(.subheadline.weight(.bold))
                    .monospacedDigit()
                    // 金额绝不能从数字中间断行（实测 AX3 下会断成 "$26." / "30"）。
                    // 宁可缩字号也要保持一行完整。
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .foregroundStyle(.white)
    }

    private func netLabel(_ net: Int) -> String {
        if net > 0 { return "净额 · 别人共欠我" }
        if net < 0 { return "净额 · 我共欠别人" }
        return "净额 · 已结清"
    }

    @ViewBuilder
    private var settlementCTA: some View {
        if !viewModel.outstandingPeople.isEmpty {
            NavigationLink {
                SettlementOverviewView(viewModel: viewModel)
            } label: {
                HStack(spacing: Space.lg) {
                    // 用蓝色而不是主题绿：下面每一行的绿/红都是「一笔钱」的语义，
                    // 而这里是个**导航动作**。同色会让它读起来像又一条余额。
                    ZStack {
                        Circle()
                            .fill(Color(hex: AppTheme.alexHex).opacity(0.16))
                            .frame(width: 42, height: 42)
                        Image(systemName: "arrow.left.arrow.right")
                            .foregroundStyle(Color(hex: AppTheme.alexHex))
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
                .appCard(cornerRadius: Radius.compact, padding: 16)
            }
            .buttonStyle(CardButtonStyle())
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
            .appCard(cornerRadius: Radius.card, padding: 24)
            .transition(.move(edge: .top).combined(with: .opacity))
        } else {
            VStack(spacing: 14) {
                peopleList
                settledSection
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var peopleList: some View {
        let activePeople = viewModel.activePeople
        return Group {
            if activePeople.isEmpty {
                allSettledHint
            } else {
                // 三块独立白板 → 一张带分隔线的卡。
                //
                // 每人一张浮动卡的时候，卡与卡之间的间距和卡内的留白差不多，
                // 读起来是「三个不相干的东西」，而它们其实是一份名单。
                // 合并之后成组、也更紧凑（省掉两倍的卡片内边距）。
                //
                // 点击区没有变：每行仍然是各自的 `NavigationLink`，
                // 只是按下态从整卡缩放换成了行底色高亮。
                VStack(spacing: 0) {
                    ForEach(Array(activePeople.enumerated()), id: \.element.id) { index, person in
                        personLink(person)
                        if index < activePeople.count - 1 {
                            Divider()
                                .overlay(AppTheme.lineSoft)
                                // 分隔线从文字起始处开始，避开头像——
                                // 通栏分隔线会把头像那一列切断，看起来像表格。
                                .padding(.leading, Space.xl + 52 + Space.lg)
                        }
                    }
                }
                .appCard(cornerRadius: Radius.card, padding: 0)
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
                .appCard(cornerRadius: Radius.compact, padding: 16)
            }
            .buttonStyle(CardButtonStyle())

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
                selectedCurrency: selectedCurrency,
                showsCard: false
            )
        }
        .buttonStyle(RowButtonStyle())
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
        .appCard(cornerRadius: Radius.compact, padding: 16)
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
                .appCard(cornerRadius: Radius.compact, padding: 16)
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                ForEach(viewModel.receipts(matching: "", currency: nil).prefix(6).map { $0 }) { receipt in
                    NavigationLink {
                        ReceiptDetailView(receipt: receipt, viewModel: viewModel)
                    } label: {
                        ReceiptRowLabel(receipt: receipt)
                    }
                    .buttonStyle(CardButtonStyle())
                    .scrollEntrance()
                }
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
    /// 自带卡片外壳。多行合并进同一张卡时传 `false`，同 `PersonBalanceCard`。
    var showsCard = true

    var body: some View {
        let tint = AppTheme.categoryColor(receipt.category)

        return HStack(spacing: 14) {
            // 图标按分类走。原来每一行都是同一个 `doc.text`——
            // 一列长得一模一样的图标等于没有图标，白占一个位置。
            ZStack {
                Circle()
                    .fill(tint.opacity(0.16))
                    .frame(width: 42, height: 42)
                Image(systemName: receipt.category?.symbolName ?? "tag.fill")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(tint)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text(receipt.merchantName)
                    .font(.headline)
                    .lineLimit(1)

                // 日期和金额做成标签：两个都是「这一笔的元数据」，
                // 排成一行胶囊比一个当副标题、一个飘在右边更成组，也更好扫。
                HStack(spacing: 6) {
                    chip(Self.receiptDateFormatter.string(from: receipt.date),
                         background: AppTheme.surfaceTint,
                         foreground: AppTheme.muted)
                    chip(Money(minorUnits: receipt.rawTotalMinor, currency: receipt.currency).displayString,
                         background: tint.opacity(0.14),
                         foreground: AppTheme.ink,
                         monospaced: true)
                }
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(AppTheme.quiet)
        }
        .padding(.horizontal, showsCard ? 0 : Space.lg)
        .padding(.vertical, showsCard ? 0 : Space.md)
        .modifier(OptionalCard(enabled: showsCard, cornerRadius: Radius.compact))
    }

    private func chip(_ text: String, background: Color, foreground: Color,
                      monospaced: Bool = false) -> some View {
        Text(text)
            .font(.caption.weight(monospaced ? .semibold : .medium))
            .monospacedDigit()
            .foregroundStyle(foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(background))
            .lineLimit(1)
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
                        tint: Color(hex: AppTheme.alexHex)
                    )
                    .padding(.top, 40)
                } else {
                    ForEach(filteredReceipts) { receipt in
                        NavigationLink {
                            ReceiptDetailView(receipt: receipt, viewModel: viewModel)
                        } label: {
                            ReceiptRowLabel(receipt: receipt)
                        }
                        .buttonStyle(CardButtonStyle())
                        .scrollEntrance()
                    }
                }
            }
            .padding(.horizontal, 24)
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
private struct SettlementOverviewView: View {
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
                        tint: Color(hex: AppTheme.selfHex)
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
                        .buttonStyle(CardButtonStyle())
                    }
                    settleAllButton
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .glassTabBarClearance()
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
        .appCard(cornerRadius: Radius.card, padding: 18)
    }

    private func outstandingRow(_ person: Person) -> some View {
        let totals = viewModel.balances[person.id] ?? .zero
        return HStack(spacing: 14) {
            PersonAvatar(name: person.name, colorHex: person.themeColorHex, size: 46)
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
        .appCard(cornerRadius: Radius.compact, padding: 16)
    }

    private func signedAmount(_ minorUnits: Int, currency: Currency) -> some View {
        Text("\(currency.rawValue) \(AmountFormatter.signed(minorUnits, currency: currency))")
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

struct ReceiptDetailView: View {
    @Environment(\.dismiss) private var dismiss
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
                    VStack(alignment: .leading, spacing: 22) {
                        header(for: receipt)
                        summarySection(for: receipt)
                        HistoryLink(ledger: viewModel, placement: .receipt(receipt.id))
                        itemsSection
                    }
                    .padding(24)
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
        .appScreenBackground()
        .navigationTitle("账单详情")
        .safeAreaInset(edge: .top) {
            if let deleteError { Text(deleteError).font(.footnote).fixedSize(horizontal: false, vertical: true) }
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

    private var itemsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("项目")
                .font(.title3.weight(.bold))
            if receiptItems.isEmpty {
                Text("暂无项目")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appCard(cornerRadius: Radius.compact, padding: 16)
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
        .appCard(cornerRadius: Radius.compact, padding: 16)
    }

    private func itemRow(_ item: ReceiptItem) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(UserDefaultsReceiptItemTranslationCache().translation(
                    forNormalizedName: ReceiptItemTranslationService.normalizedKey(item.name))?.name ?? item.name)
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
        .appCard(cornerRadius: Radius.compact, padding: 16)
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
