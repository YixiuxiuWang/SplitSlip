import Charts
import SwiftUI
import ReceiptSplitterCore

struct SpendStatsView: View {
    let viewModel: LedgerViewModel
    let settingsViewModel: SettingsViewModel
    /// 统计窗口和「距今天数」的基准。产品走真实现在；快照传入写死的日期，
    /// 否则生活成本卡隔天数字就漂，逐字节比对会永久误报。
    let now: Date
    @State private var selectedCurrency: Currency = .usd
    @State private var period: StatsPeriod = .week
    @State private var section: StatsSection
    @State private var windowCount: Int = 8
    @ScaledMetric(relativeTo: .caption) private var trendChartHeight: CGFloat = 152
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 40

    init(
        viewModel: LedgerViewModel,
        settingsViewModel: SettingsViewModel,
        // 只给快照覆盖冰箱分支 / 月度预算卡用。业务调用走默认值，不要当成产品切换入口。
        initialSection: StatsSection = .spending,
        initialPeriod: StatsPeriod = .week,
        now: Date = .now
    ) {
        self.viewModel = viewModel
        self.settingsViewModel = settingsViewModel
        self.now = now
        _section = State(initialValue: initialSection)
        _period = State(initialValue: initialPeriod)
    }

    enum StatsPeriod: String, CaseIterable {
        case week
        case month

        var title: String {
            switch self {
            case .week: "周"
            case .month: "月"
            }
        }

        var currentLabel: String {
            switch self {
            case .week: "本周花费"
            case .month: "本月花费"
            }
        }

        var previousLabel: String {
            switch self {
            case .week: "上周"
            case .month: "上月"
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    header
                        .padding(.horizontal, -Space.lg)
                        .padding(.bottom, -Space.lg)
                    // 先看在哪一半，再谈空不空：`emptyState` 的文案是
                    // 「还没有花费数据…会显示花费、趋势和排行」，切到冰箱还显示它就是驴唇不对马嘴。
                    // 冰箱那半自己有空态（「最近没买过生鲜」）。
                    if section == .fridge {
                        FridgeView(viewModel: viewModel, now: now)
                    } else if viewModel.receipts.isEmpty {
                        emptyState
                    } else {
                        summaryCard
                        budgetCard
                        trendCard
                        dailyCostCard
                        categoryCard
                        merchantCard
                        itemsCard
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.bottom, 32)
            }
            // 这一页把导航栏藏了、自己起了 NavigationStack，TabView 的
            // safeAreaInset 传不进来，最后一张卡会被悬浮标签栏压住
            // （实测冰箱那半的「自动估算」按钮点不到）。
            .glassTabBarClearance()
            .oceanScreen()
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    /// 统计页的两个平级视图。同一批小票，一边看花了多少钱，一边看吃了多少。
    /// 做成开关而不是第五个 tab——底部四个 tab 是这个 app 的骨架，不该为它让位。
    enum StatsSection: String, CaseIterable, Hashable {
        case spending
        case fridge

        var title: String {
            switch self {
            case .spending: "花费"
            case .fridge: "冰箱"
            }
        }
    }

    private var header: some View {
        HeroPanel(floatingCard: true) {
            HStack(spacing: Space.md) {
                HeroPanelTitle(
                    title: "统计",
                    subtitle: section == .spending ? "按小票消费日期统计我的花费" : "冰箱里有什么，以及吃进去多少蛋白质"
                )
            }

            DarkSegmentedControl(
                values: StatsSection.allCases,
                selection: $section,
                title: \.title
            )
            .accessibilityLabel("统计视图")
            .padding(.bottom, section == .fridge ? Space.lg : 0)

            // 货币和周期只管花费视图，切到冰箱就没有意义了，收起来。
            if section == .spending {
                AdaptiveHStack(spacing: 10) {
                    DarkCurrencyPicker(selection: $selectedCurrency)
                    DarkSegmentedControl(
                        values: StatsPeriod.allCases,
                        selection: $period,
                        title: \.title
                    )
                    .accessibilityLabel("周期")
                }
                if !viewModel.receipts.isEmpty {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(period.currentLabel).font(.supporting).foregroundStyle(AppTheme.onHeroMuted)
                        let value = Money(minorUnits: currentSpendMinor, currency: selectedCurrency).displayString
                        Text(value)
                            .accessibilityLabel(period.currentLabel)
                            .accessibilityValue(value)
                            .displayNumber(size: amountSize).foregroundStyle(AppTheme.onHero)
                            .lineLimit(1).minimumScaleFactor(0.3)
                    }
                    .padding(.bottom, Space.lg)
                } else {
                    Color.clear.frame(height: Space.xs)
                }
            }
        }
    }

