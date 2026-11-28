import Foundation

public enum ReceiptSource: String, Codable, Sendable {
    case photo
    case upload
    case manual
    case recurring
}

public struct OCRLine: Codable, Hashable, Sendable {
    public let text: String
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    /// 这个词框基线的斜率（dy/dx，归一化坐标）。识别器给的是**轴对齐外接矩形**，
    /// 而斜着的一行字，它的外接矩形比字本身高出 `词宽 × |斜率|`——同行判定按这个
    /// 虚高的高度算重叠，就会把相邻行判成同一行。存下斜率才能把这段虚高扣回去。
    /// 引擎不提供角点时为 0，此时下面的 `tightHeight` 恒等于 `height`，行为不变。
    public let slope: Double

    public init(text: String, x: Double, y: Double, width: Double, height: Double, slope: Double = 0) {
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.slope = slope
    }

    /// 倾斜给外接矩形带来的额外高度：一个宽 w、基线斜率 s 的词，外接矩形要同时
    /// 罩住抬起的一端和落下的一端，于是比字本身高出 `w × |s|`，上下各一半。
    private var slantInflation: Double {
        min(abs(slope) * width, height * 0.65)
    }

    /// 扣掉虚高之后的字高。留下限，免得极端斜率把高度打到 0。
    public var tightHeight: Double {
        height - slantInflation
    }

    /// 扣掉虚高之后的下边界。同行判定要用它算重叠——虚高是**上下各撑开一半**，
    /// 直接拿外接矩形去比，相邻两行会凭空多出一截重叠，被判成同一行。
    public var tightLow: Double {
        y + slantInflation / 2
    }

    public var tightHigh: Double {
        tightLow + tightHeight
    }

    private enum CodingKeys: String, CodingKey {
        case text, x, y, width, height, slope
    }

    /// 宽容解码：老快照里的 `rawOCRLayout` 没有 slope 字段。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        width = try c.decode(Double.self, forKey: .width)
        height = try c.decode(Double.self, forKey: .height)
        slope = (try? c.decodeIfPresent(Double.self, forKey: .slope)) ?? 0
    }
}

public struct OCRLayout: Codable, Hashable, Sendable {
    public let lines: [OCRLine]

    public init(lines: [OCRLine]) {
        self.lines = lines
    }
}

public struct Receipt: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var merchantName: String
    public var date: Date
    public var currency: Currency
    public var payerPersonId: UUID
    public var source: ReceiptSource
    public var rawTotalMinor: Int
    public var taxMinor: Int
    /// 票面小费/费用 + 用户补录的小费，两者一起按消费比例分摊。
    public var tipMinor: Int
    public var discountMinor: Int
    public var rawOCRLayout: OCRLayout?
    /// 这张票的 composed rows（`OCRRowComposer` 的产物，纯文本行）。
    ///
    /// 存它是**为了留后路**：按磅副行、包装规格这些东西只在原始行里，
    /// 解析时没认出来的版式，事后只能靠原文补救，否则就得重新扫一遍票。
    ///
    /// 存的是行文本而不是 `rawOCRLayout` 的词框：整个账本是一个 snapshot blob，
    /// 每次保存全量重写，词框约 18 KB/张（200 张 = 每次写 3.6 MB），
    /// 行文本约 2 KB/张，而且正好是解析真正读的那一层。
    public var rawTextLines: [String]?
    /// Positive for a checked computer draft. Zero records the phone's own fallback for the same capture.
    public var desktopRevision: Int?
    public var createdAt: Date
    public var updatedAt: Date
    public var category: ReceiptCategory?
    /// 补录小费的来龙去脉（金额/百分比/基数），`tipMinor` 和 `rawTotalMinor`
    /// 里已经含了这笔钱。留着是为了重新编辑时能把票面部分和补录部分分开，
    /// 以及在账本里单独显示成一行"小费 20%"。
    public var customTip: CustomTip?

    public init(id: UUID, merchantName: String, date: Date, currency: Currency, payerPersonId: UUID, source: ReceiptSource, rawTotalMinor: Int, taxMinor: Int, tipMinor: Int, discountMinor: Int, rawOCRLayout: OCRLayout?, createdAt: Date, updatedAt: Date, category: ReceiptCategory? = nil, customTip: CustomTip? = nil, rawTextLines: [String]? = nil, desktopRevision: Int? = nil) {
        self.id = id
        self.merchantName = merchantName
        self.date = date
        self.currency = currency
        self.payerPersonId = payerPersonId
        self.source = source
        self.rawTotalMinor = rawTotalMinor
        self.taxMinor = taxMinor
        self.tipMinor = tipMinor
        self.discountMinor = discountMinor
        self.rawOCRLayout = rawOCRLayout
        self.rawTextLines = rawTextLines
        self.desktopRevision = desktopRevision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.category = category
        self.customTip = customTip
    }

    /// 票面上印出来的那部分小费/费用（CRV、服务费之类），即扣掉补录小费之后的余额。
    public var printedTipMinor: Int {
        tipMinor - (customTip?.amountMinor ?? 0)
    }
}

