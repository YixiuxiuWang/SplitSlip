import Foundation

public enum ReceiptSource: String, Codable, Sendable {
    case photo
    case upload
    case manual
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
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        x = try container.decode(Double.self, forKey: .x)
        y = try container.decode(Double.self, forKey: .y)
        width = try container.decode(Double.self, forKey: .width)
        height = try container.decode(Double.self, forKey: .height)
        slope = (try? container.decodeIfPresent(Double.self, forKey: .slope)) ?? 0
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
    public var tipMinor: Int
    public var discountMinor: Int
    public var rawOCRLayout: OCRLayout?
    public var createdAt: Date
    public var updatedAt: Date
    public var category: ReceiptCategory?

    public init(id: UUID, merchantName: String, date: Date, currency: Currency, payerPersonId: UUID, source: ReceiptSource, rawTotalMinor: Int, taxMinor: Int, tipMinor: Int, discountMinor: Int, rawOCRLayout: OCRLayout?, createdAt: Date, updatedAt: Date, category: ReceiptCategory? = nil) {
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
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.category = category
    }
}

public struct ReceiptItem: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var receiptId: UUID
    public var name: String
    public var quantity: Decimal
    public var amountMinor: Int
    public var sourceLineReference: String?

    public init(id: UUID, receiptId: UUID, name: String, quantity: Decimal, amountMinor: Int, sourceLineReference: String?) {
        self.id = id
        self.receiptId = receiptId
        self.name = name
        self.quantity = quantity
        self.amountMinor = amountMinor
        self.sourceLineReference = sourceLineReference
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