    private var emptyState: some View {
        EmptyStateView(
            icon: "chart.pie",
            title: "还没有花费数据",
            message: "记几笔账后，这里会显示花费、趋势和排行",
            tint: AppTheme.paletteColor(AppTheme.alexHex), pose: .count
        )
        .moduleCard(light: true)
    }

    /// 环比：算出「↑12%」这样的短文本和它该用的颜色。
    /// 原来 `comparisonLabel` 自带一整套排版，塞不进均分的指标带。
    private static func percentDelta(current: Int, previous: Int) -> (text: String, tint: Color) {
        guard previous > 0 else { return ("—", AppTheme.muted) }
        let ratio = Double(current - previous) / Double(previous)
        guard abs(ratio) >= 0.005 else { return ("持平", AppTheme.muted) }
        let arrow = ratio > 0 ? "↑" : "↓"
        let tint = ratio > 0 ? AppTheme.paletteColor(AppTheme.negativeHex) : AppTheme.primary
        return ("\(arrow)\(Int((abs(ratio) * 100).rounded()))%", tint)
    }

    private var summaryCard: some View {
        let current = currentSpendMinor
        let previous = previousSpendMinor
        let stats = viewModel.myReceiptStats(in: currentInterval, currency: selectedCurrency)

        let delta = Self.percentDelta(current: current, previous: previous)

        return VStack(alignment: .leading, spacing: Space.lg) {
            MetricStrip(items: [
                .init(label: period == .week ? "较上周" : "较上月",
                      value: delta.text,
                      tint: delta.tint),
                .init(label: "笔数", value: "\(stats.receiptCount) 单"),
                .init(label: "平均",
                      value: Money(minorUnits: stats.averageMinor, currency: selectedCurrency).displayString)
            ])
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .moduleCard()
    }

    /// 生活成本：把窗口内的花费摊成「每天多少钱」。
    ///
    /// 「本周花费 $42.55」只说了这一周，换个窗口就变；日均是**归一化**之后的数，
    /// 跨周期可比，也是最贴近「我大概什么消费水平」这个问题的答案。
    private var dailyCostCard: some View {
        let spent = viewModel.mySpendMinor(in: windowInterval, currency: selectedCurrency)
        let days = elapsedDaysInWindow
        let perDay = Double(spent) / Double(days)

        return VStack(alignment: .leading, spacing: Space.lg) {
            CardHeader(icon: "sun.max", title: "生活成本", tint: Self.dailyCostTint) {
                Text(rangeLabel)
                    .font(.supporting)
                    .foregroundStyle(AppTheme.muted)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Money(minorUnits: Int(perDay.rounded()), currency: selectedCurrency).displayString)
                    .displayNumber(size: amountSize)
                    .foregroundStyle(Self.dailyCostTint)
                Text("/ 天")
                    .font(.fieldLabel)
                    .foregroundStyle(AppTheme.muted)
            }

            Rectangle()
                .fill(AppTheme.line)
                .frame(height: 1)

            MetricStrip(items: [
                .init(label: "每周",
                      value: Money(minorUnits: Int((perDay * 7).rounded()), currency: selectedCurrency).displayString),
                .init(label: "每月",
                      value: Money(minorUnits: Int((perDay * 30).rounded()), currency: selectedCurrency).displayString),
                .init(label: "统计天数", value: "\(days) 天")
            ])
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .moduleCard(light: true)
    }

    /// 生活成本卡的身份色。用紫红——它讲的是「日子花多少」，
    /// 跟上面那张讲「这一周花了多少」的卡不是一回事，得分得开。
    private static let dailyCostTint = AppTheme.paletteColor(AppTheme.warmHex)

    private var trendCard: some View {
        let shown = trendIntervals
        let labels = shown.map { Self.label(for: $0, period: period) }
        let points = shown.enumerated().map { index, interval in
            TrendPoint(
                label: labels[index],
                major: Double(viewModel.mySpendMinor(in: interval, currency: selectedCurrency)) / 100,
                isCurrent: index == shown.count - 1
            )
        }

        let averageMajor = points.map(\.major).reduce(0, +) / Double(max(points.count, 1))

        return VStack(alignment: .leading, spacing: 14) {
            // 窗口选择器放在趋势卡头部：这里是「时间范围」最直观的地方，
            // 选完之后下面的排行榜和生活成本全都跟着走（共用 `windowInterval`）。
            //
            // 标题写全「最近 8 周」而不是只写「最近」——胶囊里只有数字，
            // 单位得由标题交代，否则「最近 [4 8 12 26]」不知道是周还是月。
            // 选择器另起一行：四颗胶囊跟标题挤一行会把两边都压窄。
            VStack(alignment: .leading, spacing: Space.md) {
                // 规律是「有标题行的卡都带色块图标」——「本周花费」只有小标签加数字、
                // 本来就没有标题行，所以不带；这张有，就得带。
                CardHeader(
                    icon: "chart.line.uptrend.xyaxis",
                    title: period == .week ? "最近 \(windowCount) 周" : "最近 \(windowCount) 个月",
                    tint: AppTheme.primary
                )
                PillSegmentedControl(
                    values: Self.windowOptions,
                    selection: $windowCount,
                    title: { "\($0)" },
                    // 等宽：4 和 26 字数不同，自适应宽度会让四颗胶囊参差，
                    // 选中的单字还会缩成一个圆点。这类「同级选项」就该等宽。
                    fixedSegmentWidth: 46
                )
                .accessibilityLabel(period == .week ? "统计周数" : "统计月数")
            }

            TrendChart(points: points, labels: labels, averageMajor: averageMajor)
                .dynamicTypeSize(...DynamicTypeSize.large)
                .frame(height: trendChartHeight)
        }
        .moduleCard()
    }

    @ViewBuilder
    private var budgetCard: some View {
        if period == .month,
           let budgetMinor = settingsViewModel.monthlyBudgetMinor(for: selectedCurrency),
           budgetMinor > 0 {
            let spent = currentSpendMinor
            let spentRatio = min(Double(spent) / Double(budgetMinor), 1)
            let over = spent > budgetMinor
            let remaining = budgetMinor - spent
            let forecast = MonthlyBudgetRecurringForecast.make(
                bills: viewModel.recurringBills,
                pendingEntries: viewModel.pendingRecurringAmountEntries,
                currency: selectedCurrency,
                now: now,
                calendar: .current
            )
            let upcomingRatio = Double(forecast.upcomingFixedMinor) / Double(budgetMinor)
            let willOver = !over && forecast.projectedOverMinor(spentMinor: spent, budgetMinor: budgetMinor) > 0
            let forecastLine = forecast.forecastMessage(
                spentMinor: spent,
                budgetMinor: budgetMinor,
                currency: selectedCurrency
            )
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(icon: "target", title: "本月预算", tint: AppTheme.primary) {
                    RowAmount(value: Money(minorUnits: budgetMinor, currency: selectedCurrency).displayString)
                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(AppTheme.chipTint)
                        // 浅色层是「还没发生」。预计会超时改用超支红的浅色铺满剩余，
                        // 末端再加一条实心红帽——条截在 100%，但颜色和端点都在说
                        // 「这里装不下」，具体超多少交给下面那句「预计超支」。
                        if !over, forecast.upcomingFixedMinor > 0 {
                            Capsule()
                                .fill(willOver ? AppTheme.negative.opacity(0.32) : AppTheme.primary.opacity(0.28))
                                .frame(width: proxy.size.width * min(spentRatio + upcomingRatio, 1))
                        }
                        Capsule()
                            .fill(over ? AppTheme.negative : AppTheme.primary)
                            .frame(width: proxy.size.width * spentRatio)
                    }
                    .overlay(alignment: .trailing) {
                        if willOver {
                            Capsule()
                                .fill(AppTheme.negative)
                                .frame(width: 3)
                        }
                    }
                }
                .frame(height: 8)
                AdaptiveHStack(spacing: Space.xs, alignment: .firstTextBaseline) {
                    Text("已用 \(Money(minorUnits: spent, currency: selectedCurrency).displayString)")
                        .font(.caption.monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .foregroundStyle(AppTheme.muted)
                    Spacer()
                    Text(over
                         ? "超支 \(Money(minorUnits: spent - budgetMinor, currency: selectedCurrency).displayString)"
                         : "结余 \(Money(minorUnits: remaining, currency: selectedCurrency).displayString)")
                        .font(.fieldLabel)
                        .foregroundStyle(over ? AppTheme.negative : (willOver ? AppTheme.muted : AppTheme.primary))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                }
                if let forecastLine {
                    Text(forecastLine.text)
                        .font(forecastLine.isWarning ? .fieldLabel : .caption)
                        .foregroundStyle(forecastLine.isWarning ? AppTheme.negative : AppTheme.muted)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                if forecast.pendingFloatingCount > 0 {
                    Text("\(forecast.pendingFloatingCount) 笔待填")
                        .font(.caption)
                        .foregroundStyle(AppTheme.muted)
                }
            }
            .moduleCard(light: true)
        }
    }

    @ViewBuilder
    private var categoryCard: some View {
        let categories = viewModel.categorySpends(in: windowInterval, currency: selectedCurrency)
        if !categories.isEmpty {
            let total = categories.reduce(0) { $0 + $1.amountMinor }
            VStack(alignment: .leading, spacing: 16) {
                sectionHeader("分类排行", icon: "chart.pie.fill", tint: AppTheme.primary)

                Chart(categories) { entry in
                    SectorMark(
                        angle: .value("金额", entry.amountMinor),
                        innerRadius: .ratio(0.62),
                        angularInset: 1.5
                    )
                    .cornerRadius(Radius.chart)
                    .foregroundStyle(AppTheme.categoryColor(entry.category))
                }
                .chartLegend(.hidden)
                .frame(height: 150)
                .frame(maxWidth: .infinity)
                .chartBackground { _ in
                    VStack(spacing: 2) {
                        Text("合计")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.muted)
                        Text(Money(minorUnits: total, currency: selectedCurrency).displayString)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.ink)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .frame(width: 86)
                    .dynamicTypeSize(...DynamicTypeSize.large)
                }

                VStack(spacing: 10) {
                    ForEach(categories) { entry in
                        categoryLegendRow(entry, total: total)
                    }
                }
            }
            .moduleCard(light: true)
        }
    }

