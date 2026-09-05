import SwiftUI
import ReceiptSplitterCore

/// 冰箱：现在有什么、什么时候吃完、以及从采购推出来的蛋白质趋势。
///
/// **是统计页的平级视图，不是子页**——同一批小票，一边看花了多少钱，
/// 一边看吃了多少，两者对等。底部导航仍然是四个 tab，靠统计页顶部的
/// 「花费 / 冰箱」开关切换。
///
/// 所以这里只产出内容：滚动容器、背景、标签栏留白都由 `SpendStatsView` 统一提供。
/// 自己再套一层 ScrollView 会嵌套滚动，两套 chrome 打架。
struct FridgeView: View {
    let viewModel: LedgerViewModel
    /// 库存状态、「今天」、蛋白质周窗的基准。产品走真实现在。
    var now: Date = .now

    @State private var includeNonPerishable: Bool
    @State private var editingBatch: PantryStockBatch?
    @State private var estimationState: EstimationState = .idle
    @ScaledMetric(relativeTo: .caption) private var trendChartHeight: CGFloat = 152

    init(
        viewModel: LedgerViewModel,
        now: Date = .now,
        // 只给快照覆盖「说不准」那一组用。产品默认关着，米面不进冰箱。
        initialIncludeNonPerishable: Bool = false
    ) {
        self.viewModel = viewModel
        self.now = now
        _includeNonPerishable = State(initialValue: initialIncludeNonPerishable)
        _editingBatch = State(initialValue: nil)
        _estimationState = State(initialValue: .idle)
    }

    enum EstimationState: Equatable {
        case idle
        case running
        case done(filled: Int, skipped: Int)
        case failed(String)
    }

    /// 各卡的身份色。**都搭在主题绿上，不是取代它**——
    /// 页面底色、控件、标签栏仍然是那身绿，各卡的色只落在头部图标和主数字上。
    /// 取值全部来自既有调色板。
    private static let stockTint = Color(hex: AppTheme.selfHex)      // 青绿：生鲜
    private static let timelineTint = AppTheme.primary               // 主题绿：结构性的那张
    private static let proteinTint = Color(hex: AppTheme.warmHex)    // 暖橙：吃进去的能量
    private static let nutritionTint = Color(hex: AppTheme.benHex)   // 紫：模型算出来的

    private var batches: [PantryStockBatch] {
        viewModel.pantryStockBatches(includeNonPerishable: includeNonPerishable, asOf: now)
    }

