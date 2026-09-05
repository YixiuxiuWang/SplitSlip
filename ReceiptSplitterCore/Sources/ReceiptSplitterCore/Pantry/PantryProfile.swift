import Foundation

/// 每 100 克的营养。
///
/// 只有蛋白质是必填。热量选填，而且填了也要知道它**系统性偏低**——
/// 热量的方差主要来自脂肪和糖，而油是做饭时倒进去的、糖藏在酱料里，
/// 两样都不在小票上。蛋白质没有这个问题：来源集中，同类里每 100g 含量很稳。
public struct PantryNutrition: Codable, Hashable, Sendable {
    public var proteinGramsPer100g: Decimal
    /// 每 100 g 热量（kcal）。选填，见上面为什么它没有蛋白质可信。
    public var kcalPer100g: Decimal?

    public init(proteinGramsPer100g: Decimal, kcalPer100g: Decimal? = nil) {
        self.proteinGramsPer100g = proteinGramsPer100g
        self.kcalPer100g = kcalPer100g
    }
}

/// 这条档案的数是哪来的。
///
/// **必须分得清**：模型估的数和用户照着包装抄的数，可信度差着量级。
/// 「牛腱每 100g 21g 蛋白」估得很准（部位名就决定了），
/// 「熟食卷五福每 100g 多少蛋白」纯属瞎猜。界面要标出来，用户才知道哪些该复核；
/// 估算也**永远不能覆盖手填的**。
public enum PantryProfileSource: String, Codable, Sendable {
    /// 用户自己填的（或扫营养成分表读出来的）。
    case manual
    /// 模型按商品名估的。
    case estimated
}

/// 一个商品的档案：票面给不出、但同一商品**永远不变**的那些数。
///
/// 存在的理由是实测出来的——90% 的商品行既没有称重副行也没有包装规格，
/// 克数只能靠这里填一次然后永久复用。买菜重复度极高，
/// 大约 50 个 SKU 覆盖 80% 的支出，长尾会自己塌掉。
public struct PantryProfile: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    /// 严格键（SKU 级）。**单位重量必须按它存**：同样是米，
    /// 5 lb 袋和 20 lb 袋不是一回事。
    public var strictKey: String
    /// 宽松键（食物级）。**营养按它继承**：有机菠菜和普通菠菜
    /// 每 100g 的蛋白质是一回事，没必要各填一遍。
    public var looseKey: String
    public var displayName: String
    /// 每件多少克。只在票面既没印重量、也没印规格时才需要填。
    public var unitGrams: Decimal?
    /// 密度（g/mL）。包装规格是体积单位（GAL/L/ML）时，靠它换算成克。
    /// 不给默认值——牛奶 1.03、油 0.92、酱油 1.2，按密度 1 硬凑就是编数。
    public var gramsPerMilliliter: Decimal?
    public var nutrition: PantryNutrition?
    /// 这些数是手填的还是模型估的。老档案（加这个字段之前存的）一律当手填。
    public var source: PantryProfileSource
    /// 会不会坏的人工覆盖。`nil` 表示跟 `PantryShelfLife` 走，老档案也是这个默认。
    public var isPerishableOverride: Bool?
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        strictKey: String,
        looseKey: String,
        displayName: String,
        unitGrams: Decimal? = nil,
        gramsPerMilliliter: Decimal? = nil,
        nutrition: PantryNutrition? = nil,
        source: PantryProfileSource = .manual,
        isPerishableOverride: Bool? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.strictKey = strictKey
        self.looseKey = looseKey
        self.displayName = displayName
        self.unitGrams = unitGrams
        self.gramsPerMilliliter = gramsPerMilliliter
        self.nutrition = nutrition
        self.source = source
        self.isPerishableOverride = isPerishableOverride
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, strictKey, looseKey, displayName, unitGrams, gramsPerMilliliter, nutrition, source, isPerishableOverride, updatedAt
    }

    /// 宽容解码：加 `source` / `isPerishableOverride` 之前存的档案没有这些键。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        strictKey = try c.decode(String.self, forKey: .strictKey)
        looseKey = try c.decode(String.self, forKey: .looseKey)
        displayName = try c.decode(String.self, forKey: .displayName)
        unitGrams = try? c.decodeIfPresent(Decimal.self, forKey: .unitGrams)
        gramsPerMilliliter = try? c.decodeIfPresent(Decimal.self, forKey: .gramsPerMilliliter)
        nutrition = try? c.decodeIfPresent(PantryNutrition.self, forKey: .nutrition)
        source = (try? c.decodeIfPresent(PantryProfileSource.self, forKey: .source)) ?? .manual
        isPerishableOverride = try? c.decodeIfPresent(Bool.self, forKey: .isPerishableOverride)
        updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? Date()
    }
}

