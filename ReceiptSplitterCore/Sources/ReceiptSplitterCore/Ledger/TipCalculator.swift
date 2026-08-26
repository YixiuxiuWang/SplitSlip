import Foundation

/// 小费的计算基数。美国餐厅两种算法都常见（税前小计 / 税后总额），差几块钱，
/// 所以让用户选并存下来，而不是写死一种。
public enum TipBase: String, Codable, Sendable, CaseIterable {
    case preTax
    case postTax
}

/// 票面上没有、由用户在校对时补录的小费。餐厅的小费一般是刷卡后手写在签购单
/// 上的，小票本身印不出来，但这笔钱同样要分摊。
///
/// 和 `ParsedReceipt.tipMinor` 分开存是有意为之：后者是票面已经印出来的
/// 小费/服务费/押金，属于"解析结果"，改它等于说 OCR 读错了，不该动总额；
/// 这里的钱不在票面上，是实付多出来的部分，必须连同总额一起往上加。
public struct CustomTip: Codable, Hashable, Sendable {
    /// 这笔小费的金额（分）。按百分比选时由 `TipCalculator` 算出并写回。
    public var amountMinor: Int
    /// 选中的百分比（20% → 2000）。直接输入金额时为 nil，此后金额不再随项目变动。
    public var basisPoints: Int?
    public var base: TipBase

    public init(amountMinor: Int, basisPoints: Int? = nil, base: TipBase = .preTax) {
        self.amountMinor = amountMinor
        self.basisPoints = basisPoints
        self.base = base
    }

    /// "小费 20%" / "小费"——账本里给这一行用的标题。
    public var displayLabel: String {
        guard let percentText = TipCalculator.percentText(basisPoints: basisPoints) else { return "小费" }
        return "小费 \(percentText)"
    }
}

public enum TipCalculator {
    /// 快捷百分比。美国餐厅签购单上印的档位基本就是这几个。
    public static let presetBasisPoints = [1500, 1800, 2000, 2500]

    /// 从"按金额"切回"按比例"、又没有历史档位可用时的兜底比例。
    public static let defaultBasisPoints = 2000

    /// 快捷整数金额——"这顿我给 20 块"是和百分比同样常见的给法，
    /// 尤其是现金找零后随手放桌上的那种。
    public static func presetAmountsMinor(for currency: Currency) -> [Int] {
        switch currency {
        case .usd: return [500, 1_000, 1_500, 2_000]
        case .rmb: return [1_000, 2_000, 5_000, 10_000]
        }
    }

    /// 算小费的基数：税前小计（项目合计 - 优惠），或再加上税。
    /// 票面已有的小费/费用不进基数——没人按服务费再给一次小费。
    public static func baseMinor(
        itemTotalMinor: Int,
        taxMinor: Int,
        discountMinor: Int,
        base: TipBase
    ) -> Int {
        let preTaxMinor = itemTotalMinor - discountMinor
        let baseMinor = base == .postTax ? preTaxMinor + taxMinor : preTaxMinor
        return max(0, baseMinor)
    }

    /// 比例的上限（10000%）。没有上限的话，输入框里粘进一串数字就能让
    /// `baseMinor * basisPoints` 溢出，Swift 的整数陷阱会直接把 App 打崩。
    public static let maxBasisPoints = 1_000_000

    /// 单笔小费的上限（1000 万）。同样是防溢出，顺便挡住误输入。
    public static let maxTipMinor = 1_000_000_000

    public static func clampedBasisPoints(_ basisPoints: Int) -> Int {
        min(max(0, basisPoints), maxBasisPoints)
    }

    public static func clampedTipMinor(_ tipMinor: Int) -> Int {
        min(max(0, tipMinor), maxTipMinor)
    }

    /// 按基点算小费，四舍五入到分。
    public static func tipMinor(baseMinor: Int, basisPoints: Int) -> Int {
        guard baseMinor > 0, basisPoints > 0 else { return 0 }
        let base = min(baseMinor, maxTipMinor)
        return clampedTipMinor((base * clampedBasisPoints(basisPoints) + 5_000) / 10_000)
    }

    /// 反推比例：手填了 $20 又切回"按比例"时，把它换算成等价的百分比，
    /// 免得切换模式凭空改动金额。基数为 0（空票）时无从反推，返回 nil。
    public static func impliedBasisPoints(tipMinor: Int, baseMinor: Int) -> Int? {
        guard baseMinor > 0, tipMinor > 0 else { return nil }
        return (tipMinor * 10_000 + baseMinor / 2) / baseMinor
    }

    /// 2000 → "20%"，1750 → "17.5%"。nil 表示这笔小费是直接输金额的。
    public static func percentText(basisPoints: Int?) -> String? {
        guard let basisPoints else { return nil }
        let whole = basisPoints / 100
        let fraction = basisPoints % 100
        if fraction == 0 { return "\(whole)%" }
        if fraction % 10 == 0 { return "\(whole).\(fraction / 10)%" }
        return "\(whole).\(fraction < 10 ? "0\(fraction)" : "\(fraction)")%"
    }
}
