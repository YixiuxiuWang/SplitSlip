import SwiftUI
import ReceiptSplitterCore

/// 冰箱库存按食物大类分组。紧迫度是行上的属性，不是分组轴。
///
/// 饮料/主食/调料放着不会坏——标「还能放几天」是问错了问题。
/// 那一列留白，比写「说不准」干净。肉菜果奶才标天数。
///
/// 认不出的进「其他」，不硬塞。已完成单独垫底，方便撤销。
enum FridgeCategory: Int, CaseIterable, Comparable {
    case meat
    case vegetable
    case fruit
    case dairy
    case staple
    case drink
    case condiment
    case other

    var title: String {
        switch self {
        case .meat: "肉"
        case .vegetable: "菜"
        case .fruit: "果"
        case .dairy: "奶蛋"
        case .staple: "主食"
        case .drink: "饮料"
        case .condiment: "调料"
        case .other: "其他"
        }
    }

    var emoji: String {
        switch self {
        case .meat: "🥩"
        case .vegetable: "🥬"
        case .fruit: "🍎"
        case .dairy: "🥛"
        case .staple: "🍚"
        case .drink: "🥤"
        case .condiment: "🧂"
        case .other: "🛒"
        }
    }

    var headerTitle: String { "\(emoji) \(title)" }

    /// 这类东西标天数没有意义。其他有窗口才标，没有就留白。
    var hidesUrgency: Bool {
        switch self {
        case .staple, .drink, .condiment: true
        case .meat, .vegetable, .fruit, .dairy, .other: false
        }
    }

    init(_ kind: PantryFoodKind?) {
        switch kind {
        case .meat: self = .meat
        case .vegetable: self = .vegetable
        case .fruit: self = .fruit
        case .dairy: self = .dairy
        case .staple: self = .staple
        case .drink: self = .drink
        case .condiment: self = .condiment
        case nil: self = .other
        }
    }

    static func < (lhs: FridgeCategory, rhs: FridgeCategory) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

enum FridgeListGroup: Hashable, Comparable {
    case category(FridgeCategory)
    case done

    var title: String {
        switch self {
        case .category(let category): category.headerTitle
        case .done: "已完成"
        }
    }

    static func < (lhs: FridgeListGroup, rhs: FridgeListGroup) -> Bool {
        switch (lhs, rhs) {
        case (.category(let a), .category(let b)): a < b
        case (.category, .done): true
        case (.done, .category): false
        case (.done, .done): false
        }
    }
}

struct FridgeUrgencyRow: Identifiable, Equatable {
    var id: UUID { batch.id }
    let batch: PantryStockBatch
    let group: FridgeListGroup
    let category: FridgeCategory
    let elapsedDays: Int
    /// 还能放几天。超了为负。不会坏的类别为 0。
    let remainingDays: Int
    /// 已过天数 / 窗口天数，夹在 0...1。不是用户填的剩余。
    let progress: Double
    /// 会坏：超了几天 / 还能放几天。不会坏：空。已完成：吃完了 / 扔了。
    let decisionCaption: String
    /// 会坏：买了几天。已完成：哪天吃完。不会坏：空。
    let elapsedCaption: String
    let sourceMark: String?
    /// 肉菜果奶（以及「其他」里有窗口的）才标天数。
    let showsUrgency: Bool

    var isCompleted: Bool { group == .done }
    var isOverdue: Bool { showsUrgency && remainingDays < 0 }
    var showsBar: Bool { showsUrgency && remainingDays <= FridgeUrgency.soonRemainingDays }

    var urgencyTint: Color {
        if isCompleted { return AppTheme.quiet }
        if isOverdue { return AppTheme.negative }
        if remainingDays <= FridgeUrgency.soonRemainingDays {
            return Color(hex: AppTheme.warmHex)
        }
        return AppTheme.muted
    }

    /// 超期的确认结局；已完成的改结局或撤销。可乐不该被点一下就问「没了没了」。
    var opensOutcomeOnTap: Bool { isOverdue || isCompleted }
}

enum FridgeUrgency {
    /// 「这两天」含今天和明天。第 3 天起进度条收起，只留数字。
    static let soonRemainingDays = 2
    /// 超期只留这一周内的。更早的交给上面的批量确认。
    static let recentOverdueDays = 7
    /// 已完成跟记账节奏走：上次买菜之后确认的才列出。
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
        let olderOverdue = all.filter { $0.isOverdue && -$0.remainingDays > recentOverdueDays }
        let completed = all.filter(\.isCompleted)
        let recentCompleted = completed.filter {
            isRecentCompletion($0, now: now, calendar: calendar, lastGroceryReceiptAt: lastGroceryReceiptAt)
        }
        .sorted(by: moreRecentlyConfirmed)
        let visibleCompleted = Array(recentCompleted.prefix(recentCompletedLimit))
        let visibleIds = Set(visibleCompleted.map(\.id))
        let olderCompleted = completed.filter { !visibleIds.contains($0.id) }