/// 一个商品行还缺什么档案信息。驱动「接下来该填哪个」的列表。
public struct PantryProfileGap: Equatable, Sendable {
    public enum Missing: String, Equatable, Sendable, CaseIterable {
        /// 算不出克数：没有称重副行、没有包装规格、档案里也没填单位重量。
        case grams
        /// 有克数但不知道每 100g 多少蛋白。
        case nutrition
    }

    public let strictKey: String
    public let looseKey: String
    public let displayName: String
    public let purchaseCount: Int
    public let totalSpendMinor: Int
    public let missing: Set<Missing>
    /// 票面印出来的包装规格（如果有）。填写界面靠它决定该问什么：
    /// 体积规格问密度，没有规格才问单位重量。
    public let packSize: PackSize?

    public init(strictKey: String, looseKey: String, displayName: String,
                purchaseCount: Int, totalSpendMinor: Int,
                missing: Set<Missing>, packSize: PackSize? = nil) {
        self.strictKey = strictKey
        self.looseKey = looseKey
        self.displayName = displayName
        self.purchaseCount = purchaseCount
        self.totalSpendMinor = totalSpendMinor
        self.missing = missing
        self.packSize = packSize
    }
}

public enum PantryProfileResolver {

    // MARK: - 查档案

    /// 按严格键精确命中；命不中就退到**同宽松键**的任意一条。
    ///
    /// 退让只借营养，**绝不借单位重量**——同一种食物的不同包装，
    /// 每 100g 蛋白一样，但一袋多少克完全是两回事。
    public static func nutrition(for key: PantryItemKey, in profiles: [PantryProfile]) -> PantryNutrition? {
        if let exact = profiles.first(where: { $0.strictKey == key.strict })?.nutrition {
            return exact
        }
        return profiles.first { $0.looseKey == key.loose && $0.nutrition != nil }?.nutrition
    }

    /// 单位重量只认严格键。
    public static func profile(for key: PantryItemKey, in profiles: [PantryProfile]) -> PantryProfile? {
        profiles.first { $0.strictKey == key.strict }
    }

    /// 会不会坏：档案覆盖优先，否则看保质期表有没有天数。
    public static func isPerishable(
        name: String,
        sourceLine: String?,
        looseKey: String,
        profiles: [PantryProfile]
    ) -> Bool {
        if let override = profiles.first(where: {
            $0.looseKey == looseKey && $0.isPerishableOverride != nil
        })?.isPerishableOverride {
            return override
        }
        return PantryShelfLife.days(name: name, sourceLine: sourceLine) != nil
    }

    // MARK: - 克数

    /// 这一笔买了多少克。按可信度从高到低取，取到就停：
    ///
    /// 1. **称重副行**——票面称出来的实际重量，最权威，且本身就是总量，不乘件数；
    /// 2. **包装规格里的质量单位**（`CHIPS 16 OZ`）—— 每件多少，乘件数；
    /// 3. **包装规格里的体积单位 + 档案里的密度**（`MILK 1 GAL` × 1.03）；
    /// 4. **档案里的单位重量**——前面都拿不到时，手填的那个数；
    /// 5. 都没有 → nil。**绝不猜**。
    public static func grams(for item: ReceiptItem, profiles: [PantryProfile]) -> Decimal? {
        if let weighed = item.weight?.grams { return weighed }

        let key = PantryItemKeyBuilder.make(sourceLine: item.sourceLineReference, fallbackName: item.name)
        let count = max(item.quantity, 1)
        let matched = profile(for: key, in: profiles)

        if let packSize = key.packSize {
            if let mass = packSize.grams { return mass * count }
            if let milliliters = packSize.milliliters, let density = matched?.gramsPerMilliliter {
                return milliliters * density * count
            }
        }
        if let unitGrams = matched?.unitGrams { return unitGrams * count }
        return nil
    }

