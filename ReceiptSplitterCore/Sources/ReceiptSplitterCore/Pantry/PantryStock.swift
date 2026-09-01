import Foundation

/// 用户对某一笔采购的结局的确认。
///
/// 这是整套估算里**唯一拿不到自动信号**的一环：买进来小票上有，
/// 吃完了却没有任何记录。所以只在这一笔东西消失的那一刻问一次，
/// 而不是每餐扣减——后者是所有 pantry app 的死法。
public struct PantryStockRecord: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    /// 认到**具体那一笔采购**（`ReceiptItem.id`），不是认商品。
    /// 同一样东西买过五次就是五批货，各有各的结局。
    public var receiptItemId: UUID
    /// 实际吃完（或扔掉）的日期。
    public var finishedAt: Date
    /// 扔掉的比例。0 = 全吃完，1 = 整份扔了。
    /// 攒够几个月就能算出个人浪费率，之后连问都不用问了。
    public var wastedFraction: Decimal
    public var updatedAt: Date

    public init(id: UUID = UUID(), receiptItemId: UUID, finishedAt: Date,
                wastedFraction: Decimal = 0, updatedAt: Date = Date()) {
        self.id = id
        self.receiptItemId = receiptItemId
        self.finishedAt = finishedAt
        self.wastedFraction = max(0, min(1, wastedFraction))
        self.updatedAt = updatedAt
    }
}

/// 冰箱里（或曾经在冰箱里）的一批货。
public struct PantryStockBatch: Identifiable, Equatable, Sendable {
    /// 推断日期的来源。
    public enum ProjectionSource: Equatable, Sendable {
        /// 从你自己的复购节奏看出来的——买过几次之后才有。
        case repurchaseCycle
        /// 按生鲜常识估的保质期。刚开始用、或者这东西买得太少时走这条。
        case shelfLife
        /// 两者都没有。
        case none
    }

    public enum State: Equatable, Sendable {
        /// 还在冰箱里，推断的吃完日期还没到。
        case inFridge
        /// 用户确认过结局。
        case confirmed
        /// 按复购周期推断早该吃完了，但用户没确认过。
        case presumedFinished
        /// 只买过一次，没有复购周期，推不出什么时候吃完。
        case unknownCycle
    }

    public let id: UUID              // = receiptItemId
    public let key: String           // 宽松键
    public let displayName: String
    public let purchasedAt: Date
    public let grams: Decimal?
    public let amountMinor: Int
    /// 推断的吃完日期，取 `min(复购间隔, 保质期)`——
    /// 一批东西的终点要么是你又买了，要么是它坏了，哪个先到算哪个。
    public let projectedFinishAt: Date?
    /// 上面那个日期是怎么来的。界面要能说清楚「这是猜的还是看出来的」。
    public let projectionSource: ProjectionSource
    /// 用户确认的结局，有就以它为准。
    public let record: PantryStockRecord?
    public let state: State

    public init(id: UUID, key: String, displayName: String, purchasedAt: Date,
                grams: Decimal?, amountMinor: Int, projectedFinishAt: Date?,
                projectionSource: ProjectionSource = .none,
                record: PantryStockRecord?, state: State) {
        self.id = id
        self.key = key
        self.displayName = displayName
        self.purchasedAt = purchasedAt
        self.grams = grams
        self.amountMinor = amountMinor
        self.projectedFinishAt = projectedFinishAt
        self.projectionSource = projectionSource
        self.record = record
        self.state = state
    }

    /// 时间轴上这根条子的右端：确认过就用确认日期，否则用推断日期。
    public var finishAt: Date? {
        record?.finishedAt ?? projectedFinishAt
    }

    /// 到 `asOf` 为止估计还剩多少（0...1）。确认吃完的就是 0。
    public func remainingFraction(asOf: Date) -> Double {
        if record != nil { return 0 }
        guard let finish = projectedFinishAt else { return 1 }
        let total = finish.timeIntervalSince(purchasedAt)
        guard total > 0 else { return 0 }
        let used = asOf.timeIntervalSince(purchasedAt)
        return max(0, min(1, 1 - used / total))
    }
}

