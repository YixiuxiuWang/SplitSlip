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
///
/// `confirmed` 不进列表：结局浮层已经问过了。
enum FridgeUrgencyGroup: Int, CaseIterable, Comparable {
    case overdue
    case soon
    case later
    case unknown

    var title: String {
        switch self {
        case .overdue: "该吃了"
        case .soon: "这两天"
        case .later: "还早"
        case .unknown: "说不准"
        }
    }

    /// 该吃了用超支红，这两天用暖色，还早用主题绿。
    /// 预计要坏不能读起来比已经坏了更安心。
    var tint: Color {
        switch self {
        case .overdue: AppTheme.negative
        case .soon: Color(hex: AppTheme.warmHex)
        case .later: AppTheme.primary
        case .unknown: AppTheme.quiet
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

    /// 只有「该吃了」点行就打开结局浮层。还早的东西不该被问「没了没了」。
    var opensOutcomeOnTap: Bool { group == .overdue }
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

    struct Listing: Equatable {
        var rows: [FridgeUrgencyRow]
        var olderOverdueCount: Int

        var olderOverdueHint: String? {
            guard olderOverdueCount > 0 else { return nil }
            return "另有 \(olderOverdueCount) 样更早的 · 用上面一次确认"
        }
    }

    static func listing(
        from batches: [PantryStockBatch],
        now: Date,
        calendar: Calendar
    ) -> Listing {
        let all = batches.compactMap { row(for: $0, now: now, calendar: calendar) }
        let older = all.filter { $0.group == .overdue && -$0.remainingDays > recentOverdueDays }
        let rows = all.filter { $0.group != .overdue || -$0.remainingDays <= recentOverdueDays }
            .sorted {
                if $0.group != $1.group { return $0.group < $1.group }
                if $0.remainingDays != $1.remainingDays {
                    return $0.remainingDays < $1.remainingDays
                }
                return $0.batch.displayName < $1.batch.displayName
            }
        return Listing(rows: rows, olderOverdueCount: older.count)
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

    private static func row(
        for batch: PantryStockBatch,
        now: Date,
        calendar: Calendar
    ) -> FridgeUrgencyRow? {
        if batch.state == .confirmed { return nil }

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

    private static func elapsedPhrase(_ days: Int) -> String {
        days == 0 ? "今天买的" : "买了 \(days) 天"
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
                    if section.group == .overdue, let hint = olderHint {
                        olderOverdueLine(hint)
                    }
                }
            }
        }
    }

    private var olderHint: String? {
        FridgeUrgency.Listing(rows: [], olderOverdueCount: olderOverdueCount).olderOverdueHint
    }

    /// 更早的超期全被滤掉时，该吃了这组还是要在，否则「另有 N 样」没处挂。
    private var visibleSections: [(group: FridgeUrgencyGroup, rows: [FridgeUrgencyRow])] {
        if olderOverdueCount > 0, !sections.contains(where: { $0.group == .overdue }) {
            return [(.overdue, [])] + sections
        }
        return sections
    }

    private func olderOverdueLine(_ hint: String) -> some View {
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

                urgencyBar(progress: row.progress, color: group.tint, visible: group != .unknown)
                    .layoutPriority(-1)
            }

            Text(row.elapsedCaption)
                .font(.caption2)
                .foregroundStyle(AppTheme.muted)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard row.opensOutcomeOnTap else { return }
            onOpen(row.batch)
        }
        .contextMenu {
            Button("没了") { onOpen(row.batch) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(row.opensOutcomeOnTap ? "确认这批货的结局" : "长按标记没了")
    }

    private func urgencyBar(progress: Double, color: Color, visible: Bool) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AppTheme.chipTint)
                if visible {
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