    /// 这一笔吃进多少克蛋白质。克数或营养任一缺失就是 nil——
    /// 缺一半估一半会得到一个看不出偏低的数。
    public static func proteinGrams(for item: ReceiptItem, profiles: [PantryProfile]) -> Decimal? {
        let key = PantryItemKeyBuilder.make(sourceLine: item.sourceLineReference, fallbackName: item.name)
        guard let grams = grams(for: item, profiles: profiles),
              let nutrition = nutrition(for: key, in: profiles) else { return nil }
        return grams * nutrition.proteinGramsPer100g / 100
    }

    // MARK: - 还差什么

    /// 列出还填不全的商品，**按累计花费从高到低**——
    /// 先填花钱多的那几个，长尾不用管。
    public static func gaps(
        receipts: [Receipt],
        items: [ReceiptItem],
        profiles: [PantryProfile]
    ) -> [PantryProfileGap] {
        // 只看**食品采购**的小票。外食（`.dining`）整个不参与蛋白质估算
        // （餐馆小票只有菜名和价格，推不出克数），给「越南粉」填一条档案毫无用处，
        // 摆在待填列表里纯属浪费用户的力气。
        let known = Set(receipts.filter { $0.category != .dining }.map(\.id))

        struct Bucket {
            var key: PantryItemKey
            var displayName: String
            var count = 0
            var spendMinor = 0
            var missingGrams = false
            /// 这个商品**按重量卖**（有过称重副行）。这类商品每次买的分量都不一样，
            /// 「每件多少克」根本不成立——某一笔没配上副行，那笔的克数就是没了，
            /// 填档案也救不回来，反而会给它安一个假重量。
            var soldByWeight = false
        }
        var buckets: [String: Bucket] = [:]

        for item in items where known.contains(item.receiptId) {
            let key = PantryItemKeyBuilder.make(sourceLine: item.sourceLineReference, fallbackName: item.name)
            var bucket = buckets[key.strict] ?? Bucket(key: key, displayName: item.name)
            bucket.displayName = item.name
            bucket.count += 1
            bucket.spendMinor += item.amountMinor
            // 只要有一笔算不出克数，这个商品就该被列出来——档案填上以后
            // 那些没有称重副行的笔才能补齐。
            if grams(for: item, profiles: profiles) == nil { bucket.missingGrams = true }
            if item.weight != nil { bucket.soldByWeight = true }
            buckets[key.strict] = bucket
        }

        return buckets.values.compactMap { bucket -> PantryProfileGap? in
            var missing: Set<PantryProfileGap.Missing> = []
            // 只报**填档案能解决**的缺口。称重商品的缺失克数不在此列，
            // 摆在「还差档案」里只会诱导用户填一个让估算更差的数。
            if bucket.missingGrams && !bucket.soldByWeight { missing.insert(.grams) }
            if nutrition(for: bucket.key, in: profiles) == nil { missing.insert(.nutrition) }
            guard !missing.isEmpty else { return nil }
            return PantryProfileGap(
                strictKey: bucket.key.strict,
                looseKey: bucket.key.loose,
                displayName: bucket.displayName,
                purchaseCount: bucket.count,
                totalSpendMinor: bucket.spendMinor,
                missing: missing,
                packSize: bucket.key.packSize
            )
        }
        .sorted { ($0.totalSpendMinor, $1.strictKey) > ($1.totalSpendMinor, $0.strictKey) }
    }
}