    /// Legend row that pairs the donut slice with the category's icon: the icon
    /// sits in a circle tinted with the same color as its sector, so the list
    /// reads back into the chart at a glance.
    private func categoryLegendRow(_ entry: CategorySpend, total: Int) -> some View {
        let color = AppTheme.categoryColor(entry.category)
        return AdaptiveHStack(spacing: Space.sm, alignment: .center) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.16))
                    .frame(width: 28, height: 28)
                Image(systemName: entry.category.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(color)
            }
            Text(entry.category.displayName)
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 8)
            Text(Money(minorUnits: entry.amountMinor, currency: selectedCurrency).displayString)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            Text("\(Self.percent(entry.amountMinor, of: total))%")
                .font(.fieldLabel)
                .foregroundStyle(AppTheme.muted)
                .monospacedDigit()
                .frame(minWidth: 40, alignment: .trailing)
        }
    }

    @ViewBuilder
    private var merchantCard: some View {
        let merchants = viewModel.merchantSpends(in: windowInterval, currency: selectedCurrency)
        if !merchants.isEmpty {
            let maxMajor = merchants.map { Double($0.amountMinor) / 100 }.max() ?? 1
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("商家排行", icon: "storefront.fill", tint: AppTheme.paletteColor(AppTheme.alexHex))
                VStack(spacing: 10) {
                    ForEach(Array(merchants.enumerated()), id: \.element.id) { index, merchant in
                        merchantRow(
                            rank: index + 1,
                            merchant: merchant,
                            maxMajor: maxMajor,
                            color: Self.barPalette[index % Self.barPalette.count]
                        )
                    }
                }
            }
            .moduleCard(light: true)
        }
    }

    /// A single ranking row: name and amount overlaid on a proportional gradient
    /// fill, so neither can ever clip regardless of name length or bar width.
    /// Each rank gets its own theme color so the list reads as a palette, not a
    /// wall of one green.
    private func merchantRow(rank: Int, merchant: MerchantSpend, maxMajor: Double, color: Color) -> some View {
        let ratio = maxMajor > 0 ? CGFloat(min(Double(merchant.amountMinor) / 100 / maxMajor, 1)) : 0
        return AdaptivePair(style: .amount) {
            HStack(spacing: Space.sm) {
                Text("\(rank)").font(.supporting.bold()).foregroundStyle(AppTheme.ink)
                Text(merchant.name).font(.rowTitle).foregroundStyle(AppTheme.ink)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            RowAmount(value: Money(minorUnits: merchant.amountMinor, currency: selectedCurrency).displayString)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, Space.xs)
        .frame(minHeight: 46)
        .background(alignment: .leading) {
            GeometryReader { proxy in
                LinearGradient(
                    colors: [color.opacity(0.20), color.opacity(0.09)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: proxy.size.width)
                .mask(alignment: .leading) {
                    RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                        .frame(width: max(proxy.size.width * ratio, 36))
                }
            }
        }
        .background(AppTheme.surfaceTint)
        .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
    }

    /// Categorical colors for the merchant ranking, drawn from the app's person
    /// theme palette (red excluded to avoid a "negative" read on a merchant).
    private static let barPalette: [Color] = [
        AppTheme.paletteColor(AppTheme.selfHex),
        AppTheme.paletteColor(AppTheme.alexHex),
        AppTheme.paletteColor(AppTheme.miaHex),
        AppTheme.paletteColor(AppTheme.benHex),
        AppTheme.paletteColor(AppTheme.warmHex)
    ]

    @ViewBuilder
    private var itemsCard: some View {
        let items = viewModel.topItemSpends(in: windowInterval, currency: selectedCurrency)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("常买商品", icon: "basket.fill", tint: AppTheme.paletteColor(AppTheme.selfHex))
                ForEach(items) { item in
                    AdaptiveHStack(spacing: Space.sm, alignment: .center) {
                        Text(item.name)
                            .font(.subheadline.weight(.semibold))
                        Text("×\(item.count)")
                            .font(.fieldLabel)
                            .foregroundStyle(AppTheme.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(AppTheme.chipTint)
                            .clipShape(Capsule())
                        Spacer()
                        Text(Money(minorUnits: item.amountMinor, currency: selectedCurrency).displayString)
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                    }
                }
            }
            .moduleCard(light: true)
        }
    }

    /// 可选的统计窗口长度（周期数）。
    ///
    /// 原来写死 6。分类/商家/常买商品这几张排行榜看的是「一段时间里的分布」，
    /// 窗口太短样本不够、结论会跳；生活成本更是窗口越长越稳。
    static let windowOptions = [4, 8, 12, 26]

    /// 完整窗口，排行榜和生活成本用。
    private var intervals: [DateInterval] {
        switch period {
        case .week:
            LedgerViewModel.recentNaturalWeeks(count: windowCount, containing: LedgerViewModel.receiptClock(now))
        case .month:
            LedgerViewModel.recentNaturalMonths(count: windowCount, containing: LedgerViewModel.receiptClock(now))
        }
    }

    /// 趋势图用的区间，**最多 12 根**。
    ///
    /// 26 根柱子挤在手机屏上既看不清也点不中，横轴标签会糊成一片。
    /// 排行榜不受这个限制——它们不画逐周柱子，窗口多长都能算。
    /// 两者用途不同，限制也就不同。
    private var trendIntervals: [DateInterval] {
        Array(intervals.suffix(12))
    }

    private var currentInterval: DateInterval {
        intervals.last ?? DateInterval(start: now, duration: 0)
    }

    /// The full span covered by the trend chart, so the breakdown cards stay
    /// populated from history instead of vanishing when the current bucket is empty.
    private var windowInterval: DateInterval {
        let all = intervals
        guard let first = all.first, let last = all.last else {
            return DateInterval(start: now, duration: 0)
        }
        return DateInterval(start: first.start, end: last.end)
    }

    private var rangeLabel: String {
        period == .week ? "近 \(windowCount) 周" : "近 \(windowCount) 个月"
    }

    /// 窗口起点到**现在**的天数。
    ///
    /// 不能用窗口的名义长度：最后一个周期通常只过了一半，
    /// 拿整周去除会把日均摊薄——本周才过两天、花了 $60，
    /// 除以 7 得到 $8.6/天，除以 2 才是真实的 $30/天。
    private var elapsedDaysInWindow: Int {
        let interval = windowInterval
        let end = min(LedgerViewModel.receiptClock(now), interval.end)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let days = utc.dateComponents([.day], from: interval.start, to: end).day ?? 0
        return max(days, 1)
    }

    /// 三张排行卡共用的头。原来是光秃秃一行 `Text`，而同页的生活成本、
    /// 冰箱那几张卡已经是「色块图标 + 标题」了——同一屏两套标题样式最扎眼。
    private func sectionHeader(_ title: String, icon: String, tint: Color) -> some View {
        CardHeader(icon: icon, title: title, tint: tint) {
            Text(rangeLabel)
                .font(.supporting)
                .foregroundStyle(AppTheme.muted)
        }
    }

    private var currentSpendMinor: Int {
        viewModel.mySpendMinor(in: currentInterval, currency: selectedCurrency)
    }

    private var previousSpendMinor: Int {
        let all = intervals
        guard all.count >= 2 else { return 0 }
        return viewModel.mySpendMinor(in: all[all.count - 2], currency: selectedCurrency)
    }

    private static func percent(_ part: Int, of total: Int) -> Int {
        guard total > 0 else { return 0 }
        return Int((Double(part) / Double(total) * 100).rounded())
    }

    /// Distinct theme hue per category so the donut and its legend stay in sync.

    /// 周显示周一日期（M/d），月显示"M月"；与统计区间一致使用 UTC。
    private static func label(for interval: DateInterval, period: StatsPeriod) -> String {
        switch period {
        case .week:
            return weekLabelFormatter.string(from: interval.start)
        case .month:
            return monthLabelFormatter.string(from: interval.start)
        }
    }

    private static let weekLabelFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "zh_Hans_US")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "M/d"
        return formatter
    }()

    private static let monthLabelFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "zh_Hans_US")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "M月"
        return formatter
    }()
}

