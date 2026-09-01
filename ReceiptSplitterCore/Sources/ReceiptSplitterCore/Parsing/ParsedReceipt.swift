import Foundation

public struct ParsedReceipt: Codable, Equatable, Sendable {
    public var merchantName: String
    public var dateISO8601: String
    public var currency: Currency
    public var items: [ParsedReceiptItem]
    public var taxMinor: Int
    public var tipMinor: Int
    public var discountMinor: Int
    public var totalMinor: Int
    public var unassignedAmountLines: [String]
    public var category: ReceiptCategory?
    /// Printed sales-tax rate in basis points (10.50% → 1050), when the receipt
    /// shows it. Used to validate which items are taxable.
    public var taxRateBasisPoints: Int?
    /// Printed taxable subtotal (the base the tax was computed on), when shown.
    /// The strongest signal for identifying the taxable items.
    public var taxableBaseMinor: Int?
    /// 用户在校对时补录的、票面上没有的小费（餐厅签购单上手写的那笔）。
    /// 不参与 `totalMinor` 的对账——它不在票面上，见 `CustomTip`。
    public var customTip: CustomTip?
    /// 这次解析所依据的 composed rows（`OCRRowComposer` 的产物）。
    /// 带着它一路走到 `Receipt.rawTextLines` 存盘——见那边的注释。
    /// 手工录入没有 OCR 原文，为 nil。
    public var rawTextLines: [String]?

    public init(merchantName: String, dateISO8601: String, currency: Currency, items: [ParsedReceiptItem], taxMinor: Int, tipMinor: Int, discountMinor: Int, totalMinor: Int, unassignedAmountLines: [String], category: ReceiptCategory? = nil, taxRateBasisPoints: Int? = nil, taxableBaseMinor: Int? = nil, customTip: CustomTip? = nil, rawTextLines: [String]? = nil) {
        self.merchantName = merchantName
        self.dateISO8601 = dateISO8601
        self.currency = currency
        self.items = items
        self.taxMinor = taxMinor
        self.tipMinor = tipMinor
        self.discountMinor = discountMinor
        self.totalMinor = totalMinor
        self.unassignedAmountLines = unassignedAmountLines
        self.category = category
        self.taxRateBasisPoints = taxRateBasisPoints
        self.taxableBaseMinor = taxableBaseMinor
        self.customTip = customTip
        self.rawTextLines = rawTextLines
    }

    public var itemTotalMinor: Int {
        items.reduce(0) { $0 + $1.amountMinor }
    }

    /// 已经折进各项目单价里的销售税。`ParsedReceiptNormalizer` 对得上账时会把税
    /// 摊进 `items[].amountMinor` 并把票级 `taxMinor` 清零，此后想知道"税是多少"
    /// 只能从这里取。
    public var itemizedTaxMinor: Int {
        items.reduce(0) { $0 + $1.taxMinor }
    }

    /// 这张票的税，不管它是留在票级桶里还是已经摊进了项目单价。
    public var effectiveTaxMinor: Int {
        taxMinor + itemizedTaxMinor
    }

    public var customTipMinor: Int {
        customTip?.amountMinor ?? 0
    }

    /// 票面小费/费用 + 补录的小费，落到 `Receipt.tipMinor` 上一起按比例分摊。
    public var payableTipMinor: Int {
        Self.saturatingSum(tipMinor, customTipMinor)
    }

    /// 实付合计：票面总额加上补录的小费，落到 `Receipt.rawTotalMinor`。
    public var payableTotalMinor: Int {
        Self.saturatingSum(totalMinor, customTipMinor)
    }

    /// 总额栏能填进天文数字，再加上小费就会整数溢出——Swift 的溢出是陷阱不是
    /// 回绕，直接崩。金额本来就不该溢出，饱和到上限即可。
    private static func saturatingSum(_ lhs: Int, _ rhs: Int) -> Int {
        let (sum, overflowed) = lhs.addingReportingOverflow(rhs)
        return overflowed ? (rhs > 0 ? .max : .min) : sum
    }

    /// 当前基数下补录小费的计算基数（分）。
    ///
    /// 注意这里必须把已折进单价的税先剥出来：扫描票走完 normalizer 之后
    /// `items[].amountMinor` 是含税价、`taxMinor` 是 0，直接拿项目合计当"税前
    /// 小计"会按税后金额算小费（多付一个税），而且"税前/税后"那个开关会变成
    /// 一个什么都不做的按钮。
    public func tipBaseMinor(for base: TipBase) -> Int {
        TipCalculator.baseMinor(
            itemTotalMinor: itemTotalMinor - itemizedTaxMinor,
            taxMinor: effectiveTaxMinor,
            discountMinor: discountMinor,
            base: base
        )
    }
}

public struct ParsedReceiptItem: Codable, Equatable, Sendable {
    public var name: String
    public var quantity: Decimal
    public var amountMinor: Int
    public var sourceLine: String
    /// Whether sales tax applies to this item (from the receipt's per-item tax
    /// flag, then validated against the printed tax). Drives per-item allocation.
    public var isTaxable: Bool
    /// Sales tax attributed to this item, in minor units. Set by ReceiptTaxAllocator.
    public var taxMinor: Int
    /// Container deposit / "plastic tax" (e.g. CRV) folded into this item, shown as
    /// a tag. Already included in `amountMinor`.
    public var crvMinor: Int
    /// 称重商品的重量。**票面上它不在商品行上，在紧随其后的副行**
    /// （`0.64 LB $0.59/LB`），由 `ParsedReceiptNormalizer.attachingWeightSubLines`
    /// 配到这里。肉和菜的克数只能从这儿来——商品名里没有规格。
    public var weight: PackSize?

    public init(name: String, quantity: Decimal, amountMinor: Int, sourceLine: String, isTaxable: Bool = false, taxMinor: Int = 0, crvMinor: Int = 0, weight: PackSize? = nil) {
        self.name = name
        self.quantity = quantity
        self.amountMinor = amountMinor
        self.sourceLine = sourceLine
        self.isTaxable = isTaxable
        self.taxMinor = taxMinor
        self.crvMinor = crvMinor
        self.weight = weight
    }

    private enum CodingKeys: String, CodingKey {
        case name, quantity, amountMinor, sourceLine, isTaxable, taxMinor, crvMinor, weight
    }

    // Custom decode so older persisted data (without the tax fields) still loads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        quantity = try c.decode(Decimal.self, forKey: .quantity)
        amountMinor = try c.decode(Int.self, forKey: .amountMinor)
        sourceLine = try c.decode(String.self, forKey: .sourceLine)
        isTaxable = (try? c.decodeIfPresent(Bool.self, forKey: .isTaxable)) ?? false
        taxMinor = (try? c.decodeIfPresent(Int.self, forKey: .taxMinor)) ?? 0
        crvMinor = (try? c.decodeIfPresent(Int.self, forKey: .crvMinor)) ?? 0
        weight = try? c.decodeIfPresent(PackSize.self, forKey: .weight)
    }
}
