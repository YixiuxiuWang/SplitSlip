import Foundation

/// 一次采购。`grams` 可能为 nil——票面既没印重量也没印规格的商品占大多数
/// （实测 90%），它们要等商品档案表补上才有克数。
public struct PantryPurchase: Equatable, Sendable {
    public let date: Date
    public let amountMinor: Int
    public let quantity: Decimal
    public let grams: Decimal?

    public init(date: Date, amountMinor: Int, quantity: Decimal, grams: Decimal?) {
        self.date = date
        self.amountMinor = amountMinor
        self.quantity = quantity
        self.grams = grams
    }
}

/// 这个商品的采购速率有多可信。
///
/// 稳态假设（采购速率 = 消耗速率）只在**观察时长盖过若干个复购周期**时才成立。
/// 买过一次的东西给不出速率；6 周才买一次的米，观察了 3 周也给不出。
/// 与其吐一个看着像真的数，不如把可信度一起交出去。
public enum PantryRateConfidence: String, Equatable, Sendable {
    /// 只买过一次：给不出速率，只知道买过。
    case insufficient
    /// 买过两三次，或观察时长还不到两个复购周期：方向可看，数值别当真。
    case rough
    /// 至少四次，且观察时长盖过两个复购周期。
    case usable
}

/// 一个商品的完整采购轨迹。
public struct PantryProduct: Equatable, Sendable {
    /// 归并用的键（`PantryItemKey.loose`）。
    public let key: String
    /// 展示名：取最近一次采购时的商品名。
    public let displayName: String
    /// 按日期升序。同一天的多笔各算一笔（同一张票买两条牛腱是两笔）。
    public let purchases: [PantryPurchase]
    /// 统计的截止时刻。速率是「至今为止」的速率，所以得知道「至今」是什么时候。
    public let asOf: Date

    public init(key: String, displayName: String, purchases: [PantryPurchase], asOf: Date) {
        self.key = key
        self.displayName = displayName
        self.purchases = purchases.sorted { $0.date < $1.date }
        self.asOf = asOf
    }

    public var purchaseCount: Int { purchases.count }

    /// 买过的**不同日期**数。复购周期要按这个算——同一张票上买两条一样的东西
    /// 是一次采购行为，不是两次。
    public var distinctPurchaseDates: [Date] {
        Array(Set(purchases.map { Calendar.current.startOfDay(for: $0.date) })).sorted()
    }

    public var totalSpendMinor: Int { purchases.reduce(0) { $0 + $1.amountMinor } }

    /// 累计克数。**只要有任何一笔缺克数就返回 nil**——拿有克数的那部分求和，
    /// 会得到一个偏低却看不出偏低的数，比没有更糟。
    public var totalGrams: Decimal? { gramsSum(of: purchases) }

    /// 平均复购间隔（天）。少于两个不同日期时为 nil。
    public var averageIntervalDays: Double? {
        let dates = distinctPurchaseDates
        guard dates.count >= 2, let span = observedSpanDays else { return nil }
        return Double(span) / Double(dates.count - 1)
    }

    /// **已经走完的复购周期**所跨的天数，即第一次到最后一次采购之间。
    /// 只有一个采购日期时为 nil——一个周期都没走完，谈不上速率。
    public var observedSpanDays: Int? {
        let dates = distinctPurchaseDates
        guard let first = dates.first, let last = dates.last, dates.count >= 2 else { return nil }
        return max(daysBetween(first, last), 1)
    }

    /// 距今多久没买了。速率是按已走完的周期算的，不随时间流逝而变，
    /// 所以「这个数是不是已经过时了」得靠它来看。
    public var daysSinceLastPurchase: Int? {
        distinctPurchaseDates.last.map { max(daysBetween($0, asOf), 0) }
    }

    public var confidence: PantryRateConfidence {
        let dates = distinctPurchaseDates
        guard dates.count >= 2, let span = observedSpanDays else { return .insufficient }
        guard dates.count >= 4, let interval = averageIntervalDays,
              Double(span) >= interval * 2 else { return .rough }
        return .usable
    }