/// One plotted point in the spend trend chart (major-unit amount per interval).
private struct TrendPoint: Identifiable {
    let label: String
    let major: Double
    let isCurrent: Bool

    var id: String { label }
}

/// The spend trend area/line chart, split out of `trendCard` in small pieces —
/// as one flat expression it rode the type-checker's limit and the build would
/// intermittently fail with "failed to produce diagnostic".
private struct TrendChart: View {
    let points: [TrendPoint]
    let labels: [String]
    let averageMajor: Double

    var body: some View {
        Chart {
            ForEach(points) { point in
                marks(for: point)
            }
            if averageMajor > 0 {
                averageRule
            }
        }
        .chartXScale(domain: labels)
        .chartYAxis(.hidden)
        .chartXAxis { axisMarks }
    }

    @ChartContentBuilder
    private func marks(for point: TrendPoint) -> some ChartContent {
        AreaMark(
            x: .value("周期", point.label),
            y: .value("花费", point.major)
        )
        .interpolationMethod(.monotone)
        .foregroundStyle(areaGradient)

        LineMark(
            x: .value("周期", point.label),
            y: .value("花费", point.major)
        )
        .interpolationMethod(.monotone)
        .foregroundStyle(AppTheme.primary)
        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))

        if point.isCurrent {
            PointMark(
                x: .value("周期", point.label),
                y: .value("花费", point.major)
            )
            .foregroundStyle(AppTheme.primary)
            .symbolSize(90)
            .annotation(position: .top, spacing: 4) {
                annotationText(point.major)
            }
        }
    }

    private var averageRule: some ChartContent {
        RuleMark(y: .value("平均", averageMajor))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .foregroundStyle(AppTheme.quiet.opacity(0.7))
            .annotation(position: .top, alignment: .leading, spacing: 2) {
                Text("平均 \(Self.shortAmountText(Int((averageMajor * 100).rounded())))")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.quiet)
                    .monospacedDigit()
            }
    }

    private var areaGradient: LinearGradient {
        LinearGradient(
            colors: [AppTheme.primary.opacity(0.28), AppTheme.primary.opacity(0.02)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private func annotationText(_ major: Double) -> some View {
        Text(Self.shortAmountText(Int((major * 100).rounded())))
            .font(.caption2.weight(.bold))
            .foregroundStyle(AppTheme.ink)
            .monospacedDigit()
    }

    private var axisMarks: some AxisContent {
        AxisMarks(values: labels.enumerated().compactMap { index, label in index.isMultiple(of: 2) || labels.count < 7 ? label : nil }) { value in
            AxisValueLabel {
                if let label = value.as(String.self) {
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.muted)
                }
            }
        }
    }

    private static func shortAmountText(_ amountMinor: Int) -> String {
        guard amountMinor > 0 else { return "-" }
        let major = Double(amountMinor) / 100
        if major >= 1000 {
            return String(format: "%.1fk", major / 1000)
        }
        return String(format: "%.0f", major)
    }
}

/// 蛋白质趋势图：柱是当周采购量，线是 4 周滚动。
///
/// 两条都画是有意的——只画柱看不出趋势（低频商品让它锯齿状乱跳），
/// 只画线看不出数据有多稀疏。放一起才知道这条平滑线是从多抖的数据里来的。
/// 注：**不设 private** —— 蛋白质卡已经搬到 `FridgeView`，图表还留在这个文件里
/// （跟统计页其它图表放一起，样式统一），得让隔壁文件用得到。
struct ProteinTrendChart: View {
    let points: [WeeklyProteinPoint]
    var tint: Color = AppTheme.primary

    private struct Row: Identifiable {
        let id: Date
        let label: String
        let weekly: Double
        let rolling: Double?
        let dining: Int
    }

    private var rows: [Row] {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = AppDateFormat.locale
        formatter.timeZone = .current
        formatter.dateFormat = "M/d"
        return points.map { point in
            Row(
                id: point.weekStart,
                label: formatter.string(from: point.weekStart),
                weekly: NSDecimalNumber(decimal: point.proteinGrams).doubleValue,
                rolling: point.rollingProteinGrams.map { NSDecimalNumber(decimal: $0).doubleValue },
                dining: point.diningReceiptCount
            )
        }
    }

    var body: some View {
        Chart {
            ForEach(rows) { row in
                BarMark(
                    x: .value("周", row.label),
                    y: .value("当周采购", row.weekly)
                )
                .foregroundStyle(tint.opacity(0.22))
                .cornerRadius(Radius.chart)
            }
            ForEach(rows.filter { $0.rolling != nil }) { row in
                LineMark(
                    x: .value("周", row.label),
                    y: .value("4 周滚动", row.rolling ?? 0)
                )
                .foregroundStyle(tint)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .symbol {
                    Circle()
                        .fill(tint)
                        .frame(width: 5, height: 5)
                }
            }
        }
        .chartYAxis {
            // 坐标轴是背景信息：标签留边距、网格线压到几乎看不见。
            //
            // **不要强制刻度档数**——试过 `desiredCount: 3`，Charts 为了凑整
            // 把量程从 600 拉到 1000，柱子只剩下半截，比原来更糟。
            // 档数交给它自己挑，只调观感。
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(AppTheme.muted.opacity(0.08))
                AxisValueLabel {
                    if let grams = value.as(Double.self) {
                        Text("\(grams.formatted(.number.precision(.fractionLength(0))))")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.muted.opacity(0.7))
                            .padding(.trailing, Space.xs)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks { value in
                AxisValueLabel {
                    if let label = value.as(String.self) {
                        Text(label)
                            .font(.caption2)
                            .foregroundStyle(AppTheme.muted.opacity(0.7))
                    }
                }
            }
        }
        .accessibilityLabel("蛋白质采购趋势")
    }
}
