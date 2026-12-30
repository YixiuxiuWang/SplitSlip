import SwiftUI
import ReceiptSplitterCore

/// 冰箱库存只分三段：容易坏、不容易坏、已吃完。
///
/// 食物 emoji 留在行内当锚点，不再拿来分组。会不会坏看保质期表，
/// 认错了长按改，结果写进档案，下次同一种东西自动对。
enum FridgeListGroup: Int, CaseIterable, Comparable {
    case perishable
    case stable
    case done

    var title: String {
        switch self {
        case .perishable: "容易坏"
        case .stable: "不容易坏"
        case .done: "已吃完"
        }
    }

    static func < (lhs: FridgeListGroup, rhs: FridgeListGroup) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct FridgeUrgencyRow: Identifiable, Equatable {
    var id: UUID { batch.id }
    let batch: PantryStockBatch
    let group: FridgeListGroup
    let elapsedDays: Int
    let remainingDays: Int
    let progress: Double
    let decisionCaption: String
    let elapsedCaption: String
    let sourceMark: String?
    let showsUrgency: Bool
    let icon: String

    var isCompleted: Bool { group == .done }
    var isOverdue: Bool { showsUrgency && remainingDays < 0 }
    var showsBar: Bool { showsUrgency && remainingDays <= FridgeUrgency.soonRemainingDays }

    var urgencyTint: Color {
        if isCompleted { return AppTheme.quiet }
        if isOverdue { return AppTheme.negative }
        if remainingDays <= FridgeUrgency.soonRemainingDays {
            return AppTheme.paletteColor(AppTheme.warmHex)
        }
        return AppTheme.muted
    }
}

enum FridgeUrgency {
    static let soonRemainingDays = 2
    static let recentOverdueDays = 7
    static let recentCompletedDays = 7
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
        lastGroceryReceiptAt: Date? = nil,
        profiles: [PantryProfile] = []
    ) -> Listing {
        let all = batches.compactMap { row(for: $0, now: now, calendar: calendar, profiles: profiles) }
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
        calendar: Calendar,
        profiles: [PantryProfile] = []
    ) -> [FridgeUrgencyRow] {
        listing(from: batches, now: now, calendar: calendar, profiles: profiles).rows
    }