public struct ReceiptItem: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var receiptId: UUID
    public var name: String
    public var quantity: Decimal
    public var amountMinor: Int
    public var sourceLineReference: String?
    /// Sales tax attributed to this item (minor units); routed to whoever is
    /// assigned the item. 0 when tax isn't itemized (then it's split proportionally).
    public var taxMinor: Int
    /// Container deposit / "plastic tax" (e.g. CRV) folded into this item, shown as
    /// a tag. Already included in `amountMinor`.
    public var crvMinor: Int
    /// 称重商品的重量，来自票面的按磅副行（`0.64 LB $0.59/LB`）。
    /// 口粮/营养估算要的克数主要靠它——肉和菜的商品名里没有规格。
    public var weight: PackSize?

    public init(id: UUID, receiptId: UUID, name: String, quantity: Decimal, amountMinor: Int, sourceLineReference: String?, taxMinor: Int = 0, crvMinor: Int = 0, weight: PackSize? = nil) {
        self.id = id
        self.receiptId = receiptId
        self.name = name
        self.quantity = quantity
        self.amountMinor = amountMinor
        self.sourceLineReference = sourceLineReference
        self.taxMinor = taxMinor
        self.crvMinor = crvMinor
        self.weight = weight
    }

    private enum CodingKeys: String, CodingKey {
        case id, receiptId, name, quantity, amountMinor, sourceLineReference, taxMinor, crvMinor, weight
    }

    // Custom decode so receipts saved before per-item tax still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        receiptId = try c.decode(UUID.self, forKey: .receiptId)
        name = try c.decode(String.self, forKey: .name)
        quantity = try c.decode(Decimal.self, forKey: .quantity)
        amountMinor = try c.decode(Int.self, forKey: .amountMinor)
        sourceLineReference = try c.decodeIfPresent(String.self, forKey: .sourceLineReference)
        taxMinor = (try? c.decodeIfPresent(Int.self, forKey: .taxMinor)) ?? 0
        crvMinor = (try? c.decodeIfPresent(Int.self, forKey: .crvMinor)) ?? 0
        weight = try? c.decodeIfPresent(PackSize.self, forKey: .weight)
    }
}

public struct ItemShare: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var receiptItemId: UUID
    public var personId: UUID
    public var amountMinor: Int
    public var isManualOverride: Bool

    public init(id: UUID, receiptItemId: UUID, personId: UUID, amountMinor: Int, isManualOverride: Bool) {
        self.id = id
        self.receiptItemId = receiptItemId
        self.personId = personId
        self.amountMinor = amountMinor
        self.isManualOverride = isManualOverride
    }
}

public struct Settlement: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var fromPersonId: UUID
    public var toPersonId: UUID
    public var currency: Currency
    public var amountMinor: Int
    public var date: Date
    public var note: String?
    public var createdAt: Date

    public init(id: UUID, fromPersonId: UUID, toPersonId: UUID, currency: Currency, amountMinor: Int, date: Date, note: String?, createdAt: Date) {
        self.id = id
        self.fromPersonId = fromPersonId
        self.toPersonId = toPersonId
        self.currency = currency
        self.amountMinor = amountMinor
        self.date = date
        self.note = note
        self.createdAt = createdAt
    }
}