/// 哪些东西值得进冰箱视图。
///
/// 这条分界**直接决定这个功能是活是死**：生鲜会坏、浪费集中在这里，
/// 而且恰好就是蛋白质来源，值得追踪；米面油盐酱几乎不浪费、消耗极慢，
/// 塞进来就是纯录入负担，是压垮用户的那部分。
public enum PantryPerishability {
    /// 会坏的：肉、菜、蛋奶、豆制品、海鲜。
    private static let perishableKeywords: [String] = [
        "beef", "steak", "chuck", "shank", "pork", "loin", "ribs", "lamb", "brisket",
        "bacon", "chicken", "chkn", "wings", "turkey", "salmon", "shrimp", "crab",
        "tuna", "tilapia", "seafood", "fish", "meat", "sausage",
        "milk", "yogurt", "cheese", "butter", "cream", "egg", "tofu",
        "lettuce", "romaine", "spinach", "celery", "cabbage", "kale", "onion",
        "scallion", "cilantro", "carrot", "tomato", "cucumber", "mushroom",
        "broccoli", "cauliflower", "avocado", "banana", "berry", "berries",
        "grape", "peach", "mango", "produce", "salad", "sprout", "herb",
        "牛肉", "牛排", "牛腱", "猪肉", "五花", "里脊", "羊肉", "培根", "火腿", "鸡肉", "鸡胸",
        "鸭", "三文鱼", "海鲜", "虾", "蟹", "鱼", "肉",
        "牛奶", "酸奶", "奶酪", "芝士", "黄油", "鸡蛋", "豆腐", "豆制品",
        "生菜", "菠菜", "芹菜", "白菜", "青菜", "油菜", "韭菜", "香菜", "洋葱", "葱",
        "胡萝卜", "番茄", "西红柿", "黄瓜", "蘑菇", "香菇", "金针菇", "西兰花", "花椰菜",
        "牛油果", "香蕉", "蓝莓", "草莓", "葡萄", "桃", "芒果", "沙拉", "青菜", "水果", "蔬菜"
    ]

    /// 不会坏的：干货、调料、罐头、冷冻。**明确排除**，别让它们淹没冰箱视图。
    private static let stableKeywords: [String] = [
        "rice", "flour", "pasta", "noodle", "cereal", "oatmeal", "granola",
        "soy sauce", "vinegar", "oil", "sesame", "seasoning", "honey", "sugar",
        "salt", "sauce", "canned", "can ", "frozen", "chips", "cracker", "cookie",
        "tissue", "paper towel", "detergent", "soap", "shampoo", "toothpaste",
        "大米", "面粉", "面条", "米粉", "挂面", "方便面", "酱油", "醋", "食用油", "香油",
        "调料", "白糖", "食盐", "蜂蜜", "罐头", "速冻", "薯片", "饼干", "零食",
        "纸巾", "洗衣液", "洗发水", "牙膏", "洗洁精"
    ]

    /// 这个商品该不该进冰箱视图。
    ///
    /// **先查不会坏的**：`冷冻牛肉`、`牛肉酱` 这类两边都命中的，
    /// 按「不会坏」处理更安全——错放进来是天天骚扰用户，漏掉只是少一条提醒。
    public static func isPerishable(name: String, sourceLine: String?) -> Bool {
        let haystack = ((sourceLine ?? "") + " " + name).lowercased()
        if stableKeywords.contains(where: { haystack.contains($0) }) { return false }
        return perishableKeywords.contains(where: { haystack.contains($0) })
    }
}

public enum PantryStockCalculator {

