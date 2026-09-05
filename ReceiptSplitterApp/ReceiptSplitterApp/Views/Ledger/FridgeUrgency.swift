import SwiftUI
import ReceiptSplitterCore

/// 冰箱页按紧迫度排的列表。横轴时间轴还在，这一层是它的替代方案。
///
/// 分组没有另起一套食物分类：现有 `ReceiptCategory` 是小票级的，
/// 食物级分类要新数据。紧迫度从 `PantryStockBatch` 直接算。
/// 四组对齐现有 State，但把 `inFridge` 按剩余天数拆开——
/// 「还在」里「明天要坏」和「还能放三周」不是同一档关心：
///
/// - `该吃了` = `presumedFinished`（推算日已过，该确认结局）
/// - `这两天` = `inFridge` 且还能放 ≤ 2 天
/// - `还早`   = `inFridge` 且还能放 > 2 天
/// - `说不准` = `unknownCycle`（没有窗口，不编一个进度）
/// - `已完成` = `confirmed`（点错能回来；新列表独立于时间轴）
///
/// 「估」和「已完成」不是同一个维度：「估」说日期哪来的，已完成说这批没了。
/// 确认之后日期以用户为准，不再标「估」。
enum FridgeUrgencyGroup: Int, CaseIterable, Comparable {
    case overdue
    case soon
    case later
    case unknown
    case done

    var title: String {
        switch self {
        case .overdue: "该吃了"
        case .soon: "这两天"
        case .later: "还早"
        case .unknown: "说不准"
        case .done: "已完成"
        }
    }

    /// 该吃了用超支红，这两天用暖色，还早用主题绿。
    /// 预计要坏不能读起来比已经坏了更安心。已完成用静色，别抢「该吃什么」。
    var tint: Color {
        switch self {
        case .overdue: AppTheme.negative
        case .soon: Color(hex: AppTheme.warmHex)
        case .later: AppTheme.primary
        case .unknown: AppTheme.quiet
        case .done: AppTheme.quiet
        }
    }

    static func < (lhs: FridgeUrgencyGroup, rhs: FridgeUrgencyGroup) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct FridgeUrgencyRow: Identifiable, Equatable {
    var id: UUID { batch.id }
    let batch: PantryStockBatch
    let group: FridgeUrgencyGroup
    let elapsedDays: Int
    /// 还能放几天。超了为负。
    let remainingDays: Int
    /// 已过天数 / 窗口天数，夹在 0...1。不是用户填的剩余。
    let progress: Double
    /// 决策信息：超了几天 / 还能放几天。必须完整显示，不能跟「买了」挤在一栏。
    let decisionCaption: String
    /// 背景锚点：买了几天。窄了可以截，不能抢决策句的位置。
    let elapsedCaption: String
    /// 保质期默认值标「估」；复购节奏更可信，不标；没有窗口也不标。
    let sourceMark: String?

    /// 「该吃了」确认结局；「已完成」改结局或撤销。还早的不该被问「没了没了」。
    var opensOutcomeOnTap: Bool { group == .overdue || group == .done }
}

enum FridgeUrgency {
    /// 「这两天」含今天和明天，跟组名对齐。第 3 天起算还早。
    static let soonRemainingDays = 2
    /// 「该吃了」只留这一周内超期的。
    ///
    /// 7 天跟旧时间轴「刚结束的留着当参照」同一扇窗：本周忘了确认的还值得点开，
    /// 31 天前的菠菜已经不是「该吃」，是没人去结的旧账，交给上面的批量确认。
    /// 3 天会把一个长周末漏掉，14 天又会堆成墙。
    static let recentOverdueDays = 7
    /// 已完成跟记账节奏走：上次买菜之后确认的才列出。
    /// 两周没记账时再用 7 天封顶，避免「都确认」堆出另一面墙。
    static let recentCompletedDays = 7
    /// 一眼能扫完的条数。多出来的收成一行出口。
    static let recentCompletedLimit = 4

    struct Listing: Equatable {
        var rows: [FridgeUrgencyRow]
        var olderOverdueCount: Int
        var olderCompletedCount: Int = 0

        var olderOverdueHint: String? {
            guard olderOverdueCount > 0 else { return nil }
            return "另有 \(olderOverdueCount) 样更早的 · 用上面一次确认"
        }

        var olderCompletedHint: String? {
            guard olderCompletedCount > 0 else { return nil }
            return "另有 \(olderCompletedCount) 样更早吃完的"
        }
    }

