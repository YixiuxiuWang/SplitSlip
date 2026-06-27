import SwiftUI
import ReceiptSplitterCore

struct SpendStatsView: View {
    let viewModel: LedgerViewModel
    let settingsViewModel: SettingsViewModel
    @State private var selectedCurrency: Currency = .usd
    @State private var period: StatsPeriod = .week
    @ScaledMetric(relativeTo: .caption) private var trendBarMaxHeight: CGFloat = 96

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
                VStack(alignment: .leading, spacing: 22) {
                    header
                    if viewModel.receipts.isEmpty {
                        emptyState
                    } else {
                        summaryCard
                        budgetCard
                        trendCard
                        categoryCard
                        merchantCard
                        itemsCard
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 32)
            }
            .appScreenBackground()
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("统计")
                    .font(.largeTitle.weight(.bold))
                Text("按小票消费日期统计我的花费")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
            }
            HStack(spacing: 12) {
                CurrencySegmentedControl(selection: $selectedCurrency)
                Picker("周期", selection: $period) {
                    ForEach(StatsPeriod.allCases, id: \.self) { period in
                        Text(period.title).tag(period)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 110)
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            "还没有花费数据",
            systemImage: "chart.pie",
            description: Text("记几笔账后，这里会显示花费、趋势和排行")
        )
        .padding(.top, 40)
    }

    private var summaryCard: some View {
        let current = currentSpendMinor
        let previous = previousSpendMinor
        let stats = viewModel.myReceiptStats(in: currentInterval, currency: selectedCurrency)

        return VStack(alignment: .leading, spacing: 14) {
            Text(period.currentLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.muted)
            Text(Money(minorUnits: current, currency: selectedCurrency).displayString)
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())

            HStack(spacing: 18) {
                comparisonLabel(current: current, previous: previous)
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("\(stats.receiptCount) 单")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    Text("平均 \(Money(minorUnits: stats.averageMinor, currency: selectedCurrency).displayString)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.muted)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: 24, padding: 22)
    }

    private func comparisonLabel(current: Int, previous: Int) -> some View {
        let text: String
        let color: Color
        if previous == 0 && current == 0 {
            text = "暂无花费"
            color = AppTheme.muted
        } else if previous == 0 {
            text = "\(period.previousLabel)无花费"
            color = AppTheme.muted
        } else {
            let deltaPercent = (current - previous) * 100 / previous
            if deltaPercent > 0 {
                text = "较\(period.previousLabel) ↑\(deltaPercent)%"
                color = AppTheme.negative
            } else if deltaPercent < 0 {
                text = "较\(period.previousLabel) ↓\(-deltaPercent)%"
                color = AppTheme.primary
            } else {
                text = "与\(period.previousLabel)持平"
                color = AppTheme.muted
            }
        }
        return Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(color)
            .monospacedDigit()
    }

    private var trendCard: some View {
        let amounts = intervals.map { viewModel.mySpendMinor(in: $0, currency: selectedCurrency) }
        let maxAmount = max(amounts.max() ?? 0, 1)

        return VStack(alignment: .leading, spacing: 14) {
            Text(period == .week ? "最近 6 周" : "最近 6 个月")
                .font(.title3.weight(.bold))

            HStack(alignment: .bottom, spacing: 12) {
                ForEach(Array(intervals.enumerated()), id: \.offset) { index, interval in
                    let isCurrent = index == intervals.count - 1
                    VStack(spacing: 6) {
                        Text(shortAmountText(amounts[index]))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(isCurrent ? AppTheme.ink : AppTheme.quiet)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Capsule()
                            .fill(isCurrent ? AppTheme.primary : AppTheme.chipTint)
                            .frame(height: max(6, trendBarMaxHeight * CGFloat(amounts[index]) / CGFloat(maxAmount)))
                            .frame(maxWidth: .infinity)
                        Text(Self.label(for: interval, period: period))
                            .font(.caption2)
                            .foregroundStyle(AppTheme.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                }
            }
            .frame(height: trendBarMaxHeight + 44, alignment: .bottom)
        }
        .appCard(cornerRadius: 24, padding: 22)
    }

    @ViewBuilder
    private var budgetCard: some View {
        if period == .month,
           let budgetMinor = settingsViewModel.monthlyBudgetMinor(for: selectedCurrency),
           budgetMinor > 0 {
            let spent = currentSpendMinor
            let ratio = min(Double(spent) / Double(budgetMinor), 1)
            let over = spent > budgetMinor
            let remaining = budgetMinor - spent
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("本月预算")
                        .font(.title3.weight(.bold))
                    Spacer()
                    Text(Money(minorUnits: budgetMinor, currency: selectedCurrency).displayString)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.muted)
                        .monospacedDigit()
                }
                GeometryReader { proxy in
                    Capsule()
                        .fill(AppTheme.chipTint)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(over ? AppTheme.negative : AppTheme.primary)
                                .frame(width: proxy.size.width * ratio)
                        }
                }
                .frame(height: 8)
                HStack {
                    Text("已用 \(Money(minorUnits: spent, currency: selectedCurrency).displayString)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.muted)
                    Spacer()
                    Text(over
                         ? "超支 \(Money(minorUnits: spent - budgetMinor, currency: selectedCurrency).displayString)"
                         : "结余 \(Money(minorUnits: remaining, currency: selectedCurrency).displayString)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(over ? AppTheme.negative : AppTheme.primary)
                        .monospacedDigit()
                }
            }
            .appCard(cornerRadius: 24, padding: 22)
        }
    }

    @ViewBuilder
    private var categoryCard: some View {
        let categories = viewModel.categorySpends(in: currentInterval, currency: selectedCurrency)
        if !categories.isEmpty {
            let maxAmount = max(categories.first?.amountMinor ?? 0, 1)
            VStack(alignment: .leading, spacing: 14) {
                Text("分类排行")
                    .font(.title3.weight(.bold))
                ForEach(categories) { entry in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: entry.category.symbolName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.primary)
                                .frame(width: 24, height: 24)
                                .background(AppTheme.chipTint)
                                .clipShape(Circle())
                            Text(entry.category.displayName)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Text(Money(minorUnits: entry.amountMinor, currency: selectedCurrency).displayString)
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                        }
                        GeometryReader { proxy in
                            Capsule()
                                .fill(AppTheme.chipTint)
                                .overlay(alignment: .leading) {
                                    Capsule()
                                        .fill(AppTheme.primary.opacity(0.8))
                                        .frame(width: proxy.size.width * CGFloat(entry.amountMinor) / CGFloat(maxAmount))
                                }
                        }
                        .frame(height: 6)
                    }
                }
            }
            .appCard(cornerRadius: 24, padding: 22)
        }
    }

    @ViewBuilder
    private var merchantCard: some View {
        let merchants = viewModel.merchantSpends(in: currentInterval, currency: selectedCurrency)
        if !merchants.isEmpty {
            let maxAmount = max(merchants.first?.amountMinor ?? 0, 1)
            VStack(alignment: .leading, spacing: 14) {
                Text("商家排行")
                    .font(.title3.weight(.bold))
                ForEach(merchants) { merchant in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(merchant.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Text(Money(minorUnits: merchant.amountMinor, currency: selectedCurrency).displayString)
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                        }
                        GeometryReader { proxy in
                            Capsule()
                                .fill(AppTheme.chipTint)
                                .overlay(alignment: .leading) {
                                    Capsule()
                                        .fill(AppTheme.primary.opacity(0.8))
                                        .frame(width: proxy.size.width * CGFloat(merchant.amountMinor) / CGFloat(maxAmount))
                                }
                        }
                        .frame(height: 6)
                    }
                }
            }
            .appCard(cornerRadius: 24, padding: 22)
        }
    }

    @ViewBuilder
    private var itemsCard: some View {
        let items = viewModel.topItemSpends(in: currentInterval, currency: selectedCurrency)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("常买商品")
                    .font(.title3.weight(.bold))
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        Text(item.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("×\(item.count)")
                            .font(.caption.weight(.semibold))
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
            .appCard(cornerRadius: 24, padding: 22)
        }
    }

    private var intervals: [DateInterval] {
        switch period {
        case .week:
            LedgerViewModel.recentNaturalWeeks(count: 6)
        case .month:
            LedgerViewModel.recentNaturalMonths(count: 6)
        }
    }

    private var currentInterval: DateInterval {
        intervals.last ?? DateInterval(start: .now, duration: 0)
    }

    private var currentSpendMinor: Int {
        viewModel.mySpendMinor(in: currentInterval, currency: selectedCurrency)
    }

    private var previousSpendMinor: Int {
        let all = intervals
        guard all.count >= 2 else { return 0 }
        return viewModel.mySpendMinor(in: all[all.count - 2], currency: selectedCurrency)
    }

    private func shortAmountText(_ amountMinor: Int) -> String {
        guard amountMinor > 0 else { return "-" }
        let major = Double(amountMinor) / 100
        if major >= 1000 {
            return String(format: "%.1fk", major / 1000)
        }
        return String(format: "%.0f", major)
    }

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