    /// 算出冰箱里有什么、以及每批货的时间轴区间。
    ///
    /// - Parameters:
    ///   - includeNonPerishable: 生鲜之外的东西也列出来。默认 false——
    ///     米油酱塞进来就是纯负担，用户想看再打开。
    public static func batches(
        receipts: [Receipt],
        items: [ReceiptItem],
        records: [PantryStockRecord],
        profiles: [PantryProfile],
        asOf: Date = Date(),
        includeNonPerishable: Bool = false
    ) -> [PantryStockBatch] {
        let groceryReceipts = receipts.filter { $0.category != .dining }
        let receiptsById = Dictionary(groceryReceipts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let recordsByItem = Dictionary(records.map { ($0.receiptItemId, $0) }, uniquingKeysWith: { first, _ in first })

        // 复购间隔要拿全部历史算，不能只看窗口内的——窗口太短会把低频商品
        // 算成「没有周期」。
        let cycles = Dictionary(
            PantryPurchaseHistory.products(receipts: groceryReceipts, items: items, asOf: asOf)
                .compactMap { product in product.averageIntervalDays.map { (product.key, $0) } },
            uniquingKeysWith: { first, _ in first }
        )

        return items.compactMap { item -> PantryStockBatch? in
            guard let receipt = receiptsById[item.receiptId] else { return nil }
            guard includeNonPerishable
                    || PantryPerishability.isPerishable(name: item.name, sourceLine: item.sourceLineReference)
            else { return nil }

            let key = PantryItemKeyBuilder.make(sourceLine: item.sourceLineReference, fallbackName: item.name)
            let record = recordsByItem[item.id]
            // 终点取两者中先到的那个：又买了，或者坏了。
            let cycleDays = cycles[key.loose].map { Int($0.rounded()) }
            let shelfDays = PantryShelfLife.days(name: item.name, sourceLine: item.sourceLineReference)
            let source: PantryStockBatch.ProjectionSource
            let effectiveDays: Int?
            switch (cycleDays, shelfDays) {
            case let (cycle?, shelf?):
                effectiveDays = min(cycle, shelf)
                // 哪个赢了就报哪个——用户问「这日子哪来的」时答得上来。
                source = cycle <= shelf ? .repurchaseCycle : .shelfLife
            case let (cycle?, nil):
                effectiveDays = cycle
                source = .repurchaseCycle
            case let (nil, shelf?):
                effectiveDays = shelf
                source = .shelfLife
            case (nil, nil):
                effectiveDays = nil
                source = .none
            }
            let projected = effectiveDays.flatMap {
                Calendar.current.date(byAdding: .day, value: $0, to: receipt.date)
            }

            let state: PantryStockBatch.State
            if record != nil {
                state = .confirmed
            } else if let projected {
                state = projected > asOf ? .inFridge : .presumedFinished
            } else {
                state = .unknownCycle
            }

            return PantryStockBatch(
                id: item.id,
                key: key.loose,
                displayName: item.name,
                purchasedAt: receipt.date,
                grams: PantryProfileResolver.grams(for: item, profiles: profiles),
                amountMinor: item.amountMinor,
                projectedFinishAt: projected,
                projectionSource: source,
                record: record,
                state: state
            )
        }
        .sorted { $0.purchasedAt > $1.purchasedAt }
    }

    /// 个人浪费率：确认过结局的批次里，扔掉的克数占多少。
    ///
    /// 这是库存功能**存在的目的**——攒够几个月就拿系数直接推，
    /// 库存转入后台，不用再一条条问。样本太少时返回 nil，别拿三条记录当规律。
    public static func wasteRate(
        batches: [PantryStockBatch],
        minimumSamples: Int = 8
    ) -> Double? {
        let confirmed = batches.compactMap { batch -> (Decimal, Decimal)? in
            guard let record = batch.record, let grams = batch.grams else { return nil }
            return (grams, grams * record.wastedFraction)
        }
        guard confirmed.count >= minimumSamples else { return nil }
        let total = confirmed.reduce(Decimal(0)) { $0 + $1.0 }
        let wasted = confirmed.reduce(Decimal(0)) { $0 + $1.1 }
        guard total > 0 else { return nil }
        return NSDecimalNumber(decimal: wasted / total).doubleValue
    }
}