    static func listing(
        from batches: [PantryStockBatch],
        now: Date,
        calendar: Calendar,
        lastGroceryReceiptAt: Date? = nil
    ) -> Listing {
        let all = batches.compactMap { row(for: $0, now: now, calendar: calendar) }
        let olderOverdue = all.filter { $0.group == .overdue && -$0.remainingDays > recentOverdueDays }
        let completed = all.filter { $0.group == .done }
        let recentCompleted = completed.filter {
            isRecentCompletion($0, now: now, calendar: calendar, lastGroceryReceiptAt: lastGroceryReceiptAt)
        }
        .sorted(by: moreRecentlyConfirmed)
        let visibleCompleted = Array(recentCompleted.prefix(recentCompletedLimit))
        let visibleIds = Set(visibleCompleted.map(\.id))
        let olderCompleted = completed.filter { !visibleIds.contains($0.id) }

        let rows = (all.filter { $0.group != .overdue && $0.group != .done }
            + all.filter { $0.group == .overdue && -$0.remainingDays <= recentOverdueDays }
            + visibleCompleted)
            .sorted {
                if $0.group != $1.group { return $0.group < $1.group }
                if $0.group == .done { return moreRecentlyConfirmed($0, $1) }
                if $0.remainingDays != $1.remainingDays {
                    return $0.remainingDays < $1.remainingDays
                }
                return $0.batch.displayName < $1.batch.displayName
            }
        return Listing(
            rows: rows,
            olderOverdueCount: olderOverdue.count,
            olderCompletedCount: olderCompleted.count
        )
    }

    static func rows(
        from batches: [PantryStockBatch],
        now: Date,
        calendar: Calendar
    ) -> [FridgeUrgencyRow] {
        listing(from: batches, now: now, calendar: calendar).rows
    }

    static func sections(
        from rows: [FridgeUrgencyRow]
    ) -> [(group: FridgeUrgencyGroup, rows: [FridgeUrgencyRow])] {
        FridgeUrgencyGroup.allCases.compactMap { group in
            let items = rows.filter { $0.group == group }
            guard !items.isEmpty else { return nil }
            return (group, items)
        }
    }

    private static func isRecentCompletion(
        _ row: FridgeUrgencyRow,
        now: Date,
        calendar: Calendar,
        lastGroceryReceiptAt: Date?
    ) -> Bool {
        guard let confirmedAt = row.batch.record?.updatedAt else { return false }
        let weekAgo = calendar.date(byAdding: .day, value: -recentCompletedDays, to: now) ?? now
        let floor = [lastGroceryReceiptAt, weekAgo].compactMap { $0 }.max() ?? weekAgo
        return calendar.startOfDay(for: confirmedAt) >= calendar.startOfDay(for: floor)
    }

    private static func moreRecentlyConfirmed(_ lhs: FridgeUrgencyRow, _ rhs: FridgeUrgencyRow) -> Bool {
        let left = lhs.batch.record?.updatedAt ?? .distantPast
        let right = rhs.batch.record?.updatedAt ?? .distantPast
        if left != right { return left > right }
        return lhs.batch.displayName < rhs.batch.displayName
    }

    private static func row(
        for batch: PantryStockBatch,
        now: Date,
        calendar: Calendar
    ) -> FridgeUrgencyRow? {
        if batch.state == .confirmed {
            return completedRow(for: batch, now: now, calendar: calendar)
        }

        let elapsedDays = max(0, days(from: batch.purchasedAt, to: now, calendar: calendar))
        let sourceMark = batch.projectionSource == .shelfLife ? "估" : nil
        let elapsedCaption = elapsedPhrase(elapsedDays)

        guard let finish = batch.projectedFinishAt else {
            return FridgeUrgencyRow(
                batch: batch,
                group: .unknown,
                elapsedDays: elapsedDays,
                remainingDays: 0,
                progress: 0,
                decisionCaption: "还没看出节奏",
                elapsedCaption: elapsedCaption,
                sourceMark: sourceMark
            )
        }

        let totalDays = max(1, days(from: batch.purchasedAt, to: finish, calendar: calendar))
        let remainingDays = totalDays - elapsedDays
        let progress = min(1, Double(elapsedDays) / Double(totalDays))
        let group: FridgeUrgencyGroup
        if batch.state == .presumedFinished || remainingDays < 0 {
            group = .overdue
        } else if remainingDays <= soonRemainingDays {
            group = .soon
        } else {
            group = .later
        }

        let decisionCaption: String
        if remainingDays < 0 {
            decisionCaption = "超了 \(-remainingDays) 天"
        } else if remainingDays == 0 {
            decisionCaption = "今天该吃"
        } else {
            decisionCaption = "还能放 \(remainingDays) 天"
        }

        return FridgeUrgencyRow(
            batch: batch,
            group: group,
            elapsedDays: elapsedDays,
            remainingDays: remainingDays,
            progress: progress,
            decisionCaption: decisionCaption,
            elapsedCaption: elapsedCaption,
            sourceMark: sourceMark
        )
    }