    /// 时间轴上该出现的批次：还在冰箱里的，加上刚结束不久的那些。
    private var timelineBatches: [PantryStockBatch] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -7, to: now) ?? now
        return batches.filter { batch in
            switch batch.state {
            case .inFridge, .unknownCycle:
                return true
            case .confirmed, .presumedFinished:
                return (batch.finishAt ?? batch.purchasedAt) >= cutoff
            }
        }
    }

    /// 上次买菜的日子。已完成列表跟着这次入账重置，不跟「最近 N 天」硬切。
    private var lastGroceryReceiptAt: Date? {
        viewModel.receipts
            .filter { $0.category != .dining }
            .map(\.date)
            .max()
    }

    private var presumed: [PantryStockBatch] {
        batches.filter { $0.state == .presumedFinished }
    }
    private var inFridge: [PantryStockBatch] {
        batches.filter { $0.state == .inFridge || $0.state == .unknownCycle }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            summaryCard.cardEntrance(0)
            urgencyCard.cardEntrance(1)
            timelineCard.cardEntrance(2)
            proteinCard.cardEntrance(3)
            nutritionCard.cardEntrance(4)
        }
        // 用 fullScreenCover + 透明背景托浮层：这样虚化层能盖满整屏（含标签栏），
        // 卡片自己居中浮着。换成 .sheet 就只能贴在底边，且盖不住标签栏。
        .fullScreenCover(item: $editingBatch) { batch in
            StockOutcomePanel(batch: batch) { record in
                viewModel.upsertPantryStockRecord(record)
            } onClear: {
                viewModel.clearPantryStockRecord(receiptItemId: batch.id)
            }
            .presentationBackground(.clear)
        }
    }

    // MARK: - 概况

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            CardHeader(icon: "refrigerator", title: "冰箱", tint: Self.stockTint)

            VStack(alignment: .leading, spacing: Space.sm) {
                Text("冰箱里现有")
                    .font(.fieldLabel)
                    .tracking(0.5)
                    .foregroundStyle(AppTheme.muted)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(inFridge.count)")
                        .displayNumber()
                        .foregroundStyle(Self.stockTint)
                        .contentTransition(.numericText())
                    Text("样")
                        .font(.fieldLabel)
                        .foregroundStyle(AppTheme.muted)
                    Spacer()
                }
            }

            if let rate = viewModel.pantryWasteRate(asOf: now) {
                Label("按你确认过的记录，大约 \((rate * 100).formatted(.number.precision(.fractionLength(0))))% 被扔掉了",
                      systemImage: "trash")
                    .font(.caption)
                    .foregroundStyle(AppTheme.muted)
            } else {
                Text("确认几批之后就能算出你的浪费率，到时候不用再一条条问。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.muted)
            }

            // 一次确认掉所有「按推算早该吃完」的批次。
            // 一条条点是体力活，而绝大多数的答案就是「吃完了」。
            if !presumed.isEmpty {
                Button {
                    withAnimation(.easeOut(duration: 0.25)) {
                        _ = viewModel.confirmAllPresumedFinished()
                    }
                } label: {
                    HStack(spacing: Space.sm) {
                        Image(systemName: "checkmark.circle.fill")
                        Text("\(presumed.count) 样按推算该吃完了 · 都确认")
                            .font(.rowTitle)
                        Spacer()
                    }
                    .foregroundStyle(Self.stockTint)
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.md)
                    .background(Self.stockTint.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Toggle("连米面调料一起看", isOn: $includeNonPerishable)
                .font(.footnote)
                .tint(AppTheme.primary)
        }
        .appCard(cornerRadius: 24, padding: 22)
    }

    // MARK: - 紧迫度列表

    private var urgencyCard: some View {
        let listing = FridgeUrgency.listing(
            from: batches,
            now: now,
            calendar: .current,
            lastGroceryReceiptAt: lastGroceryReceiptAt
        )
        let sections = FridgeUrgency.sections(from: listing.rows)
        return VStack(alignment: .leading, spacing: 14) {
            CardHeader(icon: "fork.knife", title: "该吃什么", tint: Self.timelineTint) {
                Text("剩余是算出来的")
                    .font(.supporting)
                    .foregroundStyle(AppTheme.muted)
            }

            if sections.isEmpty, listing.olderOverdueCount == 0, listing.olderCompletedCount == 0 {
                Text(batches.isEmpty
                     ? (includeNonPerishable
                        ? "还没有采购记录。"
                        : "最近没买过生鲜。米面调料几乎不会坏，默认不列在这儿——想看就打开上面的开关。")
                     : "冰箱是空的——买的东西按推算都吃完了。")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
            } else {
                FridgeUrgencyList(
                    sections: sections,
                    olderOverdueCount: listing.olderOverdueCount,
                    olderCompletedCount: listing.olderCompletedCount
                ) { batch in
                    editingBatch = batch
                }
            }
        }
        .appCard(cornerRadius: 24, padding: 22)
    }

    // MARK: - 时间轴

    private var timelineCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardHeader(icon: "calendar.day.timeline.left", title: "时间轴", tint: Self.timelineTint) {
                Text("点条子确认，拖右端改日期")
                    .font(.supporting)
                    .foregroundStyle(AppTheme.muted)
            }

            if timelineBatches.isEmpty {
                Text(batches.isEmpty
                     ? (includeNonPerishable
                        ? "还没有采购记录。"
                        : "最近没买过生鲜。米面调料几乎不会坏，默认不列在这儿——想看就打开上面的开关。")
                     : "冰箱是空的——买的东西按推算都吃完了。")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
            } else {
                StockTimeline(batches: Array(timelineBatches.prefix(12)), now: now) { batch in
                    editingBatch = batch
                } onFinishDateChanged: { batch, date in
                    viewModel.upsertPantryStockRecord(
                        PantryStockRecord(
                            receiptItemId: batch.id,
                            finishedAt: date,
                            wastedFraction: batch.record?.wastedFraction ?? 0
                        )
                    )
                }
            }
        }
        .appCard(cornerRadius: 24, padding: 22)
    }

    // MARK: - 蛋白质趋势

    private var proteinCard: some View {
        let points = PantryProteinTrend.weekly(
            receipts: viewModel.receipts,
            items: viewModel.receiptItems,
            shares: viewModel.itemShares,
            profiles: viewModel.pantryProfiles,
            selfPersonId: viewModel.selfPerson.id,
            weeks: 8,
            asOf: now
        )
        let latestRolling = points.last?.rollingProteinGrams
            .map { NSDecimalNumber(decimal: $0).doubleValue }
        let recentCoverage = points.suffix(4).compactMap(\.coverage)
        let averageCoverage = recentCoverage.isEmpty
            ? nil
            : recentCoverage.reduce(0, +) / Double(recentCoverage.count)
        let diningCount = points.suffix(4).reduce(0) { $0 + $1.diningReceiptCount }

        return VStack(alignment: .leading, spacing: 14) {
            CardHeader(icon: "figure.strengthtraining.traditional", title: "蛋白质采购", tint: Self.proteinTint) {
                Text("4 周滚动")
                    .font(.supporting)
                    .foregroundStyle(AppTheme.muted)
            }

            if let latestRolling, latestRolling > 0 {
                // 主数字用**每天**：人是按天想吃了多少的，
                // 「409 g/周」得先心算除以 7 才有概念。周量退到右边当参考——
                // 它仍然是算出来的那个量，只是不该占主位。
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text((latestRolling / 7).formatted(.number.precision(.fractionLength(0))))
                        .displayNumber()
                        .foregroundStyle(Self.proteinTint)
                    Text("g / 天")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppTheme.muted)
                    Spacer()
                    Text("约 \(latestRolling.formatted(.number.precision(.fractionLength(0)))) g/周")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.muted)
                }

                ProteinTrendChart(points: points, tint: Self.proteinTint)
                    .frame(height: trendChartHeight)

                VStack(alignment: .leading, spacing: 6) {
                    if let averageCoverage {
                        contextRow(
                            icon: "chart.pie",
                            text: "近 4 周食品支出里 \((averageCoverage * 100).formatted(.number.precision(.fractionLength(0))))% 算得出蛋白质"
                                + (averageCoverage < 0.7 ? "，其余的还没填档案，所以这是下限" : "")
                        )
                    }
                    if diningCount > 0 {
                        contextRow(icon: "fork.knife",
                                   text: "近 4 周下馆子 \(diningCount) 次，那几顿不在这个数里")
                    }
                }
            } else {
                Text(viewModel.pantryProfiles.isEmpty
                     ? "还没有商品档案。用下面的「自动估算」补齐营养，这里就能算了。"
                     : "还不够算——攒够 4 周的买菜记录才有滚动趋势。")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
            }
        }
        .appCard(cornerRadius: 24, padding: 22)
    }

    private func contextRow(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(AppTheme.muted)
            Text(text)
                .font(.caption)
                .foregroundStyle(AppTheme.muted)
        }
    }

    // MARK: - 自动估算营养

    private var nutritionCard: some View {
        let gaps = viewModel.pantryProfileGaps
        let estimated = viewModel.pantryProfiles.filter { $0.source == .estimated }.count

        return VStack(alignment: .leading, spacing: Space.md) {
            CardHeader(icon: "sparkles", title: "营养数据", tint: Self.nutritionTint)

            Text("每 100g 多少蛋白是固有属性，让模型估一遍就行。认不出的留空，不瞎编。")
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)

            if estimated > 0 {
                Text("其中 \(estimated) 条是估出来的，在商品档案里能看到标记，也能改。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.muted)
            }

            switch estimationState {
            case .running:
                HStack(spacing: Space.sm) {
                    ProgressView()
                    Text("正在估算…").font(.footnote).foregroundStyle(AppTheme.muted)
                }
            case .done(let filled, let skipped):
                Label(skipped > 0
                      ? "补上 \(filled) 条，另有 \(skipped) 条模型认不出来，得手填"
                      : "补上 \(filled) 条",
                      systemImage: "checkmark.circle")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.primary)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            case .idle:
                EmptyView()
            }

            Button {
                Task { await runEstimation(for: gaps) }
            } label: {
                Text(gaps.isEmpty ? "档案都齐了" : "自动估算 \(gaps.count) 个商品")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.md)
                    .background(Self.nutritionTint.opacity(0.14))
                    .foregroundStyle(Self.nutritionTint)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(gaps.isEmpty || estimationState == .running)
        }
        .appCard(cornerRadius: 24, padding: 22)
    }

    private func runEstimation(for gaps: [PantryProfileGap]) async {
        guard !gaps.isEmpty else { return }
        estimationState = .running
        do {
            guard let apiKey = try KeychainAPIKeyStore().loadAPIKey(), !apiKey.isEmpty else {
                estimationState = .failed(NutritionEstimatorError.missingAPIKey.localizedDescription)
                return
            }
            let requests = gaps.map { gap in
                NutritionEstimator.Request(
                    strictKey: gap.strictKey,
                    looseKey: gap.looseKey,
                    displayName: gap.displayName,
                    sourceLine: sourceLine(forStrictKey: gap.strictKey),
                    packSizeText: gap.packSize.map {
                        "\(NSDecimalNumber(decimal: $0.value).doubleValue.formatted()) \($0.unit.rawValue.uppercased())"
                    }
                )
            }
            let profiles = try await NutritionEstimator(apiKey: apiKey).estimate(requests)
            let applied = viewModel.applyEstimatedProfiles(profiles)
            estimationState = .done(filled: applied, skipped: max(0, gaps.count - applied))
        } catch {
            estimationState = .failed(error.localizedDescription)
        }
    }

    /// 找回这个商品的原始英文行——英文比翻译过的中文名可靠，模型认得更准。
    private func sourceLine(forStrictKey key: String) -> String? {
        viewModel.receiptItems.first { item in
            PantryItemKeyBuilder.make(sourceLine: item.sourceLineReference,
                                      fallbackName: item.name).strict == key
        }?.sourceLineReference
    }
}