        let active = all.filter { !$0.isCompleted && !($0.isOverdue && -$0.remainingDays > recentOverdueDays) }
        let rows = (active + visibleCompleted).sorted {
            if $0.group != $1.group { return $0.group < $1.group }
            if $0.isCompleted { return moreRecentlyConfirmed($0, $1) }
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
    ) -> [(group: FridgeListGroup, rows: [FridgeUrgencyRow])] {
        let order = FridgeCategory.allCases.map(FridgeListGroup.category) + [.done]
        return order.compactMap { group in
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
        let category = FridgeCategory(
            ItemIconProvider.classification(forName: batch.displayName, sourceLine: batch.key).kind
        )
        if batch.state == .confirmed {
            return completedRow(for: batch, category: category, now: now, calendar: calendar)
        }

        let elapsedDays = max(0, days(from: batch.purchasedAt, to: now, calendar: calendar))
        let showsUrgency = !category.hidesUrgency && batch.projectedFinishAt != nil
        let sourceMark = showsUrgency && batch.projectionSource == .shelfLife ? "估" : nil

        guard showsUrgency, let finish = batch.projectedFinishAt else {
            return FridgeUrgencyRow(
                batch: batch,
                group: .category(category),
                category: category,
                elapsedDays: elapsedDays,
                remainingDays: 0,
                progress: 0,
                decisionCaption: "",
                elapsedCaption: "",
                sourceMark: nil,
                showsUrgency: false
            )
        }

        let totalDays = max(1, days(from: batch.purchasedAt, to: finish, calendar: calendar))
        let remainingDays = totalDays - elapsedDays
        let progress = min(1, Double(elapsedDays) / Double(totalDays))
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
            group: .category(category),
            category: category,
            elapsedDays: elapsedDays,
            remainingDays: remainingDays,
            progress: progress,
            decisionCaption: decisionCaption,
            elapsedCaption: elapsedPhrase(elapsedDays),
            sourceMark: sourceMark,
            showsUrgency: true
        )
    }

    private static func completedRow(
        for batch: PantryStockBatch,
        category: FridgeCategory,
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
            category: category,
            elapsedDays: elapsedDays,
            remainingDays: 0,
            progress: 1,
            decisionCaption: decisionCaption,
            elapsedCaption: finishedPhrase(finishedAt, now: now, calendar: calendar),
            sourceMark: nil,
            showsUrgency: false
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
    let sections: [(group: FridgeListGroup, rows: [FridgeUrgencyRow])]
    var olderOverdueCount: Int = 0
    var olderCompletedCount: Int = 0
    let onOpen: (PantryStockBatch) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            if let hint = olderOverdueHint {
                hintLine(hint)
            }
            ForEach(visibleSections, id: \.group) { section in
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text(section.group.title)
                        .font(.fieldLabel)
                        .tracking(0.5)
                        .foregroundStyle(section.group == .done ? AppTheme.quiet : AppTheme.ink)
                    ForEach(section.rows) { row in
                        urgencyRow(row)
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

    private var visibleSections: [(group: FridgeListGroup, rows: [FridgeUrgencyRow])] {
        var result = sections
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

    private func urgencyRow(_ row: FridgeUrgencyRow) -> some View {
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

                if !row.decisionCaption.isEmpty {
                    Text(row.decisionCaption)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(row.urgencyTint)
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(1)
                }

                if row.showsBar || row.isCompleted {
                    urgencyBar(
                        progress: row.progress,
                        color: row.urgencyTint,
                        dashed: row.isCompleted
                    )
                    .layoutPriority(-1)
                }
            }

            if !row.elapsedCaption.isEmpty {
                Text(row.elapsedCaption)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.muted)
            }
        }
        .opacity(row.isCompleted ? 0.55 : 1)
        .contentShape(Rectangle())
        .onTapGesture {
            guard row.opensOutcomeOnTap else { return }
            onOpen(row.batch)
        }
        .contextMenu {
            Button(row.isCompleted ? "改结局" : "没了") { onOpen(row.batch) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(
            row.isCompleted ? "点按可改结局或撤销"
                : row.opensOutcomeOnTap ? "确认这批货的结局" : "长按标记没了"
        )
    }

    private func urgencyBar(progress: Double, color: Color, dashed: Bool) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AppTheme.chipTint)
                if dashed {
                    Capsule()
                        .fill(color.opacity(0.22))
                        .frame(width: proxy.size.width * progress)
                    Capsule()
                        .strokeBorder(color, style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
                } else {
                    Capsule()
                        .fill(color)
                        .frame(width: proxy.size.width * progress)
                }
            }
        }
        .frame(minWidth: 24, idealWidth: 56, maxWidth: 56, minHeight: 7, maxHeight: 7)
    }
}