    private static func completedRow(
        for batch: PantryStockBatch,
        now: Date,
        calendar: Calendar
    ) -> FridgeUrgencyRow {
        let finishedAt = batch.record?.finishedAt ?? batch.projectedFinishAt ?? batch.purchasedAt
        let elapsedDays = max(0, days(from: batch.purchasedAt, to: now, calendar: calendar))
        let wasted = batch.record?.wastedFraction ?? 0
        let decisionCaption: String
        if wasted > 0 {
            let percent = (wasted * 100).formatted(.number.precision(.fractionLength(0)))
            decisionCaption = "扔了 \(percent)%"
        } else {
            decisionCaption = "吃完了"
        }
        return FridgeUrgencyRow(
            batch: batch,
            group: .done,
            elapsedDays: elapsedDays,
            remainingDays: 0,
            progress: 1,
            decisionCaption: decisionCaption,
            elapsedCaption: finishedPhrase(finishedAt, now: now, calendar: calendar),
            sourceMark: nil
        )
    }

    private static func elapsedPhrase(_ days: Int) -> String {
        days == 0 ? "今天买的" : "买了 \(days) 天"
    }

    private static func finishedPhrase(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "今天吃完" }
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        return "\(month)月\(day)日吃完"
    }

    private static func days(from: Date, to: Date, calendar: Calendar) -> Int {
        calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: from),
            to: calendar.startOfDay(for: to)
        ).day ?? 0
    }
}

struct FridgeUrgencyList: View {
    let sections: [(group: FridgeUrgencyGroup, rows: [FridgeUrgencyRow])]
    var olderOverdueCount: Int = 0
    var olderCompletedCount: Int = 0
    let onOpen: (PantryStockBatch) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            ForEach(visibleSections, id: \.group) { section in
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text(section.group.title)
                        .font(.fieldLabel)
                        .tracking(0.5)
                        .foregroundStyle(section.group.tint)
                    ForEach(section.rows) { row in
                        urgencyRow(row, group: section.group)
                    }
                    if section.group == .overdue, let hint = olderOverdueHint {
                        hintLine(hint)
                    }
                    if section.group == .done, let hint = olderCompletedHint {
                        hintLine(hint)
                    }
                }
            }
        }
    }

    private var olderOverdueHint: String? {
        FridgeUrgency.Listing(rows: [], olderOverdueCount: olderOverdueCount).olderOverdueHint
    }

    private var olderCompletedHint: String? {
        FridgeUrgency.Listing(
            rows: [],
            olderOverdueCount: 0,
            olderCompletedCount: olderCompletedCount
        ).olderCompletedHint
    }

    /// 更早的超期 / 已完成全被滤掉时，组头还在，否则「另有 N 样」没处挂。
    private var visibleSections: [(group: FridgeUrgencyGroup, rows: [FridgeUrgencyRow])] {
        var result = sections
        if olderOverdueCount > 0, !result.contains(where: { $0.group == .overdue }) {
            result = [(.overdue, [])] + result
        }
        if olderCompletedCount > 0, !result.contains(where: { $0.group == .done }) {
            result.append((.done, []))
        }
        return result
    }

    private func hintLine(_ hint: String) -> some View {
        Text(hint)
            .font(.caption)
            .foregroundStyle(AppTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func urgencyRow(_ row: FridgeUrgencyRow, group: FridgeUrgencyGroup) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: Space.sm) {
                HStack(spacing: 4) {
                    Text(row.batch.displayName)
                        .font(.rowTitle)
                        .foregroundStyle(AppTheme.ink)
                        .lineLimit(1)
                    if row.sourceMark != nil {
                        Text("估")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.quiet)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(AppTheme.chipTint)
                            .clipShape(Capsule())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(row.decisionCaption)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(group.tint)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)

                urgencyBar(
                    progress: row.progress,
                    color: group.tint,
                    visible: group != .unknown,
                    dashed: group == .done
                )
                    .layoutPriority(-1)
            }

            Text(row.elapsedCaption)
                .font(.caption2)
                .foregroundStyle(AppTheme.muted)
        }
        .opacity(group == .done ? 0.55 : 1)
        .contentShape(Rectangle())
        .onTapGesture {
            guard row.opensOutcomeOnTap else { return }
            onOpen(row.batch)
        }
        .contextMenu {
            Button(group == .done ? "改结局" : "没了") { onOpen(row.batch) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(
            group == .done ? "点按可改结局或撤销"
                : row.opensOutcomeOnTap ? "确认这批货的结局" : "长按标记没了"
        )
    }

    private func urgencyBar(progress: Double, color: Color, visible: Bool, dashed: Bool) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AppTheme.chipTint)
                if visible, dashed {
                    Capsule()
                        .fill(color.opacity(0.22))
                        .frame(width: proxy.size.width * progress)
                    Capsule()
                        .strokeBorder(color, style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
                } else if visible {
                    Capsule()
                        .fill(color)
                        .frame(width: proxy.size.width * progress)
                }
            }
        }
        // 窄屏 / 超大字号时决策句优先完整显示，条子先让。
        .frame(minWidth: 24, idealWidth: 56, maxWidth: 56, minHeight: 7, maxHeight: 7)
    }
}