    static func sections(
        from rows: [FridgeUrgencyRow]
    ) -> [(group: FridgeListGroup, rows: [FridgeUrgencyRow])] {
        FridgeListGroup.allCases.compactMap { group in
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
        calendar: Calendar,
        profiles: [PantryProfile]
    ) -> FridgeUrgencyRow? {
        let perishable = PantryProfileResolver.isPerishable(
            name: batch.displayName,
            sourceLine: batch.key,
            looseKey: batch.key,
            profiles: profiles
        )
        let icon = ItemIconProvider.icon(forName: batch.displayName, sourceLine: batch.key)
        if batch.state == .confirmed {
            return completedRow(for: batch, now: now, calendar: calendar, icon: icon)
        }

        let elapsedDays = max(0, days(from: batch.purchasedAt, to: now, calendar: calendar))
        let showsUrgency = perishable && batch.projectedFinishAt != nil
        let sourceMark = showsUrgency && batch.projectionSource == .shelfLife ? "估" : nil
        let group: FridgeListGroup = perishable ? .perishable : .stable

        guard showsUrgency, let finish = batch.projectedFinishAt else {
            return FridgeUrgencyRow(
                batch: batch,
                group: group,
                elapsedDays: elapsedDays,
                remainingDays: 0,
                progress: 0,
                decisionCaption: "",
                elapsedCaption: "",
                sourceMark: nil,
                showsUrgency: false,
                icon: icon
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
            group: group,
            elapsedDays: elapsedDays,
            remainingDays: remainingDays,
            progress: progress,
            decisionCaption: decisionCaption,
            elapsedCaption: elapsedPhrase(elapsedDays),
            sourceMark: sourceMark,
            showsUrgency: true,
            icon: icon
        )
    }

    private static func completedRow(
        for batch: PantryStockBatch,
        now: Date,
        calendar: Calendar,
        icon: String
    ) -> FridgeUrgencyRow {
        let finishedAt = batch.record?.finishedAt ?? batch.projectedFinishAt ?? batch.purchasedAt
        let elapsedDays = max(0, days(from: batch.purchasedAt, to: now, calendar: calendar))
        let wasted = batch.record?.wastedFraction ?? 0
        let dateCaption = finishedPhrase(finishedAt, now: now, calendar: calendar)
        let decisionCaption = wasted > 0
            ? "扔了 \((wasted * 100).formatted(.number.precision(.fractionLength(0))))%"
            : dateCaption
        return FridgeUrgencyRow(
            batch: batch,
            group: .done,
            elapsedDays: elapsedDays,
            remainingDays: 0,
            progress: 1,
            decisionCaption: decisionCaption,
            elapsedCaption: wasted > 0 ? dateCaption : "",
            sourceMark: nil,
            showsUrgency: false,
            icon: icon
        )
    }

    private static func elapsedPhrase(_ days: Int) -> String {
        days == 0 ? "今天买的" : "买了 \(days) 天"
    }

    private static func finishedPhrase(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "今天" }
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        return "\(month)月\(day)日"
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
    var onMarkFinished: (PantryStockBatch) -> Void
    var onMarkWasted: (PantryStockBatch) -> Void
    var onSetPerishable: (PantryStockBatch, Bool) -> Void
    var onClear: (PantryStockBatch) -> Void

    /// 左滑必须挂在 `List` 行上。整张 `List` 再套 `fixedSize` 时理想高度是 0——
    /// 嵌在统计页 `ScrollView` / 快照窗口里，行分不到空间，卡片只剩标题。
    /// 可见内容走 `VStack`（有固有高度，上一轮七类就是这样渲出来的）。
    /// 每行一只固定高度的 `List` 只用来挂系统 `swipeActions`。
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var oneLineRowHeight: CGFloat = 48
    @ScaledMetric(relativeTo: .body) private var twoLineRowHeight: CGFloat = 66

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
                        swipeableRow(row)
                    }
                    if section.group == .done, let hint = olderCompletedHint {
                        hintLine(hint)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    private func swipeableRow(_ row: FridgeUrgencyRow) -> some View {
        let height = row.elapsedCaption.isEmpty ? oneLineRowHeight : twoLineRowHeight
        return List {
            urgencyRow(row)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    if row.isCompleted {
                        Button("撤销") { onClear(row.batch) }
                    } else {
                        Button("吃完了") { onMarkFinished(row.batch) }
                            .tint(AppTheme.primary)
                    }
                }
                .contextMenu { rowContextMenu(row) }
                .accessibilityElement(children: .combine)
                .accessibilityHint(row.isCompleted ? "左滑撤销，长按改结局" : "左滑标记吃完，长按可改会不会坏")
        }
        .listStyle(.plain)
        .scrollDisabled(true)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .frame(height: height + (dynamicTypeSize.isAccessibilitySize ? 68 : 0))
    }

    @ViewBuilder
    private func rowContextMenu(_ row: FridgeUrgencyRow) -> some View {
        if row.isCompleted {
            Button("撤销，回到推断") { onClear(row.batch) }
            Button("改结局") { onMarkWasted(row.batch) }
        } else {
            if row.group == .perishable {
                Button("这个不会坏") { onSetPerishable(row.batch, false) }
            } else {
                Button("这个会坏") { onSetPerishable(row.batch, true) }
            }
            Button("吃完了") { onMarkFinished(row.batch) }
            Button("扔了一些") { onMarkWasted(row.batch) }
        }
    }

    private func urgencyRow(_ row: FridgeUrgencyRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            AdaptiveHStack(spacing: Space.xs, alignment: .center) {
                HStack(spacing: Space.sm) {
                    Text(row.icon)
                        .font(.body)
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
                }
                if !row.decisionCaption.isEmpty {
                    Text(row.decisionCaption)
                        .font(.fieldLabel)
                        .foregroundStyle(row.urgencyTint)
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .layoutPriority(1)
                }

                if row.showsBar {
                    urgencyBar(progress: row.progress, color: row.urgencyTint)
                        .layoutPriority(-1)
                }
            }

            if !row.elapsedCaption.isEmpty {
                Text(row.elapsedCaption)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.muted)
                    .padding(.leading, 28)
            }
        }
        .opacity(row.isCompleted ? 0.55 : 1)
    }

    private func urgencyBar(progress: Double, color: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AppTheme.chipTint)
                Capsule()
                    .fill(color)
                    .frame(width: proxy.size.width * progress)
            }
        }
        .frame(minWidth: 24, idealWidth: 56, maxWidth: 56, minHeight: 7, maxHeight: 7)
    }
}
