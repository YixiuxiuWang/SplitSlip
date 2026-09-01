import Foundation

/// 一周的蛋白质估算。
///
/// `proteinGrams` 是**下限，不是真值**——只统计得出克数又填了营养的那部分商品。
/// 所以它必须和 `coverage` 一起看：覆盖率 40% 的 300 g 和覆盖率 95% 的 300 g
/// 是两回事。
///
/// （单个商品的累计克数缺一笔就返回 nil，这里却用「能算多少算多少 + 覆盖率」。
/// 不是前后不一：那边是一个商品的总量，缺一笔就是错的；这里是几十个商品的合计，
/// 部分已知是常态，用覆盖率表达比整体 nil 有用得多。）
public struct WeeklyProteinPoint: Equatable, Sendable {
    public let weekStart: Date
    /// 本周采购里属于自己的蛋白质克数（已按分账比例折算）。
    public let proteinGrams: Decimal
    /// 4 周滚动平均（本周及前 3 周的周均值）。前几周数据不足时为 nil。
    ///
    /// 看趋势**只能看这个**：米油这类低频商品会让单周数字上下乱跳，
    /// 摊到四周才有意义。
    public let rollingProteinGrams: Decimal?
    /// 本周下了几次馆子。
    ///
    /// 不参与蛋白质计算（外食小票只有菜名和价格，推不出克数），
    /// 但**必须画在趋势旁边**：哪周连着下馆子，家里采购自然掉下去，
    /// 光看蛋白质曲线会误读成「这周吃得少」，实际是没在家吃。
    public let diningReceiptCount: Int
    /// 本周食品采购中，算得出蛋白质的部分的花费。
    public let coveredSpendMinor: Int
    /// 本周食品采购总花费（均为自己那份）。
    public let grocerySpendMinor: Int

    /// 覆盖率 0...1。分母为 0 时返回 nil（这周没买菜，谈不上覆盖）。
    public var coverage: Double? {
        guard grocerySpendMinor > 0 else { return nil }
        return Double(coveredSpendMinor) / Double(grocerySpendMinor)
    }
}

public enum PantryProteinTrend {

    /// 逐周算出属于自己的蛋白质采购量。
    ///
    /// - 只统计 `category == .groceries` 的小票——「在家吃」的口径。
    ///   外食单独计次，其余分类（家居、交通）本来也没有食物。
    /// - 每一项按**分账比例**折算：这是分账 app，一张 Costco 票可能三个人分，
    ///   只有自己那份才算自己吃进去的。
    public static func weekly(
        receipts: [Receipt],
        items: [ReceiptItem],
        shares: [ItemShare],
        profiles: [PantryProfile],
        selfPersonId: UUID,
        weeks: Int = 12,
        asOf: Date = Date(),
        calendar: Calendar = .current
    ) -> [WeeklyProteinPoint] {
        guard weeks > 0 else { return [] }

        let weekStarts = weekStarts(count: weeks, asOf: asOf, calendar: calendar)
        guard let earliest = weekStarts.first else { return [] }
        let windowWeeks = Set(weekStarts)

        let receiptsById = Dictionary(receipts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sharesByItem = Dictionary(grouping: shares, by: \.receiptItemId)

        var proteinByWeek: [Date: Decimal] = [:]
        var coveredByWeek: [Date: Int] = [:]
        var spendByWeek: [Date: Int] = [:]

        for item in items {
            guard let receipt = receiptsById[item.receiptId],
                  receipt.category == .groceries,
                  receipt.date >= earliest,
                  let week = weekStart(of: receipt.date, calendar: calendar),
                  windowWeeks.contains(week) else { continue }

            let split = selfShare(of: item, shares: sharesByItem[item.id], selfPersonId: selfPersonId)
            guard split.fraction > 0 else { continue }

            spendByWeek[week, default: 0] += split.minorUnits

            if let protein = PantryProfileResolver.proteinGrams(for: item, profiles: profiles) {
                proteinByWeek[week, default: 0] += protein * split.fraction
                coveredByWeek[week, default: 0] += split.minorUnits
            }
        }

        var diningByWeek: [Date: Int] = [:]
        for receipt in receipts where receipt.category == .dining && receipt.date >= earliest {
            guard let week = weekStart(of: receipt.date, calendar: calendar), windowWeeks.contains(week) else { continue }
            diningByWeek[week, default: 0] += 1
        }

        return weekStarts.enumerated().map { index, week in
            // 滚动平均要够 4 周才给——头几周只有一两个点，平均出来是个假的平稳值。
            let rolling: Decimal? = index >= 3
                ? weekStarts[(index - 3)...index].reduce(Decimal(0)) { $0 + (proteinByWeek[$1] ?? 0) } / 4
                : nil
            return WeeklyProteinPoint(
                weekStart: week,
                proteinGrams: proteinByWeek[week] ?? 0,
                rollingProteinGrams: rolling,
                diningReceiptCount: diningByWeek[week] ?? 0,
                coveredSpendMinor: coveredByWeek[week] ?? 0,
                grocerySpendMinor: spendByWeek[week] ?? 0
            )
        }
    }

    /// 这一项里属于自己的份额：折算克数用的比例，和自己实际掏的钱。
    ///
    /// **钱直接取份额行的整数分，不拿比例去乘。** 1/3 在 `Decimal` 里是无限循环
    /// 小数，乘回来是 399.999…，取整还得看 `NSDecimalNumber` 的脸色（实测能给出 0）。
    /// 而份额行本来就是 app 分好的整数分，直接加就是精确值。
    ///
    /// 比例的分母用**各人份额之和**而不是 `amountMinor`：两者本该相等，
    /// 但金额可能因为 OCR 缺失是 0，份额之和不会。
    /// 完全没有分账记录时按「全是自己的」算（还没分账的单人账本就是这种）。
    static func selfShare(
        of item: ReceiptItem,
        shares: [ItemShare]?,
        selfPersonId: UUID
    ) -> (fraction: Decimal, minorUnits: Int) {
        guard let shares, !shares.isEmpty else { return (1, item.amountMinor) }
        let total = shares.reduce(0) { $0 + $1.amountMinor }
        guard total > 0 else { return (0, 0) }
        let mine = shares.filter { $0.personId == selfPersonId }.reduce(0) { $0 + $1.amountMinor }
        return (Decimal(mine) / Decimal(total), mine)
    }

    private static func weekStart(of date: Date, calendar: Calendar) -> Date? {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start
    }

    /// 最近 `count` 周的周一（或按 locale 的周首日），升序。
    private static func weekStarts(count: Int, asOf: Date, calendar: Calendar) -> [Date] {
        guard let current = weekStart(of: asOf, calendar: calendar) else { return [] }
        return (0..<count).reversed().compactMap {
            calendar.date(byAdding: .weekOfYear, value: -$0, to: current)
        }
    }
}