    /// 最后一次采购**之前**的那些笔。
    ///
    /// 速率的分子只能用它们：每一笔买的东西是吃到下一次采购为止的，
    /// 所以在 `[第一次, 最后一次]` 这段完整观察到的时间里，
    /// 真正吃掉的正好是「除最后一次以外」的总和——最后一次买的还在冰箱里。
    /// 把它算进分子，就是拿 5 笔的量除 4 个周期的时间，凭空高 25%。
    private var completedCyclePurchases: [PantryPurchase] {
        guard let lastDate = distinctPurchaseDates.last else { return [] }
        let calendar = Calendar.current
        return purchases.filter { calendar.startOfDay(for: $0.date) < lastDate }
    }

    /// 周均花费（分）。没走完一个周期时为 nil。
    public var weeklySpendMinor: Double? {
        guard let span = observedSpanDays else { return nil }
        let spent = completedCyclePurchases.reduce(0) { $0 + $1.amountMinor }
        return Double(spent) / (Double(span) / 7)
    }

    /// 周均采购克数。没走完一个周期、或任何一笔缺克数时为 nil。
    public var weeklyGrams: Double? {
        guard let span = observedSpanDays,
              let grams = gramsSum(of: completedCyclePurchases) else { return nil }
        return NSDecimalNumber(decimal: grams).doubleValue / (Double(span) / 7)
    }

    /// 周均采购件数。没走完一个周期时为 nil。
    public var weeklyQuantity: Double? {
        guard let span = observedSpanDays else { return nil }
        let total = completedCyclePurchases.reduce(Decimal(0)) { $0 + $1.quantity }
        return NSDecimalNumber(decimal: total).doubleValue / (Double(span) / 7)
    }

    private func gramsSum(of purchases: [PantryPurchase]) -> Decimal? {
        var sum = Decimal(0)
        for purchase in purchases {
            guard let grams = purchase.grams else { return nil }
            sum += grams
        }
        return sum
    }

    private func daysBetween(_ start: Date, _ end: Date) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day],
                                       from: calendar.startOfDay(for: start),
                                       to: calendar.startOfDay(for: end)).day ?? 0
    }
}

public enum PantryPurchaseHistory {
    /// 把账本里的商品行按身份键归并成采购轨迹。
    ///
    /// 用的是 `PantryItemKey.loose`（食物级）：有机菠菜和普通菠菜作为「吃了多少菠菜」
    /// 是一回事。要按 SKU 分开统计时换 `strict`。
    public static func products(
        receipts: [Receipt],
        items: [ReceiptItem],
        asOf: Date = Date()
    ) -> [PantryProduct] {
        let receiptsById = Dictionary(receipts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var buckets: [String: [(date: Date, purchase: PantryPurchase, name: String)]] = [:]
        for item in items {
            guard let receipt = receiptsById[item.receiptId] else { continue }
            let key = PantryItemKeyBuilder.make(sourceLine: item.sourceLineReference, fallbackName: item.name)
            let purchase = PantryPurchase(
                date: receipt.date,
                amountMinor: item.amountMinor,
                quantity: item.quantity,
                grams: grams(for: item, key: key)
            )
            buckets[key.loose, default: []].append((receipt.date, purchase, item.name))
        }

        return buckets.map { key, entries in
            let latestName = entries.max { $0.date < $1.date }?.name ?? key
            return PantryProduct(
                key: key,
                displayName: latestName,
                purchases: entries.map(\.purchase),
                asOf: asOf
            )
        }
        .sorted { ($0.purchaseCount, $1.key) > ($1.purchaseCount, $0.key) }
    }

    /// 这一笔买了多少克。
    ///
    /// 两个来源的语义**不一样，不能混着算**：
    /// - `item.weight` 来自按磅副行，本身就是这一笔称了多少，**不能再乘件数**；
    /// - 商品名里的包装规格是「每件多少」，要乘件数。
    static func grams(for item: ReceiptItem, key: PantryItemKey) -> Decimal? {
        if let weighed = item.weight?.grams { return weighed }
        guard let perUnit = key.packSize?.grams else { return nil }
        return perUnit * max(item.quantity, 1)
    }
}
